# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stringio"

# A spark a game makes, keeps in an Array and takes out when it falls off the screen.
ColorCostSpark = Struct.new(:x, :y, :vy)

# An Array of a game's objects that is added to, walked and taken out of every pass, on the Game Boy
# Color, against the cost the compiler was measured at. The compiler keeps the objects in a
# room and the Array as a list of their slots, whose slots are bytes
# (Console::Description#narrow_list_slots) and which a write along its ring finds in place
# (Runtime::Lists#emit_narrow_slot).
class TestObjectArrayCostOnTheColor < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ColorCostSpark"]

  # The frames a pass may stay awake for. Measured on 2026-12-13 with `rom.profile(settle: 300,
  # frames: 300)` on this game built by the compiler for the Color: 2.23 frames. The budget is that
  # measure with a little room, so a change that makes the pass dearer fails here. It guards
  # against regression and is no claim about what the Color could do.
  BUDGET_FRAMES = 2.3

  def test_a_pass_stays_inside_the_measured_budget
    awake = awake_frames

    assert_operator awake, :<, BUDGET_FRAMES, "a pass takes #{awake.round(2)} frames on the Color"
  end

  private

  def game
    proc do
      screen :bitmap
      seed 0x5EED
      sparks = Array.new(capacity: 32)
      game_loop do
        clear_screen :black
        sparks.shift if sparks.size == 32
        sparks << ColorCostSpark.new(rand(0..238), 0, rand(1..3))
        sparks.delete_if do |s|
          s.y += s.vy
          draw_rect_at s.x, s.y, 2, 2, :yellow
          s.y >= screen_height
        end
      end
    end
  end

  # The frames a pass is awake for: the share of the frames not spent asleep, over the passes played.
  def awake_frames
    block = game_block_for(:compiled, game, rooms: { ColorCostSpark => 72 })
    rom = VBlank.game("COLOR COST", consoles: %i[gba gbc], &block).build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, settle: 300, frames: 300)
    (1 - result.idle_share) * 300 / result.passes
  end
end
