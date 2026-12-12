require "date"

# Prints imported data as Ruby code, with one entry per line and closing
# brackets on their own lines, like JSON.pretty_generate.
module RubyLiteral
  extend self

  def format(value)
    case value
    when Hash
      wrap("{", value.map { |key, item| "#{format(key)} => #{format(item)}" }, "}")
    when Array
      wrap("[", value.map { format(it) }, "]")
    when Date
      "Date.new(#{value.year}, #{value.month}, #{value.day})"
    else
      value.inspect
    end
  end

  private

  def wrap(open, items, close)
    return "#{open}#{close}" if items.empty?

    "#{open}\n#{items.join(",\n").gsub(/^/, "  ")}\n#{close}"
  end
end

Default = RubyLiteral
