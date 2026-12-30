# frozen_string_literal: true

require "test_helper"

# A song on a Super Nintendo. The Advance plays a song's square parts on its two square voices, a
# note at a time from the screen's interrupt; here each part's notes are DSP writes on the voice the
# Advance's square voice is (voice 0 for the first, voice 1 for the second, which beeps share), sent
# as each note's frame comes. A note holds at a fixed level, as the Advance's song notes do, and a
# rest or stop_music lets the voice go. The checked run holds the sound log and the DSP's registers
# to the interpreter's, as for a beep (test_snes_beep.rb); what each write should be is held by the
# tests below, to fullsnes's numbers worked by hand or to the DSP's own envelope.
class TestSNESSongs < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  FIRST = 0 << 4 # the first register of voice 0, the Advance's first square voice
  SECOND = 1 << 4
  WAVE = 2 << 4 # the Advance's third voice
  NOISE = 3 << 4 # ...and its fourth
  ENVX = 0x8
  KEY_OFF = 0x5C
  KEY_ON = 0x4C
  NOISE_ON = 0x3D
  FLAGS = 0x6C
  SAMPLE_DIRECTORY = 0x5D # DIR: the page the sample table starts on

  # Two parts, a quarter of eight frames each: A4 over A3, then a rest on the first part.
  TUNE = VBlank.game("TUNE", consoles: %i[gba snes]) do
    song :tune do
      tempo 450
      voice(:lead) do
        note :A4, :quarter
        rest :quarter
      end
      voice(:bass) do
        duty :quarter
        volume 8
        note :A3, :half
      end
    end
    n = 0
    game_loop do
      n += 1
      play_song :tune if n < 20
      stop_music if n == 20
      play_song :tune if n == 24
    end
  end

  # The log agreeing, and every DSP write it means arriving, through the song, a stop and the song
  # started again.
  def test_the_sound_log_agrees_and_every_dsp_write_arrives
    run = SNES::CheckedRun.new.run(TUNE.program(console: :snes), frames: 30)

    assert_includes run.audio, [:stop_music]
    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 5
  end

  # A4 on the first part, each register from fullsnes: 440 waves a second of 32 samples is 14080
  # samples a second, pitch 14080 * $1000 / 32000 = $070A; a volume of 12 is 96 ($60), as a beep at
  # 12; a fixed gain at the top, so the envelope (ENVX) holds at $7F.
  def test_a_square_note_holds_its_voice_at_a_fixed_level
    dsp = played(frames: 3)

    assert_equal [0x0A, 0x07], [dsp.getbyte(FIRST + 2), dsp.getbyte(FIRST + 3)], "the pitch"
    assert_equal [0x60, 0x60], [dsp.getbyte(FIRST), dsp.getbyte(FIRST + 1)], "the volume"
    assert_equal 0x7F, dsp.getbyte(FIRST + 7), "a fixed gain"
    assert_equal 0x7F, dsp.getbyte(FIRST + ENVX), "the envelope held at the gain"
  end

  # Both parts sound at once, each on its own voice: A3 is $0385, at volume 8 ($40).
  def test_two_parts_sound_at_once
    dsp = played(frames: 3)

    assert_equal [0x85, 0x03], [dsp.getbyte(SECOND + 2), dsp.getbyte(SECOND + 3)], "the second part's pitch"
    assert_equal 0x40, dsp.getbyte(SECOND), "the second part's volume"
    assert_equal [0x7F, 0x7F], [dsp.getbyte(FIRST + ENVX), dsp.getbyte(SECOND + ENVX)], "both sounding"
  end

  # The first part's rest lets its voice go, and the envelope falls to nought; the second part's
  # half note sounds on.
  def test_a_rest_lets_the_voice_go
    dsp = played(frames: 12)

    assert_equal 0, dsp.getbyte(FIRST + ENVX), "the first part silent"
    assert_equal 0x7F, dsp.getbyte(SECOND + ENVX), "the second sounding"
  end

  # stop_music lets every voice go.
  def test_stop_music_silences_the_song
    dsp = played(frames: 22)

    assert_equal [0, 0], [dsp.getbyte(FIRST + ENVX), dsp.getbyte(SECOND + ENVX)]
  end

  # A beep after stop_music sounds: the key-off that stopped the voice it shares with the song holds
  # until something clears it, and a key-on under it plays nothing (fullsnes, "KON/KOFF Notes").
  def test_a_beep_after_stop_music_sounds
    game = VBlank.game("BEEPAFTER", consoles: %i[gba snes]) do
      song(:tune) { voice(:lead) { note :A4, :whole } }
      define_sound :ping, frequency: 880, decay: :none
      n = 0
      game_loop do
        n += 1
        play_song :tune if n == 1
        stop_music if n == 3
        beep :ping if n == 5
      end
    end
    dsp = SNES::CheckedRun.new.run(game.program(console: :snes), frames: 7).dsp_registers

    assert_operator dsp.getbyte(SECOND + ENVX), :>, 0, "the beep sounding"
    assert_equal 0, dsp.getbyte(KEY_OFF) & (1 << 1), "its key-off cleared"
  end

  # A tune stopping lets go of its own parts' voices and no other: a beep beside a one-part tune
  # sounds on through stop_music, as on the Advance.
  def test_stop_music_leaves_a_beep_beside_the_tune_sounding
    game = VBlank.game("BEEPBESIDE", consoles: %i[gba snes]) do
      song(:tune) { voice(:lead) { note :A4, :whole } }
      define_sound :ping, frequency: 880, decay: :none
      n = 0
      game_loop do
        n += 1
        play_song :tune if n == 1
        beep :ping if n == 3
        stop_music if n == 4
      end
    end
    dsp = SNES::CheckedRun.new.run(game.program(console: :snes), frames: 7).dsp_registers

    assert_equal 0, dsp.getbyte(FIRST + ENVX), "the tune let go"
    assert_operator dsp.getbyte(SECOND + ENVX), :>, 0, "the beep sounding on"
  end

  # The player's awkward moments, each held to the interpreter's log and DSP writes by the checked
  # run: a stop and a play in one pass start the tune over, a tune named `now:` plays its
  # first frame where it is named, and a tune that plays once ends and stays quiet while named.
  def test_a_restart_a_tune_started_now_and_a_tune_that_ends
    build = VBlank::IR::Build
    n = build.var_ref(:n)
    program = build.program(
      build.enable_sound,
      build.song(:tune, events: [[0, 440], [3, 494]], total_frames: 6),
      build.song(:finale, events: [[0, 294]], total_frames: 2, plays_once: true),
      build.loop_(
        build.add(:n, 1),
        build.if_(build.binop(:==, n, build.int(1)), build.play_song(:tune)),
        build.if_(build.binop(:==, n, build.int(4)), build.stop_music, build.play_song(:tune)),
        build.if_(build.binop(:==, n, build.int(8)), build.play_song(:finale, at_call: true)),
        build.wait_vblank
      )
    )
    run = SNES::CheckedRun.new.run(program, frames: 14)

    assert_equal 3, run.audio.count([:stop_music]), "stopped for the restart, for the finale, and at its end"
    assert_equal 0, run.dsp_registers.getbyte(FIRST + ENVX), "quiet after the finale"
  end

  # A wave part and a noise part, each on the voice the Advance's is: A4 on the wave voice (voice 2)
  # as `wave` plays it — pitch $070A on 32 samples, the first waveform recorded (source 9), volume
  # 120 ($78), held at the gain ($7F); and a hiss at 4096 Hz on the noise voice (voice 3). 4096 Hz is
  # the Advance's rung 524288 / 1 / 2^7, and the DSP's nearest noise rate is 25 (32000 / 8 = 4000 a
  # second, against 5333 for 26), so FLG reads $20 | $19; its volume 12 is 96, cut to the noise
  # generator's swing (7/16) as a `noise` hit's is, 42 ($2A). A rest on each lets its voice go.
  def test_wave_and_noise_parts_play_on_their_own_voices
    dsp = parts_played(frames: 3)

    assert_equal [0x0A, 0x07, 9], [dsp.getbyte(WAVE + 2), dsp.getbyte(WAVE + 3), dsp.getbyte(WAVE + 4)],
                 "the wave part's pitch and recording"
    assert_equal 0x78, dsp.getbyte(WAVE), "the wave part's volume"
    assert_equal 0x7F, dsp.getbyte(WAVE + ENVX), "the wave part held at the gain"
    assert_equal 1 << 3, dsp.getbyte(NOISE_ON), "the noise voice on the generator"
    assert_equal 0x39, dsp.getbyte(FLAGS), "the generator's rate"
    assert_equal 0x2A, dsp.getbyte(NOISE), "the hiss's volume"
    assert_operator dsp.getbyte(NOISE + ENVX), :>, 0, "the hiss sounding"
  end

  def test_a_rest_on_a_wave_or_noise_part_lets_its_voice_go
    dsp = parts_played(frames: 8)

    assert_equal [0, 0], [dsp.getbyte(WAVE + ENVX), dsp.getbyte(NOISE + ENVX)]
  end

  # A note's own volume, not its part's, on the wave and noise voices too, as the Color's player
  # plays it: a hiss note at 5 of a part at 12 is 5 * 8 * 7/16 = 17.5, 18 ($12).
  def test_a_noise_note_plays_at_its_own_volume
    build = VBlank::IR::Build
    part = VBlank::Audio::Music::Part
    program = build.program(
      build.enable_sound,
      build.song(:drum, total_frames: 8, voices: [part.new(events: [[0, 4096, nil, 5]], noise: true, decay: :none)]),
      build.play_song(:drum),
      build.loop_(build.wait_vblank)
    )
    dsp = SNES::CheckedRun.new.run(program, frames: 3).dsp_registers

    assert_equal 0x12, dsp.getbyte(NOISE)
  end

  # A note from one speaker: a voice has a volume for each side, and the other side's is nought. A
  # square part on the left, and a drum on the right, whose own entry writes its volumes after it.
  def test_a_note_from_one_speaker_has_no_volume_on_the_other_side
    game = VBlank.game("ONE SIDE", consoles: %i[gba snes]) do
      song(:tune) do
        tempo 150
        voice(:lead) { |v| v.pan :left; v.note :C5, :whole }
        voice(:drums, plays: :noise) { |v| v.pan :right; v.note :C2, :whole }
      end
      play_song :tune
      game_loop {}
    end
    dsp = SNES::CheckedRun.new.run(game.program(console: :snes), frames: 3).dsp_registers

    assert_operator dsp.getbyte(FIRST), :>, 0, "the square voice on the left"
    assert_equal 0, dsp.getbyte(FIRST + 1), "and nothing on the right"
    assert_equal 0, dsp.getbyte(NOISE), "the noise voice nothing on the left"
    assert_operator dsp.getbyte(NOISE + 1), :>, 0, "and on the right"
  end

  # A note that fades and one that swells: the sound chip counts the envelope by itself, so the
  # first voice's falls with nothing more written, and the second's climbs from nought.
  def test_a_note_that_fades_falls_and_one_that_swells_climbs
    game = VBlank.game("FADES", consoles: %i[gba snes]) do
      song(:tune) do
        tempo 150
        voice(:lead) { |v| v.decay 2; v.note :C5, :whole }
        voice(:harmony) { |v| v.volume 0; v.swell 2; v.note :E4, :whole }
      end
      play_song :tune
      game_loop {}
    end
    envelopes = [4, 20].map do |frames|
      dsp = SNES::CheckedRun.new.run(game.program(console: :snes), frames: frames).dsp_registers
      [dsp.getbyte(FIRST + ENVX), dsp.getbyte(SECOND + ENVX)]
    end
    (fading_early, swelling_early), (fading_late, swelling_late) = envelopes

    assert_operator fading_late, :<, fading_early
    assert_operator swelling_late, :>, swelling_early
    assert_operator swelling_early, :<, 0x7F, "it starts low"
  end

  # A swell under the music volume is heard. The envelope climbs with the voice's volume at the top,
  # whatever the level, until the player's count reaches the level: there the volume says the level
  # and the envelope stops at its top. When the music comes back the note climbs on from there.
  def test_a_note_that_swells_is_heard_and_stops_at_the_music_volume
    game = VBlank.game("HELD SWELL", consoles: %i[gba snes]) do
      song(:tune) { voice(:pad) { |v| v.volume 0; v.swell :fast; v.note :G4, :whole } }
      play_song :tune
      count = 0
      game_loop do
        count += 1
        music_volume 50 if count == 1
        music_volume 100 if count == 40
        wait_vblank
      end
    end
    top = 15 * SNES::DSPWrites::VOLUME_STEP
    climbing, held, climbing_on = [4, 30, 44].map do |frames|
      dsp = SNES::CheckedRun.new.run(game.program(console: :snes), frames: frames).dsp_registers
      [dsp.getbyte(FIRST), dsp.getbyte(FIRST + ENVX)]
    end

    assert_equal top, climbing.first, "the voice is at full volume while it climbs"
    assert_includes 1...0x7F, climbing.last, "and the envelope is on its way up"
    assert_equal [7 * SNES::DSPWrites::VOLUME_STEP, 0x7F], held, "held at 7 of 15"
    assert_equal top, climbing_on.first, "full volume again"
    assert_includes (7 * 0x7F / 15)...0x7F, climbing_on.last, "the envelope climbing on from where it was held"
  end

  # A note that slides. The sound chip has no slide, so the player walks the pitches worked out at
  # build time. Going down it only slows; going up it runs off the top and the voice falls silent.
  def test_a_note_sliding_down_falls_and_one_sliding_up_runs_out
    falling = sliding_pitches(slide_down: :fast)
    climbing = sliding_pitches(slide_up: :fast)

    assert_operator falling[8], :<, falling[2], "the pitch falls as the note holds"
    assert_operator climbing[4], :>, climbing[0], "the pitch climbs as the note holds"
    dsp = SNES::CheckedRun.new.run(slide_game(slide_up: :fast).program(console: :snes), frames: 60).dsp_registers
    assert_equal 0, dsp.getbyte(FIRST + ENVX), "and the voice has switched itself off, past the top"
  end

  # The voice slides by itself while its note sounds, and a held tune leaves the note sounding, so the pitches go on
  # past the frames the note was written for.
  def test_a_slide_goes_on_past_the_end_of_its_note_while_the_music_is_held
    program = VBlank.game("HELDSLIDE", consoles: %i[gba snes]) do
      song(:tune) { voice(:lead) { |v| 4.times { v.note :C5, :eighth, slide_down: :slow } } }
      play_song :tune
      pass = 0
      game_loop do
        pass += 1
        hold_music if pass == 3
      end
    end.program(console: :snes)
    pitch = lambda do |frames|
      dsp = SNES::CheckedRun.new.run(program, frames: frames).dsp_registers
      dsp.getbyte(FIRST + 2) | (dsp.getbyte(FIRST + 3) << 8)
    end

    assert_operator pitch.call(60), :<, pitch.call(30), "still falling long after the eighth note's frames"
  end

  private def slide_game(**slide)
    VBlank.game("SLIDES", consoles: %i[gba snes]) do
      song(:tune) { voice(:lead) { |v| v.note :C5, :whole, **slide } }
      play_song :tune
      game_loop {}
    end
  end

  private def sliding_pitches(**slide)
    program = slide_game(**slide).program(console: :snes)
    (0..8).to_h do |frames|
      dsp = SNES::CheckedRun.new.run(program, frames: frames + 1).dsp_registers
      [frames, dsp.getbyte(FIRST + 2) | (dsp.getbyte(FIRST + 3) << 8)]
    end
  end

  # The wave part, after its rest, sounds again as the tune comes round (frame 12): its key-off
  # cleared before its key-on.
  def test_a_wave_part_sounds_again_after_its_rest
    assert_equal 0x7F, parts_played(frames: 15).getbyte(WAVE + ENVX)
  end

  # A square part written after a wave part still plays on the first square voice, and stop_music
  # lets go of the wave voice the song plays on.
  def test_mixed_parts_and_stop_music
    build = VBlank::IR::Build
    part = VBlank::Audio::Music::Part
    n = build.var_ref(:n)
    program = build.program(
      build.enable_sound,
      build.song(:mix, total_frames: 16, voices: [part.new(events: [[0, 220]], wave: :sine), part.new(events: [[0, 440]])]),
      build.play_song(:mix),
      build.loop_(build.add(:n, 1), build.if_(build.binop(:==, n, build.int(4)), build.stop_music), build.wait_vblank)
    )
    sounding = SNES::CheckedRun.new.run(program, frames: 3).dsp_registers
    stopped = SNES::CheckedRun.new.run(program, frames: 7).dsp_registers

    assert_equal [0x0A, 0x07], [sounding.getbyte(FIRST + 2), sounding.getbyte(FIRST + 3)], "the square on voice 0"
    assert_equal 0x7F, sounding.getbyte(WAVE + ENVX), "the wave part sounding"
    assert_equal [0, 0], [stopped.getbyte(FIRST + ENVX), stopped.getbyte(WAVE + ENVX)], "both let go"
  end

  # The music volume. At music_volume 50 the level is 8 of 16, so a square note at 12 sounds at
  # 12 * 8 / 16 = 6, volume 48 ($30); and a wave part at 15 at 7, which the Advance plays at the
  # nearest of its wave voice's five loudnesses, :half (7 * 4 / 15 rounds to 2), so the voice
  # changes to its recording at :half, a quarter of the way down the ladder from the note's own.
  def test_music_volume_reaches_the_notes_sounding
    full = volume_played(frames: 3)
    half = volume_played(frames: 8)

    assert_equal [0x60, 0x30], [full.getbyte(FIRST), half.getbyte(FIRST)], "the square part, then at half"
    refute_equal full.getbyte(WAVE + 4), half.getbyte(WAVE + 4), "the wave part's recording at :half"
    assert_equal 0x7F, half.getbyte(WAVE + ENVX), "still sounding"
  end

  # A fade out takes the level to nought over its frames, and every part with it.
  def test_fade_music_out_quiets_the_song
    dsp = volume_played(frames: 24)

    assert_equal [0, 0], [dsp.getbyte(FIRST), dsp.getbyte(FIRST + 1)]
  end

  # When the level moves, the notes held take it in the order their parts first sounded, as the
  # interpreter keeps them — which is the order of the parts, since every part's first time round
  # starts with an event at frame 0, a rest if nothing else (IR::Tunes.loop_passes): here the
  # second part's note sounds first, and the first part's rest at frame 0 still comes before it.
  def test_a_new_level_reaches_held_notes_in_the_order_of_the_parts
    build = VBlank::IR::Build
    part = VBlank::Audio::Music::Part
    n = build.var_ref(:n)
    program = build.program(
      build.enable_sound,
      build.set(VBlank::IR::Tunes::LEVEL, VBlank::IR::Tunes::FULL_LEVEL),
      build.song(:late, total_frames: 30, voices: [part.new(events: [[3, 440]]), part.new(events: [[0, 220]])]),
      build.play_song(:late),
      build.loop_(build.add(:n, 1), build.if_(build.binop(:==, n, build.int(8)), build.set(VBlank::IR::Tunes::LEVEL, 8)),
                  build.wait_vblank)
    )
    run = SNES::CheckedRun.new.run(program, frames: 11)

    assert_equal [[:loudness, 1, 6], [:loudness, 2, 6]], run.audio.last(2)
  end

  # Under a level, a new wave note starts at the recording the level picks, written before its
  # key-on: the source a voice reads from changes only at its loop point (fullsnes, "SRCN").
  # Measured in the sound unit's memory: the recording the voice reads holds a triangle at :half,
  # its steps 0..15 kept to 0..7, a swing of 7 where the note's own (15, :full) swings 15.
  def test_a_wave_note_starts_at_the_levels_recording
    game = VBlank.game("WAVELEVEL", consoles: %i[gba snes]) do
      song(:tune) { voice(:hum, plays: :triangle) { volume 15; note :A3, :quarter; note :A3, :quarter } }
      music_volume 50
      game_loop { play_song :tune }
    end
    run = SNES::CheckedRun.new.run(game.program(console: :snes), frames: 3)

    assert_equal 7, swing_of(run, run.dsp_registers.getbyte(WAVE + 4))
  end

  # The music volume's awkward moments, each held to the interpreter's log and DSP writes by the
  # checked run: a level set while no tune plays, a noise part (logged, never held), a tune stopped
  # and started again (its held notes forgotten), one started `now:` under a level, a fade out
  # and a fade in. At the end the fade in has the level back at full: the square part's 12 is 96 ($60).
  def test_the_music_volume_through_stops_starts_and_fades
    game = VBlank.game("LEVELS", consoles: %i[gba snes]) do
      song :band do
        voice(:lead) { note :A4, :quarter; note :C5, :quarter }
        voice(:hum, plays: :sine) { note :A3, :half }
        voice(:drum, plays: :noise) { note :C6, :eighth; rest :eighth; note :C6, :eighth; rest :eighth }
      end
      n = 0
      game_loop do
        n += 1
        music_volume 25 if n == 2
        play_song :band if n == 4
        stop_music if n == 12
        music_volume 75 if n == 14
        play_song :band, now: true if n == 15
        fade_music_out frames: 4 if n == 20
        fade_music_in frames: 4 if n == 28
      end
    end
    dsp = SNES::CheckedRun.new.run(game.program(console: :snes), frames: 36).dsp_registers

    assert_equal 0x60, dsp.getbyte(FIRST)
  end

  # A song picked from a list by a number the game works out. The first song of the list plays (A3 on
  # the first square voice, pitch $0385); places past the list's end (2, and 65537, whose low half
  # is 1), and below nought, leave it playing — a place held to the list's end would have switched
  # to the second. The second, named `now:` in pass 6, plays its first frame there, so the
  # frame boundary after the pass plays its second note: B4, 494 Hz on 32 samples, pitch $07E7
  # (where a start at that boundary would play its first, A4, $070A).
  def test_play_from_list_picks_a_song_by_its_place
    build = VBlank::IR::Build
    n = build.var_ref(:n)
    picks = { 1 => 0, 2 => 2, 3 => -1, 4 => 65_537 }.map do |pass, which|
      build.if_(build.binop(:==, n, build.int(pass)), build.play_from_list(:tracks, which: build.int(which)))
    end
    program = build.program(
      build.enable_sound,
      build.song(:low, events: [[0, 220]], total_frames: 8),
      build.song(:high, events: [[0, 440], [1, 494]], total_frames: 8),
      build.song_list(:tracks, %i[low high]),
      build.loop_(
        build.add(:n, 1), *picks,
        build.if_(build.binop(:==, n, build.int(6)), build.play_from_list(:tracks, which: build.int(1), at_call: true)),
        build.wait_vblank
      )
    )
    before = SNES::CheckedRun.new.run(program, frames: 4)
    after = SNES::CheckedRun.new.run(program, frames: 6).dsp_registers

    assert_equal [0x85, 0x03], [before.dsp_registers.getbyte(FIRST + 2), before.dsp_registers.getbyte(FIRST + 3)],
                 "the first song, still"
    assert_empty before.audio.select { |entry| entry == [:stop_music] }, "no switch for a place outside the list"
    assert_equal [0xE7, 0x07], [after.getbyte(FIRST + 2), after.getbyte(FIRST + 3)], "the second song's second note"
  end

  # Under a level, the writes of a new wave note put the level's recording in the voice before its
  # key-on, and never the note's own: the voice reads a new source only from its loop point, so one
  # written after the key-on would play the note's own recording once round first (fullsnes, "SRCN").
  def test_a_wave_notes_recording_is_written_before_its_key_on
    dsp = SNES::DSPWrites
    part = VBlank::Audio::Music::Part.new(events: [[0, 220]], wave: :triangle, volume: 15)
    waves = [15, :half].map { |volume| dsp.wave_steps({ shape: :triangle, volume: volume }) }
    voicing = dsp::Voicing.new(waves: waves, parts: { [:tune, 3] => part })
    writes = dsp.writes([[:note, :tune, 220], [:voice, 3, :tune, 220, 15], [:loudness, 3, 7],
                         [:wave, { shape: :triangle, frequency: 220, volume: 15 }]], voicing)
    sources = writes.each_index.select { |i| writes[i].first == WAVE + 4 }

    assert_equal [[WAVE + 4, SNES::Samples::FIRST_WAVE + 1]], sources.map { |i| writes[i] }, "the :half recording, once"
    assert_operator sources.first, :<, writes.index([KEY_ON, 1 << 2]), "before the key-on"
  end

  # The swing of the first two blocks of recording +source+ in the sound unit's memory: the sample
  # table is at Runtime::Sound::TABLE_AT, four bytes a source (fullsnes, "DIR").
  # The sample table is where the DSP's DIR register says (fullsnes, "SNES APU DSP BRR Samples"),
  # past the sound unit's program, which a game on the sound program makes longer.
  private def swing_of(run, source)
    ram = run.apu_ram
    table = run.dsp_registers.getbyte(SAMPLE_DIRECTORY) << 8
    start = ram.getbyte(table + (source * 4)) | (ram.getbyte(table + (source * 4) + 1) << 8)
    samples = nibbles(ram.byteslice(start, 18).bytes)
    samples.max - samples.min
  end

  # Each sample of a BRR recording as a signed nibble, after a header byte every nine (fullsnes).
  private def nibbles(bytes)
    bytes.each_slice(9).flat_map do |block|
      block.drop(1).flat_map { |byte| [byte >> 4, byte & 0xF] }.map { |nibble| nibble >= 8 ? nibble - 16 : nibble }
    end
  end

  private def volume_played(frames:)
    game = VBlank.game("VOLUME", consoles: %i[gba snes]) do
      song :tune do
        voice(:lead) { note :A4, :whole }
        voice(:hum, plays: :wave) do
          volume 15
          note :A3, :whole
        end
      end
      n = 0
      game_loop do
        n += 1
        play_song :tune if n == 1
        music_volume 50 if n == 5
        fade_music_out frames: 6 if n == 10
      end
    end
    SNES::CheckedRun.new.run(game.program(console: :snes), frames: frames).dsp_registers
  end

  private def parts_played(frames:)
    build = VBlank::IR::Build
    part = VBlank::Audio::Music::Part
    program = build.program(
      build.enable_sound,
      build.song(:drums, total_frames: 12, voices: [part.new(events: [[0, 440], [4, 0]], wave: :triangle),
                                                     part.new(events: [[0, 4096], [4, 0]], noise: true, decay: :none)]),
      build.play_song(:drums),
      build.loop_(build.wait_vblank)
    )
    SNES::CheckedRun.new.run(program, frames: frames).dsp_registers
  end

  # A note's fade and the speaker it plays from are its own: a noise or a wave the game plays after
  # it takes neither.
  def test_the_games_noise_and_wave_after_a_songs_note_take_neither_its_fade_nor_its_side
    [{ decay: :slow }, { pan: :left }].each do |named|
      run = SNES::CheckedRun.new.run(sounding_after_a_note(**named).program(console: :snes), frames: 20) # raises where the two part

      assert_equal 1, run.audio.count { |entry| entry.first == :noise }, "the noise was asked for"
    end
  end

  # A square note with +named+ held, then on passes after it a noise and a wave of the game's own.
  private def sounding_after_a_note(**named)
    note = VBlank::Audio::Score::Note.new(at: 0, key: :C4, length: 8, **named)
    tune = VBlank::Audio::Score.new(tempo: 125, length: 32, parts: [VBlank::Audio::Score::Part.new(notes: [note])])
    VBlank.game("AFTER A NOTE", consoles: %i[snes]) do
      music = songs :music, [tune]
      pass = 0
      game_loop do
        pass += 1
        music.play 0
        noise :hit if pass == 4
        wave :triangle, :A4 if pass == 6
      end
    end
  end

  # A noise part names its fade where it differs from the note's before. At the way back the note
  # before is the part's last, not the one the first time through had, so the note there names it
  # again: the last note here, at volume 1, fades far slower than the one the loop comes back to.
  def test_a_noise_note_the_song_comes_back_to_fades_at_its_own_rate
    run = SNES::CheckedRun.new.run(coming_back_to_a_noise_note.program(console: :snes), frames: 130) # raises where the two part

    assert_operator run.audio.count { |entry| entry.first == :noise }, :>=, 6, "the part came round"
  end

  private def coming_back_to_a_noise_note
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 4, key: :C5, length: 2, volume: 3), score::Note.new(at: 16, key: :C4, length: 2),
             score::Note.new(at: 24, key: :C4, length: 8, volume: 1)]
    tune = score.new(tempo: 125, length: 32, loop_from: 16, parts: [score::Part.new(plays: :noise, notes: notes)])
    VBlank.game("COMING BACK", consoles: %i[snes]) do
      sound_driver interrupts_per_second: 100
      music = songs :music, [tune]
      game_loop { music.play 0 }
    end
  end

  private def played(frames:) = SNES::CheckedRun.new.run(TUNE.program(console: :snes), frames: frames).dsp_registers
end
