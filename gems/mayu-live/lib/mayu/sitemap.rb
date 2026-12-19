# frozen_string_literal: true

require "cgi"
require "time"

require_relative "path_pattern"
require_relative "request_origin"

module Mayu
  # Builds a sitemap (https://www.sitemaps.org/protocol.html) that a
  # `+route.rb` handler can return:
  #
  #   # app/pages/sitemap.xml/+route.rb
  #   def GET(request)
  #     sitemap = Mayu::Sitemap.new(request.origin)
  #     request.page_paths.each { sitemap.add(it) }
  #     sitemap.to_response
  #   end
  class Sitemap
    # A sitemap with more URLs than this is invalid.
    MAX_URLS = 50_000

    class TooManyURLsError < StandardError
    end

    # `exclude` is a PathPattern string or a Regexp, or an array of them, for
    # paths to leave out. "/admin/:path*" leaves out /admin and everything
    # below it. A Regexp can match anywhere in the path.
    def initialize(origin, exclude: [])
      @origin = RequestOrigin.normalize(origin)
      @exclude = Array(exclude).map { it.is_a?(Regexp) ? it : PathPattern.new(it) }
      @urls = {}
    end

    # `path` is a URL path, with any special characters percent-encoded.
    # `lastmod` is a Date, a Time or a string in W3C datetime format. A path
    # that has already been added, or that is excluded, is ignored.
    def add(path, lastmod: nil)
      raise ArgumentError, "Expected a path that starts with /, got #{path.inspect}" unless path.start_with?("/")
      return self if @urls.key?(path) || excluded?(path)
      raise TooManyURLsError, "A sitemap can have at most #{MAX_URLS} URLs" if @urls.size >= MAX_URLS

      @urls[path] = format_lastmod(lastmod)
      self
    end

    def to_xml
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
        #{@urls.map { |path, lastmod| url_tag(path, lastmod) }.join("\n")}
        </urlset>
      XML
    end

    def to_response
      [200, {"content-type" => "application/xml; charset=utf-8"}, to_xml]
    end

    private

    def excluded?(path)
      path_without_query = path.split("?", 2).first
      @exclude.any? { it.match?(path_without_query) }
    end

    def url_tag(path, lastmod)
      lastmod_tag = "<lastmod>#{CGI.escape_html(lastmod)}</lastmod>" if lastmod

      "<url><loc>#{CGI.escape_html("#{@origin}#{path}")}</loc>#{lastmod_tag}</url>"
    end

    def format_lastmod(value)
      value.respond_to?(:iso8601) ? value.iso8601 : value&.to_s
    end
  end
end
