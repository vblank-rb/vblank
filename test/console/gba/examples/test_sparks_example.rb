# frozen_string_literal: true

require "test_helper"
require "stringio"

ShareableConstants.require_file(VBlank.root.join("examples/sparks").to_s)

# The sparks example: a pool of particles walked every frame, each drawn as a sprite. These
# assert what a player sees: sparks appear and fall. The shower on the Advance's cartridge, read
# in the emulator, is in test/lowering/gba/examples/test_sparks_example_cartridge.rb.
class TestSparksExample < Minitest::Test
  YELLOW = Color.resolve(:yellow)

  private def yellow_rows(screen)
    (0...160).select { |y| (0...240).any? { |x| screen.pixel(x, y) == YELLOW } }
  end

  def test_sparks_appear_and_fall_down_the_screen
    early = yellow_rows(game_player.run(Sparks.program, frames: 4).screen)
    later = yellow_rows(game_player.run(Sparks.program, frames: 40).screen)

    refute_empty early, "sparks are drawn"
    assert_operator later.max, :>, early.max, "and they fall"
    assert_operator later.length, :>, early.length, "with more of them alive as frames go by"
  end

  # A full Array gives its oldest spark's slot to the new one, so a spark is still born every
  # frame long after every slot has been used. Only a spark just born is this close to the top
  # edge: one that has fallen for a few frames is further down.
  def test_the_shower_keeps_going_once_every_slot_has_been_used
    screen = game_player.run(Sparks.program, frames: Sparks::SLOTS * 4).screen

    refute_empty yellow_rows(screen).select { |y| y < 4 }, "a new spark is at the top of the screen"
  end
end
