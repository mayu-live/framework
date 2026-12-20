CodeBlock = import("./CodeBlock.haml")
Highlight = import("/components/UI/Highlight.haml")

def render_block(**props)
  code = Mayu::Runtime::H[Highlight, "puts 1", class: "language-ruby", **props]
  render(CodeBlock, code)
end

def test_shows_the_filename_above_the_code
  screen = render_block(filename: "app/models/Post.rb")

  assert(screen.has_text?("app/models/Post.rb"))
  assert_equal("puts 1", screen.get_by_css("pre code").text)
  assert_nil(screen.get_by_css("pre code")["filename"])
end

def test_has_no_header_without_a_filename
  screen = render_block

  assert_equal("puts 1", screen.get_by_css("pre").text)
  refute(screen.has_css?("i"))
end
