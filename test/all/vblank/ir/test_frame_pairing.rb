# frozen_string_literal: true

require "test_helper"

# The two markers these tests move, kept once for this file and for the tests of the same games
# on the Advance's cartridge (test/lowering/gba/vblank/ir/test_frame_pairing_cartridge.rb).
module FramePairingGames
  STEP = 8    # pixels the marker moves per frame, so its column IS the variable
  ROW = 84    # the row both markers sit on
  FRAMES = 6  # long enough to be past the first frame, short enough to stay on screen

  # A marker the program draws itself, moved one step per frame.
  private def hand_drawn_marker
    proc do
      screen :bitmap
      n = 0
      game_loop do
        clear_screen :black
        n += 1
        draw_rect_at n * FramePairingGames::STEP, FramePairingGames::ROW, 4, 4, :red
      end
    end
  end

  # The same marker as a sprite — moved the same way, but painted by the framework.
  private def sprite_marker
    proc do
      screen :tiled
      image :hero, "#" => :red do
        <<~ART
          ########
          ########
          ########
          ########
          ########
          ########
          ########
          ########
        ART
      end
      n = 0
      hero = sprite :hero, at: [0, FramePairingGames::ROW]
      game_loop do
        n += 1
        hero.move_to n * FramePairingGames::STEP, FramePairingGames::ROW
      end
    end
  end

  # A box's scene hands over to a dot's on the third pass, its scene picked straight in the
  # game loop or under a test that always holds.
  private def handover(how)
    proc do
      screen :tiled
      image(:box, "#" => :red) { "########\n" * 8 }
      image(:dot, "#" => :blue) { "########\n" * 8 }
      t = 0
      mode = :first
      scene(:first) do
        sprite :box, at: [8, 8]
        mode = :second if t == 3
      end
      scene(:second) { sprite :dot, at: [40, 8] }
      case how
      when :straight
        game_loop do
          t += 1
          call mode
        end
      when :unless
        game_loop do
          t += 1
          unless t == 0
            call mode
          end
        end
      else
        game_loop do
          t += 1
          if t == 0
            t += 1
          else
            call mode
          end
        end
      end
    end
  end

  # Which step along the row the marker is sitting on — the value it was drawn from.
  private def marker_column
    column = (0...240).step(STEP).find { |x| yield(x + 1, ROW + 1) }
    column && column / STEP
  end
end

# Which frame's numbers the picture was drawn from.
#
# A test that reads a pixel and a variable at the same moment is reading two things that
# were not necessarily decided at the same moment, and which of the two you are looking at
# depends on who drew it:
#
#   - What the program draws (a rectangle, a pixel, a picture blitted somewhere) lands on
#     the screen in the pass that drew it, so the picture and the variable agree.
#   - What the framework draws for you every frame — a sprite, a HUD number, a background's
#     scroll — is placed at the frame boundary. On the Advance it is painted in the gap before
#     the next frame, from the variables as they stand then, so the picture shows the value
#     from the pass before the one whose variables you are reading. The Color sends it from a
#     copy as the gap ends, so each pass places it before its wait, and the picture shows the
#     pass just ended (Testing#framework_drawing_lag).
#
# That is not a cost of any backend: on the Advance a position decided while a frame is being
# drawn cannot appear in that frame. The interpreter and the console agree, which is what these
# tests pin — each reads the variable and the picture from the same backend at the same moment
# and asserts how the two line up, so nothing here depends on two backends counting frames from
# the same place. The Advance's cartridge is asked the same in
# test/lowering/gba/vblank/ir/test_frame_pairing_cartridge.rb.
#
# It is pinned because getting it wrong costs an afternoon: the test says the game is drawing
# a frame early and the game is right.
class TestFramePairing < Minitest::Test
  include FramePairingGames

  def test_the_interpreter_draws_a_programs_own_marker_from_this_frames_value
    interpreter_pairs(hand_drawn_marker).each do |value, drawn|
      assert_equal value, drawn,
                   "the variable is #{value} and the picture was drawn from #{drawn.inspect}"
    end
  end

  def test_the_interpreter_draws_a_sprite_from_the_pass_its_console_places_it_from
    interpreter_pairs(sprite_marker).each do |value, drawn|
      assert_equal value - framework_drawing_lag, drawn,
                   "the variable is #{value} and the picture was drawn from #{drawn.inspect}"
    end
  end

  # A test that always holds changes nothing about which frame shows which scene, whichever of
  # its arms the scene is picked in.
  def test_a_scene_picked_under_unless_or_else_is_shown_as_one_picked_straight
    straight = handover_frames(:straight)

    assert_equal straight, handover_frames(:unless), "under `unless`"
    assert_equal straight, handover_frames(:else), "in an `else`"
  end

  private

  # Each frame as whether the box and the dot are on it.
  def handover_frames(how)
    player = game_player
    shown = []
    player.each_vblank { shown << [12, 44].map { |x| player.screen.pixel(x, 12).to_i.positive? } }
    player.run(tree_of(handover(how)), frames: FRAMES)
    shown.drop(1)
  end

  # Play the program and collect, at every frame boundary, what the variable holds and what
  # value the picture on screen was drawn from. The first boundary is left out: nothing has
  # been drawn yet, so there is no picture to pair with.
  def interpreter_pairs(source)
    interp = game_player
    pairs = []
    interp.each_vblank do |frame|
      drawn = marker_column { |x, y| interp.screen.pixel(x, y).to_i.positive? }
      pairs << [interp[:n], drawn] if frame > 1
    end
    interp.run(tree_of(source), frames: FRAMES)
    refute_empty pairs
    pairs
  end

  def tree_of(source)
    VBlank.game("PAIRING", consoles: [game_console], &source)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end
end
