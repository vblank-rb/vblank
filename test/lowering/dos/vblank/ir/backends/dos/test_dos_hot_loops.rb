# frozen_string_literal: true

require "test_helper"
require "stringio"

# The routines a DOS game spends most of its time in are written as 32-bit code. In 32-bit code an
# instruction that works on 16 bits, reaches its memory by a 16-bit address or names a segment
# register carries a prefix byte, and each one costs a 486 a clock more (Intel, i486 Programmer's
# Reference Manual). So each routine's prefixed instructions are counted, as the console runs them:
# each place in it that ran, once.
class TestDOSHotLoops < Minitest::Test
  # The operand-size, address-size and segment prefixes. A repeat prefix (F2h, F3h) is part of its
  # instruction and costs no clock of its own.
  PREFIXES = [0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0x66, 0x67].freeze

  # rt_list_get and the routines it goes through.
  LIST_READ = /\Art_list_(get|slot|slot_within|read_slot|read_two|read_four)\z/

  def test_a_list_read_has_no_prefixed_instruction
    assert_empty prefixed_in(reading_lists, LIST_READ)
  end

  private

  # A list of each width, each read at an index worked out as the game runs.
  def reading_lists
    VBlank.build("LISTPFX", console: :dos, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      bytes = list :bytes, capacity: 8, width: :byte, full_of: 1
      halves = list :halves, capacity: 8, width: :half, full_of: 2
      words = list :words, capacity: 8, full_of: 3
      k = var :k, 0
      total = var :total, 0
      game_loop do
        total = bytes[k] + halves[k] + words[k]
        k += 1
        k = 0 if k > 7
      end
    end
  end

  # The bytes each prefixed instruction of the routines +named+ starts with, of those that ran over
  # thirty passes of +rom+, as hex: one for each place in the code, however often it ran.
  def prefixed_in(rom, named)
    profiler = VBlank::Diagnostics::DOSProfiler
    places = rom.built
    code = rom.buffer.byteslice(rom.buffer.byteslice(8, 2).unpack1("v") * 16, places.code)
    labels = places.labels.sort_by(&:last)
    VBlank::Diagnostics::Emulator.load_dos!
    ran = VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "GAME.EXE") do |core|
      profiler.start_program(core, [])
      core.run_frame while core.frames < 3600 && VBlank::Diagnostics::DOSMemory.read32(core, places.waits_counted_at) <= 10
      core.take_processor_time
      30.times { core.run_frame }
      profiler.offsets_in_code(core, places, core.take_processor_time).map(&:first)
    end
    inside = ran.select { |at| at < places.code && routine_at(labels, at) =~ named }
    assert_operator inside.size, :>, 5, "the routine ran"
    inside.select { |at| PREFIXES.include?(code.getbyte(at)) }.sort.map { |at| "#{routine_at(labels, at)}: #{code.byteslice(at, 4).unpack1('H*')}" }
  end

  def routine_at(labels, at) = labels[(labels.bsearch_index { |_, start| start > at } || labels.size) - 1]&.first.to_s
end
