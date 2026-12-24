# frozen_string_literal: true

require "test_helper"

# The part of a patch saved off the screen holds nothing: not what an earlier save of the same patch
# held there, though the second save writes over the first. Only a restore somewhere else shows it,
# which a sprite never does, so the tree is built by hand.
#
# Asked on every console but the Super Nintendo, whose patch is kept as rows of tiles that hold no
# mark for "nothing here", and is put back where it was kept from
# (Backends::SNES::Runtime::Paint#emit_patches).
module PatchSavedOffScreenTests
  include VBlank::IR::Build

  def test_a_patch_saved_again_partly_off_the_screen_forgets_what_it_held_there
    bottom = VBlank::Console.described(game_console).screen_height
    s = game_player.run(program(
      screen(:bitmap),
      clear_screen(:blue),
      fill_rect(40, 41, 8, 8, :red),
      backing_buffer(:under, width: 8, height: 8),
      save_region(:under, int(40), int(41)),         # the patch holds red
      save_region(:under, int(80), int(bottom - 4)), # its lower four rows hang off the bottom
      fill_rect(120, 60, 8, 8, :green),
      restore_region(:under, int(120), int(60)),
      halt
    )).screen
    assert_equal VBlank::Graphics::Color.resolve(:blue), s.pixel(123, 61), "the part saved on the screen wasn't put back"
    assert_equal VBlank::Graphics::Color.resolve(:green), s.pixel(123, 66), "the part saved off the screen painted an earlier save"
  end
end
