Tree = import("./Tree.haml")

def directory(screen, path)
  screen.query_all_by_css("button").find { it["value"] == path }
end

def open?(screen, path) = directory(screen, path)&.[]("aria-expanded") == "true"

def open_menu(screen, path)
  screen.fire_event(
    :contextmenu,
    directory(screen, path),
    {currentTarget: {value: path}, clientX: 10, clientY: 20}
  )
end

def test_directories_open_and_close
  screen = render(Tree)

  assert(open?(screen, "app"))
  refute(open?(screen, "app/pages"))

  directory(screen, "app/pages").click
  assert(open?(screen, "app/pages"))

  directory(screen, "app/pages").click
  refute(open?(screen, "app/pages"))
end

def test_the_directories_above_the_selected_file_start_open
  screen = render(Tree, selected_path: "app/pages/demos/tree/Tree.haml")

  assert(open?(screen, "app/pages/demos/tree"))
  assert_equal("Tree.haml", screen.get_by_css("a[aria-current]").text.strip)
end

def test_the_context_menu_expands_and_collapses_everything_below
  screen = render(Tree)
  directory(screen, "app/pages").click

  open_menu(screen, "app/pages/demos")
  screen.get_by_text("Expand all").click

  assert(open?(screen, "app/pages/demos"))
  assert(open?(screen, "app/pages/demos/tree/[...paths]"))
  refute(open?(screen, "app/components"))

  open_menu(screen, "app/pages/demos")
  screen.get_by_text("Collapse all").click

  refute(open?(screen, "app/pages/demos"))
  assert(open?(screen, "app/pages"))

  # What was below is closed too, not just hidden.
  directory(screen, "app/pages/demos").click
  refute(open?(screen, "app/pages/demos/tree"))
end
