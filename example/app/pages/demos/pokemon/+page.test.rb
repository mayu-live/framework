Page = import("./+page.haml")

Response = Data.define(:ok?, :status, :data) do
  def json(symbolize_names:) = data
end

# A page that asks a Pokédex of 60 instead of PokéAPI, and the URLs it fetched.
def page_with_pokedex(**query)
  page = render(Page, query:, path: "/demos/pokemon", params: {}).get_component(Page).instance!
  urls = []

  page.define_singleton_method(:fetch) do |url|
    urls << url
    params = URI.decode_www_form(URI(url).query).to_h.transform_values(&:to_i)
    ids = (1..60).to_a.slice(params["offset"], params["limit"]) || []
    results = ids.map { {name: "pokemon-#{it}", url: "https://pokeapi.co/api/v2/pokemon/#{it}/"} }
    Response.new(ok?: true, status: 200, data: {count: 60, results:})
  end

  [page, urls]
end

def test_fetches_only_the_requested_page
  page, urls = page_with_pokedex

  result = page.fetch_page(page: 2, per_page: 24)

  assert_equal((25..48).to_a, result[:pokemon].map { it[:id] })
  assert_equal([60, 2], result.values_at(:total, :page))
  assert_equal(["https://pokeapi.co/api/v2/pokemon?limit=24&offset=24"], urls)
end

def test_shows_the_last_page_when_the_page_is_too_high
  page, _urls = page_with_pokedex

  result = page.fetch_page(page: 99, per_page: 24)

  assert_equal((49..60).to_a, result[:pokemon].map { it[:id] })
  assert_equal(3, result[:page])
end

def test_searches_fetch_all_names_once
  page, urls = page_with_pokedex

  by_name = page.search(q: "pokemon-1", page: 1, per_page: 24)
  by_number = page.search(q: "25", page: 1, per_page: 24)
  none = page.search(q: "missingno", page: 4, per_page: 24)

  assert_equal([1, *10..19], by_name[:pokemon].map { it[:id] })
  assert_equal([25], by_number[:pokemon].map { it[:id] })
  assert_equal([[], 0, 1], none.values_at(:pokemon, :total, :page))
  assert_equal(1, urls.length)
end

def test_reads_the_request_from_the_url
  page, _urls = page_with_pokedex

  assert_equal({q: "", per_page: 24, page: 1}, page.request({}))
  assert_equal({q: "mew", per_page: 48, page: 3}, page.request({q: " Mew ", per_page: "48", page: "3"}))
  assert_equal({q: "", per_page: 24, page: 1}, page.request({per_page: "1000", page: "-2"}))
end

def test_changing_the_page_size_keeps_the_first_pokemon_on_the_page
  change = ->(page_number, per_page, new_per_page) {
    page, _urls = page_with_pokedex(page: page_number.to_s, per_page: per_page.to_s)
    changes = nil
    page.define_singleton_method(:navigate_with) { |**given| changes = given }
    page.load
    page.handle_set_per_page({currentTarget: {value: new_per_page.to_s}})
    changes
  }

  # Page 3 of 24 starts with number 49, which is also the first on page 2 of 48.
  assert_equal({per_page: 48, page: 2}, change.call(3, 24, 48))
  assert_equal({per_page: 24, page: 3}, change.call(2, 48, 24))
  # Page 2 of 24 starts with number 25, in the middle of page 1 of 48.
  assert_equal({per_page: 48, page: 1}, change.call(2, 24, 48))
end

def test_per_row_comes_from_the_url
  assert_equal(6, page_with_pokedex.first.per_row)
  assert_equal(4, page_with_pokedex(per_row: "4").first.per_row)
  assert_equal(6, page_with_pokedex(per_row: "100").first.per_row)
end

def test_changing_per_row_stays_on_the_page
  page, _urls = page_with_pokedex(page: "2")
  changes = nil
  page.define_singleton_method(:navigate_with) { |**given| changes = given }
  page.load
  page.handle_set_per_row({currentTarget: {value: "4"}})

  assert_equal({per_row: 4, page: 2}, changes)
end
