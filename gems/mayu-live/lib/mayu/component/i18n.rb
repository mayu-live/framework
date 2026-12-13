# frozen_string_literal: true

# Copyright Andrés Alin <andreas.alin@gmail.com>
#
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.

require "http/accept"

module Mayu
  module Component
    # Looks up text in a component's translations. Klenod loads the files named
    # `Component.intl.<locale>.toml` next to a component into its
    # `Translations` constant, which maps each locale to the contents of its
    # file.
    module I18n
      DEFAULT_LOCALE = "en"
      INTERPOLATION = /%(?:%|\{[^}]+\}|<[^>]+>[-+ #.\d]*[aAbBcdeEfgGiopsuxX])/

      module Helper
        private

        # The component's text for `key` in the locale provided above it with
        # `H.context(locale:)`. `H.context(default_locale:)` changes the locale
        # that fills in missing text. See I18n.translate.
        def _(key, count: nil, **values)
          translations = self.class.const_defined?(:Translations) ? self.class::Translations : {}
          default_locale = @__context[:default_locale] || DEFAULT_LOCALE
          locale = @__context[:locale] || default_locale

          I18n.translate(translations, locale, key, default_locale:, count:, **values)
        end
      end

      class << self
        # The locales to look in, most specific first: "es-MX" gives
        # ["es-MX", "es", "en"]. A regional file therefore only needs the text
        # that differs from its language.
        def lookup_order(locale, default_locale: DEFAULT_LOCALE)
          [locale, default_locale]
            .flat_map { |name| [name.to_s, language(name)] }
            .uniq
        end

        # `key` can reach into tables with dots, as in "actions.add". With
        # `count`, the key names a table with the entries `one` and `other`.
        # Languages with more plural forms, such as Polish, are not covered.
        #
        # `%{name}` in the text is replaced by the value with that name, and
        # `%{count}` by the count. A key without any text is returned as it is,
        # so it is easy to spot on the page.
        def translate(translations, locale, key, default_locale: DEFAULT_LOCALE, count: nil, **values)
          key = key.to_s

          if count
            key = "#{key}.#{(count == 1) ? "one" : "other"}"
            values[:count] = count
          end

          path = key.split(".")
          text =
            lookup_order(locale, default_locale:)
              .lazy
              .filter_map { |name| find_text(translations[name], path) }
              .first
          return key unless text

          values.empty? ? text : text.gsub(INTERPOLATION) { |directive| format(directive, values) }
        end

        # The locale in `available` that suits an Accept-Language header best,
        # or the first one that wasn't ruled out when nothing matches.
        # Returns nil when no locale is eligible. `available` lists the preferred
        # region of each language first: with "es-ES" before "es-MX", a visitor
        # asking for "es" or "es-AR" gets "es-ES".
        def preferred_locale(accept_language, available)
          rejected, preferred = language_ranges(accept_language).partition { |range| range.quality_factor.zero? }
          excluded = rejected.map { |range| range.locale.downcase }
          requested = preferred.map { |range| range.locale.downcase } - ["*"]

          # Only when no locale matches as asked for, so that "en-AU,en-GB"
          # gives "en-GB" and not the first English locale.
          ranges = (requested + requested.map { |range| language(range) }).uniq
          ranges.push("*")
          ranges.lazy.filter_map { |range| match_locale(available, range, excluded) }.first
        end

        private

        def language(locale) = locale.to_s[/\A[^-]+/].to_s

        def find_text(table, path)
          text = path.reduce(table) { |entry, name| entry[name] if entry.is_a?(Hash) }
          text.to_s unless text.nil? || text.is_a?(Hash)
        end

        def match_locale(available, range, excluded)
          available.find do |locale|
            tag = locale.downcase
            # A more specific positive range can override a broader exclusion.
            matches_range?(tag, range) && excluded.none? do |rejection|
              matches_range?(tag, rejection) && matches_range?(rejection, range)
            end
          end
        end

        def matches_range?(tag, range)
          range == "*" || tag == range || tag.start_with?("#{range}-")
        end

        # A missing or malformed header has no preferences.
        def language_ranges(accept_language)
          header = accept_language.to_s.strip
          return [] if header.empty?

          HTTP::Accept::Languages.parse(header)
        rescue HTTP::Accept::ParseError
          []
        end
      end
    end
  end
end
