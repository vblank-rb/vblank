# frozen_string_literal: true

require "test_helper"

# A list put in order by the numbers another list holds (IR list_sort), on the PlayStation, held to the
# interpreter pass for pass (PS1::CheckedRun). The lowering sorts a list whose first item stays in its
# first slot with code written where the sort is, and any other through the runtime, which finds each
# item round the ring of slots; both ways are played here, rising and falling, with level numbers, a
# number below nought, and one that changes every pass so items pass each other.
#
# The games are trees built by hand: a game written in Ruby sorts an Array by one field of its
# things, rising, which reaches neither a falling sort nor one by a second list of numbers.
class TestPS1ListSort < Minitest::Test
  include VBlank::IR::Build

  PS1 = VBlank::IR::Backends::PS1

  # Five places and their numbers, either as plain lists or as lists whose items have gone round the
  # ring (+ring+: an item taken from the front of each first). Each pass one number changes, the list is
  # sorted rising and then falling, and each order is kept in a variable, a digit of five a place.
  private def sorting_game(ring:, key_width: :word)
    gone_round = [list_push(:ranks, 9), list_push(:heights, 99),
                  list_drop(:ranks, from: :front), list_drop(:heights, from: :front)]
    changed = binop(:-, binop(:%, binop(:*, var_ref(:t), int(7)), int(40)), int(10))
    program(
      list_new(:ranks, 5, width: :byte), list_new(:heights, 5, width: key_width),
      *(gone_round if ring),
      *[3, 0, 4, 1, 2].map { |place| list_push(:ranks, place) },
      *[7, -2, 7, 30, 0].map { |height| list_push(:heights, height) },
      set(:t, 0), set(:rising, 0), set(:falling, 0),
      loop_(add(:t, 1), list_set(:heights, 1, changed),
            list_sort(:ranks, by: :heights), set(:rising, order_number),
            list_sort(:ranks, by: :heights, descending: true), set(:falling, order_number),
            wait_vblank),
      console: :ps1,
    )
  end

  # The list's five places as one number.
  private def order_number
    (1..4).reduce(list_get(:ranks, 0)) { |number, i| binop(:+, binop(:*, number, int(5)), list_get(:ranks, i)) }
  end

  def test_a_list_whose_first_item_stays_first_is_sorted_as_the_interpreter_sorts_it
    PS1::CheckedRun.new.run(sorting_game(ring: false), frames: 12)
  end

  def test_narrow_numbers_are_compared_with_their_sign
    PS1::CheckedRun.new.run(sorting_game(ring: false, key_width: :byte), frames: 12)
  end

  def test_a_list_whose_items_go_round_its_slots_is_sorted_as_the_interpreter_sorts_it
    PS1::CheckedRun.new.run(sorting_game(ring: true), frames: 12)
  end
end
