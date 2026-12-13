# frozen_string_literal: true

require "console/output/terminal"

module Console
  module Terminal
    module Formatter
      class MayuStateUpdateDuringRender
        KEY = :"mayu.state_update_during_render"

        def initialize(terminal)
          @terminal = terminal
          @terminal[:mayu_warning_title] ||= @terminal.style(:yellow, nil, :bold)
          @terminal[:mayu_warning_location] ||= @terminal.style(:magenta, nil, :bold)
          @terminal[:mayu_warning_dim] ||= @terminal.style(nil, nil, :faint)
          define_excerpt_styles
        end

        def format(event, stream, verbose: false, width: 80)
          stream.puts(
            "#{paint(:mayu_warning_title, "State update during render")} " \
              "#{paint(:mayu_warning_dim, "at")} " \
              "#{paint(:mayu_warning_location, event[:location])}"
          )

          excerpts = excerpt_lines(event[:sources], style: :mayu_warning_title)
          ["", *excerpts].each { stream.puts it } unless excerpts.empty?
        end

        private

        def define_excerpt_styles
          @terminal[:mayu_error_dim] ||= @terminal.style(nil, nil, :faint)
          @terminal[:mayu_warning_file] ||= @terminal.style(:blue)
          @terminal[:mayu_error_bold] ||= @terminal.style(nil, nil, :bold)
          # 22 ends bold without ending the colour around it.
          @terminal[:mayu_error_not_bold] ||= @terminal.style(nil, nil, 22)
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

        # The file name is bold, so it stands out from its scheme and line.
        def error_location(file, line)
          scheme, name = file.match(/\A([a-z][a-z0-9+.-]*:)?(.*)\z/im).captures
          bold = "#{@terminal[:mayu_error_bold]}#{name}#{@terminal[:mayu_error_not_bold]}"
          paint(:mayu_warning_file, "#{scheme}#{bold}:#{line}")
        end

        def paint(style, text)
          "#{@terminal[style]}#{text}#{@terminal.reset}"
        end
      end
    end
  end
end
