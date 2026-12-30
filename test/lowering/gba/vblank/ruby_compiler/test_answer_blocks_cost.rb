# frozen_string_literal: true

require "test_helper"

# What a block setup hands a verb that asks it for an answer as the game plays costs on the Advance
# (RubyCompiler::PerFrameVerbs#game_answer_block): the bytes of ARM the GBA lowering emits, against
# what the old front end emitted for the same games (recorded below). A bend's block runs for every
# row of every frame, so it keeps no copy of the row it is handed.
class TestAnswerBlocksCost < Minitest::Test
  # The one difference is where the answer starts: the variable the compiler keeps it in is given its first number
  # once, as the game starts, which is two instructions that never run again.
  def test_a_bend_costs_what_the_old_front_end_emitted
    assert_operator bend_size, :<=, OLD_BEND_BYTES + (2 * ARM_INSTRUCTION_BYTES)
  end

  ARM_INSTRUCTION_BYTES = 4
  # What the old front end emitted for these games. The bend is counted with the feed of its rows
  # that the screen's interrupt starts again each frame, which came later and is the same for both.
  OLD_BEND_BYTES = 1560
  OLD_ORDER_BYTES = 2504

  # Which sprite the order asks about is known while building, so the test of it costs nothing.
  def test_an_order_costs_what_the_old_front_end_emitted
    assert_operator order_size, :<=, OLD_ORDER_BYTES
  end

  private

  # The bytes of a game that puts two sprites in an order by a number per-frame code changes.
  def order_size
    built = VBlank.game("COST", consoles: %i[gba]) do
      screen :tiled
      image(:red, "#" => :red) { "################\n" * 16 }
      hero = sprite :red, at: [100, 60]
      guard = sprite :red, at: [108, 64]
      lift = 0
      draw_in_order(hero, guard) { |thing| thing == hero ? thing.bottom + lift : thing.bottom }
      game_loop { lift = (lift + 3) % 12 }
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end

  # The bytes of a tiled game whose background bends by a number per-frame code changes.
  def bend_size
    built = VBlank.game("COST", consoles: %i[gba]) do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      logo = background :logo, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      split = 40
      logo.scroll_each_row { |row| row >= split ? 3 : row % 4 }
      game_loop { split = (split + 1) % 160 }
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
