# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "scene_color_games"

# One scene of a pair of sprites in fifteen colours each, written as a class. Every scene's colours differ (+level+ is
# the blue each uses), so the three scenes need six sets of fifteen colours in all and fit the Genesis's four only with
# each scene's colours taking turns.
class GenesisColoredScene < VBlank::Scene
  def initialize(first_image, second_image, ticks)
    @ticks = ticks
    sprite first_image, at: [16, 16]
    sprite second_image, at: [48, 16]
  end

  def update = @ticks.n += 1
end

class GenesisTicks
  attr_accessor :n

  def initialize = @n = 0
end

# Scene classes run by `current.update`, each with colours of its own, on the Genesis: the build gives each scene its own
# colours and tiles as it does for scene blocks and `call`, so a game that fits that way fits this way (the interpreter is
# the answer key, checked on every pass).
class TestSceneClassesOnTheGenesis < Minitest::Test
  include RubyAnswers

  Genesis = VBlank::IR::Backends::Genesis

  def test_scene_classes_run_by_one_variable_get_their_own_colours
    program = built_program(:compiled) do
      screen :tiled
      fifteen = ->(blue) { Array.new(64) { |i| SceneColorGames.widened([i % 5, (i / 8) % 3, blue]) } }
      3.times do |scene|
        2.times { |which| image :"pose_#{scene}_#{which}", width: 8, height: 8, data: fifteen.(1 + (scene * 2) + which) }
      end
      ticks = GenesisTicks.new
      first = scene GenesisColoredScene, :pose_0_0, :pose_0_1, ticks
      second = scene GenesisColoredScene, :pose_1_0, :pose_1_1, ticks
      third = scene GenesisColoredScene, :pose_2_0, :pose_2_1, ticks
      current = first
      pass = 0
      game_loop do
        pass += 1
        current = second if pass >= 5
        current = third if pass >= 9
        current.update
      end
    end
    program = program.copy.tap { |copy| copy.console = :genesis }

    # The three scenes are picked by one dispatch, which is what lets each have colours of its own.
    assert_equal 1, program.walk.count { |node| node.kind == :case }
    Genesis.new.build(program)
    Genesis::CheckedRun.new.run(program, frames: 14)
  end
end
