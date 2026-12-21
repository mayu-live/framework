CodePopover = import("./CodePopover")

def render_popover(**props)
  render(CodePopover, "puts 1", summary: "Show source", language: "ruby", **props)
end

def test_deferred_source_is_rendered_when_the_popover_opens
  screen = render_popover(defer: true, fallback_href: "https://example.com/source")

  refute(screen.has_css?("pre"))
  assert_equal("https://example.com/source", screen.get_by_css("a")["href"])

  screen.fire_event(:toggle, screen.get_by_css("[popover]"))

  assert_equal("puts 1", screen.get_by_css("pre code").text)
  refute(screen.has_css?("a"))
end

def test_source_is_rendered_at_once_without_defer
  assert_equal("puts 1", render_popover.get_by_css("pre code").text)
end
