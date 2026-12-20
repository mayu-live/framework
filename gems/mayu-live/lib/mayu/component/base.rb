# frozen_string_literal: true

#
# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require_relative "../runtime/h"
require_relative "../runtime/ref"
require_relative "css_units"
require_relative "fetch"
require_relative "i18n"
require_relative "browser"
require_relative "../not_found"

module Mayu
  module Component
    class Base
      H = Mayu::Runtime::H
      Ref = Mayu::Runtime::Ref
      NotFound = Mayu::NotFound

      using CSSUnits::Refinements
      include Fetch::Helper
      include I18n::Helper

      def self.module_path = nil

      # Components are labelled by their source path. In development that
      # path is absolute, so it is shown relative to the app root, which is
      # the working directory while the server runs.
      def self.to_s
        path = module_path
        return super if path.nil? || path.empty?
        return path unless File.absolute_path?(path)

        path.delete_prefix("#{Dir.pwd}/")
      end

      def session_context = @__session_context || {}.freeze

      def marshal_dump
        instance_variables
          .reject do |ivar|
            ivar in
              :@__props | :@__context | :@__session_context | :@__children | :@__vnode_id |
                :@__vnode_task | :@__vnode_queue | :@__vnode
          end
          .map { |ivar| [ivar, instance_variable_get(ivar)] }
          .to_h
      end

      def marshal_load(ivars)
        ivars.each { |ivar, value| instance_variable_set(ivar, value) }
      end

      def mount
      end

      def unmount
      end

      # Filters parent-driven prop updates. Local state and forced updates
      # always render; incoming props are committed even when this returns false.
      def should_update?(next_props)
        true
      end

      def render
      end

      # Renders again with the current state. Does nothing before the runtime
      # has taken over the component.
      def rerender! = @__vnode&.schedule_rerender(self)

      attr_reader :__children

      # Klenod's generated slot helper supports frameworks that expose a slot
      # collection through this hook. Mayu keeps the collection on its VDOM
      # descriptor, so this is an adapter rather than a second children model.
      def __slots
        @__children&.slots || {}
      end

      private

      # @__vnode leads to the whole tree, which would drown everything else.
      def instance_variables_to_inspect = instance_variables - [:@__vnode]

      # Components tick with sleep in their mount loops. While the page is
      # hidden the runtime stretches short sleeps to its update interval, so a
      # background tab animates at the pace it renders and no work goes into
      # frames nobody sees. A visible page sleeps exactly as asked, and
      # component code needs no change.
      def sleep(duration = nil)
        return super() if duration.nil?

        Kernel.sleep(__sleep_duration(duration))
      end

      def __sleep_duration(duration)
        interval = __update_interval
        (interval && interval > duration) ? interval : duration
      end

      def __update_interval = @__vnode&.engine&.update_interval

      def browser
        Browser.new(method(:__browser_action), method(:__browser_request))
      end

      def __browser_action(name, args) = __browser_engine(name).browser_action(name, args)

      def __browser_request(name, args) = __browser_engine(name).browser_request(name, args)

      def __browser_engine(name)
        @__vnode&.engine or
          raise "browser.#{name} can only be called once the component is mounted"
      end

      def update!(value)
        __schedule_state_update!
        value
      end

      # State writes go through these hooks so another fiber cannot mutate
      # state while a component renders.
      def __before_state_update!
        @__vnode&.engine&.wait_for_render_completion
      end

      def __schedule_state_update!
        rerender! unless @__vnode&.engine&.state_update_during_render?(self)
      end

      def view_transition(types: [], scope: nil)
        @__view_transition = {
          types: Array(types).compact.map(&:to_s),
          scope:
        }
        yield
      ensure
        @__view_transition = nil
      end
    end
  end
end
