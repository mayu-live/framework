# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "async/queue"

require_relative "command_collector"
require_relative "../commands"

module Mayu
  module Runtime
    module VNodes
      class Updater
        Navigation = Data.define(:id)
        Synchronization = Data.define(:completion)
        # A command that must reach the client after the DOM updates queued
        # before it, such as a browser action from a callback.
        Command = Data.define(:command)
        # Sends the browser the whole page, as it is after this pass.
        Resync = Data.define

        attr_reader :queue, :task, :output_queue

        def initialize(output_queue)
          @queue = Async::Queue.new
          @output_queue = output_queue
          @task = nil
          @engine = nil
          # The updates that paused during a view transition, see
          # #update_nodes_completely. Nil the rest of the time.
          @paused_updates = nil
        end

        def start(parent_task: Async::Task.current, engine: nil)
          @engine = engine
          @task =
            parent_task.async do
              loop do
                work_items = [@queue.dequeue]
                work_items << @queue.dequeue until @queue.empty?

                # A pass changes the tree as it goes and queues its commands
                # at the end. Stopped in between, where a render waits for
                # something, it would leave the tree ahead of what the
                # browser is ever sent. So a pass that has begun finishes.
                Async::Task.current.defer_cancel { process(work_items) }

                # Work queued during the pause is coalesced into the next pass.
                if (interval = @engine&.update_interval)
                  Async::Task.current.sleep(interval)
                end

                Fiber.scheduler.yield
              end
            end
        end

        # Returns once the pass that was running, if any, has queued its
        # commands.
        def stop
          task = @task
          @task = nil
          return unless task

          task.stop
          task.wait unless task.current?
        end

        # Processes queued work in the current fiber until the queue is
        # empty, including chunks that paused updates enqueue for later.
        # Used after #stop, so that the browser receives every update
        # before the session state is serialized.
        def drain
          until @queue.empty?
            work_items = []
            work_items << @queue.dequeue until @queue.empty?
            process(work_items)
          end
        end

        def enqueue(vnode)
          if @paused_updates && vnode.is_a?(VChildren)
            @paused_updates << vnode
          else
            @queue.enqueue(vnode)
          end
        end

        def synchronize
          synchronization = Synchronization[Async::Queue.new]
          @queue.enqueue(synchronization)
          synchronization.completion.dequeue
        end

        private

        def process(work_items)
          command_collector = CommandCollector.new
          navigations = []
          trailing_commands = []
          synchronizations = []
          resync = false
          updates = {}

          work_items.each do |item|
            if item.is_a?(Synchronization)
              synchronizations << item
            elsif item.is_a?(Navigation)
              navigations << item
            elsif item.is_a?(Command)
              trailing_commands << item.command
            elsif item.is_a?(Resync)
              resync = true
            else
              updates[item] ||= nil
            end
          end

          if updates.each_key.any? { view_transition_pending?(it) }
            update_nodes_completely(updates, command_collector)
          else
            update_nodes(updates, command_collector)
          end

          # Listener registration is committed only after every update in
          # this batch (including any error-boundary recovery) has settled.
          @engine&.root&.flush_listener_index!

          head_commands = []
          if @engine&.head_dirty?
            head_collector = CommandCollector.new
            @engine.flush_head(head_collector)
            head_commands = head_collector.commands
          end
          @engine&.flush_dirty_elements(command_collector)

          commands = command_collector.commands
          navigation_id = navigations.last&.id
          navigation_completion = nil
          if navigation_id
            navigation_completion = Commands::NavigationComplete[navigation_id]
          end
          transition_nodes =
            updates.keys.select { view_transition_pending?(it) }

          if resync
            # The page carries everything this pass changed, so its DOM
            # commands are not sent, and nothing is left to transition. Its
            # other commands, such as an error to show, still are.
            updates.keys.each do |node|
              node.instance_variable_set(:@__view_transition_pending, nil)
            end
            commands =
              @engine.resync_commands +
              commands.reject { Commands::DOM_COMMANDS.include?(it.class) }
            commands << navigation_completion if navigation_completion
            commands.concat(trailing_commands)
            @engine.enqueue_batch(Batch[commands])
          elsif transition_nodes.any?
            # A head update can replace the stylesheet that styles the
            # transition pseudo-elements. Apply it before the browser
            # captures the old state, rather than inside the callback.
            @engine.enqueue_batch(Batch[head_commands]) unless head_commands.empty?

            transitions =
              transition_nodes.map do |node|
                node.instance_variable_get(:@__view_transition_pending)
              end
            transition_types = transitions.flat_map { it[:types] }.uniq
            transition_scope = transitions.filter_map { it[:scope] }.first
            updates.keys.each do |node|
              node.instance_variable_set(:@__view_transition_pending, nil)
            end

            unless commands.empty?
              @engine.enqueue_batch(
                Batch[
                  [
                    Commands::ViewTransition[
                      Batch[commands],
                      transition_types,
                      transition_scope
                    ]
                  ]
                ]
              )
            end
            @engine.enqueue_command(navigation_completion) if navigation_completion
            @engine.enqueue_batch(Batch[trailing_commands]) unless trailing_commands.empty?
          else
            commands = head_commands + commands
            commands << navigation_completion if navigation_completion
            commands.concat(trailing_commands)
            @engine.enqueue_batch(Batch[commands]) unless commands.empty?
          end

          synchronizations.each do |synchronization|
            @engine.enqueue_batch(
              Batch[[], completion: synchronization.completion]
            )
          end
        end

        # Updates that pause when they exceed the update budget normally
        # resume in a later pass. The browser animates a view transition to
        # the state its commands leave the page in, so here they resume in the
        # same pass, and everything is sent together. Other fibers still get
        # to run in between.
        def update_nodes_completely(updates, command_collector)
          @paused_updates = []
          update_nodes(updates, command_collector)

          until @paused_updates.empty?
            Fiber.scheduler.yield
            paused = @paused_updates
            @paused_updates = []
            update_nodes(paused.to_h { [it, nil] }, command_collector)
          end
        ensure
          @paused_updates = nil
        end

        def update_nodes(updates, command_collector)
          updates.each do |node, descriptor|
            next if node.removed?
            checkpoint = command_collector.checkpoint
            begin
              if descriptor
                node.update(command_collector, descriptor)
              else
                node.update(command_collector)
              end
            rescue VComponent::UnhandledRenderError => e
              @engine&.root&.resolve_render_error(
                command_collector,
                e,
                checkpoint
              )
            end
          end
        end

        def view_transition_pending?(node) =
          !node.instance_variable_get(:@__view_transition_pending).nil?
      end
    end
  end
end
