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
                  ChipWrites::Write.new(0xB1, 0x20 | block << 2 | fnum >> 8)], writes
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

  def test_a_noise_part_is_refused_in_plain_words
    program = program_of do
      screen :bitmap
      enable_sound
      song :drums do
        tempo 120
        voice(:drums, plays: :noise) { |v| v.note :C4, :quarter }
      end
      game_loop { play_song :drums }
    end
    error = assert_raises(VBlank::BuildError) { table_for(program) }

    assert_match(/noise/, error.message)
  end
end
