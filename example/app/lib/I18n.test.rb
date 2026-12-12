I18n = import("./I18n")

TRANSLATIONS = {
  "en" => {
    "color" => "Color",
    "bell" => "Bell",
    "greeting" => "Hello, %{name}!",
    "items" => {"one" => "%{count} bicycle", "other" => "%{count} bicycles"}
  },
  "en-GB" => {"color" => "Colour"},
  "es" => {"color" => "Color", "items" => {"one" => "%{count} bicicleta"}},
  "es-MX" => {"color" => "Color (MX)"}
}.freeze

def t(locale, key, **) = I18n.translate(TRANSLATIONS, locale, key, **)

def test_looks_in_the_region_then_the_language_then_english
  assert_equal(%w[es-MX es en], I18n.lookup_order("es-MX"))
  assert_equal(%w[en-GB en], I18n.lookup_order("en-GB"))
  assert_equal(%w[en], I18n.lookup_order("en"))

  assert_equal("Colour", t("en-GB", "color"))
  assert_equal("Bell", t("en-GB", "bell"))
  assert_equal("Color (MX)", t("es-MX", "color"))
  assert_equal("Bell", t("es-MX", "bell"))
  assert_equal("Color", t("sv-SE", "color"))
end

def test_returns_a_key_without_text
  assert_equal("missing.key", t("en-US", "missing.key"))
end

def test_fills_in_values
  assert_equal("Hello, Mayu!", t("en-US", "greeting", name: "Mayu"))
end

def test_picks_the_plural_form
  assert_equal("0 bicycles", t("en-US", "items", count: 0))
  assert_equal("1 bicycle", t("en-US", "items", count: 1))
  assert_equal("2 bicycles", t("en-US", "items", count: 2))
end

def test_each_plural_form_falls_back_on_its_own
  assert_equal("1 bicicleta", t("es-MX", "items", count: 1))
  assert_equal("2 bicycles", t("es-MX", "items", count: 2))
end
