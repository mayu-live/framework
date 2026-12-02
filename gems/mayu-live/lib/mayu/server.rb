# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "async"
require "async/http/endpoint"
require "console"
require "console/output/split"
require "fileutils"

# Console picks up event formatters when it creates its terminal output,
# which happens on the first log line. The runtime itself is loaded lazily by
# the worker, so its formatter is loaded here, before the server logs.
require_relative "runtime/render_error_formatter"
require_relative "runtime/state_update_warning_formatter"
require_relative "runtime/dom_nesting_warning_formatter"
require_relative "session/event_formatter"
require_relative "server/listen_event_formatter"
require_relative "server/framed_terminal_output"
require_relative "server/controller"

module Mayu
  class Server
    # `load_environment` is called once per worker process with `metrics:`
    # and returns the Environment that worker serves. The CLI decides what
    # goes in it, so the server itself never knows whether it is running a
    # prebuilt bundle or a live build. `before_fork` runs in the controller
    # before the workers are forked, for work every worker can share.
    # `framed_logs` draws log entries on a terminal behind a severity-coloured
    # bar; the dev server turns it on.
    def initialize(config:, load_environment:, worker_count: nil, before_fork: nil, framed_logs: false)
      @config = config
      @framed_logs = framed_logs
      @load_environment = load_environment
      @before_fork = before_fork
      @worker_count = worker_count
      @uri = URI.parse(config.server.listen)
    end

    def run
      install_logger
      quiet_container_logs

      Console.logger.info(self, event: ListenEvent.new(:server, url: @uri))

      controller.run
    rescue Interrupt
      # Interrupt is expected when Ctrl+C is used for shutdown.
    rescue Errno::EADDRINUSE, MissingLocalhostGemError => e
      puts format("\e[3;31m %s \e[0m", e.message)
      exit 1
    rescue Async::Container::SetupError
      puts "\e[3;31m A worker failed to start; see the error above. \e[0m"
      exit 1
    ensure
      Console.logger.info(self, "Stopped server")
    end

    class MissingLocalhostGemError < StandardError
      def initialize
        super(
          "self_signed_cert needs the localhost gem. It comes with mayu-build; " \
          "for a server without mayu-build, add the localhost gem to your " \
          "Gemfile or turn off self_signed_cert and terminate TLS elsewhere."
        )
      end
    end

    # Self-signed certificates are a development convenience, so the gem
    # generating them ships with mayu-build rather than mayu-live.
    def self.self_signed_cert_ssl_context(hostname)
      begin
        require "localhost"
      rescue LoadError => error
        raise unless error.path == "localhost"

        raise MissingLocalhostGemError
      end

      authority = Localhost::Authority.fetch(hostname)

      ssl_context = authority.server_context

      ssl_context.alpn_select_cb = ->(protocols) do
        protocols.include?("h2") ? "h2" : protocols.first
      end

      ssl_context.alpn_protocols = ["h2"]
      ssl_context.session_id_context = "mayu"

      ssl_context
    end

    private

    # async-container narrates every start and stop at info level, with the
    # timeouts as a hash under each line. Mayu reports its own shutdown, so
    # only the container's warnings and errors get through. The logger is
    # inherited by every worker, so this applies to their container logs too.
    def quiet_container_logs
      [Async::Container::Forked, Async::Container::Group].each do |subject|
        Console.logger.filter(subject, Console::Logger::WARN)
      end
    end

    # Logs go to the terminal, behind a bar when `framed_logs` is on, and, when
    # `log_file` is configured, to that file as plain text as well.
    # `Console.logger=` is fiber-local, so this runs before the reactor starts
    # and before workers fork; every task and worker process inherits the
    # logger from here.
    def install_logger
      return unless @config.log_file || framed_terminal?

      output = terminal_output

      if (path = @config.log_file)
        FileUtils.mkdir_p(File.dirname(path))
        file = File.open(path, "a")
        file.sync = true
        output = Console::Output::Split[output, Console::Output::Text.new(file)]
      end

      Console.logger = Console::Logger.new(output, level: Console::Logger.default_log_level)
    end

    def framed_terminal? = @framed_logs && $stderr.tty?

    # The framed output keeps the verbosity Console's default logger has, so
    # dev logs look the same apart from the bar.
    def terminal_output
      if framed_terminal?
        FramedTerminalOutput.new($stderr, verbose: Console::Config::DEFAULT.verbose?)
      else
        Console::Output::Default.new($stderr)
      end
    end

    # Built here rather than in `initialize` so a missing localhost gem is
    # reported by `run` like any other startup failure.
    def controller
      protocol = protocol_for(@config)
      endpoint =
        Async::HTTP::Endpoint.new(
          @uri,
          ssl_context: ssl_context_for(@config),
          **(protocol ? {protocol:} : {})
        )

      Controller.new(
        config: @config,
        endpoint:,
        load_environment: @load_environment,
        worker_count: @worker_count,
        before_fork: @before_fork
      )
    end

    def ssl_context_for(config)
      return nil unless config.server.self_signed_cert?

      self.class.self_signed_cert_ssl_context(@uri.hostname)
    end

    def protocol_for(config)
      # Sniff the HTTP/2 preface so h2c and HTTP/1.1 can share a plaintext
      # listener. Fly uses h2c when `h2_backend` is enabled.
      Async::HTTP::Protocol::HTTP if config.server.h2c?
    end
  end
end
