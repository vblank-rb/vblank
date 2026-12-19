# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A DOS program that is only a file plays from the folder it lives in, as DOS runs one, so a
# program that needs files beside it (a DOS extender, its data) finds them. A program VBlank
# built in memory plays in a drive of its own with the program alone, as before.
class TestDOSProgramFolder < Minitest::Test
  X86 = VBlank::IR::Backends::DOS::X86
  DOSEXE = VBlank::Cartridge::DOSEXE
  DOSKit = VBlank::Console::DOSKit

  BESIDE = "DATA.BIN"
  BYTE_READ = 0x5A
  FILE_NAME_AT = 16

  # Opens DATA.BIN in the folder it runs from, reads its first byte into the start of its data
  # segment (which holds 0 until then), and loops. The data segment is told to the reader as
  # every program does.
  private def program
    asm = X86.new
    asm.mov_segment(:ax, :data)
    asm.mov(:ds, :ax)
    asm.xor(:bx, :bx)
    asm.mov(:es, :bx)
    asm.mov(X86.mem(nil, VBlank::Diagnostics::DOSMemory::DATA_SEGMENT_AT, seg: :es), :ax)
    asm.mov(asm.mem(nil, 0, size: 32), 0)
    asm.mov(asm.mem(nil, FILE_NAME_AT, size: 32), "DATA".unpack1("V"))
    asm.mov(asm.mem(nil, FILE_NAME_AT + 4, size: 32), ".BIN".unpack1("V"))
    asm.mov(asm.mem(nil, FILE_NAME_AT + 8, size: 32), 0)
    asm.mov(:dx, FILE_NAME_AT)
    asm.mov(:ax, 0x3D00) # open for reading
    asm.int(0x21)
    asm.mov(:bx, :ax)
    asm.mov(:ax, 0x3F00) # read
    asm.mov(:cx, 1)
    asm.mov(:dx, 0)
    asm.int(0x21)
    asm.label("forever")
    asm.jmp("forever")
    asm
  end

  private def executable
    asm = program
    code_size = asm.here
    data_segment = (code_size + 15) / 16
    assembled = asm.assemble(data: data_segment)
    image = assembled.bytes.ljust(data_segment * 16, "\0")
    DOSEXE.new(image, title: "BESIDE", entry: [0, 0], stack: [data_segment, 0xFFFE],
                      relocations: assembled.segment_words.map { |at| [0, at] }, extra_paragraphs: 0x1000)
  end

  # A folder holding the program and, beside it, the file it reads.
  private def in_folder_with_data
    Dir.mktmpdir("dos-program-folder") do |dir|
      path = File.join(dir, "BESIDE.EXE")
      executable.write(path)
      File.binwrite(File.join(dir, BESIDE), [BYTE_READ].pack("C"))
      yield path
    end
  end

  def test_a_program_given_as_a_file_reads_the_file_beside_it
    in_folder_with_data do |path|
      reader = VBlank::Diagnostics::Verifier.new(VBlank::Diagnostics::CartridgeFile.new(path), frames: 3)

      assert_equal BYTE_READ, reader.mem8(0)
    end
  end

  # The same program as a cartridge made in memory: it plays alone, as a program VBlank builds does.
  def test_a_program_made_in_memory_plays_without_the_files_beside_its_file
    in_folder_with_data do |path|
      reader = VBlank::Diagnostics::Verifier.new(executable, frames: 3)

      assert_equal 0, reader.mem8(0)
      assert File.exist?(File.join(File.dirname(path), BESIDE)), "the folder is left as it was"
    end
  end

  def test_a_probe_opened_with_no_folder_has_the_program_alone
    in_folder_with_data do |path|
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
      probe.step(3)

      assert_equal 0, probe.read8(0)
    ensure
      probe&.close
    end
  end

  def test_playing_from_a_folder_leaves_the_folder_as_it_was
    in_folder_with_data do |path|
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false, folder: File.dirname(path))
      probe.step(3)

      assert_equal BYTE_READ, probe.read8(0)
      assert_equal ["BESIDE.EXE", BESIDE], Dir.children(File.dirname(path)).sort
    ensure
      probe&.close
    end
  end
end
