# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "compiled_program"

# A sprite a scene body makes is a new sprite in Ruby each time the body runs, at its `at:` and
# with its other settings as the line gives them. The game puts the one sprite back to that.
class TestSpriteMadeBySceneEachPass < Minitest::Test
  include RubyAnswers
  include CompiledProgram

  def test_a_sprite_a_scene_makes_starts_over_at_its_place_each_pass
    agrees("hero = sprite at: [8, 16] in a scene, moved by another", reads: %i[turn lx], passes: 4) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      lx = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :mover do
        hero.x += 2
        lx = hero.x
      end
      game_loop do
        turn += 1
        call(turn.odd? ? :first : :mover)
      end
    end
  end

  def test_the_y_starts_over_too_when_the_scene_runs_every_third_pass
    agrees("hero.y += 3 between makes", reads: %i[turn ly], passes: 8) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      ly = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :mover do
        hero.y += 3
        ly = hero.y
      end
      game_loop do
        turn += 1
        call(turn % 3 == 1 ? :first : :mover)
      end
    end
  end

  # Pass 2 makes the sprite and draws it in green; passes 1 and 3 make it, in its own colours, red.
  # The body shows only on the passes it runs, so each pass runs it.
  def test_the_colours_of_a_scene_made_sprite_start_over
    program = compiled_program do
      screen :tiled
      colors :red_list, [:transparent, :red]
      colors :other, [:transparent, :green]
      image(:dot, width: 8, height: 8, colors: :red_list, places: Array.new(64, 1))
      hero = nil
      turn = 0
      func :first do
        hero = sprite :dot, at: [8, 16]
        hero.draw_with :other if turn == 2
      end
      game_loop do
        turn += 1
        call :first
      end
    end
    seen = [1, 2, 3].map { |pass| game_player.run(program, frames: pass + framework_drawing_lag).screen.pixel(10, 18) }
    red = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))
    green = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:green))

    assert_equal [red, green, red], seen
  end

  # Pass 2 makes the sprite and puts it behind the ground; passes 1 and 3 make it in front.
  def test_the_layer_of_a_scene_made_sprite_starts_over
    program = compiled_program do
      screen :tiled
      image(:field, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:dot, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :field
      layers :behind, :ground, :front
      layer(:ground) { background :world, tiles: :set, map: "###\n###\n###" }
      hero = nil
      turn = 0
      func :first do
        hero = layer(:front) { sprite :dot, at: [8, 16] }
        hero.put_in_layer %i[front behind], showing: 1 if turn == 2
      end
      game_loop do
        turn += 1
        call :first
      end
    end
    seen = [1, 2, 3].map { |pass| game_player.run(program, frames: pass + framework_drawing_lag).screen.pixel(10, 18) }
    red = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:red))
    blue = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:blue))

    assert_equal [red, blue, red], seen
  end

  # A sprite hidden by one pass is shown again where its line makes it again, as a new sprite is.
  def test_a_hidden_sprite_is_shown_again_where_the_scene_makes_it_again
    program = compiled_program do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :hider do
        hero.hide
      end
      scene :idle do
        turn += 0
      end
      game_loop do
        turn += 1
        call(turn == 2 ? :hider : turn == 3 ? :first : turn == 1 ? :first : :idle)
      end
    end
    white = VBlank::Testing.shown(VBlank::Graphics::Color.resolve(:white))

    shown = [1, 2, 3].map { |pass| game_player.run(program, frames: pass + framework_drawing_lag).screen.pixel(10, 18) }

    assert_equal [white, 0, white], shown
  end
end
