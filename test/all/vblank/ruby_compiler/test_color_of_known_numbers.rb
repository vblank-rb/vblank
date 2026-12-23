# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# Colours mixed from the numbers a walk hands a helper, for a walk of more rounds than are
# otherwise written out. Two of them: a Game Boy Color holds four in a square of its screen, black
# among them.
module LongWalkShades
  def self.shade(number) = VBlank::Graphics::Color.rgb((number % 2) * 31, 0, 31)
end

# `Graphics::Color.rgb(1, 9, 3)` and `Color.resolve(:red)` given numbers and names written out are
# one number, whether the line is in setup or in a scene's own lines. Held to Ruby's answer.
class TestColorOfKnownNumbers < Minitest::Test
  include RubyAnswers

  def test_rgb_of_written_numbers_in_a_scene
    agrees("Color.rgb(3, 5, 7) in a scene", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      mode = :one
      scene :one do
        a = VBlank::Graphics::Color.rgb(3, 5, 7)
        mode = :two
      end
      scene :two do
        mode = :one
      end
      game_loop do
        case mode
        when :one then call :one
        when :two then call :two
        end
      end
    end
  end

  def test_rgb_of_a_loop_s_numbers_in_a_scene
    agrees("Color.rgb(n, 9, 31 - n) in a scene", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      mode = :one
      scene :one do
        3.times { |n| a += VBlank::Graphics::Color.rgb(n, 9, 31 - n) }
        mode = :two
      end
      scene :two do
        mode = :one
      end
      game_loop do
        case mode
        when :one then call :one
        when :two then call :two
        end
      end
    end
  end

  def test_a_color_name_resolved_in_a_scene
    agrees("Color.resolve(:red) in a scene", reads: %i[a], passes: 4, on: COMPILER) do
      a = 0
      mode = :one
      scene :one do
        a = VBlank::Graphics::Color.resolve(:red)
        mode = :two
      end
      scene :two do
        mode = :one
      end
      game_loop do
        case mode
        when :one then call :one
        when :two then call :two
        end
      end
    end
  end

  # A colour is a number the build must know, so a walk whose rounds mix colours is written out,
  # however many rounds it has: each round's number is then known.
  MANY_ROUNDS = VBlank::RubyCompiler::Loops::MOST_ROUNDS_WRITTEN_OUT + 36

  # A local of the pass set before the walk holds what the rounds added to it.
  def test_rgb_of_the_numbers_of_a_long_walk
    agrees("Color.rgb in a walk of many rounds", reads: %i[a], passes: 3, on: COMPILER) do
      a = 0
      pass = 0
      game_loop do
        pass += 1
        sum = pass
        (0...MANY_ROUNDS).each { |n| sum += VBlank::Graphics::Color.rgb(n % 32, 9, 5) }
        a = sum
      end
    end
  end

  def test_a_long_walk_paints_the_colours_a_helper_mixes
    assert_painted_shades do
      screen :bitmap
      first = 0
      game_loop do
        (first...(first + MANY_ROUNDS)).each { |n| fill_rect(n, 4, 1, 1, LongWalkShades.shade(n)) }
      end
    end
  end

  def test_a_long_walk_paints_the_colours_the_verb_mixes
    assert_painted_shades do
      screen :bitmap
      game_loop do
        MANY_ROUNDS.times { |n| fill_rect(n, 4, 1, 1, rgb((n % 2) * 31, 0, 31)) }
      end
    end
  end

  # The walk inside is the one written out: the outer one stays a loop the game runs.
  def test_a_long_walk_inside_a_walk_the_game_runs_paints_its_colours
    assert_painted_shades do
      screen :bitmap
      rows = 0
      game_loop do
        rows = 1
        rows.times do
          (0...MANY_ROUNDS).each { |n| fill_rect(n, 4, 1, 1, LongWalkShades.shade(n)) }
        end
      end
    end
  end

  # Count loops and `for` and `while` alike: a walk the game would run whose rounds mix colours.
  def test_a_long_for_walk_paints_its_colours
    assert_painted_shades do
      screen :bitmap
      game_loop do
        for n in 0...MANY_ROUNDS
          fill_rect(n, 4, 1, 1, LongWalkShades.shade(n))
        end
      end
    end
  end

  def test_a_long_while_paints_its_colours
    assert_painted_shades do
      screen :bitmap
      game_loop do
        n = 0
        while n < MANY_ROUNDS
          fill_rect(n, 4, 1, 1, LongWalkShades.shade(n))
          n += 1
        end
      end
    end
  end

  # A walk refused though it was written out gives one error, not one for each round: the number
  # mixed is one the game keeps, so no way of building the walk makes it known.
  def test_a_long_walk_mixing_a_number_the_game_keeps_has_one_problem
    error = assert_raises(VBlank::BuildError) do
      built_program(:compiled) do
        screen :bitmap
        a = 0
        v = 0
        game_loop do
          v = (v + 1) % 32
          MANY_ROUNDS.times { |n| a += rgb(v, 0, 5) }
          pixel 1, 1, :red if a > 9
        end
      end
    end

    # One problem is one line.
    assert_equal 1, error.message.lines.size, error.message[0, 2000]
  end

  LIMIT = VBlank::RubyCompiler::Loops::MOST_STATEMENTS_WRITTEN_OUT_FOR_COLOR

  def test_a_walk_written_out_for_its_colours_builds_at_the_most_statements
    built_program(:compiled, &painting(LIMIT))
  end

  def test_a_walk_written_out_for_its_colours_past_the_most_statements_is_refused
    refused("a walk of #{LIMIT + 1} rounds", too_long(LIMIT + 1), &painting(LIMIT + 1))
  end

  # The walk inside is written out in each round of the one around it, so both count.
  def test_walks_inside_walks_count_together
    refused("160 walks of 240 rounds", too_long(160)) do
      screen :bitmap
      game_loop do
        160.times { |y| 240.times { |x| pixel(x, y, rgb(y % 32, x % 32, 5)) } }
      end
    end
  end

  # The walk inside mixes no colour. It is tried written out, taken back and run as a loop, and
  # only the loop's lines count.
  def test_a_walk_inside_that_is_taken_back_counts_once
    built_program(:compiled) do
      a = 0
      b = 0
      game_loop do
        70.times do |n|
          a += rgb(n % 32, 0, 5)
          200.times { b += 1; b += 2; b += 3; b += 4; b += 5; b += 6; b -= 20 }
        end
      end
    end
  end

  # The walk inside mixes the number of the walk around it, so writing the inner one out does
  # not make it known: the walk around it has its turn, and the inner one stays a loop. Three
  # rows of it are enough, and few enough for a console to paint in one pass.
  def test_a_walk_mixing_the_number_of_the_walk_around_it_paints_its_colours
    player = game_player.run(built_program(:compiled) do
      screen :bitmap
      game_loop do
        MANY_ROUNDS.times do |y|
          if y < 3
            MANY_ROUNDS.times do |x|
              pixel(x, 8, :white)
              pixel(x, y, LongWalkShades.shade(y))
            end
          end
        end
      end
    end, frames: 4)

    assert_equal Array.new(3) { |y| LongWalkShades.shade(y) }, Array.new(3) { |y| player.screen.pixel(7, y) }
  end

  # The walk taken back leaves nothing behind: the lines it recorded, and the locals it set.
  def test_a_walk_taken_back_records_its_lines_once
    agrees("a walk whose lines write a variable", reads: %i[a b total], passes: 3, on: COMPILER) do
      a = 0
      b = 0
      total = 0
      game_loop do
        a += 1
        b = 0
        total = 0
        MANY_ROUNDS.times do |n|
          b += 1
          total += VBlank::Graphics::Color.rgb(n % 32, 0, 5)
        end
      end
    end
  end

  def test_a_walk_taken_back_leaves_the_locals_as_they_were
    agrees("a walk setting a local the lines after it read", reads: %i[z a], passes: 3, on: COMPILER) do
      a = 0
      z = 0
      game_loop do
        k = 0
        a = 0
        MANY_ROUNDS.times do |n|
          k = n
          a += VBlank::Graphics::Color.rgb(k % 32, 0, 5)
        end
        z = k - (MANY_ROUNDS - 1)
      end
    end
  end

  private def painting(rounds)
    proc do
      screen :bitmap
      game_loop do
        rounds.times { |n| pixel(n % 160, n / 160, rgb((n % 2) * 31, 0, 31)) }
      end
    end
  end

  # The refusal of the walk at +rounds+ rounds: it names the line, the rounds and the colour.
  private def too_long(rounds) = /test_color_of_known_numbers\.rb:\d+: A walk of #{rounds} rounds that mixes a color with `rgb`/

  private def assert_painted_shades(&game)
    player = game_player.run(built_program(:compiled, &game), frames: 4)
    painted = Array.new(MANY_ROUNDS) { |n| player.screen.pixel(n, 4) }

    assert_equal Array.new(MANY_ROUNDS) { |n| LongWalkShades.shade(n) }, painted
  end
end
