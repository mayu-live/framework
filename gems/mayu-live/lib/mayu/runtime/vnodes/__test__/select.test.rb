# frozen_string_literal: true

require_relative "test_helpers"

class Mayu::Runtime::VNodes::SelectTest < Minitest::Test
  include Mayu::Runtime::VNodes::TestHelpers

  def build(select)
    Mayu::Runtime::Engine.new(H[:body, select], metrics: NullMetrics.new)
  end

  def test_the_value_selects_an_option
    engine = build(H[:select, H[:option, "Small", value: 24], H[:option, "Large", value: 48], value: 48])

    assert_includes(
      render_html(engine.root),
      %(<select><option value="24">Small</option><option value="48" selected="selected">Large</option></select>)
    )
  end

  def test_options_in_groups_and_options_without_a_value
    engine = build(H[:select, H[:optgroup, H[:option, "One"], H[:option, " Two  words "], label: "Group"], value: "Two words"])

    assert_equal(1, render_html(engine.root).scan("selected=").length)
    assert_includes(render_html(engine.root), %(<option selected="selected"> Two  words </option>))
  end

  def test_an_empty_value_selects_the_empty_option
    engine = build(H[:select, H[:option, "All", value: ""], H[:option, "Some", value: "some"], value: ""])

    assert_includes(render_html(engine.root), %(<option value="" selected="selected">All</option>))
  end

  def test_nothing_is_selected_without_a_value
    [H[:select, H[:option, "A", value: "a"]], H[:select, H[:option, "A", value: "a"], value: nil], H[:select, H[:option, "A", value: "a"], value: "b"]].each do |select|
      refute_includes(render_html(build(select).root), "selected")
    end
  end

  def test_both_html_writers_match
    engine = build(H[:select, H[:option, "A", value: "a"], value: "a"])
    element = find_element(engine.root, :select)
    out = StringIO.new
    element.write_html_with_id_tree(out, [])

    assert_equal(%(<select><option value="a" selected="selected">A</option></select>), out.string)
  end

  def test_the_value_is_patched_after_the_options
    engine = build(H[:select, H[:option, "A", value: "a"], value: "a"])
    element = find_element(engine.root, :select)
    option = find_element(engine.root, :option)
    collector = Mayu::Runtime::VNodes::CommandCollector.new
    element.update(collector, H[:select, H[:option, "A", value: "b"], value: "b"])

    set_attribute = Mayu::Runtime::Commands::SetAttribute
    assert_equal(
      [set_attribute[option.dom_id, :value, "b"], set_attribute[element.dom_id, :value, "b"]],
      collector.commands.grep(set_attribute)
    )
  end
end
