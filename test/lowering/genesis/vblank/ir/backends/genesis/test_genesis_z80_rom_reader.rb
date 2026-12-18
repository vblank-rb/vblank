# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "tmpdir"
require "stringio"

# The Z80 of a Genesis game built with the Z80 clock driver and its cartridge reader (test build
# only) reads the cartridge through the 32 KB window the sound processor sees it by, and keeps off
# the cartridge while the 68000 reads the controllers (the UNSAFE and BLOCK flags, as Sega's GEMS
# driver does). The reader is what the song player will read its songs with; here a request in the
# Z80's memory (count, bank, window place) asks it to copy bytes of the cartridge to a reply place,
# and the bytes are held to the cartridge file's.
class TestGenesisZ80RomReader < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Span = Data.define(:from, :to)

  private def game
    tune = SoundMomentsGame.tune
    proc do
      enable_sound
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      tunes = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        tunes.play 0 if count == 2
        count = count + 1
        wait_vblank
      end
    end
  end

  private def built_program
    game = self.game
    VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis)).tap do |builder|
      builder.instance_eval(&game)
      builder.finalize_program
    end.program
  end

  # Builds the game with the reader (or without), opens it in the emulator and hands the block the
  # core, the cartridge's bytes and the cartridge.
  private def with_core(reader: true)
    game = self.game
    rom = Driver.with_clock_driver_built(rom_reader: reader) do
      VBlank.build("Z80ROM", console: :genesis, out: StringIO.new, err: StringIO.new, &game)
    end
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      begin
        10.times { core.run_frame }
        yield core, File.binread(path), rom
      ensure
        core.destroy
      end
    end
  end

  private def ask(core, address, count)
    bank = address >> 15
    place = 0x8000 | (address & 0x7FFF)
    [[Driver::PROBE_BANK, bank & 0xFF], [Driver::PROBE_BANK + 1, bank >> 8], [Driver::PROBE_PLACE, place & 0xFF],
     [Driver::PROBE_PLACE + 1, place >> 8], [Driver::PROBE_COUNT, count]].each { |at, value| core.z80_ram_write8(at, value) }
  end

  private def reply(core, count) = Array.new(count) { |at| core.z80_ram_read8(Driver::PROBE_REPLY + at) }

  # The first of +ins+ that overlaps one of +others+ (a span is on the console's clock, from the
  # first instruction of a stretch to the first after it), with that one, or nil.
  private def overlapping(ins, others)
    ins.each { |inside| others.each { |other| return [inside, other] if inside.from < other.to && other.from < inside.to } }
    nil
  end

  private def spans(arrivals, from, to)
    starts = arrivals.select { |address, _| address == from }.map(&:last)
    ends = arrivals.select { |address, _| address == to }.map(&:last)
    starts.filter_map { |start| (ended = ends.find { |at| at > start }) && Span.new(start, ended) }
  end

  def test_the_z80_copies_bytes_of_the_cartridge_from_the_start_and_from_a_later_bank
    with_core do |core, file, _rom|
      assert_operator file.bytesize, :>, 0x8000 + 32, "the cartridge has a second bank for the window to move to"
      [0x100, file.bytesize - 32].each do |address|
        ask(core, address, 32)
        2.times { core.run_frame }

        assert_equal 0, core.z80_ram_read8(Driver::PROBE_COUNT), "the Z80 answered the request for #{address}"
        assert_equal file.byteslice(address, 32).bytes, reply(core, 32)
      end
    end
  end

  # The Z80 asked to copy 255 bytes at every wake keeps it in the cartridge for most of each frame,
  # so the 68000's read of the controllers in the blank finds it there: the 68000 waits
  # (rt_z80_kept_off_for_pad looks again after a pause), and its read comes between two of the Z80's
  # reads, never inside one.
  def test_the_68000_reads_the_controllers_between_the_z80s_reads_of_the_cartridge
    with_core do |core, file, rom|
      z80 = Driver.with_clock_driver_built(rom_reader: true) { Driver.program(Genesis::Runtime::Wakes.plan_of(built_program)) }
      code = rom.built.code
      pad = code.fetch("rt_z80_kept_off_for_pad_read")
      pad_over = code.fetch("rt_z80_kept_off_for_pad_let_back")
      waits = code.fetch("rt_z80_kept_off_for_pad_wait")
      core.watch_arrivals([pad, pad_over, waits])
      core.watch_z80_arrivals([z80.address_of(:probe_reading), z80.address_of(:probe_read)])
      core.z80_ram_write8(Driver::PROBE_REPEAT, 1)
      ask(core, 0x100, 255)
      20.times { core.run_frame }
      _, z80_arrivals = core.take_z80_arrivals
      _, arrivals = core.take_arrivals
      pad_reads = spans(arrivals, pad, pad_over)
      z80_reads = spans(z80_arrivals, z80.address_of(:probe_reading), z80.address_of(:probe_read))

      assert_operator pad_reads.size, :>=, 15, "the controllers are read in each blank"
      assert_operator z80_reads.size, :>=, 20, "the Z80 reads the cartridge at each wake"
      assert_operator arrivals.count { |address, _| address == waits }, :>, 0, "a read of the controllers found the Z80 in the cartridge and waited"
      assert_nil overlapping(pad_reads, z80_reads)
      assert_equal file.byteslice(0x100, 255).bytes, reply(core, 255)
      # The check can fail: a read of the controllers inside one of the Z80's reads is found.
      inside = z80_reads.first
      refute_nil overlapping([Span.new(inside.from + 1, inside.from + 2)], z80_reads)
    end
  end

  # With the reader built the controllers are read the way Recordings reads them, so a Z80 in the
  # cartridge is waited for; a game without it reads them plainly and its Z80 program has no reader.
  def test_the_blank_reads_the_controllers_with_the_z80_kept_off_only_where_the_reader_is_built
    with_core do |_core, _file, rom|
      assert_includes rom.built.code, "rt_z80_kept_off_for_pad"
    end
    with_core(reader: false) do |_core, _file, rom|
      refute_includes rom.built.code, "rt_z80_kept_off_for_pad"
    end
  end
end
