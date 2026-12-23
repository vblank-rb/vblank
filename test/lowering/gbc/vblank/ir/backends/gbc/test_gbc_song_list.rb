# frozen_string_literal: true

require "test_helper"

# A song played from a list by a number (Lowering::Sound#emit_play_from_list) reads the list's table
# of song numbers in the part of the cartridge always in view, which holds it once however many
# places in the game play from the list, and each list's apart from another's.
class TestGBCSongList < Minitest::Test
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  # Two places playing from one list and one from another, each list of its own songs.
  private def three_places_playing
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval do
      screen :tiled
      colors :dot_colors, [:transparent, :white]
      image :dot, width: 8, height: 8, colors: :dot_colors, places: Array.new(64, 1)
      sprite :dot, at: [0, 0]
      up = Score.new(tempo: 150, parts: [Part.new(notes: [Note.new(at: 0, key: :C5), Note.new(at: 5, key: :E5)])])
      down = Score.new(tempo: 150, parts: [Part.new(notes: [Note.new(at: 0, key: :G5), Note.new(at: 5, key: :D5)])])
      high = Score.new(tempo: 150, parts: [Part.new(notes: [Note.new(at: 0, key: :A5), Note.new(at: 5, key: :F5)])])
      low = Score.new(tempo: 150, parts: [Part.new(notes: [Note.new(at: 0, key: :F4), Note.new(at: 5, key: :A4)])])
      tunes = songs :tunes, [up, down]
      others = songs :others, [high, low]
      pass = var :pass, 0
      game_loop do
        pass += 1
        tunes.play pass % 2 if pass == 2
        others.play pass % 2 if pass == 13
        tunes.play pass % 2 if pass == 24
      end
    end
    builder.finalize_program
    builder.program
  end

  def test_each_list_keeps_one_table_of_its_own
    code = VBlank::IR::Backends::GBC.new.build(three_places_playing, title: "TUNES").built.code

    assert_equal 2, code.keys.grep(/\Asong_list /).size
  end

  def test_each_place_plays_what_the_interpreter_plays
    game_player.run(three_places_playing, frames: 40)
  end
end
