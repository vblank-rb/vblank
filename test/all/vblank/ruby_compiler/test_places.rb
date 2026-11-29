# frozen_string_literal: true

require "test_helper"

# A part a round of a setup loop makes.
RoundPart = Struct.new(:level)

# The places per-frame code writes live on the console: a local of setup that a block writes is a
# game variable, whichever block reads it, and two locals Ruby keeps apart are never one. Where the
# compiler cannot tell yet, it refuses in plain words and never answers otherwise than Ruby.
class TestCompilerPlaces < Minitest::Test
  Refused = VBlank::RubyCompiler::Refused

  CONSOLES = %i[gba gbc snes genesis ps1].freeze

  # A local written by a routine and only read by the loop, which calls the routine first.
  def self.read_elsewhere(plain_ruby)
    VBlank.game("READELSE", consoles: CONSOLES, plain_ruby: plain_ruby) do
      screen :bitmap
      ticks = 0
      game_loop do
        call :tick
        fill_rect 0, 0, 4, 4, :white if ticks > 2
      end
      func :tick do
        ticks += 1
      end
    end
  end

  private def played(game, frames) = game_player.run(game.program(console: game_console), frames: frames)

  def test_a_local_one_block_writes_is_read_as_the_game_has_it_in_another
    rewritten = played(TestCompilerPlaces.read_elsewhere(:rewritten), 6)
    compiled = played(TestCompilerPlaces.read_elsewhere(:compiled), 6)

    assert_equal 6, compiled[:ticks]
    assert_equal rewritten[:ticks], compiled[:ticks]
    assert_equal shown(:white), compiled.screen.pixel(1, 1)
  end

  # Ruby has three places named hp: the game block's, and one block parameter for each round.
  def test_a_block_parameter_that_shadows_a_local_is_refused_for_now
    game = VBlank.game("SHADOW", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      hp = 10
      [100, 200].each do |hp|
        func(:"heal#{hp}") { hp += 1 }
      end
      game_loop do
        hp -= 1
        call :heal100
        call :heal200
      end
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/setup runs more than once/, error.message)
    assert_match(/cannot run on the console yet/, error.message)
  end

  # Each round of a setup loop has a part of its own, held by a local of one name.
  def test_parts_held_by_a_local_of_each_round_of_a_setup_loop_are_kept_apart
    game = VBlank.game("ROUNDS", consoles: CONSOLES, plain_ruby: :compiled) do
      screen :bitmap
      a = 0
      b = 0
      [10, 20].each do |start|
        part = RoundPart.new(start)
        func(:"step#{start}") do
          part.level += 1
          start == 10 ? a = part.level : b = part.level
        end
      end
      game_loop do
        call :step10
        call :step20
      end
    end

    player = played(game, 3)
    assert_equal [13, 23], [player[:a], player[:b]]
  end

  # Ruby keeps one n for each call of the lambda.
  def test_a_local_captured_by_two_calls_of_a_lambda_is_refused_for_now
    game = VBlank.game("TWICE", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      make = lambda do |name, start|
        n = start
        func(name) { n += 1 }
      end
      make.call(:a, 0)
      make.call(:b, 50)
      game_loop do
        call :a
        call :b
      end
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/cannot run on the console yet/, error.message)
  end

  # A block parameter shadows nothing when it is the only local of its name, and runs once.
  def test_a_local_of_a_setup_block_that_runs_once_is_its_own_place
    game = VBlank.game("INNER", consoles: CONSOLES, plain_ruby: :compiled) do
      screen :bitmap
      hp = 10
      [100].each do |hp|
        func(:heal) { hp += 1 }
      end
      game_loop do
        hp -= 1
        call :heal
      end
    end

    player = played(game, 3)
    assert_equal 7, player[:hp]
    assert_equal 103, player[:hp_2]
  end

  # `lives` holds the variable its `var` line made, and `score` is a local of its own, whose
  # variable takes another name.
  def test_a_local_holding_a_var_handle_is_that_variable
    game = VBlank.game("CLASH", consoles: CONSOLES, plain_ruby: :compiled) do
      screen :bitmap
      lives = var :score, 3
      score = 0
      game_loop do
        score += 1
        lives -= 1
      end
    end

    player = played(game, 2)
    assert_equal 1, player[:score]
    assert_equal 2, player[:score_2]
  end

  def test_a_test_given_to_a_number_local_is_refused_for_now
    game = VBlank.game("TESTKEPT", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      x = 0
      game_loop { x = held(:a) }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/another kind/, error.message)
    assert_operator error.message.size, :<, 400
  end

  def test_a_local_holding_a_string_the_game_changes_is_refused_for_now
    game = VBlank.game("LABEL", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      label = "a"
      game_loop { label += "b" }
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/A place that holds a String and that the game changes cannot run on the console yet/, error.message)
  end

  # The refusal names the class the game wrote, never one of the compiler's own.
  def test_an_array_of_played_values_the_game_changes_is_refused_naming_an_array
    game = VBlank.game("ARRAY", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      a = 0
      game_loop do
        a += 1
        arr = [a, 1]
        arr = [1, a] if a > 2
        a = arr.max
      end
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/A place that holds an Array and that the game changes/, error.message)
  end

  def test_a_method_a_played_range_lacks_is_refused_naming_a_range
    game = VBlank.game("RANGE", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      lo = 0
      m = 0
      game_loop do
        lo += 1
        r = (lo..9)
        m = 1 if r.include?(4)
      end
    end

    error = assert_raises(Refused) { game.program }
    assert_match(/`include\?` on Range cannot/, error.message)
  end
end
