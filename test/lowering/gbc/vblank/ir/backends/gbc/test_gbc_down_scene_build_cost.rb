# frozen_string_literal: true

require "test_helper"
require "open3"

# What it costs a build to find which changes to a background can run while its scene is down
# (IR::DownSceneChanges), counted in work and never seconds (see "A speed check counts work" in
# .claude/rules/testing.md). A lowering asks it of every `set_tile` it writes. The answer is one for
# the background, so going over every change to that background each time made the work grow with
# the square of the cells.
#
# The game has two scenes, cells one of them writes and a routine both call. It is built in a Ruby
# of its own, where the counts are put on the library's methods without reaching another test.
class TestGBCDownSceneBuildCost < Minitest::Test
  RUBY = RbConfig.ruby
  LIB = VBlank.root.join("lib").to_s

  # Builds the game once for each "cells:routines" given, and prints for each the changes whose
  # routine was looked for and the times the program was gone over for what a routine can reach.
  COUNT_WORK = <<~'SCRIPT'
    require "vblank"
    require "stringio"
    require "tempfile"

    module Work
      class << self
        attr_accessor :changes, :program_walks
      end

      module OnDownScenes
        def routine_holding(node)
          Work.changes += 1
          super
        end
      end

      module OnReach
        def routines_called_from(...)
          Work.program_walks += 1
          super
        end
      end
    end

    VBlank::IR::DownSceneChanges.singleton_class.prepend(Work::OnDownScenes)
    VBlank::IR::Reach.singleton_class.prepend(Work::OnReach)

    ARGV.each do |sizes|
      cells, routines = sizes.split(":").map { Integer(_1) }
      lines = ->(count, &line) { Array.new(count, &line).join("\n") }
      file = Tempfile.new(["down_scene_cost", ".rb"])
      file.write(<<~GAME)
        VBlank.game("DOWN", consoles: %i[gbc]) do
          screen :tiled
          image(:g_tile, "#" => :green) { "########\\n" * 8 }
          image(:w_tile, "#" => :white) { "########\\n" * 8 }
          tiles :ground, "g" => :g_tile, "w" => :w_tile
          mode = :one
          first = nil
          scene(:one) do
            first = background :one_ground, tiles: :ground, map: ["g" * 32] * 30
            #{lines.call(cells) { "first.set_tile #{_1 % 20}, #{_1 / 20 % 18}, \"w\"" }}
            call :stamp
            #{lines.call(routines) { "call :helper_#{_1}" }}
            mode = :two if pressed(:a)
          end
          scene(:two) do
            background :two_ground, tiles: :ground, map: ["w" * 32] * 30
            call :stamp
            mode = :one if pressed(:a)
          end
          func(:stamp) { first.set_tile 1, 1, "w" }
          #{lines.call(routines) { "func(:helper_#{_1}) { }" }}
          game_loop { call mode }
        end
      GAME
      file.close
      load file.path
      Work.changes = Work.program_walks = 0
      VBlank.registered_games.last.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
      puts "#{Work.changes} #{Work.program_walks}"
    end
  SCRIPT

  def test_the_cells_of_a_background_are_gone_over_once_however_many_are_written
    cells = 200
    changes, = work_of_builds("#{cells}:0").first

    assert_operator changes, :>=, cells, "the count is not on what a build does any more"
    assert_operator changes, :<=, 3 * cells
  end

  def test_the_program_is_not_gone_over_again_for_each_routine
    few, many = work_of_builds("2:4", "2:40").map(&:last)

    assert_operator few, :>, 0, "the count is not on what a build does any more"
    assert_equal few, many
  end

  private def work_of_builds(*sizes)
    output, status = Open3.capture2e({ "VBLANK_PARALLEL" => "0" }, RUBY, "-I", LIB, "-e", COUNT_WORK, *sizes)

    assert_predicate status, :success?, output
    output.lines.last(sizes.size).map { |line| line.split.map(&:to_i) }
  end
end
