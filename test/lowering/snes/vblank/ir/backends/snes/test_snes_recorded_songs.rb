# frozen_string_literal: true

require "test_helper"

# A song's recorded parts played by the program on the Super Nintendo's sound unit
# (SNES::Runtime::SoundProgram, "Recorded parts"), as the console's own sound drivers played their
# instruments: each note a voice of the sound chip reading a recording from the sound unit's memory
# at its pitch (fullsnes, "SNES APU DSP BRR Samples": SRCN names the recording, DIR the table of
# where each one starts). The voice a note takes is the one the interpreter's mixer gives it
# (Reference::Mixer#start_music_note), so which recordings sound is held to the interpreter's mix at
# every pass.
class TestSNESRecordedSongs < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  ENVX = 0x8 # A voice's envelope as the chip has it now (fullsnes, "ENVX")
  # The pluck played at C4 reads the recording at its own rate, 8000 samples a second: pitch $0400
  # of the chip's 32,000 (fullsnes, "SNES APU DSP Voice Registers": $1000 reads one sample a sample).
  PLUCK_PITCH = 0x0400
  # The music volume of the tests at a level, a percentage by pass: nought, partway, full, and moved
  # while notes sound, in a song and after a switch.
  MOVING_LEVELS = { 1 => 0, 9 => 40, 14 => 100, 22 => 65, 37 => 15, 52 => 100, 80 => 30, 115 => 85 }.freeze

  # A plucked recording a tenth of a second long, played once, and an organ's that holds; a song of
  # the pluck, a square lead and the organ, its recorded parts first and last, and a song of the
  # organ alone. The pluck's long note runs out before its next, so its place comes free in the
  # middle of the note; the organ resting gives its place back, and the pluck's next note takes it,
  # the first free. The bells rest on the first frame, so the organ takes the first place.
  #
  # With +effects+ (a Score each, by name), the effect +:high+ is asked every seventh pass from the
  # second, so it is cut off and asked again, +:low+ every fifth from the first, and any other every
  # eleventh and more; and the first song has its pad where +pad+.
  # +shapes+ gives an instrument its envelope, and +levels+ sets the music volume, a percentage by pass.
  private def recorded_band(effects: nil, pad: true, shapes: {}, levels: nil)
    VBlank.game("RECORDED", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects if effects
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4, envelope: shapes[:pluck]
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: shapes[:organ]
      song :tune do
        tempo 450 # an eighth of four frames
        voice(:bells, plays: :pluck) do
          rest :eighth
          note :C4, :half
          note :G4, :eighth
          note :C5, :quarter
          rest :eighth
        end
        voice(:lead) do
          note :A4, :quarter
          note :C5, :quarter
          rest :half
        end
        if pad
          voice(:pad, plays: :organ) do
            note :C3, :half
            rest :quarter
            note :G3, :quarter
          end
        end
      end
      song :other do
        tempo 450
        voice(:pad, plays: :organ) { note :E3, :whole }
      end
      n = 0
      game_loop do
        n += 1
        levels&.each { |pass, percent| music_volume percent if n == pass }
        if n < 70
          play_song :tune
        elsif n < 100
          play_song :other
        elsif n == 100
          stop_music
        elsif n >= 110
          play_song :tune
        end
        if effects
          sfx.play :high if n % 7 == 2
          sfx.play :low if n % 5 == 1
          sfx.play :other if n % 11 == 3 && effects.key?(:other)
          sfx.play :alone if n % 13 == 4 && effects.key?(:alone)
        end
      end
    end
  end

  # Sound effects for the band (#recorded_band): +:high+, two square notes, and +:low+, a drum hit.
  private def band_effects
    score = VBlank::Audio::Score
    note = ->(key, at, length) { score::Note.new(at: at, key: key, length: length) }
    { high: score.new(tempo: 150, priority: 10, parts: [score::Part.new(notes: [note.call(:E5, 0, 6), note.call(:G5, 9, 4)])]),
      low: score.new(tempo: 150, parts: [score::Part.new(plays: :noise, notes: [note.call(:C4, 0, 12)])]) }
  end

  # The cartridge carries the sound program, and no player or recordings' places of the console's own.
  def test_a_song_with_recorded_parts_is_built_on_the_sound_program
    runtime = SNES.new.build(recorded_band.program(console: :snes)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    refute runtime.key?(SNES::Runtime::Music::PLAYING)
    refute runtime.key?(SNES::Runtime::Recordings::PLACES_STATE)
  end

  # The log, the DSP's registers and the recordings sounding after every pass, held to the
  # interpreter's through both songs, a stop and a start again.
  def test_recorded_parts_agree_with_the_interpreter
    run = SNES::CheckedRun.new.run(recorded_band.program(console: :snes), frames: 150)

    notes = run.audio.select { |entry| entry.first == :note }
    assert_operator notes.count { |entry| entry[1] == :tune }, :>=, 20
    assert_operator notes.count { |entry| entry[1] == :other }, :>=, 1
    assert_equal 2, run.audio.count { |entry| entry.first == :stop_music }
  end

  # A recorded note keys a voice of its own, past the square's, reading its recording at its pitch;
  # and the square and both recordings are heard: each voice's envelope (ENVX) is above nothing.
  def test_a_recorded_note_reads_its_recording_at_its_pitch
    run = SNES::HeadlessRun.new.run(recorded_band.program(console: :snes), frames: 7)
    dsp = run.dsp_registers
    voices = SNES::DSPWrites::RECORDING_VOICES + [SNES::DSPWrites::WAVE_VOICE, SNES::DSPWrites::NOISE_VOICE]
    plucked = voices.find { |voice| dsp.getbyte((voice << 4) + 2) | (dsp.getbyte((voice << 4) + 3) << 8) == PLUCK_PITCH }

    assert plucked, "no voice reads the pluck at C4"
    assert_equal %i[organ pluck], run.active_samples
    assert_equal 3, (0...8).count { |voice| dsp.getbyte((voice << 4) + ENVX).positive? }, "the square, the organ and the pluck heard"
  end

  # The band at a music volume set to nought, partway and full, and moved while its notes sound: each
  # recorded note of the songs plays at its written volume times the level (Reference::Player#song_loudness),
  # a note held as the level moves is heard at the new one from then on (Reference::Mixer#rescale_music),
  # and each is logged as the interpreter logs it (Reference::Player#record_note_volume), on the sound
  # program, its voices' registers held to the interpreter's at every pass.
  def test_recorded_parts_at_a_music_volume_agree_with_the_interpreter
    program = recorded_band(levels: MOVING_LEVELS).program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program), "on the sound program"
    run = SNES::CheckedRun.new.run(program, frames: 150)

    heard = run.audio.select { |entry| entry.first == :loudness && entry[1].is_a?(Array) }.map(&:last).uniq
    assert_operator heard.size, :>=, 6, "recorded notes heard at levels between nought and full"
    assert_includes heard, 0
  end

  # The band and its effects at a music volume moved while notes sound, the notes shaped: a note held as
  # the level moves is told it on its place and goes on at its shape's level, an effect's recorded notes keep
  # their own loudness (Reference::Player#play_effect_frame), and the log, the recordings sounding and the
  # registers are the interpreter's at every pass, whether or not the effects cut their own notes.
  def test_shaped_recorded_parts_beside_effects_at_a_music_volume_agree_with_the_interpreter
    shapes = { pluck: { release: 0.3 }, organ: { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.2 } }
    [false, true].each do |cuts|
      program = recorded_band(effects: recorded_effects(cuts: cuts, envelope: { release: 0.5 }), shapes: shapes, levels: MOVING_LEVELS).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 200) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
      assert_operator run.audio.count { |entry| entry.first == :loudness && entry[1].is_a?(Array) }, :>=, 20
    end
  end

  # Songs and effects of recorded notes naming their own instrument and volume, heard as rests at nought, and
  # panned and gliding, at a music volume moved while they sound: each note at its loudness times the level,
  # a glide that names no volume holding its part's for a new level (Reference::Player#record_note_volume).
  def test_named_panned_and_gliding_recorded_notes_at_a_music_volume_agree_with_the_interpreter
    { "named" => named_game(pans: true, levels: MOVING_LEVELS), "panned" => panned_game(levels: MOVING_LEVELS),
      "gliding" => gliding_game({ organ: { release: 0.4 } }, levels: MOVING_LEVELS) }.each do |named, game|
      program = game.program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 150) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "#{named}: on the sound program"
    end
  end

  # A song's recorded note that glides naming a side and no volume keeps the loudness its voice sounds at, which
  # at a music volume only the running game knows (Lowering::Sound.glides_to_side_without_volume?): such a game keeps
  # the console's player, and the same game at no music volume is on the sound program.
  def test_a_glide_to_a_side_at_a_music_volume_keeps_the_console_player
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :C4, length: 4), score::Note.new(at: 4, key: :E4, length: 4, glides: true, pan: :left)]
    tune = score.new(tempo: 150, length: 8, loop_from: 0, parts: [score::Part.new(plays: :organ, notes: notes)])
    played = lambda do |level|
      game = VBlank.game("SIDE GLIDE", consoles: %i[gba snes]) do
        enable_sound
        instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
        songs(:tn, { bend: tune })
        music_volume 60 if level
        game_loop { play_song :"tn.bend" }
      end
      SNES::Lowering::Sound.sound_program?(game.program(console: :snes))
    end

    refute played.call(true)
    assert played.call(false)
  end

  # A sound effect's recorded glide naming a side and no volume, beside a song's lanes at a music volume that
  # moves: the effect's note keeps its own loudness (Reference::Player#play_effect_frame), which its script
  # says, so the game is on the sound program and its glide is heard as the interpreter's.
  def test_an_effects_glide_to_a_side_at_a_music_volume_is_on_the_sound_program
    score = VBlank::Audio::Score
    bend = [score::Note.new(at: 0, key: :C4, length: 3, volume: 7), score::Note.new(at: 3, key: :E4, length: 3, glides: true, pan: :left)]
    swoop = score.new(tempo: 150, priority: 10, parts: [score::Part.new(plays: :organ, volume: 12, notes: bend)])
    tune = score.new(tempo: 150, length: 8, loop_from: 0, parts: [score::Part.new(plays: :organ, volume: 9, notes: [score::Note.new(at: 0, key: :G3, length: 8)])])
    game = VBlank.game("EFFECT SIDE GLIDE", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      songs(:tn, { a: tune })
      sfx = sound_effects :sfx, { swoop: swoop }
      n = 0
      game_loop do
        n += 1
        play_song :"tn.a"
        sfx.play :swoop if n % 9 == 2
        music_volume 30 + ((n * 23) % 70) if (n % 4).zero?
      end
    end
    program = game.program(console: :snes)
    assert SNES::Lowering::Sound.recorded_parts_played?(program), "an effect's side glide admitted"
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 60) }

    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    assert_operator run.audio.count { |entry| entry == [:note, :"sfx.swoop", 330] }, :>=, 3, "the glide heard"
  end

  # At a music volume the program looks a recorded note's volume up by its loudness and the level, in a row
  # of its tables a loudness (Runtime::SoundProgram.refuse_too_many_loudnesses!): a song whose recorded notes
  # are written at fourteen loudnesses is on the sound program, and one at fifteen builds on the console's
  # player.
  def test_recorded_notes_at_more_loudnesses_than_the_tables_hold_build_on_the_console_player
    built = lambda do |count|
      score = VBlank::Audio::Score
      notes = Array.new(count) { |at| score::Note.new(at: at, key: :C4, length: 1, volume: 15 - at) }
      tune = score.new(tempo: 150, length: count, loop_from: 0, parts: [score::Part.new(plays: :organ, notes: notes)])
      game = VBlank.game("LOUDNESSES", consoles: %i[gba snes]) do
        enable_sound
        instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
        songs(:tn, { many: tune })
        music_volume 60
        game_loop { play_song :"tn.many" }
      end
      SNES.new.build(game.program(console: :snes)).built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    end

    assert built.call(SNES::Runtime::SoundProgram::MOST_LOUDNESSES - 1)
    refute built.call(SNES::Runtime::SoundProgram::MOST_LOUDNESSES)
  end

  # A note with no shape in a game where another has one, at a music volume moved every third pass, through
  # switches between two songs: each note due as the level moves, or as its song is switched to, is made ready
  # again at full, not at a shape's first level (relevel_lanes, prepare_volume), so its voice's volume is
  # the interpreter's at every pass.
  def test_a_note_with_no_shape_beside_shaped_ones_takes_a_new_level_whole
    score = VBlank::Audio::Score
    every_other = ->(keys) { keys.each_with_index.map { |key, at| score::Note.new(at: at * 2, key: key, length: 2) } }
    parts = ->(keys) { [score::Part.new(plays: :hum, volume: 13, notes: every_other.call(keys)), score::Part.new(plays: :organ, volume: 9, notes: every_other.call(keys.reverse))] }
    songs = { a: score.new(tempo: 150, length: 8, loop_from: 0, parts: parts.call(%i[C4 E4 G4 C5])),
              b: score.new(tempo: 150, length: 8, loop_from: 0, parts: parts.call(%i[D4 F4 A4 D5])) }
    game = VBlank.game("HUM", consoles: %i[gba snes]) do
      enable_sound
      instrument :hum, pcm: [30, -30] * 200, rate: 8000, note: :C4, holds_from: 0
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: { attack: 0.05, decay: 0.1, sustain: 0.5, release: 0.3 }
      songs(:tn, songs)
      n = 0
      game_loop do
        n += 1
        if n % 20 < 10
          play_song :"tn.a"
        else
          play_song :"tn.b"
        end
        music_volume 30 + ((n * 37) % 70) if (n % 3).zero?
      end
    end
    program = game.program(console: :snes)
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 90) }

    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
  end

  # A recorded note the sound chip shapes itself, climbing slowly, held while the music volume moves: its voice is
  # told its loudness whole, as the chip's envelope does the shaping (CheckedRun#recorded_voice_registers), whatever
  # level its shape is counted at; beside it a note with a shape of its own is told its loudness at its shape's level.
  def test_a_note_the_chip_shapes_takes_a_new_level_whole
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0x81, adsr2: 0x2A, gain: 0x7F)
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :C4, length: 12), score::Note.new(at: 12, key: :E4, length: 12, volume: 6)]
    tune = score.new(tempo: 150, length: 24, loop_from: 0, parts: [score::Part.new(plays: :organ, volume: 13, notes: notes),
                                                                   score::Part.new(plays: :pad, volume: 9, notes: notes)])
    game = VBlank.game("CHIP HELD", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: chip
      instrument :pad, pcm: [30, -30] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: { attack: 0.05, decay: 0.1, sustain: 0.5, release: 0.3 }
      songs(:tn, { a: tune })
      n = 0
      game_loop do
        n += 1
        play_song :"tn.a"
        music_volume 20 + ((n * 29) % 80) if (n % 5).zero?
      end
    end
    program = game.program(console: :snes)
    assert SNES::CompactSongs.recorded_envelopes(program).any? { |envelope| envelope.chip && envelope.shape }, "the chip's note counted by a shape"
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 90) }

    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
  end

  # The band beside sound effects of square and noise notes, each ranked over the tune, asked over
  # its recorded notes and a switch, the first cut off and asked again: the effects take the square
  # and noise voices by rank (Reference::Player#claim_channel), and the songs' recorded parts keep
  # theirs, which no effect plays on, so the log, the DSP's registers and the recordings sounding
  # are the interpreter's at every pass. Played on the program whatever the bound says: two lanes
  # beside the effects' voices key later than the budget (EffectWakeCost, "Recorded parts").
  def test_recorded_parts_beside_sound_effects_agree_with_the_interpreter
    program = recorded_band(effects: band_effects).program(console: :snes)
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 130) }

    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    assert_operator run.audio.count { |entry| entry.first == :note && entry[1] == :tune }, :>=, 10
    assert_operator run.audio.count { |entry| entry.first == :voice && entry[2].to_s.start_with?("sfx.") }, :>=, 3
  end

  # The band with one lane to a song (its pad left out) beside the same effects is admitted: the
  # lanes play their frame with the voices' work, so the effects walked before the song's frame
  # delay none of its recorded notes, and the checked run agrees.
  def test_one_lane_beside_sound_effects_is_on_the_sound_program
    program = recorded_band(effects: band_effects, pad: false).program(console: :snes)

    assert SNES::Lowering::Sound.sound_program?(program), "within the bound"
    run = SNES::CheckedRun.new.run(program, frames: 130)
    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end

  # The band beside sound effects that play its recordings too, a pluck and an organ, ranked over the
  # tune and under it, two of a group that cut each other off, one with a rest, one with none of a
  # voice's parts: each recorded note takes its own place, or the first free, and an effect's end or
  # cut gives its places back, so the log, the recordings sounding and the DSP's registers are the
  # interpreter's at every pass.
  def test_sound_effects_with_recorded_parts_agree_with_the_interpreter
    [false, true].each do |cuts|
      program = recorded_band(effects: recorded_effects(cuts: cuts)).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 200) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
      recorded_effects.each_key do |name|
        assert_operator run.audio.count { |entry| entry.first == :note && entry[1] == :"sfx.#{name}" && entry[2].positive? }, :>=, 3, name.to_s
      end
    end
  end

  # Songs and effects with more recorded notes held at once than the mixer has places: a note with no
  # place free takes the lowest ranked below its own (Reference::Mixer#lowest_ranked_slot_below), one
  # that ranks below them all is not heard, and each is counted as the interpreter counts it; with
  # flat notes, and with shaped ones, none of them falling away.
  def test_recorded_notes_past_the_mixers_places_give_way_by_rank
    [nil, VBlank::Audio::Envelope.new(attack: 255, decay: 0, sustain: 255, release: 10)].each do |envelope|
      program = crowded_game(envelope).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 195) }
      interpreter = Reference.new
      interpreter.run(program, frames: 195)

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
      assert_operator run.sound_drops.dropped, :>, 0
      assert_equal interpreter.sound_drops, run.sound_drops
      assert_equal interpreter.sound_owners, run.sound_owners
    end
  end

  # Two songs of four held flat parts, switched with every place held: the switch frees them all for the
  # song switched to, whose notes take the places its wake needs, as the interpreter's do.
  def test_a_switch_between_songs_of_flat_recorded_parts_agrees_with_the_interpreter
    game = VBlank.game("FLAT SWITCH", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      { a: %i[C4 E4 G4 C5], b: %i[D4 F4 A4 D5] }.each do |name, keys|
        song name do
          tempo 450
          keys.each_with_index { |key, at| voice(:"v#{at}", plays: :organ) { note key, :whole } }
        end
      end
      n = 0
      game_loop do
        n += 1
        if n % 20 < 10
          play_song :a
        else
          play_song :b
        end
      end
    end
    program = game.program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program), "within the bound"
    run = SNES::CheckedRun.new.run(program, frames: 70)

    assert_equal 4, run.moments.last.sounding.size
  end

  # The band and its effects with notes shaped: the pluck fading after its key is let go, the organ
  # climbing, falling to its sustain and fading, and a part's own shape over the pluck's; a note's end
  # leaves it falling away on its place, so the next takes another. The recordings sounding, each with
  # its level, are the interpreter's at every pass, whether or not the effects cut their own notes.
  def test_recorded_notes_with_shapes_agree_with_the_interpreter
    shapes = { pluck: { release: 0.3 }, organ: { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.2 } }
    [false, true].each do |cuts|
      program = recorded_band(effects: recorded_effects(cuts: cuts, envelope: { release: 0.5 }), shapes: shapes).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 200) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
      levels = run.moments.flat_map { |moment| moment.sounding.map(&:last) }.uniq
      assert_operator levels.size, :>, 20, "levels between nothing and full"
    end
  end

  # Songs of four, five and six shaped parts, each note leaving the one before falling away on its place, so
  # every place is held, switched between, held and stopped: the bound admits them, and each note, level
  # and register is the interpreter's, every wake inside its frame.
  def test_songs_of_four_to_six_shaped_recorded_parts_agree_with_the_interpreter
    shapes = [{ attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.4 }, VBlank::Audio::Envelope.new(attack: 255, decay: 0, sustain: 255, release: 235),
              VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)]
    [4, 5, 6].each do |lanes|
      program = shaped_songs_game(lanes, shapes).program(console: :snes)
      assert SNES::Lowering::Sound.sound_program?(program), "#{lanes} lanes: within the bound"
      run = SNES::CheckedRun.new.run(program, frames: 160)

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "#{lanes} lanes: on the sound program"
      assert_equal 8, run.moments.map { |moment| moment.sounding.size }.max, "#{lanes} lanes: every place held"
    end
  end

  # Two songs of +lanes+ lanes, each on one of the instruments shaped by +shapes+ in turn and panned to one
  # of +pans+ where given, a note every few frames and a rest, one song's lanes a frame apart.
  private def shaped_songs_game(lanes, shapes, pans: nil)
    VBlank.game("SHAPED SONGS", consoles: %i[gba snes]) do
      enable_sound
      swing = [40, -40] * 200
      shapes.each_with_index { |shape, at| instrument :"organ#{at}", pcm: swing, rate: 8000, note: :C4, holds_from: 0, envelope: shape }
      song :chords do
        tempo 900
        lanes.times { |lane| voice(:"l#{lane}", plays: :"organ#{lane % shapes.size}") { pan(pans[lane % pans.size]) if pans; %i[C4 E4 G4].each { |key| note key, :quarter } } }
      end
      song :runs do
        tempo 900
        lanes.times do |lane|
          voice(:"l#{lane}", plays: :"organ#{(lane + 1) % shapes.size}") do
            pan(pans[(lane + 1) % pans.size]) if pans
            lane.times { rest :sixteenth }
            %i[A4 C5 E4].each { |key| note key, :eighth }
            rest :quarter
          end
        end
      end
      n = 0
      game_loop do
        n += 1
        if n < 60
          play_song :chords
        elsif n < 110
          play_song :runs
        elsif n == 110
          stop_music
        else
          play_song :chords
        end
        hold_music if n == 30
        release_music if n == 36
      end
    end
  end

  # The same with the chip's own bytes on the pluck, which the chip shapes itself, its notes fading out
  # by GAIN where the effects say so: the program counts each note's level as the interpreter does,
  # and the pluck's voice is told its bytes.
  def test_recorded_notes_with_the_chips_own_envelope_agree_with_the_interpreter
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0x8F, adsr2: 0xE0, gain: 0x7F)
    program = recorded_band(effects: recorded_effects(note_fade_out: 0.01), shapes: { pluck: chip }).program(console: :snes)
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 200) }
    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"

    dsp = SNES::EffectWakeCost.passing_over { SNES::HeadlessRun.new.run(program, frames: 7) }.dsp_registers
    plucked = (0...8).find { |voice| dsp.getbyte((voice << 4) + 2) | (dsp.getbyte((voice << 4) + 3) << 8) == PLUCK_PITCH }
    assert_equal [0x8F, 0xE0, 0x7F], (5..7).map { |register| dsp.getbyte((plucked << 4) + register) }
  end

  # Two effects of the same part, note for note, one fading its notes out and one not: each note ends as
  # its own effect has it, the fading one's voice told its GAIN and the other's keyed off, whichever of
  # the two comes first. The checked run holds each recorded voice's registers to the interpreter's note.
  def test_the_same_part_in_two_effects_ends_by_each_ones_own_fade
    [[0.01, nil], [nil, 0.01], [0.01, 0.01], [0.01, 0.004]].each do |fades|
      program = same_part_twice(*fades).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 60) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
      told = fading_gains(program)
      fades.each_with_index do |fade, effect|
        assert_equal !fade.nil?, told[effect].include?(fade && SNES::Runtime::Recordings.fade_gain(fade)), "#{fades.inspect}, effect #{effect}"
      end
    end
  end

  # A recorded voice told a wrong volume, pitch, recording, envelope byte or key-off fails the checked run, which the
  # sound log would not show: here each register of the pluck's voice in turn reads a bit wrong.
  def test_a_recorded_voice_told_a_wrong_register_fails_the_checked_run
    program = same_part_twice(nil, nil).program(console: :snes)
    voice = SNES::DSPWrites::RECORDING_VOICES.first
    dsp = SNES::DSPWrites
    registers = [dsp::VOLUME_LEFT, dsp::VOLUME_RIGHT, dsp::PITCH_LOW, dsp::PITCH_HIGH, dsp::SOURCE, dsp::ADSR1, dsp::ADSR2, dsp::GAIN]
    flips = registers.to_h { |register| [(voice << 4) | register, 1] }.merge(dsp::KEY_OFF => 1 << voice)
    flips.each do |address, bit|
      misread = Class.new(SNES::CheckedRun) do
        define_method(:dsp_registers_after_pass) do |pass|
          super(pass)&.dup&.tap { |read| read.setbyte(address, read.getbyte(address) ^ bit) }
        end
      end
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        SNES::EffectWakeCost.passing_over { misread.new.run(program, frames: 10) }
      end
      assert_match(/the wake ending pass \d+: :pluck on voice #{voice}: /, error.message)
    end
  end

  # A recorded note that ends is keyed off, whether its song's part rests, its effect ends or its shape has
  # fallen to nothing: a run whose voices were never keyed off fails, though the place is free by then
  # and the log and the recordings sounding agree. A recording that plays once and runs out is stopped
  # by its last block, so no key-off is asked of it.
  def test_a_recorded_note_that_ended_and_was_not_keyed_off_fails_the_checked_run
    never_off = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) { |pass| super(pass)&.dup&.tap { |read| read.setbyte(SNES::DSPWrites::KEY_OFF, 0) } }
    end
    { rest: {}, effect: { effect: true }, shape: { envelope: { attack: 1.0, decay: 0.0, sustain: 1.0, release: 0.1 } } }.each do |named, settings|
      program = ending_notes_game(**settings).program(console: :snes)
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement, named.to_s) do
        SNES::EffectWakeCost.passing_over { never_off.new.run(program, frames: 60) }
      end
      assert_match(/the wake ending pass \d+: the last note on voice \d was not keyed off/, error.message)
    end

    SNES::EffectWakeCost.passing_over { never_off.new.run(ending_notes_game(holds: false).program(console: :snes), frames: 60) }
  end

  # An organ's note that rests in a song, or that ends with its effect where +effect+; its recording goes
  # round where it +holds+, or plays once and runs out before its next note, with no rest between.
  private def ending_notes_game(effect: false, envelope: nil, holds: true)
    score = VBlank::Audio::Score
    struck = score.new(tempo: 150, length: 24, **(effect ? {} : { loop_from: 0 }),
                       parts: [score::Part.new(plays: :organ, notes: [score::Note.new(at: 0, key: :C4, length: holds ? 6 : 24)])])
    VBlank.game("ENDING", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, { struck: struck } if effect
      songs(:tune, { struck: struck }) unless effect
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, envelope: envelope, **(holds ? { holds_from: 0 } : {})
      n = 0
      game_loop do
        n += 1
        if effect
          sfx.play :struck if n == 5
        else
          play_song :"tune.struck"
        end
      end
    end
  end

  # A game whose passes take several frames has its recorded voices' registers held too, as every wake's
  # are read (HeadlessRun#dsp_registers_after_pass); and a run that left a pass's wake unread fails.
  def test_recorded_voices_are_held_in_a_game_whose_passes_take_several_frames
    program = slow_game.program(console: :snes)
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 40) }
    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    assert_operator run.frames_took(12), :>, 1

    gain = (SNES::DSPWrites::RECORDING_VOICES.first << 4) | SNES::DSPWrites::GAIN
    wrong = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) { |pass| super(pass)&.dup&.tap { |read| read.setbyte(gain, read.getbyte(gain) ^ 1) } }
    end
    unread = Class.new(SNES::CheckedRun) { define_method(:dsp_registers_after_pass) { |pass| super(pass) unless pass == 20 } }
    { wrong => /the wake ending pass \d+: :pluck on voice/, unread => /the wake ending pass 20 was not read/ }.each do |checked, message|
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        SNES::EffectWakeCost.passing_over { checked.new.run(program, frames: 40) }
      end
      assert_match message, error.message
    end
  end

  # An effect of one pluck asked every tenth pass, each pass with work enough to take several frames.
  private def slow_game
    score = VBlank::Audio::Score
    pluck = score.new(tempo: 150, note_fade_out: 0.01, parts: [score::Part.new(plays: :pluck, notes: [score::Note.new(at: 0, key: :C4, length: 4)])])
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
    VBlank.game("SLOW", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, { pluck: pluck }
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4, holds_from: 0, envelope: chip
      n = 0
      k = 0
      game_loop do
        n += 1
        repeat(160) { |i| k = ((k * 3) + i) % 1000 }
        sfx.play :pluck if n % 10 == 2
      end
    end
  end

  # What GAIN the voice of each of #same_part_twice's effects holds, in the frames its note falls away.
  private def fading_gains(program)
    gains = [[], []]
    run = SNES::HeadlessRun.new
    run.each_vblank do |frame|
      gain = run.live_dsp_registers.getbyte((SNES::DSPWrites::RECORDING_VOICES.first << 4) | SNES::DSPWrites::GAIN)
      gains[frame < 30 ? 0 : 1] << gain if gain >= 0x80
    end
    SNES::EffectWakeCost.passing_over { run.run(program, frames: 60) }
    gains
  end

  # Two effects of one pluck each, the same note for note, fading their notes out by +first+ and +second+
  # seconds (nil for no fade), asked on the second pass and the thirtieth.
  private def same_part_twice(first, second)
    score = VBlank::Audio::Score
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
    pluck = ->(fade) { score.new(tempo: 150, note_fade_out: fade, parts: [score::Part.new(plays: :pluck, notes: [score::Note.new(at: 0, key: :C4, length: 4)])]) }
    effects = { first: pluck.call(first), second: pluck.call(second) }
    VBlank.game("SAME PART", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4, holds_from: 0, envelope: chip
      n = 0
      game_loop do
        n += 1
        sfx.play :first if n == 2
        sfx.play :second if n == 30
      end
    end
  end

  # Notes that glide (IR::Tunes.glides?) in a song and in an effect, on a recording that holds and on one
  # that plays once, whose end moves as its pitch does: each carries the sounding note on at its new
  # pitch, and at its own volume where it names one, and one with no note to carry on is not heard.
  def test_gliding_recorded_notes_agree_with_the_interpreter
    [{}, { pluck: { release: 0.3 }, organ: { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.2 } }].each do |shapes|
      program = gliding_game(shapes).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 160) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
      heard = run.audio.select { |entry| entry.first == :note && entry[1] == :"tune.bend" }.map(&:last)
      assert_operator heard.uniq.size, :>=, 5
      assert_equal Reference.new.run(program, frames: 160).audio.count { |entry| entry.first == :note }, run.audio.count { |entry| entry.first == :note }
    end
  end

  # A note that glides is walked to its recording's end, however long the recording: the longest whose
  # samples two bytes count, the first past it, and one well past.
  def test_a_gliding_note_on_a_long_recording_ends_with_the_interpreters
    [0xFFFF, 0x10000, 70_000].each do |length|
      program = long_gliding_game(length).program(console: :snes)
      assert SNES::Lowering::Sound.sound_program?(program), "#{length} samples: within the bound"
      run = SNES::CheckedRun.new.run(program, frames: 150)

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "#{length} samples"
      sounding = run.moments.map { |moment| moment.sounding.size }
      assert_equal 1, sounding[100], "the note sounding still"
      assert_equal 0, sounding.last, "and run out"
    end
  end

  # A song of one note, gliding up soon after it starts, on a recording of +length+ samples.
  private def long_gliding_game(length)
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :C4, length: 10), score::Note.new(at: 10, key: :C5, length: 500, glides: true)]
    tune = score.new(tempo: 150, length: 600, parts: [score::Part.new(plays: :long, notes: notes)])
    VBlank.game("LONG", consoles: %i[gba snes]) do
      enable_sound
      instrument :long, pcm: Array.new(length) { |i| (i / 8).even? ? 20 : -20 }, rate: 16_000, note: :C4
      songs(:tune, { long: tune })
      game_loop { play_song :"tune.long" }
    end
  end

  # Songs and an effect whose notes glide (#test_gliding_recorded_notes_agree_with_the_interpreter).
  private def gliding_game(shapes, levels: nil)
    score = VBlank::Audio::Score
    note = ->(key, at, length, **settings) { score::Note.new(at: at, key: key, length: length, **settings) }
    bends = [note.call(:C4, 0, 3), note.call(:E4, 3, 3, glides: true), note.call(:G4, 6, 3, glides: true, volume: 6),
             note.call(:C4, 12, 4), note.call(:A3, 16, 4, glides: true)]
    unheard = [note.call(:C5, 0, 2), note.call(:E5, 16, 3, glides: true), note.call(:G4, 20, 5)]
    tune = score.new(tempo: 150, length: 30, loop_from: 0,
                     parts: [score::Part.new(plays: :pluck, notes: bends), score::Part.new(plays: :organ, notes: bends),
                             score::Part.new(plays: :pluck, notes: unheard)])
    swoop = score.new(tempo: 150, priority: 5, parts: [score::Part.new(plays: :pluck, notes: bends.first(3)),
                                                       score::Part.new(plays: :organ, notes: bends.last(2))])
    VBlank.game("GLIDING", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, { swoop: swoop }
      instrument :pluck, pcm: [50, -50] * 700, rate: 8000, note: :C4, envelope: shapes[:pluck]
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: shapes[:organ]
      songs(:tune, { bend: tune })
      n = 0
      game_loop do
        n += 1
        levels&.each { |pass, percent| music_volume percent if n == pass }
        play_song :"tune.bend"
        sfx.play :swoop if n % 40 == 5
      end
    end
  end

  # Recorded notes panned between the speakers (Audio::Pan), in songs and effects: parts to the left, the
  # right and shades between, with notes of their own sides among them, at a volume with a fraction, some
  # gliding to a side or staying, some taking a place a note of another side held; flat, shaped, shaped by
  # the chip, with the effects' notes fading out and cutting their own. Both volumes of every voice are
  # the interpreter's at every pass.
  def test_panned_recorded_notes_agree_with_the_interpreter
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
    shaped = { pluck: { release: 0.3 }, organ: { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.2 } }
    { "flat" => {}, "shaped" => { shapes: shaped }, "the chip's" => { shapes: shaped.merge(pluck: chip), note_fade_out: 0.01 },
      "cutting" => { shapes: shaped, cuts_own_notes: true }, "gliding" => { glides: true }, "shaped, gliding" => { shapes: shaped, glides: true },
      "the chip's, gliding" => { shapes: { pluck: chip, organ: chip }, glides: true } }.each do |named, settings|
      program = panned_game(**settings).program(console: :snes)
      run, volumes = SNES::EffectWakeCost.passing_over { run_reading_volumes(program, frames: 190) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "#{named}: on the sound program"
      assert_operator volumes.size, :>=, 8, "#{named}: sides apart, at different levels"
    end
  end

  # An effect of no group asked again while it sounds carries on the note its last run left sounding, so a part
  # that opens with a glide moves that note, wherever in its last run it was: at the volume and the side it
  # names, and where it names none at the note's own. Where that note has ended, or its place was taken, or
  # the effect is of a group and so was cut off first, the glide has nothing to carry on.
  def test_a_part_opening_with_a_glide_carries_on_the_note_of_its_last_run
    openings = [{}, { pan: :right }, { pan: :center }, { pan: -0.4 }, { volume: 5 }, { volume: 5, pan: 0.6 }]
    shape = { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.2 }
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
    openings.product([nil, :left], [nil, shape, chip]) do |opening, pan, envelope|
      program = opening_glide_game(opening, pan, envelope).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 115) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
      assert_operator run.audio.count { |entry| entry.first == :note && entry[1] == :"sfx.bend" && entry[2] > 300 && entry[2] < 340 }, :>=, 4, "glides heard"
    end
  end

  # ...and one effect of one such part alone, which the bound admits, played as it builds.
  def test_an_admitted_effect_opening_with_a_glide_agrees_with_the_interpreter
    [{ pan: :right }, { pan: :center }, { volume: 5 }].product([nil, :left]) do |opening, pan|
      program = opening_glide_game(opening, pan, nil, alone: true).program(console: :snes)
      assert SNES::Lowering::Sound.sound_program?(program), "within the bound"
      run = SNES::CheckedRun.new.run(program, frames: 60)

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    end
  end

  # Effects whose part opens with a glide that names +opening+, in a part panned to +pan+, asked again: as its struck
  # note sounds, as its loud note gliding to another side sounds, after it ends; one as well of a group; with
  # a second part that opens with a glide later; and one of higher rank beside it. With +alone+, the first effect's
  # first part and nothing else, which pans only where +opening+ or +pan+ does.
  private def opening_glide_game(opening, pan, envelope, alone: false)
    score = VBlank::Audio::Score
    note = ->(key, at, length, **given) { score::Note.new(at: at, key: key, length: length, **given) }
    notes = [note.call(:E4, 0, 3, glides: true, **opening), note.call(:F4, 3, 2, glides: true, pan: opening[:pan]), note.call(:C4, 5, 8), note.call(:D4, 13, 8, glides: true, pan: (0.5 unless alone), volume: 9)]
    later = [note.call(:G4, 2, 3, glides: true, **opening), note.call(:C4, 6, 20)]
    bend = ->(**settings) { score.new(tempo: 150, **settings, parts: [score::Part.new(plays: :organ, pan: pan, volume: 11, notes: notes), score::Part.new(plays: :organ, pan: -0.25, notes: later)]) }
    over = score.new(tempo: 150, priority: 9, parts: [score::Part.new(plays: :organ, notes: [note.call(:C5, 0, 9)])])
    only = score.new(tempo: 150, parts: [score::Part.new(plays: :organ, pan: pan, volume: 11, notes: notes)])
    effects = alone ? { bend: only } : { bend: bend.call, grouped: bend.call(group: :g), over: over }
    asked = { bend: [10, 22, 27, 40, 41, 90, 99], grouped: [50, 58, 66] }.slice(*effects.keys)
    VBlank.game("OPENING GLIDE", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      n = 0
      game_loop do
        n += 1
        asked.each { |name, passes| passes.each { |pass| sfx.play name if n == pass } }
        sfx.play :over if n == 95 && !alone
      end
    end
  end

  # A glide to the middle moves a note struck to one side there, in a song and in an effect: both volumes the
  # same, at the loudness the note had.
  def test_a_glide_to_the_middle_leaves_both_sides_alike
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :C4, length: 10), score::Note.new(at: 10, key: :E4, length: 100, glides: true, pan: :center)]
    [nil, { release: 0.2 }].product([false, true]) do |envelope, effect|
      tune = score.new(tempo: 150, length: 120, parts: [score::Part.new(plays: :organ, pan: :left, volume: 11, notes: notes)])
      game = VBlank.game("TO THE MIDDLE", consoles: %i[gba snes]) do
        enable_sound
        instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
        songs(:tune, { bend: tune }) unless effect
        sfx = sound_effects(:sfx, { bend: tune }) if effect
        n = 0
        game_loop do
          n += 1
          if effect
            sfx.play :bend if n == 2
          else
            play_song :"tune.bend"
          end
        end
      end
      program = game.program(console: :snes)
      assert SNES::Lowering::Sound.sound_program?(program)
      struck, moved = [8, 30].map do |frames|
        registers = SNES::CheckedRun.new.run(program, frames: frames).dsp_registers
        left = SNES::Music.recording_voices(program).first << 4
        [registers.getbyte(left), registers.getbyte(left | 1)]
      end
      assert_operator struck.first, :>, 0
      assert_equal 0, struck.last
      assert_equal [struck.first] * 2, moved
    end
  end

  # An effect's panned notes, gliding too, on rows past a byte's count, as a game of many pitches has.
  def test_an_effects_panned_notes_on_rows_past_a_byte_agree_with_the_interpreter
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :C4, length: 4), score::Note.new(at: 4, key: :E4, length: 4, glides: true, pan: :right),
             score::Note.new(at: 8, key: :G4, length: 6, glides: true), score::Note.new(at: 14, key: :A4, length: 6, pan: 0.3)]
    game = VBlank.game("MANY ROWS", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      song(:fill) do
        tempo 900
        voice(:run) { 270.times { |i| note 300 + i, :sixteenth } }
      end
      sfx = sound_effects :sfx, { turn: score.new(tempo: 150, parts: [score::Part.new(plays: :organ, pan: :left, notes: notes)]) }
      n = 0
      game_loop do
        n += 1
        play_song :fill
        sfx.play :turn if n == 3
      end
    end
    program = game.program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program)
    SNES::CheckedRun.new.run(program, frames: 30)
  end

  # Songs of panned recorded parts switched between, the switch's first notes panned from its opening; one
  # the bound admits, played as it builds.
  def test_songs_of_panned_shaped_recorded_parts_are_on_the_sound_program
    shapes = [{ attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.4 }, VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)]
    program = shaped_songs_game(5, shapes, pans: [:left, 0.4, nil, :right, -0.7]).program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program), "within the bound"
    run, volumes = run_reading_volumes(program, frames: 160)

    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    assert_operator volumes.size, :>=, 8
  end

  # Recorded notes that name their own instrument and set their own volume, in songs and effects (#named_game):
  # each note reads the recording it names, with that recording's length, loop and tuning, at its own
  # loudness, fractions among them; and a note at a volume of nought, or one too small to hear, is a rest
  # that still names its pitch in the log (Reference::Player#play_recorded_note). Flat, shaped, shaped by the
  # chip, panned, gliding, cutting their own notes: the log, the recordings sounding and every voice's
  # registers are the interpreter's at every pass.
  def test_notes_naming_their_instrument_and_volume_agree_with_the_interpreter
    chip = VBlank::Audio::SNESEnvelope.new(adsr1: 0xAF, adsr2: 0x92, gain: 0x7F)
    shaped = { pluck: { release: 0.3 }, organ: { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.2 } }
    { "flat" => {}, "shaped" => { shapes: shaped }, "the chip's" => { shapes: shaped.merge(bell: chip), note_fade_out: 0.01 },
      "cutting" => { shapes: shaped, cuts_own_notes: true }, "panned" => { pans: true }, "gliding" => { glides: true },
      "panned, shaped, gliding" => { shapes: shaped, pans: true, glides: true } }.each do |named, settings|
      program = named_game(**settings).program(console: :snes)
      run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 150) }

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "#{named}: on the sound program"
      assert_operator run.moments.flat_map(&:sounding).uniq.size, :>=, 3, "#{named}: every instrument heard"
    end
  end

  # A note at a volume of nought sounds nothing, gives its part's voice back as a rest does, and is logged
  # at its own pitch: the log names E4 where the recording stops.
  def test_a_note_at_a_volume_of_nought_rests_and_logs_its_pitch
    score = VBlank::Audio::Score
    notes = [score::Note.new(at: 0, key: :C4, length: 10), score::Note.new(at: 10, key: :E4, length: 10, volume: 0), score::Note.new(at: 20, key: :G4, length: 10)]
    game = VBlank.game("NOUGHT", consoles: %i[gba snes]) do
      enable_sound
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      songs(:tune, { quiet: score.new(tempo: 150, length: 30, loop_from: 0, parts: [score::Part.new(plays: :organ, volume: 11, notes: notes)]) })
      game_loop { play_song :"tune.quiet" }
    end
    program = game.program(console: :snes)
    assert SNES::Lowering::Sound.sound_program?(program)
    run = SNES::CheckedRun.new.run(program, frames: 40)
    logged = run.audio.select { |entry| entry.first(2) == [:note, :"tune.quiet"] }.map(&:last)

    assert(logged.any? { |frequency| (frequency - notes[1].frequency).abs < 1 }, "E4 logged")
    assert_equal [[], [:organ]], [15, 25].map { |frame| run.moments.find { |moment| moment.frame == frame }.sounding.map(&:first) }
  end

  # A note heard as a rest is never read, so a pitch its recording is too short to be read at is no mistake:
  # a recording that holds from near its end, at a pitch where one step goes past what it holds, as a note at
  # a volume of nought and as a note of a part at that volume. Each builds and agrees with the interpreter.
  def test_a_note_heard_as_a_rest_at_a_pitch_too_fast_to_read_agrees_with_the_interpreter
    score = VBlank::Audio::Score
    own = [score::Note.new(at: 0, key: :C4, length: 4), score::Note.new(at: 4, hz: 1200, length: 4, volume: 0)]
    parts = [score::Note.new(at: 0, key: :C4, length: 4, volume: 10), score::Note.new(at: 4, hz: 1200, length: 4)]
    [[own, 10], [parts, 0]].each do |notes, volume|
      game = VBlank.game("FAST", consoles: %i[gba snes]) do
        enable_sound
        instrument :tiny, pcm: Array.new(40) { |i| ((i % 2) * 80) - 40 }, rate: 16_000, note: :C4, holds_from: 38
        songs(:tune, { a: score.new(tempo: 150, length: 8, loop_from: 0, parts: [score::Part.new(plays: :tiny, volume: volume, notes: notes)]) })
        game_loop { play_song :"tune.a" }
      end
      program = game.program(console: :snes)
      assert SNES::Lowering::Sound.sound_program?(program)
      run = SNES::CheckedRun.new.run(program, frames: 30)

      assert_operator run.audio.count { |entry| entry.first(2) == [:note, :"tune.a"] && entry.last == 1200 }, :>=, 2, "the note logged at its pitch"
    end
  end

  # A note heard as a rest sounds from neither side, so one given a side sets none: its game builds the same
  # cartridge as one whose note names no side.
  def test_a_note_heard_as_a_rest_given_a_side_builds_as_one_given_none
    score = VBlank::Audio::Score
    organ = [40, -40] * 200
    built = [nil, :right].map do |pan|
      notes = [score::Note.new(at: 0, key: :C4, length: 4), score::Note.new(at: 4, key: :E4, length: 4, volume: 0, pan: pan), score::Note.new(at: 8, key: :G4, length: 4)]
      game = VBlank.game("SIDES", consoles: %i[gba snes]) do
        enable_sound
        instrument :organ, pcm: organ, rate: 8000, note: :C4, holds_from: 0
        songs(:tune, { a: score.new(tempo: 150, length: 12, loop_from: 0, parts: [score::Part.new(plays: :organ, pan: :left, notes: notes)]) })
        game_loop { play_song :"tune.a" }
      end
      SNES.new.build(game.program(console: :snes)).bytes.hash
    end

    assert_equal built.first, built.last
  end

  # A glide carries on whatever recording its part's note sounds, so its pitch can only be worked out where
  # every note it can carry on reads one recording. A part that glides with notes of two keeps the console's
  # player; one whose glides follow notes of one recording, named or not, is on the sound program. A part
  # opening with a glide carries on its last note each time round, so where every note it strikes names a
  # recording other than the part's, it keeps the console's player too.
  def test_a_gliding_part_of_two_recordings_keeps_the_console_player
    score = VBlank::Audio::Score
    sound_program = lambda do |named, opening: false|
      notes = [score::Note.new(at: 0, key: :C4, length: 4, instrument: named), score::Note.new(at: 4, key: :E4, length: 4, glides: true),
               score::Note.new(at: 8, key: :G4, length: 4)]
      notes = [score::Note.new(at: 0, key: :D4, length: 4, glides: true), score::Note.new(at: 4, key: :E4, length: 8, instrument: named)] if opening
      game = VBlank.game("GLIDES", consoles: %i[gba snes]) do
        enable_sound
        instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
        instrument :pluck, pcm: [50, -50] * 300, rate: 16_000, note: :E4
        songs(:tune, { bend: score.new(tempo: 150, length: 12, loop_from: 0, parts: [score::Part.new(plays: :organ, notes: notes)]) })
        game_loop { play_song :"tune.bend" }
      end
      SNES::Lowering::Sound.sound_program?(game.program(console: :snes))
    end

    assert sound_program.call(:organ)
    refute sound_program.call(:pluck)
    assert sound_program.call(:organ, opening: true)
    refute sound_program.call(:pluck, opening: true)
  end

  # Songs and effects whose recorded notes name their instrument and volume (#test_notes_naming_their_instrument_and_volume_agree_with_the_interpreter):
  # two songs switched between, a stop, and three effects ranked over the songs and under them, so notes of
  # different recordings take each other's places. A part at a volume of nought sounds only its notes that
  # set one. +shapes+ gives an instrument its envelope, +pans+ sets parts and notes off the middle, +glides+
  # adds parts that glide, and +settings+ are the effects'.
  private def named_game(shapes: {}, pans: false, glides: false, levels: nil, **settings)
    score = VBlank::Audio::Score
    note = ->(key, at, length, **given) { score::Note.new(at: at, key: key, length: length, **given) }
    side = ->(pan) { pans ? { pan: pan } : {} }
    named = [note.call(:C4, 0, 4, instrument: :pluck), note.call(:E4, 4, 3, instrument: :bell, volume: 6), note.call(:G4, 7, 2, volume: 0),
             note.call(:A4, 9, 4, instrument: :pluck, volume: 12.5, **side.call(:right)), note.call(:C5, 13, 3, volume: 0.01, instrument: :bell),
             note.call(:D5, 16, 3, volume: 3.25), note.call(:E5, 19, 3, instrument: :organ, volume: 15, **side.call(-0.4)), note.call(:G3, 22, 4, instrument: :bell)]
    quiet = [note.call(:C3, 0, 5), note.call(:E3, 5, 5, volume: 9), note.call(:G3, 10, 5, instrument: :pluck), note.call(:A3, 15, 5, instrument: :bell, volume: 4)]
    bends = [note.call(:C4, 0, 3, instrument: :bell), note.call(:E4, 3, 3, glides: true, volume: 7), note.call(:F4, 6, 2, glides: true, volume: 0),
             note.call(:G4, 8, 3, glides: true), note.call(:A4, 11, 3, instrument: :bell, volume: 0), note.call(:B4, 14, 3, glides: true, **side.call(:left)),
             note.call(:C5, 17, 4, instrument: :bell, volume: 10), note.call(:D5, 21, 3, glides: true, volume: 2.5)]
    part = ->(plays, notes, **given) { score::Part.new(plays: plays, notes: notes, **given) }
    gliding = glides ? [part.call(:organ, bends, volume: 11)] : []
    songs = { a: score.new(tempo: 150, priority: 5, length: 28, loop_from: 0,
                           parts: [part.call(:organ, named, volume: 10, **side.call(0.6)), part.call(:organ, quiet, volume: 0), *gliding]),
              b: score.new(tempo: 150, priority: 5, length: 24, loop_from: 4,
                           parts: [part.call(:bell, named.drop(3), **side.call(:left)), part.call(:pluck, quiet.reverse.each_with_index.map { |each, at| each.with(at: at * 5) })]) }
    effects = { over: score.new(tempo: 150, priority: 10, **settings, parts: [part.call(:bell, named, volume: 8), *gliding]),
                cut: score.new(tempo: 150, priority: 10, group: :g, **settings, parts: [part.call(:organ, quiet, volume: 0), score::Part.new(notes: [note.call(:E5, 0, 6)])]),
                under: score.new(tempo: 150, **settings, parts: [part.call(:pluck, named.first(5), **side.call(-1.0)), part.call(:organ, [note.call(:C3, 0, 20, instrument: :bell, volume: 13)])]) }
    VBlank.game("NAMED", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      instrument :pluck, pcm: [50, -50] * 700, rate: 8000, note: :C4, envelope: shapes[:pluck]
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: shapes[:organ]
      instrument :bell, pcm: Array.new(600) { |i| ((i * 7) % 40) - 20 }, rate: 16_000, note: :G3, holds_from: 120, envelope: shapes[:bell]
      songs(:tune, songs)
      n = 0
      game_loop do
        n += 1
        levels&.each { |pass, percent| music_volume percent if n == pass }
        if n == 120
          stop_music
        elsif n % 80 < 45
          play_song :"tune.a"
        else
          play_song :"tune.b"
        end
        sfx.play :under if n % 23 == 2
        sfx.play :over if n % 37 == 4
        sfx.play :cut if n % 11 == 5
      end
    end
  end

  # A recorded part is not panned by naming the middle, so such a game builds as one naming nothing.
  def test_recorded_parts_in_the_middle_build_the_same_cartridge_as_ones_naming_no_side
    shapes = [{ release: 0.4 }]
    none, middle = [nil, [:center]].map { |pans| SNES.new.build(shaped_songs_game(2, shapes, pans: pans).program(console: :snes)).bytes.hash }

    assert_equal none, middle
  end

  # +program+ played and checked, and the different [left, right] volumes of its recordings' voices that
  # differ side to side, as its passes left them.
  private def run_reading_volumes(program, frames:)
    read = []
    reading = Class.new(SNES::CheckedRun) do
      define_method(:dsp_registers_after_pass) { |pass| super(pass).tap { |registers| read << registers if registers } }
    end
    run = reading.new.run(program, frames: frames)
    sides = read.product(SNES::Music.recording_voices(program)).map { |registers, voice| [registers.getbyte(voice << 4), registers.getbyte((voice << 4) | 1)] }
    [run, sides.uniq.reject { |left, right| left == right }]
  end

  # Songs and effects of panned parts (#test_panned_recorded_notes_agree_with_the_interpreter): two songs of
  # three parts switched between, a stop, and four effects, ranked over the songs and under them and more than
  # the places together, so notes of different sides take each other's. +shapes+ gives an instrument its
  # envelope, and +settings+ are the effects'.
  private def panned_game(shapes: {}, glides: false, levels: nil, **settings)
    score = VBlank::Audio::Score
    note = ->(key, at, length, **given) { score::Note.new(at: at, key: key, length: length, **given) }
    bend = ->(key, at, length, **given) { note.call(key, at, length, **(glides ? { glides: true, **given } : given.slice(:pan))) }
    own = [note.call(:C4, 0, 4), note.call(:E4, 4, 3, pan: :right), note.call(:G4, 9, 4, pan: :center), bend.call(:A4, 13, 3, pan: -0.3),
           bend.call(:C5, 16, 3), bend.call(:D5, 19, 3, volume: 6, pan: 0.9), bend.call(:E5, 22, 2, volume: 11), bend.call(:G5, 24, 2, pan: -0.8), note.call(:C4, 26, 3, pan: 0.5)]
    part = ->(plays, notes, **given) { score::Part.new(plays: plays, notes: notes, **given) }
    turn = [bend.call(:E4, 0, 2, pan: :left), note.call(:C4, 2, 3), bend.call(:G4, 5, 3, pan: 0.2)]
    songs = { a: score.new(tempo: 150, priority: 5, length: 30, loop_from: 0,
                           parts: [part.call(:pluck, own, pan: -0.7, volume: 12.5), part.call(:organ, own, pan: 0.45), part.call(:pluck, turn, pan: :right, volume: 7.25)]),
              b: score.new(tempo: 150, priority: 5, length: 24, loop_from: 3,
                           parts: [part.call(:organ, own.drop(2).first(4), pan: :left), part.call(:organ, turn, pan: 0.6), part.call(:organ, own.first(2))]) }
    effects = { over: score.new(tempo: 150, priority: 10, **settings, parts: [part.call(:organ, own, pan: 0.25, volume: 9.5), part.call(:pluck, turn, pan: -0.5)]),
                cut: score.new(tempo: 150, priority: 10, group: :g, **settings, parts: [part.call(:organ, own.first(4)), score::Part.new(notes: [note.call(:E5, 0, 6)])]),
                under: score.new(tempo: 150, **settings, parts: [part.call(:organ, [note.call(:C3, 0, 25)], pan: :right), part.call(:organ, [note.call(:E3, 1, 25)])]),
                least: score.new(tempo: 150, **settings, parts: [part.call(:pluck, own, pan: :left), part.call(:organ, [note.call(:G3, 0, 20)], pan: -1.0)]) }
    VBlank.game("PANNED", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      instrument :pluck, pcm: [50, -50] * 700, rate: 8000, note: :C4, envelope: shapes[:pluck]
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: shapes[:organ]
      songs(:tune, songs)
      n = 0
      game_loop do
        n += 1
        levels&.each { |pass, percent| music_volume percent if n == pass }
        if n == 120
          stop_music
        elsif n % 80 < 45
          play_song :"tune.a"
        else
          play_song :"tune.b"
        end
        sfx.play :least if n % 31 == 1
        sfx.play :under if n % 23 == 2
        sfx.play :over if n % 37 == 4
        sfx.play :cut if n % 11 == 5
      end
    end
  end

  # A song of more recorded parts than voices recordings play on, as its squares, wave and noise keep
  # four: the fifth's notes hold a place no voice plays, counted as sounding as the interpreter counts
  # them, and the four voices' notes agree as ever.
  def test_a_song_of_more_recorded_parts_than_voices_agrees_with_the_interpreter
    game = VBlank.game("FIVE LANES", consoles: %i[gba snes]) do
      enable_sound
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      song :tune do
        tempo 450
        voice(:a) { note :C4, :half }
        voice(:b) { note :E4, :half }
        voice(:c, plays: :sine) { note :G4, :half }
        voice(:d, plays: :noise) { note :C4, :half }
        %i[C3 E3 G3 A3 C4].each_with_index do |key, at|
          voice(:"lane#{at}", plays: at.even? ? :organ : :pluck) do
            rest at.zero? ? :quarter : :eighth
            note key, :quarter
            rest :eighth
          end
        end
      end
      game_loop { play_song :tune }
    end
    program = game.program(console: :snes)
    run = SNES::EffectWakeCost.passing_over { SNES::CheckedRun.new.run(program, frames: 60) }

    assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "on the sound program"
    assert_operator run.moments.map { |moment| moment.sounding.size }.max, :>=, 5
  end

  # Sound effects that play recordings (#test_sound_effects_with_recorded_parts_agree_with_the_interpreter).
  # With +cuts+, every one's parts cut their own notes, which with no shape is the same; +envelope+ is
  # the lowest's recorded part's own, and +note_fade_out+ every one's.
  private def recorded_effects(cuts: false, envelope: nil, note_fade_out: nil)
    score = VBlank::Audio::Score
    note = ->(key, at, length) { score::Note.new(at: at, key: key, length: length) }
    plays = ->(kind, *notes) { score::Part.new(plays: kind, notes: notes.map { |given| note.call(*given) }) }
    { high: score.new(tempo: 150, priority: 10, group: :over, cuts_own_notes: cuts, note_fade_out: note_fade_out,
                      parts: [score::Part.new(notes: [note.call(:E5, 0, 6)]), plays.call(:pluck, [:E4, 0, 2], [:G4, 4, 3]), plays.call(:organ, [:C4, 1, 8])]),
      other: score.new(tempo: 150, priority: 10, group: :over, cuts_own_notes: cuts, note_fade_out: note_fade_out, parts: [plays.call(:organ, [:G3, 0, 9])]),
      low: score.new(tempo: 150, cuts_own_notes: cuts, note_fade_out: note_fade_out, parts: [plays.call(:noise, [:C4, 0, 12]), plays.call(:pluck, [:C5, 0, 3], [:D5, 6, 3]).with(envelope: envelope)]),
      alone: score.new(tempo: 150, priority: 5, cuts_own_notes: cuts, note_fade_out: note_fade_out, parts: [plays.call(:pluck, [:A4, 2, 2], [:B4, 4, 6])]) }
  end

  # A song of four held organs beside effects of three each, ranked over the tune and under it: more
  # than eight held at once.
  private def crowded_game(envelope = nil)
    score = VBlank::Audio::Score
    held = lambda do |keys, length, **settings|
      score.new(tempo: 150, **settings, parts: keys.map { |key| score::Part.new(plays: :organ, notes: [score::Note.new(at: 0, key: key, length: length)]) })
    end
    effects = { over: held.call(%i[C5 E5 G5], 20, priority: 10), under: held.call(%i[C3 E3 G3], 30), least: held.call(%i[D3 F3], 25) }
    VBlank.game("CROWDED", consoles: %i[gba snes]) do
      enable_sound
      sfx = sound_effects :sfx, effects
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0, envelope: envelope
      songs(:tune, { four: score.new(tempo: 150, priority: 5, length: 40, loop_from: 0,
                                     parts: %i[C4 E4 G4 A4].each_with_index.map do |key, at|
                                       score::Part.new(plays: :organ, notes: [score::Note.new(at: at * 3, key: key, length: 20)])
                                     end) })
      n = 0
      game_loop do
        n += 1
        if n % 90 < 70
          play_song :"tune.four"
        else
          stop_music
        end
        sfx.play :least if n % 31 == 1
        sfx.play :under if n % 23 == 2
        sfx.play :over if n % 37 == 4
      end
    end
  end

  # A game of so many songs with a recorded part that their walk orders take more than the page
  # the program reads them from is built on the console's own player, as a game whose sound is too
  # big for the sound unit is (SNES#settings_after).
  def test_songs_whose_walk_orders_outgrow_a_page_build_on_the_console_player
    game = VBlank.game("MANY", consoles: %i[gba snes]) do
      enable_sound
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      90.times do |i|
        song :"s#{i}" do
          tempo 450
          voice(:bells, plays: :pluck) { note :C4, :quarter; rest :quarter }
          voice(:lead) { note :A4, :half }
        end
      end
      game_loop { play_song :s0 }
    end
    runtime = SNES.new.build(game.program(console: :snes)).built.runtime

    assert runtime.key?(SNES::Runtime::Music::PLAYING)
    refute runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end

  # A game of more recorded parts than a script's event can name, and one of more gliding notes than a
  # byte numbers, are built on the console's own player too.
  def test_more_recorded_parts_or_gliding_notes_than_the_program_numbers_build_on_the_console_player
    score = VBlank::Audio::Score
    plucked = Array.new(3) { score::Part.new(plays: :pluck, notes: [score::Note.new(at: 0, key: :C4, length: 4)]) }
    plucks = (0...50).to_h { |n| [:"e#{n}", score.new(tempo: 150, parts: plucked)] }
    many_parts = VBlank.game("MANY PARTS", consoles: %i[gba snes]) do
      enable_sound
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      sfx = sound_effects :sfx, plucks
      game_loop { sfx.play :e0 }
    end
    bends = score.new(tempo: 150, length: 600, loop_from: 0,
                      parts: [score::Part.new(plays: :pluck, notes: (0...280).map { |n| score::Note.new(at: n * 2, hz: 200 + n, length: 2, **(n.zero? ? {} : { glides: true })) })])
    many_bends = VBlank.game("MANY BENDS", consoles: %i[gba snes]) do
      enable_sound
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      songs(:tune, { bend: bends })
      game_loop { play_song :"tune.bend" }
    end
    [many_parts, many_bends].each do |game|
      runtime = SNES::EffectWakeCost.passing_over { SNES.new.build(game.program(console: :snes)).built.runtime }

      refute runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    end
  end

  # Every DSP write the console sends the sound program is answered, power-on's too: the program
  # makes its places ready before it first listens, and a wait there would lose the console's first
  # writes, the recordings' table among them (CheckedRun#dropped_writes_difference).
  def test_no_write_to_the_sound_unit_is_dropped
    run = SNES::CheckedRun.new.run(recorded_band.program(console: :snes), frames: 3)

    assert_equal 0, run.writes_dropped
  end

  # A song of recorded parts that plays once goes quiet at its end, as the interpreter's does
  # (Reference::Player#advance_song_frame, #switch_to_wanted_song, Reference::Mixer#release_all_music):
  # its held organ's last note sounding past the end, let go there, falling away where it has a shape or
  # the song fades its notes out; started again after a stop, held across where its end was, switched to
  # another song after its end and before it, beside a recorded sound effect, each held to the
  # interpreter's log, the DSP's registers and the recordings sounding after every pass.
  def test_a_recorded_song_that_plays_once_agrees_with_the_interpreter
    shaped = { attack: 0.1, decay: 0.2, sustain: 0.5, release: 0.3 }
    [{}, { shape: shaped }, { shape: shaped, note_fade_out: 0.004 }, { effects: true }].each do |settings|
      program = recorded_once_game(**settings).program(console: :snes)
      run = SNES::CheckedRun.new.run(program, frames: 230)

      assert run.rom.built.runtime.key?(SNES::Runtime::SoundProgram::MARKS), "#{settings}: on the sound program"
      assert_equal 6, run.audio.count { |entry| entry.first == :stop_music }, "#{settings}: three ends and three switches"
      assert_operator run.audio.count { |entry| entry.first == :note && entry[1] == :"music.once" }, :>=, 16, settings.to_s
    end
  end

  # #test_a_recorded_song_that_plays_once_agrees_with_the_interpreter's game: :once plays once, 36
  # frames, an organ shaped by +shape+ whose last note runs past the end, a pluck and a square; :tune
  # comes round. Named from the first pass, :once ends and stays quiet; it is stopped and named again at
  # 60, held from 70 to 100, across where it would have ended; :tune is named at 130, :once at 150,
  # :tune at 165 (before :once ends) and :once at 170. With +effects+, a recorded effect is asked every 17 passes.
  private def recorded_once_game(shape: nil, note_fade_out: nil, effects: false)
    score = VBlank::Audio::Score
    note = ->(key, at, length) { score::Note.new(at: at, key: key, length: length) }
    plays = ->(kind, *notes) { score::Part.new(plays: kind, envelope: (shape if kind == :organ), notes: notes.map { |given| note.call(*given) }) }
    once = score.new(tempo: 150, length: 36, plays_once: true, note_fade_out: note_fade_out,
                     parts: [plays.call(:organ, [:C3, 0, 18], [:G3, 22, 40]), plays.call(:pluck, [:C4, 4, 3], [:E4, 12, 6]),
                             score::Part.new(notes: [note.call(:A4, 0, 8), note.call(:C5, 30, 20)])])
    tune = score.new(tempo: 150, length: 12, parts: [plays.call(:organ, [:D3, 0, 5]), plays.call(:pluck, [:F4, 6, 3])])
    asked = recorded_effects.slice(:alone) if effects
    VBlank.game("RECORDED ONCE", consoles: %i[gba snes]) do
      enable_sound
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      instrument :organ, pcm: [40, -40] * 200, rate: 8000, note: :C4, holds_from: 0
      songs :music, { once: once, tune: tune }
      sfx = sound_effects :sfx, asked if effects
      n = 0
      game_loop do
        n += 1
        stop_music if n == 60
        hold_music if n == 70
        release_music if n == 100
        if n < 130 || (n >= 150 && n < 165) || n >= 170
          play_song :"music.once"
        else
          play_song :"music.tune"
        end
        sfx.play :alone if effects && n % 17 == 3
      end
    end
  end
end
