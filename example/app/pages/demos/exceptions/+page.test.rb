Page = import("./+page.haml")

# The counters, in the order that they are on the page.
CALLBACK, RENDER, FIRST_BOUNDARY, SECOND_BOUNDARY = 0, 1, 2, 3

def increment(counter) = screen.get_all_by_role(:button, name: "Increment")[counter].click

def reset(counter) = screen.get_all_by_role(:button, name: "Reset")[counter].click

def counts = screen.get_all_by_role(:status).map(&:text)

def render_errors(&) = capture_patches(&).grep(Mayu::Runtime::Commands::RenderError)

def test_an_exception_in_a_callback_leaves_the_count_alone
  render(Page)
  5.times { increment(CALLBACK) }

  error = assert_raises(RuntimeError) { increment(CALLBACK) }

  assert_equal("Error inside a callback", error.message)
  assert_match(/check_limit!.*next_count.*handle_increment/m, error.backtrace.first(3).join("\n"))
  assert_equal(%w[5 0 0 0], counts)

  reset(CALLBACK)

  assert_equal(%w[0 0 0 0], counts)
end

def test_an_uncaught_render_exception_keeps_the_last_render
  render(Page)
  5.times { increment(RENDER) }

  errors = render_errors { increment(RENDER) }

  assert_equal(["Error while rendering"], errors.map(&:message))
  assert_match(/check_limit!.*display_count.*render/m, errors.first.backtrace.first(3).join("\n"))
  assert_equal(%w[0 5 0 0], counts)

  reset(RENDER)

  assert_equal(%w[0 0 0 0], counts)
end

def test_an_error_boundary_replaces_only_what_is_inside_it
  render(Page)
  2.times { increment(SECOND_BOUNDARY) }
  5.times { increment(FIRST_BOUNDARY) }

  errors = render_errors { increment(FIRST_BOUNDARY) }

  assert_empty(errors)
  assert(screen.get_by_text("Error while rendering"))
  assert_equal(%w[0 0 2], counts)

  screen.get_by_role(:button, name: "Try again").click

  assert_equal(%w[0 0 0 2], counts)
end
