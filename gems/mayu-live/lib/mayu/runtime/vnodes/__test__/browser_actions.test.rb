#!/usr/bin/env -S ruby -rbundler/setup
# frozen_string_literal: true

require_relative "test_helpers"

class Mayu::Runtime::VNodes::BrowserActionsTest < Minitest::Test
  include Mayu::Runtime::VNodes::TestHelpers

  class AlertProbe < Mayu::Component::Base
    def initialize
      @count = 0
    end

    def handle_alert
      @count += 1
      rerender!
      browser.alert("Count: #{@count}")
    end

    def render
      H[:span, @count.to_s]
    end
  end

  def test_browser_actions_follow_the_dom_updates_queued_before_them
    run_engine(H[:body, H[AlertProbe]]) do |engine|
      component = find_component(engine.root, AlertProbe)
      instance = component.instance_variable_get(:@instance)

      wait_until { instance.respond_to?(:rerender!) }

      instance.handle_alert

      batch = Async::Task.current.with_timeout(0.5) { engine.dequeue_batch }
      commands = batch.commands

      set_text =
        commands.index { it.is_a?(Mayu::Runtime::Commands::SetTextContent) }
      action =
        commands.index { it.is_a?(Mayu::Runtime::Commands::BrowserAction) }

      refute_nil(set_text)
      refute_nil(action)
      assert_operator(set_text, :<, action)
      assert_equal("alert", commands[action].name)
      assert_equal(["Count: 1"], commands[action].args)
    end
  end

  class ConfirmProbe < Mayu::Component::Base
    attr_reader :answers

    def initialize
      @answers = []
    end

    def handle_delete
      @answers << browser.confirm("Delete?")
      rerender!
    end

    def render
      browser.confirm("While rendering?") if @answers.include?(:render)
      H[:span, @answers.inspect]
    end
  end

  # The next browser action the engine sends, skipping other batches.
  def next_action(engine)
    Async::Task.current.with_timeout(0.5) do
      loop do
        action = engine.dequeue_batch.commands.grep(Mayu::Runtime::Commands::BrowserAction).first
        return action if action
      end
    end
  end

  def confirm_probe(engine)
    component = find_component(engine.root, ConfirmProbe)
    instance = component.instance_variable_get(:@instance)
    wait_until { instance.respond_to?(:rerender!) }
    instance
  end

  def test_confirm_waits_for_the_browsers_answer
    run_engine(H[:body, H[ConfirmProbe]]) do |engine|
      instance = confirm_probe(engine)

      handler = Async { instance.handle_delete }
      action = next_action(engine)

      assert_equal("confirm", action.name)
      id, message = action.args
      assert_equal("Delete?", message)
      assert_empty(instance.answers)

      # An answer to something else changes nothing.
      engine.browser_reply("other", true)
      engine.browser_reply(id, true)
      handler.wait

      assert_equal([true], instance.answers)

      handler = Async { instance.handle_delete }
      engine.browser_reply(next_action(engine).args.first, false)
      handler.wait

      assert_equal([true, false], instance.answers)
    end
  end

  # The batch that asked may never have reached the browser.
  def test_a_resync_asks_again_what_has_not_been_answered
    run_engine(H[:body, H[ConfirmProbe]]) do |engine|
      instance = confirm_probe(engine)

      handler = Async { instance.handle_delete }
      action = next_action(engine)

      assert_includes(engine.resync_commands, action)

      engine.browser_reply(action.args.first, true)
      handler.wait

      refute_includes(engine.resync_commands, action)
    end
  end

  def test_confirm_can_not_be_called_while_rendering
    run_engine(H[:body, H[ConfirmProbe]]) do |engine|
      instance = confirm_probe(engine)

      instance.answers << :render
      instance.rerender!

      batch = Async::Task.current.with_timeout(0.5) { engine.dequeue_batch }
      error = batch.commands.grep(Mayu::Runtime::Commands::RenderError).first

      assert_includes(error.message, "can't be called while rendering")
    end
  end
end
