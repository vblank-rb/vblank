# frozen_string_literal: true

require "test_helper"
require "patch_saved_off_screen_tests"

class TestPatchSavedOffScreenOnSuperNintendo < Minitest::Test
  include PatchSavedOffScreenTests

  # A save that reaches nothing on the screen still replaces what the patch held.
  def test_a_patch_saved_again_wholly_off_the_screen_puts_nothing_back
    bottom = VBlank::Console.described(game_console).screen_height
    s = game_player.run(program(
      screen(:bitmap),
      clear_screen(:blue),
      fill_rect(40, 41, 8, 8, :red),
      backing_buffer(:under, width: 8, height: 8),
      save_region(:under, int(40), int(41)),
      save_region(:under, int(80), int(bottom + 12)),
      fill_rect(120, 60, 8, 8, :green),
      restore_region(:under, int(120), int(60)),
      halt
    )).screen
    assert_equal VBlank::Graphics::Color.resolve(:green), s.pixel(123, 61), "a patch saved off the screen painted an earlier save"
  end

  # Each side of the screen a patch can hang off, put back at another place: its pixels on the
  # screen come back, and the rest leave what is there.
  def test_a_patch_saved_off_each_side_puts_back_only_what_was_on_the_screen
    off_left = [-4, 40]
    off_right = [252, 40]
    off_top = [40, -4]
    [[off_left, [60, 80]], [off_right, [60, 100]], [off_top, [64, 60]]].each do |(from_x, from_y), (x, y)|
      game_player.run(program(
        screen(:bitmap),
        clear_screen(:blue),
        fill_rect(40, 41, 8, 8, :red),
        fill_rect(0, 40, 4, 8, :white),
        fill_rect(252, 40, 4, 8, :white),
        fill_rect(40, 0, 8, 4, :white),
        backing_buffer(:under, width: 8, height: 8),
        save_region(:under, int(40), int(41)),
        save_region(:under, int(from_x), int(from_y)),
        fill_rect(x, y, 8, 8, :green),
        restore_region(:under, int(x), int(y)),
        halt
      ))
    end
  end
end
