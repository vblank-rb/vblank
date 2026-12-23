# frozen_string_literal: true

require "test_helper"
require "differential"
require "status_bar_games"

# Two scenes, each with a background of its own name, both drawn with one list that `recolor`
# changes. The list changes while a scene is away, so each scene's background must be brought up
# to date as its scene comes up. Every game here is played on the interpreter and on each run's
# own build, which checks every frame.
class TestRecolorListAcrossScenes < Minitest::Test
  include Differential
  include StatusBarGames

  # A screen of two lists and two scenes, `background` :first in one and :second in the other.
  def declare_two_scenes(game)
    game.instance_eval do
      screen :tiled
      colors :shared, %i[transparent red green blue]
      colors :s0, %i[transparent yellow white red]
      colors :s1, %i[transparent cyan magenta red]
      image :art, width: 8, height: 8, colors: :shared, data: ([:red] * 24) + ([:green] * 24) + ([:blue] * 16)
      tiles :ground, "#" => :art
      scene(:one) { background(:first, tiles: :ground, map: Array.new(32) { "#" * 32 }).draw_with({ shared: :shared }) }
      scene(:two) { background(:second, tiles: :ground, map: Array.new(32) { "#" * 32 }).draw_with({ shared: :shared }) }
    end
  end

  # The list goes back to its own colors on a pass that also changes the scene.
  def test_a_list_walked_while_the_scenes_take_turns_shows_on_each
    test = self
    prog = compiled_program("Two scenes of one list") do
      test.declare_two_scenes(self)
      state = var :state, 0
      tick = var :tick, 0
      game_loop do
        tick += 1
        recolor :shared, %i[s0], showing: (tick / 5) % 2
        state = (tick / 8) % 2
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end

    assert_backends_agree(prog, frames: 60)
  end

  def test_a_list_put_back_as_a_scene_takes_over_shows_its_own_colors_there
    test = self
    prog = compiled_program("A list put back as a scene comes") do
      test.declare_two_scenes(self)
      state = var :state, 0
      tick = var :tick, 0
      step = var :step, 2
      game_loop do
        tick += 1
        step = 0 if tick == 10
        step = 1 if tick == 14
        if tick == 18
          step = 2
          state = 1
        end
        recolor :shared, %i[s0 s1], showing: step
        call({ 0 => :one, 1 => :two }, number: :state)
      end
    end

    assert_backends_agree(prog, frames: 40)
  end
end
