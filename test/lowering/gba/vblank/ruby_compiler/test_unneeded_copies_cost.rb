# frozen_string_literal: true

require "test_helper"

# A part whose method a game calls many times with numbers it changes: each call keeps those numbers
# in copies of its own (RubyCompiler::Methods#parameter), which the build leaves out once the whole
# game is known.
class CostNudger
  def initialize = @x = 0
  attr_reader :x

  def nudge(by, limit) = @x = (@x + by).clamp(0, limit)
end

# A part with a flag the game flips, which its methods hand on to one another.
class CostFlagger
  def initialize = @on = false
  def flip = @on = !@on
  def handed = once(now: @on)
  def once(now:) = twice(now: now)
  def twice(now:) = now ? 3 : 1
  def in_place = @on ? 3 : 1
end

# What leaving out the copies costs the build (IR::UnneededCopies, from
# Builder#drop_unneeded_field_copies): the program's nodes the pass visits, counted as it runs. A game
# with twice the calls has twice the copies and about twice the program, so a pass that walks the
# program once for each copy visits about four times the nodes, and one that walks it a few times in
# all about twice. A big game makes thousands of copies, so only the second finishes.
class TestUnneededCopiesCost < Minitest::Test
  def test_the_nodes_visited_grow_with_the_program_not_with_copies_times_program
    few = nodes_visited do
      nudger = CostNudger.new
      k = 0
      m = 0
      game_loop do
        k += 1
        m += 2
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
      end
    end
    many = nodes_visited do
      nudger = CostNudger.new
      k = 0
      m = 0
      game_loop do
        k += 1
        m += 2
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
        nudger.nudge(k, m)
      end
    end

    assert_operator many, :<=, few * 2.5, "the pass visited #{few} nodes for 8 calls and #{many} for 16"
  end

  # A flag handed on through methods is a copy for each, of a test. Left out, each copy's read is its
  # test, and the test asked of the last is the flag's own: one comparison, as the flag tested where
  # it is read, never a test of a test.
  def test_a_flag_handed_through_methods_costs_what_the_flag_tested_in_place_costs
    handed = emitted_size do
      flagger = CostFlagger.new
      k = 0
      game_loop do
        flagger.flip if pressed(:a)
        k += flagger.handed
      end
    end
    in_place = emitted_size do
      flagger = CostFlagger.new
      k = 0
      game_loop do
        flagger.flip if pressed(:a)
        k += flagger.in_place
      end
    end

    assert_operator handed, :<=, in_place, "a flag handed through two methods emits more than the flag tested in place"
  end

  private

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end

  # The nodes IR::UnneededCopies visits as +game+ is built: each a call of Node#walk_tree_afresh made
  # while the pass runs. The trace changes nothing while setup runs, which the compiler watches.
  def nodes_visited(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    visited = 0
    in_pass = 0
    trace = TracePoint.new(:call, :return) do |point|
      case point.method_id
      when :drop_unneeded_field_copies then in_pass += point.event == :call ? 1 : -1
      when :walk_tree_afresh then visited += 1 if point.event == :call && in_pass.positive?
      end
    end
    trace.enable(target_thread: Thread.current) { built.program }
    visited
  end
end
