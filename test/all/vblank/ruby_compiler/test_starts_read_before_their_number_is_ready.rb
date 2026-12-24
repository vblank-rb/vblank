# frozen_string_literal: true

require "test_helper"

# A number of the setting up that a later line holds gets its start when the game is switched on.
# A number that is drawn, or loaded from save memory, is not ready then: the start reads it after
# the draw or the load. The clock's readings are in test/clock_tests.rb.
class TestStartsReadBeforeTheirNumberIsReady < Minitest::Test
  def test_a_field_given_a_drawn_number_in_a_sum_starts_at_the_draw
    player = play do
      made = Struct.new(:x).new(rand(4..4) + 1)
      seen = 0
      game_loop do
        made.x += 1 if pressed(:a)
        seen = made.x
      end
    end

    assert_equal 5, player[:seen]
  end

  # `after` reads `sum`, not the saved number itself, and must still start after it.
  def test_a_sum_and_a_field_given_a_saved_number_start_with_it
    player = play do
      best = save_var :best, 3
      sum = best + 0
      made = Struct.new(:x).new(best + 1)
      after = Struct.new(:x).new(sum + 2)
      seen = 0
      game_loop do
        if pressed(:a)
          sum += 1
          made.x += 1
          after.x += 1
        end
        seen = sum * 100 + made.x * 10 + after.x
      end
    end

    assert_equal 345, player[:seen]
  end

  private def play(&game)
    block = VBlank::RubyCompiler.game_block(game, VBlank::RubyCompiler::Settings.new)
    game_player(save: SaveImage.new(kilobytes: 32)).run(VBlank::Cartridge::EvaluatedGame.new(block).program, frames: 3)
  end
end
