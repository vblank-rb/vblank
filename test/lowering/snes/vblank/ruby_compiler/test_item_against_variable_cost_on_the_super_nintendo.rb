# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# The item read only to be compared with a variable (`:item_against_variable`) answers a place past the end with a number that is
# not the variable's. Worked out a half at a time on the 65816, that number must still cost less than the flag it replaces.
class TestItemAgainstVariableCostOnTheSuperNintendo < Minitest::Test
  include RubyAnswers

  def test_the_read_costs_less_than_one_that_keeps_a_flag
    on = code_bytes(built_program(:compiled, &game))
    off = code_bytes(built_program(:compiled, shortcuts: VBlank::RubyCompiler::Shortcuts.without(:item_against_variable), &game))

    assert_operator on, :<, off
  end

  private

  # A game that tries cells for food until one is off the snake, as a snake game does.
  def game
    proc do
      xs = Array.new(capacity: 64)
      ys = Array.new(capacity: 64)
      xs.push 3
      ys.push 4
      # `var`: `roll` writes these by their names, and a plain number nothing else writes is settled
      # when the game is built.
      food_x = var :food_x, 0
      food_y = var :food_y, 0
      placed = false
      func :spawn_food do
        placed = false
        8.times do
          unless placed
            roll :food_x, 1..28
            roll :food_y, 3..18
            placed = true
            repeat(xs.length) do |i|
              placed = false if xs[i] == food_x && ys[i] == food_y
            end
          end
        end
      end
      game_loop do
        call :spawn_food
        xs.push food_x if xs.length < 64
        ys.push food_y if ys.length < 64
      end
    end
  end

  def code_bytes(program) = VBlank::IR::Backends::SNES.new.build(program).built.bytes.fetch(:code)
end
