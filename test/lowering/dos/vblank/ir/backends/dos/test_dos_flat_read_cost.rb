# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a table read costs on DOS built for 32-bit flat memory (variants: { dos: :flat }), against the plain
# build.
#
# Two measures, because DOSBox's cycles are one for each instruction and cannot see what a 486 spends
# on a segment-register load or a prefix byte.
#
# The i486's own clocks (Intel, i486 Processor Programmer's Reference Manual, instruction clock counts): a
# load into DS, ES or GS (`mov sreg, r` or `pop sreg`) takes 3 clocks in real mode and 9 in protected mode, where
# the processor reads the descriptor; `push sreg` takes 3; a register-to-register mov and a memory read take 1
# and 1 to 3. The plain build reads a table with `mov cx, seg; push ds; mov ds, cx; ...; pop ds`: two loads
# of 9 clocks and a push of 3, which is 21 more clocks than the read itself. The flat build keeps GS on the art
# for the whole run and reads through it, so a read has no segment load at all. The first test counts the
# segment loads a read emits, by measure that DOSBox cannot see; a 66h or 67h prefix costs one clock on a 486,
# and the flat build puts a 67h on every place it has not made wide, which the second test's cycles include.
#
# The budgets of the second are DOSBox cycles as the plain tests count them, ours and not another console's.
class TestDOSFlatReadCost < Minitest::Test
  FRAME_CYCLES = 359_200
  READS_A_PASS = 16

  # Budgets: about a fifth above what each costs now.
  BOUNDS = { plain: 16, flat: 13 }.freeze

  BOUNDS.each do |memory, bound|
    define_method(:"test_a_table_read_on_the_#{memory}_build_costs_under_#{bound}_cycles") do
      cost = cycles_a_read(memory)

      assert_operator cost, :<, bound, "a table read on the #{memory} build costs #{cost.round(1)} cycles"
    end
  end

  # A segment load costs 9 clocks in protected mode on a 486 (above), so the flat read has none.
  def test_a_flat_table_read_loads_no_segment_register
    # One load for the table itself being in the art; none for each of the sixteen reads.
    assert_operator segment_loads(:flat, true) - segment_loads(:flat, false), :<=, 1
    assert_operator segment_loads(:plain, true) - segment_loads(:plain, false), :>=, READS_A_PASS
  end

  def test_a_flat_read_costs_no_more_than_a_plain_one
    assert_operator cycles_a_read(:flat) - cycles_a_read(:plain), :<=, 0
  end

  private

  # The loads into a segment register the lowering made while it built the game.
  module CountSegmentLoads
    def mov(destination, source)
      Thread.current[:segment_loads] << destination if Thread.current[:segment_loads] && %i[ds es fs gs ss].include?(destination)
      super
    end
  end

  VBlank::IR::Backends::DOS::X86.prepend(CountSegmentLoads)

  # Counted only while the block runs, so nothing else that builds a game is counted.
  def segment_loads(memory, reads)
    Thread.current[:segment_loads] = []
    game(memory, reads).build_rom(console: :dos, variant: built_as(memory), out: StringIO.new, err: StringIO.new, profile: false)
    Thread.current[:segment_loads].size
  ensure
    Thread.current[:segment_loads] = nil
  end

  def cycles_a_read(memory) = (awake_share(memory, true) - awake_share(memory, false)) * FRAME_CYCLES / READS_A_PASS

  def awake_share(memory, reads)
    1 - game(memory, reads).build_rom(console: :dos, variant: built_as(memory), out: StringIO.new, err: StringIO.new, profile: false)
                           .profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end

  # Told outright, so a run's own variant does not turn the plain build into another.
  def built_as(memory) = memory == :flat ? :flat : VBlank::Console::NO_VARIANT

  def game(memory, reads)
    variants = memory == :flat ? { dos: :flat } : {}
    VBlank.game("FLATREAD #{memory} #{reads}", consoles: %i[dos], variants: variants) do
      screen :bitmap
      numbers = table :numbers, Array.new(64) { |n| (n * 7) % 61 }, width: :word
      t = var :t, 0
      x = var :x, 0
      game_loop do
        t = (t + 1) & 63
        if reads
          READS_A_PASS.times { x = numbers[(t + 1) & 63] }
        end
        x += 0
      end
    end
  end
end
