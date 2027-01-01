# frozen_string_literal: true

module VBlank
  module Cartridge
    # A PlayStation program as a PS-X EXE: the code the PlayStation lowering linked, with the 2048-byte
    # header the console's BIOS (or an emulator, or a loader on a real console) reads in front of it.
    #
    # A PlayStation game ships on a disc, and the disc's SYSTEM.CNF names the program the BIOS loads
    # from it: a PS-X EXE. The same file can be handed to an emulator directly, or sent to a real
    # console over a serial cable by a loader, without a disc at all. That is what this is.
    #
    # The header (psx-spx, "CDROM File Formats", PS-X EXE), every number four bytes, low byte first:
    #
    #   000h  "PS-X EXE"
    #   010h  where to start running (the entry point)
    #   014h  the value for the global pointer register (gp); 0 here, the runtime sets its own
    #   018h  where in RAM the code goes
    #   01Ch  how many bytes of it, a multiple of 2048
    #   030h  where the stack starts (the loader sets sp to it), and 034h how much is added to that
    #   04Ch  text, which a Sony disc uses for the licence region; here it is the game's title, and never
    #         Sony's text
    #
    # The code follows at 800h, exactly as many bytes as 01Ch gives (an emulator refuses a file longer or
    # shorter than that).
    class PS1EXE
      include Console::PS1Hardware

      MAGIC = "PS-X EXE"
      HEADER_SIZE = 0x800
      BLOCK = 0x800
      ENTRY_AT = 0x10
      GP_AT = 0x14
      LOAD_AT = 0x18
      SIZE_AT = 0x1C
      STACK_AT = 0x30
      TEXT_AT = 0x4C
      TITLE_LENGTH = 64

      attr_reader :bytes

      # What the build worked out about the program, for the tools that read a running one back, or nil.
      attr_reader :built

      # The disc the program is on (PS1Disc), for a game that keeps data to read from one as it runs
      # (`table_groups`, or levels read as they start), or nil for a program that plays from its EXE
      # alone.
      attr_reader :disc

      # +image+ is the linked code and data, loaded at +load_at+; +entry+ is where it starts. +disc_data+
      # is what the program reads from the disc as it runs, for a game that does (PS1Disc::DATA_AT on).
      def initialize(image, title:, entry:, load_at: EXE_AT, built: nil, disc_data: nil)
        @built = built
        body = image.b
        body += "\0".b * ((-body.bytesize) % BLOCK)
        raise ArgumentError, "a PlayStation program holds #{PROGRAM_END - load_at} bytes, not #{body.bytesize}" if load_at + body.bytesize > PROGRAM_END

        @bytes = header(title, entry, load_at, body.bytesize) + body
        @disc = PS1Disc.new(program: @bytes, data: disc_data, title: title, stack: STACK_TOP) if disc_data
      end

      def size = @bytes.bytesize

      # The program's first two instructions, as RAM holds them at its entry point once it is
      # loaded: what tells them from other code that ran at those addresses before.
      def first_instructions
        entry, load_at = [ENTRY_AT, LOAD_AT].map { |at| @bytes.byteslice(at, 4).unpack1("V") }
        @bytes.byteslice(HEADER_SIZE + entry - load_at, 8).unpack("V2")
      end

      # The console a program of this kind is for; whether +bytes+ are one; and its title field.
      def self.console = :ps1
      def self.header?(bytes) = bytes.bytesize >= HEADER_SIZE && bytes.byteslice(0, MAGIC.bytesize) == MAGIC
      def self.title_field_of(bytes) = bytes.byteslice(TEXT_AT, TITLE_LENGTH)

      def console = self.class.console
      def header_title = self.class.title_field_of(@bytes)
      alias buffer bytes
      def var_addresses = @built&.variables
      def source_program = @built&.source_program

      # The `draw_place` lines the maths chip's loop does not draw, for a profile
      # (Diagnostics::SlowPlaces).
      def slow_place_lines
        @built ? IR::Backends::PS1::PlaceFaces.new(@built.source_program).slow_lines : []
      end

      # The game's title as the header holds it.
      def title = header_title.delete("\0").rstrip

      # Writes the program to +path+. A program on a disc is written as the disc instead: an image of
      # its sectors beside +path+ (.bin) and the cue sheet an emulator opens (.cue), as #played_path
      # names it; the EXE alone would play without the data it reads.
      def write(path)
        return File.binwrite(path, @bytes) unless @disc

        @disc.write(played_path(path))
      end

      # The file an emulator opens for the program written as +path+: +path+ itself, or for a program on
      # a disc, the cue sheet with its name.
      def played_path(path) = @disc ? path.sub(/\.\w+\z/, "") + ".cue" : path

      # Every file #write writes for +path+.
      def files_written(path) = @disc ? [played_path(path), PS1Disc.bin_path_for(played_path(path))] : [path]

      include ProfileNotes::WithRoutineSizes

      # How many frames its passes took, and where the time went: the program run in the emulator
      # (Diagnostics::PS1Profiler), reported for a person or as JSON. +keys+ are held from power-on, and
      # +settle+ passes run before the +frames+ passes measured.
      #
      # With a +tape+, the tape is played from power-on and +frames+ is a range of its frames, each read
      # by itself (Diagnostics::TapeProfile), keeping its +routines+ busiest routines, the game's and
      # the runtime's each (three where none is given).
      def profile(format: :human, out: $stdout, frames: Diagnostics::PS1Profiler::FRAMES,
                  settle: nil, keys: [], scene: nil, from: nil, press: [], tape: nil, routines: nil, lines: nil)
        Diagnostics::TapeProfile.refuse_scene!(scene, from, "PlayStation")
        Diagnostics::TimeByRoutine.refuse_press!(press, "PlayStation")
        Diagnostics::TimeByRoutine.refuse_lines!(lines, "PlayStation")
        if tape
          return Diagnostics::TapeProfile.profile(self, Diagnostics::PS1Profiler, tape: tape, frames: frames, keys: keys,
                                                                                  settle: settle, format: format, out: out,
                                                                                  routines: routines)
        end
        Diagnostics::TapeProfile.refuse_routines_without_tape!(routines)
        Diagnostics::TapeProfile.refuse_frame_range_without_tape!(frames)

        result = Diagnostics::PS1Profiler.run(self, frames: frames, settle: settle || Diagnostics::PS1Profiler::SETTLE,
                                                    keys: keys)
        cut_off = Diagnostics::Clipping.measure(self, frames: result.measured_frames.end, keys: keys)
        case format
        when :human
          Diagnostics::BuildNotes.render(self, out)
          Diagnostics::PS1Profiler.render(result, out: out)
          Diagnostics::Clipping.render(cut_off, out: out)
          Diagnostics::RoutineSizes.render(routine_sizes, out, whole: "a program of #{bytes.bytesize / 1024} KB")
        when :json
          out.puts(JSON.generate(result.to_h.merge(Diagnostics::Clipping.as_json(cut_off))
                                            .merge(Diagnostics::BuildNotes.as_json(self))
                                            .merge(Diagnostics::RoutineSizes.as_json(routine_sizes))))
        else raise ArgumentError, "unknown profile format #{format.inspect} (use :human or :json)"
        end
        result
      end

      private

      def header(title, entry, load_at, size)
        bytes = "\0".b * HEADER_SIZE
        bytes[0, MAGIC.bytesize] = MAGIC
        bytes[ENTRY_AT, 4] = [entry].pack("V")
        bytes[GP_AT, 4] = [0].pack("V")
        bytes[LOAD_AT, 4] = [load_at].pack("V")
        bytes[SIZE_AT, 4] = [size].pack("V")
        bytes[STACK_AT, 8] = [STACK_TOP, 0].pack("V2")
        text = title.to_s.gsub(/[^ -~]/, " ").byteslice(0, TITLE_LENGTH).b
        bytes[TEXT_AT, text.bytesize] = text
        bytes
      end
    end
  end
end
