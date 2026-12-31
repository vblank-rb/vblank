# frozen_string_literal: true

require "test_helper"
require "stringio"
require "dos_segment_loads"
require "dos_frame_cycles"

# What a table read costs when the art is above the first megabyte (DOS::Runtime::Flat, "Art above 1 MB"), against a flat
# build whose art is in the image and the 16-bit build (see TestDOSFlatReadCost for the clock
# reasoning).
#
# The art's selector has the same descriptor in both flat builds, with another base, and GS holds it for the whole run, so
# a read of a table above 1 MB is the instructions of one below it: [gs + index * 4 + place]. On a 486 that is a read with
# no segment-register load (9 clocks in protected mode, i486 Programmer's Reference Manual, instruction clock counts) and
# a 67h prefix on none of its places (a place made wide has none; a prefix costs 1 clock). The first test counts
# the segment loads the lowering emits for the reads, which DOSBox's cycles cannot see; the second pins DOSBox's cycles
# for the read, as the 16-bit tests count them (ours, not another console's), at no more than the
# in-image flat read's.
class TestDOSFlatExtendedCost < Minitest::Test
  FRAME_CYCLES = DOSFrameCycles::PLAIN_SCREEN
  READS_A_PASS = 16 # against one, so the table is read (and kept) in both games
  # Entries of the table the reads are of, a power of two as the small one is: 1 MB, which does not fit below the first megabyte with the game's pictures.
  ENTRIES = 262_144

  def test_a_read_of_a_table_above_the_first_megabyte_loads_no_segment_register
    # Sixteen reads against one, so both games keep the table: fifteen more reads add no load, where a read that loaded a
    # segment register would add fifteen.
    assert_equal 0, segment_loads(true) - segment_loads(false)
  end

  def test_a_read_of_a_table_above_the_first_megabyte_costs_what_one_in_the_image_does
    above = cycles_a_read(entries: ENTRIES)
    in_image = cycles_a_read(entries: 64)

    assert_operator above, :<=, in_image + 0.5, "a read costs #{above.round(1)} cycles above 1 MB and #{in_image.round(1)} in the image"
    # 13 is the budget the in-image flat read is held to (TestDOSFlatReadCost::BOUNDS), a fifth above its cost when measured.
    assert_operator above, :<, 13, "a read above 1 MB costs #{above.round(1)} cycles"
  end

  private

  def segment_loads(reads) = DOSSegmentLoads.counted_in { build(reads, ENTRIES) }

  def build(reads, entries)
    game(reads, entries).build_rom(console: :dos, variant: :none, out: StringIO.new, err: StringIO.new, profile: false)
  end

  def cycles_a_read(entries:) = (awake_share(true, entries) - awake_share(false, entries)) * FRAME_CYCLES / (READS_A_PASS - 1)

  def awake_share(reads, entries) = 1 - build(reads, entries).profile(out: StringIO.new, settle: 10, frames: 30).idle_share

  def game(reads, entries)
    VBlank.game("FLATEXT #{reads} #{entries}", consoles: %i[dos], variants: { dos: :none }) do
      screen :bitmap
      numbers = table :numbers, Array.new(entries) { |n| (n * 7) % 61 }, width: :word
      t = 0
      x = 0
      game_loop do
        t = (t + 1) & 63
        (reads ? READS_A_PASS : 1).times { x = numbers[(t + 1) & 63] }
        x += 0
      end
    end
  end
end
