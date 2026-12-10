# frozen_string_literal: true

require "test_helper"

# A part that paints in the gap between frames only while one of its methods says so, as a queue of
# pictures does.
class KnownNowPainter
  def initialize(bar)
    @bar = bar
    @now = false
  end

  def paint_now(at)
    @now = true
    paint(at)
    @now = false
  end

  def paint(at)
    @bar.set_tile(at, 0, "l", now: @now)
    @bar.set_tile(at + 1, 0, "d", now: @now)
  end
end

# What a field of a part costs on the Advance, in the bytes of ARM the GBA lowering emits, where the
# game sets it to a number written in the game and reads it in the lines straight after
# (Walk#note_known_field): the field is the number there, as a local is until its next write, so the
# test of it is not built. By hand, the number written in place.
class TestKnownFieldsCost < Minitest::Test
  # A whole number put in a variable: the number and the variable's address, each from the pool
  # beside the code, and the store. The part's field is still written, since a bend or another
  # routine may read it.
  STORE_OF_A_NUMBER = 16

  def test_a_field_set_then_read_in_the_lines_after_costs_its_stores_past_the_number_by_hand
    assert_operator through_a_field - in_place, :<=, 2 * STORE_OF_A_NUMBER,
                    "@now = true; paint(at); @now = false emits more than its stores past now: true in place"
  end

  private

  def through_a_field
    emitted_size do
      painter = KnownNowPainter.new(@bar)
      step = 0
      game_loop do
        step += 1
        painter.paint_now(step % 4)
      end
    end
  end

  def in_place
    emitted_size do
      step = 0
      game_loop do
        step += 1
        @bar.set_tile step % 4, 0, "l", now: true
        @bar.set_tile (step % 4) + 1, 0, "d", now: true
      end
    end
  end

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:dark, "#" => :blue) { "########\n" * 8 }
      image(:light, "#" => :white) { "########\n" * 8 }
      tiles :set, "d" => :dark, "l" => :light
      @bar = status_bar :bar, tiles: :set, top: 100, map: ["dddd"]
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
