# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A pack of verbs of the game's own (`uses`), written in public verbs.
module GamePackStripes
  def paint_stripe(row, color) = fill_rect(0, row, 240, 6, color)
end

# A part that asks the game for a verb of the pack through the game it was handed.
class GamePackPainter
  def initialize(build) = @build = build

  def paint(row) = @build.paint_stripe(row, :red)
end

# A scene whose part is handed the scene, and asks it for a verb of the pack.
class GamePackScene < VBlank::Scene
  def initialize = @painter = GamePackPainter.new(self)
  def update = @painter.paint(40)
end

# The verbs of a game's own pack (`uses`) called in per-frame code of a game on the compiler: by their bare name in the
# game's code, and through the game a part was handed. Each plays as on today's front end, picture for picture.
class TestGamePacks < Minitest::Test
  include RubyAnswers

  PASSES = 12

  def test_a_verb_of_a_pack_called_by_its_name_and_through_a_part_draws_as_on_the_old_front_end
    game = proc do
      screen :bitmap
      uses GamePackStripes
      painter = GamePackPainter.new(self)
      n = 0
      game_loop do
        n += 1
        clear_screen :black
        paint_stripe(10 + n, :white)
        painter.paint(100 - n) if n > 4
      end
    end
    expected = seen(:rewritten, &game)
    assert_operator expected.uniq.size, :>, 1, "the game must change as it plays"
    assert_equal expected, seen(:compiled, &game), "built on the compiler, the game plays otherwise"
  end

  # A scene class's part is handed the scene, and a verb of the game's own pack asked of the scene is the game's, as a part
  # handed the game asks it.
  def test_a_verb_of_a_pack_asked_of_a_scene_is_the_games
    game = proc do
      screen :bitmap
      uses GamePackStripes
      clear_screen :black
      play = scene GamePackScene
      game_loop { play.update }
    end
    stripe = seen(:compiled, &game)
    assert_equal 1, stripe.drop(1).uniq.size, "the stripe stays, from the first pass on"
    blank = seen(:compiled) do
      screen :bitmap
      clear_screen :black
      game_loop { wait_vblank }
    end
    refute_equal blank.last, stripe.last, "the stripe is never drawn"
  end

  private

  # The picture each pass shows.
  def seen(front_end, &game)
    pictures = []
    player = game_player
    player.each_vblank { pictures << player.screen.shown.hash }
    player.run(built_program(front_end, &game), frames: PASSES)
    pictures
  end
end
