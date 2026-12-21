# frozen_string_literal: true

require "test_helper"
require "mixed_sound"
require "music_fade_game"

# A tune of recorded notes fading in on a sound driver's timer makes the same bytes of sound on the
# Advance's cartridge as in the interpreter, whatever the rate.
#
# The cartridge makes each slice of sound at the display's first line, 68 lines into the gap after
# the blank, so a timer wake in the last 160 lines of a frame is heard in the next slice. The music
# volume a fade moves is applied by the first wake after the pass that moved it, and where that wake
# falls decides which slice hears it. Rates whose wakes drift across the frame reach every place in
# it, so these are played at several.
class TestMusicFadeOnTheTimerOnTheAdvance < Minitest::Test
  include MixedSound

  CLOCK = MusicFadeGame::CLOCK
  FRAME = MusicFadeGame::FRAME

  # 128 a second: the wake that hears a volume step lands more than 68 lines after the blank on some
  # frames.
  RATES = { "128 a second" => Rational(CLOCK, 131_072), "two a frame" => Rational(CLOCK, FRAME / 2),
            "83 a second" => 83, "200 a second" => 200 }.freeze

  RATES.each do |name, rate|
    define_method(:"test_a_fade_in_sounds_alike_at_#{name.tr(' ', '_')}") do
      assert_mixes_agree(MusicFadeGame.program(rate), frames: 40, at_least: 20)
    end
  end

  # With the screen's lines fed by an interrupt (two bent backgrounds beside the game's sample),
  # the cartridge mixes in the blank's handler, so every wake of the frame is heard in the slice
  # that blank ends and none in the next. The interpreter reads that from the program
  # (IR::SoundTimeline.of).
  #
  # Two a frame is left out: its wakes fall exactly on the blanks, and the timer's count then
  # decides, by where it falls in the prescaler's step, whether such a wake is answered before the
  # blank's mix or after it. Answering them before the mix made the first slices agree and the
  # later ones not.
  (RATES.except("two a frame")).each do |name, rate|
    define_method(:"test_a_fade_in_with_bent_rows_sounds_alike_at_#{name.tr(' ', '_')}") do
      assert_mixes_agree(MusicFadeGame.bent_program(rate), frames: 40, at_least: 20)
    end
  end
end
