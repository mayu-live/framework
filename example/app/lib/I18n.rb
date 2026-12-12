# Looks up text in a component's translations. Klenod loads the TOML files
# named `Component.intl.<locale>.toml` next to a component into its
# `Translations` constant, which maps each locale to the contents of its file.
#
# A component can define a short helper for its own translations:
#
#   def t(key, **) = I18n.translate(Translations, @@locale, key, **)
module I18n
  DEFAULT_LOCALE = "en"

  extend self

  # The locales to look in, most specific first: "es-MX" gives
  # ["es-MX", "es", "en"]. A regional file therefore only needs the text that
  # differs from its language.
  def lookup_order(locale)
    [locale, locale[/\A[^-]+/], DEFAULT_LOCALE].uniq
  end

  # `key` can reach into tables with dots, as in "actions.add". With `count`,
  # the key names a table with the entries `one` and `other`. That is enough
  # for the languages here, but others, such as Polish, need more forms.
  #
  # `%{name}` in the text is replaced by the value with that name. A key
  # without any text is returned as it is, so it is easy to spot on the page.
  def translate(translations, locale, key, count: nil, **values)
    if count
      key = "#{key}.#{(count == 1) ? "one" : "other"}"
      values[:count] = count
    end

    path = key.split(".")
    text = lookup_order(locale).lazy.filter_map { translations.dig(it, *path) }.first
    return key unless text

    values.empty? ? text : format(text, values)
  end
end

Default = I18n
