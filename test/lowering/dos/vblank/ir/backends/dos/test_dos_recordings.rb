# frozen_string_literal: true

require "test_helper"

# RECORDINGS ON THE SOUND BLASTER, in DOSBox. DOS::CheckedRun holds the program's sound log to the interpreter's
# pass for pass (a loop's every read-back included), and these tests LISTEN: a log and a count of voices can share
# a mistake, so what the card played is read back from DOSBox's mixer (HeadlessRun#loudest_each_frame) as the
# game runs.
class TestDOSRecordings < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  private def program_of(sound: {}, &game)
    VBlank.game("DOSGAME", consoles: %i[dos], sound: sound, &game).program(console: :dos)
  end

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  # A square wave of +level+ and a whole number of periods, 16 samples each, so it is loud and plays for as many
  # samples as +periods+ makes.
  private def clip(periods, level: 100) = ([level] * 8 + [-level] * 8) * periods

  # A game that plays a recording of 2000 samples (a quarter of a second at its rate) on its third pass.
  private def playing(main_volume: nil, volume: :full, periods: 125)
    pcm = clip(periods)
    program_of(sound: { main_volume: main_volume }) do
      screen :bitmap
      beat = sample :beat, pcm: pcm, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        beat.play(volume: volume) if pass == 3
      end
    end
  end

  # The loudest sample of each of the frames +range+ the card sounded.
  private def loudest(run, range) = run.loudest_each_frame[range].max

  def test_a_recording_is_heard_while_it_plays_and_silent_after
    run = played(playing, 60)

    assert_operator loudest(run, 8..16), :>, 1000, "heard while it plays"
    assert_operator loudest(run, 40..59), :<, 50, "silent once it has played out"
  end

  def test_a_game_that_plays_no_recording_is_silent
    # Its sound is on, for a recording that the frames played never come to.
    pcm = clip(40)
    silent = program_of do
      screen :bitmap
      beat = sample :beat, pcm: pcm, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        beat.play if pass == 1000
      end
    end
    quiet = played(silent, 30)

    assert_operator quiet.loudest_each_frame.max, :<, 50
  end

  def test_a_loop_goes_on_sounding_and_stops_when_stopped
    pcm = clip(40)
    program = program_of do
      screen :bitmap
      music = sample :music, pcm: pcm, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        music.play(loop: true) if pass == 3
        music.stop if pass == 30
      end
    end
    run = played(program, 70)

    assert_operator loudest(run, 10..28), :>, 1000
    assert_operator loudest(run, 45..69), :<, 50, "silent after the stop"
    assert_includes run.audio, [:stop_sample]
  end

  def test_two_recordings_sound_together
    one = clip(125)
    two = clip(125, level: 50)
    program = program_of do
      screen :bitmap
      first = sample :first, pcm: one, rate: 8000
      second = sample :second, pcm: two, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        first.play if pass == 3
        second.play if pass == 3
      end
    end
    both = played(program, 12) # both are sounding on the twelfth frame: each is 2000 samples, a quarter of a second
    alone = played(playing, 12)

    assert_operator loudest(both, 6..11), :>, loudest(alone, 6..11), "the mix adds the two"
    assert_equal %w[first second], both.active_samples.map(&:to_s).sort
  end

  def test_a_quieter_volume_is_quieter
    full = loudest(played(playing, 40), 8..16)
    half = loudest(played(playing(volume: :half), 40), 8..16)

    assert_in_delta full / 2.0, half, full * 0.1
  end

  # The main volume lowers the whole mix by that share of its amplitude: 64 of 127 is about half, and none is silent.
  def test_the_main_volume_lowers_a_recording_by_its_share
    full = loudest(played(playing(main_volume: 127), 40), 8..16)
    half = loudest(played(playing(main_volume: 64), 40), 8..16)
    none = loudest(played(playing(main_volume: 0), 40), 8..16)

    assert_in_delta full * 64 / 127.0, half, full * 0.08
    assert_operator none, :<, 50
  end

  # A wave is played as a recording of one wave that goes round and round until it is stopped: it is heard at its
  # pitch (found from the wave's own length, HeadlessRun#pitch_each_frame) and silent after stop_wave.
  private def waving(main_volume: nil, stop_at: 30)
    program_of(sound: { main_volume: main_volume }) do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        wave :square, 440 if pass == 3
        stop_wave if pass == stop_at
      end
    end
  end

  def test_a_wave_is_heard_at_its_pitch_until_stopped
    run = played(waving, 60)
    pitches = run.pitch_each_frame[10..28].compact

    assert_operator loudest(run, 10..28), :>, 1000
    refute_empty pitches, "a wave is heard as one pitch"
    assert_includes 420..460, pitches.sum / pitches.size.to_f
    assert_operator loudest(run, 45..59), :<, 50, "silent after stop_wave"
    assert_equal [:wave, :stop_wave], run.audio.map(&:first).select { |kind| %i[wave stop_wave].include?(kind) }
  end

  def test_a_wave_is_lowered_by_the_main_volume
    full = loudest(played(waving(main_volume: 127), 40), 10..28)
    half = loudest(played(waving(main_volume: 64), 40), 10..28)

    assert_in_delta full * 64 / 127.0, half, full * 0.08
  end

  private def hitting(**options)
    program_of do
      screen :bitmap
      pass = 0
      game_loop do
        pass += 1
        noise(**options) if pass == 3
      end
    end
  end

  # A hiss has no one pitch (it is heard as noise, not a note), is heard while it lasts and dies away.
  def test_a_noise_is_heard_as_noise_and_fades
    run = played(hitting(decay: :fast, volume: 15), 60)

    assert_operator loudest(run, 5..10), :>, 1000
    assert_operator loudest(run, 40..59), :<, 50, "a fast hit has faded away"
    assert_nil run.pitch_each_frame[5..10].find { |hertz| hertz }, "a hiss is no note"
    assert_equal :noise, run.audio.map(&:first).find { |kind| kind == :noise }
  end

  def test_a_noise_that_does_not_fade_goes_on
    run = played(hitting(decay: :none, volume: 15), 60)

    assert_operator loudest(run, 45..59), :>, 1000
  end

  def test_a_quieter_noise_is_quieter
    loud = loudest(played(hitting(decay: :none, volume: 15), 30), 5..25)
    soft = loudest(played(hitting(decay: :none, volume: 7), 30), 5..25)

    assert_in_delta loud * 7 / 15.0, soft, loud * 0.1
  end

  # A game that only ever STOPS a wave or a recording has nothing to mix, but still builds and logs the stop as the
  # interpreter does. The beep is never pressed: a game that plays one has its sound on, which is
  # what a stop is asked of here.
  def test_a_game_that_only_stops_a_wave_builds_and_logs_the_stop
    run = played(program_of { screen :bitmap; game_loop { stop_wave; beep 440 if pressed(:a) } }, 5)

    assert_includes run.audio, [:enabled]
    assert_includes run.audio, [:stop_wave]
  end

  def test_a_game_that_only_stops_a_recording_builds_and_logs_the_stop
    program = program_of do
      screen :bitmap
      beat = sample :beat, pcm: ([100] * 8 + [-100] * 8) * 20, rate: 8000
      game_loop do
        beat.stop
        beep 440 if pressed(:a)
      end
    end

    run = played(program, 5)

    assert_includes run.audio, [:enabled]
    assert_includes run.audio, [:stop_sample]
  end

  # The levels of what a computer's build plays (rg_sound.c): a recording at its loudest swings 127 steps of MIX_STEP
  # either way (16256), the noise voice at its loudest half of STEP_SIZE for each of 15 steps (8190). So the noise is
  # about half a recording's height, and the two together (24446) sit inside what a sample holds with room to spare,
  # which a mix of bytes only does if the recordings are held to a byte first and the rest added at a lower height.
  NATIVE_RECORDING_PEAK = 127 * 128
  NATIVE_NOISE_PEAK = 1092 * 15 / 2

  private def hissing_and_playing(recording:, noise:)
    pcm = clip(100, level: 127)
    program_of do
      screen :bitmap
      beat = sample :beat, pcm: pcm, rate: 8000
      pass = 0
      game_loop do
        pass += 1
        if pass == 3
          beat.play(loop: true) if recording
          noise(decay: :none, volume: 15) if noise
        end
      end
    end
  end

  def test_a_noise_at_its_loudest_is_half_a_recording_as_a_computers_build_has_it
    recording = loudest(played(hissing_and_playing(recording: true, noise: false), 20), 8..18)
    hiss = loudest(played(hissing_and_playing(recording: false, noise: true), 20), 8..18)

    assert_in_delta NATIVE_NOISE_PEAK.to_f / NATIVE_RECORDING_PEAK, hiss.to_f / recording, 0.06
  end

  def test_a_loud_recording_and_a_loud_noise_together_add_without_clipping
    recording = loudest(played(hissing_and_playing(recording: true, noise: false), 20), 8..18)
    hiss = loudest(played(hissing_and_playing(recording: false, noise: true), 20), 8..18)
    both = loudest(played(hissing_and_playing(recording: true, noise: true), 20), 8..18)

    assert_in_delta recording + hiss, both, (recording + hiss) * 0.08
  end
end
