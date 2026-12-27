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

  # The scene reads the sprite above its line, so it is walked once ahead (RubyCompiler::Rehearsal),
  # and the turn and the size are variables the build makes there, where the first verb asks.
  def test_a_sprite_made_again_below_the_lines_that_change_it_has_everything_back
    agrees("turn, size and place back at the line", reads: %i[angle size x y seen], passes: 5) do
      screen :tiled
      image(:dot, "#" => :white) { "########\n" * 8 }
      angle = x = y = seen = pass = 0
      size = 1.0
      b = nil
      scene :only do
        pass += 1
        if b
          b.turn 30
          b.scale 2.0
          b.x += 3
          b.y += 4
          angle = b.angle
          size = b.scale
          x = b.x
          y = b.y
        end
        if pass.odd?
          b = sprite :dot, at: [40, 30]
          seen += b.angle + b.x + b.y
        end
      end
      mode = 0
      game_loop do
        case mode
        when 0 then call :only
        end
      end
    end
  end
end
