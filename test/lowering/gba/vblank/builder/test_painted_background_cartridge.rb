# frozen_string_literal: true

require "test_helper"
require "differential"
require "all/vblank/builder/test_painted_background"

# The Advance cartridge of a game with a background on a painted screen beside a screen drawn
# from tiles, or on a tear-free one. Each game halts, and the picture it stops on is compared with
# the interpreter's. What the games show is asked of every run in
# test/all/vblank/builder/test_painted_background.rb.
class TestPaintedBackgroundCartridge < Minitest::Test
  include PaintedBackgroundGames
  include Differential

  def test_a_painted_scenes_background_is_stamped_beside_a_tiled_one
    assert_same_picture(scene_sign_game(halting_on: 2), halting_on: 2)
  end

  def test_the_background_is_stamped_on_both_pages_of_a_tear_free_scene
    assert_same_picture(scene_sign_game(halting_on: 2, tear_free: true), halting_on: 2)
  end

  def test_the_background_is_stamped_again_after_the_tiled_scene
    assert_same_picture(scene_sign_game(halting_on: 8, back: true), halting_on: 8)
  end

  def test_a_background_put_up_at_the_start_is_stamped_onto_the_painted_screen
    assert_same_picture(setup_sign_game(halting_on: 2), halting_on: 2)
    assert_same_picture(setup_sign_game(halting_on: 6), halting_on: 6)
  end

  # Each game halts on its +halting_on+th pass, and the console is given room to reach it.
  private def assert_same_picture(program, halting_on:)
    assert_backends_agree(program, frames: halting_on, console_frames: halting_on + 30)
  end
end
