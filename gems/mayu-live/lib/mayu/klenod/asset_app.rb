# frozen_string_literal: true

require "protocol/http/response"
require "klenod/rack"

module Mayu
  module Klenod
    # Adapts Klenod's Rack-independent asset response to the Async Protocol HTTP
    # response used by Mayu's server.
    class AssetApp
      def initialize(provider)
        @asset_app =
          ::Klenod::Rack::AssetApp.new(
            provider.source,
            assets_dir: provider.assets_dir,
            base: provider.asset_base
          )
      end

      def response_for(request, headers: {})
        response =
          @asset_app.response_for(
            request.path,
            "HTTP_ACCEPT_ENCODING" => request.headers["accept-encoding"].to_s
          )
        return nil unless response

        # The HTTP server derives content-length from the body, and HTTP/2
        # clients reject a response that repeats it.
        asset_headers = response.headers.except("content-length")
        asset_headers["content-type"] = with_charset(asset_headers["content-type"])

        Protocol::HTTP::Response[
          response.status,
          asset_headers.merge(headers),
          response.body
        ]
      end

      private

      # Klenod writes text as UTF-8 but doesn't say so. Without a charset, a
      # browser reads a stylesheet in the encoding of the page that loads it,
      # which can turn `content: "▶"` into "â–¶".
      def with_charset(content_type)
        return content_type unless content_type&.start_with?("text/")
        return content_type if content_type.include?("charset=")

        "#{content_type}; charset=utf-8"
      end
    end
  end
end
