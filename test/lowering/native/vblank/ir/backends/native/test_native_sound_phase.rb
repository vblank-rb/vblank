# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# Where the volume steps of a note fall depends on how long the cartridge takes to turn its sound
# on: the console's frame sequencer counts from power-on, so a longer setup moves every step.
# The desktop build is handed the console's phase by the helper, and so a note lasts as long on
# both whatever the setup (see SoundComparison#assert_native_sounds_like_the_console).
class TestNativeSoundPhase < Minitest::Test
  include SoundComparison

  SETUP_SPINS = [0, 2500, 5000, 7500, 12_000].freeze

  SETUP_SPINS.each do |spins|
    define_method(:"test_a_beep_fades_in_step_with_the_console_after_#{spins}_turns_of_setup") do
      program = program_of do
        count = var :count, 0
        repeat(spins) { count += 1 } if spins.positive?
        enable_sound
        game_loop do
          count += 1
          beep 440, duty: :quarter, decay: :medium, volume: 15 if count == 4 + spins
        end
      end

      assert_native_sounds_like_the_console program, frames: 70, voices: [:square2]
    end
  end

  # ### What reading the phase from the first note does not excuse
  #
  # The desktop is handed the console's beat from where its first note falls, so a desktop build
  # that sounds that note late is handed a beat that goes with it. The note's own start is still
  # compared, and so is every note's end.

  RATE = Native::HeadlessRun::SOUND_RATE

  # Five beeps, each fading out before the next.
  private def five_beeps
    program_of do
      enable_sound
      count = var :count, 0
      game_loop do
        count += 1
        beep 440, duty: :quarter, decay: :fast, volume: 15 if [4, 24, 44, 64, 84].include?(count)
      end
    end
  end

  # The comparison of five_beeps with the desktop's samples changed by the block.
  private def assert_refused(program = five_beeps, &change)
    @changed = program
    @change = change
    error = assert_raises(Minitest::Assertion) do
      assert_native_sounds_like_the_console program, frames: 110, voices: [:square2]
    end

    assert_match(/does not sound like the console's/, error.message)
  end

  # The desktop's samples of the program under the test, the beat's reading of them included.
  # (The library's own measure of how loud the desktop is plays a program of its own.)
  private def desktop_samples(program, **)
    samples = super
    program.equal?(@changed) ? @change.call(samples) : samples
  end

  # +samples+ with the first note +seconds+ later and the rest where they were, the time taken out
  # of the silence after it.
  private def first_note_later(samples, seconds)
    late = (seconds * RATE).round
    from = samples.index { |sample| !sample.zero? }
    silence = silence_after(samples, from)
    samples[0...from] + Array.new(late, 0) + samples[from...silence] + samples[(silence + late)..]
  end

  private def silence_after(samples, from)
    quiet = RATE / 20
    (from...samples.size).find { |at| samples[at, quiet].all?(&:zero?) }
  end

  def test_the_five_beeps_are_alike
    assert_native_sounds_like_the_console five_beeps, frames: 110, voices: [:square2]
  end

  def test_a_first_note_five_milliseconds_late_is_refused
    assert_refused { |samples| first_note_later(samples, 0.005) }
  end

  def test_a_first_note_a_frame_late_is_refused
    assert_refused { |samples| first_note_later(samples, 280_896.fdiv(1 << 24)) }
  end

  # One step of the volume's fade, a 64th of a second, off the end of the third note.
  def test_a_later_note_a_volume_step_short_is_refused
    assert_refused do |samples|
      from = samples.index { |sample| !sample.zero? }
      2.times { from = (silence_after(samples, from)...samples.size).find { |at| !samples[at].zero? } }
      silence = silence_after(samples, from)
      cut = RATE / 64
      samples[0...(silence - cut)] + Array.new(cut, 0) + samples[silence..]
    end
  end

  # ### A beep against the song
  #
  # On a sound timer the console strikes a pass's beep at the blank that ends the pass, and a
  # wake's note where the wake falls. The two voices are compared apart, each with its own lag, so
  # the lags are held to each other: a desktop beep a frame early against the song is the
  # same beep and the same song.
  def test_a_beep_falls_against_the_song_as_on_the_console
    tune = VBlank::Audio::Score.new(tempo: 150, length: 64, parts: [VBlank::Audio::Score::Part.new(
      notes: (0...4).map { |n| VBlank::Audio::Score::Note.new(at: n * 16, key: :C4, length: 4) }
    )])
    program = program_of do
      enable_sound
      sound_driver
      music = songs :music, [tune]
      count = var :count, 0
      game_loop do
        count += 1
        music.play 0 if count == 4
        beep 880, duty: :quarter, decay: :fast, volume: 15 if [30, 60].include?(count)
      end
    end

    song, beep = %i[square1 square2].map { |voice| voice_lag(program, voice, frames: 100) }

    assert_in_delta song, beep, VBlank::Diagnostics::SoundMatch::ONSET_APART_SECONDS,
                    "the beep and the song are not as far apart as on the console"
  end

  private def voice_lag(program, voice, frames:)
    console = console_voice(program, voice, frames: frames + SoundComparison::MOST_FRAMES_APART)
    native = through_the_emulators_output(native_voice(program, voice, frames: frames),
                                          hand_hz: program.described_console.voice_output_hz)
    VBlank::Diagnostics::SoundMatch.compare(console, native, gain_db: native_gain_db).lag_seconds
  end
end
