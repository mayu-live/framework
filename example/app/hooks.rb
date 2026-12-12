Locales = import("./lib/Locales")

# Runs once for each new page load. Components read the result through
# `session_context`.
def self.prepare_session(request)
  header = request.headers["accept-language"]

  {locale: Mayu::Component::I18n.preferred_locale(header, Locales.keys)}
end
