# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a sound driver woken once a frame on the screen's blank costs a game that is asking nothing
# new of its sound, against the same game with no driver. A game names its tune every pass, so
# that request goes through the list on every frame of walking about.
class TestQuietWakeCost < Minitest::Test
  Score = VBlank::Audio::Score
  Console = VBlank::Console::ADVANCE
  FRAME_RATE = Rational(Console.cycles_a_second, Console.cycles_a_frame)

  # The driver's wake over the old sound's blank, in instructions a frame: its own counts and
  # ticks. Raise it only for work the sound needs.
  DRIVER_OVER_OLD = 100
  # A tune already playing, named `this_frame: true` again: a few compares, no request.
  NAMED_AGAIN = 32

  private def instructions_a_frame(driver:, names:)
    notes = (0..7).map { |at| Score::Note.new(at: at * 24, key: :C4) }
    tune = Score.new(tempo: 150, length: 192, parts: [Score::Part.new(notes: notes)])
    rate = FRAME_RATE
    rom = VBlank.build("QUIETWAKE", console: :gba, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: rate) if driver
      music = songs :music, [tune]
      music.play 0
      game_loop do
        case names
        when :plain then music.play 0
        when :this_frame then music.play 0, this_frame: true
        else wait_vblank
        end
      end
    end
    VBlank::Diagnostics::Profiler.run(rom, frames: 60, picture: false).samples_per_frame
  end

  def test_a_quiet_wake_costs_little_more_than_the_old_blank
    over = instructions_a_frame(driver: true, names: :plain) - instructions_a_frame(driver: false, names: :plain)
    assert_operator over, :<=, DRIVER_OVER_OLD
  end

  def test_naming_the_tune_that_is_playing_this_frame_costs_next_to_nothing
    [false, true].each do |driver|
      over = instructions_a_frame(driver: driver, names: :this_frame) - instructions_a_frame(driver: driver, names: :never)
      assert_operator over, :<=, NAMED_AGAIN, "driver: #{driver}"
    end
  end
end
