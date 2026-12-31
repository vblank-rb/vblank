# frozen_string_literal: true

module VBlank
  module Diagnostics
    # A RUNNING DOS PROGRAM'S MEMORY, read by the offset its own code uses. A game's numbers live in one data
    # segment, and DOS chose the segment when it loaded the program, so the program says where: its first
    # act is to store its data segment in the Intra-Application Communication Area, the 16 bytes at
    # 0040:00F0 (linear 4F0h) that the PC's designers kept free for programs to talk to each other. A
    # reader takes the segment from there and an address is an offset into it.
    #
    # The headless run (IR::Backends::DOS::HeadlessRun) and the finished-program reader (DOSProbe) both read
    # through this, each handing over the emulator core it holds.
    module DOSMemory
      # Where the program keeps its data segment: 0040:00F0.
      DATA_SEGMENT_AT = 0x4F0

      # A byte beside it that a program started as `GAME.EXE HOLD` sets, to wait at its start until a reader
      # clears it (RubyDOSEmulator::Core::START_GATE_AT, which is the same place). The byte is nought in a
      # PC that nobody reads, and the program never waits there.
      START_GATE_AT = 0x4F2

      module_function

      def read8(core, offset) = bytes(core, offset, 1).getbyte(0)
      def read16(core, offset) = bytes(core, offset, 2).unpack1("v")
      def read32(core, offset) = bytes(core, offset, 4).unpack1("V")

      def write32(core, offset, value) = core.poke(linear(core, offset), [value & 0xFFFF_FFFF].pack("V"))

      def bytes(core, offset, count) = core.peek(linear(core, offset), count)

      # Where the program's code runs, as a linear address: the one answer for every reader
      # that has to find an instruction by its offset (+places+, DOS::Places). A 32-bit program
      # says it in its code segment's descriptor, which the tables in the loaded copy hold: the
      # block above 1 MB for a game whose code is moved there, and else where DOS loaded it. A
      # 16-bit program's code is where DOS loaded it. Ask once the program is up (it has stored
      # its data segment), and after it has passed its gate where the code moves.
      def code_at(core, places)
        loaded = loaded_code_at(core, places)
        tables = places.labels["rt_gdt"]
        return loaded unless tables

        entry = core.peek(loaded + tables + CODE_DESCRIPTOR_AT, 8)
        base = entry.unpack1("@2v") | (entry.getbyte(4) << 16) | (entry.getbyte(7) << 24)
        base.zero? ? loaded : base
      end

      # Where DOS loaded the program's code: the data segment less the paragraphs the build put
      # between them. A game whose code moves above 1 MB still runs the few routines that call
      # DOS from here.
      def loaded_code_at(core, places) = linear(core, 0) - (places.data_segment << 4)

      # The code segment's descriptor is the second of the table, each eight bytes (the first
      # is never used).
      CODE_DESCRIPTOR_AT = 8

      # The first +count+ pixels of the picture the game draws in, a palette entry each: its own, in a segment
      # past its data, which the card is sent as each retrace begins (IR::Backends::DOS::Runtime, "THE PICTURE").
      # +after_data+ is how many paragraphs past the data segment the picture is: the game's own, or for a
      # game with sprites, a camera or blocks the one shown, made from it (DOS.picture_shown_after_data).
      def picture(core, count, after_data: IR::Backends::DOS::PICTURE_AFTER_DATA)
        data_segment = core.peek(DATA_SEGMENT_AT, 2).unpack1("v")
        core.peek((data_segment + after_data) << 4, count)
      end

      # The place in the first megabyte of offset +offset+ of the program's data segment.
      def linear(core, offset) = (core.peek(DATA_SEGMENT_AT, 2).unpack1("v") << 4) + offset
    end
  end
end
