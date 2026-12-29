# frozen_string_literal: true

require "test_helper"

# What a Super Nintendo game sounds like, measured in the sound bsnes plays rather than in the
# registers the game wrote. The checked run holds the S-DSP's registers to the interpreter's sound
# log at the end of every pass, which cannot see what happens between two passes: the order of
# writes inside one, a fade's shape, a note's first moment. These listen. The Advance's mix and the
# S-DSP's are not the same machine, so they compare a sound's shape — when it starts, how long it
# lasts, which part is louder — never its samples. Where two recordings of the Super Nintendo's own
# are held alike, they are held the one standard way (Diagnostics::SoundMatch).
class TestSNESHeard < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Build = VBlank::IR::Build

  # The frames a held note is measured over once it has started: past its first.
  STEADY = 1..8

  # The frames of a held note recorded to hold its loudness to another's: long enough for several of
  # the comparison's windows.
  LEVEL_FRAMES = 30

  # A note at music_volume 50 is half the swing of the note at full, in decibels.
  HALF_VOLUME_DB = 20 * Math.log10(0.5)

  # A program that turns the sound on, does +body+, and waits.
  private def sounding(*body)
    program = Build.program(Build.enable_sound, *body, Build.loop_(Build.wait_vblank))
    program.console = :snes
    program
  end

  # The loudest sample of each frame +program+ played, checked, from the first frame that sounds.
  private def loudest_from_onset(program, frames:)
    SNES::CheckedRun.new.run(program, frames: frames).loudest_each_frame.drop_while(&:zero?)
  end

  # A tune of a note for 20 frames, a rest for 20, and the note again: a rest lets the voice go,
  # and the S-DSP's release takes the envelope down by 8 of its 2047 every sample (fullsnes, "ADSR/Gain
  # Envelope"), 256 samples, a part of one frame. So the output falls silent for the rest, all but
  # the frame the release falls in, and sounds again when the note comes back.
  def test_a_rest_is_silent_in_the_sound_played
    tune = Build.song(:tune, events: [[0, 440], [20, 0], [40, 440]], total_frames: 60)
    loudest = loudest_from_onset(sounding(tune, Build.play_song(:tune)), frames: 70)
    runs = loudest.take(60).chunk_while { |a, b| a.zero? == b.zero? }.map { |run| [run.first.zero?, run.size] }

    assert_equal [false, true, false], runs.map(&:first), "a note, a silence, a note: #{runs.inspect}"
    assert_includes 19..20, runs[1].last, "the rest's frames, less the one its release falls in"
  end

  # The Advance takes a beep down a volume step every 5 64ths of a second at :slow, so one at
  # volume 15 is gone in 15 * 5 / 64 of a second, 70 frames, and one at volume 5 in 23. The DSP
  # fades at the nearest of its own rates, which lie up to a third apart, so each is heard for
  # about as long — and the quiet one a third as long as the loud one, as on the Advance.
  def test_a_beep_fades_out_in_about_the_advances_time
    loud, quiet = [15, 5].map do |volume|
      sound = Build.define_sound(:ping, frequency: 440, decay: :slow, volume: volume)
      loudest_from_onset(sounding(sound, Build.beep(:ping)), frames: 100).take_while(&:positive?).size
    end

    assert_in_delta 70, loud, 70 * 0.2, "volume 15 at :slow"
    assert_in_delta 23, quiet, 23 * 0.2, "volume 5 at :slow"
  end

  # A wave note under music_volume 50 plays the recording of its waveform at :half, half the swing
  # of the note's own at :full. The wave voice changes recording only where the one it is reading
  # comes round (fullsnes, "SRCN"), so a note keyed on before its recording was written would play
  # once round at :full first, and its first frame would be twice as loud as the rest. Heard, the
  # first frame is about as loud as the frames after it — a little over, as the voice's first
  # samples are read with nothing before them to smooth them against. The comparison reads no
  # window that holds a note's start, so the first frame is held by its loudest sample.
  def test_a_wave_note_under_a_music_volume_starts_quiet
    half = loudest_from_onset(wave_note(music_volume: 50), frames: 12)

    assert_operator half.first, :<=, half[STEADY].max * 1.1, "the note's first frame against the frames after it"
  end

  def test_a_wave_note_under_a_music_volume_is_half_as_loud_as_at_full
    assert_heard_at_half wave_recording(music_volume: 100), wave_recording(music_volume: 50)
  end

  # The nearest wrong: a music volume of 71, which plays at about three quarters of the full swing
  # where half is asked for.
  def test_a_wave_note_at_three_quarters_where_half_is_asked_is_a_difference
    failure = assert_raises(Minitest::Assertion) do
      assert_heard_at_half wave_recording(music_volume: 100), wave_recording(music_volume: 71)
    end

    assert_match "the loudness is", failure.message
  end

  private def wave_note(music_volume:)
    level = music_volume
    game = VBlank.game("WAVEHEARD", consoles: %i[gba snes]) do
      song(:tune) { voice(:hum, plays: :triangle) { volume 15; note :A3, :whole } }
      music_volume level
      game_loop { play_song :tune }
    end
    game.program(console: :snes)
  end

  private def wave_recording(music_volume:)
    VBlank::Diagnostics::SoundRecording.of(wave_note(music_volume: music_volume), on: :cartridge, frames: LEVEL_FRAMES)
  end

  # +half+ is +full+ at half its swing: the same note at the same moment, the loudness alone apart.
  private def assert_heard_at_half(full, half)
    match = VBlank::Diagnostics::SoundMatch.compare(full, half, gain_db: HALF_VOLUME_DB,
                                                    max_lag_seconds: VBlank::Diagnostics::SoundMatch::ONSET_APART_SECONDS)

    assert_operator match.notes, :>, 0, "the note is never heard"
    assert_predicate match, :match?, match.report
  end
end
