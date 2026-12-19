def GET(request)
  # Nothing links to the excluded page yet.
  sitemap = Mayu::Sitemap.new(request.origin, exclude: "/docs/haml-transform")
  request.page_paths.each { sitemap.add(it) }
  # Its params are optional, so it isn't one of the page paths.
  sitemap.add("/demos/segments")
  sitemap.to_response
end
