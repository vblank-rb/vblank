# frozen_string_literal: true

require "test_helper"

# An `if` on `a && b` where `b` reads an Array at a place the build cannot prove is in it costs what the same
# test written as an `if` inside an `if` does, and an `if` with nothing after it costs no more than on the front end
# that does not check places.
class TestJoinedTestsCost < Minitest::Test
  def test_a_joined_test_that_checks_a_place_costs_a_branch_inside_a_branch
    joined = proc do
      screen :bitmap
      xs = Array.new(capacity: 20)
      ys = Array.new(capacity: 20)
      found = -1
      n = 0
      game_loop do
        n += 1
        xs.push n if xs.length < 12
        ys.push n if ys.length < 12
        repeat(xs.length) do |i|
          found = i if xs[i] == n && ys[i] == n
        end
      end
    end
    nested = proc do
      screen :bitmap
      xs = Array.new(capacity: 20)
      ys = Array.new(capacity: 20)
      found = -1
      n = 0
      game_loop do
        n += 1
        xs.push n if xs.length < 12
        ys.push n if ys.length < 12
        repeat(xs.length) do |i|
          if xs[i] == n
            found = i if ys[i] == n
          end
        end
      end
    end

    assert_operator emitted_size(:compiled, &joined), :<=, emitted_size(:compiled, &nested)
  end

  def test_an_if_with_no_else_costs_no_more_than_the_old_front_end_emitted
    game = proc do
      screen :bitmap
      n = 0
      found = 0
      game_loop do
        n += 1
        found = n if n > 5
        found = 0 if n > 100
      end
    end

    # The old front end emitted 508 bytes for this game.
    assert_operator emitted_size(:compiled, &game), :<=, 508
  end

  private

  def emitted_size(front_end, &game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: front_end, &game)
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
