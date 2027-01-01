# frozen_string_literal: true

module VBlank
  module Diagnostics
    # A RUNNING DOS PROGRAM, answering what the one reader (Verifier) asks of a running cartridge. The
    # Advance and the Color play in libmgba, whose probe (RubyGBAEmulator::Probe) the reader was written
    # over; this plays an EXE in DOSBox (ruby-dos-emulator) and takes the same calls, as PS1Probe does for
    # Beetle PSX.
    #
    # What differs underneath stops here. The picture is the one DOSBox shows, as 24-bit colours, and the
    # reader takes four bytes a pixel with red in the low byte. The reader gives keys as one number with a
    # bit each, and the core takes the keys' own names (Console::DOSHardware::BUTTON_KEYS).
    class DOSProbe
      # THE PROGRAM PLAYS IN A FOLDER OF ITS OWN, as GAME.EXE: a DOS name is eight letters and three, which
      # a reader's file need not be, and the program keeps its save beside itself, as GAME.SAV. With
      # +save_dir+, the save a reader put there for this program (its own name, and .sav) is the one the
      # program starts from, and #save_memory_file is what the program has kept since.
      #
      # +hold+ starts the program held at its start and lets it go at once, as the runtime of a program VBlank
      # builds waits for (Core::START_GATE_AT): its first frame is then its own first. A program that has no
      # gate (one made by hand) is started plain.
      #
      # +built+ is false for a program VBlank did not build. DOS runs a program from the folder it
      # lives in, so that program plays under its own name from its own folder, and finds the files
      # beside it (a DOS extender, its data). The drive is the emulator's copy of that folder, which
      # is made once and put back after each run (RubyDOSEmulator::DriveCache), so the folder on
      # disk never changes and opening it again copies nothing. Such a program keeps its save where
      # it likes, so +save_dir+ and #save_memory_file do not apply to it. It is never held, whatever
      # +hold+ says: it has no start gate to wait for and no word HOLD on its command line, so its first
      # frame is the first the film shows.
      def initialize(path, hold: true, save_dir: nil, built: true)
        hold &&= built
        @folder = nil
        if built
          @folder = Dir.mktmpdir("vblank-dos-probe")
          program = File.join(@folder, "GAME#{File.extname(path).upcase}")
          FileUtils.cp(path, program)
          @program_file = program
          given = save_dir && File.join(save_dir, "#{File.basename(path, '.*')}#{SAVE_EXTENSION}")
          FileUtils.cp(given, File.join(@folder, SAVE_NAME)) if given && File.size?(given)
        end
        @core = Emulator.open_dos(program || path, hold: hold, in_place: built)
        @last_audio = []
        if hold
          @core.run_frame until @core.gate_closed? || @core.frames > GATE_FRAMES
          @core.release_gate
        end
        @core.take_audio # what the start-up sounded is no frame of the film's
      rescue StandardError
        @core&.destroy
        FileUtils.rm_rf(@folder) if @folder
        raise
      end

      # The copy of a built program's file that the drive holds, for a test that changes it as the
      # program runs (test_dos_levels.rb); nil where the program was not built.
      attr_reader :program_file

      SAVE_NAME = "GAME.SAV"
      SAVE_EXTENSION = ".sav"

      # The bytes of the file the program keeps its save memory in, or nil when it has kept none. The
      # program writes it as each pass ends.
      def save_memory_file
        return nil unless @folder

        found = Dir.children(@folder).find { |name| name.casecmp?(SAVE_NAME) }
        found && File.binread(File.join(@folder, found))
      end

      # The picture is the size the card shows now, which the program sets. Before the first
      # picture DOSBox shows nothing, which reads as a black screen of the size a program starts in
      # (mode 13h's), so a film of a program that is not held has a first frame to show. The reader
      # asks again after each step.
      def width = @core.picture&.width || BLANK_WIDTH
      def height = @core.picture&.height || BLANK_HEIGHT

      BLANK_WIDTH = 320
      BLANK_HEIGHT = 200

      # +keys+ is a button mask (IR::Buttons.mask). A key pressed here reaches the program a frame later
      # than a button set on a console's pad does: the emulator hands it to the PC's keyboard after the
      # retrace of the first frame played, and the program reads its keys at the next (ruby-dos-emulator's
      # probe patch says why). So a tape played on DOS acts a frame after the same tape on a console.
      def step(frames, keys: 0)
        held = keys.zero? ? [] : IR::Buttons::EVERY_HOLDABLE.select { |name| keys.anybits?(IR::Buttons.mask(name)) }
        @core.press(held.filter_map { |button| KEYS[button] })
        @last_audio = Array.new(frames) do
          @core.run_frame
          @core.take_audio.flatten.pack("s<*")
        end
      end

      # The picture the card shows, as four bytes a pixel: red, green, blue and one unused. The card is sent
      # a pass's picture as the retrace after it begins, so what it shows is the pass before the one the
      # program's numbers are in.
      def frame_buffer
        picture = @core.picture
        return "\0".b * (BLANK_WIDTH * BLANK_HEIGHT * 4) unless picture

        picture.pixels.map { |pixel| ((pixel >> 16) & 0xFF) | (pixel & 0xFF00) | ((pixel & 0xFF) << 16) }.pack("V*")
      end

      # How many frames the machine has played since it was made, the start-up included.
      def frames_played = @core.frames

      # The samples a second of #audio_by_frame.
      def sample_rate = @core.sample_rate

      # How many frames a second the card draws now, which the video mode sets: about 70 in mode 13h
      # and 60 in the BIOS's text mode (Core#fps).
      def frames_per_second = @core.fps

      # The sound of the last step, a String of samples for each frame of it: 16 bits each, left and
      # right by turns, at SoundRecording's rate for this console. What the core made while that
      # frame ran, taken when it ended, so a frame's samples are its own.
      def audio_by_frame = @last_audio.dup

      # Keeps each time the processor reaches one of +offsets+ in the program's code, for
      # #take_arrival_count. +places+ (DOS::Places) says where the code is (DOSMemory.code_at).
      def watch_code(offsets, places)
        code_at = DOSMemory.code_at(@core, places)
        @core.watch_arrivals(offsets.to_h { |offset| [code_at + offset, []] })
      end

      # How many times a watched place was reached since this was last asked.
      def take_arrival_count
        dropped, arrivals = @core.take_arrivals
        dropped + arrivals.size
      end

      def read8(offset) = DOSMemory.read8(@core, offset)
      def read16(offset) = DOSMemory.read16(@core, offset)
      def read32(offset) = DOSMemory.read32(@core, offset)

      # +count+ bytes of the machine's first megabyte at the linear address +address+ (segment * 16 + offset), for
      # what a program keeps outside its own segments: the flat build's fault mark (Runtime::Flat::FAULT_MARK_AT).
      def peek_linear(address, count) = @core.peek(address, count)

      # Bytes written at a linear address of the emulated PC's memory, for a test that puts its own routine in the way of one
      # of DOS's (test_dos_flat_ticks_in_calls.rb).
      def poke_linear(address, bytes) = @core.poke(address, bytes)

      # The letters on a text screen (mode 3, 80 by 25): what a program that stopped in words has said. The card's memory
      # as DOSBox keeps it (Core#vga_memory) holds the text's characters two bytes apart, the screen's first page from the
      # start.
      def text_screen
        memory = @core.vga_memory
        characters = Array.new(TEXT_COLUMNS * TEXT_ROWS) { |cell| memory.getbyte(cell * TEXT_CELL_STRIDE) }
        characters.each_slice(TEXT_COLUMNS).map { |row| row.pack("C*").rstrip }.join("\n")
      end

      TEXT_COLUMNS = 80
      TEXT_ROWS = 25
      TEXT_CELL_STRIDE = 2

      # A keyboard has no motor.
      def motor_on? = false

      # Shut the core, so the next side of a film starts with only its own emulator running.
      def close
        @core.destroy
        FileUtils.rm_rf(@folder) if @folder
        @closed = true
      end

      def closed? = @closed == true

      KEYS = Console::DOSHardware::BUTTON_KEYS.merge(IR::Buttons::KEYBOARD_NAMES.to_h { |name| [name, name] }).freeze

      # The most frames a program may take to reach its gate.
      GATE_FRAMES = 600
    end
  end
end
