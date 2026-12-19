SitemapRoute = import("./+route.rb")

def test_lists_the_pages_search_engines_should_find
  request =
    Mayu::Route::Request.new(
      method: "GET",
      path: "/sitemap.xml",
      headers: {},
      body: nil,
      params: {},
      query: {},
      origin_resolver: -> { "https://app.example" },
      page_paths_resolver: -> { ["/", "/docs", "/docs/haml-transform"] }
    )

  status, _headers, body = SitemapRoute.new.GET(request)

  assert_equal(200, status)
  assert_equal(
    %w[https://app.example/ https://app.example/docs https://app.example/demos/segments],
    body.scan(%r{<loc>(.*?)</loc>}).flatten
  )
end
