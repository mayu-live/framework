AppFiles = import("./AppFiles")

def test_resolve_only_allows_paths_inside_the_app
  assert_equal("app", AppFiles.resolve("app"))
  assert_equal("app/lib", AppFiles.resolve("app/pages/../lib/"))

  assert_nil(AppFiles.resolve(nil))
  assert_nil(AppFiles.resolve("mayu.toml"))
  assert_nil(AppFiles.resolve("app/../mayu.toml"))
  assert_nil(AppFiles.resolve("../app2/secret"))
  assert_nil(AppFiles.resolve("apple"))
  assert_nil(AppFiles.resolve("app/\0"))
end

def test_entries_lists_directories_and_files_by_name
  entries = AppFiles.entries("app/pages/demos/tree")

  assert_equal(["app/pages/demos/tree/[...paths]"], entries[:directories])
  assert_includes(entries[:files], "app/pages/demos/tree/Columns.haml")
  assert_equal(entries[:files].sort, entries[:files])
end

def test_parents_and_directories_below
  assert_equal(%w[app app/pages], AppFiles.parents("app/pages/demos"))
  assert_empty(AppFiles.parents("app"))
  assert_equal(
    ["app/pages/demos/tree", "app/pages/demos/tree/[...paths]"],
    AppFiles.directories_below("app/pages/demos/tree")
  )
end

def test_href_escapes_names_and_keeps_the_view
  assert_equal("/demos/tree", AppFiles.href)
  assert_equal(
    "/demos/tree/app/%5Bid%5D/%2Bpage.haml?view=columns",
    AppFiles.href("app/[id]/+page.haml", view: "columns")
  )
end
