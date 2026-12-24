# frozen_string_literal: true

require "test_helper"
require "stringio"

# What drawing a row of tiles costs on the 32-bit flat build, against the 16-bit one, counted as the
# segment-register loads in the routine that draws a row (Runtime::Scenery#emit_map_row). DOSBox's
# cycles are one for each instruction, so they cannot see what a 486 spends on a load: 3 clocks in
# real mode, 9 in protected mode, where the processor reads the descriptor (Intel, i486 Processor
# Programmer's Reference Manual, instruction clock counts). A row is the hot path of a scrolled
# view: it runs for every row of every background.
#
# The flat row reads a tile through a 32-bit address in the art, so it needs no more loads than the
# 16-bit row, which loads DS once to read the tiles and puts it back. This pins that the tiles being
# past 64K did not add a load to a row, which a place of 16 bits could not reach but a segment could
# be moved on to.
class TestDOSFlatSceneryCost < Minitest::Test
  # Records the loads of a segment register made while the routine that draws a row is written.
  module CountRowSegmentLoads
    SEGMENTS = %i[ds es fs gs ss].freeze

    def label(name)
      Thread.current[:row_window] = true if name == "rt_scenery_map_row"
      Thread.current[:row_window] = false if name == "rt_scenery_map_row_done"
      super
    end

    def mov(destination, source)
      Thread.current[:row_loads] << destination if Thread.current[:row_loads] && Thread.current[:row_window] && SEGMENTS.include?(destination)
      super
    end

    def pop(register)
      Thread.current[:row_loads] << register if Thread.current[:row_loads] && Thread.current[:row_window] && SEGMENTS.include?(register)
      super
    end
  end

  VBlank::IR::Backends::DOS::X86.prepend(CountRowSegmentLoads)

  def test_a_row_of_tiles_on_the_flat_build_loads_no_more_segment_registers_than_on_the_16_bit
    sixteen_bit = segment_loads_in_a_row(:sixteen_bit)
    flat = segment_loads_in_a_row(:none)

    assert_operator sixteen_bit, :>, 0
    assert_operator flat, :<=, sixteen_bit
  end

  private

  def segment_loads_in_a_row(variant)
    Thread.current[:row_loads] = []
    Thread.current[:row_window] = false
    game(variant).build_rom(console: :dos, variant: variant, out: StringIO.new, err: StringIO.new, profile: false)
    Thread.current[:row_loads].size
  ensure
    Thread.current[:row_loads] = nil
  end

  def game(_variant)
    VBlank.game("ROWCOST", consoles: %i[dos]) do
      screen :tiled
      image(:stripe, "#" => :red, "." => :blue) { (["####...."] * 8).join("\n") }
      tiles :ground, "#" => :stripe
      field = background :field, tiles: :ground, map: ["#" * 32] * 20
      step = var :step, 0
      game_loop do
        step += 1
        field.scroll_to step, step
      end
    end
  end
end
