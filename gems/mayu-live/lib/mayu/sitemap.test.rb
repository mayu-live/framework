# frozen_string_literal: true

require "minitest/autorun"

require_relative "sitemap"

class Mayu::SitemapTest < Minitest::Test
  def test_builds_a_response_with_absolute_escaped_urls
    sitemap = Mayu::Sitemap.new("https://app.example/")
    sitemap.add("/")
    sitemap.add("/posts?a=1&b=2", lastmod: Date.new(2026, 12, 15))
    sitemap.add("/posts/1", lastmod: Time.utc(2026, 12, 15, 10, 30))
    sitemap.add("/posts/1")

    status, headers, body = sitemap.to_response

    assert_equal(200, status)
    assert_equal({"content-type" => "application/xml; charset=utf-8"}, headers)
    assert_equal(<<~XML, body)
      <?xml version="1.0" encoding="UTF-8"?>
      <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
      <url><loc>https://app.example/</loc></url>
      <url><loc>https://app.example/posts?a=1&amp;b=2</loc><lastmod>2026-12-15</lastmod></url>
      <url><loc>https://app.example/posts/1</loc><lastmod>2026-12-15T10:30:00Z</lastmod></url>
      </urlset>
    XML
  end

  def test_excludes_paths_that_match_a_pattern
    sitemap = Mayu::Sitemap.new("https://app.example", exclude: ["/admin/:path*", "/docs/draft-:name"])
    %w[/ /admin /admin/users/new /admin?a=1 /administrators /docs /docs/draft-a].each { sitemap.add(it) }

    assert_equal(
      %w[/ /administrators /docs],
      sitemap.to_xml.scan(%r{<loc>https://app\.example(.*?)</loc>}).flatten
    )
  end

  def test_excludes_paths_that_match_a_regexp
    {
      /draft/ => %w[/ /admin /docs],
      %r{\A/docs} => %w[/ /admin],
      ["/admin", /draft-\w+\z/] => %w[/ /docs]
    }.each do |exclude, expected|
      sitemap = Mayu::Sitemap.new("https://app.example", exclude:)
      %w[/ /admin /docs /docs/draft-a].each { sitemap.add(it) }
      paths = sitemap.to_xml.scan(%r{<loc>https://app\.example(.*?)</loc>}).flatten

      assert_equal(expected, paths, exclude.inspect)
    end
  end

  def test_exclude_can_be_one_pattern
    sitemap = Mayu::Sitemap.new("https://app.example", exclude: "/admin").add("/admin").add("/")

    assert_equal(["https://app.example/"], sitemap.to_xml.scan(%r{<loc>(.*?)</loc>}).flatten)
  end

  def test_rejects_paths_that_are_not_absolute
    assert_raises(ArgumentError) { Mayu::Sitemap.new("https://app.example").add("posts") }
  end

  def test_rejects_more_urls_than_a_sitemap_can_have
    sitemap = Mayu::Sitemap.new("https://app.example")
    Mayu::Sitemap::MAX_URLS.times { sitemap.add("/#{it}") }

    assert_raises(Mayu::Sitemap::TooManyURLsError) { sitemap.add("/one-more") }
  end
end
