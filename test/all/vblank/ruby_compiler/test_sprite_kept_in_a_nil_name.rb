# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A name that starts as nil above the loop, takes a sprite made on some pass, and reads the
# sprite's fields after: held to Ruby's answer every pass.
class TestSpriteKeptInANilName < Minitest::Test
  include RubyAnswers

  def test_a_sprite_made_in_a_routine_is_kept_in_a_name_that_started_nil
    agrees("sprite in a nil name", reads: %i[seen], passes: 4, on: COMPILER) do
      hero = nil
      seen = 0
      image(:hero, "#" => :red) { "#" }
      func :play do
        hero = sprite :hero, at: [1, 2] if hero.nil?
        seen = hero.x
      end
      game_loop { call :play }
    end
  end

  def test_the_kept_sprite_moves_over_many_passes
    agrees("kept sprite moves", reads: %i[seen_x seen_y], passes: 6, on: COMPILER) do
      hero = nil
      seen_x = seen_y = 0
      image(:hero, "#" => :red) { "#" }
      func :play do
        hero = sprite :hero, at: [10, 20] if hero.nil?
        hero.x += 2
        hero.y -= 1
        seen_x = hero.x
        seen_y = hero.y
      end
      game_loop { call :play }
    end
  end

  def test_a_sprite_the_console_draws_is_kept_the_same_way
    agrees("tiled sprite in a nil name", reads: %i[seen], passes: 5, on: COMPILER) do
      screen :tiled
      hero = nil
      seen = 0
      image(:hero, "#" => :red) { "#" }
      func :play do
        hero = sprite :hero, at: [8, 8] if hero.nil?
        hero.x += 3
        seen = hero.x
      end
      game_loop { call :play }
    end
  end
end
