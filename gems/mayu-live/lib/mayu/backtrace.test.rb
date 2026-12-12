#!/usr/bin/env ruby -rbundler/setup
# frozen_string_literal: true

require "minitest/autorun"

require_relative "backtrace"

class Mayu::BacktraceTest < Minitest::Test
  class Provider
    def module_id_for(path)
      raise KeyError, path unless path.start_with?("/app/app/")

      "app:" + path.delete_prefix("/app/app")
    end
  end

  def test_app_frames_are_named_by_module_id_without_the_module_constant
    expected = "app:/Card.haml:3:in 'block in Card#render'"

    ['Mod["app:/Card.haml"]', "Mod_0123456789abcdef01234567"].each do |mod|
      frame = "/app/app/Card.haml:3:in 'block in Mayu::ModuleNamespace::#{mod}::Exports::Card#render'"
      assert_equal(expected, short_frame(frame))
    end
  end

  def test_other_files_keep_their_path
    assert_equal("async-2.45.1/lib/task.rb:9:in 'run'", short_frame("/x/gems/async-2.45.1/lib/task.rb:9:in 'run'"))
    assert_equal("/app/config.rb:1:in 'load'", short_frame("/app/config.rb:1:in 'load'"))
  end

  def test_a_frame_that_does_not_parse_is_unchanged
    assert_equal("somewhere else", short_frame("somewhere else"))
  end

  private

  def short_frame(frame) = Mayu::Backtrace.short_frame(frame, Provider.new)
end
