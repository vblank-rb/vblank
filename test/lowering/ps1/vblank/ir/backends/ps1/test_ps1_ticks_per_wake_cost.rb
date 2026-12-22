# frozen_string_literal: true

require "test_helper"

# What the busiest wake the PlayStation's sound program allows costs, counted as the share of time
# the program waits (the profiler's idle share): 12 ticks a wake leaves 97.37 percent idle. Measured
# on a song of one part at 60 wakes a second, 720 ticks a second, over 120 frames. The profiler
# counts the console's own cycles, so the figure is the same on every machine and the pin has no
# slack.
class TestPS1TicksPerWakeCost < Minitest::Test
  KEYS = %i[C4 E4 G4].freeze

  private def built(rate:, wakes:)
    score = VBlank::Audio::Score.new(
      tempo: rate, ticks_per_beat: 60, length: rate * 3, plays_once: true,
      parts: [VBlank::Audio::Score::Part.new(
        notes: Array.new(rate * 3) { |tick| VBlank::Audio::Score::Note.new(at: tick, key: KEYS[tick % 3], length: 1) }
      )]
    )
    VBlank.build("TICKSCOST", console: :ps1, out: nil, err: nil) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, { tune: score }
      game_loop { music.play :tune }
    end
  end

  def test_the_busiest_wake_leaves_the_measured_share_idle
    idle = VBlank::Diagnostics::PS1Profiler.run(built(rate: 720, wakes: 60), frames: 120).idle_share

    assert_operator idle, :>=, 0.973768
  end
end
