# frozen_string_literal: true

require "test_helper"
require "stringio"
require "comparison_games"

# A press on the frame the first cartridge goes past a pass, compared at the end of each pass
# with `reads_buttons_every_frame:` a block. The second cartridge is given that press on the
# frame its own count goes past the pass, which is where its game begins the next pass and reads
# the buttons for it. It is not given the press on the pass's other frames, even where its game
# reads the buttons on them too, or it would see the press on several frames and a pass early.
#
# The first cartridge counts a pass a frame. The second spends four frames on every third pass
# and reads the buttons on each of them; both count the frames they saw A held in +a_seen+.
class TestComparisonCrossingPress < Minitest::Test
  include ComparisonGames
  include VBlank::Testing::PlaysAlike

  private def reading_each_frame(slow: false)
    VBlank.build("EACHFRAME", console: :gba, frame_sync: :manual, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      passes = var :passes, 0
      a_seen = var :a_seen, 0
      game_loop do
        wait_vblank
        a_seen += 1 if held(:a)
        if slow
          if passes % 3 == 2
            3.times do
              wait_vblank
              a_seen += 1 if held(:a)
            end
          end
        end
        passes += 1
      end
    end
  end

  # +frames+ of A pressed, starting after +start+ frames.
  private def press_after(start, frames: 1)
    VBlank.playthrough("press") do
      wait frames: start
      hold :a, frames: frames
      wait frames: 20
    end
  end

  private def settings
    { by_passes: :passes, passes_compared_at: :end, readings: { a_seen: :a_seen },
      reads_buttons_every_frame: ->(_game) { true } }
  end

  # A one-frame press that falls before the second's slow pass, on its last frame or after it:
  # the second sees A on one frame, as the first does, whichever frame it starts on.
  def test_a_press_reaches_the_second_on_the_frame_its_pass_ends_only
    quick = reading_each_frame
    slow = reading_each_frame(slow: true)

    (8..40).each do |start|
      assert_plays_alike quick, slow, press_after(start), **settings
    end
  end

  # A press held for three frames: the first sees it on three passes, and so does the second.
  def test_a_press_held_over_several_passes_is_seen_on_the_same_passes
    quick = reading_each_frame
    slow = reading_each_frame(slow: true)

    (8..24).each do |start|
      assert_plays_alike quick, slow, press_after(start, frames: 3), **settings
    end
  end
end
