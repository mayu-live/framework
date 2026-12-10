# frozen_string_literal: true

module Mayu
  module Component
    # The state receiver used by Klenod's Haml variable rewriting. Its owner is
    # deliberately transient: only values are serialized with a live session.
    class State
      def initialize(owner = nil, values: {})
        @owner = owner
        @values = values
      end

      def [](key)
        @values[key]
      end

      # The variable always holds what was written to it, but writing a value
      # equal to the one it held doesn't schedule a render. Equal is ==, which
      # may ignore what a value renders: a Sequel model compares only its own
      # columns, not its loaded associations. A value mutated in place and
      # assigned to itself is equal to itself. Call rerender! after either.
      def []=(key, value)
        @owner&.send(:__before_state_update!) if @owner&.respond_to?(
          :__before_state_update!,
          true
        )
        unchanged = @values.key?(key) && @values[key] == value

        @values[key] = value
        @owner&.send(:update!, value) unless unchanged
      end

      def bind(owner)
        @owner = owner
        self
      end

      def marshal_dump
        @values
      end

      def marshal_load(values)
        @values = values
        @owner = nil
      end
    end
  end
end
