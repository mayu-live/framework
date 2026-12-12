Page = import("./+page.haml")

def test_renders_silent_haml_examples_and_toggles_a_branch
  screen = render(Page)

  assert_equal(
    "Silent Haml control flow",
    screen.get_by_role(:heading, name: "Silent Haml control flow").text
  )
  assert_equal("1", screen.get_by_css("strong").text)

  screen.get_by_role(:button, name: "show_if=true").click

  assert_equal(
    "false",
    screen.get_by_role(:button, name: "show_if=false").text
  )
end

def test_the_controls_change_the_examples
  screen = render(Page)
  paragraphs = -> { screen.get_all_by_css("p").map(&:text) }

  assert_includes(paragraphs.call, "The if branch")
  assert_includes(paragraphs.call, "The unless branch")
  assert_includes(paragraphs.call, "Stopped early")
  assert_includes(paragraphs.call, "Alpha selected")

  screen.get_by_role(:button, name: "show_if=true").click
  screen.get_by_role(:button, name: "show_unless=false").click
  screen.get_by_role(:button, name: "stop=true").click
  screen.fire_event(:change, screen.get_by_css("select"), {currentTarget: {value: "beta"}})

  assert_includes(paragraphs.call, "The else branch")
  assert_includes(paragraphs.call, "The unless else branch")
  refute_includes(paragraphs.call, "Stopped early")
  assert_includes(paragraphs.call, "stop")
  assert_includes(paragraphs.call, "Beta selected")
  assert_equal("5", screen.get_by_css("strong").text)
end
