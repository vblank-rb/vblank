# frozen_string_literal: true

require "json"

module VBlank
  module Cartridge
    # A Sega Genesis cartridge: the code the Genesis lowering linked, with the vectors and the header
    # the console reads in front of it.
    #
    # The 68000 reads its first two long words at power-on: the place the stack starts, and the place
    # to start running. The 62 vectors after them give where it goes when something goes wrong (an
    # address error, a division by zero, an instruction it does not know) and when an interrupt
    # comes: the horizontal blank (level 4) and the vertical blank (level 6) are the ones a game
    # uses. All 64 are four bytes each, big-endian, so the vectors fill the first 256 bytes of the
    # cartridge. A vector a game does not name points where reset does, so a fault restarts the game
    # in place of running off into the weeds.
    #
    # The header sits at $100, 256 bytes of text and numbers: the console's name (which must start
    # with "SEGA" or a console with the security check will not start the cartridge), the maker, the
    # game's title twice (once as the home market writes it and once as the overseas market does),
    # a serial number, the checksum, which devices the game reads (J is a three-button pad), where the
    # cartridge's ROM and the console's RAM are, the memory the cartridge adds, and which regions it
    # is for. The console itself reads none of it but the "SEGA". An emulator or a flash cart reads
    # all of it to know what the cartridge is, and an emulator that checks reads the checksum:
    # every 16-bit word from $200 to the end of the cartridge, added up and kept to 16 bits.
    #
    # The code starts at $200, where the header ends.
    #
    # References: Sega's Genesis Software Manual; SGDK, src/boot/sega.s (the header and the security
    # check); Genesis Plus GX, core/loadrom.c (what an emulator reads of the header).
    class GenesisROM
      include Console::GenesisHardware

      SMALLEST = 0x10000

      # The place the stack starts, the top of work RAM. The 68000 pushes by taking the pointer down
      # first, so the first push lands in the last long word of RAM.
      STACK_START = WRAM + WRAM_SIZE - 2

      attr_reader :bytes

      # What the build worked out about the cartridge, for the tools that read a running one
      # back, or nil.
      attr_reader :built

      # +saves+ for a game that keeps save memory, whose header then names the battery-backed RAM, and
      # +devices+ the letters the header names the devices the game reads by ("J" a three-button pad, "6" a six-button one).
      # +image+ is the linked code and data, from $200. +vectors+ names where each vector points, by
      # Console::GenesisHardware::VECTORS's names (:stack is the one that is not an address of code);
      # one not named points where reset does.
      def initialize(image, title:, vectors:, built: nil, saves: false, devices: "J")
        @built = built
        @saves = saves
        @devices = devices
        unknown = vectors.keys - VECTORS.keys
        raise ArgumentError, "a Genesis has no #{unknown.join(', ')} vector" unless unknown.empty?

        @bytes = padded(("\0".b * CODE_AT) + image.b)
        write_vectors(vectors)
        write_header(title)
        write_checksum
      end

      def size = @bytes.bytesize

      include ProfileNotes::WithRoutineSizes

      # The console a cartridge of this kind is for; whether +bytes+ are one (a cartridge whose header
      # starts with the console's name, SEGA); and its title field.
      def self.console = :genesis

      def self.header?(bytes)
        bytes.bytesize >= CODE_AT && bytes.byteslice(CONSOLE_NAME_AT, 4) == "SEGA"
      end

      def self.title_field_of(bytes) = bytes.byteslice(DOMESTIC_NAME_AT, TITLE_LENGTH)

      def console = self.class.console
      def header_title = self.class.title_field_of(@bytes)
      alias buffer bytes
      def var_addresses = @built&.variables
      def source_program = @built&.source_program

      # The game's title as the header holds it.
      def title = header_title.rstrip

      def write(path) = File.binwrite(path, @bytes)

      # How many frames its passes took: the cartridge run in the emulator
      # (Diagnostics::GenesisProfiler), reported for a person or as JSON. +keys+ are held from
      # power-on, and +settle+ passes run before the +frames+ passes measured.
      #
      # With a +tape+, the tape is played from power-on and +frames+ is a range of its frames, each
      # read by itself (Diagnostics::TapeProfile), keeping its +routines+ busiest routines, the
      # game's and the runtime's each (three where none is given).
      def profile(format: :human, out: $stdout, frames: Diagnostics::GenesisProfiler::FRAMES,
                  settle: nil, keys: [], scene: nil, from: nil, press: [], tape: nil, routines: nil, lines: nil)
        Diagnostics::TapeProfile.refuse_scene!(scene, from, "Genesis")
        Diagnostics::TimeByRoutine.refuse_press!(press, "Genesis")
        Diagnostics::TimeByRoutine.refuse_lines!(lines, "Genesis")
        if tape
          return Diagnostics::TapeProfile.profile(self, Diagnostics::GenesisProfiler, tape: tape, frames: frames, keys: keys,
                                                                                      settle: settle, format: format, out: out,
                                                                                      routines: routines)
        end
        Diagnostics::TapeProfile.refuse_routines_without_tape!(routines)
        Diagnostics::TapeProfile.refuse_frame_range_without_tape!(frames)

        result = Diagnostics::GenesisProfiler.run(self, frames: frames, settle: settle || Diagnostics::GenesisProfiler::SETTLE,
                                                        keys: keys)
        cut_off = Diagnostics::Clipping.measure(self, frames: result.measured_frames.end, keys: keys)
        case format
        when :human
          Diagnostics::BuildNotes.render(self, out)
          Diagnostics::GenesisProfiler.render(result, out: out)
          Diagnostics::Clipping.render(cut_off, out: out)
          Diagnostics::RoutineSizes.render(routine_sizes, out, whole: "a cartridge of #{size / 1024} KB")
        when :json
          out.puts(JSON.generate(result.to_h.merge(Diagnostics::Clipping.as_json(cut_off))
                                            .merge(Diagnostics::BuildNotes.as_json(self))
                                            .merge(Diagnostics::RoutineSizes.as_json(routine_sizes))))
        else raise ArgumentError, "unknown profile format #{format.inspect} (use :human or :json)"
        end
        result
      end

      private

      # A power of two in size, of at least SMALLEST, with the empty part of the cartridge as the
      # bytes of an erased chip.
      def padded(bytes)
        size = SMALLEST
        size *= 2 while size < bytes.bytesize
        raise ArgumentError, "a Genesis cartridge holds #{CARTRIDGE_END} bytes, not #{bytes.bytesize}" if size > CARTRIDGE_END

        bytes + ("\xFF".b * (size - bytes.bytesize))
      end

      def write_vectors(vectors)
        reset = vectors.fetch(:reset)
        VECTORS.each do |name, at|
          next if name == :stack

          @bytes[at, 4] = [vectors.fetch(name, reset)].pack("N")
        end
        @bytes[VECTORS.fetch(:stack), 4] = [vectors.fetch(:stack, STACK_START)].pack("N")
      end

      def write_header(title)
        @bytes[CONSOLE_NAME_AT, 16] = "SEGA MEGA DRIVE "
        @bytes[COPYRIGHT_AT, 16] = "(C)VBLK 2026.NOV"
        @bytes[DOMESTIC_NAME_AT, TITLE_LENGTH] = title_field_for(title)
        @bytes[OVERSEAS_NAME_AT, TITLE_LENGTH] = title_field_for(title)
        @bytes[SERIAL_AT, 14] = "GM 00000000-00"
        @bytes[DEVICES_AT, 16] = @devices.ljust(16, " ")
        @bytes[ROM_START_AT, 16] = [0, size - 1, WRAM, WRAM + WRAM_SIZE - 1].pack("N4")
        # The memory the cartridge adds: 32K of battery-backed RAM on odd bytes, or none.
        @bytes[SAVE_HEADER_AT, 12] = @saves ? "RA\xF8\x20".b + [SAVE_RAM_FIRST, SAVE_RAM_LAST].pack("N2") : " " * 12
        @bytes[0x1BC, 12] = " " * 12 # a modem: none
        @bytes[0x1C8, 40] = " " * 40
        @bytes[REGION_AT, 16] = "JUE".ljust(16, " ")
      end

      # Upper-case letters, digits and spaces, padded with spaces, as the cartridges of the day.
      def title_field_for(title)
        title.to_s.upcase.gsub(/[^A-Z0-9 ]/, " ").byteslice(0, TITLE_LENGTH).b.ljust(TITLE_LENGTH, " ")
      end

      def write_checksum
        @bytes[CHECKSUM_AT, 2] = [@bytes.byteslice(CODE_AT..).unpack("n*").sum & 0xFFFF].pack("n")
      end
    end
  end
end
