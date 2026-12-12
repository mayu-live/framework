# frozen_string_literal: true

require "minitest/autorun"

require_relative "base"

class Mayu::Component::BrowserTest < Minitest::Test
  def setup
    @actions = []
    @browser =
      Mayu::Component::Browser.new(
        ->(name, args) { @actions << [name, args] },
        ->(name, args) { (@requests ||= []) << [name, args] and @answer }
      )
  end

  def test_navigate_pushes_by_default
    @browser.navigate("?page=2")

    assert_equal([["navigate", ["?page=2", false]]], @actions)
  end

  def test_navigate_can_replace_the_history_entry
    @browser.navigate("/demos", replace: true)

    assert_equal([["navigate", ["/demos", true]]], @actions)
  end

  def test_navigate_can_request_a_document
    @browser.navigate("/handler", document: true, replace: true)
    assert_equal([["navigate", ["/handler", true, true]]], @actions)
  end

  def test_navigate_requires_a_string_href
    assert_raises(ArgumentError) { @browser.navigate(:demos) }
    assert_empty(@actions)
  end

  def test_alert_sends_the_message_as_a_string
    @browser.alert(42)

    assert_equal([["alert", ["42"]]], @actions)
  end

  def test_confirm_asks_and_returns_the_answer_as_a_boolean
    @answer = true
    assert_equal(true, @browser.confirm(:sure?))
    @answer = nil
    assert_equal(false, @browser.confirm("Sure?"))

    assert_equal([["confirm", ["sure?"]], ["confirm", ["Sure?"]]], @requests)
  end

  def test_prompt_asks_and_returns_the_text_or_nil
    @answer = "Mayu"
    assert_equal("Mayu", @browser.prompt("Name?", :you))
    @answer = ""
    assert_equal("", @browser.prompt("Name?"))
    @answer = nil
    assert_nil(@browser.prompt("Name?"))
    @answer = true
    assert_nil(@browser.prompt("Name?"))

    assert_equal(["prompt", ["Name?", "you"]], @requests.first)
    assert_equal(["prompt", ["Name?", ""]], @requests.last)
  end

  def test_unmounted_components_cannot_use_browser_actions
    component = Mayu::Component::Base.new

    error = assert_raises(RuntimeError) { component.send(:browser).alert("hi") }
    assert_match(/browser\.alert can only be called once the component is mounted/, error.message)
  end
end
