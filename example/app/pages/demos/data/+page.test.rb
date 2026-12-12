require "date"

Page = import("./+page.haml")
RubyLiteral = import("./RubyLiteral")
Poem = import("./poem.txt")
Squad = import("./squad.json")
Festival = import("./festival.toml")
Recipes = import("./recipes.yaml")

def test_shows_each_format
  screen = render(Page)

  %w[Text JSON TOML YAML].each do |title|
    assert(screen.get_by_role(:heading, name: title))
  end

  %w[poem.txt squad.json festival.toml recipes.yaml].each do |filename|
    assert(screen.get_by_text(filename))
  end
end

def test_imports_files_as_ruby_values
  assert_equal(4, Poem.lines.length)
  assert_equal("Molecule Man", Squad.dig("members", 0, "name"))
  assert_equal(Date.new(2027, 6, 18), Festival["starts_on"])
  assert_equal(["Main stage", "Lakeside"], Festival["stages"].map { it["name"] })
  assert_equal(4, Recipes.dig("pancakes", "servings"))
  assert_equal(2, Recipes.dig("tomato_soup", "servings"))
  assert_equal(true, Recipes.dig("tomato_soup", "vegetarian"))
end

def test_imported_values_are_deeply_frozen
  values = [Poem, Squad, Festival, Recipes]

  while (value = values.pop)
    assert_predicate(value, :frozen?)
    values.concat(value.to_a.flatten) if value.is_a?(Hash) || value.is_a?(Array)
  end
end

def test_formats_values_as_ruby_code
  value = {
    "name" => "Mayu\n",
    "on" => Date.new(2027, 6, 18),
    "acts" => ["One", {"two" => true}],
    "empty" => []
  }

  assert_equal(<<~'RUBY'.chomp, RubyLiteral.format(value))
    {
      "name" => "Mayu\n",
      "on" => Date.new(2027, 6, 18),
      "acts" => [
        "One",
        {
          "two" => true
        }
      ],
      "empty" => []
    }
  RUBY
end
