#!/usr/bin/env ruby -rbundler/setup
# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "stringio"
require "tmpdir"

require_relative "../cli"

class Mayu::Build::Commands::CoverageTest < Minitest::Test
  def test_worker_command_reenters_mayu_with_the_same_options
    command = Mayu::Build::Commands::Coverage.new(["--report", "full", "--minimum", "90"])
    ruby, executable, *arguments = command.send(:worker_command)

    assert_equal(RbConfig.ruby, ruby)
    assert_equal("mayu", File.basename(executable))
    assert_equal(["coverage", "--report", "full", "--minimum", "90"], arguments)
  end

  def test_rejects_invalid_options
    assert_includes(call_command("--report", "fancy"), "Unknown coverage report")
    assert_includes(call_command("--minimum", "101"), "Coverage minimum must be between 0 and 100")
  end

  def test_reports_uncovered_lines_in_the_original_haml
    status, output = run_coverage("--report", "partial")

    assert_equal(0, status, output)
    assert_includes(output, "Counter.haml")
    assert_includes(output, "@count = 100")
    assert_includes(output, "1 files checked")
  end

  def test_fails_below_the_minimum
    status, output = run_coverage("--minimum", "100")

    assert_equal(1, status, output)
    assert_includes(output, "less than required minimum")
  end

  private

  def call_command(*arguments)
    output = StringIO.new
    status = Mayu::Build::Commands::Coverage.new(arguments, output:).call
    assert_equal(1, status)
    output.string
  end

  # Runs the real command, since Minitest can't run inside a Minitest test.
  def run_coverage(*arguments)
    Dir.mktmpdir do |dir|
      root = File.realpath(dir)
      Dir.mkdir(File.join(root, "app"))
      File.write(File.join(root, "app/Counter.haml"), <<~HAML)
        :ruby
          def initialize
            @count = 0
          end

          def handle_click
            @count = 100
          end

        %button(onclick=handle_click)= @count
      HAML
      File.write(File.join(root, "app/Counter.test.rb"), <<~RUBY)
        Counter = import("./Counter.haml")

        def test_renders
          assert(render(Counter).has_text?("0"))
        end
      RUBY

      File.write(File.join(root, "mayu.toml"), <<~TOML)
        [development]
        secret_key = "test"

        [development.server]

        [development.metrics]
      TOML

      output, status = Open3.capture2e(
        {"NO_COLOR" => "1"},
        RbConfig.ruby,
        Gem.bin_path("mayu-live", "mayu"),
        "coverage",
        *arguments,
        chdir: root
      )

      [status.exitstatus, output]
    end
  end
end
