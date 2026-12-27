# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# A song's parts that play FM instruments, as the Genesis plays them (the games are in test/fm_part_tests.rb).
# On the Genesis's own run the cartridge's sound log and chip registers are held to the interpreter's after
# every pass; the runs that build the game as C, JavaScript or Ruby have no chip, and say only what the interpreter logs of each part.
class TestSongFMPartsOnTheGenesis < Minitest::Test
  include FMPartTests

  def test_a_part_loads_its_instrument_before_its_first_note
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      voice(:lead, plays: bell) { |v| v.note :C4, :quarter }
    end
    log = log_of(program, frames: 10)

    assert_equal [[5, bell]], instruments_loaded(log)
    assert_operator log.index { |entry| entry.first == :instrument }, :<, log.index { |entry| entry.first == :voice && entry[3].positive? }
  end

  def test_each_fm_part_plays_on_a_voice_of_its_own_in_the_order_written
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      voice(:one, plays: bell) { |v| v.note :C4, :quarter }
      voice(:two, plays: organ) { |v| v.note :E4, :quarter }
      voice(:three, plays: bell) { |v| v.note :G4, :quarter }
    end
    log = log_of(program, frames: 10)

    assert_equal [[5, bell], [6, organ], [7, bell]], instruments_loaded(log)
    assert_equal [5, 6, 7], notes_struck(log).map(&:first)
  end

  def test_six_fm_parts_play_beside_a_square_a_wave_free_song
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      6.times { |n| voice(:"fm#{n}", plays: organ) { |v| v.note :C4, :quarter } }
      voice(:lead) { |v| v.note :C5, :quarter }
    end
    log = log_of(program, frames: 10)

    assert_equal [5, 6, 7, 8, 9, 10], instruments_loaded(log).map(&:first).sort
    assert_includes notes_struck(log).map(&:first), 1
  end

  # A wave takes the chip's first voice.
  def test_beside_a_wave_the_fm_parts_start_at_the_second_voice
    organ = organ_instrument
    program = song_game do
      voice(:one, plays: organ) { |v| v.note :C4, :quarter }
      voice(:two, plays: organ) { |v| v.note :E4, :quarter }
      voice(:drone, plays: :sine) { |v| v.note :C3, :quarter }
    end

    assert_equal [6, 7], instruments_loaded(log_of(program, frames: 10)).map(&:first)
  end

  def test_a_note_names_an_instrument_of_its_own_and_the_voice_loads_it_only_when_it_changes
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      voice(:lead, plays: bell) do |v|
        v.note :C4, :quarter
        v.note :D4, :quarter
        v.note :E4, :quarter, instrument: organ
        v.note :F4, :quarter, instrument: organ
        v.note :G4, :quarter, instrument: bell
      end
    end
    log = log_of(program, frames: 110)

    assert_equal [[5, bell], [5, organ], [5, bell]], instruments_loaded(log)
  end

  def test_a_rest_loads_nothing_and_the_next_note_with_the_same_instrument_loads_nothing
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      voice(:lead, plays: bell) do |v|
        v.note :C4, :quarter
        v.rest :quarter
        v.note :D4, :quarter
      end
    end

    assert_equal [[5, bell]], instruments_loaded(log_of(program, frames: 60))
  end

  def test_a_song_that_comes_round_loads_its_instruments_again
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      voice(:lead, plays: bell) do |v|
        v.note :C4, :quarter
        v.note :D4, :quarter
      end
    end
    log = log_of(program, frames: 100)

    assert_equal [[5, bell], [5, bell]], instruments_loaded(log).first(2)
  end

  def test_the_note_settings_reach_an_fm_part
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      voice(:lead, plays: bell) do |v|
        v.volume 9
        v.pan :left
        v.vibrato depth: :slight, speed: :medium, after: :eighth
        v.note :C4, :half
      end
    end
    voice = log_of(program, frames: 10).find { |entry| entry.first == :voice && entry[3].positive? }

    assert_equal 9, voice[4]
    assert_equal :left, voice[8]
    assert voice[7], "the note's wobble is in its entry"
  end

  def test_a_part_that_is_transposed_sounds_that_much_higher
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      voice(:lead, plays: bell) { |v| v.transpose 12; v.note :A4, :quarter }
    end

    assert_in_delta 880, notes_struck(log_of(program, frames: 10)).first.last, 0.01
  end

  def test_the_music_volume_reaches_an_fm_part
    bell = bell_instrument
    organ = organ_instrument
    b = VBlank::Builder.new
    b.instance_eval do
      song(:tune) do
        tempo 150
        voice(:lead, plays: bell) { |v| v.note :C4, :whole }
      end
      play_song :tune
      music_volume 50
      game_loop { nil }
    end
    b.finalize_program
    log = log_of(b.program, frames: 10)

    assert_includes log, [:loudness, 5, 6]
  end

  def test_a_song_with_seven_fm_parts_is_refused_with_the_most_a_song_can_have
    bell = bell_instrument
    organ = organ_instrument
    program = song_game do
      7.times { |n| voice(:"fm#{n}", plays: organ) { |v| v.note :C4, :quarter } }
    end
    error = assert_raises(VBlank::IR::Guardrails::ValidationError) { build_for_genesis(program) }

    assert_includes error.message, "FM"
    assert_includes error.message, "6"
  end

  private def build_for_genesis(program)
    VBlank::IR::ProgramChecks.findings_for!(program.copy.tap { |p| p.console = :genesis }).raise_on_error!
  end
end
