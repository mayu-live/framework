# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require_relative "warning_filter"
require_relative "request_origin"

require "toml"

module Mayu
  module Configuration
    DOTENV_FILES = {development: %w[.env .env.local], production: %w[.env]}

    # Raised when the configuration cannot be loaded. The command line prints
    # the message of these without a backtrace.
    class Error < StandardError
    end

    class ConfigNotFound < Error
    end

    class EnvironmentNotDefined < Error
    end

    class EnvironmentVariableNotDefined < Error
    end

    def self.convert_env(value)
      if (var = value[/\A\$(.*)/, 1])
        ENV.fetch(var) do
          raise EnvironmentVariableNotDefined,
            "Environment variable not defined: $#{var}"
        end
      else
        value
      end
    end

    # `log_file` is optional. When set, the server writes its logs to that file
    # (relative to the config root) in addition to the terminal.
    Config =
      Data.define(:root, :secret_key, :server, :metrics, :log_file) do
        def initialize(log_file: nil, **) = super

        def self.parse(root, config)
          new(
            root:,
            secret_key: Configuration.convert_env(config.fetch("secret_key")),
            server: ServerConfig.parse(config.fetch("server")),
            metrics: MetricsConfig.parse(config.fetch("metrics")),
            log_file: parse_log_file(root, config["log_file"])
          )
        end

        def self.parse_log_file(root, value)
          return nil if value.nil?

          File.expand_path(Configuration.convert_env(value), root)
        end
      end

    ServerConfig =
      Data.define(
        :listen,
        :hmr?,
        :render_exceptions?,
        :self_signed_cert?,
        :h2c?,
        :generate_assets?,
        :session_timeout_seconds,
        :transfer_timeout_seconds,
        :shutdown_timeout_seconds,
        :command_stream_compression?,
        :public_origin,
        :trusted_proxies
      ) do
        def initialize(public_origin: nil, trusted_proxies: [], **options)
          super(command_stream_compression?: true, public_origin:, trusted_proxies:, **options)
        end

        def self.parse(config)
          public_origin = config["public_origin"]
          unless public_origin.nil?
            unless public_origin.is_a?(String)
              raise ArgumentError, "public_origin must be an HTTP(S) origin"
            end
            public_origin = Configuration.convert_env(public_origin)
            public_origin = RequestOrigin.normalize(public_origin)
          end
          trusted_proxies = config.fetch("trusted_proxies", [])
          unless trusted_proxies.is_a?(Array) && trusted_proxies.all? { it.is_a?(String) }
            raise ArgumentError, "trusted_proxies must be an array of IP addresses or CIDRs"
          end
          trusted_proxies = trusted_proxies.map { IPAddr.new(it).native.freeze }.freeze
          shutdown_timeout = Float(config.fetch("shutdown_timeout_seconds", 10))
          unless shutdown_timeout.finite? && shutdown_timeout.positive?
            raise ArgumentError, "shutdown_timeout_seconds must be a positive finite number"
          end

          command_stream_compression = config.fetch("command_stream_compression", true)
          unless command_stream_compression == true || command_stream_compression == false
            raise ArgumentError, "command_stream_compression must be a boolean"
          end

          new(
            public_origin:,
            trusted_proxies:,
            listen:
              Configuration.convert_env(
                config.fetch("listen", "https://localhost:9292")
              ),
            hmr?: config.fetch("hmr", false),
            render_exceptions?: config.fetch("render_exceptions", false),
            self_signed_cert?: config.fetch("self_signed_cert", false),
            h2c?: config.fetch("h2c", false),
            generate_assets?: config.fetch("generate_assets", false),
            command_stream_compression?: command_stream_compression,
            session_timeout_seconds:
              config.fetch("session_timeout_seconds", 10).to_i,
            transfer_timeout_seconds:
              config.fetch("transfer_timeout_seconds", 10).to_i,
            shutdown_timeout_seconds: shutdown_timeout
          )
        end
      end

    MetricsConfig =
      Data.define(:enabled?, :listen) do
        def self.parse(config)
          new(
            enabled?: config.fetch("enabled", true),
            listen: config.fetch("listen", "http://localhost:9091")
          )
        end
      end

    def self.load(filename, env)
      filename
        .then { File.read(it) }
        .then { TOML.load(it) }
        .fetch(env.to_s) do
          raise EnvironmentNotDefined,
            "Could not find environment #{env} in #{filename}"
        end
        .then { Config.parse(Dir.pwd, it) }
    end

    def self.with(env, &)
      path = find

      raise ConfigNotFound, "Could not find mayu.toml in #{Dir.pwd}" unless path

      root, filename = File.split(path)

      Dir.chdir(root) do
        if (dotenv_files = DOTENV_FILES[env])
          require "dotenv"
          Dotenv.load(*dotenv_files)
        end

        yield self.load(filename, env)
      end
    end

    def self.find(filename = "mayu.toml", dir = Dir.pwd)
      path = File.join(dir, filename)

      if File.exist?(path)
        path
      else
        parent = File.dirname(dir)
        return if parent == dir
        find(filename, parent)
      end
    end
  end
end
