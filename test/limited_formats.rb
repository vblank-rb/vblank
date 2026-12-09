# frozen_string_literal: true

# Two made-up packed formats whose routines test a setting of the format, written as a port writes one of its own
# (Original::Packing::Format) in normal Ruby: brought in by `VBlank.require_game_file` for
# test/all/vblank/ruby_compiler/test_unpacking_format_settings.rb.
#
# The first faults where its `limit:` setting is over 100, then copies two bytes.
module LimitedCopy
  extend VBlank::Original::Packing::Format
  MOST = 100
  unpacks :limited, limit: MOST

  def self.routine(block)
    at = block.from
    block.emit_wrong_format_fault if block.setting(:limit) > MOST
    block.expect_size(2)
    block.repeat(2, stop_when: block.finished) { |i| block.write(block.byte(at + i)) }
  end
end

# The second reads the setting inside its loop, as the library's shared stream routine reads one: four bytes, each
# written as 0 where it is over the limit.
module LimitedStream
  extend VBlank::Original::Packing::Format
  unpacks :limited_stream, limit: 100

  def self.routine(block)
    at = block.from
    block.expect_size(4)
    block.repeat(4, stop_when: block.finished) do |i|
      if block.byte(at + i) > block.setting(:limit)
        block.write(0)
      else
        block.write(block.byte(at + i))
      end
    end
  end
end
