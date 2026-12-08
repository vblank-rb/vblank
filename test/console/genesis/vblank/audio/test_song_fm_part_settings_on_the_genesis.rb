# frozen_string_literal: true

require "test_helper"
require "fm_part_tests"

# What a song's FM parts do beyond loading an instrument (the games are built from test/fm_part_tests.rb): a note that
# slides its pitch, a vibrato that goes on after the note starts, a music volume that moves while a note holds, and
# a part that names another instrument for some of its notes under that volume. Every run that plays as the Genesis
# holds the game to the interpreter's sound log: the cartridge's chip registers, and the game as C, JavaScript
# and Ruby, whose builds only say what the voice is told.
class TestSongFMPartSettingsOnTheGenesis < Minitest::Test
  include FMPartTests

  def test_a_note_that_slides_says_its_slide_in_its_voice_entry_on_an_fm_part
    bell = bell_instrument
    program = song_game { voice(:lead, plays: bell) { |v| v.note :A4, :half, slide_down: :slow } }
    voice = log_of(program, frames: 30).find { |entry| entry.first == :voice && entry[3].positive? }

    assert voice[6], "the entry names the slide"
  end

  def test_a_vibrato_that_starts_after_the_note_moves_the_voices_pitch_in_the_log
    bell = bell_instrument
    program = song_game do
      voice(:lead, plays: bell) do |v|
        v.vibrato depth: :wide, speed: :fast, after: 4
        v.note :C4, :half
      end
    end
    wobbles = log_of(program, frames: 40).select { |entry| entry.first == :wobble }

    assert_operator wobbles.size, :>, 2
    assert_equal [5], wobbles.map { |entry| entry[1] }.uniq
  end

  def test_a_music_volume_that_moves_while_an_fm_note_holds_is_logged_for_its_voice
    bell = bell_instrument
    log = log_of(volume_game(bell, bell, move_on: 20, volume: 30), frames: 40)
    levels = log.select { |entry| entry.first == :loudness && entry[1] == 5 }

    assert_operator levels.size, :>=, 2, "the note's loudness at the start, and again where the volume moved"
    refute_equal levels.first[2], levels.last[2]
  end

  def test_a_music_volume_beside_a_part_that_names_another_instrument_for_some_of_its_notes
    bell = bell_instrument
    organ = organ_instrument
    log = log_of(volume_game(bell, organ, move_on: 30, volume: 30), frames: 44)

    assert_equal [[5, bell], [5, organ]], instruments_loaded(log)
    assert_operator log.count { |entry| entry.first == :loudness && entry[1] == 5 }, :>=, 3
  end

  # A game whose one FM part plays +plays+ and names +named+ for its second note, with the music volume going to
  # +volume+ on the pass +move_on+.
  private def volume_game(plays, named, move_on:, volume:)
    b = VBlank::Builder.new
    b.instance_eval do
      enable_sound
      song(:tune) do
        tempo 150
        voice(:lead, plays: plays) do |v|
          v.note :C4, :quarter
          v.note :E4, :quarter, instrument: named
        end
      end
      play_song :tune
      pass = var :pass, 0
      game_loop do
        pass += 1
        music_volume volume if pass == move_on
      end
    end
    b.finalize_program
    b.program
  end
end
