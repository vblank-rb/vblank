# frozen_string_literal: true

require "test_helper"

# The songs' table for a PC (DOS::Music) and what each note of a song writes to the AdLib
# (DOS::ChipWrites). The writes are held to the interpreter's own sound-log entries for the notes: the
# table is built from the same entries the interpreter logs as it plays, so a note it logs is a note the
# card is written for.
class TestDOSMusic < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  ChipWrites = DOS::ChipWrites
  OPL2 = VBlank::Audio::OPL2

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def tune_program
    program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 120
        note :C4, :quarter
        rest :quarter
        note :E4, :quarter
      end
      game_loop { play_song :tune }
    end
  end

  private def voicing_of(music) = ChipWrites::Voicing.new(parts: music.parts, effects: music.effect_names)

  private def table_for(program)
    music = DOS::Music.new(program)
    entries = []
    words = music.words(voicing_of(music)) { |entry| entries.index(entry) || (entries << entry).size - 1 }
    [words, entries]
  end

  def test_a_song_of_plain_notes_makes_a_table_that_logs_what_the_interpreter_logs
    _, entries = table_for(tune_program)
    voices = entries.select { |entry| entry.first == :voice }

    assert_equal [262, 0, 330], voices.map { |entry| entry[3] }
    assert_includes entries, [:stop_music, :tune]
  end

  def test_a_square_note_strikes_its_own_voice_at_its_pitch_and_level
    entry = [:voice, 1, :tune, 261.63, 15, nil, nil, nil, nil, nil]
    fnum, block = OPL2.pitch_for(261.63)
    writes = ChipWrites.for_entry(entry)

    assert_equal [ChipWrites::Write.new(0xB1, block << 2 | fnum >> 8),
                  ChipWrites::Write.new(0x44, OPL2.level_for(15)),
                  ChipWrites::Write.new(0xA1, fnum & 0xFF),
                  ChipWrites::Write.new(0x64, 0xF0), # attack at once, and no decay for a note with no fade
                  ChipWrites::Write.new(0x84, 0x0F), # and it stays at full level
                  ChipWrites::Write.new(0xB1, 0x20 | block << 2 | fnum >> 8)], writes
  end

  def test_every_fade_speed_the_song_can_say_has_a_decay_rate_and_the_slower_the_lower
    rates = (1..VBlank::Audio::NoteFade::SLOWEST).map do |step|
      entry = [:voice, 1, :tune, 261.63, 15, VBlank::Audio::NoteFade.fading(step), nil, nil, nil, nil]
      ChipWrites.for_entry(entry).find { |write| write.register == 0x64 }.value & 0x0F
    end

    assert_equal rates.sort.reverse, rates
    assert_equal rates.uniq, rates
  end

  def test_a_wave_part_note_too_quiet_for_the_wave_voice_is_silent
    assert_equal [ChipWrites::Write.new(0xB3, 0)], ChipWrites.for_entry([:voice, 3, :tune, 261.63, 1, nil, nil, nil, nil, nil])
  end

  def test_a_wave_part_note_is_as_loud_as_its_nearest_step
    level = ChipWrites.for_entry([:voice, 3, :tune, 261.63, 5, nil, nil, nil, nil, nil]).find { |write| write.register == 0x4B }

    assert_equal OPL2.level_for(4), level.value # 5 of 15 is the wave voice's quarter step
  end

  def test_a_rest_lets_the_voice_go
    assert_equal [ChipWrites::Write.new(0xB2, 0)], ChipWrites.for_entry([:voice, 2, :tune, 0, 0, nil, nil, nil, nil, nil])
  end

  def test_stopping_a_song_lets_every_voice_it_plays_go
    music = DOS::Music.new(tune_program)
    voicing = voicing_of(music)

    assert_equal [ChipWrites::Write.new(0xB1, 0)], ChipWrites.for_entry([:stop_music, :tune], voicing)
  end

  def test_enabling_sound_sets_up_each_voice_a_song_plays
    voices = ChipWrites.for_entry([:enabled], ChipWrites::Voicing.new(parts: { [:tune, 1] => nil }, effects: []))

    assert_includes voices, ChipWrites::Write.new(0x20 + 1, ChipWrites::MODULATOR_CHARACTER)
    assert_includes voices, ChipWrites::Write.new(0x20 + 3 + 1, ChipWrites::HELD_TONE)
  end

  # The AdLib has no noise voice, so a noise part's hit is a command of its own in the table, for the Sound Blaster's
  # hiss to play (Runtime::Samples), and the part writes no register.
  def test_a_noise_part_makes_a_table_that_strikes_the_hiss_and_writes_no_register
    program = program_of do
      screen :bitmap
      enable_sound
      song :drums do
        tempo 120
        voice(:drums, plays: :noise) { |v| v.note :C4, :quarter }
      end
      game_loop { play_song :drums }
    end
    _, entries = table_for(program)

    assert_includes entries.map(&:first), :noise
    assert_empty ChipWrites.for_entry(entries.find { |entry| entry.first == :voice })
  end
end

# THE SONG ON THE CARD, in DOSBox, held to the interpreter's sound log pass for pass and then to the chip itself
# (DOS::CheckedRun): the card's writes must be what each logged note and stop means (ChipWrites.difference).
class TestDOSMusicPlayed < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  private def program_of(&game) = VBlank.game("DOSGAME", consoles: %i[dos], &game).program(console: :dos)

  private def played(program, frames)
    run = DOS::CheckedRun.new
    run.run(program, frames: frames)
    run
  end

  private def two_parts_song
    program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice :lead do |v|
          v.note :C4, :eighth
          v.rest :eighth
          v.note :E4, :eighth
        end
        voice :bass do |v|
          v.duty :half
          v.note :C3, :quarter
          v.note :G3, :eighth
        end
      end
      game_loop { play_song :tune }
    end
  end

  def test_a_song_with_two_parts_plays_its_notes_on_the_card_as_the_interpreter_logs_them
    run = played(two_parts_song, 90)

    assert_includes run.audio.map(&:first), :voice
    assert_operator run.audio.count { |entry| entry.first == :voice }, :>=, 6
  end

  def test_a_song_comes_round_to_its_loop_and_goes_on
    run = played(two_parts_song, 200)

    assert_operator run.audio.count { |entry| entry == [:note, :tune, 262] }, :>=, 2
  end

  def test_stopping_the_music_lets_the_voices_go_and_is_logged
    program = program_of do
      screen :bitmap
      enable_sound
      song(:tune) { tempo 240 and note(:C4, :quarter) }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune if pass == 2
        stop_music if pass == 8
      end
    end
    run = played(program, 25)

    assert_includes run.audio, [:stop_music]
  end

  def test_naming_another_song_stops_the_first_and_starts_the_second
    program = program_of do
      screen :bitmap
      enable_sound
      song(:low) { tempo 240 and note(:C3, :quarter) }
      song(:high) { tempo 240 and note(:C5, :quarter) }
      pass = var :pass, 0
      game_loop do
        pass += 1
        if pass < 10
          play_song :low
        else
          play_song :high
        end
      end
    end
    run = played(program, 40)
    notes = run.audio.select { |entry| entry.first == :note }.map(&:last)

    assert_includes run.audio, [:stop_music]
    assert_equal [131, 523], [notes.first, notes.last]
  end

  private def tone_score(key)
    notes = [VBlank::Audio::Score::Note.new(at: 0, key: key, length: 8)]
    VBlank::Audio::Score.new(parts: [VBlank::Audio::Score::Part.new(plays: nil, notes: notes)], tempo: 150, ticks_per_beat: 4)
  end

  def test_a_song_picked_from_a_list_plays_the_one_at_that_place
    low = tone_score(60)
    high = tone_score(72)
    program = program_of do
      screen :bitmap
      enable_sound
      music = songs :music, [low, high]
      pass = var :pass, 0
      pick = var :pick, 1
      game_loop do
        pass += 1
        music.play pick if pass == 3
        pick = 7 if pass == 4
        music.play pick if pass == 5
      end
    end
    run = played(program, 25)
    notes = run.audio.select { |entry| entry.first == :note }.map(&:last)

    assert_equal [523], notes.map(&:round).uniq
  end

  def test_a_held_song_waits_and_goes_on_when_released
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) { |v| 4.times { v.note :C4, :eighth } }
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune
        hold_music if pass == 6
        release_music if pass == 16
      end
    end
    run = played(program, 30)

    assert_operator run.audio.count { |entry| entry.first == :note }, :>=, 2
  end

  private def one_long_note(**note_options)
    program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 120
        voice(:lead) { |v| v.note :C4, :whole, **note_options }
      end
      game_loop { play_song :tune }
    end
  end

  # What is heard, not what is written: the fade has to fall in the mixed sound of the card.
  def test_a_note_that_fades_gets_quieter_and_a_held_note_does_not
    faded = played(one_long_note(decay: :slow), 70).loudest_each_frame
    held = played(one_long_note, 70).loudest_each_frame

    assert_operator faded[55], :<, faded[6] / 2, "a fading note should be quieter near its end"
    assert_operator held[55], :>, held[8] * 0.8, "a held note should stay as loud"
  end

  # Enough work to take a pass past two retraces.
  SLOW_WORK = 60_000

  def test_a_song_takes_a_step_for_every_frame_of_a_pass_that_took_several
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice { |v| 60.times { |i| v.note(i.even? ? :C4 : :E4, :sixteenth) } }
      end
      pass = var :pass, 0
      work = var :work, 0
      game_loop do
        pass += 1
        play_song :tune
        clear_screen :red if pass % 2 == 1
        clear_screen :blue if pass % 2 == 0
        repeat(SLOW_WORK) { work += 1 } if pass == 3 || pass == 6
      end
    end
    run = played(program, 40)

    assert_operator (1..8).map { |pass| run.frames_took(pass) }.max, :>, 2, "a pass was meant to take several frames"
  end

  # A timer whose tick waits keeps the number of the last pass the reader compares; the songs stop moving on
  # after it as the timers do, so a run that ends there has the same sound log as the interpreter.
  def test_a_song_beside_a_timer_whose_tick_waits_stays_in_step
    program = program_of do
      screen :bitmap
      enable_sound
      song :tune do
        tempo 240
        voice { |v| 30.times { |i| v.note :C4, :sixteenth } }
      end
      beat = timer :beat, per_second: 60
      n = var :n, 0
      beat.on_tick do
        n += 1
        wait_vblank if n == 3
      end
      game_loop { play_song :tune }
    end
    run = played(program, 25)

    assert_includes run.audio.map(&:first), :voice
  end

  private def short_score(plays_once:)
    notes = [VBlank::Audio::Score::Note.new(at: 0, key: 60, length: 3), VBlank::Audio::Score::Note.new(at: 4, key: 64, length: 3)]
    VBlank::Audio::Score.new(parts: [VBlank::Audio::Score::Part.new(plays: nil, notes: notes)], tempo: 150, ticks_per_beat: 4,
                             length: 8, plays_once: plays_once)
  end

  def test_a_song_that_plays_once_ends_and_stays_quiet_while_it_is_still_named
    once = short_score(plays_once: true)
    program = program_of do
      screen :bitmap
      enable_sound
      music = songs :music, [once]
      game_loop { music.play 0 }
    end
    run = played(program, 60)
    notes = run.audio.select { |entry| entry.first == :voice && entry[3].positive? }

    assert_equal 2, notes.size, "the two notes play once and the song does not start over"
    assert_includes run.audio, [:stop_music]
  end

  def test_a_song_started_this_frame_sounds_in_the_pass_that_asked_for_it
    tune = short_score(plays_once: false)
    program = program_of do
      screen :bitmap
      enable_sound
      music = songs :music, [tune]
      pass = var :pass, 0
      game_loop do
        pass += 1
        music.play 0, this_frame: true if pass == 2
      end
    end
    run = played(program, 6)

    assert_includes run.audio.map(&:first), :note
  end

  def test_a_song_named_this_frame_in_a_play_song_sounds_in_the_pass_that_asked_for_it
    program = program_of do
      screen :bitmap
      enable_sound
      song(:tune) { tempo 240 and voice { |v| v.note :C4, :quarter } }
      pass = var :pass, 0
      game_loop do
        pass += 1
        play_song :tune, this_frame: true if pass == 2
      end
    end
    run = played(program, 6)

    assert_includes run.audio.map(&:first), :note
  end
end
