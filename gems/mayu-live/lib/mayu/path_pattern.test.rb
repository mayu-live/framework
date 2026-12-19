# frozen_string_literal: true

require "minitest/autorun"

require_relative "path_pattern"

class Mayu::PathPatternTest < Minitest::Test
  PATHS = %w[/ /blog /blog/a /blog/42 /blog/a/b /blog/draft-a /blogs /en/blog].freeze

  def test_matches_whole_paths
    {
      "/" => %w[/],
      "/blog" => %w[/blog],
      "/blog/:slug" => %w[/blog/a /blog/42 /blog/draft-a],
      "/blog/:slug?" => %w[/blog /blog/a /blog/42 /blog/draft-a],
      "/blog/:slug*" => %w[/blog /blog/a /blog/42 /blog/a/b /blog/draft-a],
      "/blog/:slug+" => %w[/blog/a /blog/42 /blog/a/b /blog/draft-a],
      "/blog/:id(\\d{1,})" => %w[/blog/42],
      "/blog/:id((?:a|b)|\\d+)" => %w[/blog/a /blog/42],
      "/blog/:slug(a|b)*" => %w[/blog /blog/a /blog/a/b],
      "/blog/draft-:name" => %w[/blog/draft-a],
      "/:locale(en|sv)/:path*" => %w[/en/blog],
      "/blog(.*)" => %w[/blog /blog/a /blog/42 /blog/a/b /blog/draft-a /blogs],
      "/:path*" => PATHS
    }.each do |source, expected|
      pattern = Mayu::PathPattern.new(source)

      assert_equal(expected, PATHS.select { pattern.match?(it) }, source)
    end
  end

  def test_escapes_special_characters
    pattern = Mayu::PathPattern.new("/a\\(b\\)/c.d")

    assert(pattern.match?("/a(b)/c.d"))
    refute(pattern.match?("/a(b)/cxd"))
  end

  def test_rejects_invalid_patterns
    ["/blog/*", "/blog/{a}", "/blog/:", "/blog/(a", "/blog/:id([)", "blog"].each do |source|
      assert_raises(Mayu::PathPattern::InvalidPatternError, source) { Mayu::PathPattern.new(source) }
    end
  end
end
