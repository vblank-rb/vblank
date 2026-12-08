# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a table read costs on DOS built for 32-bit flat memory (variants: { dos: :flat }), against the plain
# build, in DOSBox's cycles (one for each instruction, as Diagnostics::DOSProfiler counts them).
#
# The flat build reads a table through one wide address, [eax * scale + place], where the plain build loads a
# segment register and a 16-bit place. The budgets are ours, not another console's: the plain read is the
# baseline, and a flat read may cost no more: one wide address replaces the plain build's shift, add and 16-bit place.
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

  def test_a_flat_read_costs_no_more_than_a_plain_one
    assert_operator cycles_a_read(:flat) - cycles_a_read(:plain), :<=, 0
  end

  private

  def cycles_a_read(memory) = (awake_share(memory, true) - awake_share(memory, false)) * FRAME_CYCLES / READS_A_PASS

  def awake_share(memory, reads)
    1 - game(memory, reads).build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
                           .profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end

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
