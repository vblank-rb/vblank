# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A Struct a part keeps in its own Array.
OnceBird = Struct.new(:x, :y)

# A part whose initialize makes its own Array, fills it and declares the routine that moves it.
class OnceFlock
  def initialize(game)
    @birds = Array.new(capacity: 4)
    3.times { |i| @birds << OnceBird.new(i, 0) }
    game.func(:flock_tick) { @birds.each { |bird| bird.y += bird.x + 1 } }
  end
end

# A part made once in the game loop, which declares a routine, is made while the game builds, as
# a part above the loop is: the routine's body is game code, run where the routine is called.
class TestPartDeclaringARoutineInAMakeOnce < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "OnceBird", "OnceFlock"]

  def test_the_part_fills_its_array_once_and_its_routine_moves_it
    agrees("@flock ||= OnceFlock.new(self); call :flock_tick", reads: %i[passes], passes: 3, on: COMPILER) do
      passes = 0
      game_loop do
        @flock ||= OnceFlock.new(self)
        call :flock_tick
        passes += 1
      end
    end
  end
end
