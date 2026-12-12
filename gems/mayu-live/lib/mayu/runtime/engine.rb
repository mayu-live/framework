# frozen_string_literal: true

#
# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "async/queue"
require "async/condition"
require "securerandom"
require "stringio"

require_relative "vnodes/vdocument"
require_relative "vnodes/updater"
require_relative "vnodes/command_collector"
require_relative "commands"
require_relative "marshalling"
require_relative "../session/context"
require_relative "ref"
require_relative "restore_report"
require_relative "state_update_warning_event"
require_relative "dom_nesting_warning_event"

module Mayu
  module Runtime
    class Engine
      RENDER_TOKEN_KEY = :__mayu_render_token

      # An action the browser has yet to answer, and where its answer goes.
      BrowserRequest = Data.define(:command, :answer)
      RENDER_GATE_INTERNAL_PATHS =
        [
          __FILE__,
          File.expand_path("vnodes/vcomponent.rb", __dir__),
          File.expand_path("../component/base.rb", __dir__),
          File.expand_path("../component/state.rb", __dir__)
        ].freeze

      attr_reader :runtime_js,
        :root,
        :output_queue,
        :metrics,
        :update_budget,
        :module_provider,
        :render_exceptions,
        # What happened to each component when this engine was restored
        # from a transfer. Nil for an engine that was not.
        :restore_report
      attr_writer :metrics
      attr_writer :update_budget
      attr_writer :module_provider
      attr_writer :render_exceptions
      # Development only. Elements check their nesting as they are created.
      attr_accessor :validate_dom_nesting
      alias_method :validate_dom_nesting?, :validate_dom_nesting

      # Seconds the updater waits after each pass, or nil to run as soon as
      # there is work. Set while the page is hidden.
      attr_accessor :update_interval
      # Called when a component raises Mayu::NotFound in a live page. Returns
      # the descriptor for the closest not-found view, or nil to treat the
      # NotFound like any other render error. Set by the session after the
      # engine is built or restored, since a Method cannot be marshalled.
      attr_accessor :not_found_handler
      # Called with the error and the component vnode when a component's
      # task, mount, did_update or event handler raises. The error is still
      # logged or shown as before; tests set this to fail the test.
      attr_accessor :component_error_handler
      alias_method :render_exceptions?, :render_exceptions

      def initialize(
        descriptor,
        metrics:, runtime_js: nil,
        update_budget: 30,
        module_provider: nil,
        render_exceptions: true,
        validate_dom_nesting: false,
        stylesheets: [],
        scripts: [],
        session_context: {}
      )
        @session_context = Session::Context.snapshot(session_context)
        @runtime_js = runtime_js
        @metrics = metrics
        @update_budget = update_budget
        @module_provider = module_provider
        @render_exceptions = render_exceptions
        @validate_dom_nesting = validate_dom_nesting
        @vnode_id_sequence = 0
        @output_queue = Async::Queue.new
        @update_interval = nil
        @not_found_handler = nil
        @component_error_handler = nil
        @force_render = 0
        initialize_render_gate
        @updater = VNodes::Updater.new(@output_queue)
        @dirty_elements = Set.new
        @pending_custom_elements = Set.new
        @refs = {}
        @root =
          VNodes::VDocument.new(
            descriptor,
            parent: nil,
            engine: self,
            stylesheets:,
            scripts:
          )
        @pending_custom_elements.each do |custom_element|
          @root.add_custom_element(custom_element)
        end
        @pending_custom_elements.clear
        @root.rebuild_listener_index!
      end

      attr_reader :session_context

      def marshal_dump
        [
          @runtime_js,
          @root,
          @update_budget,
          @render_exceptions,
          @vnode_id_sequence,
          @session_context
        ]
      end

      def marshal_load(a)
        @session_context = Session::Context.snapshot((a.length == 6) ? a.pop : {})
        case a
        in [runtime_js, root, update_budget, render_exceptions, vnode_id_sequence]
          @runtime_js = runtime_js
          @root = root
          @update_budget = update_budget
          @render_exceptions = render_exceptions
          @vnode_id_sequence = vnode_id_sequence
        in [runtime_js, root, update_budget, render_exceptions]
          @runtime_js = runtime_js
          @root = root
          @update_budget = update_budget
          @render_exceptions = render_exceptions
          @vnode_id_sequence = 0
        end
        @render_exceptions = true if @render_exceptions.nil?
        @validate_dom_nesting = false
        @output_queue = Async::Queue.new
        @update_interval = nil
        @not_found_handler = nil
        @component_error_handler = nil
        @force_render = 0
        initialize_render_gate
        @updater = VNodes::Updater.new(@output_queue)
        @dirty_elements = Set.new
        @refs = {}
        @restore_report = RestoreReport.new
        @root.rehydrate(parent: nil, engine: self)
      end

      def dump
        with_component_resolver { Marshal.dump(self) }
      end

      def dump!
        stop
        finish_updates!
        dump
      end

      def self.restore(data, metrics: nil, module_provider: nil)
        if module_provider&.respond_to?(
          :component_resolver
        )
          resolver =
            module_provider.component_resolver
        end
        engine =
          Marshalling.with_component_resolver(resolver) { Marshal.load(data) }
        engine.metrics = metrics if metrics
        engine.module_provider = module_provider
        engine
      end

      def self.restore!(data, metrics: nil, module_provider: nil)
        engine = restore(data, metrics:, module_provider:)
        engine.start
        engine
      end

      def task
        @updater.task
      end

      def replace_route_assets(stylesheets:, scripts:)
        @root.replace_route_assets(stylesheets:, scripts:)
      end

      def not_found_descriptor
        @not_found_handler&.call
      end

      def component_error(error, vnode)
        @component_error_handler&.call(error, vnode)
      end

      def start
        @updater.start(engine: self)
        @root.start
        # Components that were started over after a transfer render against
        # the restored tree, which is what the browser shows.
        @restore_report&.vnodes_to_update&.each { enqueue_update(it) }
        # Refs restored from state that nothing rendered are not needed to
        # match copies any more.
        @refs.select! { |_id, ref| ref.attached? }
      end

      def stop
        @root.stop
        @updater.stop
        @task&.stop
      end

      # Runs queued updates to completion after #stop, ignoring the update
      # budget. A paused update is not serialized, so it must finish, and its
      # commands must be queued, before the state is dumped for a transfer.
      # Rerenders requested meanwhile are dropped, so a component that
      # rerenders while rendering cannot keep the drain going.
      def finish_updates!
        update_budget = @update_budget
        @update_budget = nil
        @finishing_updates = true
        @updater.drain
      ensure
        @update_budget = update_budget
        @finishing_updates = false
      end

      def enqueue_update(vnode)
        # Only the remaining chunks of paused updates may run while updates
        # are finishing.
        return if @finishing_updates && !vnode.is_a?(VNodes::VChildren)

        @updater.enqueue(vnode)
      end

      # Vnode IDs only need to be unique within an engine: one engine owns one
      # browser-side node map. Base 36 keeps long-lived sessions compact while
      # the prefix keeps IDs distinguishable from legacy random IDs.
      def next_vnode_id
        @vnode_id_sequence += 1
        @vnode_id_sequence.to_s(36).prepend("v").freeze
      end

      def synchronize
        @updater.synchronize
      end

      # A vnode handed the very descriptor object it already holds has nothing
      # new to show, unless a context provider above it changed its values:
      # consumers read context while rendering, so the provider runs its
      # subtree's update inside this block to make every component render.
      def force_render
        @force_render += 1
        yield
      ensure
        @force_render -= 1
      end

      def force_render?
        @force_render > 0
      end

      # Marks component rendering on the current fiber. Other fibers wait for
      # the outermost render to complete before they mutate component state.
      def with_render_gate
        previous_token = Thread.current[RENDER_TOKEN_KEY]
        outermost_render = @render_depth.zero?
        @render_depth += 1
        if outermost_render
          @render_fiber = Fiber.current
          @render_warnings.clear
        end
        Thread.current[RENDER_TOKEN_KEY] = @render_token
        yield
      ensure
        Thread.current[RENDER_TOKEN_KEY] = previous_token
        @render_depth -= 1
        if @render_depth.zero?
          @render_fiber = nil
          @render_finished.signal
        end
      end

      def wait_for_render_completion
        return unless @render_depth.positive?
        return if rendering_in_current_fiber?

        @render_finished.wait while @render_depth.positive?
      end

      def state_update_during_render?(component)
        return false unless rendering_in_current_fiber?
        return true unless @render_warnings.add?(component)

        location = caller_locations.find do |candidate|
          !RENDER_GATE_INTERNAL_PATHS.include?(candidate.absolute_path || candidate.path)
        end
        return true unless location

        event =
          StateUpdateWarningEvent.for(
            component,
            path: location.path,
            line: location.lineno,
            provider: module_provider
          )
        Console.logger.warn(component, event:)
        true
      end

      # Logs each message once per component, since a component renders the
      # same elements every time.
      def warn_dom_nesting(component, message, tree_path: [], invalid_tag: nil)
        @dom_nesting_warnings ||= Set.new
        return unless @dom_nesting_warnings.add?([component, message])

        event =
          DOMNestingWarningEvent.for(
            component&.tree_path&.last,
            message:,
            tree_path:,
            invalid_tag:,
            provider: module_provider
          )
        Console.logger.warn(component || self, event:)
      end

      def callback(id, payload, settle_id: nil, execution_guard: nil)
        @root.call_listener(id, payload, settle_id:, execution_guard:)
      end

      # Answers a callback that carried a settle id. Like browser actions, the
      # answer follows the DOM updates queued before it, so it reaches the
      # client after the patches from the handler's final state.
      def settle_callback(settle_id, ok)
        enqueue_after_updates(
          if ok
            Commands::CallbackComplete[settle_id]
          else
            Commands::CallbackFailed[settle_id]
          end
        )
      end

      def add_custom_element(custom_element)
        if @root
          @root.add_custom_element(custom_element)
        else
          @pending_custom_elements.add(custom_element)
        end
      end

      def flush_head(commands)
        @root.flush_head(commands)
      end

      def head_dirty?
        @root.head_dirty?
      end

      def register_dirty_element(element)
        @dirty_elements.add(element)
      end

      def register_dirty_listener_element(element)
        @root&.mark_listener_index_dirty(element)
      end

      def flush_dirty_elements(commands)
        return if @dirty_elements.empty?
        @dirty_elements.each do |element|
          next if element.removed?
          element.emit_replace_children(commands)
        end
        @dirty_elements.clear
      end

      def dequeue_batch
        @output_queue.dequeue
      end

      def render
        out = StringIO.new
        @root.write_html(out)
        out.tap(&:rewind).read
      end

      def dom_id_tree
        @root.dom_id_tree
      end

      # The page as the vnode tree has it now, without updating anything, and
      # what the browser needs to adopt it: the ids, the listeners, the
      # modules of its custom elements, and the questions it has yet to answer. A script the browser gets this way
      # does not run, and the command that named the module may be among the
      # batches this page stands in for.
      def resync_commands
        out = StringIO.new
        @root.write_current_html(out)

        [
          Commands::Resync[out.string, dom_id_tree],
          *custom_element_commands,
          *listener_commands,
          # The batch that asked may be among those this page stands in for.
          # The browser shows a request it has seen already only once.
          *(@browser_requests || {}).each_value.map(&:command)
        ]
      end

      def custom_element_commands
        @root.custom_elements.map do
          Commands::RegisterCustomElement[it.name, it.path]
        end
      end

      # Sends the browser the whole page, after the updates queued before
      # this and in place of their DOM commands.
      def resync
        if @updater&.task
          @updater.enqueue(VNodes::Updater::Resync.new)
        else
          enqueue_batch(Batch[resync_commands])
        end
      end

      # Every batch that is waiting to be sent, which nobody will dequeue.
      def take_queued_batches
        batches = []
        batches << @output_queue.dequeue until @output_queue.empty?
        batches
      end

      # Yields every vnode, parents before their children.
      def traverse(&)
        @root.traverse(&)
      end

      def listener_commands
        @root.listener_commands
      end

      def styles
        @root.styles
      end

      def update(descriptor)
        @root.update(VNodes::NullCommandCollector.new, descriptor)
      end

      def same_descriptor?(left, right)
        return true if Descriptors.same?(left, right)
        return false unless left.is_a?(Descriptors::Element)
        return false unless right.is_a?(Descriptors::Element)
        return false unless left.key == right.key

        left_identity = component_identity(left.type)
        left_identity && left_identity == component_identity(right.type)
      end

      # The copies of attached refs in the migrated state are swapped for the
      # refs themselves, so the new instance can use them right away.
      def migrate_component_state(state)
        with_component_resolver do
          dumped = Marshalling.dump_value(state)
          loaded =
            Marshal.load(
              Marshal.dump(dumped),
              ->(object) { object.is_a?(Ref) ? @refs.fetch(object.id, object) : object }
            )
          Marshalling.load_value(loaded)
        end
      end

      # The one Ref for `ref`'s id. A restore loads the rendered tree and each
      # component's state separately, and every copy of a ref they contain is
      # replaced with the first one loaded, so they all point at the same
      # target.
      def canonical_ref(ref)
        @refs[ref.id] ||= ref
      end

      def attach_ref(ref, node)
        ref = canonical_ref(ref)
        ref.__attach(node)
        ref
      end

      def detach_ref(ref, node)
        ref.__detach(node)
        @refs.delete(ref.id) unless ref.attached?
      end

      def rebind_component_instance(vnode_id, instance)
        @root.rebind_component_instance(vnode_id, instance)
      end

      def refresh(descriptor)
        if @updater&.task
          @root.assign_descriptor(descriptor)
          enqueue_update(@root)
        else
          update(descriptor)
        end
      end

      def navigate(descriptor, navigation_id:)
        if @updater&.task
          @root.assign_descriptor(descriptor)
          enqueue_update(@root)
          @updater.enqueue(VNodes::Updater::Navigation.new(navigation_id))
        else
          update(descriptor)
          enqueue_command(Commands::NavigationComplete[navigation_id])
        end
      end

      # Browser actions reach the client after the DOM updates that were
      # queued before them.
      def browser_action(name, args)
        enqueue_after_updates(Commands::BrowserAction[name, args])
      end

      # Sends the browser an action that it answers, and waits for the
      # answer. The action goes out as `[id, *args]`, and the answer comes
      # back in a Reply event with that id.
      def browser_request(name, args)
        if rendering_in_current_fiber?
          raise "browser.#{name} waits for the user, so it can't be called while rendering"
        end

        id = SecureRandom.alphanumeric(16)
        request = BrowserRequest[Commands::BrowserAction[name, [id, *args]], Async::Queue.new]
        (@browser_requests ||= {})[id] = request
        enqueue_after_updates(request.command)
        request.answer.dequeue
      ensure
        @browser_requests&.delete(id)
      end

      # The browser's answer to a request. One for a request nobody waits
      # for any more, such as after a transfer, is dropped.
      def browser_reply(id, value)
        @browser_requests&.[](id)&.answer&.enqueue(value)
      end

      # Calls a method on the element with this DOM id, through
      # `ref.current`, after the DOM updates queued before it.
      def element_call(id, method, args)
        enqueue_after_updates(Commands::ElementCall[id, method, args])
      end

      def enqueue_command(command)
        enqueue_batch(Batch[[command]])
      end

      def enqueue_batch(batch)
        unless batch.is_a?(Batch)
          raise ArgumentError, "Expected #{Batch}, got #{batch.class}"
        end

        @output_queue.enqueue(batch.validate!)
      end

      def ping(timestamp)
        enqueue_command(Commands::Pong[timestamp])
      end

      private

      def enqueue_after_updates(command)
        if @updater&.task
          @updater.enqueue(VNodes::Updater::Command.new(command))
        else
          enqueue_command(command)
        end
      end

      def initialize_render_gate
        @render_depth = 0
        @render_token = Object.new
        @render_finished = Async::Condition.new
        @render_warnings = Set.new
        @render_fiber = nil
      end

      def rendering_in_current_fiber?
        @render_depth.positive? &&
          @render_fiber.equal?(Fiber.current) &&
          Thread.current[RENDER_TOKEN_KEY].equal?(@render_token)
      end

      def component_identity(type)
        return unless Marshalling.component_class?(type)

        if @module_provider&.respond_to?(
            :component_resolver
          )
          resolver =
            @module_provider.component_resolver
        end
        reference = resolver&.dump_component_class(type)
        return unless reference&.filename

        [reference.filename, reference.class_name]
      end

      def with_component_resolver(&)
        if @module_provider&.respond_to?(
          :component_resolver
        )
          resolver =
            @module_provider.component_resolver
        end
        Marshalling.with_component_resolver(resolver, &)
      end
    end
  end
end
