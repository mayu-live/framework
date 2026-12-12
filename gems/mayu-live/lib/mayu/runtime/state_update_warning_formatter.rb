# frozen_string_literal: true

require "console/output/terminal"

require_relative "error_format"

module Console
  module Terminal
    module Formatter
      class MayuStateUpdateDuringRender
        include Mayu::Runtime::ErrorFormat

        KEY = :"mayu.state_update_during_render"

        def initialize(terminal)
          @terminal = terminal
          @terminal[:mayu_warning_title] ||= @terminal.style(:yellow, nil, :bold)
          @terminal[:mayu_warning_location] ||= @terminal.style(:magenta, nil, :bold)
          @terminal[:mayu_warning_dim] ||= @terminal.style(nil, nil, :faint)
          define_error_styles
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

        def paint(style, text)
          "#{@terminal[style]}#{text}#{@terminal.reset}"
        end
      end
    end
  end
end
