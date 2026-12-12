# frozen_string_literal: true

require "uri"

module Mayu
  # Parses the path and query string of a request.
  module RequestURI
    # Browsers send these as they are in a path, but URI.parse only accepts
    # them percent-encoded.
    UNESCAPED_IN_PATHS = /[\[\]|^]/

    def self.parse(value)
      path, separator, query = value.partition("?")
      escaped = path.gsub(UNESCAPED_IN_PATHS) { URI.encode_uri_component(it) }

      URI.parse("#{escaped}#{separator}#{query}")
    end
  end
end
