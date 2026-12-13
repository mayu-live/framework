#!/usr/bin/env ruby -rbundler/setup
# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "stringio"
require "console"
require "console/output/terminal"

require_relative "render_error_event"

class Mayu::Runtime::RenderErrorEventTest < Minitest::Test
  class Provider
    def module_id_for(path)
      raise KeyError, path unless path.start_with?("/app/app/")

      "app:" + path.delete_prefix("/app/app")
    end

    def source_excerpts(_error, context: 2)
      [
        {
          file: "/app/app/pages/+page.haml",
          excerpts: [
            [
              {line: 2, text: "%p hello", highlight: false},
              {line: 3, text: "= raise", highlight: true}
            ]
          ]
        }
      ]
    end
  end

  class Page
    def self.module_path = "/app/app/pages/+page.haml"
  end

  def test_lists_app_frames_counts_the_rest_and_shows_the_source
    output = StringIO.new
    Console::Logger.new(Console::Output::Text.new(output)).error("page", event: event)
    text = output.string

    assert_match(/× RuntimeError  boom/, text)
    assert_includes(text, "│  Page#render  app:/pages/+page.haml:3")
    assert_includes(text, "2 more frames through Mayu")
    refute_includes(text, "vendor/bundle")
    refute_includes(text, "vcomponent.rb")
    assert_includes(text, "    ╭─ app/pages/+page.haml:3")
    assert_includes(text, "  2 │ %p hello")
    assert_includes(text, "  3 ▐ = raise")
    assert_operator(text.index("▐ = raise"), :<, text.index("╭─ Backtrace"), "expected the excerpt before the frames")
    assert_operator(text.index("more frames"), :<, text.index("#document"), "expected the tree path last")
    assert_includes(text, "#document › %Html › %html › %body\n")
    assert_includes(text, "│  %Layout  app:/pages/+layout.haml\n")
    assert_includes(text, "│  %main\n")
    assert_includes(text, "│  %Page    app:/pages/+page.haml\n")
    refute_includes(text, "(internal)")
    refute_includes(text, "\e[")
  end

  def test_only_highlighted_source_gets_a_dark_red_background
    stream = StringIO.new
    Console::Terminal::Formatter::MayuRenderError
      .new(Console::Terminal::XTerm.new(stream))
      .format(event.to_hash, stream)

    assert_equal([" = raise"], stream.string.scan(/\e\[[0-9;]*38;5;231;48;5;52m([^\e]*)\e\[0m/).flatten)
  end

  def test_the_tree_path_is_coloured_on_a_terminal
    output = StringIO.new
    output.define_singleton_method(:winsize) { [24, 120] }
    terminal = Console::Output::Terminal.new(output, verbose: true, format: Console::Terminal::XTerm)
    Console::Logger.new(terminal).error("page", event: event)
    text = output.string

    element = text[/\e\[[\d;]*m%html/]
    component = text[/\e\[[\d;]*m%Layout/]
    refute_nil(element, "expected the element name to be styled")
    refute_nil(component, "expected the component name to be styled")
    refute_equal(element.sub("%html", ""), component.sub("%Layout", ""), "expected different colours")
  end

  def test_matching_frame_stays_first_in_the_backtrace
    data = event.to_hash
    data[:sources].first[:file] = "app:/pages/+page.haml"
    data[:backtrace] << "app:/pages/+page.haml:3:in 'Page#outer'"
    text = render(data)
    assert_includes(text, "    ╰─\n  ╭─ Backtrace\n  │  Page#render  app:/pages/+page.haml:3")
    assert_includes(text, "│  Page#outer   app:/pages/+page.haml:3")
    refute_includes(text, "▐ ───────")
    refute_includes(text, "#document")
    assert_includes(text, "  ╰─ 2 more frames through Mayu\n  ╭─ Components\n  │  %Layout")
    assert(text.end_with?("  │  %Page    app:/pages/+page.haml\n  ╰─\n"))
  end

  def test_backtrace_aligns_callers_and_preserves_columns_and_unparsed_frames
    data = event.to_hash.merge(sources: [], tree_path: [], backtrace: [
      "app:/counter.rb:24:7:in 'Counter#increment'",
      "app:/page.rb:42:in `Page#click'",
      "app:/root.rb:5",
      "unknown caller"
    ])
    assert_includes(render(data), <<~TRACE.chomp)
      ╭─ Backtrace
        │  Counter#increment  app:/counter.rb:24:7
        │  Page#click         app:/page.rb:42
        │  app:/root.rb:5
        │  unknown caller
        ╰─ 2 more frames through Mayu
    TRACE
    narrow = render(data.merge(hidden_frames: 0), width: 30)
    assert_includes(narrow, "│  Counter#increment\n  │    app:/counter.rb:24:7")
    assert(narrow.end_with?("  ╰─\n"))
  end

  def test_compact_excerpts_keep_each_failure_before_the_backtrace
    data = event.to_hash
    data[:sources] = [{file: "app:/pages/+page.haml", excerpts: [
      (1..5).map { {line: it, text: "line #{it}", highlight: it == 3} },
      [{line: 8, text: "", highlight: false}, {line: 9, text: "raise", highlight: true}]
    ]}]
    text = render(data)
    assert_includes(text, "╭─ Backtrace\n  │  Page#render  app:/pages/+page.haml:3\n  ╰─ 2 more frames through Mayu")
    assert_includes(text, "2 │ line 2")
    assert_includes(text, "4 │ line 4")
    assert_includes(text, "9 ▐ raise")
    refute_includes(text, "line 1")
    refute_includes(text, "line 5")
    refute_includes(text, "8 │")
    verbose = render(data, verbose: true)
    assert_includes(verbose, "line 1")
    assert_includes(verbose, "line 5")
    assert_includes(verbose, "#document")
  end

  def test_paths_wrap_without_increasing_indentation_with_depth
    path = "app:/#{"long/" * 13}Page.haml"
    data = event.to_hash.merge(tree_path: Array.new(30) { {name: "Page", path:} })
    assert_includes(render(data, width: 80), "  │  %Page\n  │    #{path}")
    assert_includes(render(data, width: 120), "  │  %Page  #{path}")
  end

  def test_hash_is_serializable
    hash = JSON.parse(JSON.generate(event.to_hash))

    assert_equal("mayu.render_error", hash["type"])
    assert_equal("app:/pages/+page.haml", hash["component"])
    assert_equal("RuntimeError", hash["error"])
    assert_equal(2, hash["hidden_frames"])
    assert_equal(1, hash["backtrace"].length)
    assert_equal(
      [
        {"name" => "#document"},
        {"name" => "Html", "component" => true},
        {"name" => "html"},
        {"name" => "body"},
        {"name" => "Layout", "component" => true, "path" => "app:/pages/+layout.haml"},
        {"name" => "main"},
        {"name" => "Page", "component" => true, "path" => "app:/pages/+page.haml"}
      ],
      hash["tree_path"]
    )
  end

  private

  def render(data, width: 80, verbose: false)
    stream = StringIO.new
    Console::Terminal::Formatter::MayuRenderError
      .new(Console::Terminal::XTerm.new(stream))
      .format(data, stream, width:, verbose:)
    stream.string.gsub(/\e\[[\d;]*m/, "")
  end

  def event
    error = RuntimeError.new("boom")
    error.set_backtrace(
      [
        "/app/app/pages/+page.haml:3:in 'Mayu::ModuleNamespace::Mod[\"app:/pages/+page.haml\"]::Exports::Page#render'",
        "/app/vendor/bundle/ruby/4.0.0/gems/async-2.45.1/lib/async/task.rb:9:in 'run'",
        "/app/gems/mayu-live/lib/mayu/runtime/vnodes/vcomponent.rb:1:in 'update'"
      ]
    )

    Mayu::Runtime::RenderErrorEvent.for(
      error,
      component: Page.new,
      provider: Provider.new,
      tree_path: [
        {name: "#document"},
        {name: "Html", path: "(internal)::Mayu::Runtime::VNodes::InternalComponents::Html"},
        {name: "html"},
        {name: "body"},
        {name: "Layout", path: "/app/app/pages/+layout.haml"},
        {name: "main"},
        {name: "Page", path: "/app/app/pages/+page.haml"}
      ],
      root: "/app"
    )
  end
end
