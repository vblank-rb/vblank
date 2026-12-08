# frozen_string_literal: true

require "stringio"

# Counts the loads into a segment register the DOS lowering emits while a block builds a game, for the cost tests of the
# flat build (a load costs 9 clocks in protected mode on a 486, which DOSBox's cycles cannot see).
#
# It is one module, prepended once, so two test files in one process do not each add a counter and count every load twice.
# A load is `mov ds, ax` and a `pop` of a segment register; `mov_segment` only puts a segment number in a general register,
# and the `mov` that moves it into the segment register is the load, counted here.
module DOSSegmentLoads
  SEGMENT_REGISTERS = %i[ds es fs gs ss].freeze

  def mov(destination, source)
    Thread.current[:dos_segment_loads] << destination if Thread.current[:dos_segment_loads] && SEGMENT_REGISTERS.include?(destination)
    super
  end

  def pop(register)
    Thread.current[:dos_segment_loads] << register if Thread.current[:dos_segment_loads] && SEGMENT_REGISTERS.include?(register)
    super
  end

  VBlank::IR::Backends::DOS::X86.prepend(self)

  # The loads into segment registers made while the block runs; nothing built outside it is counted.
  def self.counted_in
    Thread.current[:dos_segment_loads] = []
    yield
    Thread.current[:dos_segment_loads].size
  ensure
    Thread.current[:dos_segment_loads] = nil
  end
end
