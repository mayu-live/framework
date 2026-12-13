# frozen_string_literal: true

require_relative "../runtime/vnodes/__test__/test_helpers"
require_relative "i18n"

class Mayu::Component::I18nTest < Minitest::Test
  include Mayu::Runtime::VNodes::TestHelpers

  I18n = Mayu::Component::I18n

  TRANSLATIONS = {
    "en" => {
      "bell" => "Bell",
      "color" => {"label" => "Color"},
      "greeting" => "Hello, %{name}!",
      "discount" => "100% off",
      "offer" => {"other" => "Save 100% today on %{count} bicycles"},
      "progress" => "%<progress>.1f%% complete",
      "items" => {"one" => "%{count} bicycle", "other" => "%{count} bicycles"}
    },
    "en-GB" => {"color" => {"label" => "Colour"}},
    "es" => {
      "color" => {"label" => "Color (es)"},
      "items" => {"one" => "%{count} bicicleta"}
    },
    "es-MX" => {"color" => {"label" => "Color (es-MX)"}},
    "sv" => {"bell" => "Ringklocka"}
  }.freeze

  AVAILABLE = %w[en-US en-GB es-ES es-MX sv-SE].freeze

  class Translated < Mayu::Component::Base
    Translations = TRANSLATIONS

    def render
      H[
        :ul,
        H[:li, _("color.label")],
        H[:li, _("bell")],
        [["ignored", 2]].map { |_, count| H[:li, _("items", count:)] }
      ]
    end
  end

  class Untranslated < Mayu::Component::Base
    def render = H[:p, _("bell")]
  end

  def test_looks_in_the_region_then_the_language_then_the_default
    assert_equal(%w[es-MX es en], I18n.lookup_order("es-MX"))
    assert_equal(%w[en-GB en], I18n.lookup_order("en-GB"))
    assert_equal(%w[en], I18n.lookup_order("en"))
    assert_equal(%w[es-MX es sv-SE sv], I18n.lookup_order("es-MX", default_locale: "sv-SE"))

    assert_equal("Colour", translate("en-GB", "color.label"))
    assert_equal("Color (es-MX)", translate("es-MX", "color.label"))
    assert_equal("Color (es)", translate("es-ES", "color.label"))
    assert_equal("Color", translate("sv-SE", "color.label"))
    assert_equal("Bell", translate("es-MX", "bell"))
  end

  def test_returns_a_key_without_text
    assert_equal("missing.key", translate("en", "missing.key"))
    assert_equal("bell.label", translate("en", "bell.label"))
    assert_equal("color", translate("en", "color"))
  end

  def test_fills_in_values
    assert_equal("Hello, Mayu!", translate("en", "greeting", name: "Mayu"))
    assert_equal("100% off", translate("en", "discount"))
  end

  def test_interpolation_preserves_literal_percent_signs
    assert_equal("Save 100% today on 2 bicycles", translate("en", "offer", count: 2))
    assert_equal("100% off", translate("en", "discount", name: "Mayu"))
    assert_equal("12.5% complete", translate("en", "progress", progress: 12.5))
  end

  def test_picks_the_plural_form
    assert_equal("0 bicycles", translate("en", "items", count: 0))
    assert_equal("1 bicycle", translate("en", "items", count: 1))
    assert_equal("2 bicycles", translate("en", "items", count: 2))
  end

  def test_each_plural_form_falls_back_on_its_own
    assert_equal("1 bicicleta", translate("es-MX", "items", count: 1))
    assert_equal("2 bicycles", translate("es-MX", "items", count: 2))
  end

  def test_components_use_the_locale_from_context
    engine = build_engine(Translated, locale: "en-GB")
    assert_items(engine, "Colour", "Bell", "2 bicycles")

    engine.root.update(
      Mayu::Runtime::VNodes::CommandCollector.new,
      page(Translated, locale: "es-MX")
    )
    assert_items(engine, "Color (es-MX)", "Bell", "2 bicycles")
  end

  def test_components_use_the_default_locale_for_missing_text
    assert_items(
      build_engine(Translated, locale: "es-MX", default_locale: "sv"),
      "Color (es-MX)", "Ringklocka", "items.other"
    )
  end

  def test_components_use_the_default_locale_without_a_locale
    assert_items(build_engine(Translated), "Color", "Bell", "2 bicycles")
    assert_items(
      build_engine(Translated, default_locale: "sv"),
      "color.label", "Ringklocka", "items.other"
    )
  end

  def test_components_without_translations_render_the_key
    assert_match("<p>bell</p>", render_html(build_engine(Untranslated).root))
  end

  def test_prefers_the_locale_the_visitor_asks_for
    {
      "es-MX,es;q=0.9,en;q=0.8" => "es-MX",
      "es-mx" => "es-MX",
      "ES-mx" => "es-MX",
      "EN-gb" => "en-GB",
      "en;q=0.5,sv" => "sv-SE",
      "sv" => "sv-SE",
      "fr,en-GB;q=0.5" => "en-GB",
      " sv " => "sv-SE"
    }.each { |header, locale| assert_preferred(locale, header) }
  end

  def test_falls_back_to_the_language_when_no_locale_matches
    assert_preferred("es-ES", "es-AR")
    assert_preferred("en-GB", "en-AU,en-GB;q=0.9")
  end

  def test_skips_languages_the_visitor_rules_out
    assert_preferred("sv-SE", "sv;q=0.5,es;q=0")
    assert_preferred("es-MX", "ES-es;q=0,es")
    assert_preferred("es-MX", "es;q=0,es-MX")
    assert_preferred("en-GB", "en-us;q=0")
    assert_preferred("en-GB", "*;q=0,en-GB")
    assert_preferred("en-US", "es;q=0,es-AR")
    assert_equal("sv-SE", I18n.preferred_locale("en;q=0", %w[sv-SE en-US]))
    assert_nil(I18n.preferred_locale("*;q=0", AVAILABLE))
  end

  def test_prefers_the_first_locale_without_a_usable_header
    [nil, "", "fr", "*", "q=;;x"].each { |header| assert_preferred("en-US", header) }
  end

  private

  def translate(locale, key, **) = I18n.translate(TRANSLATIONS, locale, key, **)

  def page(component, **context) = H[:body, H.context(**context) { H[component] }]

  def build_engine(component, **context) =
    Mayu::Runtime::Engine.new(page(component, **context), metrics: NullMetrics.new)

  def assert_items(engine, *items)
    assert_equal(items, render_html(engine.root).scan(%r{<li>(.*?)</li>}).flatten)
  end

  def assert_preferred(locale, header)
    assert_equal(locale, I18n.preferred_locale(header, AVAILABLE), "for #{header.inspect}")
  end
end
