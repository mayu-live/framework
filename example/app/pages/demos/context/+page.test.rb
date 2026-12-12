Page = import("./+page.haml")

# Stands in for root.haml, which owns the site theme.
class ThemeRoot < Mayu::Component::Base
  def initialize
    @theme = "system"
  end

  def handle_set_theme(e)
    update!(@theme = e.dig(:currentTarget, :value))
  end

  def render
    H.context(theme: @theme, set_theme: H.callback(self, :handle_set_theme)) do
      H[Page]
    end
  end
end

def test_previews_override_the_theme_and_change_the_site_theme
  screen = render(ThemeRoot)

  assert(screen.get_by_text("system"))
  assert(screen.get_by_text('@@theme = "dark"'))
  assert(screen.get_by_role(:button, name: "Current theme")["disabled"])

  screen.get_by_role(:button, name: "Use Dark").click

  assert(screen.get_by_text("dark"))
  assert(screen.get_by_role(:button, name: "Use System"))
  assert(screen.get_by_role(:button, name: "Current theme")["disabled"])
end
