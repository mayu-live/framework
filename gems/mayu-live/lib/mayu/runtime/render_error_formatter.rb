# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "console/output/terminal"

require_relative "error_format"
require_relative "tree_path_format"

module Console
  module Terminal
    module Formatter
      # Draws a Mayu::Runtime::RenderErrorEvent: the error, the source
      # around each app frame, the app frames, a count of the frames through
      # Mayu, and the tree path. Console picks formatters up from this
      # namespace when it creates a terminal output, so this file must be
      # loaded before the first log line.
      #
      # Styles resolve to nothing on the plain text format used for log
      # files, so the same code writes colour to a terminal and plain text
      # to a file.
      class MayuRenderError
        include Mayu::Runtime::ErrorFormat
        include Mayu::Runtime::TreePathFormat

        KEY = :"mayu.render_error"

        def initialize(terminal)
          @terminal = terminal
          define_error_styles
          define_tree_path_styles
        end

        def format(event, stream, verbose: false, width: 80)
          root = root_prefix(event[:root])

          lines = error_header_lines(event[:error], event[:message])

          excerpts = excerpt_lines(event[:sources], style: :mayu_error_title, root:)
          lines.push("", *excerpts) unless excerpts.empty?

          hidden = event[:hidden_frames].to_i
          summary = "#{hidden} more frames through Mayu" if hidden > 0
          lines.concat(backtrace_lines(event[:backtrace], summary:, root:))
          lines.each { stream.puts it }

          unless (event[:tree_path] || []).empty?
            stream.puts ""
            write_tree_path(stream, event[:tree_path])
          end
        end

        private

        def root_prefix(root)
          root = root.to_s
          return root if root.empty? || root.end_with?("/")

          "#{root}/"
        end

        def paint(style, text)
          "#{@terminal[style]}#{text}#{@terminal.reset}"
        end
      end
    end
  end
end
