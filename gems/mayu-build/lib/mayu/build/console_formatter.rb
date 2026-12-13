# frozen_string_literal: true

#
# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "console/output/terminal"

require "mayu/hot_reload"
require "mayu/runtime/error_format"
require_relative "error_report"
require_relative "update_event"

module Console
  module Terminal
    module Formatter
      # Draws a Mayu::Build::UpdateEvent. Console's terminal output picks
      # formatters up from this namespace when it is created, so this file has
      # to be loaded before the first log line is written.
      #
      # Styles resolve to nothing on the plain text format used for log
      # files, so the same code writes colour to a terminal and plain text to
      # a file.
      class MayuUpdate
        include Mayu::Runtime::ErrorFormat

        KEY = Mayu::Build::UpdateEvent::TYPE

        MARKERS = {
          changed: [:mayu_update_changed, "~"],
          added: [:mayu_update_added, "+"],
          removed: [:mayu_update_removed, "−"],
          reloaded: [:mayu_update_reloaded, "↻"],
          reevaluated: [:mayu_update_reevaluated, "✦"]
        }.freeze

        def initialize(terminal)
          @terminal = terminal
          @terminal[:mayu_update_success] ||= @terminal.style(:green, nil, :bold)
          @terminal[:mayu_update_failure] ||= @terminal.style(:red, nil, :bold)
          @terminal[:mayu_update_dim] ||= @terminal.style(nil, nil, :faint)
          @terminal[:mayu_update_changed] ||= @terminal.style(:yellow)
          @terminal[:mayu_update_added] ||= @terminal.style(:green)
          @terminal[:mayu_update_removed] ||= @terminal.style(:red)
          @terminal[:mayu_update_reloaded] ||= @terminal.style(:cyan)
          @terminal[:mayu_update_reevaluated] ||= @terminal.style(:magenta)
          define_error_styles
        end

        def format(event, stream, verbose: false, width: 80)
          completed = event[:status] == :completed
          status_style = completed ? :mayu_update_success : :mayu_update_failure

          title = completed ? "✓ Update ##{event[:version]}" : "× Update ##{event[:version]} failed"
          stream.puts "#{paint(status_style, title)}  #{paint(:mayu_update_dim, format_duration(event[:duration]))}"
          sections = {"Files" => event.slice(:changed, :removed)}
          if completed
            sections["Modules"] = {reloaded: event[:reloaded], reevaluated: event[:reevaluated], removed: event[:removed_modules]}
            sections["Assets"] = event[:assets]
          end
          sections.delete_if { |_, actions| actions.values.all?(&:empty?) }
          format_sections(stream, sections, width)
          if !completed
            format_errors(event, stream, verbose, width)
          elsif sections.keys.all? { it == "Files" }
            stream.puts "  #{paint(:mayu_update_dim, "No loaded modules or assets affected")}"
          end
        end

        private

        def format_sections(stream, sections, width)
          label_width = sections.keys.map(&:size).max.to_i
          rows = []
          sections.each do |label, actions|
            entries = actions.flat_map do |action, paths|
              paths.map { |path| [action, path.to_s] }
            end
            # Allow five columns for the rail and two for the action.
            stacked = entries.any? do |_, path|
              path.size + 7 <= width && path.size + 9 + label_width > width
            end
            title = paint(:mayu_error_bold, label)
            rows << [true, title] if stacked
            entries.each_with_index do |(action, path), index|
              first = !stacked && index.zero?
              prefix = if stacked
                ""
              elsif first
                title + " " * (label_width - label.size + 2)
              else
                " " * (label_width + 2)
              end
              rows << [first, prefix + format_entry(action, path, label == "Assets")]
            end
          end

          rows.each_with_index do |(heading, text), index|
            branch = if index == rows.size - 1
              "╰─"
            elsif index.zero?
              "╭─"
            elsif heading
              "├─"
            else
              "│ "
            end
            stream.puts "  #{paint(:mayu_update_dim, branch)} #{text}"
          end
        end

        def format_entry(action, path, asset)
          style, marker = MARKERS.fetch(action)
          directory, slash, name = path.rpartition("/")
          prefix = slash.empty? ? "" : paint(:mayu_update_dim, directory + slash)
          hash = asset && name.match(/\.[a-f0-9]{16}(?=\.)/i)
          filename = if hash
            paint(style, hash.pre_match) + paint(:mayu_update_dim, hash[0]) + paint(style, hash.post_match)
          else
            paint(style, name)
          end
          "#{paint(style, marker)} #{prefix}#{filename}"
        end

        def format_errors(event, stream, verbose, width)
          event[:errors].each do |report|
            report = Mayu::HotReload::ErrorReport.new(**report)
            summaries, frames = report.backtrace.partition { Mayu::Build::ErrorReport::HIDDEN_FRAMES.match?(it) }
            lines = diagnostic_lines(report.type, report.detail,
              sources: [report_source(report)], frames:, summary: summaries.first, hints: report.hints, verbose:, width: width - 2)
            stream.puts ""
            lines.each { |line| stream.puts(line.empty? ? line : "  #{line}") }
          end
        end

        def report_source(report)
          line = report.line
          source = {file: report.file, line:, column: report.column, excerpts: []}
          return source unless line.to_i.positive? && report.source

          rows = report.source.lines(chomp: true)
          return source if line > rows.size

          first = [1, line - 2].max
          last = [rows.size, line + 2].min
          source[:excerpts] << (first..last).map do |number|
            {line: number, text: rows[number - 1], highlight: number == line, column: report.column}
          end
          source
        end

        def format_duration(seconds)
          "%.1fms" % (seconds.to_f * 1_000)
        end
      end
    end
  end
end
