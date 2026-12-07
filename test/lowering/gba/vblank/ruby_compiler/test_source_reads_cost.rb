# frozen_string_literal: true

require "test_helper"

# A part whose method per-frame code calls many times: each call looks the method's tree up again
# (RubyCompiler::Source.method_tree).
class SourceCostNudger
  def initialize = @x = 0
  attr_reader :x

  def nudge(by) = @x += by
end

# What finding a method's or a block's tree costs the build. A big game looks trees up a hundred
# thousand times, so a look-up must not ask the file system each time: whether a game's file changed
# is asked once a build, and a game with twice the calls asks it no more often.
class TestSourceReadsCost < Minitest::Test
  def test_the_files_checked_for_change_do_not_grow_with_the_calls
    few = file_checks do
      nudger = SourceCostNudger.new
      game_loop do
        nudger.nudge(1)
        nudger.nudge(2)
      end
    end
    many = file_checks do
      nudger = SourceCostNudger.new
      game_loop do
        nudger.nudge(1)
        nudger.nudge(2)
        nudger.nudge(3)
        nudger.nudge(4)
        nudger.nudge(5)
        nudger.nudge(6)
        nudger.nudge(7)
        nudger.nudge(8)
      end
    end

    assert_equal few, many, "the build checked its files #{few} times for 2 calls and #{many} for 8"
  end

  # Two lambdas on one line are told apart by the column each starts at, which Ruby gives only from
  # the block's compiled code, under a lock Ractors share (Source.block_start_column). A build asks
  # it once a lambda, however often per-frame code calls it.
  def test_the_columns_asked_do_not_grow_with_the_calls
    few = columns_asked do
      k = 0
      up, down = -> { k += 2 }, -> { k -= 1 }
      game_loop do
        up.call
        down.call
      end
    end
    many = columns_asked do
      k = 0
      up, down = -> { k += 2 }, -> { k -= 1 }
      game_loop do
        up.call
        down.call
        up.call
        down.call
        up.call
        down.call
        up.call
        down.call
      end
    end

    assert_equal few, many, "the build asked #{few} columns for 2 calls and #{many} for 8"
  end

  # A block written once and run many times by setup is a new Proc each time, of the same code: its
  # column is asked once all the same.
  def test_the_columns_asked_do_not_grow_with_the_procs_of_one_block
    few = columns_asked do
      k = 0
      2.times do |at|
        func(:"up_#{at}") { k += 2 }; func(:"down_#{at}") { k -= 1 } # rubocop:disable Style/Semicolon -- two blocks on one line
      end
      game_loop do
        up_0
        down_0
      end
    end
    many = columns_asked do
      k = 0
      8.times do |at|
        func(:"up_#{at}") { k += 2 }; func(:"down_#{at}") { k -= 1 } # rubocop:disable Style/Semicolon -- two blocks on one line
      end
      game_loop do
        up_0
        down_0
      end
    end

    assert_equal few, many, "the build asked #{few} columns for 4 blocks and #{many} for 16"
  end

  private

  # The times the lock Ractors share is taken while +game+ is built.
  def columns_asked(&)
    counted(proc { |point| point.method_id == :flock }, &)
  end

  # The times File.mtime is asked while +game+ is built.
  def file_checks(&)
    counted(proc { |point| point.method_id == :mtime && point.self == File }, &)
  end

  # The C calls +wanted+ picks while +game+ is built.
  def counted(wanted, &game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    asked = 0
    trace = TracePoint.new(:c_call) { |point| asked += 1 if wanted.call(point) }
    trace.enable(target_thread: Thread.current) { built.program }
    asked
  end
end
