# frozen_string_literal: true

require "test_helper"

# A game of two levels, each a floor and a sprite, which changes the level and picks its scene by
# the number in the same pass. +shape+ says where the pick is written. Also played by the Color's
# test of a pass that skips the pick.
module TwoLevelsGame
  include VBlank
  include SharedConstants

  # A pixel of the floor, and one of the sprite that stands on it.
  FLOOR = [100, 100].freeze
  SPRITE = [19, 19].freeze

  # The pass the game changes the level on, and the frames that are looked at around it.
  CHANGE = 4
  FRAMES = (2..7)

  private

  # The floor's and the sprite's colour on each of FRAMES.
  def seen(shape)
    program = two_levels(shape)
    FRAMES.map do |frames|
      screen = game_player.run(program, frames: frames).screen
      [screen.pixel(*FLOOR), screen.pixel(*SPRITE)]
    end
  end

  def two_levels(shape)
    b = Builder.new
    tile = SOLID_TILE
    b.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { tile }
      image(:blue_art, "#" => :blue) { tile }
      image(:white_dot, "#" => :white) { tile }
      image(:green_dot, "#" => :green) { tile }
      tiles :red_set, "#" => :red_art
      tiles :blue_set, "#" => :blue_art
      map = Array.new(30) { "#" * 40 }
      level = 0
      tick = 0
      scene(:one) do
        background :one_floor, tiles: :red_set, map: map
        sprite :white_dot, at: [16, 16]
      end
      scene(:two) do
        background :two_floor, tiles: :blue_set, map: map
        sprite :green_dot, at: [16, 16]
      end
      game_loop do
        tick += 1
        level = 1 if tick == CHANGE
        case shape
        when :in_the_loop
          call({ 0 => :one, 1 => :two }, number: level)
        when :inside_a_test
          if tick < CHANGE
            call({ 0 => :one, 1 => :two }, number: level)
          else
            call({ 0 => :one, 1 => :two }, number: level)
          end
        when :skipped_from_the_change
          call({ 0 => :one, 1 => :two }, number: level) if tick < CHANGE
        end
      end
    end
    b.finalize_program
    b.program
  end
end

# A pass shows one scene, its floor and its sprite, wherever the line that picks the scene is
# written.
class TestScenePickedInsideATest < Minitest::Test
  include TwoLevelsGame

  def test_a_pick_inside_a_test_shows_what_a_pick_in_the_loop_shows
    assert_equal seen(:in_the_loop), seen(:inside_a_test)
  end
end
