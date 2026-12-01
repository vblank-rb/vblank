# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose class gives its numbers names, as `game_variables` does in a file VBlank reads.
class ChosenNamePart
  VBlank::DSL::PlainRuby::InstanceVariables.name_game_variables(self, speed: :part_speed)
  VBlank::DSL::PlainRuby::InstanceVariables.name_game_variables(self, :scratch, saved: false)

  def initialize
    @speed = 1
    @scratch = 0
    @kept = 0
  end

  def step
    @speed += 2
    @scratch += 1
    @kept += 1
  end
end

# Another class that gives a number of its own the same name.
class ChosenNameTwin
  VBlank::DSL::PlainRuby::InstanceVariables.name_game_variables(self, other: :part_speed)

  def initialize = @other = 0
  def step = @other += 1
end

# `game_variables` on the compiler: the names it gives a class's numbers, and the ones it keeps out of a save
# (RubyCompiler::Places).
class TestChosenNames < Minitest::Test
  include RubyAnswers

  def test_a_number_takes_the_name_its_class_gives_it
    player = played_game(2, :compiled) do
      part = ChosenNamePart.new
      game_loop { part.step }
    end

    assert_equal 5, player[:part_speed]
  end

  def test_a_second_object_of_the_class_takes_the_next_name
    player = played_game(2, :compiled) do
      first = ChosenNamePart.new
      second = ChosenNamePart.new
      game_loop do
        first.step
        second.step
        second.step
      end
    end

    assert_equal [5, 9], %i[part_speed part_speed_2].map { |name| player[name] }
  end

  def test_a_name_another_variable_has_is_refused
    refused("a var line's", /gives `@speed` the variable name :part_speed, and another variable/, on: :compiled) do
      var :part_speed, 3
      part = ChosenNamePart.new
      game_loop { part.step }
    end
  end

  def test_a_name_two_classes_give_is_refused
    refused("two classes'", /gives `@other` the variable name :part_speed, and another variable/, on: :compiled) do
      part = ChosenNamePart.new
      twin = ChosenNameTwin.new
      game_loop do
        part.step
        twin.step
      end
    end
  end

  # The message of a save that must keep everything names each number no record keeps, but the marked one.
  def test_a_number_marked_unsaved_is_none_a_save_must_keep
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        hearts = var :hearts, 3
        save_data(:file) { keep hearts }
        saves_keep_everything
        part = ChosenNamePart.new
        game_loop { part.step }
      end
    end
    assert_match(/part_kept/, error.message)
    refute_match(/part_scratch/, error.message)
  end
end
