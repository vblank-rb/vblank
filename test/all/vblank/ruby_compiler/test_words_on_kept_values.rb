# frozen_string_literal: true

require "test_helper"

# A word or number on a tiled screen reads where it is, what it shows and whether it shows after
# the pass has ended. What it reads keeps its own room until then. Each game is held to one that
# draws the same as literals, since the interpreter builds a game as the consoles do.
class TestWordsOnKeptValues < Minitest::Test
  private def built(&block)
    b = Builder.new
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  private def picture(program)
    screen = game_player.run(program, frames: 6).screen
    (0...16).flat_map { |y| (0...160).map { |x| screen.pixel(x, y) } }
  end

  private def game_drawing(words: [], numbers: [])
    built do
      screen :tiled
      mode = :list
      scene(:list) do
        words.each { |text, x| draw_text text, x, 0, :white }
        numbers.each { |value, x| draw_number value, x, 0, :white }
      end
      game_loop { call mode }
    end
  end

  private def assert_draws(program, **drawn)
    assert picture(program) == picture(game_drawing(**drawn)), "the game draws other than #{drawn}"
  end

  # An item read into a local, and another item read after the words.
  def test_an_item_read_into_a_local_is_not_given_to_a_later_item
    program = built do
      screen :tiled
      arr = [0, 0]
      k = 1
      sink = 0
      mode = :list
      scene(:list) do
        v = arr[k]
        draw_text "A", 0, 0, :white if v == 2
        sink = arr[k + 1]
      end
      game_loop do
        k = 0
        arr[0] = 2
        arr[1] = 4
        call mode
      end
    end

    assert_draws program, words: [["A", 0]]
  end

  # A local, and a loop the game runs after the words.
  def test_a_local_is_not_given_to_a_later_loops_count
    program = built do
      screen :tiled
      k = 1
      sink = 0
      mode = :list
      scene(:list) do
        v = k + 2
        draw_text "A", 0, 0, :white if v == 2
        m = k + 5
        m.times { sink += 1 }
      end
      game_loop do
        k = 0
        call mode
      end
    end

    assert_draws program, words: [["A", 0]]
  end

  # Each call of a method that draws keeps the local its words read.
  def test_the_local_of_a_method_that_draws_words_is_not_given_to_its_next_call
    program = built do
      screen :tiled
      n = 0
      mode = :list
      def mark(x, col)
        a = x + 1
        draw_text "A", col * 16, 0, :white if a == 4
      end
      scene(:list) do
        mark(n, 0)
        mark(n + 1, 1)
      end
      game_loop do
        n = 3
        call mode
      end
    end

    assert_draws program, words: [["A", 0]]
  end

  def test_the_local_of_a_method_that_draws_a_number_is_not_given_to_its_next_call
    program = built do
      screen :tiled
      n = 0
      mode = :list
      def num(x, col)
        a = x + 1
        draw_number a, col * 48, 0, :white
      end
      scene(:list) do
        num(n, 0)
        num(n + 4, 1)
      end
      game_loop do
        n = 3
        call mode
      end
    end

    assert_draws program, numbers: [[4, 0], [8, 48]]
  end

  # Rounds of a walk, and a number kept after them.
  def test_the_local_of_one_round_is_not_given_to_another_or_to_a_later_local
    program = built do
      screen :tiled
      n = 0
      sink = 0
      mode = :list
      scene(:list) do
        2.times do |i|
          a = n + i
          draw_number a, i * 48, 0, :white
        end
        t = n * 11
        sink = t + 1
      end
      game_loop do
        n = 3
        call mode
      end
    end

    assert_draws program, numbers: [[3, 0], [4, 48]]
  end

  # A local of a number is not worked out by the words themselves where the number changes before
  # the screen is drawn.
  def test_a_local_the_words_read_keeps_its_number_when_what_it_copied_changes
    program = built do
      screen :tiled
      n = 0
      mode = :list
      def mark(x, col)
        a = x + col
        draw_text "A", col * 16, 0, :white if a == 3
      end
      scene(:list) do
        4.times { |i| mark(n, i) }
        n += 1
      end
      game_loop do
        n = 1
        call mode
      end
    end

    assert_draws program, words: [["A", 32]]
  end

  # Two `for` loops of one index: the words of each keep the round their own test was true on.
  def test_two_for_loops_of_one_index_show_the_rounds_their_tests_held
    program = built do
      screen :tiled
      w = 0
      mode = :list
      scene(:list) do
        for i in 0...3
          draw_text "A", i * 16, 0, :white if i == w
        end
        for i in 0...3
          draw_text "B", i * 16, 8, :white if i == w
        end
      end
      game_loop do
        w = 1
        call mode
      end
    end

    want = built do
      screen :tiled
      mode = :list
      scene(:list) do
        draw_text "A", 16, 0, :white
        draw_text "B", 16, 8, :white
      end
      game_loop { call mode }
    end

    assert picture(program) == picture(want), "the game draws other than A and B in the second place"
  end

  # A long method, made a routine of its own for each call, and a number drawn from its local.
  def test_a_long_method_that_draws_words_keeps_each_calls_local
    program = built do
      screen :tiled
      n = 0
      sink = 0
      mode = :list
      def mark(x, col)
        a = x + 1
        draw_text "A", col * 16, 0, :white if a == 4
        t = 0
        45.times { |i| t = t + x + i }
        t
      end
      scene(:list) do
        sink = mark(n, 0)
        sink += mark(n + 1, 1)
        sink += mark(n + 2, 2)
      end
      game_loop do
        n = 3
        call mode
      end
    end

    assert_draws program, words: [["A", 0]]
  end
end
