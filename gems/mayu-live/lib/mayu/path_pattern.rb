# frozen_string_literal: true

module Mayu
  # Matches URL paths against patterns written like the ones in Next.js:
  #
  #   /blog/:slug          one segment: /blog/a, but not /blog or /blog/a/b
  #   /blog/:slug?         zero or one segment
  #   /blog/:slug*         zero or more segments: /blog, /blog/a and /blog/a/b
  #   /blog/:slug+         one or more segments
  #   /blog/:id(\\d+)      a segment that matches a regular expression
  #
  # A pattern matches the whole path, and is case-sensitive like the router.
  # The characters (){}:*+? are escaped with a backslash.
  class PathPattern
    class InvalidPatternError < ArgumentError
    end

    SEGMENT = "[^/]+"

    TOKEN = %r{
      \\(?<escaped>.) |
      (?<slash>/)?
      (?:
        :(?<name>[[:alpha:]_]\w*)(?:\((?<regexp>(?<nested>(?:\\.|[^()\\]|\(\g<nested>\))*))\))? |
        \((?<unnamed>\g<nested>)\)
      )
      (?<modifier>[?*+])? |
      (?<literal>[^\\(){}:*+?])
    }x

    attr_reader :source

    def initialize(source)
      raise InvalidPatternError, "Expected a pattern that starts with /, got #{source.inspect}" unless source.start_with?("/")

      @source = source
      @regexp = compile
    end

    def match?(path)
      # "/:path*" takes the slash along with its segments, so for the root
      # path there is nothing left to match.
      @regexp.match?(path) || (path == "/" && @regexp.match?(""))
    end

    private

    def compile
      position = 0
      parts = []

      while position < @source.length
        token = TOKEN.match(@source, position)
        unless token&.begin(0) == position
          raise InvalidPatternError,
            "Unexpected #{@source[position].inspect} at position #{position} in #{@source.inspect}. " \
              "Use a parameter such as /:path*, or escape the character with a backslash"
        end

        parts << part_for(token)
        position = token.end(0)
      end

      Regexp.new("\\A#{parts.join}\\z")
    rescue RegexpError => e
      raise InvalidPatternError, "Invalid regular expression in #{@source.inspect}: #{e.message}"
    end

    def part_for(token)
      literal = token[:escaped] || token[:literal]
      return Regexp.escape(literal) if literal

      slash = token[:slash]
      value = "(?:#{token[:regexp] || token[:unnamed] || SEGMENT})"

      case token[:modifier]
      when "?" then "(?:#{slash}#{value})?"
      when "*" then "(?:#{slash}#{value}(?:#{slash}#{value})*)?"
      when "+" then "#{slash}#{value}(?:#{slash}#{value})*"
      else "#{slash}#{value}"
      end
    end
  end
end
