StockTable = import("./StockTable.haml")

def table(screen) = screen.get_component(StockTable)
def visible(screen) = table(screen).instance!.visible_stocks

def rows(screen)
  return [] unless screen.has_css?("tbody tr")

  screen.get_all_by_css("tbody tr")
end

def symbols(screen)
  rows(screen).map { it.at_xpath(".//th/span[1]").text.strip }
end

def sort_by(screen, label)
  screen.get_by_role(:button, name: label).click
end

def change(screen, css, value)
  screen.fire_event(:change, screen.get_by_css(css), target: {value:})
end

def search(screen, value)
  screen.fire_event(:input, screen.get_by_css("input[type=search]"), target: {value:})
end

def scroll(screen, top, client_height: 600)
  screen.fire_event(
    :scroll,
    screen.get_by_css("[role=region]"),
    currentTarget: {scrollTop: top, clientHeight: client_height}
  )
end

# Mayu updates a long list in a few passes.
def settle(screen) = 3.times { screen.settle }

def ranks(screen) = rows(screen).map { it.at_xpath(".//td[1]").text.to_i }

def sorted_header(screen)
  header = screen.get_by_css("th[aria-sort]")
  [header.text.strip, header["aria-sort"]]
end

def test_starts_with_the_biggest_gains_first
  screen = render(StockTable)
  changes = visible(screen).map(&:change)

  assert_equal(25, rows(screen).size)
  assert_equal(changes.sort.reverse, changes)
  assert_equal(visible(screen).map(&:symbol), symbols(screen))
  assert_equal(["Change", "descending"], sorted_header(screen))
end

def test_sorts_by_a_header_and_reverses_on_the_second_click
  screen = render(StockTable)

  sort_by(screen, "Company")
  names = visible(screen).map(&:name)
  ascending = symbols(screen)
  assert_equal(names.sort, names)
  assert_equal(["Company", "ascending"], sorted_header(screen))

  sort_by(screen, "Company")
  assert_equal(ascending.reverse, symbols(screen))
  assert_equal(["Company", "descending"], sorted_header(screen))
  assert_equal("Sorted by Company, descending, 25 stocks", screen.get_by_role(:status).text)

  sort_by(screen, "Price")
  prices = visible(screen).map(&:price)
  assert_equal(prices.sort.reverse, prices)
end

def test_orders_equal_stocks_by_symbol_in_both_directions
  screen = render(StockTable)

  2.times do
    sort_by(screen, "Sector")
    visible(screen).chunk_while { |a, b| a.sector == b.sector }.each do |group|
      assert_equal(group.map(&:symbol).sort, group.map(&:symbol))
    end
  end
end

def test_filters_by_search_and_sector
  screen = render(StockTable)
  search(screen, " kestrel ")
  change(screen, "select:has(option[value='500'])", "500")
  assert_equal(25, rows(screen).size)

  change(screen, "select:has(option[value='Energy'])", "Energy")
  assert_equal(5, rows(screen).size)
  assert(screen.has_text?("5 of 500 stocks"))

  search(screen, "nothing is called this")
  assert_empty(rows(screen))
  assert(screen.has_text?("No stocks match your search."))
end

def test_renders_only_the_rows_around_the_scroll_position
  screen = render(StockTable)
  change(screen, "select:has(option[value='500'])", "500")
  settle(screen)
  assert_equal((1..60).to_a, ranks(screen))

  scroll(screen, 100 * 40)
  settle(screen)
  assert_equal(60, rows(screen).size)
  # 15 rows fit in 600 pixels, from row 101.
  assert_empty((101..116).to_a - ranks(screen))
  assert_equal(visible(screen)[ranks(screen).first - 1, 60].map(&:symbol), symbols(screen))

  scroll(screen, 500 * 40)
  settle(screen)
  assert_equal((441..500).to_a, ranks(screen))

  search(screen, "kestrel")
  settle(screen)
  assert_equal((1..25).to_a, ranks(screen))
end

def test_stays_sorted_while_prices_change
  screen = render(StockTable)
  before = table(screen).state(:stocks)

  5.times { table(screen).instance!.tick }
  screen.settle

  refute_equal(before, table(screen).state(:stocks))
  changes = visible(screen).map(&:change)
  assert_equal(changes.sort.reverse, changes)
  assert_equal(visible(screen).map(&:symbol), symbols(screen))
end

def test_does_not_trade_while_paused
  screen = render(StockTable)
  screen.get_by_role(:button, name: "Pause market").click
  before = table(screen).state(:stocks)

  table(screen).instance!.tick

  assert_equal(before, table(screen).state(:stocks))
  assert(screen.get_by_role(:button, name: "Resume market"))
end

def test_gives_every_stock_its_own_symbol
  symbols = StockTable.open_market.map(&:symbol)

  assert_equal(500, symbols.size)
  assert_equal(symbols, symbols.uniq)
end
