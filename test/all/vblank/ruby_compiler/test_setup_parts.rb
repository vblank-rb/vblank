# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that makes the `part` line of the game it is given.
module SetupPartsHelper
  def self.open_play(game) = game.part(:play)
end

# A part setup keeps a number in.
class SetupPartsBall
  attr_accessor :x

  def initialize = @x = 0
end

# Which part a place setup made belongs to, on the compiler (RubyCompiler::SetupParts): the part open
# on the line of setup that made it, as on today's front end, where `start_over` puts back what each
# `var` line below `part` declared and nothing above it. A place whose line cannot be told is
# refused in a game that puts a part back.
#
# There is no Ruby answer here: `part` and `start_over` are VBlank's verbs. The answer is the
# rule `.claude/dsl/variables.md` gives (what a part holds is what is made from its line on), and
# where today's front end builds the game too, its numbers.
class TestSetupParts < Minitest::Test
  include RubyAnswers

  # The numbers of +reads+ after +passes+ passes, on the front end +on+ names.
  private def numbers(passes, reads, on, &game)
    player = played_game(passes, on, &game)
    reads.map { |read| player[read] }
  end

  # The case's numbers are +expected+ on each front end +on+ names.
  private def puts_back(name, expected, reads, passes: 5, on: BOTH, &game)
    on.each { |front_end| assert_equal expected, numbers(passes, reads, front_end, &game), "#{name}, built #{front_end}" }
  end

  def test_a_local_made_above_the_part_line_stays
    puts_back("a above, b below", [5, 2], %i[a b]) do
      a = 0
      part :play
      b = 0
      game_loop do
        a += 1
        b += 1
        start_over :play if a == 3
      end
    end
  end

  def test_a_local_made_above_and_set_again_below_stays
    puts_back("a above, set again below", [12, 2], %i[a b]) do
      a = 0
      part :play
      a = 7
      b = 0
      game_loop do
        a += 1
        b += 1
        start_over :play if b == 3
      end
    end
  end

  # `start_over` puts a variable back to what power-on gave it (`.claude/dsl/variables.md`, "What goes back is what
  # power-on did"): for a local set twice in setup below the part line, the value setup left in it, 7. Today's front end
  # puts back the first value, 0, which is its own fault, so the compiler alone is held to the rule here.
  def test_a_local_set_twice_below_the_part_line_goes_back_to_what_setup_left
    puts_back("a below, set twice", [9], %i[a], on: COMPILER) do
      part :play
      a = 0
      a = 7
      k = 0
      game_loop do
        k += 1
        a += 1
        start_over :play if k == 3
      end
    end
  end

  def test_a_scene_does_not_take_a_local_of_setup_its_body_changes
    puts_back("n changed by the scene", [5, 5], %i[n m]) do
      n = 0
      m = 0
      state = 0
      scene(:level) { n += 1 }
      game_loop do
        m += 1
        state = 0
        case state
        when 0 then call :level
        end
        start_over :level if m == 3
      end
    end
  end

  def test_an_array_made_below_the_part_line_goes_back
    assert_equal [[1, 2, 3], [9, 9]], compiled_lists(%i[xs ys]) {
      ys = [0, 0]
      part :play
      xs = [1, 2, 3]
      k = 0
      game_loop do
        k += 1
        xs[0] = 7
        ys[0] = 9
        ys[1] = 9
        xs << k if k < 2
        start_over :play if k == 3
      end
    }
  end

  def test_an_array_given_items_below_the_part_line_goes_back
    assert_equal [[1, 1]], compiled_lists(%i[xs], passes: 5) { part :play; xs = [1]; k = 0; game_loop { k += 1; xs << k if xs.size < 5; start_over :play if k == 4 } }
  end

  # A block of setup's that reads the Array (a `func`'s) reaches the game block's local, as breakout's `alive` is read.
  def test_an_array_a_func_changes_goes_back
    assert_equal [[1, 0, 1]], compiled_lists(%i[alive], passes: 4) {
      part :play
      alive = Array.new(3, 1)
      k = 0
      func(:hit) { alive[k % 3] = 0 }
      game_loop do
        k += 1
        call :hit
        start_over :play if k == 3
      end
    }
  end

  private def compiled_lists(names, passes: 3, &game)
    player = played_game(passes, :compiled, &game)
    names.map { |name| player.list(name) }
  end

  def test_a_part_line_setup_cannot_place_is_refused
    refused("part in a method", /`start_over` or `keep part:` in a game where `part` is not a line of the game block that names its part/, on: :compiled) do
      SetupPartsHelper.open_play(self)
      b = 0
      game_loop do
        b += 1
        start_over :play if b == 3
      end
    end
  end

  # The part a constant names is not told by the tree, so nothing is placed in it.
  SETUP_PARTS_PLAY = :play

  def test_a_part_named_by_a_constant_is_refused
    refused("part PLAY", /in a game where `part` is not a line of the game block that names its part/, on: :compiled) do
      part SETUP_PARTS_PLAY
      b = 0
      game_loop do
        b += 1
        start_over :play if b == 3
      end
    end
    refused("a field, part in a method", /in a game where `part` is not a line of the game block that names its part/, on: :compiled) do
      SetupPartsHelper.open_play(self)
      ball = SetupPartsBall.new
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 3
      end
    end
  end

  def test_locals_set_by_one_line_go_back
    puts_back("a, b = 0, 0", [5, 2, 2], %i[k a b]) do
      k = 0
      part :play
      a, b = 0, 0
      game_loop do
        k += 1
        a += 1
        b += 1
        start_over :play if k == 3
      end
    end
  end

  # A game block with no lines has no part to find.
  def test_a_game_block_of_no_lines_builds
    refute_nil built_program(:compiled) {}
  end

  def test_an_array_of_a_block_of_setup_is_refused
    refused("ys of each", /in a game where an Array the game changes is not held by one local of the game block/, on: :compiled) do
      part :play
      k = 0
      [1].each do
        ys = [0]
        func(:grow) { ys[0] += 1 }
      end
      game_loop do
        k += 1
        call :grow
        start_over :play if k == 3
      end
    end
  end

  def test_a_local_made_under_a_test_of_setup_is_refused
    refused("b made under a test", /`start_over` or `keep part:` in a game where setup makes `b` inside a block or a test/, on: :compiled) do
      ready = true
      part :play
      b = 0 if ready
      game_loop do
        b += 1
        start_over :play if b == 3
      end
    end
  end

  # A save that keeps the part whole asks the same of the game as `start_over`: which part each number is in. Kept
  # without `b`, a load would leave `b` as it was.
  def test_keep_part_of_a_local_made_under_a_test_of_setup_is_refused
    refused("b made under a test, kept", /`start_over` or `keep part:` in a game where setup makes `b` inside a block or a test/, on: :compiled) do
      ready = true
      part :play
      a = 0
      b = 0 if ready
      files = save_data(:game) { keep part: :play }
      game_loop do
        a += 1
        b += 1
        files[0].save if b == 3
      end
    end
  end

  # Today's front end does not keep a field of a plain object as a variable here, so the rule alone is the answer.
  def test_a_field_of_an_object_made_below_the_part_line_goes_back
    puts_back("ball below", [2], %i[m], on: COMPILER) do
      m = 0
      part :play
      ball = SetupPartsBall.new
      k = 0
      game_loop do
        k += 1
        ball.x += 1
        m = ball.x
        start_over :play if k == 3
      end
    end
  end

  def test_a_field_of_an_object_made_above_the_part_line_stays
    puts_back("ball above", [5], %i[m], on: COMPILER) do
      m = 0
      ball = SetupPartsBall.new
      part :play
      k = 0
      game_loop do
        k += 1
        ball.x += 1
        m = ball.x
        start_over :play if k == 3
      end
    end
  end

  # A Hash of variables that one line of the game block makes, in a block on that line, is made in the part open there.
  def test_a_hash_of_variables_a_block_on_one_line_makes_goes_back_below_the_part_line
    puts_back("flags below", [1, 1, 1], %i[a b k], on: BOTH) do
      names = %i[a b]
      part :play
      flags = names.each_with_object({}) { |name, hash| hash[name] = var(name, 1) }
      k = 0
      game_loop do
        k += 1
        flags[:a] = 0 if k == 2
        flags[:b] = 0 if k == 3
        start_over :play if k == 4
      end
    end
  end

  def test_a_hash_of_variables_a_block_on_one_line_makes_stays_above_the_part_line
    puts_back("flags above", [0, 0, 1], %i[a b k], on: BOTH) do
      names = %i[a b]
      flags = names.each_with_object({}) { |name, hash| hash[name] = var(name, 1) }
      part :play
      k = 0
      game_loop do
        k += 1
        flags[:a] = 0 if k == 2
        flags[:b] = 0 if k == 3
        start_over :play if k == 4
      end
    end
  end

  # A call given a block that returns an object an earlier local reaches did not make it on that line: it keeps the part it was
  # made in, so it is refused in words, never taken for the line's own.
  def test_a_call_with_a_block_that_gives_back_an_older_object_is_refused
    refused("older ball", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      balls = [SetupPartsBall.new]
      part :play
      ball = balls.find { true }
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 3
      end
    end
  end

  def test_a_field_of_an_object_setup_may_swap_is_refused
    refused("ball set twice", /`start_over` or `keep part:` in a game where setup makes a field the game changes, of the object in `ball`/, on: :compiled) do
      part :play
      ball = SetupPartsBall.new
      ball = SetupPartsBall.new if ball.x.zero?
      game_loop do
        ball.x += 1
        start_over :play if ball.x == 3
      end
    end
  end

end
