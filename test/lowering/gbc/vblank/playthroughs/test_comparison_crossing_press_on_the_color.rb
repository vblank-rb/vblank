# frozen_string_literal: true

require "test_helper"
require "stringio"

# The same press on the frame a pass ends as the Advance's (test_comparison_crossing_press.rb), on
# two Game Boy Color cartridges: the second spends four frames on every third pass and reads the
# buttons on each of them, and is given the press only on the frame its count goes past the pass.
class TestComparisonCrossingPressOnTheColor < Minitest::Test
  include VBlank::Testing::PlaysAlike

  private def reading_each_frame(slow: false)
    VBlank.build("EACHFRAME", console: :gbc, frame_sync: :manual, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:sea, "." => :blue) { "........\n" * 8 }
      tiles :set, "." => :sea
      background :field, tiles: :set, map: Array.new(32) { "." * 32 }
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

  def test_a_press_reaches_the_second_on_the_frame_its_pass_ends_only
    quick = reading_each_frame
    slow = reading_each_frame(slow: true)

    (8..40).each do |start|
      assert_plays_alike quick, slow, press_after(start), "start #{start}", **settings
    end
  end

  def test_a_press_held_over_several_passes_is_seen_on_the_same_passes
    quick = reading_each_frame
    slow = reading_each_frame(slow: true)

    (8..24).each do |start|
      assert_plays_alike quick, slow, press_after(start, frames: 3), "start #{start}", **settings
    end
  end
end
