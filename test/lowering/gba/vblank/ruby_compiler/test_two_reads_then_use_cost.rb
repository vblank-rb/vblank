# frozen_string_literal: true

require "test_helper"

# What two reads of an Array cost where the game uses both a line later, on the Advance, in the
# bytes of ARM the GBA lowering emits. Between the first read and its use there is only the second
# read, which shows nothing: the check of its place, the wrap of one below zero and its stop. So
# the first read stops the game past the end, where Ruby stops a line later, and is not tried as
# nil (NilAnswers#close_read). Tried, it kept a flag beside its answer and asked for it at each
# use: in a small board game's loop that was an eighth of the cartridge.
class TestTwoReadsThenUseCost < Minitest::Test
  def test_two_reads_used_a_line_later_cost_no_more_than_each_used_at_once
    assert_operator used_after_both, :<=, used_at_once,
                    "the first of two reads is tried as nil though the game stops there as Ruby does"
  end

  private

  def used_after_both
    emitted_size do |first_of, last_of, at, total|
      first = first_of[at]
      last = last_of[at]
      total += first
      total += last
      first_of[0] = total
    end
  end

  def used_at_once
    emitted_size do |first_of, last_of, at, total|
      first = first_of[at]
      total += first
      last = last_of[at]
      total += last
      first_of[0] = total
    end
  end

  def emitted_size(&pass)
    built = VBlank.game("COST", consoles: %i[gba]) do
      first_of = [1, 2, 3]
      last_of = [2, 3, 4]
      at = 0
      total = 0
      game_loop do
        at += 1 if held(:a)
        instance_exec(first_of, last_of, at, total, &pass)
      end
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
