# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A sprite a scene body makes is a new sprite in Ruby each time the body runs: upright and at its
# drawn size, whatever an earlier pass turned or resized. Only the Advance turns and resizes
# sprites.
class TestSpriteTurnAndSizeMadeByAScene < Minitest::Test
  include RubyAnswers

  def test_the_way_a_scene_made_sprite_points_starts_over
    agrees("hero.turn 30 between makes", reads: %i[turn pointing], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      pointing = 0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
      end
      scene :mover do
        hero.turn 30
        pointing = hero.angle
      end
      game_loop do
        turn += 1
        call(turn % 3 == 1 ? :first : :mover)
      end
    end
  end

  def test_the_size_of_a_scene_made_sprite_starts_over
    agrees("hero.scale 2.0 between makes", reads: %i[turn size], passes: 6) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      hero = nil
      turn = 0
      size = 0.0
      scene :first do
        hero = sprite :left_dot, image: :dot, at: [8, 16]
        size = hero.scale
      end
      scene :mover do
        hero.scale 1.5
        size = hero.scale
      end
      game_loop do
        turn += 1
        call(turn % 3 == 1 ? :first : :mover)
      end
    end
  end
end
