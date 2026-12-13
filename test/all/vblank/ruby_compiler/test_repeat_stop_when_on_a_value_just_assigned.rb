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
    agrees("stop on a field", reads: %i[seen], passes: 3) do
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

  def test_a_stop_that_is_plain_false_is_refused_in_plain_words
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        game_loop { repeat(3, stop_when: false) { nil } }
      end
    end

    assert_match(/stop_when: false/, error.message)
    assert_match(/test_repeat_stop_when_on_a_value_just_assigned\.rb:\d+/, error.message)
  end
end
