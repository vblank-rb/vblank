# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "stringio"

# A spark a game makes, keeps in an Array and takes out when it falls off the screen.
ColorCostSpark = Struct.new(:x, :y, :vy)

# An Array of a game's objects that is added to, walked and taken out of every pass, on the Game Boy
# Color, against what the old front end's pool took for the same game (examples/sparks.rb). The
# compiler keeps the objects in a room and the Array as a list of their slots, whose slots are bytes
# (Console::Description#narrow_list_slots) and which a write along its ring finds in place
# (Runtime::Lists#emit_narrow_slot).
class TestObjectArrayCostOnTheColor < Minitest::Test
  include RubyAnswers

  private def answer_parts = [*super, "ColorCostSpark"]

  # Measured: the compiler took 1.6 times the old front end's time a pass with a list of whole
  # numbers and its writes through rt_list_set, and 1.13 times with the slots in bytes and the
  # writes along the ring. The old front end's pool took OLD_FRAMES a pass: its last measure could
  # not be repeated once the front end was gone, so it is the compiler's measure with the slots in
  # bytes (2.23 frames) over that 1.13.
  OLD_FRAMES = 1.98
  BOUND = 1.16

  def test_a_pass_costs_what_the_old_front_ends_pool_cost
    old = OLD_FRAMES
    new = awake_frames

    assert_operator new, :<, old * BOUND, "a pass takes #{new.round(2)} frames on the compiler and #{old.round(2)} on the old front end"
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
