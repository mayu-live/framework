# frozen_string_literal: true

#
# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require_relative "marshalling"
require_relative "ref"

module Mayu
  module Runtime
    module Descriptors
      # `ref` is taken out of the props like `key`, so it is never rendered
      # as an attribute or passed to a component. It doesn't affect same?:
      # moving a ref to another element doesn't replace the element.
      Element =
        Data.define(:type, :key, :slot, :children, :props, :ref) do
          def self.[](type, *children, key: nil, slot: nil, ref: nil, **props)
            unless ref.nil? || ref.is_a?(Ref)
              raise ArgumentError,
                "`ref` must be a Ref (create one with Ref.new), got #{ref.inspect}. " \
                "Like in React, `ref` is reserved and is not passed on as a prop; " \
                "use another name for the prop."
            end

            new(type, key, slot&.to_sym, Children[children], props, ref)
          end

          def same?(other)
            if key == other.key && type == other.type
              if type == :input
                # Inputs are considered to be different if their type changes.
                # Is this a good behavior? I think maybe it comes from from Preact.
                props[:type] == other.props[:type]
              else
                true
              end
            else
              false
            end
          end

          def marshal_dump
            [
              Marshalling.dump_value(type),
              key,
              slot,
              children,
              Marshalling.dump_value(props),
              ref
            ]
          end

          # A component whose class or props can not be loaded any more, after
          # a deploy removed or changed it, becomes an UnresolvedComponent
          # instead of failing the whole session. Dumps from before refs have
          # five fields, and load with no ref.
          def marshal_load(a)
            type, key, slot, children, props, ref = a

            begin
              loaded_type = Marshalling.load_value(type)
              loaded_props = Marshalling.load_value(props)
            rescue => error
              raise unless type.is_a?(Marshalling::ComponentRef)

              loaded_type = UnresolvedComponent
              loaded_props = {__unresolved: "#{error.class}: #{error.message}"}
            end

            initialize(type: loaded_type, key:, slot:, children:, props: loaded_props, ref:)
          end
        end

      CustomElement =
        Data.define(:name, :asset_path) do
          def self.from_klenod(descriptor)
            unless descriptor.is_a?(Hash) && descriptor[:__klenod_custom_element]
              return nil
            end

            new(descriptor.fetch(:tag), descriptor.fetch(:asset_path))
          end

          def path
            return asset_path if asset_path.start_with?("/", "http://", "https://")

            "/.mayu/assets/#{asset_path}"
          end
        end

      Children =
        Data.define(:descriptors, :slots) do
          def self.[](descriptors)
            return NO_CHILDREN if descriptors.empty?

            new(
              descriptors,
              descriptors.group_by do |descriptor|
                (descriptor in Element[slot:]) ? slot : nil
              end
            )
          end

          def to_ary
            descriptors
          end

          def marshal_dump
            [descriptors]
          end

          def marshal_load(a)
            descriptors = a.first || []
            initialize(
              descriptors:,
              slots:
                descriptors.group_by do |descriptor|
                  (descriptor in Element[slot:]) ? slot : nil
                end
            )
          end
        end

      # Most elements have no children, so they share one collection.
      NO_CHILDREN = Children.new([].freeze, {}.freeze)

      Comment = Data.define(:content) { alias_method :to_s, :content }
      RawText = Data.define(:content) { alias_method :to_s, :content }
      Context =
        Data.define(:values, :children) do
          def marshal_dump
            [Marshalling.dump_value(values), children]
          end

          def marshal_load(a)
            values, children = a
            initialize(values: Marshalling.load_value(values), children:)
          end
        end

      Callback =
        Data.define(:component, :method_name, :source_location) do
          def same?(other) =
            self.class === other && component == other.component &&
              method_name == other.method_name

          # Event listeners are rehydrated from their vnode IDs by VAttributes.
          # Persisting the component object here would retain Klenod's anonymous
          # export class, which cannot cross a Marshal boundary.
          def marshal_dump
            [
              component.instance_variable_get(:@__vnode_id),
              method_name,
              source_location
            ]
          end

          def marshal_load(a)
            _component_id, method_name, source_location = a
            initialize(component: nil, method_name:, source_location:)
          end
        end

      Slot = Data.define(:component, :name, :fallback)

      def self.same?(a, b)
        if a.is_a?(Element) && b.is_a?(Element)
          a.same?(b)
        else
          a.class === b
        end
      end

      def self.descriptor_or_string(descriptor)
        case descriptor
        in Element | RawText | Context
          descriptor
        else
          descriptor&.to_s
        end
      end
    end
  end
end
