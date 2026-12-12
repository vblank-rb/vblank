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
