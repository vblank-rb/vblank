# frozen_string_literal: true

require "test_helper"
require "sound_comparison"

# The color cartridge's own sound for a recording: a sample at a time, a bit each, on the wave voice
# (Runtime::Clips). The run's log says the game started and stopped it; this hears that the voice
# was told. A recording of a square wave, sixteen samples up and sixteen down at 8192 a second, is a
# note of 256Hz however the clip is played, and the voice falls quiet when the clip is over or the
# game stops it.
class TestGBCClips < Minitest::Test
  include SoundComparison

  # A square wave of 256Hz, recorded at 8192 samples a second: +waves+ of them. Each half +half+
  # samples long, for a lower note.
  private def square_recording(waves, half: 16) = ([80] * half + [-80] * half) * waves

  # The pitch most of +frames+ hold, as one note: a frame here and there is read as no one note
  # even with nothing but a held note sounding, so a pitch is asked of a stretch, not a frame.
  private def pitch_held_through(heard, frames)
    pitches = frames.filter_map { |frame| heard.held_note(frame)&.pitch }
    assert_operator pitches.size, :>=, (frames.size + 1) / 2, "one note held through frames #{frames}"
    pitches.sort[pitches.size / 2]
  end

  # A Color game playing the recording on its third pass, at +volume+ and note +pitch+ (its own, for
  # nil), looping it if +loop+, and stopping it on pass
  # +stop_at+ (never, for nil).
  private def clip_game(waves:, stop_at: nil, volume: :full, loop: false, pitch: nil, half: 16)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(waves, half: half)
    b.instance_eval do
      screen :tiled
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        hum.play(volume: volume, loop: loop, pitch: pitch) if count == 3
        hum.stop if stop_at && count == stop_at
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_recording_sounds_on_the_wave_voice_at_its_own_pitch
    heard = console_voice(clip_game(waves: 200), :wave, frames: 30)

    assert_in_delta 256, heard.held_note(15).pitch, 4
  end

  # 100 waves are 3200 samples, a little under 24 frames: the voice is quiet by frame 40.
  def test_the_wave_voice_is_quiet_once_the_recording_is_over
    heard = console_voice(clip_game(waves: 100), :wave, frames: 45)

    assert_operator heard.loudness(12), :>=, SoundComparison::HEARD
    assert_operator heard.loudness(40), :<, SoundComparison::HEARD
  end

  # The wave voice's own half: a 1 pushes the speaker half as far.
  def test_a_recording_played_at_half_is_half_as_tall
    full = console_voice(clip_game(waves: 200), :wave, frames: 20)
    half = console_voice(clip_game(waves: 200, volume: :half), :wave, frames: 20)

    assert_in_delta 0.5, half.height(15) / full.height(15), 0.1
  end

  # The wave voice has no three quarters, and plays a recording asked for at three quarters at full,
  # as it plays a song's wave part.
  def test_a_recording_played_at_three_quarters_is_as_tall_as_at_full
    full = console_voice(clip_game(waves: 200), :wave, frames: 20)
    most = console_voice(clip_game(waves: 200, volume: :three_quarter), :wave, frames: 20)

    assert_in_delta 1.0, most.height(15) / full.height(15), 0.1
  end

  # A looping recording goes round again at its end, at its own pitch, until the game stops it.
  def test_a_looping_recording_sounds_on_past_its_end
    heard = console_voice(clip_game(waves: 100, loop: true), :wave, frames: 70)

    assert_operator heard.loudness(40), :>=, SoundComparison::HEARD, "the second time round"
    assert_operator heard.loudness(65), :>=, SoundComparison::HEARD, "the third"
    assert_in_delta 256, pitch_held_through(heard, 50..60), 4
  end

  def test_stopping_a_looping_recording_quiets_the_wave_voice
    heard = console_voice(clip_game(waves: 100, loop: true, stop_at: 35), :wave, frames: 50)

    assert_operator heard.loudness(30), :>=, SoundComparison::HEARD
    assert_operator heard.loudness(45), :<, SoundComparison::HEARD
  end

  # A recording at another note: an octave up is read twice as fast, so it sounds an octave up and
  # is over in half the time — 100 waves a little under 12 frames. A square of 128Hz is heard at
  # 256: a bit a sample, a higher note's waves are a sample longer or shorter by turns, and the
  # listener reads no one note in them.
  def test_a_recording_played_an_octave_up_sounds_an_octave_up
    heard = console_voice(clip_game(waves: 100, half: 32, pitch: :C5), :wave, frames: 30)

    assert_in_delta 256, pitch_held_through(heard, 6..14), 4
  end

  # Quiet is asked at a frame the clip played as recorded would still sound in, and a few frames past
  # where the octave-up one ends: the voice settles where it stands a couple of frames after a clip
  # ends, a step the listener can hear in whichever frame it falls.
  def test_a_recording_played_an_octave_up_is_over_in_half_the_time
    heard = console_voice(clip_game(waves: 100, pitch: :C5), :wave, frames: 30)

    assert_operator heard.loudness(10), :>=, SoundComparison::HEARD
    assert_operator heard.loudness(25), :<, SoundComparison::HEARD
  end

  # Played at another note, a recording is a clip of its own, and stopping it by name stops that clip.
  def test_stopping_a_recording_played_at_another_note_quiets_the_wave_voice
    heard = console_voice(clip_game(waves: 400, pitch: :G4, stop_at: 10), :wave, frames: 25)

    assert_operator heard.loudness(7), :>=, SoundComparison::HEARD
    assert_operator heard.loudness(20), :<, SoundComparison::HEARD
  end

  # A song with a part on the wave voice, and a recording over it: the recording has the voice while
  # it plays, and the part has it back for its next note. A440 a quarter note at a time, so a note
  # starts every half second, inside the recording and after it.
  private def clip_over_a_wave_part
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(200)
    b.instance_eval do
      screen :tiled
      enable_sound
      song :pad do
        tempo 120
        voice(:low, plays: :wave) { |v| 8.times { v.note :A4, :quarter } }
      end
      play_song :pad
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        hum.play if count == 3
      end
    end
    b.finalize_program
    b.program
  end

  # Read on every frame, not as the note most of them hold.
  def test_a_recording_over_a_wave_part_keeps_its_own_pitch
    heard = console_voice(clip_over_a_wave_part, :wave, frames: 80)

    (34..46).each { |frame| assert_in_delta 256, heard.held_note(frame)&.pitch.to_f, 4, "the recording on frame #{frame}" }
    (62..76).each { |frame| assert_in_delta 440, heard.held_note(frame)&.pitch.to_f, 6, "the part's own note on frame #{frame}" }
  end

  # A wave note held across a recording: one A440 held four seconds, and a recording of a little under
  # 24 frames over its start, ended by itself or stopped by the game on pass +stop_at+. The note has
  # the voice back as soon as the recording is over, not at the part's next note, which never comes.
  private def clip_over_a_held_wave_note(stop_at: nil)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(100)
    b.instance_eval do
      screen :tiled
      enable_sound
      song :drone do
        tempo 60
        voice(:low, plays: :wave) { |v| v.note :A4, :whole }
      end
      play_song :drone
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        hum.play if count == 3
        hum.stop if stop_at && count == stop_at
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_wave_note_held_across_a_recording_sounds_again_at_its_end
    heard = console_voice(clip_over_a_held_wave_note, :wave, frames: 50)

    assert_in_delta 256, pitch_held_through(heard, 10..16), 4, "the recording"
    assert_operator heard.loudness(40), :>=, SoundComparison::HEARD, "the held note, back once the recording is over"
    assert_in_delta 440, pitch_held_through(heard, 36..44), 6
  end

  def test_a_wave_note_held_across_a_recording_the_game_stops_sounds_again
    heard = console_voice(clip_over_a_held_wave_note(stop_at: 10), :wave, frames: 30)

    assert_operator heard.loudness(20), :>=, SoundComparison::HEARD, "the held note, back once the game stops the recording"
    assert_in_delta 440, pitch_held_through(heard, 18..26), 6
  end

  # The game's own wave beside a recording of a little under 24 frames played on pass +play_at+: said
  # on pass +wave_at+, a 440 triangle; the recording has the voice while it plays, and the wave has it
  # after.
  private def game_wave_beside_a_recording(wave_at:, play_at: 3)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(100)
    b.instance_eval do
      screen :tiled
      enable_sound
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        wave :triangle, 440 if count == wave_at
        hum.play if count == play_at
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_wave_said_while_a_recording_plays_sounds_as_it_ends
    heard = console_voice(game_wave_beside_a_recording(wave_at: 8), :wave, frames: 45)

    assert_in_delta 256, pitch_held_through(heard, 12..18), 4, "the recording, not the wave said over it"
    assert_in_delta 440, pitch_held_through(heard, 36..44), 6, "the wave, once the recording is over"
  end

  def test_a_wave_sounding_as_a_recording_starts_comes_back_as_it_ends
    heard = console_voice(game_wave_beside_a_recording(wave_at: 1, play_at: 12), :wave, frames: 55)

    assert_in_delta 440, pitch_held_through(heard, 8..14), 6, "the wave, before the recording"
    assert_in_delta 256, pitch_held_through(heard, 20..34), 4, "the recording"
    assert_in_delta 440, pitch_held_through(heard, 42..52), 6, "the wave again"
  end

  # A sound effect with a wave part, started with a recording: A4 at once and A5 thirty frames on (at
  # 150 beats a minute a tick is a frame). The recording has the voice while it plays; the effect's
  # note after it is heard.
  private def effect_beside_a_recording
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(100)
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :A4), score::Note.new(at: 30, key: :A5)]
    effect = score.new(tempo: 150, length: 60, parts: [score::Part.new(plays: :wave, notes: notes)])
    b.instance_eval do
      screen :tiled
      enable_sound
      sfx = sound_effects :sfx, { chime: effect }
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        if count == 3
          hum.play
          sfx.play :chime
        end
      end
    end
    b.finalize_program
    b.program
  end

  def test_a_sound_effects_wave_note_after_a_recording_is_heard
    heard = console_voice(effect_beside_a_recording, :wave, frames: 50)

    assert_in_delta 256, pitch_held_through(heard, 12..18), 4, "the recording, not the effect's first note"
    assert_in_delta 880, pitch_held_through(heard, 38..46), 10, "the effect's next note, once the recording is over"
  end

  # A recording keeps its length while the game starts its tune where it names it, every pass: the
  # tune's first frame played then lets the timer in, rather than holding it off longer than a
  # sample, which loses samples and draws the recording out. 250 waves are 8000 samples, a little
  # over 60 frames.
  private def clip_beside_a_tune_started_each_pass(started)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(250)
    b.instance_eval do
      screen :tiled
      enable_sound
      song(:tune) { voice(:lead) { |v| 16.times { v.note :C5, :quarter } } }
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        hum.play if count == 3
        if started
          stop_music
          play_song :tune, this_frame: true
        end
      end
    end
    b.finalize_program
    b.program
  end

  # Every note is logged once, however the recording's samples fall. The timer's interrupt is let in
  # while the music plays, so it can land just as the player reaches a note, and the run's sound log
  # is checked against the interpreter's on every pass.
  def test_a_busy_song_beside_a_long_recording_logs_each_note_once
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(40)
    b.instance_eval do
      screen :tiled, backdrop: :black
      enable_sound
      song :busy do
        tempo 240
        voice(:lead) { |v| 1600.times { |n| v.note((n % 3).zero? ? :C5 : :E5, :sixteenth) } }
        voice(:harmony) { |v| 1600.times { |n| v.note(n.even? ? :G4 : :A4, :sixteenth) } }
      end
      play_song :busy
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        hum.play(loop: true) if count == 3
      end
    end
    b.finalize_program

    assert_operator game_player.run(b.program, frames: 240).audio.count { |entry| entry.first == :note }, :>, 100
  end

  private def quiet_from(program)
    heard = console_voice(program, :wave, frames: 80)
    (10...80).find { |frame| heard.loudness(frame) < SoundComparison::HEARD }
  end

  def test_a_recording_keeps_its_length_while_the_game_starts_its_tune_each_pass
    assert_equal quiet_from(clip_beside_a_tune_started_each_pass(false)),
                 quiet_from(clip_beside_a_tune_started_each_pass(true))
  end

  # A bent screen keeps its rows while a recording plays. Each row's offset is written as the line
  # before it ends (the line interrupt), and the timer's interrupt for a sample, which reads the
  # clip's next byte every eighth sample, comes between any two lines: the line's must still land in
  # its blank. Bars of red, every row moved by its own amount, under a recording looping the whole
  # time, checked against the interpreter after every pass.
  def test_a_bent_screen_keeps_its_rows_while_a_recording_plays
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(20)
    b.instance_eval do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(18) { "#" * 20 }
      water.scroll_each_row { |row| row % 5 }
      hum = sample :hum, pcm: recording
      hum.play(loop: true)
      game_loop { water.scroll_by 1, 0 }
    end
    b.finalize_program

    i = game_player.run(b.program, frames: 20)
    assert_equal Color.resolve(:red), i.screen.pixel(3, 2), "row 2 moved 2 to the right"
  end

  # A recording started and stopped while the screen is being drawn: the routines that set the
  # recording up and take it down hold every interrupt off, and the line interrupt that bends the
  # next row has to come between two lines. Held off for longer than a line, a row is drawn as the
  # row before it. The picture is held to the interpreter's after every pass.
  def test_a_bent_screen_keeps_its_rows_while_a_recording_starts_and_stops
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(20)
    b.instance_eval do
      screen :tiled
      image(:bar, "." => :transparent, "#" => :red) { (["##......"] * 8).join("\n") }
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(18) { "#" * 20 }
      water.scroll_each_row { |row| row & 7 }
      hum = sample :hum, pcm: recording
      count = var(:count, 0)
      game_loop do
        hum.play if count & 7 == 3
        hum.stop if count & 7 == 6
        count += 1
        wait_vblank
      end
    end
    b.finalize_program

    VBlank::IR::Backends::GBC::CheckedRun.new.run(b.program, frames: 60) # raises where the two part
  end

  # A recording in a game whose own code is in the cartridge's banks: a routine of 2000 additions is
  # more than a bank, so its parts are in banks of their own, and the timer's interrupt comes while
  # one of them is in view. It reads the clip from the clip's bank and puts the game's back, so the
  # game runs on as the interpreter does — the checked run holds every variable to it — and the
  # recording is heard at its own pitch.
  def test_a_recording_plays_beside_code_kept_in_the_cartridges_banks
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = square_recording(200)
    b.instance_eval do
      screen :tiled, backdrop: :black
      hum = sample :hum, pcm: recording
      x = var :x, 0
      count = 0
      func(:big) { 2000.times { x += 1 } }
      game_loop do
        count += 1
        hum.play if count == 3
        call :big
      end
    end
    b.finalize_program

    assert_equal 2000 * 10, game_player.run(b.program, frames: 10)[:x]
    assert_in_delta 256, pitch_held_through(console_voice(b.program, :wave, frames: 30), 12..20), 4
  end

  # A speech-like recording: quiet stretches between loud ones, which a sample's sign alone would
  # turn into full on and off bits — a hiss as loud as the words. A sample near the middle plays as
  # the one before it did, so a quiet stretch is still. A little noise either side of nought, then
  # a loud square wave.
  def test_a_quiet_stretch_of_a_recording_is_quiet
    noise = Array.new(4000) { |i| ((i * 7919) % 7) - 3 }
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    recording = noise + square_recording(200)
    b.instance_eval do
      screen :tiled
      hum = sample :hum, pcm: recording
      count = 0
      game_loop do
        count += 1
        hum.play if count == 3
      end
    end
    b.finalize_program
    heard = console_voice(b.program, :wave, frames: 50)

    assert_operator heard.loudness(15), :<, SoundComparison::HEARD, "the quiet stretch"
    assert_in_delta 256, pitch_held_through(heard, 38..46), 4, "the words after it"
  end

  # A clip ends on its last sample, as the interpreter's voice does, not at the end of its last
  # byte: a last byte part full holds a 1 just past its samples and noughts after, which the timer
  # reads as the clip's end. A last byte that is full needs none.
  def test_a_clip_part_way_through_its_last_byte_marks_its_end_there
    clips = VBlank::IR::Backends::GBC::Clips

    assert_equal [0xFF, 0b1111_1000], clips.packed([80] * 12).bytes
    assert_equal [0x00, 0b0000_1000], clips.packed([-80] * 12).bytes
    assert_equal [0xFF, 0xFF], clips.packed([80] * 16).bytes
  end

  def test_stopping_a_recording_quiets_the_wave_voice
    heard = console_voice(clip_game(waves: 400, stop_at: 10), :wave, frames: 25)

    assert_operator heard.loudness(7), :>=, SoundComparison::HEARD
    assert_operator heard.loudness(20), :<, SoundComparison::HEARD
  end
end
