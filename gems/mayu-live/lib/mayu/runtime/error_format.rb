# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require_relative "../backtrace"

module Mayu
  module Runtime
    # Lays out errors in a Console formatter the way Klenod reports build
    # errors, so everything in the dev log reads the same:
    #
    #   × RuntimeError: boom
    #
    #       ╭─[app:/pages/+page.haml:4]
    #     3 │ %p hello
    #   > 4 │ = raise "boom"
    #       ╰────
    #     at app:/pages/+page.haml:4:in 'Page#render'
    #
    # Klenod's own code for this, Klenod::Build::SourceExcerpt, is a build
    # dependency that production does not have. A test in mayu-build keeps
    # the two layouts the same.
    #
    # The including formatter provides @terminal and #paint, and calls
    # #define_error_styles from #initialize. The methods return lines, so the
    # formatter decides how far to indent them.
    module ErrorFormat
      private

      def define_error_styles
        @terminal[:mayu_error_dim] ||= @terminal.style(nil, nil, :faint)
        @terminal[:mayu_error_title] ||= @terminal.style(:red, nil, :bold)
        @terminal[:mayu_error_detail] ||= @terminal.style(:red)
        @terminal[:mayu_error_location] ||= @terminal.style(:blue)
        @terminal[:mayu_error_bold] ||= @terminal.style(nil, nil, :bold)
        # 22 ends bold without ending the colour around it.
        @terminal[:mayu_error_not_bold] ||= @terminal.style(nil, nil, 22)
      end

      # Later lines of a multi-line message are indented under the first.
      def error_header_lines(type, message)
        first, *rest = message.to_s.lines(chomp: true)
        return [paint(:mayu_error_title, "× #{type}")] unless first

        [
          "#{paint(:mayu_error_title, "× #{type}:")} #{paint(:mayu_error_detail, first)}",
          *rest.map { it.empty? ? it : "  #{paint(:mayu_error_detail, it)}" }
        ]
      end

      # One box per excerpt, with a blank line between them. `sources` is
      # what Provider#source_excerpts returns and `style` marks the
      # highlighted lines.
      def excerpt_lines(sources, style:, root: "")
        boxes =
          sources.flat_map do |source|
            file = source[:file].to_s.delete_prefix(root)
            source[:excerpts].reject(&:empty?).map { excerpt_box(file, it, style) }
          end

        boxes.flat_map { ["", *it] }.drop(1)
      end

      def excerpt_box(file, excerpt, style)
        width = excerpt.last[:line].to_s.length
        gutter = " " * (width + 3)
        marked = excerpt.find { it[:highlight] } || excerpt.first

        [
          "#{gutter}#{paint(:mayu_error_dim, "╭─[")}#{error_location(file, marked[:line])}#{paint(:mayu_error_dim, "]")}",
          *excerpt.map { excerpt_row(it, width, style) },
          "#{gutter}#{paint(:mayu_error_dim, "╰────")}"
        ]
      end

      def excerpt_row(line, width, style)
        number = line[:line].to_s.rjust(width)
        return paint(style, "> #{number} │ #{line[:text]}".rstrip) if line[:highlight]

        "#{paint(:mayu_error_dim, "  #{number} │")} #{line[:text]}".rstrip
      end

      # `summary` says how many frames were left out.
      def backtrace_lines(frames, summary: nil, root: "")
        lines = frames.map { "  #{backtrace_line(it.to_s.delete_prefix(root))}" }
        lines << "  #{paint(:mayu_error_dim, summary)}" if summary
        lines
      end

      def backtrace_line(frame)
        match = Backtrace::FRAME.match(frame)
        return "#{paint(:mayu_error_dim, "at")} #{frame}" unless match

        location = error_location(match[:file], match[:line])
        rest = paint(:mayu_error_dim, match[:rest]) unless match[:rest].empty?
        "#{paint(:mayu_error_dim, "at")} #{location}#{rest}"
      end

      # The file name is bold, so it stands out from its scheme and line.
      def error_location(file, line)
        scheme, name = file.match(/\A([a-z][a-z0-9+.-]*:)?(.*)\z/im).captures
        bold = "#{@terminal[:mayu_error_bold]}#{name}#{@terminal[:mayu_error_not_bold]}"
        paint(:mayu_error_location, "#{scheme}#{bold}:#{line}")
      end
    end
  end
end
