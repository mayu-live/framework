# frozen_string_literal: true

require "klenod/test"
require "mayu/setup"

require_relative "../build"
require_relative "../test/minitest_adapter"

module Mayu
  module Build
    class TestRunner
      def initialize(root:, worker_command:, output: $stdout, error_output: $stderr, coverage: nil, **options)
        @root = root
        @worker_command = worker_command
        @output = output
        @error_output = error_output
        @coverage = coverage
        @options = options
      end

      def call
        ::Klenod::Test::Runner.new(
          context: -> { configuration.context },
          execute: coverage ? method(:execute_with_coverage) : method(:execute),
          worker_command:,
          output:,
          error_output:,
          format_error: method(:format_error),
          **options
        ).call
      end

      private

      attr_reader :root, :worker_command, :output, :error_output, :coverage, :options

      def configuration
        Configuration.new(root:, mode: :development)
      end

      def execute_with_coverage(context, test_paths)
        plugin = context.graph.plugins.find { it.is_a?(::Klenod::Test::Plugin) }

        ::Klenod::Test::CoverageRunner.new(context:, plugin:, config: coverage, output:).call do
          execute(context, test_paths)
        end
      end

      def execute(context, test_paths)
        # Tests need the same globals as the server, such as a database
        # connection, but no server process hooks.
        @setup ||= Mayu::Setup.load(root)
        provider = DevelopmentProvider.new(context)
        adapter = Test::MinitestAdapter.new(output:, module_provider: provider)
        loaded = true

        test_paths.each do |path|
          adapter.register(path, context.entry(path).exports)
        rescue => error
          error_output.puts format_error(error, context)
          loaded = false
        end

        (loaded && adapter.run) ? 0 : 1
      end

      def format_error(error, context)
        DevelopmentProvider.new(context).format_exception(error, ansi: color?)
      end

      def color?
        !ENV.key?("NO_COLOR") && error_output.respond_to?(:tty?) && error_output.tty?
      end
    end
  end
end
