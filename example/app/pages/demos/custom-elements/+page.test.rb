Page = import("./+page.haml")

def select(screen, name)
  screen.query_all_by_css("button").find { it["value"] == name }.click
end

def add_moon(screen)
  screen.get_by_role(:button, name: "Add a moon").click
end

def nested?(screen, *names)
  screen.has_css?(names.map { "[name=\"#{it}\"][kind]" }.join(" > "))
end

def test_bodies_are_nested_in_what_they_orbit
  screen = render(Page)

  assert(nested?(screen, "Sun", "Earth", "Moon"))
  assert(nested?(screen, "Sun", "Jupiter", "Callisto"))
end

def test_moons_can_have_moons
  screen = render(Page)

  select(screen, "Moon")
  add_moon(screen)
  assert(nested?(screen, "Earth", "Moon", "Biscuit"))

  select(screen, "Biscuit")
  assert(screen.get_by_role(:button, name: "Add a moon")["disabled"])
end

def test_removing_a_moon_removes_its_moons_and_selects_its_parent
  screen = render(Page)

  select(screen, "Mars")
  add_moon(screen)
  select(screen, "Biscuit")
  add_moon(screen)
  assert(nested?(screen, "Mars", "Biscuit", "Pebble"))

  screen.get_by_role(:button, name: "Remove Biscuit").click

  refute(nested?(screen, "Biscuit"))
  refute(nested?(screen, "Pebble"))
  assert(screen.has_css?("[name=Mars][selected]"))
end

def test_selecting_a_body_with_the_event_from_its_element
  screen = render(Page)

  screen.fire_event(:bodyselect, screen.get_by_css("[speed]"), detail: {name: "Venus"})

  assert(screen.has_css?("[name=Venus][selected]"))
end

def test_the_outline_shows_the_attributes_of_the_selected_body
  screen = render(Page)
  tag = ->(name) { screen.query_all_by_css("button").find { it["value"] == name }.text }

  assert_includes(tag.call("Earth"), 'period="365"')
  refute_includes(tag.call("Mars"), "period")

  select(screen, "Mars")

  refute_includes(tag.call("Earth"), "period")
  assert_includes(tag.call("Mars"), 'period="687"')
end
