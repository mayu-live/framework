SnakeGame = import("./SnakeGame.haml")

def test_does_not_chain_turns_before_the_next_tick
  screen = render(SnakeGame)
  game = screen.get_component(SnakeGame)

  game.instance!.handle_turn_up
  game.instance!.handle_turn_left

  assert_equal([0, -1], game.state(:queued_direction))

  game.instance!.handle_tick

  assert_equal([0, -1], game.state(:direction))
  assert_equal([16, 7], game.state(:snake).first)
end

def test_enter_starts_a_new_game_after_game_over
  screen = render(SnakeGame)
  game = screen.get_component(SnakeGame)

  game.instance!.handle_turn_up
  9.times { game.instance!.handle_tick }

  assert(game.state(:game_over))

  game.instance!.handle_keydown({key: "Enter"})

  refute(game.state(:game_over))
  assert(game.state(:running))
  assert_equal([16, 8], game.state(:snake).first)
end

def test_enter_does_nothing_during_a_game
  screen = render(SnakeGame)
  game = screen.get_component(SnakeGame)

  game.instance!.handle_turn_up
  game.instance!.handle_tick
  game.instance!.handle_keydown({key: "Enter"})

  assert_equal([16, 7], game.state(:snake).first)
end
