# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A DOS program VBlank did not build plays from the folder it lives in, under its own name, as DOS
# runs one, so a program that needs files beside it (a DOS extender, its data) finds them. The
# folder on disk never changes. A program VBlank built plays alone, as before.
class TestDOSProgramFolder < Minitest::Test
  X86 = VBlank::IR::Backends::DOS::X86
  DOSEXE = VBlank::Cartridge::DOSEXE
  CartridgeFile = VBlank::Diagnostics::CartridgeFile

  BESIDE = "DATA.BIN"
  BYTE_READ = 0x5A
  BYTE_WRITTEN = 0x77
  READ_NAME_AT = 16
  WRITE_NAME_AT = 48

  # The first steps: the data segment told to the reader as every program does, and the byte at its
  # start set to 0.
  private def start_of(asm)
    asm.mov_segment(:ax, :data)
    asm.mov(:ds, :ax)
    asm.xor(:bx, :bx)
    asm.mov(:es, :bx)
    asm.mov(X86.mem(nil, VBlank::Diagnostics::DOSMemory::DATA_SEGMENT_AT, seg: :es), :ax)
    asm.mov(asm.mem(nil, 0, size: 32), 0)
  end

  # +name+ and a nought after it, stored four bytes at a time from +at+ in the data segment.
  private def store_name(asm, at, name)
    "#{name}\0\0\0\0".b.unpack("V*").each_with_index do |word, index|
      asm.mov(asm.mem(nil, at + (index * 4), size: 32), word)
    end
  end

  # Opens +name+ for reading and reads its first byte into the start of its data segment.
  private def read_first_byte(asm, name)
    store_name(asm, READ_NAME_AT, name)
    asm.mov(:dx, READ_NAME_AT)
    asm.mov(:ax, 0x3D00) # open for reading
    asm.int(0x21)
    asm.mov(:bx, :ax)
    asm.mov(:ax, 0x3F00) # read
    asm.mov(:cx, 1)
    asm.mov(:dx, 0)
    asm.int(0x21)
  end

  # Makes OUT.BIN and writes over DATA.BIN, both with the byte at the start of the data segment.
  private def write_two_files(asm)
    asm.mov(asm.mem(nil, 0, size: 32), BYTE_WRITTEN)
    store_name(asm, READ_NAME_AT, "OUT.BIN")
    store_name(asm, WRITE_NAME_AT, BESIDE)
    asm.mov(:dx, READ_NAME_AT)
    asm.mov(:cx, 0)
    asm.mov(:ax, 0x3C00) # create
    asm.int(0x21)
    write_one_byte_and_close(asm)
    asm.mov(:dx, WRITE_NAME_AT)
    asm.mov(:ax, 0x3D01) # open for writing
    asm.int(0x21)
    write_one_byte_and_close(asm)
  end

  private def write_one_byte_and_close(asm)
    asm.mov(:bx, :ax)
    asm.mov(:ax, 0x4000) # write
    asm.mov(:cx, 1)
    asm.mov(:dx, 0)
    asm.int(0x21)
    asm.mov(:ax, 0x3E00) # close
    asm.int(0x21)
  end

  # An EXE whose code is what the block adds after the start. Wrap it in #foreign for one VBlank
  # did not build.
  private def executable
    asm = X86.new
    start_of(asm)
    yield asm
    asm.label("forever")
    asm.jmp("forever")
    code_size = asm.here
    data_segment = (code_size + 15) / 16
    assembled = asm.assemble(data: data_segment)
    image = assembled.bytes.ljust(data_segment * 16, "\0")
    DOSEXE.new(image, title: "BESIDE", entry: [0, 0], stack: [data_segment, 0xFFFE],
                      relocations: assembled.segment_words.map { |at| [0, at] }, extra_paragraphs: 0x1000)
  end

  private def reader(name: BESIDE) = executable { |asm| read_first_byte(asm, name) }

  # The same program as another linker makes it: a header of 32 bytes (the one relocation
  # fits in it), so what VBlank keeps at the title is the program's own code here, and
  # code after the image that is not zero.
  private def foreign(program)
    bytes = program.bytes
    raise "this helper takes a program with one relocation" unless bytes.unpack1("@6v") == 1

    image = bytes.byteslice(DOSEXE::HEADER_SIZE..).b + ("\x90".b * 0x200)
    size = 32 + image.bytesize
    header = bytes.byteslice(0, 32).b
    header[2, 2] = [size % 512].pack("v")
    header[4, 2] = [(size + 511) / 512].pack("v")
    header[8, 2] = [2].pack("v")
    header[0x18, 2] = [0x1C].pack("v")
    header + image
  end

  # A folder holding the program (a DOSEXE, or the bytes of a file) as BESIDE.EXE and, beside it,
  # DATA.BIN and a subfolder's file.
  private def in_folder_with(program, extras: {})
    Dir.mktmpdir("dos-program-folder") do |dir|
      path = File.join(dir, "BESIDE.EXE")
      program.is_a?(String) ? File.binwrite(path, program) : program.write(path)
      File.binwrite(File.join(dir, BESIDE), [BYTE_READ].pack("C"))
      FileUtils.mkdir_p(File.join(dir, "SUB"))
      File.binwrite(File.join(dir, "SUB", "IN.BIN"), [BYTE_READ + 1].pack("C"))
      extras.each { |name, bytes| File.binwrite(File.join(dir, name), bytes) }
      yield path
    end
  end

  # The file number of the cache entry for the folder +path+ is in: a new entry, made by copying
  # again, has another.
  private def cache_entry_number(path)
    digest = Digest::SHA256.hexdigest(File.realpath(File.dirname(path)))[0, 24]
    File.stat(File.join(RubyDOSEmulator::DriveCache.directory, digest)).ino
  end

  private def byte_read_by(path, frames: 3)
    reader = VBlank::Diagnostics::Verifier.new(CartridgeFile.new(path), frames: frames)
    reader.mem8(0)
  end

  def test_a_program_given_as_a_file_reads_the_file_beside_it
    in_folder_with(foreign(reader)) { |path| assert_equal BYTE_READ, byte_read_by(path) }
  end

  # The nearest wrong: a 32-byte header with code at the title is not a VBlank signature.
  def test_a_short_header_with_code_at_the_title_is_not_a_built_program
    program = foreign(reader)

    assert_equal 2, program.unpack1("@8v"), "the header is 32 bytes"
    refute_empty program.byteslice(DOSEXE::TITLE_AT, DOSEXE::TITLE_LENGTH).delete("\0")
    refute DOSEXE.built_by_vblank?(program)
    assert DOSEXE.built_by_vblank?(reader.bytes)
    in_folder_with(program) { |path| assert_equal BYTE_READ, byte_read_by(path) }
  end

  def test_a_program_reads_a_file_in_a_subfolder_of_its_folder
    in_folder_with(foreign(reader(name: "SUB\\IN.BIN"))) { |path| assert_equal BYTE_READ + 1, byte_read_by(path) }
  end

  def test_a_relative_path_is_made_absolute_when_the_cartridge_is_made
    in_folder_with(foreign(reader)) do |path|
      file = Dir.chdir(File.dirname(path)) { CartridgeFile.new("BESIDE.EXE") }

      assert Pathname.new(file.path).absolute?
      assert_equal BYTE_READ, VBlank::Diagnostics::Verifier.new(file, frames: 3).mem8(0)
    end
  end

  # The same program as a cartridge made in memory: it plays alone, as a program VBlank builds does.
  def test_a_program_made_in_memory_plays_without_the_files_beside_its_file
    in_folder_with(foreign(reader)) { |_path| assert_equal 0, VBlank::Diagnostics::Verifier.new(reader, frames: 3).mem8(0) }
  end

  # A program VBlank built, read back from its file: it has the signature, so it plays alone, and a
  # GAME.SAV that happens to be in the folder is not its save.
  def test_a_built_program_read_back_from_its_file_plays_alone_and_takes_no_save_from_the_folder
    in_folder_with(reader, extras: { "GAME.SAV" => "not a save", "game.exe" => "not a program" }) do |path|
      probe = VBlank::Console.for(:dos).open_probe(CartridgeFile.new(path), path, save_dir: nil)
      probe.step(3)

      assert_equal 0, probe.read8(0)
      assert_nil probe.save_memory_file
    ensure
      probe&.close
    end
  end

  def test_a_probe_opened_straight_on_a_file_has_the_program_alone
    in_folder_with(reader) do |path|
      probe = VBlank::Diagnostics::DOSProbe.new(path, hold: false)
      probe.step(3)

      assert_equal 0, probe.read8(0)
    ensure
      probe&.close
    end
  end

  def test_what_a_program_writes_is_read_back_and_never_reaches_the_folder_on_disk
    in_folder_with(foreign(executable { |asm| write_two_files(asm) })) do |path|
      core = VBlank::Diagnostics::Emulator.open_dos(path)
      5.times { core.run_frame }

      assert_equal [BYTE_WRITTEN].pack("C"), core.drive_file("OUT.BIN")
      assert_equal BYTE_WRITTEN, core.drive_file(BESIDE).getbyte(0)
      core.destroy

      assert_equal [BYTE_READ].pack("C"), File.binread(File.join(File.dirname(path), BESIDE))
      assert_equal %w[BESIDE.EXE DATA.BIN SUB], Dir.children(File.dirname(path)).sort
    end
  end

  # The drive is put back after a run that wrote and made files: the next run on the folder, which
  # gets the same copy, finds the original.
  def test_the_drive_is_clean_for_the_next_run_after_a_run_that_wrote_and_made_files
    in_folder_with(foreign(executable { |asm| write_two_files(asm) })) do |path|
      core = VBlank::Diagnostics::Emulator.open_dos(path)
      5.times { core.run_frame }
      core.destroy
      entry = cache_entry_number(path)
      again = VBlank::Diagnostics::Emulator.open_dos(path)

      assert_nil again.drive_file("OUT.BIN")
      assert_equal [BYTE_READ].pack("C"), again.drive_file(BESIDE)
      assert_equal entry, cache_entry_number(path), "the second run used the first's entry, copying nothing"
    ensure
      again&.destroy
    end
  end
end
