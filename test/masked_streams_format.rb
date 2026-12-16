# frozen_string_literal: true

# Made-up packed formats shaped like the real ones a port writes: two streams of masked groups, each ended by $81 $AA
# and one byte skipped, and a routine that is a `limit:` setting tested in its first line and read again in the
# shared stream routine. Brought in by `VBlank.require_game_file` for
# test/all/vblank/ruby_compiler/test_unpacking_format_settings.rb.
#
# A stream is groups of a mask byte and up to eight bytes: a set bit, top bit first, reads a new byte, a clear one
# repeats the last, which starts over at nought with each mask. The picture is the streams' bytes interleaved.
module MaskedStreams
  GROUP_BYTES = 8
  TOP_BIT = 0x80
  END_MASK = 0x81
  END_SECOND_BYTE = 0xAA
  END_SKIP = 2
  MOST_BYTES = 0x2000
  MOST_STREAM_BYTES = (MOST_BYTES / 2) + GROUP_BYTES
  MOST_STREAM_GROUPS = MOST_STREAM_BYTES / GROUP_BYTES

  # Streams that end at an end mark.
  module Interleaved
    extend VBlank::Original::Packing::Format
    unpacks :interleaved, limit: MOST_BYTES
    called "made-up masked streams"

    def self.routine(block)
      at = block.variable(:at)
      evens = block.variable(:evens)
      odds = block.variable(:odds)
      even_bytes = block.list(:even_bytes, capacity: MOST_STREAM_BYTES, width: :byte)
      odd_bytes = block.list(:odd_bytes, capacity: MOST_STREAM_BYTES, width: :byte)

      block.emit_wrong_format_fault if block.setting(:limit) > MOST_BYTES
      at.write_value(block.from)
      MaskedStreams.emit_stream(block, at, even_bytes, evens, ends: true)
      MaskedStreams.emit_stream(block, at, odd_bytes, odds, ends: true)
      block.expect_size(evens * 2)
      block.repeat(evens, stop_when: block.finished) do |index|
        block.write(even_bytes[index])
        if index < odds
          block.write(odd_bytes[index])
        else
          block.write(0)
        end
      end
    end
  end

  # Streams of a fixed number of groups, with no end mark.
  module Fixed
    extend VBlank::Original::Packing::Format
    unpacks :fixed
    called "made-up fixed masked streams"

    GROUPS = 2
    BYTES = GROUPS * GROUP_BYTES

    def self.routine(block)
      at = block.variable(:at)
      evens = block.variable(:evens)
      odds = block.variable(:odds)
      even_bytes = block.list(:fixed_even_bytes, capacity: BYTES, width: :byte)
      odd_bytes = block.list(:fixed_odd_bytes, capacity: BYTES, width: :byte)

      at.write_value(block.from)
      MaskedStreams.emit_stream(block, at, even_bytes, evens, ends: false, groups: GROUPS)
      MaskedStreams.emit_stream(block, at, odd_bytes, odds, ends: false, groups: GROUPS)
      block.expect_size(BYTES * 2)
      block.repeat(BYTES, stop_when: block.finished) do |index|
        block.write(even_bytes[index])
        block.write(odd_bytes[index])
      end
    end
  end

  def self.emit_stream(block, at, bytes, count, ends:, groups: MOST_STREAM_GROUPS)
    mask = block.variable(:mask)
    last = block.variable(:last)
    ended = block.variable(:ended)
    count.write_value(0)
    ended.write_value(0)
    stop = ends ? (count * 2 >= block.setting(:limit)) | (ended == 1) : nil
    block.repeat(groups, stop_when: stop) do
      mask.write_value(block.byte(at))
      at.write_increase(1)
      if ends
        if mask == END_MASK && block.byte(at) == END_SECOND_BYTE
          at.write_increase(END_SKIP)
          ended.write_value(1)
        else
          emit_group(block, at, bytes, count, mask, last)
        end
      else
        emit_group(block, at, bytes, count, mask, last)
      end
    end
  end

  def self.emit_group(block, at, bytes, count, mask, last)
    last.write_value(0)
    block.repeat(GROUP_BYTES) do
      if (mask & TOP_BIT) != 0
        last.write_value(block.byte(at))
        at.write_increase(1)
      end
      bytes[count] = last
      count.write_increase(1)
      mask.write_value(mask << 1)
    end
  end
end
