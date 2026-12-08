# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# How a flat program that keeps its art above 1 MB starts (DOS::Runtime::Flat, "Art above 1 MB"): where it finds the
# memory (through the memory manager, XMS, which a PC with HIMEM.SYS has and DOSBox has by default, or from the BIOS's
# count where there is none), and what it says when there is not enough or its file cannot be read. Each runs the
# program in DOSBox with the machine's memory and manager set as the test says (RubyDOSEmulator::Core).
class TestDOSFlatExtendedStart < Minitest::Test
  DOS = VBlank::IR::Backends::DOS
  # The environment variables RubyDOSEmulator::Core reads for the machine's memory and manager (the gem loads when the
  # first program plays, so the names are written here).
  MEMORY = "RUBY_DOS_EMULATOR_MEMORY"
  XMS = "RUBY_DOS_EMULATOR_XMS"

  WORDS = 500_000 # two megabytes of whole numbers

  private def entry(number) = ((number * 2_654_435) % 2_000_000_011) - 1_000_000_000

  private def exe
    entries = Array.new(WORDS) { |n| entry(n) }
    DOS.new.build(VBlank.game("DOSGAME", consoles: %i[dos], variants: { dos: :flat }) do
      screen :bitmap
      big = table :big, entries, width: :word
      out = var :out, 0
      game_loop { out = big[WORDS - 7] }
    end.program(console: :dos))
  end

  # Runs +built+ (its bytes cut to +cut_to+ if given) in DOSBox with the settings the test names, for +frames+ frames.
  private def played(built, memory: nil, xms: nil, cut_to: nil, frames: 40)
    Dir.mktmpdir("dos-extended") do |dir|
      path = File.join(dir, "GAME.EXE")
      File.binwrite(path, built.bytes.byteslice(0, cut_to || built.bytes.bytesize))
      with_settings(memory, xms) do
        probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
        begin
          probe.step(frames)
          yield probe
        ensure
          probe.close
        end
      end
    end
  end

  private def with_settings(memory, xms)
    saved = [ENV.fetch(MEMORY, nil), ENV.fetch(XMS, nil)]
    ENV[MEMORY] = memory.to_s if memory
    ENV[XMS] = xms.to_s unless xms.nil?
    yield
  ensure
    ENV[MEMORY], ENV[XMS] = saved
  end

  # What the start kept about the memory it took (Flat::XMS_CELLS, in the code): the manager's far address, the block's
  # handle and the block's address.
  private def memory_cells(probe, built)
    absolute = probe.peek_linear(VBlank::Diagnostics::DOSMemory::DATA_SEGMENT_AT, 2).unpack1("v")
    code = (absolute - built.built.data_segment) << 4
    probe.peek_linear(code + built.built.labels.fetch(DOS::Runtime::Flat::XMS_CELLS), 10).unpack("vvvV")
  end

  private def text_on_screen(probe) = probe.text_screen

  def test_the_art_is_put_in_the_memory_managers_block_where_there_is_a_manager
    built = exe
    played(built, xms: true) do |probe|
      _offset, _segment, handle, base = memory_cells(probe, built)

      assert_operator handle, :>, 0, "a block was taken from the manager"
      assert_operator base, :>=, 0x10_0000
      assert_equal entry(WORDS - 7), probe.read32(built.built.variables.fetch(:out)), "and the game reads its table there"
    end
  end

  def test_the_art_is_put_at_the_end_of_the_first_megabyte_where_there_is_no_manager
    built = exe
    played(built, xms: false) do |probe|
      _offset, _segment, handle, base = memory_cells(probe, built)

      assert_equal [0, 0x10_0000], [handle, base]
      assert_equal entry(WORDS - 7), probe.read32(built.built.variables.fetch(:out))
    end
  end

  [true, false].each do |xms|
    define_method(:"test_a_computer_with_too_little_memory_is_told_so_#{xms ? 'with' : 'without'}_a_manager") do
      played(exe, memory: 2, xms: xms) do |probe|
        assert_includes text_on_screen(probe), "needs more memory above 1 MB"
        assert_equal 0, probe.peek_linear(DOS::Runtime::Flat::FAULT_MARK_AT, 1).getbyte(0), "it left, and did not fault"
      end
    end
  end

  def test_a_file_cut_short_is_named_and_the_game_says_it_could_not_read_it
    built = exe
    played(built, cut_to: built.bytes.bytesize - 100_000) do |probe|
      shown = text_on_screen(probe)

      assert_includes shown, "could not read all of its own file"
      assert_match(/GAME\.EXE/i, shown)
      assert_includes shown, "Copy the game to the disk again"
    end
  end
end
