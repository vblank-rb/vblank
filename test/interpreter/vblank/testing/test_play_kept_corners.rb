# frozen_string_literal: true

require "test_helper"
require "play_state_corners_game"

# In a play, a name that cannot be read as Ruby holds it is refused, never read as something else.
class TestPlayKeptCorners < Minitest::Test
  include VBlank::Testing::Play

  Foe = PlayStateCornersGame::Foe
  Box = PlayStateCornersGame::Box

  def test_reading_a_game_costs_its_build_nothing
    program = VBlank::Playthroughs::UnbuiltGame.of(PlayStateCornersGame::SIZES).source_program

    refute_respond_to program, :named_state
  end

  def test_objects_linked_to_each_other_are_read_once_each
    play PlayStateCornersGame::RING do
      press :a
      start = game[:start]

      assert_equal 1, start.right.visits
      assert_same start, start.right.left
      assert_same start, start.left.right
      assert_equal 1, game[:count]
    end
  end

  def test_arrays_all_of_one_size_read_their_items
    play PlayStateCornersGame::SIZES do
      assert_equal [0, 0], game[:last]

      press :a
      press :a

      assert_equal [2, 3], game[:last]
      assert_equal [4, 5, 2], game[:xs]
      assert_equal [1.0, 2.5], game[:parts]
      assert_equal [2, 4], game[:walker].path
    end
  end

  def test_an_object_the_game_let_go_of_is_not_read_as_another
    play PlayStateCornersGame::GONE do
      assert_equal 100, game[:first].pts
      assert_equal game[:first], game[:foe]

      press :a
      press :a

      assert_equal 2, game[:foe].pts
      refused = assert_raises(ArgumentError) { game[:first] }

      assert_match(/`first` cannot be read/, refused.message)
      assert_match(/let go/, refused.message)
    end
  end

  def test_a_local_and_an_at_name_of_one_spelling_are_not_one
    play PlayStateCornersGame::NAMES do
      press :a

      assert_equal 2, game[:@hp]
      assert_equal 3, game[:only]
      refused = assert_raises(ArgumentError) { game[:hp] }

      assert_match(/`hp` cannot be read/, refused.message)
      assert_match(/game\[:@hp\]/, refused.message)
      assert_match(/never changes/, refused.message)
    end
  end

  def test_two_locals_of_one_name_are_refused_though_one_never_changes
    play PlayStateCornersGame::NAMES do
      press :a

      refused = assert_raises(ArgumentError) { game[:mp] }

      assert_match(/`mp` cannot be read/, refused.message)
      assert_match(/game\.var\(:mp\)/, refused.message)
    end
  end

  def test_a_method_answers_only_where_it_reads_its_field
    play PlayStateCornersGame::OBJECTS do
      press :a

      assert_equal 4, game[:box].w
      assert_equal 5, game[:box].h
      refused = assert_raises(ArgumentError) { game[:box].area }

      assert_match(/`box\.area` is a method of PlayStateCornersGame::Box/, refused.message)
      assert_match(/The fields it can read are h, hash, inspect, w\./, refused.message)
      assert_equal 8, game[:box].hash
      assert_equal 10, game[:box].inspect
    end
  end

  def test_an_object_answers_its_class_and_shows_its_values
    play PlayStateCornersGame::OBJECTS do
      foe = game[:foes].first

      assert_instance_of Foe, foe
      assert_kind_of Foe, foe
      assert_equal "#<PlayStateCornersGame::Foe pts=1>", foe.inspect
      assert_instance_of Box, game[:box]
    end
  end

  def test_objects_are_equal_as_one_object_at_one_moment
    play PlayStateCornersGame::OBJECTS do
      foes = game[:foes]

      refute_equal foes[0], foes[1]
      assert_equal 2, foes.uniq.size
      assert_equal game[:foes][0], foes[0]
      seen = [foes[0]]
      3.times do
        press :a
        seen << game[:foes].last
      end

      assert_equal [1, 2, 3, 4], seen.map(&:pts)
      assert_raises(ArgumentError) { seen.uniq }
    end
  end

  def test_what_was_read_stays_as_it_was_read
    play PlayStateCornersGame::OBJECTS do
      box = game[:box]
      press :a

      assert_equal 3, box.w
      assert_equal 4, game[:box].w
    end
  end

  def test_a_name_the_game_keeps_no_value_for_says_what_that_can_be
    play PlayStateCornersGame::OBJECTS do
      refused = assert_raises(ArgumentError) { game[:total] }

      assert_match(/\AThe game keeps no value named `total`\. The names kept here are: [a-z0-9_, ]+\. A value that/,
                   refused.message)
      assert_match(/A local made inside the loop is not kept either\./, refused.message)
      # A value made with `||=` can change and still not be kept, so the words above are not all.
      assert_match(/A value the game makes as it plays, with `\|\|=` or `once`, may not be kept yet\.\z/,
                   refused.message)
    end
  end

  def test_names_are_read_from_the_build_that_is_played
    play PlayStateCornersGame::REBUILT do
      wait frames: 1

      assert_equal %i[glad calm sad angry][game[:turn]], game[:mood]
    end
  end

  def test_two_locals_of_one_name_in_two_blocks_of_setup_are_refused
    play PlayStateCornersGame::TWICE do
      press :a

      refused = assert_raises(ArgumentError) { game[:tick] }

      assert_match(/`tick` cannot be read/, refused.message)
      assert_match(/game\.var\(:tick\)/, refused.message)
      assert_equal 50, game[:sum]
    end
  end

  OTHER_MOMENTS = "These are two readings of an object at different moments. Compare a field instead, " \
                  "such as game[:a].hp."

  def test_two_reads_of_an_object_are_compared_at_one_moment_of_one_play_alone
    red = nil
    play PlayStateCornersGame::PENS do
      press :a
      red = game[:left].pen

      assert_equal red, game[:left].pen
      refute_equal red, game[:right].pen
      refute_equal red, nil
      assert_equal 1, [red, game[:left].pen].uniq.size
      assert_equal 2, [red, game[:right].pen].uniq.size
      wait frames: 1

      later = assert_raises(ArgumentError) { red == game[:left].pen }

      assert_equal OTHER_MOMENTS, later.message
      assert_raises(ArgumentError) { red != game[:right].pen }
      assert_raises(ArgumentError) { red.eql?(game[:left].pen) }
      assert_raises(ArgumentError) { [red, game[:left].pen].uniq }
    end
    play PlayStateCornersGame::PENS do
      press :a
      other = assert_raises(ArgumentError) { red == game[:left].pen }

      assert_equal OTHER_MOMENTS, other.message
    end
  end

  def test_setting_a_field_of_a_read_is_refused_as_a_copy
    play PlayStateCornersGame::DOORS do
      door = game[:door]
      set = assert_raises(ArgumentError) { door.tries = 4 }
      stored = assert_raises(ArgumentError) { door[:tries] = 4 }

      assert_equal "`door.tries` cannot be set. What a test reads is a copy of the game, so a change to it would " \
                   "not reach the game.", set.message
      assert_equal set.message, stored.message
      refute door[:open?]
      shut = assert_raises(ArgumentError) { door[:shut?] }

      assert_match(/`door\.shut\?` is a method of PlayStateCornersGame::Door/, shut.message)
    end
  end

  # Ruby holds nil until the line with `||=` runs, so the value is never read as made before it.
  def test_a_value_or_write_makes_in_a_later_pass_is_refused_and_not_read_early
    play PlayStateCornersGame::MADE do
      wait frames: 1
      refused = [-> { game[:@pen] }, -> { game[:@xs] }, -> { game[:nest].egg }, -> { game[:seen] }]
                  .map { |read| assert_raises(ArgumentError) { read.call }.message }
      made = "is made as the game plays, with `||=`, and cannot be read yet."

      assert_equal ["`@pen` #{made}", "`@xs` #{made}", "`nest.egg` #{made}",
                    "`seen` has an entry made as the game plays, with `||=`, and cannot be read yet."], refused
      assert_nil game[:@late]
      wait frames: 2

      assert_equal 1, game[:@late].uses
    end
  end

  def test_an_assertion_that_two_reads_are_one_object_fails_as_an_assertion
    play PlayStateCornersGame::PENS do
      failed = assert_raises(Minitest::Assertion) { assert_same game[:left], game[:left] }

      refute_match(/object_id/, failed.message)
    end
  end

  def test_a_test_of_a_field_reads_and_a_method_that_works_a_value_out_is_refused
    play PlayStateCornersGame::DOORS do
      refute_predicate game[:door], :open?
      press :a
      press :a

      assert_predicate game[:door], :open?
      assert_respond_to game[:door], :open?
      shut = assert_raises(ArgumentError) { game[:door].shut? }
      at = assert_raises(ArgumentError) { game[:door].at(1) }
      jammed = assert_raises(ArgumentError) { game[:door].jammed? }
      asked = assert_raises(ArgumentError) { game[:door].tries(1) }

      assert_match(/`door\.shut\?` is a method of PlayStateCornersGame::Door/, shut.message)
      assert_match(/`door\.at` is a method of PlayStateCornersGame::Door/, at.message)
      assert_match(/keeps no value named `door\.jammed\?`/, jammed.message)
      assert_match(/`door\.tries` is read by its name alone/, asked.message)
    end
  end

  # A Hash read back without one of its keys would be unlike the Hash Ruby holds.
  def test_a_hash_with_a_key_that_is_no_name_is_refused_whole
    play PlayStateCornersGame::KEYS do
      wait frames: 1
      mixed = assert_raises(ArgumentError) { game[:mixed] }
      owned = assert_raises(ArgumentError) { game[:owned] }

      assert_match(/`mixed` cannot be read\. It is a Hash with a key that is not a Symbol/, mixed.message)
      assert_match(/`owned` cannot be read\. It is a Hash with a key that is not a Symbol/, owned.message)
    end
  end
end
