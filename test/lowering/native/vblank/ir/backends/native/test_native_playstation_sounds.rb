# frozen_string_literal: true

require "test_helper"

# The desktop build made as the PlayStation sounds like the PlayStation program: the C build's
# speaker against the program played in Beetle PSX, held to each other by Diagnostics::SoundMatch.
# The desktop build plays the game's voices the way the PlayStation's sound chip does
# (runtime/rg_spu.c: the same loops, read at the same pitch, through the same envelope,
# interpolation and volumes), so nothing but the one gain below is allowed for.
#
# Beetle hands its sound over at the chip's own 44100 samples a second, three quarters as loud as
# the chip makes it (spu.c, "75% attenuation for resampling headroom"); the desktop build's is at
# 48000, each of its samples holding the chip's newest. The gain is that three quarters, from
# Beetle's source, not measured.
#
# Each program plays one voice at a time. Beetle cannot leave a voice out of its mix, and where two
# voices sound together how their waves lie against each other is decided by where in a frame the
# program wrote each, which the desktop build does not keep.
#
# What Beetle does that the desktop build does not: the first time a voice is started in a run, it
# is heard a frame later than every time after (a voice struck at pass 30 and again every 30 passes
# is heard a frame short of 30 apart the first time, and 30 after, unless a silent note struck it
# before). Nothing in the program's writes says why, so the desktop build does not copy it: a test
# whose first sound is the game's own strikes its voice silently first.
class TestNativePlaystationSounds < Minitest::Test
  Native = VBlank::IR::Backends::Native
  PS1 = VBlank::IR::Backends::PS1

  BEETLE_RATE = 44_100
  NATIVE_RATE = Native::HeadlessRun::SOUND_RATE

  # How much louder the desktop build plays than Beetle, in decibels: Beetle's sound is three
  # quarters of the chip's.
  GAIN_DB = 20 * Math.log10(4 / 3.0)
  MOST_FRAMES_APART = 3

  # How far apart the two may start, in the console's frames: the three Beetle spends in starting
  # up, one more for the voice Beetle hears a frame late the first time (above), and one for where
  # in its frame each first note lands.
  MOST_LAG_FRAMES = 5

  Heard = Struct.new(:samples, :rate)

  def test_a_beep_fades_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 90) do
      enable_sound
      count = var :count, 0
      game_loop do
        count += 1
        beep 220, decay: :none, volume: 0 if count == 2 # Beetle starts a voice late the first time (see above)
        beep 440, duty: :quarter, decay: :medium, volume: 15 if count == 4
        beep 990, duty: :eighth, decay: :slow, volume: 12 if count == 40
      end
    end
  end

  def test_the_wave_voice_sounds_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 90) do
      enable_sound
      count = var :count, 0
      game_loop do
        count += 1
        wave :triangle, :A4 if count == 4
        wave :sine, :C4, volume: :half if count == 30
        wave :sawtooth, :E5, volume: :three_quarter if count == 50
        stop_wave if count == 75
      end
    end
  end

  # A wave let go on one pass and struck again on the next: the program lets it go at the blank that
  # ends the first pass and hears the new one at the next, so one frame of quiet lies between. The
  # comparison above lets a frame match any of three of Beetle's, which hides a one-frame gap, so
  # the quiet frames are compared one for one.
  def test_a_wave_stopped_and_started_on_the_next_pass_leaves_a_quiet_frame_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 55) do
      enable_sound
      count = var :count, 0
      game_loop do
        count += 1
        wave :sine, :A4 if count == 4
        stop_wave if count == 20
        wave :triangle, :C5 if count == 21
        stop_wave if count == 40
      end
    end
  end

  def test_noise_hits_sound_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 120, hiss: true, &noise_hits_game)
  end

  # The game the pins below also play.
  private def noise_hits_game
    proc do
      enable_sound
      count = var :count, 0
      game_loop do
        count += 1
        noise pitch: :mid, decay: :none, volume: 0 if count == 2 # (see above)
        noise :explosion if count == 4
        noise pitch: :mid, decay: :medium, volume: 13, metallic: true if count == 60
      end
    end
  end

  # A tune of one part with a rest, the music turned down, and faded out and back while a note is
  # held.
  def test_a_tune_and_its_volume_sound_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 160, &tune_and_volume_game)
  end

  private def tune_and_volume_game
    proc do
      enable_sound
      song :tune do
        tempo 120
        voice(:melody) { duty :half; note :A4, :quarter; note :C5, :quarter; rest :quarter; note :E5, :half }
      end
      count = var :count, 0
      play_song :tune
      game_loop do
        count += 1
        music_volume 50 if count == 30
        fade_music_out frames: 20 if count == 60
        fade_music_in frames: 20 if count == 100
      end
    end
  end

  # A tune's part on the second square voice, and a beep borrowing that voice partway through a
  # note.
  def test_a_beep_over_a_tunes_part_sounds_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 110) do
      enable_sound
      song :tune do
        tempo 120
        voice(:melody) { rest :whole }
        voice(:bass) { duty :eighth; volume 8; note :A3, :half; note :E3, :half }
      end
      count = var :count, 0
      play_song :tune
      game_loop do
        count += 1
        beep 990, duty: :quarter, decay: :slow if count == 20
      end
    end
  end

  # Notes that fade by themselves, one fast.
  def test_notes_that_fade_sound_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 130) do
      enable_sound
      song :tune do
        tempo 120
        voice(:melody) { decay :slow; note :A4, :half; note :C5, :half, decay: :fast }
      end
      play_song :tune
      game_loop {}
    end
  end

  # A pad on the wave voice with a rest.
  def test_a_pad_on_the_wave_voice_sounds_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 130) do
      enable_sound
      song :tune do
        tempo 120
        voice(:pad, plays: :sine) { volume 9; note :C3, :quarter; note :G3, :quarter; rest :quarter; note :C4, :quarter }
      end
      play_song :tune
      game_loop {}
    end
  end

  # Drums on the noise voice, one hit swelling. A drum low enough to rumble steps a few times a
  # frame, and a frame of it says more about where its steps fell than how loud it is, so these are
  # high.
  def test_drums_that_ring_and_swell_sound_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 130, hiss: true) do
      enable_sound
      song :tune do
        tempo 120
        voice(:drums, plays: :noise) { decay :slow; note :E5, :quarter; note :C6, :quarter, swell: 2; rest :half }
      end
      play_song :tune
      game_loop {}
    end
  end

  # Notes that slide up and down, and wobble.
  def test_notes_that_slide_and_wobble_sound_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 130) do
      enable_sound
      song :tune do
        tempo 120
        voice(:melody) do
          vibrato depth: 9, speed: 3, after: 6
          note :C5, :quarter, slide_up: :fast, vibrato: :none
          note :A4, :half
          note :G4, :quarter, slide_down: :slow, vibrato: :none
        end
      end
      play_song :tune
      game_loop {}
    end
  end

  # A note stepping through four shapes a frame.
  def test_a_note_changing_shape_sounds_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 80) do
      enable_sound
      song :tune do
        tempo 120
        voice(:melody) { duty %i[eighth quarter half three_quarter]; note :E4, :whole }
      end
      play_song :tune
      game_loop {}
    end
  end

  # A recording plays on a voice of the chip's own, read out of sound memory as the program's
  # (twelve samples a wave, so near the filters' guess that the blocks come back close to the
  # recording).
  CHIME = [0, 40, 80, 110, 80, 40, 0, -40, -80, -110, -80, -40].freeze

  # The game's own: played once through, then looping and stopped.
  def test_a_recording_played_once_and_looping_sounds_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 110) do
      enable_sound
      once = sample :once, pcm: CHIME * 400, rate: 13_000
      round = sample :round, pcm: CHIME * 50, rate: 13_000
      count = var :count, 0
      game_loop do
        count += 1
        once.play if count == 4
        round.play(loop: true) if count == 50
        round.stop if count == 90
      end
    end
  end

  # A recording with a shape, climbing to its sustain and falling away once stopped.
  def test_a_shaped_recording_sounds_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 90) do
      enable_sound
      pad = sample :pad, pcm: CHIME * 50, rate: 13_000, envelope: { attack: 0.2, decay: 0.3, sustain: 0.5, release: 0.3 }
      count = var :count, 0
      game_loop do
        count += 1
        pad.play(loop: true) if count == 4
      end
    end
  end

  # A song's part playing a recorded instrument: notes, a rest, and a note that glides on.
  def test_a_recorded_song_part_sounds_as_on_the_playstation
    assert_sounds_like_the_playstation(frames: 120, &recorded_song_part_game)
  end

  private def recorded_song_part_game
    score = VBlank::Audio::Score
    root = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C4)
    proc do
      enable_sound
      instrument :chime, pcm: CHIME * 400, rate: 13_000, note: :C4
      music = songs :music, [score.new(tempo: 150, ticks_per_beat: 4, plays_once: true, parts: [score::Part.new(plays: :chime, notes: [
                                       score::Note.new(at: 0, hz: root, length: 4), score::Note.new(at: 6, hz: root * 1.5, length: 3),
                                       score::Note.new(at: 9, hz: root * 2, length: 4, glides: true)
                                     ])])]
      music.play 0
      game_loop { nil }
    end
  end

  # A part moving from one speaker to the other, heard from each.
  def test_a_part_on_one_speaker_sounds_as_on_the_playstation
    %i[left right].each do |side|
      assert_sounds_like_the_playstation(frames: 100, side: side) do
        enable_sound
        song :tune do
          tempo 120
          voice(:melody) { pan :left; note :A4, :half; note :C5, :half, pan: :right }
        end
        play_song :tune
        game_loop {}
      end
    end
  end

  private

  def built_for_the_playstation(&game)
    builder = VBlank::Builder.new
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program.copy.tap { |copy| copy.console = :ps1 }
  end

  def assert_sounds_like_the_playstation(frames:, side: :left, hiss: false, &game)
    program = built_for_the_playstation(&game)
    beetle = Heard.new(beetle_samples(program, frames + MOST_FRAMES_APART + 2, side), BEETLE_RATE)
    native = Heard.new(native_samples(program, frames, side), NATIVE_RATE)
    flat = hiss ? Array.new(VBlank::Diagnostics::SoundMatch::HISS_BAND_EDGES.size - 1, GAIN_DB) : nil
    match = VBlank::Diagnostics::SoundMatch.compare(beetle, native, gain_db: GAIN_DB, hiss_response_db: flat,
                                                    max_lag_seconds: MOST_LAG_FRAMES * VBlank::Console.described(:ps1).frame_seconds)

    flunk "the PlayStation program made no sound" if match.notes.zero?
    assert_predicate match, :match?, "the desktop build does not sound like the PlayStation: #{match.report}"
  end

  def beetle_samples(program, frames, side)
    run = PS1::HeadlessRun.new(keep_sound: true)
    run.run(program, frames: frames)
    run.sound_made.each_slice(2).map { |left, right| side == :left ? left : right }
  end

  def native_samples(program, frames, side)
    run = Native::HeadlessRun.new
    run.recording_sound
    played = run.run(program, frames: frames)
    side == :left ? played.sound : played.sound_right
  end
end
