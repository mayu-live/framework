# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "async/queue"
require_relative "base"
require_relative "command_collector"
require_relative "title_resolver"
require_relative "vcomponent"
require_relative "../render_error"
require_relative "../../not_found"
require_relative "internal_components/html"
require_relative "internal_components/head"

module Mayu
  module Runtime
    module VNodes
      class VDocument < Base
        H = Mayu::Runtime::H
        Html = InternalComponents::Html
        Head = InternalComponents::Head

        # High-frequency events where only the latest one matters. Listed in
        # client/protocol.json, which protocol.test.rb checks this against.
        CONTINUOUS_EVENT_TYPES = Set[
          "input",
          "mousemove",
          "pointermove",
          "touchmove",
          "wheel",
          "scroll",
          "drag",
          "dragover"
        ].freeze

        PendingContinuousCall = Struct.new(:queue, :payload, :completion)

        # A handler call waiting in its component's queue. A component that
        # stops cancels the calls it never ran, see VComponent#stop.
        ListenerCall = Data.define(:run, :cancellation) do
          def call = run.call
          def cancel = cancellation.call
        end

        def initialize(
          descriptor,
          parent:,
          engine:,
          stylesheets: [],
          scripts: []
        )
          super(descriptor, parent:, engine:)
          @listeners = {}
          @pending_continuous_calls = {}
          @listener_entries_by_element = {}
          @dirty_listener_elements = Set.new
          @styles = Set.new(stylesheets)
          @scripts = Set.new(scripts)
          @custom_elements = Set.new
          @head = Set.new
          @head_dirty = false
          @html = VComponent.new(init_html, parent: self, engine: @engine)
        end

        def dom_id_tree
          children = []
          @html.collect_id_tree(children)
          DOM::IdNode[@id, "#document", children]
        end

        def tree_path = [{name: "#document"}]

        attr_reader :head, :scripts, :custom_elements

        def update(collector, descriptor = nil)
          checkpoint = collector.checkpoint
          @descriptor = descriptor if descriptor
          @html.update(collector, init_html)
        rescue VComponent::UnhandledRenderError => failure
          resolve_render_error(collector, failure, checkpoint)
        ensure
          flush_listener_index!
        end

        def assign_descriptor(descriptor)
          @descriptor = descriptor
        end

        def add_head(vnode)
          @head_dirty = true if @head.add?(vnode)
        end

        def remove_head(vnode)
          @head_dirty = true if @head.delete?(vnode)
        end

        def mark_head_dirty
          @head_dirty = true
        end

        def replace_route_assets(stylesheets:, scripts:)
          styles = Set.new(stylesheets)
          scripts = Set.new(scripts)
          @head_dirty = true if @styles != styles || @scripts != scripts
          @styles = styles
          @scripts = scripts
        end

        def add_custom_element(custom_element)
          @head_dirty = true if @custom_elements.add?(custom_element)
        end

        # The listener map is a dispatch index, not mutable render state. Keeping
        # it derived from the committed VDOM means an abandoned render cannot
        # retain callbacks which never reached the browser.
        def rebuild_listener_index!
          @listeners.clear
          @listener_entries_by_element.clear
          traverse do |node|
            next unless node.is_a?(VElement)

            index_listener_element(node)
          end
          @dirty_listener_elements.clear
        end

        # Listener changes are collected while a render is in progress and
        # reconciled only after the render (including error recovery) settles.
        # This keeps the dispatch index transactional without walking the
        # entire VDOM after every update.
        def mark_listener_index_dirty(element)
          @dirty_listener_elements.add(element)
        end

        def flush_listener_index!
          return if @dirty_listener_elements.empty?

          dirty_elements = @dirty_listener_elements
          @dirty_listener_elements = Set.new
          dirty_elements.each { |element| index_listener_element(element) }
        end

        # With a settle_id, the client is answered with CallbackComplete or
        # CallbackFailed once the handler has returned or will never run.
        def call_listener(id, payload, settle_id: nil, execution_guard: nil)
          listener =
            @listeners.fetch(id) do
              Console.logger.debug(self, "Ignoring stale listener #{id}")
              @engine.settle_callback(settle_id, false) if settle_id
              return
            end
          if (callback = listener.callback)
            labels = {
              component: component_label_for(callback.component),
              method: callback.method_name
            }
            metrics.callback_events_total.increment(
              labels:
            )
          end

          component = listener.callback&.component
          component&.instance_variable_get(:@__vnode)&.ensure_task
          task = component&.instance_variable_get(:@__vnode_task)
          queue = component&.instance_variable_get(:@__vnode_queue)

          # While a continuous event waits behind a running handler, newer
          # events of the same listener replace its payload instead of
          # queueing up, so the handler runs next with the latest one. A call
          # the client waits for is never merged away.
          pending = nil
          if task && queue && !settle_id &&
              CONTINUOUS_EVENT_TYPES.include?(payload[:eventType])
            queued = @pending_continuous_calls[id]
            if queued&.queue.equal?(queue)
              queued.payload = payload
              return queued.completion
            end

            pending = PendingContinuousCall.new(queue, payload, nil)
            @pending_continuous_calls[id] = pending
          end

          completion = Async::Queue.new
          pending&.completion = completion
          queued_at =
            Process.clock_gettime(Process::CLOCK_MONOTONIC, :float_millisecond)
          run =
            lambda do
              ok = false

              if pending
                @pending_continuous_calls.delete(id) if @pending_continuous_calls[id].equal?(pending)
                payload = pending.payload
              end

              invoke = -> { listener.call(payload) unless execution_guard && !execution_guard.call(payload) }
              if callback
                metrics.callback_queue_duration_ms.observe(
                  Process.clock_gettime(
                    Process::CLOCK_MONOTONIC,
                    :float_millisecond
                  ) - queued_at,
                  labels:
                )
                ok = metrics.update_summary(
                  metrics.callback_handler_duration_ms,
                  labels:
                ) { call_listener_safely(invoke, listener) }
              else
                ok = call_listener_safely(invoke, listener)
              end
            ensure
              # Queued after the updates from the handler's state changes,
              # so the client gets the answer after their patches.
              @engine.settle_callback(settle_id, ok) if settle_id
              completion.enqueue(true)
            end
          cancellation =
            lambda do
              @pending_continuous_calls.delete(id) if pending && @pending_continuous_calls[id].equal?(pending)
              @engine.settle_callback(settle_id, false) if settle_id
              completion.enqueue(true)
            end
          call = ListenerCall.new(run:, cancellation:)

          if task && queue
            queue.enqueue(call)
            component.instance_variable_get(:@__vnode).ensure_handler_task_running
          elsif task
            task.async { call.call }
          else
            call.call
          end

          completion
        end

        def listener_commands
          commands = []
          traverse do |node|
            next unless node.is_a?(VElement)
            node.emit_listeners(commands)
          end
          commands
        end

        def rebind_component_instance(vnode_id, instance)
          @listeners.each_value do |listener|
            listener.rebind_component(vnode_id, instance)
          end
        end

        # Flushing re-walks the tree like #update does, so a component that
        # fails to render here is resolved the same way instead of escaping
        # into the updater and stopping it.
        #
        # The flag is cleared before the walk: the head content was captured
        # by init_html already, so a head node that only appears during the
        # walk belongs to the next flush. Re-registering the existing head
        # nodes along the way does not dirty the head.
        def flush_head(collector)
          return unless @head_dirty

          @head_dirty = false
          checkpoint = collector.checkpoint
          @html.update(collector, init_html)
        rescue VComponent::UnhandledRenderError => failure
          resolve_render_error(collector, failure, checkpoint)
        ensure
          flush_listener_index!
        end

        def head_dirty?
          @head_dirty
        end

        def component_label_for(component)
          label =
            component.class.respond_to?(:module_path) &&
            component.class.module_path
          return label unless label.nil? || label.empty?
          component.class.name
        end

        def start
          @html.start
        end

        def stop
          @html.stop
        end

        def write_html(out)
          update(NullCommandCollector.new)
          write_current_html(out)
        end

        # The document as it is, for a browser that is already showing it.
        def write_current_html(out)
          out << "<!DOCTYPE html>\n"
          @html.write_html(out)
          out << "\n"
        end

        def marshal_dump
          [super, @html, @styles, @scripts, @custom_elements, @listeners]
        end

        def marshal_load(a)
          a => [base, html, styles, scripts, custom_elements, listeners]
          super(base)
          @html = html
          @styles = styles
          @scripts = scripts
          @custom_elements = custom_elements
          @listeners = listeners || {}
          @pending_continuous_calls = {}
          @listener_entries_by_element = {}
          @dirty_listener_elements = Set.new
          @head = Set.new
          @head_dirty = false
        end

        def rehydrate(parent:, engine:, **)
          super

          component_map = {}
          @html.rehydrate(
            parent: self,
            engine: engine,
            document: self,
            component_map:
          )

          rebuild_head_and_listeners(component_map)
          rebuild_listener_index!
        end

        def resolve_render_error(collector, failure, checkpoint)
          if failure.error.is_a?(Mayu::NotFound)
            case render_not_found(collector, checkpoint)
            in true
              return true
            in VComponent::UnhandledRenderError => not_found_failure
              failure = not_found_failure
            in false
              nil
            end
          end

          boundary = failure.component.parent&.closest(VComponent)

          while boundary
            begin
              if boundary.handle_render_error(failure.error)
                collector.rollback(checkpoint)
                begin
                  boundary.recover_render_error(collector)
                  return true
                rescue VComponent::UnhandledRenderError => recovery_failure
                  collector.rollback(checkpoint)
                  failure =
                    VComponent::UnhandledRenderError.new(
                      recovery_failure.error,
                      boundary
                    )
                rescue => error
                  collector.rollback(checkpoint)
                  failure = VComponent::UnhandledRenderError.new(error, boundary)
                end
              end
            rescue => error
              failure = VComponent::UnhandledRenderError.new(error, boundary)
            end

            boundary = boundary.parent&.closest(VComponent)
          end

          emit_render_error(collector, failure.error, failure.component)
          false
        end

        # A component raised NotFound. The whole document is replaced with the
        # closest not-found view, skipping error boundaries: it is navigation,
        # not a failure. Returns false when there is no view to show, so the
        # NotFound is handled like any other render error, or the failure of
        # the not-found view itself when that one does not render either.
        def render_not_found(collector, checkpoint)
          descriptor = @engine.not_found_descriptor
          return false unless descriptor

          collector.rollback(checkpoint)
          @descriptor = descriptor
          @html.update(collector, init_html)
          true
        rescue VComponent::UnhandledRenderError => not_found_failure
          collector.rollback(checkpoint)
          not_found_failure
        end

        def emit_render_error(collector, error, component_vnode)
          component = component_vnode.instance_variable_get(:@instance)
          tree_path = component_vnode.tree_path
          command = render_error_command(error, component, tree_path)
          collector << command if @engine.render_exceptions?
        end

        def traverse(&block)
          @html.traverse(&block)
        end

        private

        def index_listener_element(element)
          if (old_entries = @listener_entries_by_element.delete(element))
            old_entries.each do |id, listener|
              @listeners.delete(id) if @listeners[id].equal?(listener)
            end
          end

          return if element.removed?

          entries = {}
          element.each_listener do |_name, listener|
            next unless listener.callback

            entries[listener.id] = listener
            @listeners[listener.id] = listener
          end
          @listener_entries_by_element[element] = entries unless entries.empty?
        end

        def init_html
          H[Html, init_head, @descriptor]
        end

        def init_head
          H[
            Head,
            runtime_js: @engine.runtime_js,
            styles: @styles,
            scripts: @scripts,
            custom_elements: @custom_elements,
            title: TitleResolver.call(@head),
            descriptors: @head.map(&:children).flatten.compact
          ]
        end

        def rebuild_head_and_listeners(component_map)
          @head.clear

          traverse do |node|
            case node
            when VHead
              @head.add(node)
            when VElement
              node.instance_variable_get(:@attributes).rehydrate_listeners(
                component_map
              )
            end
          end
        end

        def render_error_command(error, component, tree_path = [])
          RenderError.report(
            error,
            component:,
            tree_path:,
            provider: @engine.module_provider,
            with_source: @engine.render_exceptions?
          )
        end

        # Returns whether the handler returned without raising.
        def call_listener_safely(call, listener)
          call.call
          true
        rescue => e
          component = listener.callback&.component
          component_vnode = find_component_vnode(component)
          tree_path = component_vnode ? component_vnode.tree_path : []
          @engine.component_error(e, component_vnode)
          command = render_error_command(e, component, tree_path) if component
          if command && @engine.render_exceptions?
            @engine.enqueue_command(command)
          end
          false
        end

        def find_component_vnode(component)
          return nil unless component
          id = component.instance_variable_get(:@__vnode_id)
          return nil unless id

          found = nil
          traverse do |node|
            if node.is_a?(VComponent) && node.id == id
              found = node
              break
            end
          end
          found
        end
      end
    end
  end
end
