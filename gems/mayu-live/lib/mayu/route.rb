# frozen_string_literal: true

require_relative "query_params"
require_relative "request_uri"
require_relative "sitemap"

module Mayu
  # Base class for Klenod `+route.rb` handlers. It is intentionally small: the
  # router owns matching while Mayu owns HTTP dispatch and the request wrapper.
  class Route
    def self.csrf_exempt(*methods)
      unless !methods.empty? && methods.all? { %w[POST PUT PATCH DELETE].include?(it) }
        raise ArgumentError, "csrf_exempt requires uppercase unsafe HTTP method names"
      end
      @csrf_exempt_methods = [*(@csrf_exempt_methods || []), *methods].uniq.freeze
    end

    def self.csrf_exempt?(method)
      (@csrf_exempt_methods || []).include?(method)
    end

    Request =
      Data.define(:method, :path, :headers, :body, :params, :query, :origin_resolver, :page_paths_resolver) do
        # The resolvers are called when a handler asks for their value, so
        # other handlers neither pay for it nor fail because of it.
        def initialize(origin_resolver: nil, page_paths_resolver: nil, **)
          super
        end

        # The app's public origin, such as "https://example.com".
        def origin = origin_resolver&.call

        # The paths of all pages that don't take params, for a sitemap.
        def page_paths = page_paths_resolver&.call || []

        def self.from_async(request, params: {}, **resolvers)
          uri = RequestURI.parse(request.path)
          query = QueryParams.parse(uri.query).freeze

          new(
            method: request.method,
            path: uri.path,
            headers: request.headers.to_h.freeze,
            body: request.read,
            params: params.transform_keys(&:to_sym).freeze,
            query:,
            **resolvers
          )
        end
      end
  end
end
