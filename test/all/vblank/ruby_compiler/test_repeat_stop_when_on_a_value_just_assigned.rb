# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part that finds out, with a `repeat`, whether any of its strips stands taller than a wall.
class StripWatcher
  def initialize(builder, heights, depth)
    @b = builder
    @heights = heights
    @depth = depth
    @shows = 0
    @steps = 0
  end

  def in_front_of_walls
    @shows = 0
    @b.repeat(@heights, stop_when: @shows == 1) do |step|
      @steps += 1
      @shows = 1 if @depth[step] < 5
    end
    @shows == 1
  end

  attr_reader :steps
end

# `stop_when:` is asked on every turn, so a value the line before the `repeat` set, and the loop's
# body changes, is read again each turn and not taken as the number just assigned.
class TestRepeatStopWhenOnAValueJustAssigned < Minitest::Test
  include RubyAnswers

  def test_a_stop_on_a_field_set_just_before_the_loop_stops_where_the_body_sets_it
    # The turns taken are not read back by name: plain Ruby here takes `stop_when:`'s value once,
    # where the game asks it before every turn, so they have no Ruby answer.
    agrees("stop on a field", reads: %i[seen], passes: 3, wrong_by_name: %i[turns watcher]) do
      depth = [9, 9, 4, 9, 9, 9]
      seen = 0
      turns = 0
      watcher = StripWatcher.new(self, 6, depth)
      game_loop do
        seen = watcher.in_front_of_walls ? 1 : 0
        turns = watcher.steps
      end
    end
  end

  def test_the_console_stops_the_loop_at_the_turn_the_body_sets_the_field
    program = built_program(:compiled) do
      depth = [9, 9, 4, 9, 9, 9]
      turns = 0
      watcher = StripWatcher.new(self, 6, depth)
      game_loop do
        watcher.in_front_of_walls
        turns = watcher.steps
      end
    end

    assert_equal 3, game_player.run(program, frames: 1)[:turns]
  end

  def test_a_stop_on_a_local_set_just_before_the_loop_stops_where_the_body_sets_it
    program = built_program(:compiled) do
      turns = 0
      game_loop do
        done = 0
        turns = 0
        repeat(6, stop_when: done == 1) do
          turns += 1
          done = 1 if turns == 2
        end
      end
    end

    assert_equal 2, game_player.run(program, frames: 1)[:turns]
  end

  def test_a_stop_of_plain_false_never_stops_early_and_plain_true_stops_before_the_first_turn
    program = built_program(:compiled) do
      never = 0
      at_once = 0
      game_loop do
        never = 0
        at_once = 0
        repeat(4, stop_when: false) { never += 1 }
        repeat(4, stop_when: true) { at_once += 1 }
      end
    end
    run = game_player.run(program, frames: 1)

    assert_equal [4, 0], [run[:never], run[:at_once]]
  end

  def test_plain_ruby_agrees_that_a_true_stop_runs_no_turn_and_a_false_one_runs_all
    agrees("repeat with a plain stop", reads: %i[never at_once], passes: 2) do
      never = 0
      at_once = 0
      game_loop do
        never = 0
        at_once = 0
        repeat(4, stop_when: false) { never += 1 }
        repeat(4, stop_when: true) { at_once += 1 }
      end
    end
  end

  def test_a_number_given_as_the_stop_holds_unless_it_is_zero
    agrees("repeat with a number stop", reads: %i[zero three], passes: 2) do
      zero = 0
      three = 0
      game_loop do
        zero = 0
        three = 0
        repeat(4, stop_when: 0) { zero += 1 }
        repeat(4, stop_when: 3) { three += 1 }
      end
    end
  end
end
