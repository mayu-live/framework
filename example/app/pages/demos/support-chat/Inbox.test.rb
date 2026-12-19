Inbox = import("./Inbox.haml")

# Answers instead of a language model, and remembers what it was told.
class FakeChat
  attr_reader :messages

  def initialize(answer)
    @answer = answer
    @messages = []
  end

  def complete(message)
    @messages << message
    @answer.respond_to?(:call) ? @answer.call : @answer
  end
end

# Refs point at their elements once every component has started.
def render_inbox
  screen = render(Inbox)
  refs = inbox(screen).state(:form_refs).values + inbox(screen).state(:input_refs).values
  20.times { refs.all?(&:attached?) ? break : screen.settle }
  screen
end

def inbox(screen) = screen.get_component(Inbox)
def instance(screen) = inbox(screen).instance!
def threads(screen) = inbox(screen).state(:threads)
def thread(screen, name) = threads(screen).find { it.name == name }
def names(screen) = threads(screen).map(&:name)
def rows(screen) = screen.get_all_by_css("[role=listitem]")
def row(screen, name) = rows(screen).find { it.text.include?(name) }
def conversation(screen, name) = screen.get_by_css("section[aria-label='Conversation with #{name}']")
def history(screen, name) = conversation(screen, name).get_all_by_css("[role=log] p").map { it.text.strip }.reverse
def open_names(screen) = names(screen).reject { conversation(screen, it)["hidden"] }

# The next message, without the time it takes to type it.
def tick(screen)
  id = instance(screen).next_writer or return

  instance(screen).start_typing(id)
  instance(screen).send_next_message(id)
  screen.settle
end

def open_conversation(screen, name)
  screen.fire_event(:click, row(screen, name).get_by_css("button"), currentTarget: {value: thread(screen, name).id})
end

def suggestions(screen, name) = conversation(screen, name).get_all_by_css("[aria-label='Suggested replies'] button").map { it.text.strip }

# Every test that replies has to replace the chats, so that no test makes a
# request.
def fake_chats(screen, name, answer: "Good.\nThanks.", suggester: FakeChat.new("Why?\nHow?"))
  chat = FakeChat.new(answer)
  inbox(screen).state(:chats)[thread(screen, name).id] = chat
  instance(screen).define_singleton_method(:build_chat) { |_| suggester }
  instance(screen).define_singleton_method(:reading_time) { 0 }
  instance(screen).define_singleton_method(:typing_time) { |_| 0 }
  chat
end

def reply(screen, name, text, **)
  chat = fake_chats(screen, name, **)
  id = thread(screen, name).id
  screen.fire_event(
    :submit,
    conversation(screen, name).get_by_css("form"),
    currentTarget: {dataset: {thread: id}, formData: {reply: text}}
  )
  wait_for_answer(screen, name)
  chat
end

# A failed request is logged, and that can wait for the terminal. Then the
# answer and the suggestions come after the page has settled.
def wait_for_answer(screen, name)
  screen.settle
  Async::Task.current.with_timeout(1) do
    sleep(0.001) while thread(screen, name).then { it.answering || it.suggestions.empty? }
  end
  screen.settle
end

def test_the_customer_who_writes_moves_to_the_top_of_the_list
  screen = render_inbox
  open_conversation(screen, "Leia Organa")

  # The customer in the open conversation goes before the others.
  tick(screen)

  assert_equal(["Leia Organa", "Luke Skywalker", "Han Solo"], names(screen).first(3))
  assert_equal(names(screen), rows(screen).map { |row| names(screen).find { row.text.include?(it) } })
  assert_equal(Inbox::CUSTOMERS["Leia Organa"].first(2), history(screen, "Leia Organa"))
  assert_equal(0, thread(screen, "Leia Organa").unread)

  before = threads(screen).to_h { [it.name, it.unread] }
  tick(screen)
  writer = threads(screen).first
  refute_equal("Leia Organa", writer.name)
  assert_equal(before.fetch(writer.name) + 1, writer.unread)
  assert_equal(["Leia Organa"], open_names(screen))
end

def test_a_customer_waits_until_there_is_a_reply
  screen = render_inbox
  assert(row(screen, "Leia Organa").has_css?("svg"))

  reply(screen, "Leia Organa", "Which droid?", answer: -> { raise "No connection" })
  refute(row(screen, "Leia Organa").has_css?("svg"))

  open_conversation(screen, "Leia Organa")
  tick(screen)
  assert(row(screen, "Leia Organa").has_css?("svg"))
  assert_equal(0, thread(screen, "Leia Organa").waited)
end

def test_opens_one_conversation_at_a_time_and_marks_it_as_read
  screen = render_inbox
  assert_equal(["Luke Skywalker"], open_names(screen))
  assert_equal(1, thread(screen, "Darth Vader").unread)

  open_conversation(screen, "Darth Vader")

  assert_equal(["Darth Vader"], open_names(screen))
  assert_equal(0, thread(screen, "Darth Vader").unread)
  call = screen.element_calls.last
  assert_equal(["focus", "Reply to Darth Vader"], [call[:method], call[:node]["aria-label"]])
end

def test_a_model_writes_the_next_messages_after_a_reply
  screen = render_inbox
  open_conversation(screen, "Han Solo")

  chat = reply(screen, "Han Solo", "  Try turning it off.  ", answer: "1. \"I *did*.\"\n---\n2. Now we are falling.\n")

  assert_equal(
    ["You wrote:\nMy hyperdrive is broken again.\n\nThe support agent replied:\nTry turning it off."],
    chat.messages
  )
  assert_equal("Han Solo", names(screen).first)
  assert_equal(["My hyperdrive is broken again.", "Try turning it off.", "I did."], history(screen, "Han Solo"))
  assert_equal(["focus", "reset"], screen.element_calls.map { it[:method] })

  2.times { tick(screen) }
  assert_equal("Now we are falling.", history(screen, "Han Solo").last)

  chat = reply(screen, "Han Solo", "Hold on!")
  assert_equal(
    ["You wrote:\nI did.\nNow we are falling.\n\nThe support agent replied:\nHold on!"],
    chat.messages
  )
end

def test_asks_the_model_again_when_it_fails_once
  screen = render_inbox
  answers = ["", "Which shaft?"]

  chat = reply(screen, "Luke Skywalker", "no", answer: -> { answers.shift })

  assert_equal(2, chat.messages.size)
  assert_equal("Which shaft?", history(screen, "Luke Skywalker").last)
  refute(screen.has_text?("The language model didn't answer"))
end

def test_sticks_to_the_script_when_the_model_fails
  screen = render_inbox
  open_conversation(screen, "Leia Organa")

  reply(screen, "Leia Organa", "Which droid?", answer: -> { raise "No connection" })

  assert_equal("Which droid?", history(screen, "Leia Organa").last)
  assert(screen.has_text?("The language model didn't answer, so the customers stick to their script."))

  tick(screen)
  assert_equal("It is rather urgent.", history(screen, "Leia Organa").last)
end

def test_suggests_scripted_replies_until_there_is_an_answer
  screen = render_inbox
  scripted = Inbox::SUGGESTIONS["Luke Skywalker"]
  assert_equal(scripted.first(3), suggestions(screen, "Luke Skywalker"))

  # The model isn't asked when it has just failed.
  suggester = FakeChat.new("Why?")
  reply(screen, "Luke Skywalker", scripted.first, answer: -> { raise "No connection" }, suggester:)

  assert_empty(suggester.messages)
  assert_equal(scripted[1, 3], suggestions(screen, "Luke Skywalker"))
end

def test_a_model_suggests_replies_to_an_answer
  screen = render_inbox
  suggester = FakeChat.new("1. Was the shaft yours?\n2. Was the shaft yours?\n3. #{"Very long. " * 10}\n")

  reply(screen, "Luke Skywalker", "Which shaft?", answer: "The deep one.\nHello?", suggester:)

  assert_equal(["Was the shaft yours?"], suggestions(screen, "Luke Skywalker"))
  assert_equal(
    ["Luke Skywalker: I lost my lightsaber. Is that covered?\nSupport agent: Which shaft?\nLuke Skywalker: The deep one."],
    suggester.messages
  )
end

def test_suggests_scripted_replies_when_the_model_has_none
  screen = render_inbox

  reply(screen, "Luke Skywalker", "Which shaft?", suggester: FakeChat.new(-> { raise "No connection" }))

  assert_equal("Good.", history(screen, "Luke Skywalker").last)
  assert_equal(Inbox::SUGGESTIONS["Luke Skywalker"].first(3), suggestions(screen, "Luke Skywalker"))
  refute(screen.has_text?("The language model didn't answer"))
end

def test_sends_a_suggested_reply_and_keeps_the_draft
  screen = render_inbox
  chat = fake_chats(screen, "Luke Skywalker")
  text = suggestions(screen, "Luke Skywalker").first

  screen.fire_event(
    :click,
    conversation(screen, "Luke Skywalker").get_all_by_css("[aria-label='Suggested replies'] button").first,
    currentTarget: {value: text, dataset: {thread: thread(screen, "Luke Skywalker").id}}
  )
  screen.settle

  assert_equal([text, "Good."], history(screen, "Luke Skywalker").last(2))
  assert_equal(1, chat.messages.size)
  assert_equal(["focus"], screen.element_calls.map { it[:method] })
end

def test_drops_suggestions_that_come_after_the_next_reply
  screen = render_inbox
  answered = thread(screen, "Luke Skywalker")

  instance(screen).replace(answered.reply("Which shaft?"))
  instance(screen).show_suggestions(answered, ["Why?"])

  assert_empty(thread(screen, "Luke Skywalker").suggestions)
end

def test_ignores_an_empty_reply
  screen = render_inbox
  before = history(screen, "Leia Organa")

  chat = reply(screen, "Leia Organa", "  ")

  assert_equal(before, history(screen, "Leia Organa"))
  assert_empty(chat.messages)
  assert_empty(screen.element_calls)
end

def test_does_not_finish_a_message_when_someone_replies_or_pauses_first
  screen = render_inbox
  id = threads(screen).last.id
  before = threads(screen)

  instance(screen).start_typing(id)
  screen.settle
  assert_includes(rows(screen).last.text, "typing…")

  screen.get_by_role(:button, name: "Pause messages").click
  assert_nil(instance(screen).next_writer)
  instance(screen).send_next_message(id)
  screen.settle
  assert_equal(before, threads(screen))

  screen.get_by_role(:button, name: "Resume messages").click
  instance(screen).replace(threads(screen).last.with(answering: true))
  instance(screen).send_next_message(id)
  screen.settle
  assert_equal(before.map(&:messages), threads(screen).map(&:messages))
end

def test_customers_stop_when_they_have_nothing_more_to_say
  screen = render_inbox

  50.times { tick(screen) }

  Inbox::CUSTOMERS.each do |name, lines|
    written = thread(screen, name).messages.map(&:text)
    assert_equal(lines.first(written.size), written)
  end
  assert_nil(instance(screen).next_writer)
end

def test_longer_messages_take_longer_to_type
  instance = instance(render_inbox)

  assert_equal(1.5, instance.typing_time("Hi!"))
  assert_equal(4.0, instance.typing_time("a" * 40))
  assert_equal(8.0, instance.typing_time("a" * 160))
end

def test_tells_the_model_who_it_plays_but_not_the_script
  Inbox::CUSTOMERS.each do |name, lines|
    message = Inbox.system_message(name)
    assert_includes(message, name)
    assert_includes(message, Inbox::VOICES.fetch(name))
    lines.each { refute_includes(message, it) }
  end
end
