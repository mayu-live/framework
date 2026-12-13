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

  def test_groups_files_modules_and_assets_in_plain_text
    Dir.mktmpdir do |root|
      output = StringIO.new
      logger = Mayu::Build::UpdateLogger.new(source_dir: root, logger: text_logger(output))
      result = result(
        reloaded: [Klenod::Build::ModuleId.parse("app:/components/Card.haml")], reevaluated: [Klenod::Build::ModuleId.parse("virtual:/router.rb")],
        removed: [Klenod::Build::ModuleId.parse("app:/Old.haml")], added_assets: ["/new.css"], changed_assets: ["/index.css"],
        removed_assets: ["/old.css"]
      )
      event = Klenod::Build::UpdateEvent.new(["#{root}/components/Card.haml"], ["#{root}/Old.haml"], 4, result)

      logger.log(update: Update.new(event, []), duration: 0.001)

      body = output.string.partition("\n").last.gsub(/^ +\| /, "")
      assert_equal(<<~LOG, body)
        ✓ Update #4  1.0ms
          ╭─ Files    ~ components/Card.haml
          │           − Old.haml
          ├─ Modules  ↻ app:/components/Card.haml
          │           ✦ virtual:/router.rb
          │           − app:/Old.haml
          ├─ Assets   + /new.css
          │           ~ /index.css
          ╰─          − /old.css
      LOG
    end
  end

  def test_colours_entries_and_gutter
    output = StringIO.new
    output.define_singleton_method(:winsize) { [24, 120] }
    terminal = Console::Output::Terminal.new(output, format: Console::Terminal::XTerm)
    logger = Mayu::Build::UpdateLogger.new(source_dir: "/app", logger: Console::Logger.new(terminal))
    result = result(reloaded: ["app:/Card.haml"], reevaluated: ["virtual:/router.rb"], added_assets: ["/new.css"])
    event = Klenod::Build::UpdateEvent.new(["/app/Card.haml"], ["/app/Old.haml"], 4, result)

    logger.log(update: Update.new(event, []), duration: 0.001)

    assert_includes(output.string, "\e[2m╭─\e[0m \e[1mFiles\e[0m")
    assert_includes(output.string, "\e[33m~\e[0m \e[33mCard.haml\e[0m")
    assert_includes(output.string, "\e[31m−\e[0m")
    assert_includes(output.string, "\e[36m↻\e[0m \e[2mapp:/\e[0m\e[36mCard.haml\e[0m")
    assert_includes(output.string, "\e[35m✦\e[0m")
    assert_includes(output.string, "\e[32m+\e[0m")
  end

  def test_stacks_labels_only_when_the_path_would_otherwise_wrap
    path = "a" * 69 + ".svg"
    event = {status: :completed, version: 1, changed: [path], removed: [], reloaded: [], reevaluated: [], removed_modules: [], assets: {}}
    [80, 120].each do |width|
      stream = StringIO.new
      Console::Terminal::Formatter::MayuUpdate.new(Console::Terminal::XTerm.new(stream))
        .format(event, stream, width:)
      text = stream.string.gsub(/\e\[[\d;]*m/, "")
      assert_includes(text, (width == 80) ? "╭─ Files\n  ╰─ ~ #{path}" : "╰─ Files  ~ #{path}")
    end
  end

  def test_logs_when_a_file_change_has_no_loaded_effects
    output = StringIO.new
    logger = Mayu::Build::UpdateLogger.new(source_dir: "/app", logger: text_logger(output))
    event = Klenod::Build::UpdateEvent.new(["/app/Unloaded.haml"], [], 5, result)

    logger.log(update: Update.new(event, []), duration: 0.001)

    assert_includes(output.string, "╰─ Files  ~ Unloaded.haml")
    assert_includes(output.string, "No loaded modules or assets affected")
    refute_includes(output.string, "├─")
  end

  def test_render_errors_have_the_same_layout_as_build_errors
    source = (1..12).map { "line #{it}\n" }.join.sub("line 8\n", "\n")
    excerpt = (7..11).map { {line: it, text: source.lines(chomp: true)[it - 1], highlight: it == 9} }
    message = "boom\n\nmore"
    build = StringIO.new
    report = {file: "app:/x.haml", line: 9, column: nil, type: "RuntimeError",
              source:, detail: message, hints: [], backtrace: []}
    update = {status: :failed, changed: [], removed: [], errors: [report]}
    Console::Terminal::Formatter::MayuUpdate
      .new(Console::Terminal::XTerm.new(build))
      .format(update, build)
    event =
      Mayu::Runtime::RenderErrorEvent.new(
        component: nil, error: "RuntimeError", message:, backtrace: [], hidden_frames: 0,
        sources: [{file: "app:/x.haml", excerpts: [excerpt]}], tree_path: [], root: "/app"
      )
    stream = StringIO.new
    Console::Terminal::Formatter::MayuRenderError
      .new(Console::Terminal::XTerm.new(stream))
      .format(event.to_hash, stream)

    assert_equal(stream.string, build.string.lines.drop(2).map { it.delete_prefix("  ") }.join)
    assert_includes(stream.string, "more")
  end

  def test_logs_a_source_error_without_a_backtrace
    Dir.mktmpdir do |root|
      output = StringIO.new
      logger =
        Mayu::Build::UpdateLogger.new(source_dir: root, logger: text_logger(output))
      event = Klenod::Build::UpdateEvent.new(["#{root}/broken.haml"], [], 7, result)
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
      assert_match(/╰─ Files  ~ broken.haml\n +\| *\n +\| +× Haml parse error/, output.string)
      assert_includes(output.string, "Invalid tag")
      assert_includes(output.string, "╭─ app:/broken.haml:2:3")
      assert_includes(output.string, "2 ▐   %@$O")
      assert_includes(output.string, "→ Close the tag")
      refute_includes(output.string, "vendor/bundle")
    end
  end

  def test_separates_errors_and_preserves_hints_without_source
    report = {file: "app:/x.haml", line: 1, column: 3, type: "Parse error",
              source: "\tx?", detail: "bad tag", hints: ["Try a tag", "Check indentation"], backtrace: []}
    missing = report.merge(file: "", line: nil, column: nil, source: nil, type: "Unknown error")
    stream = StringIO.new
    Console::Terminal::Formatter::MayuUpdate
      .new(Console::Terminal::XTerm.new(stream))
      .format({status: :failed, errors: [report, missing]}, stream)
    text = stream.string.gsub(/\e\[[\d;]*m/, "")
    assert_includes(text, "▐ \t ^")
    assert_includes(text, "→ Check indentation\n\n  × Unknown error")
    assert_equal(2, text.scan("→ Try a tag").size)
    assert_equal(1, text.scan("╭─").size)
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
      assert_includes(output.string, "│  foo  app:/x.rb:3")
      # Frames through the build graph are summarized, not listed.
      refute_includes(output.string, "klenod-build")
      assert_includes(output.string, "╰─ 2 more frames through the build")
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

  def result(reloaded: [], reevaluated: [], removed: [], added_assets: [], changed_assets: [], removed_assets: [])
    Klenod::Build::InvalidationResult.new([], removed, reloaded, reevaluated, added_assets, changed_assets, removed_assets, [], [])
  end
end
