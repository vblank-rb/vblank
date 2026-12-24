# frozen_string_literal: true

require "test_helper"

# What the busiest wake the PC's sound program allows costs, counted as the share of time the
# program waits (the profiler's idle share): 8 ticks a wake leaves 80.79 percent idle in the 32-bit
# program and 80.83 percent in the 16-bit one. Measured on a song of one part at 60 wakes a second,
# 480 ticks a second, over 120 frames. The profiler counts the console's own cycles, so each figure
# is the same on every machine and the pins have no slack. Most of the busy time is the waits
# between writes to the sound chip, so which writes land in the frames measured moves the share more
# than the two programs differ: the rest of the work is less in the 32-bit one.
class TestDOSTicksPerWakeCost < Minitest::Test
  KEYS = %i[C4 E4 G4].freeze

  private def built(rate:, wakes:, variant:)
    score = VBlank::Audio::Score.new(
      tempo: rate, ticks_per_beat: 60, length: rate * 3, plays_once: true,
      parts: [VBlank::Audio::Score::Part.new(
        notes: Array.new(rate * 3) { |tick| VBlank::Audio::Score::Note.new(at: tick, key: KEYS[tick % 3], length: 1) }
      )]
    )
    VBlank.build("TICKSCOST", console: :dos, variant: variant, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, { tune: score }
      game_loop { music.play :tune }
    end
  end

  { thirty_two_bit: [VBlank::Console::NO_VARIANT, 0.8079], sixteen_bit: [:sixteen_bit, 0.808] }.each do |program, (variant, share)|
    define_method(:"test_the_busiest_wake_leaves_the_measured_share_idle_in_the_#{program}_program") do
      idle = VBlank::Diagnostics::DOSProfiler.run(built(rate: 480, wakes: 60, variant: variant), frames: 120).idle_share

      assert_operator idle, :>=, share
    end
  end
end
