# frozen_string_literal: true

require "test_helper"

# Forms of game code the compiler refuses, from the tests of the old source rewrite: each is
# something the console cannot do as written, and the refusal names it.
class TestRefusedFormsFromTheOldTests < Minitest::Test
  Refused = VBlank::RubyCompiler::Refused

  private def refused(&block)
    assert_raises(Refused) do
      builder = Builder.new
      builder.instance_eval(&block)
      builder.finalize_program
    end
  end

  def test_the_librarys_own_branch_verb_is_refused_in_game_code
    error = refused { game_loop { held(:a).when_true { wait_vblank } } }

    assert_includes error.message, "when_true"
  end

  def test_a_low_level_test_verb_is_refused
    error = refused { game_loop { if_gt(:score, 5) { wait_vblank } } }

    assert_includes error.message, "if_gt"
  end

  def test_a_step_by_step_branch_verb_is_refused
    error = refused { game_loop { held(:a).record_branch { wait_vblank } } }

    assert_includes error.message, "record_branch"
  end

  def test_a_line_below_the_game_loop_is_refused_naming_it
    line = __LINE__ + 4
    error = refused do
      n = 3
      game_loop { wait_vblank }
      n -= 1
    end

    assert_includes error.message, "below `game_loop`"
    assert_includes error.message, "test_refused_forms_from_the_old_tests.rb:#{line}"
  end

  def test_a_while_on_a_bare_game_number_is_refused_naming_the_comparison
    error = refused do
      left = 3
      func(:drain) { left -= 1 while left }
      game_loop { call :drain }
    end

    assert_includes error.message, "A loop on a number with no comparison"
  end

  def test_a_jump_inside_a_begin_end_while_is_refused
    error = refused do
      n = 10
      at = 0
      game_loop do
        at = 0
        begin
          at += 1
          break if at == 3
        end while at < n
      end
    end

    assert_includes error.message, "`begin ... end while`"
  end

  class HeldThing
    attr_accessor :x

    def initialize(x) = @x = x
  end

  # Objects the game swaps between live in a room of slots, which copies a handle's value in and
  # never follows it, so a write through the slot would silently miss the variable.
  def test_objects_swapped_between_that_hold_a_var_are_refused_naming_it
    error = refused do
      marker = HeldThing.new(var(:first_x, 1))
      other = HeldThing.new(var(:second_x, 2))
      game_loop do
        marker = other
        marker.x = 5
      end
    end

    assert_includes error.message, "var"
    assert_includes error.message, "HeldThing"
  end
end
