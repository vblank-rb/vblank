# frozen_string_literal: true

require "test_helper"
require "mixed_sound"

# A shaped note started by the sound timer's wake exactly on the vertical blank. At the default
# rate, one wake a frame, every wake falls on a blank. The retail driver starts notes before it
# mixes, and takes a note's first envelope step in the same call that mixes it (MP2K: m4aSoundMain
# runs MPlayMain, then SoundMainRAM; pokeemerald's src/m4a.c and src/m4a_1.s), so the note is heard
# in the first slice it is mixed into: the same slice as a note with no shape, not the one after.
class TestShapedNoteOnTheBlankOnTheAdvance < Minitest::Test
  include MixedSound

  FRAMES = 30

  # One note, struck by the song's first wake. +bends_rows+ is for a game that bends the picture's
  # rows, which mixes its sound in the blank and not at the display's first line.
  private def struck_note(shaped:, bends_rows:)
    VBlank.game("BLANKWAKE", consoles: %i[gba]) do
      screen(bends_rows ? :tiled : :bitmap)
      enable_sound
      sound_driver interrupts_per_second: Rational(16_777_216, 280_896) # one wake a frame, on its blank
      instrument :tone, pcm: (0...4000).map { |n| ((n % 23) * 9) - 100 }, rate: 8000, note: :C4
      envelope = shaped ? { attack: 0.05, release: 0.2 } : nil
      song(:tune) do
        tempo 150
        voice(:keys, plays: :tone, envelope: envelope) do |v|
          v.note :C4, :quarter
          v.note :E4, :quarter
        end
      end
      play_song :tune
      buzz = sample :buzz, pcm: Array.new(64) { 0 }, rate: 8192
      if bends_rows
        # Two backgrounds bent a row at a time want more copying engines than the sound leaves
        # free, so one is fed by the line interrupt and the sound is mixed in the blank.
        image(:back_bar, "." => :blue, "#" => :red) { (["##......"] * 8).join("\n") }
        image(:front_bar, "." => :transparent, "#" => :white) { (["....##.."] * 8).join("\n") }
        tiles :back_set, "#" => :back_bar
        tiles :front_set, "#" => :front_bar
        back = background :back, tiles: :back_set, map: Array.new(20) { "#" * 30 }
        front = background :front, tiles: :front_set, map: Array.new(20) { "#" * 30 }
        back.scroll_each_row { |row| row % 8 }
        front.scroll_each_row { |row| -(row % 8) }
      end
      pass = var :pass, 0
      game_loop do
        pass += 1
        buzz.play if pass == 9
      end
    end.program
  end

  private def first_sounding_frame(slices) = slices.index { |slice| slice.any? { |sample| !sample.zero? } }

  private def assert_heard_from_first_slice(bends_rows:)
    heard = ->(shaped) { first_sounding_frame(game_player.run(struck_note(shaped: shaped, bends_rows: bends_rows), frames: FRAMES).mixed_sound) }

    assert_equal heard.call(false), heard.call(true), "a shaped note is heard from the slice a flat one is"
    assert_mixes_agree struck_note(shaped: true, bends_rows: bends_rows), frames: FRAMES
    return if VBlank::Testing.checked?

    console = ->(shaped) { first_sounding_frame(console_mixes(struck_note(shaped: shaped, bends_rows: bends_rows), FRAMES)) }
    assert_equal console.call(false), console.call(true), "and so it is on the cartridge"
  end

  def test_a_note_struck_on_the_blank_is_heard_from_its_first_slice = assert_heard_from_first_slice(bends_rows: false)

  def test_a_note_struck_on_the_blank_is_heard_from_its_first_slice_where_rows_are_bent = assert_heard_from_first_slice(bends_rows: true)
end
