# frozen_string_literal: true

require "test_helper"

# IR::SharedSlots.share! on programs built by hand.
class TestSharedSlots < Minitest::Test
  include VBlank::IR::Build

  SharedSlots = VBlank::IR::SharedSlots

  def test_nothing_is_shared_when_the_program_has_no_answer_for_what_is_outside_the_main_flow
    tree = program(set(:a, int(1)), set(:b, var_ref(:a)), set(:c, int(2)), set(:d, var_ref(:c)), halt)

    assert_empty SharedSlots.share!(tree, %i[a b c d], nil) { |_name| [nil, nil] }
  end

  def test_two_copies_that_are_never_alive_together_share_one_variable
    tree = program(set(:a, int(1)), set(:b, var_ref(:a)), set(:c, int(2)), set(:d, var_ref(:c)), halt)

    dropped = SharedSlots.share!(tree, %i[a c], Set.new) { |_name| [nil, nil] }

    assert_equal 1, dropped.size
  end
end
