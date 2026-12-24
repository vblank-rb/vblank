# frozen_string_literal: true

require "test_helper"
require "stringio"

KindDot = Struct.new(:x, :y) { drawn_as :dot }
KindBox = Struct.new(:x, :y) { drawn_as :box }
KindMark = Struct.new(:x, :y)
KindWalker = Struct.new(:x, :y, :step) { drawn_as :dot }
class KindSmallDot < KindDot; end
class KindTinyDot < KindDot; end
KindTwin = Struct.new(:x, :y) { drawn_as :dot }
class KindBoxedDot < KindDot
  drawn_as :box
end
class KindLoudDot < KindDot
  def shout = 2
end
class KindTunedDot < KindDot
  PACE = 2
end
module KindFoe; end
class KindTaggedDot < KindDot
  include KindFoe
end
class KindNarrowDot < KindDot
  narrow x: :byte
end
class KindStartedDot < KindDot
  def initialize(x) = super(x, 40)
end
KindPair = Struct.new(:y, :x) { drawn_as :dot }
class OtherDot < KindDot
  def shout = 3
end

# An Array whose first item is drawn as a sprite is shown with that Struct's picture and runs that
# Struct's code. It holds another class only where nothing tells the two apart: the same members,
# picture and widths, and no method, constant or module of its own in one that the other lacks.
# Anything else is refused, and so is a number or nil. A row of a table that starts with something
# else is no such Array.
class TestDrawnArrayKinds < Minitest::Test
  # What the build says of a game whose pictures are made, then +body+, which it refuses.
  private def refusal(&body)
    err = StringIO.new
    error = assert_raises(VBlank::BuildError) { build(err, &body) }
    "#{error.message}\n#{err.string}"
  end

  private def build(err, &body)
    VBlank.build("KINDS", console: :gba, out: StringIO.new, err: err) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      image(:box, "#" => :blue) { "########\n" * 8 }
      instance_exec(&body)
    end
  end

  # +body+ built as a game, which must be neither refused nor warned of, and played +frames+.
  private def play(frames, &body)
    err = StringIO.new
    build(err, &body)
    refute_match(/nothing of/, err.string)
    game = VBlank.game("KINDS", consoles: [game_console]) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      image(:box, "#" => :blue) { "########\n" * 8 }
      instance_exec(&body)
    end
    player = game_player
    player.run(game.program(console: game_console), frames: frames)
    player
  end

  def test_two_drawn_kinds_written_in_one_array_are_refused_naming_both
    said = refusal do
      things = [KindDot.new(8, 8), KindBox.new(40, 8)]
      game_loop { things.each { |thing| thing.x += 0 } }
    end

    assert_match(/`things`.*KindDot.*KindBox/m, said)
    assert_match(/an Array of its own/, said)
  end

  def test_two_drawn_kinds_added_before_the_game_loop_are_refused
    said = refusal do
      things = Array.new(capacity: 4)
      things << KindDot.new(8, 8)
      things << KindBox.new(40, 8)
      game_loop {}
    end

    assert_match(/KindDot.*KindBox/m, said)
  end

  def test_two_drawn_kinds_added_as_the_game_plays_are_refused
    said = refusal do
      things = Array.new(capacity: 4)
      game_loop do
        things << KindDot.new(8, 8) if pressed(:a)
        things << KindBox.new(40, 8) if pressed(:b)
      end
    end

    assert_match(/KindDot.*KindBox|KindBox.*KindDot/m, said)
  end

  def test_a_second_kind_added_as_the_game_plays_to_one_setup_filled_is_refused
    said = refusal do
      things = Array.new(capacity: 4)
      things << KindDot.new(8, 8)
      game_loop { things << KindBox.new(40, 8) if pressed(:a) }
    end

    assert_match(/`things` of KindDot things.*KindBox.*an Array of its own/m, said)
  end

  def test_a_number_or_nil_added_beside_setups_things_is_refused
    five = refusal do
      things = Array.new(capacity: 4)
      things << KindDot.new(8, 8)
      game_loop { things << 5 if pressed(:a) }
    end
    none = refusal do
      things = Array.new(capacity: 4)
      things << KindDot.new(8, 8)
      game_loop { things << nil if pressed(:a) }
    end

    assert_match(/`things` of KindDot things.*the number 5/m, five)
    assert_match(/`things` of KindDot things.*holds nil/m, none)
  end

  def test_a_drawn_thing_added_after_a_plain_one_is_refused_naming_the_array
    said = refusal do
      things = Array.new(capacity: 4)
      things << KindMark.new(8, 8)
      game_loop { things << KindDot.new(8, 8) if pressed(:a) }
    end

    assert_match(/`things` of KindDot things.*KindMark/m, said)
  end

  def test_a_drawn_thing_added_after_a_number_is_refused_naming_the_array
    said = refusal do
      things = Array.new(capacity: 4)
      things << 5
      game_loop { things << KindDot.new(8, 8) if pressed(:a) }
    end

    assert_match(/`things` of KindDot things.*whole numbers/m, said)
  end

  def test_a_drawn_thing_added_after_nil_is_refused_naming_the_array
    said = refusal do
      things = Array.new(capacity: 4)
      things << nil
      game_loop { things << KindDot.new(8, 8) if pressed(:a) }
    end

    assert_match(/`things` of KindDot things.*holds nil/m, said)
  end

  def test_a_number_added_to_a_drawn_array_as_the_game_plays_is_refused
    said = refusal do
      things = Array.new(capacity: 4)
      game_loop do
        things << KindDot.new(8, 8) if pressed(:a)
        things << 5 if pressed(:b)
      end
    end

    assert_match(/`things` of KindDot things.*also holds/m, said)
  end

  def test_a_number_after_a_drawn_thing_is_refused
    said = refusal do
      things = [KindDot.new(8, 8), 5]
      game_loop {}
    end

    assert_match(/`things`.*KindDot.*the number 5/m, said)
  end

  def test_nil_after_a_drawn_thing_is_refused
    said = refusal do
      things = [KindDot.new(8, 8), nil]
      game_loop {}
    end

    assert_match(/`things`.*KindDot.*holds nil/m, said)
  end

  def test_a_row_of_a_table_that_starts_with_a_number_is_no_array_of_things
    player = play(8) do
      waves = [[1, KindWalker.new(40, 60, 1)], [3, KindWalker.new(80, 90, 2)]]
      walkers = Array.new(capacity: 4)
      passes = 0
      game_loop do
        passes += 1
        waves.each { |wait, first| walkers << KindWalker.new(first.x, first.y, first.step) if passes == wait }
        walkers.each { |walker| walker.x += walker.step }
      end
    end

    walkers = player.pool(:walkers, :y).compact.zip(player.pool(:walkers, :x).compact).to_h
    assert_equal [60, 90], walkers.keys.sort
    assert_equal player[:passes] + 40, walkers[60]
  end

  def test_a_row_of_a_table_that_starts_with_a_symbol_is_no_array_of_things
    player = play(8) do
      entries = [[:left, KindWalker.new(16, 60, 1)], [:right, KindWalker.new(200, 60, 2)]]
      walkers = Array.new(capacity: 4)
      passes = 0
      game_loop do
        passes += 1
        entries.each { |side, first| walkers << KindWalker.new(first.x, first.y, first.step) if side == :right && passes == 1 }
      end
    end

    assert_equal [200], player.pool(:walkers, :x).compact
  end

  # Two things of the classes +first+ and +second+ in one Array, each moved every pass.
  private def play_pair(first, second)
    play(4) do
      things = [first.new(8, 8), second.new(8, 40)]
      game_loop { things.each { |thing| thing.x += 1 } }
    end
  end

  def test_classes_nothing_tells_apart_share_an_array
    pairs = [[KindDot, KindSmallDot], [KindSmallDot, KindDot], [KindSmallDot, KindTinyDot],
             [KindDot, KindTwin], [KindTwin, KindSmallDot]]
    pairs.each do |first, second|
      player = play_pair(first, second)

      assert_equal [8, 40], player.pool(:things, :y).compact.sort, "#{first} and #{second}"
      assert_equal 1, player.pool(:things, :x).compact.uniq.size, "#{first} and #{second}"
      assert_operator player.pool(:things, :x).compact.first, :>, 8, "#{first} and #{second}"
    end
  end

  def test_a_class_with_an_initialize_of_its_own_shares_an_array
    player = play(4) do
      things = [KindDot.new(8, 8), KindStartedDot.new(8)]
      game_loop { things.each { |thing| thing.x += 1 } }
    end

    assert_equal [8, 40], player.pool(:things, :y).compact.sort
  end

  def test_a_class_with_something_of_its_own_is_refused_whichever_is_first
    others = [KindBoxedDot, KindLoudDot, KindTunedDot, KindTaggedDot, KindNarrowDot, KindPair]
    others.each do |other|
      [[KindDot, other], [other, KindDot], [KindSmallDot, other]].each do |first, second|
        said = refusal do
          things = [first.new(8, 8), second.new(40, 8)]
          game_loop {}
        end

        assert_match(/`things` of #{first} things.*also holds an? #{second}\b.*an Array of its own/m, said)
      end
    end
  end

  def test_a_class_nothing_tells_apart_is_added_as_the_game_plays
    player = play(4) do
      things = Array.new(capacity: 4)
      things << KindDot.new(8, 8)
      passes = 0
      game_loop do
        passes += 1
        things << KindSmallDot.new(8, 40) if passes == 1
        things.each { |thing| thing.x += 1 }
      end
    end

    assert_equal [8, 40], player.pool(:things, :y).compact.sort
  end

  def test_two_classes_nothing_tells_apart_fill_an_empty_array_as_the_game_plays
    player = play(4) do
      things = Array.new(capacity: 4)
      passes = 0
      game_loop do
        passes += 1
        things << KindTwin.new(8, 8) if passes == 1
        things << KindDot.new(8, 40) if passes == 2
        things.each { |thing| thing.x += 1 }
      end
    end

    assert_equal [8, 40], player.pool(:things, :y).compact.sort
  end

  # The words for a line that asks the class of a thing in an Array of two classes.
  CLASS_ASKED = /class.*`things`.*KindDot things and KindSmallDot things.*a field for its kind/m

  def test_is_a_is_refused_where_the_array_holds_two
    said = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop { things.each { |thing| thing.x += 1 if thing.is_a?(KindSmallDot) } }
    end

    assert_match(CLASS_ASKED, said)
  end

  def test_kind_of_is_refused_where_the_array_holds_two
    said = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop { things.each { |thing| thing.x += 1 if thing.kind_of?(KindSmallDot) } }
    end

    assert_match(CLASS_ASKED, said)
  end

  def test_instance_of_is_refused_where_the_array_holds_two
    said = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop { things.each { |thing| thing.x += 1 if thing.instance_of?(KindDot) } }
    end

    assert_match(CLASS_ASKED, said)
  end

  def test_a_compare_of_classes_is_refused_where_the_array_holds_two
    said = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop { things.each { |thing| thing.x += 1 if thing.class == KindDot } }
    end

    assert_match(CLASS_ASKED, said)
  end

  def test_case_equality_is_refused_where_the_array_holds_two
    said = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop { things.each { |thing| thing.x += 1 if KindSmallDot === thing } }
    end

    assert_match(CLASS_ASKED, said)
  end

  def test_a_case_of_a_things_class_is_refused_where_the_array_holds_two
    branched = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop do
        things.each do |thing|
          case thing
          when KindSmallDot then thing.x += 1
          end
        end
      end
    end
    matched = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop do
        things.each do |thing|
          case thing
          in KindSmallDot then thing.x += 1
          else thing.x += 2
          end
        end
      end
    end

    [branched, matched].each { |said| assert_match(CLASS_ASKED, said) }
  end

  def test_a_question_before_the_line_that_adds_a_second_class_is_refused
    said = refusal do
      things = Array.new(capacity: 4)
      things << KindDot.new(8, 8)
      game_loop do
        things.each { |thing| thing.x += 1 if thing.is_a?(KindSmallDot) }
        things << KindSmallDot.new(8, 40) if pressed(:a)
      end
    end

    assert_match(CLASS_ASKED, said)
  end

  def test_things_of_two_classes_are_not_compared
    said = refusal do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 8)]
      game_loop do
        things.each { |one| things.each { |other| one.x += 1 if one == other } }
      end
    end

    assert_match(/`==`.*`things`.*a field for its kind/m, said)
  end

  def test_a_thing_of_two_classes_is_still_told_from_nil_and_from_itself
    player = play(4) do
      things = [KindDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop do
        things.each do |one|
          one.x += 1 if one != nil
          things.each { |other| one.x += 1 if one.equal?(other) }
        end
      end
    end

    moved = player.pool(:things, :x).compact
    assert_equal 1, moved.uniq.size
    assert_operator moved.first, :>=, 14
  end

  def test_a_thing_of_an_array_of_one_class_answers_about_its_class
    player = play(4) do
      things = [KindSmallDot.new(8, 8), KindSmallDot.new(8, 40)]
      game_loop do
        things.each do |thing|
          thing.x += 1 if thing.is_a?(KindDot)
          thing.x += 1 if thing.instance_of?(KindSmallDot)
          case thing
          when KindBox then thing.x += 8
          end
        end
      end
    end

    moved = player.pool(:things, :x).compact
    assert_equal 1, moved.uniq.size
    assert_operator moved.first, :>=, 14
  end

  def test_facing_that_is_not_a_hash_is_refused_saying_what_it_takes
    said = refusal do
      Struct.new(:x, :y) { drawn_as facing: 3 }
    end

    assert_match(/`facing:` takes.*it was given 3/m, said)
  end

  def test_an_array_blocked_by_something_that_is_no_background_is_refused
    line = __LINE__ + 3
    said = refusal do
      things = Array.new(capacity: 4)
      things.blocked_by :nothing
      game_loop { things << KindDot.new(8, 8) if pressed(:a) }
    end

    assert_match(/`blocked_by` takes a background.*`solid:`.*test_drawn_array_kinds\.rb:#{line}\b/m, said)
  end

  def test_a_sprite_blocked_in_setup_by_something_that_is_no_background_names_the_line
    line = __LINE__ + 3
    said = refusal do
      hero = sprite :dot, at: [8, 8]
      hero.blocked_by :nothing
    end

    assert_match(/`blocked_by` takes a background.*`solid:`.*test_drawn_array_kinds\.rb:#{line}\b/m, said)
  end

  def test_a_sprite_method_given_too_much_in_setup_names_the_line
    line = __LINE__ + 3
    said = refusal do
      hero = sprite :dot, at: [8, 8]
      hero.show :nope
    end

    assert_match(/test_drawn_array_kinds\.rb:#{line}: `show` takes no argument, and it was given 1 argument\./, said)
  end

  def test_a_name_a_sprite_method_does_not_take_names_the_line
    line = __LINE__ + 3
    said = refusal do
      hero = sprite :dot, at: [8, 8]
      hero.show now: 1
    end

    assert_match(/test_drawn_array_kinds\.rb:#{line}: `show` does not take `now:`/, said)
  end

  def test_a_named_background_says_to_write_it_alone
    line = __LINE__ + 3
    said = refusal do
      hero = sprite :dot, at: [8, 8]
      hero.blocked_by background: 3
    end

    assert_match(/test_drawn_array_kinds\.rb:#{line}: `blocked_by` does not take `background:`/, said)
    assert_match(/write the value alone/, said)
  end

  def test_a_name_that_starts_with_a_vowel_and_true_are_written_as_read
    named = refusal do
      things = [KindDot.new(8, 8), OtherDot.new(40, 8)]
      game_loop {}
    end
    truth = refusal do
      things = [KindDot.new(8, 8), true]
      game_loop {}
    end

    assert_match(/also holds an OtherDot/, named)
    assert_match(/also holds true,/, truth)
  end
end
