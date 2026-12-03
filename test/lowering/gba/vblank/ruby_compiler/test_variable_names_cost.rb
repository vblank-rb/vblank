# frozen_string_literal: true

require "test_helper"

# A part whose method per-frame code calls many times with a test it works out: each call keeps the
# answer in a variable of its own, named `on`, `on_2`, `on_3` and on (Builder#free_variable_name).
class NamesCostNudger
  def initialize = @x = 0
  attr_reader :x

  def nudge(on)
    @x += 1 if on
  end
end

# What naming a build's variables costs. A big game makes thousands of copies under one name, so
# finding the next free name must not try every name before it again: a game with twice the calls
# tries about twice the names, not four times.
class TestVariableNamesCost < Minitest::Test
  def test_the_names_tried_grow_with_the_calls_not_with_their_square
    few = names_tried do
      nudger = NamesCostNudger.new
      k = 0
      game_loop do
        k += 1
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
      end
    end
    many = names_tried do
      nudger = NamesCostNudger.new
      k = 0
      game_loop do
        k += 1
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
        nudger.nudge(k > 3)
      end
    end


    assert_operator many, :<=, few * 2.5, "the build tried #{few} names for 16 calls and #{many} for 32"
  end

  private

  # The names Builder#free_variable_name tries while +game+ is built: each a Symbol it makes and
  # looks up in the builder's names.
  def names_tried(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    tried = 0
    in_search = 0
    trace = TracePoint.new(:call, :return, :c_call) do |point|
      case point.event
      when :call, :return then in_search += point.event == :call ? 1 : -1 if point.method_id == :free_variable_name
      else tried += 1 if point.method_id == :include? && in_search.positive?
      end
    end
    trace.enable(target_thread: Thread.current) { built.program }
    tried
  end
end
