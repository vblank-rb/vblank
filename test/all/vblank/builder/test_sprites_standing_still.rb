# frozen_string_literal: true

require "test_helper"
require "compiled_program"

# A sprite that stands still for a while and then changes one thing about itself. A console's build
# may leave a sprite that has not changed as it was written in the console's sprite table, so each
# change comes after enough passes for every sprite to have stood still, and to be left there for
# some, and the picture after it is the interpreter's.
class TestSpritesStandingStill < Minitest::Test
  include CompiledProgram

  # One change every twenty passes: a count that goes on every other pass, each change at ten of it.
  private def changing_program
    compiled_program do
      screen :tiled
      colors :two, %i[transparent red green]
      image(:split, width: 16, height: 8, colors: :two, places: ([1] * 8 + [2] * 8) * 8)
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:wide, "g" => :green) { (["g" * 24] * 16).join("\n") }
      image(:big, "w" => :white) { (["w" * 16] * 16).join("\n") }
      image(:mark, "y" => :yellow) { (["y" * 8] * 8).join("\n") }
      colors :hurt, %i[transparent blue white]
      corner = sprite :corner, image: :dot, at: [0, 0]
      edge = sprite :edge, image: :big, at: [-4, -4]
      turner = sprite :turner, facing: { right: :split, left: mirror(:split) }, at: [16, 8]
      dyed = sprite :dyed, image: :split, at: [48, 8]
      grower = sprite :grower, facing: { small: :dot, large: :wide }, at: [80, 8]
      leaver = sprite :leaver, image: :big, at: [120, 8]
      hider = sprite :hider, image: :dot, at: [150, 8]
      twin = sprite :twin, image: :dot, at: [40, 60]
      other_twin = sprite :other_twin, image: :dot, at: [48, 61]
      red = sprite :red, image: :dot, at: [100, 60]
      yellow = sprite :yellow, image: :mark, at: [104, 64]
      draw_in_order(twin, other_twin, red, yellow)
      last = sprite :last, image: :big, at: [180, 80]
      t = 0
      beat = 0
      game_loop do
        beat += 1
        if beat == 2
          beat = 0
          t += 1
        end
        turner.face :left if t == 10
        dyed.draw_with :hurt if t == 20
        grower.face :large if t == 30
        grower.face :small if t == 40
        leaver.x = -40 if t == 50
        leaver.x = 120 if t == 60
        hider.hide if t == 70
        hider.show if t == 80
        last.hide if t == 90
        last.show if t == 100
        if t == 110
          twin.x = 48
          twin.y = 61
          other_twin.x = 40
          other_twin.y = 60
        end
        if t == 120
          red.x = 104
          red.y = 64
          yellow.x = 100
          yellow.y = 60
        end
        if t >= 130 && t < 138
          corner.x += 1
          turner.x += 1
          dyed.x += 1
          grower.x += 1
          leaver.y += 1
          hider.y += 1
          last.x -= 1
        end
        edge.x = 200 if t == 141
        edge.x = -4 if t == 171
        if t == 150
          n = 0
          20_000.times { n += 1 }
        end
        turner.face :right if t == 151
        grower.face :large if t == 160
      end
    end
  end

  def test_a_change_after_standing_still_shows
    game_player.run(changing_program, frames: 380)
  end

  # The sprite declared first is the first one placed, which takes the last entry of the console's
  # table. It stands as a small picture among big ones long enough to be left there, turns big while
  # everything is moving, and stands again.
  private def grown_while_moving_program
    compiled_program do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:big, "w" => :white) { (["w" * 16] * 16).join("\n") }
      first = sprite :first, facing: { small: :dot, large: :big }, at: [40, 40]
      second = sprite :second, image: :big, at: [80, 40]
      third = sprite :third, image: :big, at: [120, 40]
      t = 0
      game_loop do
        t += 1
        if t >= 40 && t < 60
          first.x += 1
          second.x += 1
          third.x += 1
        end
        first.face :large if t == 50
      end
    end
  end

  def test_the_first_sprite_placed_changes_size_while_others_move_and_then_all_stand
    game_player.run(grown_while_moving_program, frames: 110)
  end

  # A sprite behind a background, moved between layers where it stands: nothing about it changes
  # but how far back it is drawn.
  private def changing_layer_program
    compiled_program do
      screen :tiled
      image(:arch, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:guy, "#" => :red) { (["#" * 16] * 8).join("\n") }
      tiles :arches, "#" => :arch
      layers :walking, :scenery, :upper
      layer(:scenery) { background :arch_bg, tiles: :arches, map: (0...20).map { ("#" * 13) + (" " * 17) } }
      hero = layer(:upper) { sprite :guy, at: [96, 64] }
      t = 0
      depth = 0
      game_loop do
        t += 1
        depth = 1 - depth if (t % 16) == 0
        hero.put_in_layer %i[upper walking], showing: depth
      end
    end
  end

  def test_a_still_sprite_moved_behind_a_background_goes_behind_it
    game_player.run(changing_layer_program, frames: 70)
  end

  # Two scenes with as many sprites at the same places, each scene left and entered again.
  private def scenes_program
    compiled_program do
      screen :tiled
      image(:dot, "r" => :red) { (["r" * 8] * 8).join("\n") }
      image(:mark, "y" => :yellow) { (["y" * 8] * 8).join("\n") }
      room = :one
      t = 0
      scene :one do
        sprite :a1, image: :dot, at: [40, 40]
        sprite :a2, image: :dot, at: [60, 40]
        t += 1
        room = :two if t == 16
        room = :two if t == 48
      end
      scene :two do
        sprite :b1, image: :mark, at: [40, 40]
        sprite :b2, image: :dot, at: [60, 40]
        t += 1
        room = :one if t == 32
        room = :one if t == 50
      end
      game_loop { call room }
    end
  end

  def test_a_scene_left_and_entered_again_shows_its_own_sprites
    game_player.run(scenes_program, frames: 70)
  end

  # A sprite's picture the game paints, painted anew under sprites that have not changed. Each byte
  # is two pixels, each a place in the list of colours.
  private def repainted_program
    compiled_program do
      screen :tiled
      colors :ink, %i[transparent red green]
      pixels = Array.new(32, 0x11, width: :byte)
      tag = image :tag, from: pixels, width: 8, height: 8, colors: :ink
      sprite :one, image: :tag, at: [40, 40]
      sprite :two, image: :tag, at: [60, 40]
      t = 0
      game_loop do
        t += 1
        if t == 16
          pixels.size.times { |i| pixels[i] = 0x22 }
          tag.changed
        end
      end
    end
  end

  def test_a_picture_painted_anew_under_a_still_sprite_shows
    game_player.run(repainted_program, frames: 30)
  end
end
