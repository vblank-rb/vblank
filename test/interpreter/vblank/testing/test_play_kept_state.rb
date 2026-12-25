# frozen_string_literal: true

require "test_helper"
require "play_state_game"

# In a play, the game's state is read by the names its author gave it: `game[:score]`, or
# `game[:play].pointer.square`.
class TestPlayKeptState < Minitest::Test
  include VBlank::Testing::Play

  def test_each_kind_of_state_reads_as_ruby_holds_it
    play PlayStateGame::GAME do
      assert_equal 0, game[:score]
      assert_equal 0.25, game[:speed]
      assert_equal false, game[:on]
      assert_nil game[:winner]
      assert_equal :waiting, game[:play].state
      assert_nil game[:play].turn
      assert_equal "READY", game[:play].title
      assert_equal 30, game[:play].pointer.square

      press :a

      assert_equal 5, game[:score]
      assert_equal 0.75, game[:speed]
      assert_equal true, game[:on]
      assert_equal :black, game[:winner]
      assert_equal :playing, game[:play].state
      assert_equal 1, game[:play].turn
      assert_equal "GO", game[:play].title

      press :right
      press :b

      assert_equal 38, game[:play].pointer.square
      assert_equal 7, game[:on]
      assert_nil game[:winner]
      assert_nil game[:play].turn
      assert_equal :waiting, game[:play].state
    end
  end

  def test_an_object_kept_by_value_a_hash_and_a_place_of_several_kinds_read_too
    play PlayStateGame::GAME do
      assert_equal [1, 2], [game[:spot].x, game[:spot].y]
      assert_nil game[:mark]
      assert_equal 3, game[:bonus]
      assert_nil game[:lit]
      assert_equal({ walk: 2 }, game[:paces])

      press :a

      assert_equal [3, 4], [game[:spot].x, game[:spot].y]
      assert_equal [7, 8], [game[:mark].x, game[:mark].y]
      assert_equal 1.5, game[:bonus]
      assert_equal false, game[:lit]
      assert_equal({ walk: 3 }, game[:paces])

      press :b

      assert_nil game[:mark]
      assert_equal true, game[:bonus]
    end
  end

  def test_a_name_reads_by_brackets_and_by_its_ruby_spelling
    play PlayStateGame::GAME do
      press :a

      assert_equal :playing, game[:play][:state]
      assert_equal :playing, game[:play][:@state]
      assert_equal 5, game[:@score]
    end
  end

  def test_a_name_the_game_does_not_keep_is_refused_with_the_names_it_keeps
    play PlayStateGame::GAME do
      refused = assert_raises(ArgumentError) { game[:play].width }

      assert_match(/`play\.width`/, refused.message)
      assert_match(/never changes/, refused.message)
      assert_match(/pointer, state, title, turn/, refused.message)

      refused = assert_raises(ArgumentError) { game[:height] }

      assert_match(/`height`/, refused.message)
      assert_match(/score/, refused.message)
    end
  end

  def test_a_struct_kept_by_value_is_one_of_the_games_own_class
    play PlayStateGame::GAME do
      assert_equal PlayStateGame::Spot.new(1, 2), game[:spot]

      press :a

      assert_equal PlayStateGame::Spot.new(7, 8), game[:mark]
    end
  end

  def test_a_name_that_cannot_be_read_says_why
    play PlayStateGame::UNREADABLE do
      { ship: /sprite/, n: /Two places/ }.each do |name, why|
        refused = assert_raises(ArgumentError) { game[name] }

        assert_match(/`#{name}` cannot be read/, refused.message)
        assert_match(why, refused.message)
      end
    end
  end

  def test_a_step_waits_on_a_name
    play PlayStateGame::GAME do
      hold_until("the score is up", :a) { game[:score] == 5 }

      assert_equal :black, game[:winner]
    end
  end
end
