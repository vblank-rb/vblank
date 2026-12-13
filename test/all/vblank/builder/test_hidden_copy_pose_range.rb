# frozen_string_literal: true

require "test_helper"

# A pose picked by a copy of a table's entry needs no range check when the table's entries are all
# poses and nothing else writes the copy (Builder::Sprites#always_within?). Any other write of the
# copy, of any kind, brings the check back, and asking how often it is written costs the same for
# every pick.
class TestHiddenCopyPoseRange < Minitest::Test
  Build = VBlank::IR::Build

  # The copy is a pose, 1, until a pass adds 6 to it: 7 names none, so the sprite keeps its pose.
  def test_a_pick_rewritten_by_a_step_under_a_test_keeps_its_range_check
    game = VBlank.game("POSE RANGE", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      image(:bar, "#" => :white) { "#{'#' * 8}\n" * 8 }
      blink = table :blink, [1, 1, 1]
      passes = var :passes, 0
      piece = sprite :piece, at: [16, 16], facing: { first: :dot, second: :bar }
      game_loop do
        pick = blink[passes % 3]
        pick += 6 if passes >= 1
        piece.face %i[first second], showing: pick
        passes += 1
      end
    end
    run = VBlank::IR::Backends::Reference.new.run(game.program(console: :gba), frames: 6)

    assert_equal :bar, run.sprite(:piece).pose
  end

  # Six sprites facing a pose picked by `blink[step]`, two poses, from a table of +entries+.
  private def pose_game(entries)
    VBlank.game("POSE PARAMETER", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
      image(:bar, "#" => :white) { "#{'#' * 8}\n" * 8 }
      blink = table :blink, entries
      step = var :step, 0
      pieces = (0...6).map { |n| sprite :"p#{n}", at: [8 + (n * 8), 16], facing: { first: :dot, second: :bar } }
      game_loop do
        pieces.each { |piece| piece.face %i[first second], showing: blink[step] }
        step = (step + 1) & 3
      end
    end
  end

  # The tests in the finished program that read the table's entry the pose is picked by, which is
  # what a range check of the pick is (the copy the verb made of the entry is left out by then).
  private def range_checks(program)
    program.walk.count do |node|
      node.kind == :if && node.cond.walk.any? { |part| part.kind == :table_get }
    end
  end

  # A pose picked from a table of poses by `face ..., showing:` needs no range check: the copy of
  # the number that verb keeps (the argument copy of VBlank's own `face`) is written once, and the
  # table holds only poses. With one entry that names no pose, each of the six keeps its check.
  def test_poses_picked_from_a_table_are_range_checked_only_where_an_entry_is_no_pose
    inside = pose_game([1, 1, 1, 1]).program(console: :gba)
    outside = pose_game([1, 1, 1, 2]).program(console: :gba)

    assert_equal 0, range_checks(inside)
    assert_equal 6, range_checks(outside)
    assert_equal :bar, VBlank::IR::Backends::Reference.new.run(inside, frames: 3).sprite(:p0).pose
  end

  # A copy noted as written once, written a second time by a statement added to the tree without
  # going through the builder's own recording, stops the build.
  def test_a_second_write_of_a_single_write_copy_stops_the_build
    builder = VBlank::Builder.new
    builder.note_single_write(:copy)
    builder.instance_eval { record(Build.set(:copy, Build.int(1))) }
    builder.program.add_child(Build.add(:copy, Build.int(6)))

    error = assert_raises(VBlank::BuildError) { builder.finalize_program }
    assert_match(/more than once/, error.message)
  end

  # A copy noted as written once and written once builds as any other.
  def test_a_single_write_copy_written_once_builds
    builder = VBlank::Builder.new
    builder.note_single_write(:copy)
    builder.instance_eval { record(Build.set(:copy, Build.int(1))) }

    builder.finalize_program

    assert_equal 1, builder.program.walk.count { |node| node.kind == :set && node.var == :copy }
  end

  # The nodes visited while a game with sprites each facing a pose picked from a table is built
  # grow in step with the sprites, exactly: the nodes of the second ten, then twenty, are the same
  # for every sprite. Going over the whole program for each pick would make each step dearer.
  def test_the_nodes_visited_building_poses_picked_from_a_table_grow_by_the_same_for_each_sprite
    nodes_visited_building(5) # the first build sets up what every build shares
    visited = [10, 20, 40].map { |sprites| nodes_visited_building(sprites) }

    assert_equal 2 * (visited[1] - visited[0]), visited[2] - visited[1]
  end

  private def nodes_visited_building(sprites)
    count = 0
    trace = TracePoint.new(:call) { |point| count += 1 if point.method_id == :walk_tree_afresh }
    trace.enable do
      VBlank.game("POSE PICKS", consoles: %i[gba], plain_ruby: :compiled) do
        screen :tiled
        image(:dot, "#" => :white) { "#{'#' * 8}\n" * 8 }
        image(:bar, "#" => :white) { "#{'#' * 8}\n" * 8 }
        blink = table :blink, [0, 1, 0, 1]
        step = var :step, 0
        pieces = (0...sprites).map { |n| sprite :"p#{n}", at: [8 + n, 16], facing: { first: :dot, second: :bar } }
        game_loop do
          pieces.each { |piece| piece.face %i[first second], showing: blink[step] }
          step = (step + 1) & 3
        end
      end.program(console: :gba)
    end
    count
  end
end
