# frozen_string_literal: true

require "test_helper"
require "copy_reader_tests"

# A port's unpacking routine on the interpreter (CopyReaderTests), and what the build refuses as it
# plays the routine to make its pack (Builder::DataPacks#play_unpacking). The build plays it the
# same way on every run, so these are asked once, here.
class TestCopyReaderOnInterpreter < Minitest::Test
  include CopyReaderTests

  # What a pack of two tiles filled by +routine+ is refused with, as it is built.
  private def refusal_of_routine(error, &routine)
    Dir.mktmpdir do |folder|
      assert_raises(error) do
        unpacking_builder.data_pack(from: original(folder), version: "1") do |slots|
          slots.tiles :walls, count: 2
          slots.fill_from_copy(&routine)
        end
      end
    end
  end

  # Ten times the first speed is 100, past the 64 bytes of two tiles: a count worked out as the
  # routine runs cannot write into the next slot.
  def test_a_copy_too_long_for_its_slot_is_refused_at_build_time
    refused = refusal_of_routine(ArgumentError) do |copy, pack|
      copy.copy_bytes at: 0, count: copy.byte(SPEEDS_AT) * 10, into: pack[:walls]
    end

    assert_match ":walls", refused.message
    assert_match "bytes 0 to 63", refused.message
  end

  def test_a_byte_written_past_its_slot_is_refused_at_build_time
    refused = refusal_of_routine(ArgumentError) { |copy, pack| pack[:walls][copy.byte(SPEEDS_AT) * 10] = 1 }

    assert_match "byte 100 of slot :walls", refused.message
  end

  # A read past the copy's end, then a write past the slot that it led to: the read is the fault
  # the build names, since it came first.
  def test_a_read_past_the_end_of_the_copy_is_refused_naming_the_place
    refused = refusal_of_routine(VBlank::Original::WrongCopy) do |copy, pack|
      pack[:walls][0] = copy.byte(copy.byte(SPEEDS_AT) * 100)
      pack[:walls][copy.byte(SPEEDS_AT) * 10] = 1
    end

    assert_match "byte 1000", refused.message
    assert_match "0 to #{COPY_SIZE - 1}", refused.message
  end

  # The copy of an Advance original offers the Advance's formats, and no other unless the port
  # names it.
  def test_an_advance_copy_refuses_unpack_nemesis
    refused = refusal_of_routine(ArgumentError) { |copy, pack| copy.unpack_nemesis at: 0, into: pack[:walls] }

    assert_match "copy.unpack_nemesis", refused.message
    assert_match "Game Boy Advance", refused.message
    assert_match "lz77, rle", refused.message
    assert_match "nemesis is a format of Sega Genesis games", refused.message
    assert_match "formats:", refused.message
  end

  # Two formats of one routine name a working list alike, at two sizes. Formats share a list of one
  # name (Packing::BlockKit#list), which has one size, so the second size is refused naming both
  # formats and the list, whichever runs first: the bigger one's blocks would run off the end of the
  # smaller list, or the smaller one's would pass only in this order. Each keeps its first byte in
  # its list and writes it back.
  module KeptByteFormat
    def routine(block)
      kept = block.list(:kept, capacity: kept_capacity, width: :byte)
      kept[0] = block.byte(block.from)
      block.expect_size(1)
      block.write(kept[0])
    end
  end

  module FourKept
    extend VBlank::Original::Packing::Format
    extend KeptByteFormat
    unpacks :four_kept

    def self.kept_capacity = 4
  end

  module EightKept
    extend VBlank::Original::Packing::Format
    extend KeptByteFormat
    unpacks :eight_kept

    def self.kept_capacity = 8
  end

  private def build_refused_with(first, second)
    Dir.mktmpdir do |folder|
      assert_raises(ArgumentError) do
        unpacking_builder.data_pack(from: original(folder), version: "1", formats: [FourKept, EightKept]) do |slots|
          slots.numbers :kept, count: 2, width: :byte, signed: false
          slots.fill_from_copy do |copy, pack|
            copy.unpack(first, at: 0, into: pack[:kept])
            copy.unpack(second, at: 1, into: pack[:kept], start: 1)
          end
        end
      end
    end
  end

  def test_two_formats_naming_a_list_alike_at_two_sizes_are_refused
    [%i[four_kept eight_kept], %i[eight_kept four_kept]].each do |first, second|
      refused = build_refused_with(first, second)

      assert_match ":four_kept", refused.message
      assert_match ":eight_kept", refused.message
      assert_match ":kept", refused.message
      assert_match "capacity: 4", refused.message
      assert_match "capacity: 8", refused.message
    end
  end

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

  # A routine that never ends is stopped after as many frames as the copy and the pack have bytes,
  # not left to run for hours.
  def test_a_routine_that_never_ends_is_stopped
    Dir.mktmpdir do |folder|
      from = original(folder)
      refused = assert_raises(ArgumentError) do
        unpacking_builder.instance_eval do
          data_pack(from: from, version: "1") do |slots|
            slots.tiles :walls, count: 2
            slots.fill_from_copy do |copy, _pack|
              while copy.byte(0) >= 0
                wait_vblank
              end
            end
          end
        end
      end

      assert_match "did not get to its end", refused.message
    end
  end
end
