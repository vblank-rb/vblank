# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_cases"

# The verbs of the reference's sprites page (.claude/dsl/sprites.md), one case each, and one for
# each part of a verb that a console answers on its own (AnswerCases says what a case is held to).
class TestSpriteAnswers < Minitest::Test
  include AnswerCases

  def test_blit
    picture = proc do
      screen :bitmap
      image :flag, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      clear_screen :blue
      game_loop {}
    end
    assert_answer :blit, shows: { [41, 44] => :red, [46, 44] => :yellow, [60, 44] => :blue }, without: picture do
      screen :bitmap
      image :flag, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      clear_screen :blue
      x = 40
      game_loop do
        blit :flag, x, 40
      end
    end
  end

  def test_mirror
    unmirrored = proc do
      screen :tiled, backdrop: :blue
      image :half, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      sprite :turned, image: :half, at: [40, 40]
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end
    assert_answer :mirror, shows: { [41, 44] => :yellow, [46, 44] => :red, [61, 44] => :red }, without: unmirrored do
      screen :tiled, backdrop: :blue
      image :half, "r" => :red, "y" => :yellow do
        "rrrryyyy\n" * 8
      end
      sprite :turned, image: mirror(:half), at: [40, 40]
      sprite :plain, image: :half, at: [60, 40]
      game_loop {}
    end
  end

  # A pose made of one tile of a set, and the game copies the green tile of a picture into it.
  def test_sprite_tiles
    ordinary = proc do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent red green]
      image :pose, width: 8, height: 8, colors: :ink, places: Array.new(64, 1)
      sprite :pose, at: [40, 40]
      game_loop {}
    end
    assert_answer :sprite_tiles, shows: { [44, 44] => :green }, without: ordinary, stops: "This game uses :load_sprite_tiles" do
      screen :tiled, backdrop: :blue
      colors :ink, %i[transparent red green]
      image :kinds, width: 8, height: 16, colors: :ink, places: Array.new(64, 1) + Array.new(64, 2)
      set = sprite_tiles :tiles, count: 1, colors: :ink
      image :pose, tiles_from: :tiles, pieces: [[0, 0, 0]]
      sprite :pose, at: [40, 40]
      game_loop do
        set.copy_from :kinds, at: 1, count: 1, to: 0
      end
    end
  end
end
