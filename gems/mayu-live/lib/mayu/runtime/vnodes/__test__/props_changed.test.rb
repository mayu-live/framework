# frozen_string_literal: true

require_relative "test_helpers"

class Mayu::Runtime::VNodes::PropsChangedTest < Minitest::Test
  include Mayu::Runtime::VNodes::TestHelpers

  Engine = Mayu::Runtime::Engine

  class Probe < Mayu::Component::Base
    attr_reader :renders, :calls

    def initialize
      @renders = []
      @calls = []
      @__state[:size] = @__props[:size]
    end

    def should_update?(next_props)
      !next_props[:skip]
    end

    def props_changed(prev_props)
      @calls << [prev_props[:size], @__props[:size]]
      raise "hook failed" if @__props[:fail]
      @__state[:size] = @__props[:size]
    end

    def render
      @renders << @__state[:size]
      H[:div, "#{@__props[:size]}:#{@__state[:size]}"]
    end
  end

  def build(descriptor)
    engine = Engine.new(descriptor, metrics: NullMetrics.new)
    enqueued = []
    engine.define_singleton_method(:enqueue_update) { |vnode| enqueued << vnode }
    node = find_component(engine.root, Probe)
    [engine, node, node.instance_variable_get(:@instance), enqueued]
  end

  def test_derived_state_renders_in_the_same_update
    engine, _node, probe, enqueued = build(H[:body, H[Probe, size: 1]])

    engine.update(H[:body, H[Probe, size: 2]])

    assert_equal([[1, 2]], probe.calls)
    assert_equal([1, 2], probe.renders)
    assert_includes(render_html(engine.root), "2:2")
    assert_empty(enqueued, "state written by the hook does not queue a render")
  end

  def test_not_called_on_mount_equal_props_or_local_rerenders
    engine, node, probe, _enqueued = build(H[:body, H[Probe, size: 1]])

    engine.update(H[:body, H[Probe, size: 1]])
    node.update(Mayu::Runtime::VNodes::CommandCollector.new)

    assert_empty(probe.calls)
  end

  def test_state_written_by_the_hook_renders_even_when_should_update_skips
    engine, _node, probe, _enqueued = build(H[:body, H[Probe, size: 1]])

    engine.update(H[:body, H[Probe, size: 1, skip: true]])
    assert_equal([[1, 1]], probe.calls)
    assert_equal([1], probe.renders, "an unchanged state write keeps the skip")

    engine.update(H[:body, H[Probe, size: 2, skip: true]])
    assert_equal([1, 2], probe.renders)
  end

  def test_hook_errors_use_component_error_handling
    _engine, node, _probe, _enqueued = build(H[:body, H[Probe, size: 1]])

    error = assert_raises(Mayu::Runtime::VNodes::VComponent::UnhandledRenderError) do
      node.update(Mayu::Runtime::VNodes::CommandCollector.new, H[Probe, size: 2, fail: true])
    end
    assert_equal("hook failed", error.error.message)
    assert_same(node, error.component)
  end

  def test_state_writes_after_the_hook_queue_renders_again
    _engine, _node, probe, enqueued = build(H[:body, H[Probe, size: 1]])

    probe.instance_variable_get(:@__state)[:size] = 5

    assert_equal(1, enqueued.size)
  end
end
