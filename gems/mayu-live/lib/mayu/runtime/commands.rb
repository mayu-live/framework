# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

module Mayu
  module Runtime
    Batch =
      Data.define(:commands, :completion) do
        def self.[](commands, completion: nil)
          unless commands.is_a?(Array)
            raise ArgumentError, "Batch commands must be an array"
          end

          new(commands: commands.dup.freeze, completion:)
        end

        def validate!
          unless commands.is_a?(Array) && commands.all? { |command|
                   command.is_a?(Commands::CommandData)
                 }
            raise ArgumentError, "Batch entries must be runtime commands"
          end

          self
        end

        def terminal?
          commands.any? do |command|
            command.is_a?(Commands::Transfer) ||
              command.is_a?(Commands::TransferFailed) ||
              command.is_a?(Commands::SessionInvalidated)
          end
        end

        def empty?
          commands.empty?
        end

        def complete
          completion&.enqueue(true)
        end

        def to_msgpack(packer)
          validate!
          packer.pack(commands)
        end
      end

    module Commands
      class CommandData < Data
        def to_msgpack(packer)
          packer.pack([self.class.name[/[^:]+\z/], *deconstruct])
        end
      end

      Initialize = CommandData.define(:id_tree)
      # Replaces the browser's document with the server's: the HTML of the
      # whole page as the server has it now, and the ids of its nodes.
      Resync = CommandData.define(:html, :id_tree)

      CreateTree = CommandData.define(:html, :tree)

      ReplaceChildren = CommandData.define(:id, :child_ids)

      RemoveNode = CommandData.define(:id)

      SetAttribute = CommandData.define(:id, :name, :value)
      RemoveAttribute = CommandData.define(:id, :name)

      AddClass = CommandData.define(:id, :classes)
      RemoveClass = CommandData.define(:id, :classes)

      SetListener = CommandData.define(:id, :name, :listener_id)
      RemoveListener = CommandData.define(:id, :name, :listener_id)

      SetCSSProperty = CommandData.define(:id, :name, :value)
      RemoveCSSProperty = CommandData.define(:id, :name)

      SetTextContent = CommandData.define(:id, :content)

      Transfer = CommandData.define(:payload)
      TransferFailed = CommandData.define

      Pong = CommandData.define(:timestamp)

      ReloadSucceeded = CommandData.define
      NavigationComplete = CommandData.define(:id)
      NavigationFailed = CommandData.define(:id)
      DocumentNavigation = CommandData.define(:id, :href)
      # Answer a callback that carried a settle id, once its handler returned.
      CallbackComplete = CommandData.define(:id)
      CallbackFailed = CommandData.define(:id)
      SessionInvalidated = CommandData.define(:location)
      RegisterCustomElement = CommandData.define(:name, :path)
      # Runs a built-in browser action, such as navigate or alert.
      BrowserAction = CommandData.define(:name, :args)
      # Calls a method on an element, through `ref.current`. The method is
      # the snake_case name that client/src/dom/element-calls.ts maps.
      ElementCall = CommandData.define(:id, :method, :args)
      InspectResult = CommandData.define(:request_id, :result)

      RenderError =
        CommandData.define(
          :file,
          :type,
          :message,
          :backtrace,
          :source,
          :tree_path,
          :line,
          :column,
          :hints
        ) do
          # Ruby MessagePack serializes ASCII-8BIT strings as binary values.
          # The browser decoder represents those values as Uint8Array, which
          # makes an error such as a Haml parse error render as comma-separated
          # byte values. Error commands are entirely textual, so explicitly
          # serialize their strings as UTF-8 without changing binary payloads
          # used by other command types.
          def to_msgpack(packer)
            packer.pack(
              [
                self.class.name[/[^:]+\z/],
                Commands.utf8(file),
                Commands.utf8(type),
                Commands.utf8(message),
                backtrace.map { Commands.utf8(it) },
                source && Commands.utf8(source),
                tree_path.map do |path|
                  path.transform_values do |value|
                    value.is_a?(String) ? Commands.utf8(value) : value
                  end
                end,
                line,
                column,
                Array(hints).map { Commands.utf8(it) }
              ]
            )
          end
        end

      # Colors, and the OSC 8 hyperlinks klenod wraps file locations in.
      ANSI_ESCAPE = /\e\[[0-9;]*m|\e\]8;[^\e\a]*(?:\e\\|\a)/

      # Build errors format their source excerpts for a terminal, and the
      # browser would show the escape sequences verbatim.
      def self.utf8(value)
        value.to_s.dup.force_encoding(Encoding::UTF_8).scrub.gsub(
          ANSI_ESCAPE,
          ""
        )
      end

      ViewTransition = CommandData.define(:batch, :types, :scope)

      # Commands that only change the DOM. A Resync carries the whole DOM,
      # so it makes the ones queued before it redundant.
      DOM_COMMANDS = [
        Initialize,
        Resync,
        CreateTree,
        ReplaceChildren,
        RemoveNode,
        SetAttribute,
        RemoveAttribute,
        AddClass,
        RemoveClass,
        SetListener,
        RemoveListener,
        SetCSSProperty,
        RemoveCSSProperty,
        SetTextContent,
        ViewTransition
      ].freeze
    end
  end
end
