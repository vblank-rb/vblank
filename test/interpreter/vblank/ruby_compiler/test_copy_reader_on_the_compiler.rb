# frozen_string_literal: true

require "test_helper"
require "copy_reader_tests"

# CopyReaderTests's routines in a game on the plain Ruby compiler: walked from their trees (RubyCompiler::UnpackingBlock),
# and held to the same bytes as today's front end writes. The program is the same on every lowering, which the
# tests' own files hold to the interpreter, so these play on the interpreter alone.
#
# Two of the tests keep a count in a `var` and move it on with `increase!`, which a game on the compiler writes as a
# local and `+=` (RubyCompiler::VarCopies refuses the other). They are written that way here, under the same names.
class TestCopyReaderOnTheCompiler < Minitest::Test
  include CopyReaderTests
  include UnpackingBuilders::Compiled

  def test_a_loop_whose_test_reads_the_copy_at_a_place_another_read_gives_reads_each_new_place
    Dir.mktmpdir do |folder|
      from = copy_of(folder, POINTED_COPY)
      unpacking = unpacking_builder.data_pack(from: from, version: "1") do |slots|
        slots.numbers :by_while, count: 1, width: :byte, signed: false
        slots.numbers :by_stop_when, count: 1, width: :byte, signed: false
        slots.numbers :three_deep, count: 1, width: :byte, signed: false
        slots.numbers :by_stop_value, count: 1, width: :byte, signed: false
        slots.fill_from_copy do |copy, pack|
          at = 0
          at += 1 while copy.byte(copy.byte(at)) != 0
          pack[:by_while][0] = at
          walked = 0
          repeat(15, stop_when: copy.byte(copy.byte(walked)) == 0) { walked += 1 }
          pack[:by_stop_when][0] = walked
          deep = 0
          deep += 1 while copy.byte(copy.byte(copy.byte(deep))) != 13
          pack[:three_deep][0] = deep
          stepped = 0
          repeat(15, stop_when: copy.byte(copy.byte(stepped)) ^ 7) { stepped += 1 }
          pack[:by_stop_value][0] = stepped
        end
      end.unpacking
      first = [first_pointing_at_nought(POINTED_COPY)].pack("C*")

      assert_equal({ by_while: first, by_stop_when: first, three_deep: [first_three_deep_at_thirteen(POINTED_COPY)].pack("C*"),
                     by_stop_value: [first_two_deep_not_seven(POINTED_COPY)].pack("C*") },
                   unpacking.slot_bytes_in(unpacking.run_on(game_player, frames: 4)))
    end
  end

  def test_a_stop_when_that_reads_past_the_copys_end_on_a_later_round_stops_the_routine_there
    Dir.mktmpdir do |folder|
      from = copy_of(folder, NO_NOUGHT_COPY)
      b = unpacking_builder(options: PACK_LEFT_OUT)
      b.data_pack(from: from, version: "1") do |slots|
        slots.numbers :reached, count: 1, width: :byte, signed: false
        slots.fill_from_copy do |copy, pack|
          at = 0
          repeat(10, stop_when: copy.byte(at) == 0) { at += 1 }
          pack[:reached][0] = at
        end
      end
      refused = refusal_reading_no_nought_copy(b)

      assert_kind_of VBlank::Original::WrongCopy, refused
      assert_match "reads byte 2 ", refused.message
    end
  end
end
