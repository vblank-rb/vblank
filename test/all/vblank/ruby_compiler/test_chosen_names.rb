# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# A part whose class gives its numbers names, as `game_variables` does in a file VBlank reads.
class ChosenNamePart
  VBlank::DSL::GameVariables.name_game_variables(self, speed: :part_speed)
  VBlank::DSL::GameVariables.name_game_variables(self, :scratch, saved: false)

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

# A kind of that part, which has the names of its parent's fields.
#
# The `var` lines in this file stay: the cases are about a number a `var` line declares, or about
# its handle.
class ChosenNameChild < ChosenNamePart
end

# A Struct whose block names its fields, as a class's `game_variables` does for instance variables.
ChosenNameStruct = Struct.new(:level, :tally) do
  VBlank::DSL::GameVariables.name_game_variables(self, level: :struct_level, tally: :struct_tally)
end

# One made as the game plays.
class ChosenNameBall
  VBlank::DSL::GameVariables.name_game_variables(self, n: :ball_n)

  attr_reader :n

  def initialize(number) = @n = number
  def step = @n += 1
end

# Another class that gives a number of its own the same name.
class ChosenNameTwin
  VBlank::DSL::GameVariables.name_game_variables(self, other: :part_speed)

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

  def test_a_field_of_a_struct_takes_the_name_its_block_gives_it
    player = played_game(2, :compiled) do
      kept = ChosenNameStruct.new(0, 0)
      game_loop do
        kept.level += 1
        kept.tally += 3
      end
    end

    assert_equal [2, 6], %i[struct_level struct_tally].map { |name| player[name] }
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

  def test_an_object_of_a_subclass_takes_the_next_name
    player = played_game(2, :compiled) do
      first = ChosenNamePart.new
      second = ChosenNameChild.new
      game_loop do
        first.step
        second.step
        second.step
      end
    end

    assert_equal [5, 9], %i[part_speed part_speed_2].map { |name| player[name] }
  end

  def test_a_name_a_local_of_the_game_has_is_refused_whichever_is_met_first
    words = /gives `(?:@speed|a field of ChosenNamePart)` the variable name :part_speed, and another variable/
    refused("the local last", words, on: :compiled) { part_speed = 0; part = ChosenNamePart.new; game_loop { part.step; part_speed += 1 } }
    refused("the local first", words, on: :compiled) { part_speed = 0; part = ChosenNamePart.new; game_loop { part_speed += 1; part.step } }
  end

  def test_a_name_for_objects_made_as_the_game_plays_is_refused
    refused("a room", /A name that `game_variables` gives `@n` of a ChosenNameBall made as the game plays/, on: :compiled) do
      ball = ChosenNameBall.new(1)
      k = 0
      m = 0
      game_loop do
        k += 1
        old = ball
        ball = ChosenNameBall.new(k) if k > 2
        ball.step
        m = old.n + (old.equal?(ball) ? 1 : 2)
      end
    end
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
        hearts = 3
        save_data(:file) { keep hearts }
        saves_keep_everything
        part = ChosenNamePart.new
        game_loop do
          part.step
          hearts += 1 if pressed(:a) # a write, so that hearts is a number the game keeps
        end
      end
    end
    assert_match(/part_kept/, error.message)
    refute_match(/part_scratch/, error.message)
  end

  # --- `game_variables` in the game block, for the block's own instance variables ---

  def test_a_number_of_the_game_block_takes_the_name_the_block_gives_it
    player = played_game(2, :compiled) do
      game_variables :plain, hits: :block_hits
      @hits = 1
      @plain = 0
      game_loop do
        @hits += 2
        @plain += 1
      end
    end

    assert_equal 5, player[:block_hits]
  end

  # A bare name is a chosen name too, the instance variable's own (`hearts` for `@hearts`), as on today's front end.
  def test_a_number_of_the_game_block_named_bare_takes_its_own_name
    player = played_game(2, :compiled) do
      game_variables :hearts
      game_variables :flash, saved: false
      @hearts = 3
      @flash = 0
      game_loop do
        @hearts += 2
        @flash += 1
      end
    end

    assert_equal [7, 2], [player[:hearts], player[:flash]]
  end

  def test_a_bare_name_of_the_game_block_that_a_local_has_is_refused
    refused("bare hits and a local hits", /gives `(?:@hits|a field of the game block)` the variable name :hits, and another variable/, on: :compiled) do
      game_variables :hits
      @hits = 0
      hits = 0
      game_loop do
        @hits += 1
        hits += 1
      end
    end
  end

  def test_a_name_the_game_block_gives_that_a_local_has_is_refused
    words = /gives `(?:@hits|a field of the game block)` the variable name :block_hits, and another variable/
    refused("the block's", words, on: :compiled) do
      game_variables hits: :block_hits
      @hits = 0
      block_hits = 0
      game_loop do
        @hits += 1
        block_hits += 1
      end
    end
  end

  def test_a_number_of_the_game_block_marked_unsaved_is_none_a_save_must_keep
    error = assert_raises(ArgumentError) do
      built_program(:compiled) do
        game_variables :scratch, saved: false
        hearts = 3
        save_data(:file) { keep hearts }
        saves_keep_everything
        @scratch = 0
        @kept = 0
        game_loop do
          @scratch += 1
          @kept += 1
          hearts += 1 if pressed(:a) # a write, so that hearts is a number the game keeps
        end
      end
    end
    assert_match(/kept/, error.message)
    refute_match(/scratch/, error.message)
  end
end
