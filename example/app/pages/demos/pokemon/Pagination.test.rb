Pagination = import("./Pagination.haml")

def render_pagination(page:, total_pages:, total: total_pages * 24)
  render(
    Pagination,
    id: "pages",
    page:,
    total_pages:,
    total:,
    per_page: 24,
    per_page_options: [24, 48],
    per_row: 6,
    per_row_options: [4, 6],
    link_params: {q: "char"},
    on_change_per_page: nil,
    on_change_per_row: nil
  )
end

def disabled_steps(screen) = screen.get_all_by_css("[aria-disabled=true]").map { it.text.strip }

def test_pagination_items
  pagination = render_pagination(page: 1, total_pages: 1).get_component(Pagination).instance!

  items = ->(page, total_pages) {
    pagination.pagination_items(page:, total_pages:, window_size: 5)
  }

  assert_equal([1], items.call(1, 1))
  assert_equal([1, 2, 3, 4, 5, 6, 7], items.call(4, 7))
  assert_equal([1, 2, 3, 4, 5, 6, 7, 8, 9], items.call(1, 9))
  assert_equal([1, 2, 3, 4, 5, 6, 7, :gap, 10], items.call(1, 10))
  assert_equal([1, 2, 3, 4, 5, 6, 7, :gap, 50], items.call(5, 50))
  assert_equal([1, :gap, 4, 5, 6, 7, 8, :gap, 50], items.call(6, 50))
  assert_equal([1, :gap, 23, 24, 25, 26, 27, :gap, 50], items.call(25, 50))
  assert_equal([1, :gap, 43, 44, 45, 46, 47, :gap, 50], items.call(45, 50))
  assert_equal([1, :gap, 44, 45, 46, 47, 48, 49, 50], items.call(46, 50))
  assert_equal([1, :gap, 44, 45, 46, 47, 48, 49, 50], items.call(50, 50))

  (10..20).each do |total|
    (1..total).each do |page|
      shown = items.call(page, total)
      assert_equal(9, shown.length)
      assert_includes(shown, page)
    end
  end
end

def test_links_keep_the_query_and_disable_steps_at_the_ends
  screen = render_pagination(page: 1, total_pages: 3, total: 60)

  assert_equal("Showing 1–24 of 60", screen.get_by_css("p").text.split.join(" "))
  assert_equal(["Previous"], disabled_steps(screen))
  assert_equal("?q=char&page=2&per_page=24", screen.get_by_css("a[rel=next]")["href"])

  screen = render_pagination(page: 3, total_pages: 3, total: 60)

  assert_equal("Showing 49–60 of 60", screen.get_by_css("p").text.split.join(" "))
  assert_equal(["Next"], disabled_steps(screen))
end

def test_the_gaps_open_a_picker_with_every_page
  screen = render_pagination(page: 20, total_pages: 50)
  picker = screen.get_by_css("[popover]")

  assert_equal([picker["id"]] * 2, screen.get_all_by_css("button[popovertarget]").map { it["popovertarget"] })
  assert_equal((1..50).map(&:to_s), screen.get_all_by_css("[popover] a").map { it.text.strip })
  assert_equal("20", screen.get_by_css("[popover] [aria-current=page]").text.strip)

  number = screen.get_by_css("input[type=number]")
  assert_equal(%w[page 1 50 20], %w[name min max value].map { number[it] })
  hidden = screen.get_all_by_css("input[type=hidden]").to_h { [it["name"], it["value"]] }
  assert_equal({"q" => "char", "per_page" => "24"}, hidden)
end

def test_there_is_no_picker_when_all_pages_are_shown
  assert_empty(render_pagination(page: 1, total_pages: 9).query_all_by_css("[popover]"))
end

def test_the_choices_press_the_current_value
  screen = render_pagination(page: 1, total_pages: 3)

  assert_equal(%w[4 6 24 48], screen.get_all_by_css("button[aria-pressed]").map { it["value"] })
  assert_equal(%w[6 24], screen.get_all_by_css("button[aria-pressed=true]").map { it["value"] })
end
