# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require_relative "../backtrace"

module Mayu
  module Runtime
    # Shared by the runtime and build console formatters. Both supply source
    # excerpts in Provider#source_excerpts format, optionally with a column.
    module ErrorFormat
      private

      def define_error_styles
        @terminal[:mayu_error_dim] ||= @terminal.style(nil, nil, :faint)
        @terminal[:mayu_error_title] ||= @terminal.style(:red, nil, :bold)
        @terminal[:mayu_error_detail] ||= @terminal.style(:red)
        # Xterm palette: pure white on dark red, independent of the terminal theme.
        @terminal[:mayu_error_source] ||= @terminal.style(nil, nil, :bold, 38, 5, 231, 48, 5, 52)
        @terminal[:mayu_error_location] ||= @terminal.style(:cyan)
        @terminal[:mayu_error_file] ||= @terminal.style(:cyan, nil, :bold)
        @terminal[:mayu_error_bold] ||= @terminal.style(nil, nil, :bold)
        @terminal[:mayu_error_method] ||= @terminal.style(:yellow)
        @terminal[:mayu_error_hint] ||= @terminal.style(:green, nil, :bold)
      end

      def diagnostic_lines(type, message, sources:, frames:, summary:, verbose:, width:, hints: [], root: "")
        first, *rest = message.to_s.lines(chomp: true)
        title = paint(:mayu_error_title, "× #{type}")
        title += "  #{paint(:mayu_error_bold, first)}" if first && !first.empty?
        lines = [title]
        rest.each { lines << (it.empty? ? "" : "  #{paint(:mayu_error_bold, it)}") }

        frames = frames.map { it.to_s.delete_prefix(root) }
        hint_lines = hints.flat_map do |hint|
          head, *tail = hint.to_s.lines(chomp: true)
          [paint(:mayu_error_hint, "→ #{head}"), *tail.map { paint(:mayu_error_hint, "  #{it}") }]
        end
        sources.each do |source|
          file = source[:file].to_s.delete_prefix(root)
          if source[:excerpts].empty?
            location = error_location(file, source[:line], source[:column])
            lines << "  #{location}" unless location.empty?
          end
          source[:excerpts].each do |excerpt|
            next if excerpt.empty?
            marked = excerpt.find { it[:highlight] } || excerpt.first
            location = error_location(file, marked[:line], marked[:column])
            lines.concat(excerpt_box(location, excerpt, hint_lines, verbose))
            hint_lines = []
          end
        end

        hint_lines.each { lines << "  #{it}" }
        lines.concat(backtrace_lines(frames, summary, width))
      end

      def box_header(title)
        "  #{paint(:mayu_error_dim, "╭─")} #{title}"
      end

      def box_rail
        "  #{paint(:mayu_error_dim, "│")}  "
      end

      def box_footer
        "  #{paint(:mayu_error_dim, "╰─")}"
      end

      def excerpt_box(location, excerpt, footer, verbose)
        unless verbose
          first = excerpt.index { it[:highlight] }
          last = excerpt.rindex { it[:highlight] }
          if first
            first -= 1 if first.positive? && !excerpt[first - 1][:text].to_s.strip.empty?
            last += 1 unless excerpt.dig(last + 1, :text).to_s.strip.empty?
            excerpt = excerpt[first..last]
          end
        end
        width = excerpt.last[:line].to_s.size
        padding = " " * (width + 3)
        bar = paint(:mayu_error_dim, "│")
        lines = ["#{padding}#{paint(:mayu_error_dim, "╭─")} #{location}"]
        excerpt.each do |row|
          number = row[:line].to_s.rjust(width)
          text = row[:text].to_s.rstrip
          unless row[:highlight]
            lines << "  #{paint(:mayu_error_dim, number)} #{bar} #{text}".rstrip
            next
          end

          lines << "  #{paint(:mayu_error_title, "#{number} ▐")}#{paint(:mayu_error_source, " #{text}")}"
          if row[:column].to_i.positive?
            offset = row[:column] - 1
            marker = text[0, offset].gsub(/[^\t]/, " ").ljust(offset) + "^"
            lines << "#{padding}#{paint(:mayu_error_detail, "▐ #{marker}")}"
          end
        end
        lines << "#{padding}#{paint(:mayu_error_dim, "╰─")}"
        lines.last << " #{footer.first}" unless footer.empty?
        footer.drop(1).each { lines << "#{padding}   #{it}" }
        lines
      end

      def method_name(text)
        text.sub(/\A['`](.*)'\z/, '\1')
      end

      def backtrace_lines(frames, summary, width)
        return summary ? ["  #{paint(:mayu_error_dim, summary)}"] : [] if frames.empty?

        rail = box_rail
        lines = [box_header(paint(:mayu_error_bold, "Backtrace"))]
        rows = frames.map do |frame|
          match = Backtrace::FRAME.match(frame)
          next [nil, frame, frame.size] unless match

          column, _, label = match[:rest].partition(":in ")
          number = column.delete_prefix(":") unless column.empty?
          location = error_location(match[:file], match[:line], number)
          [method_name(label), location, match[:file].size + 1 + match[:line].size + column.size]
        end
        longest = rows.map { |name, _, _| name.to_s.size }.max
        rows.each do |name, location, size|
          if !name || name.empty?
            lines << rail + location
          else
            method = paint(:mayu_error_method, name)
            if 5 + longest + 2 + size <= width
              lines << rail + method + " " * (longest - name.size + 2) + location
            elsif 5 + name.size + 2 + size <= width
              lines << rail + method + "  " + location
            else
              lines << rail + method
              lines << rail + "  " + location
            end
          end
        end
        lines << box_footer
        lines.last << " #{paint(:mayu_error_dim, summary)}" if summary
        lines
      end

      def error_location(file, line, column = nil)
        suffix = [line, column].compact.join(":")
        return suffix.empty? ? "" : "line #{suffix}" if file.empty?

        directory, separator, name = file.rpartition("/")
        path = paint(:mayu_error_location, directory + separator) + paint(:mayu_error_file, name)
        suffix.empty? ? path : "#{path}#{paint(:mayu_error_location, ":#{suffix}")}"
      end

      def paint(style, text)
        "#{@terminal[style]}#{text}#{@terminal.reset}"
      end
    end
  end
end
