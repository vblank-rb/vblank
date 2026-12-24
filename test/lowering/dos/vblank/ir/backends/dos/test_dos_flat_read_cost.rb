# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_segment_loads"

# What a table read costs on DOS built for 32-bit flat memory (the plain build), against the 16-bit
# build.
#
# Two measures, because DOSBox's cycles are one for each instruction and cannot see what a 486 spends
# on a segment-register load or a prefix byte.
#
# The i486's own clocks (Intel, i486 Processor Programmer's Reference Manual, instruction clock counts): a
# load into DS, ES or GS (`mov sreg, r` or `pop sreg`) takes 3 clocks in real mode and 9 in protected mode, where
# the processor reads the descriptor; `push sreg` takes 3; a register-to-register mov and a memory read take 1
# and 1 to 3. The 16-bit build reads a table with `mov cx, seg; push ds; mov ds, cx; ...; pop ds`:
# two loads of 9 clocks and a push of 3, which is 21 more clocks than the read itself. The flat
# build keeps GS on the art for the whole run and reads through it, so a read has no segment load at
# all. The first test counts the segment loads a read emits, by measure that DOSBox cannot see; a
# 66h or 67h prefix costs one clock on a 486, and the flat build puts a 67h on every place it has
# not made wide, which the second test's cycles include.
#
# The budgets of the second are DOSBox cycles as the 16-bit tests count them, ours and not another
# console's.
class TestDOSFlatReadCost < Minitest::Test
  FRAME_CYCLES = 359_200
  READS_A_PASS = 16

  # Budgets: about a fifth above what each costs now.
  BOUNDS = { sixteen_bit: 16, flat: 13 }.freeze

  BOUNDS.each do |memory, bound|
    define_method(:"test_a_table_read_on_the_#{memory}_build_costs_under_#{bound}_cycles") do
      cost = cycles_a_read(memory)

      assert_operator cost, :<, bound, "a table read on the #{memory} build costs #{cost.round(1)} cycles"
    end
  end

  # A segment load costs 9 clocks in protected mode on a 486 (above), so the flat read has none.
  def test_a_flat_table_read_loads_no_segment_register
    # Sixteen reads against one, so both games keep the table: a game with no read drops it, and with it routines that load
    # a segment register. Fifteen more reads add no load on the flat build, and at least one each on
    # the 16-bit.
    assert_equal 0, segment_loads(:flat, true) - segment_loads(:flat, false)
    assert_operator segment_loads(:sixteen_bit, true) - segment_loads(:sixteen_bit, false), :>=, READS_A_PASS - 1
  end

  def test_a_flat_read_costs_no_more_than_a_16_bit_one
    assert_operator cycles_a_read(:flat) - cycles_a_read(:sixteen_bit), :<=, 0
  end

  private

  def segment_loads(memory, reads)
    DOSSegmentLoads.counted_in do
      game(memory, reads).build_rom(console: :dos, variant: built_as(memory), out: StringIO.new, err: StringIO.new, profile: false)
    end
  end

  def cycles_a_read(memory) = (awake_share(memory, true) - awake_share(memory, false)) * FRAME_CYCLES / (READS_A_PASS - 1)

  def awake_share(memory, reads)
    1 - game(memory, reads).build_rom(console: :dos, variant: built_as(memory), out: StringIO.new, err: StringIO.new, profile: false)
                           .profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end

  # Told outright, so a run's own variant does not turn either build into another.
  def built_as(memory) = memory == :flat ? VBlank::Console::NO_VARIANT : :sixteen_bit

  def game(memory, reads)
    variants = { dos: built_as(memory) }
    VBlank.game("FLATREAD #{memory} #{reads}", consoles: %i[dos], variants: variants) do
      screen :bitmap
      numbers = table :numbers, Array.new(64) { |n| (n * 7) % 61 }, width: :word
      t = var :t, 0
      x = var :x, 0
      game_loop do
        t = (t + 1) & 63
        (reads ? READS_A_PASS : 1).times { x = numbers[(t + 1) & 63] }
        x += 0
      end
    end
  end
end
