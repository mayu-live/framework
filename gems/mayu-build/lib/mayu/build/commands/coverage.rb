# frozen_string_literal: true

require "rbconfig"
require "klenod/test/cli"

module Mayu
  module Build
    module Commands
      class Coverage < ::Klenod::Test::CLI::CoverageCommand
        self.description = "Run all Mayu application tests once with coverage."

        def call
          require "mayu/configuration"
          require_relative "../../build"
          require_relative "../test_runner"

          coverage = coverage_config(::Klenod::Test::CoverageConfig.build)

          Mayu::Configuration.with(:development) do |config|
            Mayu::Build::TestRunner.new(
              root: config.root,
              worker_command:,
              output:,
              coverage:,
              watch: false,
              worker_paths:,
              spawn_empty: true
            ).call
          end
        rescue ::Klenod::Test::ConfigError => error
          output.puts error.message
          1
        end

        private

        def worker_command
          command = [RbConfig.ruby, Gem.bin_path("mayu-live", "mayu"), "coverage"]
          command.concat(["--report", @options[:report]]) if @options[:report]
          command.concat(["--minimum", @options[:minimum]]) if @options[:minimum]
          command
        end
      end
    end
  end
end
