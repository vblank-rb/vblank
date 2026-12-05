# frozen_string_literal: true

require "test_helper"
require "slow_pass_games"
require "stringio"

# Songs played by the program on the Super Nintendo's sound unit (SNES::Runtime::SoundProgram), as
# the console's own games played theirs: the console's processor keeps the pass's requests and sends
# them with a mark at every vertical blank, and the SPC700 walks the songs from its own memory and
# writes the DSP itself (fullsnes, "SNES APU Main CPU Communication Port"). While that program is
# built up, a game plays on it only where it covers every sound the game makes
# (Lowering::Sound.sound_program?); any other keeps the console's player.
class TestSNESSoundProgram < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  KEY_ON = 0x4C
  LEAD_ENVX = 0x08 # The first voice's envelope as the chip has it now, 0 to 127 (fullsnes, "ENVX")
  DRUM_ENVX = 0x38 # ...and the noise voice's

  # The frequencies of song_over_a_long_pass's lead, C5 and E5, which no other part of it plays.
  LEAD_FREQUENCIES = [523, 659].freeze

  # Two square parts, then a stop, a start again, and the song asked for every pass in between.
  TUNE = VBlank.game("TUNE", consoles: %i[gba snes]) do
    enable_sound
    song :tune do
      tempo 450
      voice(:lead) do
        note :A4, :quarter
        rest :quarter
        note :C5, :eighth
        note :E5, :eighth
      end
      voice(:bass) do
        duty :quarter
        volume 8
        note :A3, :half
        note :E3, :half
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

  # The log, and the DSP's registers after every pass, held to the interpreter's through the song,
  # its stop and its start again.
  def test_a_song_on_the_sound_program_agrees_with_the_interpreter
    run = SNES::CheckedRun.new.run(TUNE.program(console: :snes), frames: 50)

    assert_includes run.audio, [:stop_music]
    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 10
  end

  # The cartridge carries the sound program and no player of the console's own.
  def test_a_plain_song_game_is_built_on_the_sound_program
    runtime = SNES.new.build(TUNE.program(console: :snes)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    refute runtime.key?(SNES::Runtime::Music::PLAYING)
  end

  # A game with a beep is one the sound program does not cover yet: it keeps the console's player.
  def test_a_game_with_a_sound_it_does_not_cover_keeps_the_console_player
    beeping = VBlank.game("BEEPS", consoles: %i[gba snes]) do
      enable_sound
      song(:tune) { voice(:lead) { note :A4, :quarter } }
      game_loop do
        play_song :tune
        beep :high
      end
    end
    runtime = SNES.new.build(beeping.program(console: :snes)).built.runtime

    refute runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    assert runtime.key?(SNES::Runtime::Music::PLAYING)
  end

  # The key-ons are the sound unit's own: the first note's, on voice 0, heard on the first pass's blank.
  def test_the_first_note_keys_its_voice_on
    run = SNES::HeadlessRun.new.run(TUNE.program(console: :snes), frames: 3)

    assert_equal 0b10, run.dsp_registers.getbyte(KEY_ON) # the bass, after the lead, as the log orders them
  end

  # Every way a stream goes, held to the interpreter: a note past the pitch table's first rows, a
  # wait of more than a byte, a part with nothing after the loop frame, and a part going back to its
  # loop with the wait from the song's end folded in, twice round. The DSP is held to the log at the
  # end of every pass, which a sound unit that had not finished its wake would have left unchecked.
  def test_a_song_through_every_kind_of_event_agrees_with_the_interpreter
    program = long_song.program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 370)

    assert_operator SNES::CompactSongs.of(program).rows.size, :>, SNES::CompactSongs::ROW_LIMIT
    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 230
    assert_equal 371, run.dsp_reads.size # each pass and the end
  end

  # A stop, more than 256 frames with no song, and a sound the console logs in that silence: the
  # program's entries after it are told from the console's by their whole wake.
  def test_a_console_entry_in_a_long_silence_keeps_its_place
    run = SNES::CheckedRun.new.run(song_after_a_long_silence, frames: 310)

    enabled = run.audio.rindex { |entry| entry.first == :enabled }

    assert_equal 2, run.audio.count { |entry| entry.first == :enabled }
    assert_operator run.audio.rindex { |entry| entry.first == :note }, :>, enabled
  end

  # The program's counts are 16 bits, and read on past 65,535 as the whole counts they stand for.
  def test_a_sixteen_bit_count_reads_on_past_its_wrap
    count = SNES::HeadlessRun::SixteenBitCount

    assert_equal 65_538, count.forward(65_535, 2)
    assert_equal 65_535, count.forward(65_535, 0xFFFF)
    assert_equal 65_539, count.nearest(65_538, 3)
    assert_equal 65_534, count.nearest(65_538, 0xFFFE)
    assert_equal 131_071, count.nearest(131_074, 0xFFFF)
  end

  # A song setting left false is one not set: the game still plays on the sound program.
  def test_a_song_setting_left_false_keeps_the_sound_program
    song = VBlank::IR::Nodes.build(:song, name: :tune, voices: [VBlank::Audio::Music::Part.new(events: [[0, 440]], duty: :half, volume: 12)],
                                          total_frames: 8, keeps_voices: false, cuts_own_notes: false)

    assert SNES::Lowering::Sound.plain_song?(song)
  end

  # A square, a wave and a noise part, held from pass 30 and let go at 45, then a song of rattles,
  # held to the interpreter's log and the DSP's registers after every pass.
  def test_wave_and_noise_parts_and_a_hold_agree_with_the_interpreter
    program = band.program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 90)

    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    assert_equal 91, run.dsp_reads.size # each pass and the end
    assert_operator run.audio.count { |entry| entry.first == :wave }, :>=, 3
    assert_operator run.audio.count { |entry| entry.first == :noise }, :>=, 10
  end

  # A pass made about 30 frames long by a busy loop: the song plays on through it, the lead keying
  # its voice on every frame the interpreter, told each pass's length, plays its notes on, where a
  # player that waits for the pass to end would stand still and then key every note at once. The
  # cartridge's frames are counted from power-on, a few before its first pass, so its key-ons are
  # held to the interpreter's from its first (whose frame test_the_first_note_keys_its_voice_on holds).
  def test_a_song_plays_on_through_a_pass_thirty_frames_long
    turns = SlowPassGames.slow_pass_turns(:snes) * 20 # a pass of a frame and a half, twenty times over
    program = song_over_a_long_pass(turns).program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 4)
    assert_operator run.frames_took(2), :>=, 25, "the pass is long"

    lead = key_on_frames(program, frames: 120, voice: 0)
    heard = lead_note_wakes(program, run)
    late = lead.first - heard.first
    assert_operator lead.size, :>=, 50
    assert_equal heard.map { |wake| wake + late }.take_while { |frame| frame <= 120 }, lead
  end

  # Held across a change of song and across a stop: a hold at pass 70, during the rattles, let go
  # by the band starting at 75, and a hold at 85 let go by the stop at 88, the band asked for again
  # from 92. The DSP's registers are read at every pass's end and the end of the run.
  def test_a_hold_is_let_go_by_a_change_of_song_and_by_a_stop
    run = SNES::CheckedRun.new.run(band(holds_across: true).program(console: :snes), frames: 110)

    assert_equal 111, run.dsp_reads.size
    assert_equal 3, run.audio.count { |entry| entry.first == :stop_music } # the changes at 60 and 75, and the stop
    assert_operator run.audio.rindex { |entry| entry.first == :note }, :>, run.audio.rindex { |entry| entry.first == :stop_music }
  end

  # A square, a wave and a noise part under music_volume set by hand, a fade out, a fade in, and a
  # new level while the song is held, played on the sound program and held to the interpreter's
  # log, the loudness of every sounding note included, and the DSP's registers after every pass.
  def test_the_music_volume_and_fades_agree_with_the_interpreter
    program = faded_band.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)

    run = SNES::CheckedRun.new.run(program, frames: 130)

    assert_equal 131, run.dsp_reads.size
    loudness = run.audio.select { |entry| entry.first == :loudness }
    assert_equal [1, 3, 4], loudness.map { |entry| entry[1] }.uniq.sort
    assert_includes loudness.map(&:last), 0, "faded out"
    assert_operator loudness.map(&:last).uniq.size, :>=, 8, "a fade walks the loudness"
  end

  # Passes of about 30 frames, each after a pass of a frame setting a new music volume: every
  # frame's loudness of the lead's voice, as the cartridge wrote it, is the interpreter's, a level
  # reaching the notes held at the blank ending the pass that set it, and each note of the long pass
  # heard at it.
  def test_the_music_volume_reaches_the_notes_through_a_pass_thirty_frames_long
    turns = SlowPassGames.slow_pass_turns(:snes) * 20
    program = song_over_a_long_pass(turns, levels: true).program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 7) # past frame 120, so each pass the interpreter plays is told its length
    assert_operator run.frames_took(3), :>=, 25, "the pass is long"

    written = register_writes(program, frames: 120, register: 0x00) # the lead's voice's left volume
    heard = lead_loudness_wakes(program, run, passes: 7)
    late = key_on_frames(program, frames: 120, voice: 0).first - lead_note_wakes(program, run, passes: 7).first
    expected = heard.to_h { |wake, volume| [wake + late, volume * SNES::DSPWrites::VOLUME_STEP] }.select { |frame, _| frame <= 120 }
    assert_operator expected.values.uniq.size, :>=, 3, "the level moves"
    assert_equal expected, written
  end

  # Two square parts each holding a long note when the music volume moves, twice: both are given the
  # new level, the lead before the bass, the order they first held a note in
  # (Reference::Player#apply_music_volume walks the notes held in that order), as the log and the DSP
  # after every pass agree with the interpreter's.
  def test_two_square_notes_held_are_releveled_in_the_order_they_were_held
    run = SNES::CheckedRun.new.run(held_pair.program(console: :snes), frames: 16)

    releveled = run.audio.select { |entry| entry.first == :loudness }.drop(2) # the two notes as they start
    assert_equal [1, 2, 1, 2], releveled.map { |entry| entry[1] }
  end

  # A music volume, a song and a hold each set inside a pass of about 30 frames: the sound program
  # hears them at the blank that ends the pass, as the interpreter stamps them
  # (Console::Description#sound_requests_wait_for_pass_end), and the checked run holds the log and the
  # DSP to it after every pass.
  def test_a_level_set_in_a_long_pass_is_heard_at_its_end
    assert_long_pass_agrees(:level)
  end

  def test_a_song_asked_in_a_long_pass_is_heard_at_its_end
    assert_long_pass_agrees(:song)
  end

  def test_a_hold_asked_in_a_long_pass_is_heard_at_its_end
    assert_long_pass_agrees(:hold)
  end

  def test_an_effect_asked_in_a_long_pass_is_heard_at_its_end
    assert_long_pass_agrees(:effect)
  end

  # Sound effects over a song of a square, a wave and a noise part, played on the sound program and
  # held to the interpreter's log and the DSP's registers after every pass: an effect takes a voice
  # from the song and gives it back at its end, the song heard again from its next note; one of a
  # group cuts off a lower one of its group and refuses a lower one asked while it sounds; an effect
  # of lower rank waits silently on a voice a higher one holds; and the same with the music volume
  # moving under them.
  def test_effects_over_a_song_agree_with_the_interpreter
    program = effects_band.program(console: :snes)
    run = SNES::EffectWakeCost.passing_over do # its effects' parts and notes keep it off the program (EffectWakeCost)
      assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
      SNES::CheckedRun.new.run(program, frames: 120)
    end

    assert_equal 121, run.dsp_reads.size
    started = run.audio.select { |entry| entry.first == :sound_effect }.map(&:last)
    assert_equal %i[sfx.blip sfx.boom sfx.chime sfx.zap], started.uniq.sort
    assert_includes run.audio, [:voice, 4, :"sfx.boom", 0, 0], "the drum's voice given back"
  end

  def test_effects_under_the_music_volume_agree_with_the_interpreter
    run = SNES::CheckedRun.new.run(effects_band(levels: true).program(console: :snes), frames: 120)

    assert_equal 121, run.dsp_reads.size
    assert_operator run.audio.count { |entry| entry.first == :loudness }, :>=, 20
  end

  # Under the music volume, sound effects whose notes fade and slide: an effect plays at its own
  # volume, never the music's (Reference::Player#play_effect_frame), so the game is on the sound
  # program and its log and registers are the interpreter's after every pass.
  def test_effects_that_fade_and_slide_under_the_music_volume_agree_with_the_interpreter
    program = leveled_effects_band.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 100)

    assert_equal 2, run.audio.count { |entry| entry.first == :sound_effect }
  end

  # Under the music volume, a song's rest and then a sound effect's rest of a lower rank on the same voice in
  # one wake: the song's rest is heard at nought (Reference::Player#record_note_volume), and the effect's,
  # heard on the voice the rest gave back, lets it go again and leaves its volume at nought.
  def test_an_effects_rest_after_a_songs_on_one_voice_leaves_it_at_nought
    score = VBlank::Audio::Score
    note = ->(at, key) { score::Note.new(at: at, key: key, length: 4) }
    tune = score.new(tempo: 150, priority: 5, length: 12, loop_from: 0, parts: [score::Part.new(volume: 10, notes: [note.call(0, :C4), note.call(8, :E4)])])
    blip = score.new(tempo: 150, parts: [score::Part.new(volume: 12, notes: [note.call(0, :G5), note.call(6, :A5)])])
    game = VBlank.game("RESTS", consoles: %i[gba snes]) do
      enable_sound
      songs(:tn, { tune: tune })
      sfx = sound_effects :sfx, { blip: blip }
      music_volume 50
      n = 0
      game_loop do
        n += 1
        play_song :"tn.tune"
        sfx.play :blip if n == 1
      end
    end
    program = game.program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program), "on the sound program"
    run = SNES::CheckedRun.new.run(program, frames: 30)

    rests = run.audio.each_cons(2).count { |entry, after| entry == [:loudness, 1, 0] && after == [:note, :"sfx.blip", 0] }
    assert_operator rests, :>=, 1, "the effect's rest heard after the song's"
  end

  # Under the music volume, a song's rest at nought and a sound effect's note of a lower rank on the same voice in
  # one wake, and the effect's rest after: the note is written at the effect's own volume, and its rest leaves
  # the voice there, the song's rest long forgotten.
  def test_an_effects_note_after_a_songs_rest_keeps_its_volume_through_its_rest
    score = VBlank::Audio::Score
    note = ->(at, key, length) { score::Note.new(at: at, key: key, length: length) }
    tune = score.new(tempo: 150, priority: 5, length: 16, loop_from: 0, parts: [score::Part.new(volume: 10, notes: [note.call(0, :C4, 4), note.call(12, :E4, 4)])])
    blip = score.new(tempo: 150, parts: [score::Part.new(volume: 12, notes: [note.call(0, :G5, 4), note.call(4, :A5, 2), note.call(9, :B5, 2)])])
    game = VBlank.game("REST THEN NOTE", consoles: %i[gba snes]) do
      enable_sound
      songs(:tn, { tune: tune })
      sfx = sound_effects :sfx, { blip: blip }
      music_volume 50
      n = 0
      game_loop do
        n += 1
        play_song :"tn.tune"
        sfx.play :blip if n == 1
      end
    end
    program = game.program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program), "on the sound program"
    run = SNES::CheckedRun.new.run(program, frames: 30)

    heard = run.audio.each_cons(2).count { |rest, effect| rest == [:loudness, 1, 0] && effect == [:note, :"sfx.blip", 880] }
    assert_equal 1, heard, "the effect's note heard after the song's rest"
    assert_includes run.audio, [:voice, 1, :"sfx.blip", 0, 12], "and its rest"
  end

  # Under the music volume, a song's rest at nought, then a switch to a song whose first part plays on the wave
  # voice, and then a sound effect's rest on the square voice the rest left at nought: the effect's rest only
  # lets the voice go, and touches neither it nor the wave voice the old part's place now names.
  def test_an_effects_rest_after_a_switch_writes_nothing_for_an_old_songs_rest
    score = VBlank::Audio::Score
    note = ->(at, key, length) { score::Note.new(at: at, key: key, length: length) }
    square = score.new(tempo: 150, length: 6, loop_from: 0, parts: [score::Part.new(volume: 10, notes: [note.call(0, :C4, 2), note.call(4, :E4, 2)])])
    sine = score.new(tempo: 150, length: 30, loop_from: 0, parts: [score::Part.new(plays: :sine, volume: 12, notes: [note.call(0, :G4, 30)])])
    blip = score.new(tempo: 150, parts: [score::Part.new(volume: 12, notes: [note.call(0, nil, 3), note.call(3, :A5, 2)])])
    game = VBlank.game("REST THEN SWITCH", consoles: %i[gba snes]) do
      enable_sound
      songs(:tn, { square: square, sine: sine })
      sfx = sound_effects :sfx, { blip: blip }
      music_volume 50
      n = 0
      game_loop do
        n += 1
        if n < 4
          play_song :"tn.square"
        else
          play_song :"tn.sine"
        end
        sfx.play :blip if n == 8
      end
    end
    program = game.program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program), "on the sound program"
    run = SNES::CheckedRun.new.run(program, frames: 20)

    assert_equal [:note, :"sfx.blip", 0], run.audio[run.audio.index([:sound_effect, :"sfx.blip"]) + 1], "the effect's rest heard first"
  end

  # Under the music volume, song notes that change by themselves (IR::Tunes.changes_by_itself?):
  # a lead whose long notes swell in, held at the music volume's ceiling and struck again as it
  # moves (Reference::Player#step_swells), and a note that swells and slides, which is left alone;
  # a bass whose notes fade and slide, with a note that holds between, which the music volume
  # reaches; a drum whose hits swell; the music faded out and in, held a while, and an effect on
  # the lead's voice. The log, every swell's strike in it, and the registers after every pass are
  # the interpreter's.
  def test_notes_changing_by_themselves_under_the_music_volume_agree_with_the_interpreter
    program = swelling_under_level_band.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 240)

    climbing = run.audio.select { |entry| entry.first == :loudness && entry.size == 4 }
    assert_equal [1], climbing.map { |entry| entry[1] }.uniq, "the lead's swell held is struck climbing on"
  end

  # A note held swelling under the music volume is counted from its loudness at the level
  # (IR::Tunes::Swell.starting), so the chip's envelope (ENVX, which the checked run does not read)
  # starts there too, and a strike holding it never makes it louder than the chip had it: a lead
  # at volume 8 swelling slowly at full music volume, held at 75 from pass 40. ENVX is 0 to 127, a
  # volume of 15 its top.
  def test_a_swell_held_under_the_music_volume_starts_at_its_loudness_and_never_jumps
    step = 127 / 15.0
    envelope = []
    run = SNES::HeadlessRun.new
    run.each_vblank { envelope << run.live_dsp_registers.getbyte(LEAD_ENVX) }
    run.run(held_swell_game.program(console: :snes), frames: 60)

    started = envelope.index(&:positive?)
    assert_in_delta 8 * step, envelope[started + 1], step, "the swell starts at the note's loudness: #{envelope.first(8).inspect}"
    rises = envelope.drop(started + 1).each_cons(2).map { |before, after| after - before }
    assert_operator rises.max, :<=, step, "no frame climbs a whole step or more: #{envelope.inspect}"
  end

  # With no music volume too, a swelling note starts at its loudness, as the Advance's voice starts
  # it, and climbs from there: a lead at volume 8 and a drum at volume 6, each swelling slowly. Each
  # voice's ENVX on the frame after its note starts is its loudness, a fifteenth of 127 a step.
  def test_a_swelling_note_starts_at_its_loudness
    step = 127 / 15.0
    envelopes = { LEAD_ENVX => [], DRUM_ENVX => [] }
    run = SNES::HeadlessRun.new
    run.each_vblank { envelopes.each { |register, seen| seen << run.live_dsp_registers.getbyte(register) } }
    run.run(swelling_pair.program(console: :snes), frames: 12)

    { LEAD_ENVX => 8, DRUM_ENVX => 6 }.each do |register, volume|
      seen = envelopes.fetch(register)
      started = seen.index(&:positive?)
      assert_in_delta volume * step, seen[started + 1], step, "register #{format('$%02X', register)}: #{seen.inspect}"
    end
  end

  # An effect of square notes a frame apart over a pass of about 30 frames: each frame's key-on of its
  # voice is the interpreter's, the effect asked at the end of the pass before.
  def test_an_effect_plays_on_through_a_pass_thirty_frames_long
    turns = SlowPassGames.slow_pass_turns(:snes) * 20
    program = effect_over_a_long_pass(turns).program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 4)
    assert_operator run.frames_took(2), :>=, 25, "the pass is long"

    keyed = key_on_frames(program, frames: 120, voice: 0)
    heard = lead_note_wakes(program, run)
    late = keyed.first - heard.first
    assert_operator keyed.size, :>=, 20
    assert_equal heard.map { |wake| wake + late }.take_while { |frame| frame <= 120 }, keyed
  end

  # Notes that wobble (Reference::Player#step_wobbles) on a square and the wave voice, one whose
  # vibrato carries its swing from note to note, a note over them that holds still, a rest and a
  # held tune that stand the wobble still, and an effect that wobbles over the song and gives its
  # voice back: every [:wobble ...] entry and the pitch registers after every pass are the
  # interpreter's.
  def test_wobbling_notes_agree_with_the_interpreter
    program = wobbling_band.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 150)

    wobbles = run.audio.select { |entry| entry.first == :wobble }
    assert_operator wobbles.size, :>=, 40
    assert_equal [1, 2, 3], wobbles.map { |entry| entry[1] }.uniq.sort, "both square voices and the wave voice"
  end

  # Square notes that step their shape a frame at a time (Reference::Player#step_shapes): a part
  # whose notes step four shapes, one stepping two, a note over them of one shape, a rest, a held
  # tune that stands them still, and an effect that steps its shapes over the song and gives its
  # voice back, with a vibrato beside them: every [:duty ...] entry and the source registers after
  # every pass are the interpreter's.
  def test_notes_stepping_their_shapes_agree_with_the_interpreter
    program = shimmering_band.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 120)

    shapes = run.audio.select { |entry| entry.first == :duty }
    assert_operator shapes.size, :>=, 60
    assert_equal [1, 2], shapes.map { |entry| entry[1] }.uniq.sort, "both square voices"
  end

  # Square notes that fade out and swell in by themselves (DSPWrites.note_envelope): a part that
  # fades every note, notes of their own that hold, fade faster or swell, a second square that
  # swells, drum hits with fades of their own, and an effect whose note fades over the song and
  # gives its voice back. The log, each note's fade in its [:voice ...] entry, and the envelope
  # registers after every pass are the interpreter's.
  def test_notes_fading_and_swelling_agree_with_the_interpreter
    program = fading_band.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    run = SNES::CheckedRun.new.run(program, frames: 150)

    fades = run.audio.select { |entry| entry.first == :voice && entry[3].positive? }.filter_map { |entry| entry[5] }
    assert_includes fades.map(&:direction), :up, "a note swells"
    assert_includes fades.map(&:direction), :down, "a note fades"
  end

  # A drum hit that sets a fade of its own fades at that rate, as the Advance's noise voice does
  # (GameBoySound.noise_note): the noise voice's sustain rate (ADSR2) in bsnes is the one for the
  # fade in the hit's [:voice ...] entry, and only a hit that sets none fades at its part's decay
  # (fading_band's drum sets none, so the decay is :fast).
  def test_a_drum_hit_fades_at_its_own_fade
    program = fading_band.program(console: :snes)
    dsp = SNES::DSPWrites
    noise_adsr2 = (dsp::NOISE_VOICE << 4) + dsp::ADSR2
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.run(program, frames: 60)
    hits = interpreter.audio.select { |entry| entry.first == :voice && entry[1] == 4 && entry[3].positive? }
    expected = hits.map do |_, _, _, _, volume, fade|
      dsp::SUSTAIN_AT_TOP | (fade ? dsp.rate_to_silence(volume, fade.step) : dsp.fade_rate(volume, :fast))
    end.uniq

    heard = register_writes(program, frames: 60, register: noise_adsr2).values.uniq

    assert_operator expected.size, :>=, 3, "the hits fade at three rates"
    assert_equal expected.sort, heard.sort
  end

  # A drum hit that names its own volume fades from it, whether it names a fade of its own or takes
  # its part's decay, as the Advance's noise voice counts its fade down from the volume it starts at
  # (GameBoySound.noise_note): a part at 15 whose hits are at 3, the first naming a fast fade and the
  # second taking the part's, both fade at the one rate. Held to the interpreter's log and the DSP's
  # registers after every pass too.
  def test_a_drum_hit_at_its_own_volume_fades_from_that_volume
    program = VBlank.game("QUIET HITS", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 150
        voice :drum, plays: :noise do |v|
          v.volume 15
          v.decay :fast
          v.note :C4, :half, volume: 3, decay: :fast
          v.note :C4, :half, volume: 3
        end
      end
      play_song :tune
      game_loop {}
    end.program(console: :snes)
    dsp = SNES::DSPWrites

    SNES::CheckedRun.new.run(program, frames: 60)
    heard = register_writes(program, frames: 60, register: (dsp::NOISE_VOICE << 4) + dsp::ADSR2).values.uniq

    assert_equal [dsp::SUSTAIN_AT_TOP | dsp.fade_rate(3, :fast)], heard
  end

  # The same hits in a game that sets the music volume, which the console's own player plays: a hit's
  # fade is counted down from its own volume there too, and the log and the sound unit's registers are
  # the interpreter's after every pass.
  def test_a_drum_hit_at_its_own_volume_fades_from_that_volume_at_a_music_volume
    program = VBlank.game("QUIET HITS LEVEL", consoles: %i[gba snes]) do
      enable_sound
      music_volume 60
      song :tune do
        tempo 150
        voice :drum, plays: :noise do |v|
          v.volume 15
          v.decay :fast
          v.note :C4, :half, volume: 3, decay: :fast
          v.note :C4, :half, volume: 3
        end
      end
      play_song :tune
      game_loop {}
    end.program(console: :snes)
    dsp = SNES::DSPWrites

    SNES::CheckedRun.new.run(program, frames: 60)
    heard = register_writes(program, frames: 60, register: (dsp::NOISE_VOICE << 4) + dsp::ADSR2).values.uniq

    assert_equal [dsp::SUSTAIN_AT_TOP | dsp.fade_rate(3, :fast)], heard
  end

  # Square notes that slide their pitch (Audio::PitchSlide), which the interpreter logs nothing of
  # as they move: a lead whose notes slide down, hold, rest, zap up off the top and climb slowly, a
  # bass that holds, and an effect taking the lead's voice. The log and every register the slide
  # does not move are the interpreter's after every pass; the lead's voice is written a new pitch
  # on the frames its slides move it, as DSPWrites.slide_step works them out, many more than its
  # ten or so notes start on, and the zap goes silent.
  def test_notes_sliding_agree_with_the_interpreter
    program = sliding_band.program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    SNES::CheckedRun.new.run(program, frames: 150)

    pitches = register_writes(program, frames: 150, register: SNES::DSPWrites::PITCH_HIGH)
    assert_operator pitches.size, :>=, 30, "the lead's pitch moves on many more frames than its notes start on"
    gains = register_writes(program, frames: 150, register: SNES::DSPWrites::GAIN)
    assert_includes gains.values, 0, "the zap runs off the top and goes silent"
  end

  # A note sliding off the top silences its voice by its gain, which the log cannot see; a note that
  # fades after it is shaped by the envelope, and leaves the gain where the slide put it. The chip
  # does not hear the gain while the envelope shapes the voice (fullsnes, "ADSR1"), so the checked
  # run holds the note that fades to everything else.
  def test_a_note_fading_after_a_slide_off_the_top_agrees_with_the_interpreter
    program = VBlank.game("SLIDE THEN FADE", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 150
        voice :lead do |v|
          v.note :C6, :quarter, slide_up: :fast
          v.note :C5, :quarter, decay: :fast
        end
      end
      play_song :tune
      game_loop {}
    end.program(console: :snes)

    SNES::CheckedRun.new.run(program, frames: 60)

    gains = register_writes(program, frames: 60, register: SNES::DSPWrites::GAIN)
    assert_includes gains.values, 0, "the lead runs off the top and goes silent"
  end

  # A note wobbling through a pass of about 30 frames: it moves on the frames the interpreter's
  # wobble moves it, a wake at each blank inside the pass.
  def test_a_note_wobbles_on_through_a_pass_thirty_frames_long
    turns = SlowPassGames.slow_pass_turns(:snes) * 20
    game = VBlank.game("LONG WOBBLE", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 150
        voice(:lead) do |v|
          v.vibrato depth: 4, speed: 2
          v.note :C5, :whole
        end
      end
      play_song :tune
      work = var :work, 0
      game_loop { repeat(turns) { work += 3 } }
    end
    run = SNES::CheckedRun.new.run(game.program(console: :snes), frames: 3)

    assert_operator run.frames_took(2), :>=, 25, "the pass is long"
    assert_operator run.audio.count { |entry| entry.first == :wobble }, :>=, 20
  end

  # A game on the sound program with many effects (32 of one note), whose image takes the sound unit longer to be sent at power-on, counting frames since power-on:
  # the frames its start took are the interpreter's too (CartridgeHeadlessRun#setting_up_counted), on
  # every pass. The bound keeps such a game off the program (EffectWakeCost), so it is put there
  # for the test.
  def test_frames_since_power_on_agree_on_a_game_of_many_effects
    score = VBlank::Audio::Score
    effects = Array.new(32) { |n| [:"tone#{n}", score.new(tempo: 150, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :C5)])])] }.to_h
    game = VBlank.game("POWER ON", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      seen = var :seen, 0
      game_loop do
        seen = frames_since_power_on
        sfx.play :tone3 if seen == 12
      end
    end
    program = game.program(console: :snes)
    run = SNES::EffectWakeCost.passing_over do
      assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
      SNES::CheckedRun.new.run(program, frames: 20)
    end

    assert_operator run[:seen], :>, 20, "counted from power-on"
    assert_includes run.audio, [:sound_effect, :"sfx.tone3"]
  end

  # A game on the console's own player (its recorded part is one the sound program does not play
  # yet) asking for a song in a pass about 30 frames long: the interpreter hands the request over at
  # the blank ending the pass (Console::Description#sound_requests_wait_for_pass_end), and so must the
  # player.
  def test_a_song_asked_in_a_long_pass_on_the_console_player_is_heard_at_its_end
    skip_on_snes "the console-side sound player takes a long pass's requests at its first frame; the sound program replaces it"
    turns = SlowPassGames.slow_pass_turns(:snes) * 20
    program = console_player_long_pass(turns).program(console: :snes)
    refute SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the console's player"

    run = SNES::CheckedRun.new.run(program, frames: 7)

    assert_operator run.frames_took(3), :>=, 25, "the pass is long"
  end

  # Many asks in one pass, as the interpreter decides them (Reference::Player#request_effect): twelve
  # pings and a pong, fifteen pings, twenty asks of two effects with a third after the sixteenth, and
  # a group asked over and over, low and high, while one of it sounds and after. Every pass takes one
  # frame: the asks go to the sound unit in a command for each sixteen effects, so the blank is left
  # for the picture.
  def test_many_asks_in_a_pass_agree_with_the_interpreter
    run = SNES::CheckedRun.new.run(many_asks.program(console: :snes), frames: 60)

    assert_equal [1] * 59, (1..59).map { |pass| run.frames_took(pass) }
    started = run.audio.select { |entry| entry.first == :sound_effect }.map(&:last)
    assert_equal %i[sfx.hi sfx.lo sfx.mid sfx.ping sfx.pong], started.uniq.sort
  end

  # A cartridge's setting up can end just as a blank begins, at any moment of the few instructions between
  # the count of its frames and the wait for that blank. The first pass is one frame all the same and the
  # sound unit's first wake is its blank's, as the interpreter's (Reference::Player#blank_wake at the
  # first frame boundary). The setting up is made longer, a turn of a loop at a time, to the turn it
  # spans one frame more, and each turn about it is played.
  def test_a_first_pass_ending_as_a_blank_begins_is_one_frame
    set_up_frames = ->(turns) { SettingUpRun.new.run(long_set_up_game(turns), frames: 2).set_up_frames }
    one = set_up_frames.call(0)
    turns = (0..4_000).bsearch { |count| set_up_frames.call(count) > one }
    ((turns - 4)..(turns + 2)).each do |count|
      run = SNES::CheckedRun.new.run(long_set_up_game(count), frames: 4)

      assert_equal 1, run.frames_took(1), "#{count} turns"
    end
  end

  # How many frames a cartridge's setting up took.
  class SettingUpRun < SNES::HeadlessRun
    def set_up_frames = setting_up_counted
  end

  # A song that plays once goes quiet at its end, and stays quiet while the game names it
  # (Reference::Player#advance_song_frame, #switch_to_wanted_song): its last note held past the end, a
  # note fading out, held across where its end was, started again after a stop, switched to another
  # song after its end and before it, and named again. Plain, at a music volume, and beside a sound
  # effect, each held to the interpreter's log and the DSP's registers after every pass.
  def test_a_song_that_plays_once_agrees_with_the_interpreter
    [{}, { levels: true }, { effect: true }, { from_list: true }].each do |settings|
      program = once_game(**settings).program(console: :snes)
      assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "#{settings}: on the sound program"
      run = SNES::CheckedRun.new.run(program, frames: 230)

      # Its three ends, and the three switches from a song playing; the stop and switch after an end silence nothing.
      assert_equal 6, run.audio.count { |entry| entry.first == :stop_music }, "#{settings}: its ends and switches"
      once = settings[:from_list] ? :"music.0" : :"music.once"
      assert_operator run.audio.count { |entry| entry.first == :note && entry[1] == once }, :>=, 16, settings.to_s
    end
  end

  # The song playing at each frame, read off the cartridge as the game waits (HeadlessRun's
  # program_song_taken_up), is the interpreter's: none from the frame after a song's end while the game
  # names it, and the song again once a stop or another song forgets the end.
  def test_the_song_playing_after_an_end_agrees_with_the_interpreter
    program = once_game(from_list: true).program(console: :snes)
    playing = [Reference.new, SNES::HeadlessRun.new].map do |player|
      seen = []
      player.each_vblank { seen << player.music_playing }
      player.run(program, frames: 230)
      seen
    end

    assert_equal playing.first, playing.last
    assert_includes playing.last.each_cons(2).to_a, [:"music.0", nil], "a song's end"
  end

  # A stop and the same song named again in the pass that ends as the song ends: the stop forgets the
  # end, so the song starts over rather than going quiet (Reference::Player#switch_to_wanted_song), on
  # square voices, every voice, and beside a recorded part, held to the interpreter's log, DSP
  # registers and recordings after every pass.
  def test_a_song_stopped_and_named_again_as_it_ends_starts_over
    [[nil], [nil, nil, :sine, :noise], [nil, :organ]].each do |kinds|
      program = restart_at_end_game(kinds).program(console: :snes)
      assert SNES::Lowering::Sound.sound_program?(program), "#{kinds}: on the sound program"
      run = SNES::CheckedRun.new.run(program, frames: 190)

      assert_operator run.audio.count { |entry| entry.first == :note && entry[1] == :"music.second" }, :>=, 100, kinds.to_s
    end
  end

  # A song that plays once keeps the one it ended in the last byte the groups of sound effects have
  # (SoundProgram::SONG_ENDED): a game with no such song has room for every group, one with it for a
  # group fewer.
  def test_a_song_that_plays_once_takes_one_group_s_room
    build = VBlank::IR::Build
    program = SNES::Runtime::SoundProgram
    plan = lambda do |groups, plays_once|
      effects = (0...groups).map { |n| build.song(:"e#{n}", events: [[0, 440]], total_frames: 4, group: :"g#{n}") }
      tune = build.song(:tune, events: [[0, 330]], total_frames: 4, plays_once: plays_once)
      SNES::EffectPlan.new([tune, *effects], [build.sound_effect_list(:sfx, effects.map(&:name))]).fits?
    end

    assert plan.call(program::MOST_GROUPS, false)
    refute plan.call(program::MOST_GROUPS + 1, false)
    refute plan.call(program::MOST_GROUPS, true)
    assert plan.call(program::MOST_GROUPS - 1, true)
  end

  # A song picked from a list plays on the sound program where the list's songs are numbered one after
  # another, as `songs` declares them; a list of songs declared apart keeps the console's player.
  def test_a_list_of_songs_declared_apart_keeps_the_console_player
    build = VBlank::IR::Build
    program = lambda do |members|
      build.program(build.enable_sound, *%i[a b c].map { |name| build.song(name, events: [[0, 440]], total_frames: 4) },
                    build.song_list(:picked, members), build.loop_(build.play_from_list(:picked, which: build.int(1)), build.wait_vblank))
    end

    assert SNES::Lowering::Sound.sound_program?(program.call(%i[b c]))
    refute SNES::Lowering::Sound.sound_program?(program.call(%i[a c]))
  end

  # The square voices are let go at the song's end, and none is keyed again while the game names it.
  def test_a_song_that_plays_once_is_quiet_after_its_end
    run = SNES::CheckedRun.new.run(once_game.program(console: :snes), frames: 55)
    dsp = run.dsp_registers

    assert_equal [0, 0], [dsp.getbyte(LEAD_ENVX), dsp.getbyte(LEAD_ENVX + 0x10)]
  end

  # Square, wave and noise parts panned, by the part and by the note, in songs and effects: each note
  # plays from the nearest of the left, the right and both (Audio::Pan.side_of), its far side's volume
  # nought, as the interpreter logs it (IR::Tunes.note_side) and DSPWrites writes it. Held to the
  # interpreter's log and the DSP's registers after every pass, swelling notes and drum hits among them.
  def test_panned_square_wave_and_noise_parts_agree_with_the_interpreter
    program = panned_band.program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    sides = run.audio.select { |entry| entry.first == :voice }.map { |entry| [entry[1], entry[8]] }.uniq
    [[1, :left], [1, :right], [1, nil], [2, :right], [3, :right], [3, :left], [4, :left], [4, :right]].each do |side|
      assert_includes sides, side, "channel #{side.first} from #{side.last || 'both'}"
    end
    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 8
  end

  # A side is read by its note's row, and a row past 255 is on the side table's second page
  # (Runtime::SoundProgram.emit_side_read): a square and a wave part walking 49 keys, each key from
  # the left, the right and both by turns, are 294 rows. Held to the interpreter's log and the DSP's
  # registers after every pass, the notes past the 256th row among them.
  def test_panned_notes_on_rows_past_255_agree_with_the_interpreter
    keys = VBlank::Audio::Music::NOTE_FREQUENCIES.keys.first(49)
    sides = %i[left right center]
    program = VBlank.game("MANY ROWS", consoles: %i[gba snes]) do
      enable_sound
      song :walk do
        tempo 900 # a sixteenth of a frame
        [nil, :sine].each do |plays|
          voice(:"walk_#{plays || :square}", plays: plays) do |v|
            sides.each { |side| keys.each { |key| v.note(key, :sixteenth, pan: side) } }
          end
        end
      end
      play_song :walk
      game_loop {}
    end.program(console: :snes)

    built = SNES.new.build(program).built
    assert built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    waves = built.sound_voicing.waves
    assert_operator SNES::CompactSongs.of(program, waves: waves).rows.size, :>, 256
    run = SNES::CheckedRun.new.run(program, frames: 300)

    assert_operator run.audio.count { |entry| entry.first == :voice && entry[8] }, :>=, 400
  end

  # Wave and noise notes at volumes of their own, in songs and effects: a wave note's waveform at its
  # own loudness, a drum hit's volume and fade worked out from its own volume (DSPWrites.noise), and
  # the note's [:voice ...] entry naming it, while the voice's own entry names its part's
  # (Reference::Player#log_wave_or_noise). Held to the interpreter's log and the DSP's registers.
  def test_wave_and_noise_notes_at_their_own_volumes_agree_with_the_interpreter
    program = own_volumes_band.program(console: :snes)
    run = SNES::CheckedRun.new.run(program, frames: 120)

    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    volumes = run.audio.select { |entry| entry.first == :voice && entry[3].positive? }.map { |entry| [entry[1], entry[4]] }.uniq
    [[3, 4], [3, 15], [3, 10], [3, 11], [4, 3], [4, 9], [4, 12], [4, 6]].each do |said|
      assert_includes volumes, said, "channel #{said.first} at #{said.last}"
    end
  end

  # A game that sets the music volume plays a note's pan and a wave or noise note's own volume on the
  # console's player, as the sound program does not hold them at a level yet.
  def test_pans_and_wave_volumes_at_a_music_volume_keep_the_console_player
    [panned_band(levels: true), own_volumes_band(levels: true)].each do |game|
      refute SNES::Lowering::Sound.sound_program?(game.program(console: :snes)), game.title
    end
  end

  private

  # #test_panned_square_wave_and_noise_parts_agree_with_the_interpreter's game: a lead panned left
  # whose notes move right, back to both and to shades of either; a bass in a shade of the right that
  # swells; a wave pad on the right with a note on the left; and a drum on the left with hits on the
  # right that swell or fade. Then a song of rattles on the right, and two effects, a square and a
  # drum, panned against the song's parts and asked every 17 and 23 passes. With +levels+ the music
  # volume is 70.
  def panned_band(levels: false)
    score = VBlank::Audio::Score
    zap = score.new(tempo: 150, priority: 10, parts: [score::Part.new(pan: :right, notes: [score::Note.new(at: 0, key: :B5, length: 3),
                                                                                         score::Note.new(at: 4, key: :G5, length: 3, pan: :left)])])
    boom = score.new(tempo: 150, priority: 10, parts: [score::Part.new(plays: :noise, pan: :right, notes: [score::Note.new(at: 0, key: :C3, length: 6)])])
    VBlank.game("PANNED", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 450 # an eighth of four frames
        voice :lead do |v|
          v.pan :left
          sides = [nil, :right, :center, -0.9, 0.95, nil, 0.3, :right]
          sides.each_with_index { |side, i| v.note(i.even? ? :C5 : :E5, :eighth, **(side.nil? ? {} : { pan: side })) }
        end
        voice :bass do |v|
          v.duty :quarter
          v.volume 8
          v.pan 0.8
          v.note :A3, :half, swell: :fast
          v.note :E3, :half
        end
        voice :pad, plays: :sine do |v|
          v.volume 10
          v.pan :right
          v.note :A3, :quarter
          v.note :C4, :quarter, pan: :left
          v.note :E3, :half
        end
        voice :drum, plays: :noise do |v|
          v.decay :medium
          v.pan(-0.7)
          v.note :C2, :eighth
          v.note :A5, :eighth, pan: :right, swell: :fast
          v.note :C6, :eighth, decay: :fast
          v.note :C4, :eighth, pan: :right
        end
      end
      song :rattle do
        tempo 450
        voice :hat, plays: :noise do |v|
          v.metallic true
          v.pan :right
          4.times { |i| v.note(i.even? ? :C6 : :C4, :eighth) }
        end
      end
      sfx = sound_effects :sfx, { zap: zap, boom: boom }
      music_volume 70 if levels
      n = 0
      game_loop do
        n += 1
        if n < 70 || n >= 95
          play_song :band
        else
          play_song :rattle
        end
        sfx.play :zap if n % 17 == 3
        sfx.play :boom if n % 23 == 7
      end
    end
  end

  # #test_wave_and_noise_notes_at_their_own_volumes_agree_with_the_interpreter's game: a wave pad at
  # volume 10 whose notes are at 4, 15, its own and 11, whose waveform is its own's, beside a drum at
  # 12 whose hits are at 3 and 9, one fading fast; and an effect of a wave note at 7 and a drum hit at
  # 6, asked every 19 passes. With +levels+ the music volume is 70.
  def own_volumes_band(levels: false)
    score = VBlank::Audio::Score
    thud = score.new(tempo: 150, priority: 10, parts: [score::Part.new(plays: :sine, volume: 12, notes: [score::Note.new(at: 0, key: :E4, length: 5, volume: 7)]),
                                                       score::Part.new(plays: :noise, notes: [score::Note.new(at: 2, key: :C3, length: 6, volume: 6)])])
    VBlank.game("OWN VOLUMES", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 450
        voice(:lead) { |v| 8.times { |i| v.note(i.even? ? :C5 : :E5, :eighth) } }
        voice :pad, plays: :sine do |v|
          v.volume 10
          v.note :A3, :quarter, volume: 4
          v.note :C4, :quarter, volume: 15
          v.note :E3, :quarter
          v.note :G3, :quarter, volume: 11
        end
        voice :drum, plays: :noise do |v|
          v.volume 12
          v.decay :medium
          v.note :C2, :eighth, volume: 3
          v.note :A5, :eighth
          v.note :C6, :eighth, volume: 9, decay: :fast
          v.note :C4, :eighth, volume: 9
        end
      end
      sfx = sound_effects :sfx, { thud: thud }
      music_volume 70 if levels
      play_song :band
      n = 0
      game_loop do
        n += 1
        sfx.play :thud if n % 19 == 4
      end
    end
  end

  # #test_a_song_stopped_and_named_again_as_it_ends_starts_over's game: two songs of +kinds+ parts (nil a
  # square, :organ a recorded one), forty frames of a note a frame, each playing once. :first is named
  # from pass 1, :second from pass 60, which ends as pass 100 and pass 140 end, the passes that stop it
  # and name it again.
  def restart_at_end_game(kinds)
    note = ->(key, at) { VBlank::Audio::Score::Note.new(at: at, key: key, length: 1) }
    part = ->(plays, keys) { VBlank::Audio::Score::Part.new(plays: plays, notes: (0...40).map { |at| note.call(keys[at % 2], at) }) }
    first, second = [%i[C5 E5], %i[D5 F5]].map { |keys| VBlank::Audio::Score.new(tempo: 150, length: 40, plays_once: true, parts: kinds.map { |plays| part.call(plays, keys) }) }
    VBlank.game("RESTART AT END", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0 if kinds.include?(:organ)
      songs :music, { first: first, second: second }
      n = 0
      game_loop do
        n += 1
        if n < 60
          play_song :"music.first"
        else
          stop_music if n == 100 || n == 140
          play_song :"music.second"
        end
      end
    end
  end

  # #test_a_song_that_plays_once_agrees_with_the_interpreter's game: :once plays once, 30 frames, its
  # lead's last note held past its end and its second part fading; :tune comes round. The game names
  # :once from the first pass, so it ends and stays quiet; stops it and names it again at 60, holds it
  # from 70 to 100, across where it would have ended; names :tune at 130, :once at 150 (from its start),
  # :tune at 165 (before :once ends) and :once at 170. With +levels+ the music volume is 60, and with
  # +effect+ a two-note effect is asked every 23 passes. With +from_list+ each is picked from the list by
  # a number the game keeps, and at 120 by a number past the list's end, which changes nothing.
  def once_game(levels: false, effect: false, from_list: false)
    score = VBlank::Audio::Score
    note = ->(key, at, length, **said) { score::Note.new(at: at, key: key, length: length, **said) }
    once = score.new(tempo: 150, length: 30, plays_once: true,
                     parts: [score::Part.new(notes: [note.call(:C5, 0, 6), note.call(:E5, 10, 40)]),
                             score::Part.new(duty: :quarter, volume: 9, decay: :fast, notes: [note.call(:G4, 0, 12), note.call(:A4, 16, 8)])])
    tune = score.new(tempo: 150, length: 12, parts: [score::Part.new(notes: [note.call(:D5, 0, 4), note.call(:F5, 6, 4)])])
    ping = score.new(tempo: 150, priority: 10, parts: [score::Part.new(notes: [note.call(:B5, 0, 3), note.call(:G5, 4, 3)])])
    VBlank.game("ONCE", consoles: %i[gba snes]) do
      enable_sound
      music = songs :music, from_list ? [once, tune] : { once: once, tune: tune }
      sfx = sound_effects :sfx, { ping: ping } if effect
      music_volume 60 if levels
      past_end = from_list ? 5 : 0
      n = 0
      pick = 0
      game_loop do
        n += 1
        stop_music if n == 60
        hold_music if n == 70
        release_music if n == 100
        if n < 130 || (n >= 150 && n < 165) || n >= 170
          pick = n == 120 ? past_end : 0
        else
          pick = 1
        end
        if from_list
          music.play pick
        elsif pick.zero?
          play_song :"music.once"
        else
          play_song :"music.tune"
        end
        sfx.play :ping if effect && n % 23 == 5
      end
    end
  end

  # #test_notes_stepping_their_shapes_agree_with_the_interpreter's game: a lead stepping four shapes
  # with a note of one shape and a rest among them, a bass stepping two that wobbles too, the tune
  # held from pass 50 to 60, and :shimmer, an effect stepping its shapes, asked on passes 20 and 52.
  def shimmering_band
    score = VBlank::Audio::Score
    shimmer = score.new(tempo: 150, parts: [score::Part.new(duty: %i[eighth half],
                                                           notes: [score::Note.new(at: 0, key: :A5), score::Note.new(at: 9, key: :E5)])],
                        length: 20)
    VBlank.game("SHAPES", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice :lead do |v|
          v.duty %i[eighth quarter half three_quarter]
          v.note :C5, :eighth
          v.note :E5, :eighth, duty: :half
          v.rest :eighth
          v.note :G5, :eighth, duty: %i[quarter quarter half half]
          v.note :C6, :half
        end
        voice :bass do |v|
          v.duty %i[quarter half]
          v.vibrato depth: 2, speed: 3, after: 4
          v.note :A3, :half
          v.note :E3, :half
        end
      end
      sfx = sound_effects :sfx, { shimmer: shimmer }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band
        sfx.play :shimmer if pass == 20 || pass == 52
        hold_music if pass == 50
        release_music if pass == 60
      end
    end
  end

  # #test_notes_fading_and_swelling_agree_with_the_interpreter's game: a lead fading every note
  # with notes that hold, fade fast and swell among them and a rest, a bass that swells, a drum
  # whose hits fade by their own, and :pluck, an effect whose note fades, asked on passes 20 and 70.
  def fading_band
    score = VBlank::Audio::Score
    pluck = score.new(tempo: 150, parts: [score::Part.new(decay: :fast, notes: [score::Note.new(at: 0, key: :A5)])], length: 20)
    VBlank.game("FADES", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice :lead do |v|
          v.decay :slow
          v.note :C5, :eighth
          v.note :E5, :eighth, decay: :none
          v.rest :eighth
          v.note :G5, :eighth, decay: :fast, volume: 9
          v.note :C6, :quarter, swell: :medium
          v.note :G5, :quarter
        end
        voice :bass do |v|
          v.swell :slow
          v.volume 10
          v.note :A3, :half
          v.note :E3, :half, swell: 2
        end
        voice :drum, plays: :noise do |v|
          v.note :C2, :quarter
          v.note :A5, :quarter, decay: :slow
          v.note :C6, :half, decay: 2
        end
      end
      sfx = sound_effects :sfx, { pluck: pluck }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band
        sfx.play :pluck if pass == 20 || pass == 70
      end
    end
  end

  # #test_notes_sliding_agree_with_the_interpreter's game: a lead sliding down slowly, a note that
  # holds, a rest, a zap up that runs off the top and a slow climb, a bass that holds, and :dive,
  # an effect on the lead's voice, asked on pass 70.
  def sliding_band
    score = VBlank::Audio::Score
    dive = score.new(tempo: 150, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :A5, slide_down: :fast)])], length: 20)
    VBlank.game("SLIDES", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice :lead do |v|
          v.slide_down :slow
          v.note :C5, :quarter
          v.note :E5, :eighth, slide_down: :none
          v.rest :eighth
          v.note :G5, :eighth, slide_up: :fast
          v.note :C5, :quarter, slide_up: :slow
          v.note :G4, :eighth, slide_down: :medium
        end
        voice :bass do |v|
          v.note :A3, :half
          v.note :E3, :half
        end
      end
      sfx = sound_effects :sfx, { dive: dive }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band
        sfx.play :dive if pass == 70
      end
    end
  end

  # #test_wobbling_notes_agree_with_the_interpreter's game: a lead whose vibrato carries, a bass
  # whose notes wobble after a wait with one note held still and a rest, a wave part that wobbles,
  # the tune held from pass 60 to 75, and :warble, an effect that wobbles, asked on passes 30, 62 and 100.
  def wobbling_band
    score = VBlank::Audio::Score
    warble = score.new(tempo: 150, parts: [score::Part.new(vibrato: { depth: 5, speed: 3 },
                                                           notes: [score::Note.new(at: 0, key: :A5), score::Note.new(at: 16, key: :E5)])],
                       length: 30)
    VBlank.game("WOBBLES", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice :lead do |v|
          v.vibrato depth: 2, speed: 4, carries: true
          6.times { v.note :C5, :sixteenth }
          v.note :E5, :quarter
        end
        voice :bass do |v|
          v.vibrato depth: :medium, speed: :fast, after: 6
          v.note :A3, :quarter
          v.note :E3, :eighth, vibrato: :none
          v.rest :eighth
          v.note :C3, :half
        end
        voice :pad, plays: :sine do |v|
          v.volume 12
          v.vibrato depth: 3, speed: 2, after: 2
          v.note :E4, :half
          v.note :G4, :half
        end
      end
      sfx = sound_effects :sfx, { warble: warble }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band
        sfx.play :warble if pass == 30 || pass == 62 || pass == 100
        hold_music if pass == 60
        release_music if pass == 75
      end
    end
  end

  # A song with a recorded part, another song asked for on the third pass, and every pass a busy
  # loop of +turns+ turns.
  def console_player_long_pass(turns)
    VBlank.game("LONG PASS", consoles: %i[gba snes]) do
      enable_sound
      instrument :piano, pcm: [60, -60] * 200, rate: 8000, note: :C4, holds_from: 100
      song :tune do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
        voice(:pad, plays: :piano) { note :A3, :half }
      end
      song :other do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :G4 : :B4, :sixteenth) } }
      end
      play_song :tune
      work = var :work, 0
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :other if pass == 3
        repeat(turns) { work += 3 }
      end
    end
  end

  # A song of one square part, and five effects: :ping and :pong of no group, and :lo, :mid and :hi
  # of one group, in that order of priority, :hi lasting 24 frames. #test_many_asks_in_a_pass_agree_with_the_interpreter
  # says what each pass asks.
  def many_asks
    score = VBlank::Audio::Score
    one = ->(key, **settings) { score.new(tempo: 150, **settings, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: key)])]) }
    effects = { ping: one.call(:G5), pong: one.call(:C4), lo: one.call(:D5, group: :ui, priority: 1),
                mid: one.call(:F5, group: :ui, priority: 2), hi: one.call(:A5, group: :ui, priority: 3, length: 24) }
    VBlank.game("ASKS", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
      end
      sfx = sound_effects :sfx, effects
      play_song :tune
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :lo if pass == 2 # nothing of its group pending
        if pass == 3
          repeat(12) { sfx.play :ping }
          sfx.play :pong
        end
        repeat(15) { sfx.play :ping } if pass == 6
        if pass == 9
          repeat(8) do
            sfx.play :ping
            sfx.play :lo
          end
          sfx.play :pong
          sfx.play :hi
          sfx.play :lo # refused: :hi of its group is higher
          sfx.play :hi
        end
        if pass == 12 # :hi sounds: :lo and :mid refused, :hi again starts again
          sfx.play :lo
          sfx.play :mid
          sfx.play :hi
          sfx.play :lo
        end
        if pass == 15
          sfx.play :mid
          sfx.play :mid
        end
        if pass == 45 # :hi is over: a chain of :lo, :lo and :mid
          sfx.play :lo
          sfx.play :lo
          sfx.play :mid
          sfx.play :lo
        end
      end
    end
  end

  # A song of a wave and a noise part, an effect of 24 square notes (C5 and E5, LEAD_FREQUENCIES) a
  # frame apart asked on the first pass, and every pass a busy loop of +turns+ turns.
  def effect_over_a_long_pass(turns)
    score = VBlank::Audio::Score
    ping = score.new(tempo: 150, parts: [score::Part.new(notes: Array.new(24) { |i| score::Note.new(at: i * 2, key: i.even? ? :C5 : :E5) })])
    VBlank.game("LONG PASS", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 900
        voice(:pad, plays: :wave) { 15.times { note :A3, :quarter } }
        voice(:drum, plays: :noise) { 15.times { note :C2, :eighth; rest :eighth } }
      end
      sfx = sound_effects :sfx, { ping: ping }
      play_song :tune
      work = var :work, 0
      pass = var :pass, 0
      game_loop do
        pass += 1
        sfx.play :ping if pass == 1
        repeat(turns) { work += 3 }
      end
    end
  end

  # The band of #band without its rattles, and four effects asked over it: :blip and :chime of one
  # group, :chime the higher, each a square note or two (and :chime a wave note too); :zap, of no
  # group and the lowest rank, on the first square voice; and :boom, a drum hit on the noise voice.
  # With +levels+ the music volume moves under them.
  def effects_band(levels: false)
    score = VBlank::Audio::Score
    piece = score::Part
    tone = score::Note
    effects = {
      blip: score.new(tempo: 150, group: :ui, priority: 1,
                      parts: [piece.new(volume: 9, notes: [tone.new(at: 0, key: :G5), tone.new(at: 6, key: :B5), tone.new(at: 12)])]),
      chime: score.new(tempo: 150, group: :ui, priority: 3,
                       parts: [piece.new(notes: [tone.new(at: 0, key: :C6), tone.new(at: 8, key: :A5, volume: 7)]),
                               piece.new(plays: :sine, volume: 15, notes: [tone.new(at: 0, key: :G4), tone.new(at: 10)])],
                       length: 16),
      zap: score.new(tempo: 150, parts: [piece.new(duty: :quarter, notes: [tone.new(at: 0, key: :A5), tone.new(at: 3, key: :F5),
                                                                          tone.new(at: 6, key: :D5)])]),
      boom: score.new(tempo: 150, priority: 2, parts: [piece.new(plays: :noise, volume: 14, notes: [tone.new(at: 0, key: :C3),
                                                                                                    tone.new(at: 5, key: :C2)])])
    }
    VBlank.game("EFFECTS", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 450
        voice(:lead) { 8.times { |i| i == 5 ? rest(:eighth) : note(i.even? ? :C5 : :E5, :eighth) } }
        voice(:pad, plays: :sine) do
          volume 10
          note :A3, :quarter
          rest :quarter
          note :E3, :half
        end
        voice(:drum, plays: :noise) do
          decay :medium
          note :C2, :eighth
          rest :eighth
          note :A5, :eighth
          note :C6, :eighth
        end
      end
      sfx = sound_effects :sfx, effects
      n = 0
      game_loop do
        n += 1
        play_song :band
        sfx.play :blip if n == 10 || n == 50 || (n >= 70 && n <= 80)
        sfx.play :chime if n == 14 || n == 60 || n == 61
        sfx.play :blip if n == 16 # refused: :chime of its group outranks it
        sfx.play :zap if n == 18 || n == 50
        sfx.play :boom if n == 30 || n == 95
        sfx.play :zap if n == 100
        sfx.play :chime if n == 100
        if levels
          music_volume 60 if n == 20
          fade_music_out frames: 15 if n == 40
          music_volume 80 if n == 65
          fade_music_in frames: 10 if n == 90
        end
      end
    end
  end

  # The game of a request inside a long pass (#long_pass_requests), built on the sound program and
  # played through SNES::CheckedRun, its third pass long.
  def assert_long_pass_agrees(asked)
    turns = SlowPassGames.slow_pass_turns(:snes) * 20
    program = long_pass_requests(turns, asked).program(console: :snes)
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)

    run = SNES::CheckedRun.new.run(program, frames: 7)

    assert_operator run.frames_took(3), :>=, 25, "the pass is long"
    assert_operator run.dsp_reads.size, :>=, 7, "the registers held to the log at every pass's end"
  end

  # A song of a square and a wave part, and every pass a busy loop of +turns+ turns. The third pass
  # sets the music volume, starts another song or holds the music, as +asked+ says, and the fifth
  # sets the volume again or lets go.
  def long_pass_requests(turns, asked)
    VBlank.game("LONG PASS", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :C5 : :E5, :sixteenth) } }
        voice(:pad, plays: :sine) do
          volume 12
          note :A3, :half
        end
      end
      song :other do
        tempo 900
        voice(:lead) { 8.times { |i| note(i.even? ? :G4 : :B4, :sixteenth) } }
      end
      score = VBlank::Audio::Score
      ping = score.new(tempo: 150, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :G5), score::Note.new(at: 9, key: :D5)])])
      sfx = sound_effects :sfx, { ping: ping } if asked == :effect
      play_song :tune
      work = var :work, 0
      pass = var :pass, 0
      game_loop do
        pass += 1
        if asked == :effect
          sfx.play :ping if pass == 3
        elsif asked == :level
          music_volume 20 if pass == 3
          music_volume 90 if pass == 5
        elsif asked == :song
          play_song :other if pass == 3
        elsif asked == :hold
          hold_music if pass == 3
          release_music if pass == 5
        end
        repeat(turns) { work += 3 }
      end
    end
  end

  # The last value the cartridge of +program+ wrote to DSP register +register+ on each frame it
  # wrote one, by the frame, from 1, over +frames+ frames.
  def register_writes(program, frames:, register:)
    rom = SNES.new.build(program, title: "LONG PASS")
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      (1..frames).each_with_object({}) do |frame, found|
        last = probe.step.sound_writes.reverse.find { |write| write.chip == :dsp && write.address == register }
        found[frame] = last.value if last
      end
    end
  end

  # The lead's loudness (channel 1) the interpreter logged at each wake, the last of each, as for
  # #lead_note_wakes.
  def lead_loudness_wakes(program, run, passes:)
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.frames_each_pass { |pass| run.frames_took(pass) }
    interpreter.run(program, frames: passes)
    interpreter.timed_audio.select { |timed| timed.entry.first == :loudness && timed.entry[1] == 1 }
               .to_h { |timed| [timed.wake.number, timed.entry[2]] }
  end

  # A lead and a bass on the two square voices, each one note held through the run, and the music
  # volume set on passes 2, 6 and 11.
  def held_pair
    VBlank.game("PAIR", consoles: %i[gba snes]) do
      enable_sound
      song :pair do
        tempo 60
        voice(:lead) { note :C5, :whole }
        voice(:bass) do
          volume 10
          note :A3, :whole
        end
      end
      n = 0
      game_loop do
        n += 1
        play_song :pair
        music_volume 100 if n == 2
        music_volume 60 if n == 6
        music_volume 30 if n == 11
      end
    end
  end

  # The band under the music volume: set by hand at pass 10, faded out from 25, held at 45, set
  # again while held at 50 and let go at 55, faded in from 60, and set by hand at 100.
  def faded_band
    VBlank.game("FADED", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 450
        voice(:lead) { 8.times { |i| i == 5 ? rest(:eighth) : note(i.even? ? :C5 : :E5, :eighth) } }
        voice(:pad, plays: :sine) do
          volume 12
          note :A3, :quarter
          rest :quarter
          note :E3, :half
        end
        voice(:drum, plays: :noise) do
          note :C2, :eighth
          rest :eighth
          note :A5, :eighth
          note :C6, :eighth
        end
      end
      n = 0
      game_loop do
        n += 1
        play_song :band
        music_volume 60 if n == 10
        fade_music_out frames: 15 if n == 25
        hold_music if n == 45
        music_volume 40 if n == 50
        release_music if n == 55
        fade_music_in frames: 20 if n == 60
        music_volume 30 if n == 100
      end
    end
  end

  # #test_effects_that_fade_and_slide_under_the_music_volume_agree_with_the_interpreter's game: a
  # lead and a bass that hold their notes, the music volume set on pass 10, and two effects on the
  # lead's voice, :pluck, whose note fades, asked on pass 20, and :dive, whose note slides, on pass 50.
  def leveled_effects_band
    score = VBlank::Audio::Score
    pluck = score.new(tempo: 150, parts: [score::Part.new(decay: :fast, notes: [score::Note.new(at: 0, key: :A5)])], length: 20)
    dive = score.new(tempo: 150, parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :A5, slide_down: :fast)])], length: 20)
    VBlank.game("LEVELED", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice(:lead) do |v|
          v.note :C5, :quarter
          v.note :E5, :quarter
        end
        voice(:bass) { |v| v.note :A3, :half }
      end
      sfx = sound_effects :sfx, { pluck: pluck, dive: dive }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band
        music_volume 50 if pass == 10
        sfx.play :pluck if pass == 20
        sfx.play :dive if pass == 50
      end
    end
  end

  # #test_notes_changing_by_themselves_under_the_music_volume_agree_with_the_interpreter's game: a
  # lead of long notes swelling slowly, one swelling and sliding; a bass fading, sliding and holding
  # by turns; a drum whose hits swell; the music volume at 50 from pass 5, faded out from pass 50 and
  # in from 70, held from 150 to 170 and set to 30 while held, on pass 160; and :pluck, an effect on
  # the lead's voice, asked on pass 200.
  def swelling_under_level_band
    score = VBlank::Audio::Score
    pluck = score.new(tempo: 150, parts: [score::Part.new(decay: :fast, notes: [score::Note.new(at: 0, key: :A5)])], length: 20)
    VBlank.game("SWELLED", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice :lead do |v|
          v.swell :slow
          v.volume 2
          v.note :C5, :whole
          v.note :E5, :half, slide_up: :slow
          v.note :G5, :whole
        end
        voice :bass do |v|
          v.note :A3, :quarter, decay: :fast
          v.note :E3, :quarter, slide_down: :slow
          v.note :C3, :half
          v.note :G3, :half, decay: :slow
        end
        voice :drum, plays: :noise do |v|
          v.volume 4
          v.note :C2, :half, swell: :fast
          v.note :A5, :half
        end
      end
      sfx = sound_effects :sfx, { pluck: pluck }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band
        music_volume 50 if pass == 5
        fade_music_out frames: 10 if pass == 50
        fade_music_in frames: 20 if pass == 70
        hold_music if pass == 150
        music_volume 30 if pass == 160
        release_music if pass == 170
        sfx.play :pluck if pass == 200
      end
    end
  end

  # #test_a_swelling_note_starts_at_its_loudness's game: no music volume.
  def swelling_pair
    VBlank.game("SWELL PAIR", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice :lead do |v|
          v.swell :slow
          v.volume 8
          v.note :C5, :whole
        end
        voice :drum, plays: :noise do |v|
          v.swell :slow
          v.volume 6
          v.note :C2, :whole
        end
      end
      play_song :band
      game_loop {}
    end
  end

  # #test_a_swell_held_under_the_music_volume_starts_at_its_loudness_and_never_jumps's game.
  def held_swell_game
    VBlank.game("HELD SWELL", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 150
        voice :lead do |v|
          v.swell :slow
          v.volume 8
          v.note :C5, :whole
          v.note :E5, :whole
        end
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :band
        music_volume 100 if pass == 1
        music_volume 75 if pass == 40
      end
    end
  end

  # The frames, from 1, on which +program+'s cartridge keyed voice +voice+ on, over +frames+ frames.
  def key_on_frames(program, frames:, voice:)
    rom = SNES.new.build(program, title: "LONG PASS")
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      (1..frames).select do
        probe.step.sound_writes.any? do |write|
          write.chip == :dsp && write.address == KEY_ON && write.value.anybits?(1 << voice)
        end
      end
    end
  end

  # The frames on which the interpreter, told each pass's length as +run+'s cartridge took it, played
  # the lead's notes (C5 and E5, which no other part of song_over_a_long_pass plays).
  def lead_note_wakes(program, run, passes: 4)
    interpreter = VBlank::IR::Backends::Reference.new
    interpreter.frames_each_pass { |pass| run.frames_took(pass) }
    interpreter.run(program, frames: passes)
    interpreter.timed_audio.select { |timed| timed.entry.first == :note && LEAD_FREQUENCIES.include?(timed.entry[2]) }
               .map { |timed| timed.wake.number }
  end

  # +holds_across+ adds the passes from 60 on of test_a_hold_is_let_go_by_a_change_of_song_and_by_a_stop.
  def band(holds_across: false)
    VBlank.game("BAND", consoles: %i[gba snes]) do
      enable_sound
      song :band do
        tempo 450 # an eighth of four frames
        voice(:lead) { 8.times { |i| i == 5 ? rest(:eighth) : note(i.even? ? :C5 : :E5, :eighth) } }
        voice(:pad, plays: :sine) do
          volume 10
          note :A3, :quarter
          rest :quarter
          note :E3, :half
        end
        voice(:drum, plays: :noise) do
          decay :medium
          note :C2, :eighth
          rest :eighth
          note :A5, :eighth
          note :C6, :eighth
        end
      end
      song :rattle do
        tempo 450
        voice(:hat, plays: :noise) do
          metallic true
          4.times { |i| note(i.even? ? :C6 : :C4, :eighth) }
        end
      end
      n = 0
      last_rattle = holds_across ? 74 : 1_000_000
      game_loop do
        n += 1
        if n < 60
          play_song :band
        elsif n <= last_rattle
          play_song :rattle
        elsif n < 88 || n >= 92
          play_song :band
        end
        hold_music if n == 30
        release_music if n == 45
        if holds_across
          hold_music if n == 70
          hold_music if n == 85
          stop_music if n == 88
        end
      end
    end
  end

  # A song with a note every second frame on its lead, beside a wave and a noise part, and a pass of
  # +turns+ turns of a busy loop. With +levels+ a pass of a frame setting a music volume comes before
  # each long pass, so the level is sent where the pass that set it ends however the interpreter
  # stamps a long pass's requests (Console::Description#sound_requests_wait_for_pass_end).
  def song_over_a_long_pass(turns, levels: false)
    VBlank.game("LONG PASS", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 900 # an eighth of two frames
        voice(:lead) { 30.times { |i| note(i.even? ? :C5 : :E5, :eighth) } }
        voice(:pad, plays: :wave) { 15.times { note :A3, :quarter } }
        voice(:drum, plays: :noise) { 15.times { note :C2, :eighth; rest :eighth } }
      end
      play_song :tune
      work = var :work, 0
      pass = 0
      game_loop do
        if levels
          pass += 1
          if pass.odd?
            music_volume pass * 30 % 100
          else
            repeat(turns) { work += 3 }
          end
        else
          repeat(turns) { work += 3 }
        end
      end
    end
  end

  # Every kind of event a square part's stream has (CompactSongs, "The layout"). The held part's
  # first note waits 257 frames, and it has nothing after the loop frame. The running part plays
  # 230 pitches, more than the pitch table's short rows, a frame each, then two notes from the loop.
  def long_song
    VBlank.game("LONGSONG", consoles: %i[gba snes]) do
      enable_sound
      song :long do
        tempo 56 # a whole note of 257 frames, a quarter of 64
        voice(:held) do
          note :A4, :whole
          note :C5, :quarter
        end
        tempo 900 # a sixteenth a frame
        voice(:run) do
          duty :quarter
          230.times { |i| note 300 + i, :sixteenth }
          4.times { rest :whole }
          rest :quarter
          rest :eighth
          loop_from_here # frame 300
          note :E5, :quarter
          note :G5, :quarter
        end
      end
      game_loop { play_song :long }
    end
  end

  # A song stopped on pass 6 and started again after pass 300, and an entry the console logs itself
  # on pass 200. The tree is built by hand, since the DSL turns the sound on once and enable_sound is
  # the only entry the console logs itself in a game on the sound program today.
  def song_after_a_long_silence
    build = VBlank::IR::Build
    n = build.var_ref(:n)
    tune = build.song(:tune, voices: [VBlank::Audio::Music::Part.new(events: [[0, 440], [8, 523]], duty: :half, volume: 12)],
                             total_frames: 16)
    build.program(
      build.enable_sound, tune, build.set(:n, 0),
      build.loop_(
        build.add(:n, 1),
        build.if_(build.binop(:<, n, 6), build.play_song(:tune)),
        build.if_(build.binop(:==, n, 6), build.stop_music),
        build.if_(build.binop(:==, n, 200), build.enable_sound),
        build.if_(build.binop(:>, n, 300), build.play_song(:tune)),
        build.wait_vblank
      ),
      console: :snes
    )
  end

  # A song beside +turns+ turns of a loop before the game's.
  def long_set_up_game(turns)
    game = VBlank.game("SET UP", consoles: %i[gba snes]) do
      enable_sound
      song :tune do
        tempo 450
        voice(:lead) do
          note :C4, :quarter
          rest :quarter
        end
      end
      k = 0
      play_song :tune
      repeat(turns) { k += 1 }
      game_loop { k += 1 }
    end
    game.program(console: :snes)
  end
end
