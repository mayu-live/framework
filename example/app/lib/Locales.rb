# The locales a visitor can choose, with the names of the language and the
# country in that language. The first one of a language is used when a visitor asks for a
# region that isn't here.
LOCALES = {
  "en-US" => {language: "English", country: "United States"},
  "en-GB" => {language: "English", country: "United Kingdom"},
  "es-ES" => {language: "Español", country: "España"},
  "es-MX" => {language: "Español", country: "México"},
  "sv-SE" => {language: "Svenska", country: "Sverige"}
}.freeze

Default = LOCALES
