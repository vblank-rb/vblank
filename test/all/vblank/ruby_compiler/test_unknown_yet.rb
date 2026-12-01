# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A build that does not know yet what the game changes reads it as setup left it, and a line of it can be refused,
# or a verb raise, for that alone. The rest of the game is still walked for what it changes, whichever line comes
# first (RubyCompiler.build_onces_known).
class TestUnknownYet < Minitest::Test
  include RubyAnswers

  def test_a_verb_given_the_last_of_an_array_a_later_routine_fills
    agrees("a verb, then the filling", reads: %i[m], passes: 3, on: COMPILER) do
      xs = []
      m = 0
      func(:show) { draw_rect_at xs.last, 0, 1, 1, :red }
      func(:grow) do
        xs.push 3
        xs.shift if xs.size > 2
        m += xs.last
      end
      game_loop do
        call :grow
        call :show
      end
    end
  end

  def test_a_line_refused_in_a_routine_before_the_one_that_changes_it
    agrees("a line, then the change", reads: %i[m n], passes: 3, on: COMPILER) do
      way = nil
      m = 0
      n = 0
      func(:show) { n += way.size > 2 ? 1 : 10 unless way.nil? || way.is_a?(Integer) }
      func(:turn) { way = m }
      game_loop do
        call :turn
        m += 1
        call :show
      end
    end
  end

  # The first line refused is the one named, whatever the rest of the game raises.
  def test_the_first_line_is_the_one_named
    refused("the first of two", /`reverse` on String/, on: :compiled) do
      m = 0
      name = "ab"
      func(:show) { m += 1 if name.reverse == "ba" }
      func(:other) { m += name.tr("a", "b").size }
      game_loop do
        call :show
        call :other
      end
    end
  end

  # A routine the refused line never reached is missing from the rest, and the line is named all the same.
  def test_the_first_line_is_named_over_what_it_leaves_undone
    refused("a routine left out", /`reverse` on String/, on: :compiled) do
      m = 0
      name = "ab"
      game_loop do
        m += 1 if name.reverse == "ba"
        func(:late) { m += 1 }
        call :late
      end
    end
  end
end
