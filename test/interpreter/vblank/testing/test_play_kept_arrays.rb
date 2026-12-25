# frozen_string_literal: true

require "test_helper"
require "play_state_arrays_game"

# In a play, the game's Arrays, Structs and objects are read by name as Ruby holds them: each case
# runs the same calls on plain Ruby objects and holds what the game gives to what Ruby says.
class TestPlayKeptArrays < Minitest::Test
  include VBlank::Testing::Play

  Drop = PlayStateArraysGame::Drop
  Spot = PlayStateArraysGame::Spot
  Rules = PlayStateArraysGame::Rules

  def test_every_array_of_the_rules_reads_as_ruby_holds_it
    ruby = Rules.new([1, 2, 3])
    play PlayStateArraysGame::GAME do
      6.times do |step|
        ruby.to_h.each { |name, held| assert_same_as_ruby held, game[:rules][name], "#{name} after #{step} steps" }

        press :a
        ruby.step
      end
    end
  end

  # minitest asks for nil by a name of its own.
  private def assert_same_as_ruby(ruby, game, message)
    return assert_nil(game, message) if ruby.nil?

    assert_equal ruby, game, message
  end

  def test_two_names_of_one_array_and_of_one_object_read_the_same
    play PlayStateArraysGame::GAME do
      press :a

      assert_equal [6, 2, 3], game[:cells]
      assert_equal game[:cells], game[:rules].cells
      assert_equal game[:rules].menu, game[:rules].menu
      refute_equal game[:rules].menu, game[:rules].board
    end
  end

  def test_a_place_that_holds_one_of_several_objects_reads_that_object
    play PlayStateArraysGame::GAME do
      assert_equal game[:rules].menu, game[:rules].screen
      assert_equal 0, game[:rules].screen.cursor

      press :a

      assert_equal game[:rules].board, game[:rules].screen
      assert_equal 9, game[:rules].screen.square
    end
  end

  def test_an_array_of_things_drawn_as_sprites_reads_in_its_own_order
    ruby = [Drop.new(10, 0), Drop.new(20, 8)]
    made = 0
    play PlayStateArraysGame::GAME do
      assert_equal ruby, game[:drops]

      2.times do
        press :a
        made += 1
        ruby << Drop.new(made * 30, 16) if ruby.size < 4
        ruby.each { |drop| drop.y += 4 }
      end

      assert_equal ruby, game[:drops]
      assert_equal ruby.last.x, game[:drops].last.x

      press :right
      ruby.delete_if { |drop| drop.x == 20 }

      assert_equal ruby, game[:drops]
    end
  end

  def test_a_thing_kept_after_it_left_its_array_still_reads
    play PlayStateArraysGame::GAME do
      assert_nil game[:rules].picked

      press :b

      assert_equal Drop.new(20, 8), game[:rules].picked
      assert_equal [Drop.new(20, 8)], game[:drops]

      press :a

      assert_equal Drop.new(20, 12), game[:rules].picked

      press :b

      assert_equal Drop.new(30, 20), game[:drops].first
    end
  end

  def test_objects_the_game_makes_read_by_their_fields
    play PlayStateArraysGame::GAME do
      assert_equal [3], game[:balls].map(&:x)

      press :a
      press :a

      assert_equal [5, 9, 15], game[:balls].map(&:x)
      assert_equal 3, game[:balls].uniq.size
      assert_includes game[:balls], game[:held]
      assert_equal game[:balls].last, game[:held]
      assert_equal 15, game[:held].x
      assert_equal 1, game[:held].speed

      press :b

      assert_equal [9, 15], game[:balls].map(&:x)
      refute_equal game[:balls].first, game[:held]
    end
  end

  def test_a_place_that_holds_one_of_several_arrays_reads_that_array
    play PlayStateArraysGame::GAME do
      assert_equal [1, 2], game[:hand]

      press :a

      assert_equal [1, 2], game[:hand]

      press :a

      assert_equal [2, 3], game[:hand]

      press :b

      assert_equal [8, 8, 9], game[:hand]
      assert_equal [8, 8, 9], game[:deck]
    end
  end

  def test_an_array_read_before_a_step_keeps_what_it_held
    play PlayStateArraysGame::GAME do
      before = game[:cells]
      press :a

      assert_equal [1, 2, 3], before
      assert_equal [6, 2, 3], game[:cells]
    end
  end

  def test_a_number_the_game_never_shows_is_read
    play PlayStateArraysGame::GAME do
      press :a

      assert_equal 10, game[:unseen]
      assert_equal 1, game[:made]
    end
  end
end
