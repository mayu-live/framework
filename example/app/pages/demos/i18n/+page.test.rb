Page = import("./+page.haml")

def choose(screen, locale)
  radio = screen.get_by_css("input[value='#{locale}']")
  screen.fire_event(:change, radio, currentTarget: {value: locale})
end

def test_regional_files_override_their_language
  screen = render(Page)

  assert(screen.get_by_role(:heading, name: "City bicycle"))
  assert(screen.get_by_text("Color"))
  assert(screen.get_by_text("Frame"))

  choose(screen, "en-GB")

  assert(screen.get_by_text("Colour"))
  assert(screen.get_by_text("Frame"))
  assert(screen.get_by_role(:button, name: "Add to basket"))

  choose(screen, "es-MX")

  assert(screen.get_by_role(:heading, name: "Bicicleta urbana"))
  assert(screen.get_by_text("Llantas"))
  assert(screen.get_by_text("BikeCard.intl.es-MX.toml"))
  assert(screen.get_by_text("BikeCard.intl.es.toml"))
end

def test_each_locale_shows_its_flag_language_and_country
  screen = render(Page)

  assert_equal(5, screen.get_all_by_css("label img").size)
  assert(screen.get_by_text("United Kingdom"))
  assert(screen.get_by_text("México"))
  assert(screen.get_by_text("Sverige"))
end

def test_the_cart_keeps_its_count_when_the_language_changes
  screen = render(Page)

  assert(screen.get_by_text("Your cart is empty."))
  screen.get_by_role(:button, name: "Add to cart").click
  assert(screen.get_by_text("You have 1 bicycle in your cart."))
  screen.get_by_role(:button, name: "Add to cart").click

  choose(screen, "sv-SE")

  assert(screen.get_by_role(:heading, name: "Stadscykel"))
  assert(screen.get_by_text("Du har 2 cyklar i varukorgen."))
end
