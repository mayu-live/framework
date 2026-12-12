# frozen_string_literal: true

require "minitest/autorun"
require "stringio"
require "tmpdir"
require "console/output/terminal"

require "mayu/runtime/render_error_event"
require_relative "../build"

class Mayu::Build::UpdateLoggerTest < Minitest::Test
  Update = Data.define(:event, :errors) do
    def success? = errors.empty?

    def each_error(&) = errors.each(&)
  end

  def test_logs_changed_files_and_reloaded_components
    Dir.mktmpdir do |root|
      output = StringIO.new
      logger = Mayu::Build::UpdateLogger.new(source_dir: root, logger: text_logger(output))
      result = result(reloaded: ["app:/components/Card.haml"], reevaluated: ["virtual:/router.rb"])
      event = Klenod::Build::UpdateEvent.new(["#{root}/components/Card.haml"], [], 4, result)

      logger.log(update: Update.new(event, []), duration: 0.001)

      assert_includes(output.string, "Update #4 completed")
      assert_includes(output.string, "changed files:")
      assert_includes(output.string, "components/Card.haml")
      assert_includes(output.string, "reloaded:")
      assert_includes(output.string, "app:/components/Card.haml")
      assert_includes(output.string, "reevaluated:")
      assert_includes(output.string, "virtual:/router.rb")
    end
  end

  def test_each_section_has_its_own_marker_and_colour
    output = StringIO.new
    output.define_singleton_method(:winsize) { [24, 120] }
    terminal = Console::Output::Terminal.new(output, format: Console::Terminal::XTerm)
    logger = Mayu::Build::UpdateLogger.new(source_dir: "/app", logger: Console::Logger.new(terminal))
    result = result(reloaded: ["app:/Card.haml"], reevaluated: ["virtual:/router.rb"])
    event = Klenod::Build::UpdateEvent.new(["/app/Card.haml"], ["/app/Old.haml"], 4, result)

    logger.log(update: Update.new(event, []), duration: 0.001)

    assert_includes(output.string, "\e[33m~\e[0m Card.haml")
    assert_includes(output.string, "\e[31m- Old.haml\e[0m")
    assert_includes(output.string, "\e[36m↻ app:/Card.haml\e[0m")
    assert_includes(output.string, "\e[2m* virtual:/router.rb\e[0m")
  end

  # Render errors are drawn by mayu-live, which cannot depend on klenod-build.
  # This keeps its layout the same as the one build errors get from Klenod.
  def test_render_errors_have_the_same_layout_as_build_errors
    source = (1..12).map { "line #{it}\n" }.join.sub("line 8\n", "\n")
    excerpt = (7..11).map { {line: it, text: source.lines(chomp: true)[it - 1], highlight: it == 9} }
    message = "boom\n\nmore"
    klenod =
      Klenod::Build::SourceExcerpt.message(
        module_id: "app:/x.haml", line: 9, kind: "RuntimeError", source:, message:, links: false
      )
    event =
      Mayu::Runtime::RenderErrorEvent.new(
        component: nil, error: "RuntimeError", message:, backtrace: [], hidden_frames: 0,
        sources: [{file: "app:/x.haml", excerpts: [excerpt]}], tree_path: [], root: "/app"
      )
    stream = StringIO.new
    Console::Terminal::Formatter::MayuRenderError
      .new(Console::Terminal::XTerm.new(stream))
      .format(event.to_hash, stream)

    # Console puts the colour before the bold code, Klenod after it.
    assert_equal(klenod.gsub("\e[1;31m", "\e[31;1m"), stream.string.chomp)
  end

  def test_logs_a_source_error_without_a_backtrace
    Dir.mktmpdir do |root|
      output = StringIO.new
      logger =
        Mayu::Build::UpdateLogger.new(source_dir: root, logger: text_logger(output))
      event = Klenod::Build::UpdateEvent.new([], [], 7, result)
      error =
        ParseError.new(
          RuntimeError.new("Invalid tag"),
          source: "%article\n  %@$O\n  %p\n",
          module_id: "app:/broken.haml"
        )

      logger.log(
        update: Update.new(event, [["app:/broken.haml", error]]),
        duration: 0.001
      )

      assert_includes(output.string, "Update #7 failed")
      assert_includes(output.string, "× Haml parse error: Invalid tag")
      assert_includes(output.string, "╭─[app:/broken.haml:2:3]")
      assert_includes(output.string, "> 2 │   %@$O")
      assert_includes(output.string, "hint: Close the tag")
      refute_includes(output.string, "vendor/bundle")
    end
  end

  def test_logs_an_unknown_error_with_its_backtrace
    Dir.mktmpdir do |root|
      output = StringIO.new
      logger =
        Mayu::Build::UpdateLogger.new(source_dir: root, logger: text_logger(output))
      event = Klenod::Build::UpdateEvent.new([], [], 8, result)
      error = RuntimeError.new("something unexpected")
      error.set_backtrace(
        [
          "app:/x.rb:3:in 'foo'",
          "/app/vendor/bundle/ruby/4.0.0/gems/klenod-build-0.0.13/lib/graph.rb:1:in 'load'",
          "/app/vendor/bundle/ruby/4.0.0/gems/async-2.45.1/lib/task.rb:9:in 'run'"
        ]
      )

      logger.log(
        update: Update.new(event, [["app:/x.rb", error]]),
        duration: 0.001
      )

      assert_includes(output.string, "something unexpected")
      assert_includes(output.string, "at app:/x.rb:3:in 'foo'")
      # Frames through the build graph are summarized, not listed.
      refute_includes(output.string, "klenod-build")
      assert_includes(output.string, "  2 more frames through the build")
      refute_includes(output.string, "at 2 more frames")
    end
  end

  def test_omits_the_excerpt_when_the_line_cannot_be_trusted
    Dir.mktmpdir do |root|
      output = StringIO.new
      # A module that failed to load loses its source map, so its backtrace
      # still points at generated Ruby rather than the original source.
      provider =
        Class.new do
          def source_mapped?(_module_id) = false

          def absolute_path(_module_id) = raise("should not be read")
        end.new
      logger =
        Mayu::Build::UpdateLogger.new(
          source_dir: root,
          provider:,
          logger: text_logger(output)
        )
      event = Klenod::Build::UpdateEvent.new([], [], 9, result)
      error = NameError.new("uninitialized constant Foobar")
      error.set_backtrace(["/app/pages/+layout.haml:25:in '<class:Layout>'"])

      logger.log(
        update: Update.new(event, [["app:/pages/+layout.haml", error]]),
        duration: 0.001
      )

      assert_includes(output.string, "uninitialized constant Foobar")
      refute_includes(output.string, "Source:")
    end
  end

  private

  # Console's plain text format, the one used for log files: no colour, every
  # line of the event indented under the log line.
  def text_logger(io)
    Console::Logger.new(Console::Output::Text.new(io))
  end

  # Klenod reports every source file it cannot compile as a SourceError
  # subclass that fills in the location.
  class ParseError < Klenod::Build::SourceError
    def kind = "Haml parse error"

    private

    def location(error)
      Location.new(
        line: 2,
        column: 3,
        detail: error.message,
        hints: ["Close the tag"]
      )
    end
  end

  def result(reloaded: [], reevaluated: [])
    Klenod::Build::InvalidationResult.new([], [], reloaded, reevaluated, [], [], [], [], [])
  end
end
