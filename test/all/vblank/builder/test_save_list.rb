# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "first_pass_presses"

# A part that keeps its numbers in plain fields.
class SaveListPart
  attr_accessor :hearts, :coins

  def initialize
    @hearts = 3
    @coins = 10
  end
end

# A helper that holds a list of what to save, as a game's own part for lasting state does.
class SaveListHelper
  attr_reader :list

  def initialize(list) = @list = list
end

# A list of what to save, kept before the record exists and given to it later, on the plain Ruby
# compiler.
class TestSaveList < Minitest::Test
  include RubyAnswers
  include FirstPassPresses

  private def play(program, store, pressing, frames: 12)
    game_player(save: store).input_each_frame(&presses_from_first_pass(pressing)).run(program, frames: frames)
  end

  # B adds a heart and a coin, A saves, START loads, and the game peeks the copy's hearts and
  # coins into `shown` and `rich`. Two of each added and saved, one more added and loaded away.
  private def assert_saves_and_loads(program)
    store = SaveImage.new
    played = play(program, store, { 2 => :b, 4 => :b, 6 => :a, 8 => :b, 10 => :start })

    assert_equal [5, 5, 12, 12], [played[:part_hearts], played[:shown], played[:part_coins], played[:rich]]
  end

  def test_numbers_kept_in_a_list_before_the_record_exists_save_and_load
    program = built_program(:compiled) do
      helper = SaveListHelper.new(save_list)
      part = SaveListPart.new
      helper.list.keep part.hearts
      files = save_data(:file)
      helper.list.keep_in files
      helper.list.keep part.coins
      shown = rich = 0
      files[0].load
      game_loop do
        if pressed(:b)
          part.hearts += 1
          part.coins += 1
        end
        files[0].save if pressed(:a)
        files[0].load if pressed(:start)
        shown = files[0].peek(part.hearts)
        rich = files[0].peek(part.coins)
      end
    end

    assert_saves_and_loads(program)
  end

  def test_a_number_worked_out_from_others_in_a_list_is_refused
    refused("list keep hearts + 1", /save_data :file was asked to keep 4/, on: :compiled) do
      to_save = save_list
      part = SaveListPart.new
      to_save.keep part.hearts + 1
      files = save_data(:file)
      to_save.keep_in files
      game_loop { part.hearts += 1 }
    end
  end

  def test_a_list_given_to_a_record_twice_is_refused
    refused("keep_in twice", /already/, on: :compiled) do
      to_save = save_list
      files = save_data(:file)
      to_save.keep_in files
      to_save.keep_in files
      game_loop { nil }
    end
  end

  def test_a_list_given_to_no_record_is_refused
    refused("list never given", /given to no save_data record/, on: :compiled) do
      to_save = save_list
      part = SaveListPart.new
      to_save.keep part.hearts
      save_data(:file)
      game_loop { part.hearts += 1 }
    end
  end
end
