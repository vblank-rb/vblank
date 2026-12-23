# frozen_string_literal: true

require "test_helper"

# An interrupt that reads its own bank of the cartridge, taken in the middle of a copy from a banked
# table (Runtime::Lists#emit_copy_from_bank): the music player at the blank, for songs' notes kept
# in a bank, and the timer's, for a recording. Each puts back the bank the game noted last
# (SM83#select_rom_bank), so a copy that does not note its bank reads the rest of its entries from
# another one. Each pass copies 3000 entries, more than a frame's work, so the interrupts come
# inside the copy.
class TestGBCBankInterrupts < Minitest::Test
  # A note's pitch a sixteenth long, then the next: a tune that never repeats a bar.
  PITCHES = %i[C4 D4 E4 F4 G4 A4 B4 C5 D5 E5 F5 G5].freeze
  NOTES = 1800 # more than the part always in view holds for two voices, so they go to a bank
  COPIED = 3000
  FRAMES = 60

  private def program_of(&game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      colors :dot_colors, [:transparent, :white]
      image :dot, width: 8, height: 8, colors: :dot_colors, places: Array.new(64, 1)
      sprite :dot, at: [0, 0]
      instance_eval(&game)
    end
    builder.finalize_program
    builder.program
  end

  # A song on two voices and a table longer than two banks, copied from a new place each pass. With
  # +fading+, the colours move each pass too, and their walk goes to a bank before the notes do.
  private def song_over_a_copy(fading: false)
    pitches = PITCHES
    program_of do
      enable_sound
      song :tune do
        tempo 240
        voice(:lead) { |v| NOTES.times { |n| v.note pitches[n % pitches.length], :sixteenth } }
        voice(:harmony) { |v| NOTES.times { |n| v.note pitches[(n * 5) % pitches.length], :sixteenth } }
      end
      entries = Array.new(40_000) { |i| (((i * 7) + (i / 8192 * 31)) % 201) - 100 }
      source = table :source, entries, width: :byte
      row = list :row, capacity: COPIED, width: :byte
      pass = var :pass, 0
      at = var :at, 0
      play_song :tune
      game_loop do
        pass += 1
        at = (pass * 7000) % (40_000 - COPIED)
        row.copy_from source, at: at, count: COPIED
        fade(:white, by: pass & 7) if fading
      end
    end
  end

  # A looping recording and six tables of 8000 bytes, more than two banks hold, one copied a pass.
  private def recording_over_a_copy
    recording = (([80] * 16) + ([-80] * 16)) * 100
    program_of do
      hum = sample :hum, pcm: recording
      sources = (0...6).map do |n|
        table :"source#{n}", Array.new(8000) { |i| (((i * 7) + (n * 31)) % 201) - 100 }, width: :byte
      end
      row = list :row, capacity: COPIED, width: :byte
      pass = var :pass, 0
      game_loop do
        pass += 1
        hum.play(loop: true) if pass == 1
        sources.each_with_index { |source, n| row.copy_from source, at: pass, count: COPIED if (pass % 6) == n }
      end
    end
  end

  private def code_of(program) = VBlank::IR::Backends::GBC.new.build(program, title: "BANKS").built.code

  def test_a_copy_across_parts_is_right_with_the_music_player_reading_a_bank_beside_it
    program = song_over_a_copy
    code = code_of(program)

    assert_operator code.fetch("music_notes_0_0_first").bank, :>, 0
    assert code.key?("rt_list_copy_part")
    game_player.run(program, frames: FRAMES)
  end

  def test_a_copy_of_one_part_is_right_with_a_recording_playing
    program = recording_over_a_copy
    code = code_of(program)

    assert code.key?("rt_list_copy_banked")
    refute code.key?("rt_list_copy_part")
    game_player.run(program, frames: FRAMES)
  end

  def test_a_copy_is_right_with_the_colours_walked_from_a_bank_beside_the_music_player
    program = song_over_a_copy(fading: true)
    code = code_of(program)

    assert_operator code.fetch("rt_tint_walk").bank, :>, 0
    assert_operator code.fetch("music_notes_0_0_first").bank, :>, 0
    game_player.run(program, frames: FRAMES)
  end
end
