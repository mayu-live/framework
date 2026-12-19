# frozen_string_literal: true

require "minitest/autorun"

require_relative "route"

class Mayu::RouteTest < Minitest::Test
  FakeRequest = Data.define(:method, :path, :headers, :body) { def read = body }

  def test_wraps_an_async_style_request_for_a_route_handler
    request =
      FakeRequest.new(
        "POST",
        "/api/books/42?format=json&locale=en",
        {"content-type" => "application/json"},
        '{"title":"Klenod"}'
      )

    wrapped = Mayu::Route::Request.from_async(request, params: {"id" => "42"})

    assert_equal("POST", wrapped.method)
    assert_equal("/api/books/42", wrapped.path)
    assert_equal({"content-type" => "application/json"}, wrapped.headers)
    assert_equal('{"title":"Klenod"}', wrapped.body)
    assert_equal({id: "42"}, wrapped.params)
    assert_equal({"format" => "json", "locale" => "en"}, wrapped.query)
    assert_equal("json", wrapped.query.fetch(:format))
  end

  def test_wraps_a_request_with_unescaped_brackets_in_its_path
    request = FakeRequest.new("GET", "/api/books/[42]?filter[a]=1", {}, nil)

    wrapped = Mayu::Route::Request.from_async(request, params: {id: "[42]"})

    assert_equal("/api/books/%5B42%5D", wrapped.path)
    assert_equal({"filter[a]" => "1"}, wrapped.query)
  end

  def test_resolves_the_origin_and_page_paths_only_when_asked
    request = FakeRequest.new("GET", "/sitemap.xml", {}, nil)
    calls = []

    wrapped =
      Mayu::Route::Request.from_async(
        request,
        origin_resolver: -> { calls.push(:origin) && "https://app.example" },
        page_paths_resolver: -> { calls.push(:page_paths) && ["/"] }
      )

    assert_empty(calls)
    assert_equal("https://app.example", wrapped.origin)
    assert_equal(["/"], wrapped.page_paths)
    assert_equal(%i[origin page_paths], calls)
  end
end
