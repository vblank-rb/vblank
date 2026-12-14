# frozen_string_literal: true

require "test_helper"
require "ruby_answers"

# An object that keeps what it is given, and can be asked for it again.
class OutsideContainersBox
  def adopt(list) = (@list = list; self)

  def adopt_global = (@list = $outside_containers_list; self)

  def list = @list
end

# A container made outside the game block, which a watched line reaches, is older than the line:
# `start_over` leaves it as it is (SetupParts#older_than_line?).
class TestSetupPartsOutsideContainers < Minitest::Test
  include RubyAnswers

  # A global is read from the Ractor that set it.
  runs_on_the_main_ractor!

  REFUSED_WORDS = /`start_over` or `keep part:` in a game where setup makes a field the game changes/

  def setup = $outside_containers_list = [0, 0]

  def teardown = $outside_containers_list = nil

  # What `t` held after each of the first six passes of the game.
  private def values_by_pass(&game)
    program = built_program(:compiled, &game)
    (1..6).map { |passes| game_player.run(program, frames: passes)[:t] }
  end

  def test_a_list_a_global_holds_given_back_through_an_object_is_refused
    refused("global through an object", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [1].map { OutsideContainersBox.new.adopt_global.list }.find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_list_a_global_holds_found_in_an_array_is_refused
    refused("global found", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [$outside_containers_list].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_list_a_local_outside_the_game_block_holds_given_back_through_an_object_is_refused
    outside = [0, 0]
    refused("outer local through an object", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [1].map { OutsideContainersBox.new.adopt(outside).list }.find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  def test_a_list_a_local_outside_the_game_block_holds_found_in_an_array_is_refused
    outside = [0, 0]
    refused("outer local found", REFUSED_WORDS, on: :compiled) do
      t = 0
      part :play
      list = [outside].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    end
  end

  # A copy of an outside list is the line's own: `start_over` makes it again.
  def test_a_copy_of_a_list_outside_the_game_block_is_made_again_by_start_over
    outside = [0, 0]
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [outside].map { |each| each.dup }.find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end

  # A game that makes its list on the line, and keeps another for each part, builds as before.
  def test_a_list_made_on_the_line_beside_a_global_is_made_again_by_start_over
    assert_equal [1, 2, 3, 1, 2, 3], values_by_pass {
      t = 0
      part :play
      list = [[0, 0]].find { true }
      game_loop do
        list[0] += 1
        t = list[0]
        start_over :play if list[0] == 3
      end
    }
  end
end
