# frozen_string_literal: true

require "test_helper"
require "stringio"

# A method handed a game variable in a parameter and writing the parameter. A name holds a value,
# as in Ruby, so the write moves the name and the variable stays as it was. A game that meant the
# variable builds and plays wrong with nothing said, so the build says. A local or a block's
# parameter given a new value is everyday Ruby, and the build says nothing of it.
#
# The `var` lines in this file stay: the cases hand a game variable to a name, which is what
# `var` gives.
class TestIRGuardrailHandedNameWritten < Minitest::Test
  private def build_warnings(&game)
    err = StringIO.new
    VBlank.build("HANDED", console: :gba, out: StringIO.new, err: err, &game)
    err.string
  end

  def test_a_block_argument_written_says_nothing
    said = build_warnings do
      shut = [var(:left_door, 1), var(:right_door, 1)] # `var`: a game variable handed to a block
      game_loop { shut.each { |flag| flag = 0 } }
    end

    refute_match(/`flag`/, said)
  end

  def test_a_method_argument_written_is_said
    said = build_warnings do
      def hurt(hp) = hp = hp - 1

      lives = 3
      shown = 0
      game_loop do
        lives += 1 if pressed(:a) # a write, so that lives is a number the game keeps
        shown = hurt(lives)
      end
    end

    assert_match(/`hp`/, said)
    assert_match(/:lives/, said)
  end

  # A local of the pass is a variable only the build knows the name of, and in Ruby a method that
  # gives its parameter a new number leaves it as it was too.
  def test_a_local_of_the_pass_handed_on_and_written_says_nothing
    said = build_warnings do
      def helper(a)
        a += 1
        a * 2
      end

      def outer(x)
        x += 1
        helper(x) + x
      end
      shown = 0
      game_loop { shown = outer(shown) % 7 }
    end

    refute_match(/__/, said)
  end

  # A local of a method is the method's own, and Ruby leaves it as it was too. The build keeps it
  # in a variable where it must, which no line of the game can mean.
  def test_a_local_of_a_method_handed_on_and_written_says_nothing
    said = build_warnings do
      def ahead(x, toward)
        toward = 0 if x > 100
        x + toward
      end

      def walk(x)
        toward = 1
        toward = -1 if x > 3
        ahead(x, toward)
      end
      x = 0
      game_loop { x = walk(x) }
    end

    refute_match(/`toward`/, said)
  end

  def test_the_answer_of_a_method_handed_on_and_written_says_nothing
    said = build_warnings do
      def way(x) = x > 3 ? -1 : 1

      def ahead(x, toward)
        toward = 0 if x > 100
        x + toward
      end
      x = 0
      game_loop { x = ahead(x, way(x)) }
    end

    refute_match(/`toward`/, said)
  end

  def test_a_local_taken_from_a_hash_or_a_field_and_written_says_nothing
    said = build_warnings do
      body = Struct.new(:way).new(1)
      states = { left: var(:left_state, 0) } # `var`: a number kept in a Hash
      shown = 0
      game_loop do
        body.way = -body.way if pressed(:a)
        state = states.fetch(:left)
        state = 1 if shown > 3
        way = body.way
        way = -way if shown > 5
        shown = state + way
      end
    end

    refute_match(/holds the game variable/, said)
  end

  def test_a_handed_name_added_to_in_a_block_says_nothing
    said = build_warnings do
      shifts = [var(:left_shift, 0)]
      shown = 0
      game_loop do
        shifts.each do |shift|
          shift += 1
          shown = shift
        end
      end
    end

    refute_match(/`shift`/, said)
  end

  def test_a_line_said_once_however_many_times_it_is_recorded
    said = build_warnings do
      def shut(flag) = flag = 0
      left = 1
      right = 1
      game_loop do
        if pressed(:a) # a write of each, so that both are numbers the game keeps
          left += 1
          right += 1
        end
        shut(left)
        shut(right)
      end
    end

    assert_equal 1, said.scan("`flag`").length
  end

  def test_a_name_moved_while_setting_up_says_nothing
    said = build_warnings do
      hero_x = 1
      enemy_x = 2
      target = hero_x
      target = enemy_x
      shown = 0
      game_loop do
        if pressed(:a) # a write of each, so that both are numbers the game keeps
          hero_x += 1
          enemy_x += 1
        end
        shown = target
      end
    end

    refute_match(/`target`/, said)
  end

  def test_a_game_variable_written_says_nothing
    said = build_warnings do
      hp = 3
      game_loop { hp = hp - 1 }
    end

    refute_match(/`hp`/, said)
  end

  def test_a_copy_of_a_number_changed_says_nothing
    said = build_warnings do
      hp = 3
      game_loop do
        left = hp
        left = left - 1
        hp = left
      end
    end

    refute_match(/`left`/, said)
  end
end
