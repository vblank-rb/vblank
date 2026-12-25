# frozen_string_literal: true

require "test_helper"
require "piano_hearing"
ShareableConstants.require_file(VBlank.root.join("examples/piano").to_s)

# The piano example's Sega Genesis cartridge (examples/piano.rb), heard in the emulator. There the
# tune is a song for the FM chip, and the hands and the key lights are moved by the game, so the two
# are held to each other here: a light must come on in the frame its note is struck.
class TestGenesisPianoExampleCartridge < Minitest::Test
  include PianoHearing

  # The whole tune, and as far into the second time round as the first E of its second measure.
  FRAMES = Piano::TOTAL + 200

  KEYS_FROM_LEFT = 32        # pixels the melody's keys stand further right than on the Advance
  LIGHT_ROW = 64 + Piano::HILITE_Y + 4 # a row through a lit key's patch
  STRIKE_RISE = 1.4          # how many times brighter than the frame before a strike's frame is
  STRIKE_FLOOR = 100         # and how bright at the least, so that noise in silence is not one

  def test_the_chord_and_the_melody_sound_together_at_their_pitches
    assert_piano_sounds_three_notes_and_cuts_none_short(:genesis, rate: 44_100)
  end

  def test_each_key_lights_as_its_note_is_struck_over_the_whole_tune_and_as_it_comes_round
    lights, strikes = lights_and_strikes
    tune = Piano::MELODY.map(&:first)
    expected = tune + tune.first(lights.size - tune.size)

    assert_operator lights.size, :>, tune.size, "the tune did not come round in #{FRAMES} frames"
    assert_equal expected, lights.map(&:last), "the keys lit, in turn"
    assert_equal lights.map(&:first), strikes, "frames notes were struck in, and keys came on in"
  end

  # The frames the melody's light came on in with the key it lit, and the frames a note was struck
  # in: a struck note's sound starts bright, far brighter than what is left of the notes before it.
  private def lights_and_strikes
    quiet = StringIO.new
    rom = Piano::GAME.build_rom(console: :genesis, out: quiet, err: quiet, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 0)
    lights = []
    strikes = []
    lit = nil
    brightness = 0
    FRAMES.times do |frame|
      reader.step(1)
      now = key_lit(reader)
      lights << [frame, now] if now && !lit
      lit = now
      before = brightness
      brightness = brightness_of(reader.last_frame_samples)
      strikes << frame if brightness > STRIKE_FLOOR && brightness > before * STRIKE_RISE
    end
    [lights, strikes]
  end

  # Which of the melody's keys is lit, or nil. The console starts on a shorter screen than this.
  private def key_lit(reader)
    return if reader.screen_height <= LIGHT_ROW

    Piano::MEL_KEY.keys.find do |letter|
      x = KEYS_FROM_LEFT + (Piano::MEL_KEY[letter] * Piano::KEY_W) + 8
      reader.pixel_is?(x, LIGHT_ROW, :yellow)
    end
  end

  # How much a frame's sound changes from each sample to the next, on the left: high in a strike,
  # and low in the smooth wave that is left of a note.
  private def brightness_of(samples)
    left = samples.each_slice(2).map(&:first)
    Math.sqrt(left.each_cons(2).sum { |a, b| (b - a)**2 } / [left.size, 1].max)
  end
end
