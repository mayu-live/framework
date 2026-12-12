Columns = import("./Columns.haml")

def columns(screen) = screen.query_all_by_css("ul").map { it["aria-label"] }

def marked(screen) = screen.query_all_by_css("a[aria-current]").map { [it["title"], it["aria-current"]] }

def test_starts_with_the_app_directory
  screen = render(Columns)

  assert_equal(%w[app], columns(screen))
  assert_empty(marked(screen))
end

def test_a_file_has_a_column_for_each_directory_above_it
  screen = render(Columns, selected_path: "app/pages/demos/tree/Tree.haml")

  assert_equal(%w[app app/pages app/pages/demos app/pages/demos/tree], columns(screen))
  assert_equal(
    [%w[pages true], %w[demos true], %w[tree true], %w[Tree.haml page]],
    marked(screen)
  )
end

def test_a_directory_also_shows_its_own_column
  screen = render(Columns, selected_path: "app/pages")

  assert_equal(%w[app app/pages], columns(screen))
  assert_equal([%w[pages page]], marked(screen))
end

def test_links_stay_in_the_columns_view
  screen = render(Columns, selected_path: "app/pages")

  assert(screen.query_all_by_css("a").all? { it["href"].end_with?("?view=columns") })
end
