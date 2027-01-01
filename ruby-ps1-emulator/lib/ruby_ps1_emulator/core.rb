# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module RubyPS1Emulator
  # ONE PLAYSTATION, PLAYED A FRAME AT A TIME with nobody watching: a program (a PS-X EXE) loaded into
  # Beetle PSX (a libretro core, see CoreLibrary), its buttons set from Ruby, and everything a test wants
  # to read back handed over as plain bytes — main RAM, video RAM and the picture shown in it, the
  # graphics chip's display settings, the scratchpad, the processor's registers, the sound chip's
  # registers and memory, and the sound it made — and where the
  # processor's time went, by address, and how long the graphics chip spent drawing, for a profiler.
  #
  #   core = RubyPS1Emulator::Core.new("game.exe")
  #   core.set_buttons(%i[right cross])
  #   core.run_frame
  #   core.ram_read32(0x80010000)
  #   core.destroy
  #
  # A LIBRETRO CORE IS ONE CONSOLE PER LIBRARY: it keeps the whole machine in the library's own
  # globals. So each Core loads a copy of the library of its own (KeptCopy), and two Cores in one
  # process are two consoles that cannot see each other.
  #
  # The core is played through Frontend, this gem's C extension: it opens the copy, answers what the
  # core asks (a quiet log among it: Beetle tells a log what it finds, or the terminal when it has
  # none), and keeps the sound the core hands over until it is asked for here
  # (ext/ruby_ps1_emulator_ext/libretro_frontend.c says why that is C). So a Core can be made and
  # played in any Ractor.
  #
  # NO BIOS FROM SONY, unless one is handed over. The core is told a system folder with no BIOS in it,
  # so it starts OpenBIOS, the free BIOS built into it. Beetle loads a PS-X EXE by letting the BIOS
  # start and then copying the program into RAM and jumping to it, where the BIOS would have started
  # the disc. OpenBIOS never reaches the place Beetle does that from, so the probe patch starts the
  # program at power-on instead, with no BIOS run at all.
  #
  # A BIOS FROM SONY is the player's own, dumped from their console, and is named when the core is made
  # (+bios+). The core finds a BIOS by its file name in the system folder, so a link to the player's
  # file is put there under the name the core asks for (BIOS_NAME): a link and never a copy, gone with
  # the folder. Then the BIOS runs first, sets its kernel up in RAM as it does on a console, and Beetle
  # starts the program from inside it, so the program finds the console as a BIOS leaves it and not as
  # power-on does.
  #
  # THE PICTURE is read from video RAM, at the place and the size the graphics chip is told to show,
  # never from the picture the core hands its front end (which it crops and widens for a television).
  # So a pixel here is exactly the 15 bits the program drew: red in the low five, then green, then blue.
  class Core
    # What one Beetle PSX console holds that Ruby cannot see, in bytes: the core allocates it itself.
    # Measured as the resident memory a process gains for each console it keeps. Told to the collector
    # (Frontend#note_native_memory) so a console nobody destroyed is collected, and its finalizer shuts
    # it, before consoles pile up.
    NATIVE_BYTES = 32 * 1024 * 1024

    # libretro's names for the memory card in the first slot and for main RAM, and the probe patch's
    # own (core/beetle-vblank-probe.patch).
    MEMORY_CARD = 0
    SYSTEM_RAM = 2
    VIDEO_RAM = 0x8001
    GPU_STATE = 0x8002
    SCRATCHPAD = 0x8003
    CPU_REGISTERS = 0x8004
    SPU_REGISTERS = 0x8005
    SOUND_RAM = 0x8006
    PROCESSOR_TIME = 0x8007
    GPU_BUSY = 0x8008
    WATCHED = 0x8009
    WATCHED_WORDS = 0x800A
    ARRIVALS = 0x800B
    SPU_WRITES = 0x800C
    RAISES = 0x800D
    # How many records the probe patch has allocated and not freed, for a test to ask of a closed
    # console.
    RECORDS_HELD = 0x800E
    # One byte, whether a card is in the first slot: nought for in, CARD_OUT, or CARD_JUST_PUT_IN
    # until the program's next command to it.
    CARD_SLOT = 0x800F
    CARD_OUT = "\x01".b.freeze
    CARD_JUST_PUT_IN = "\x02".b.freeze

    MEMORY_CARD_BYTES = 128 * 1024

    # What the core keeps a save folder's card as, beside the program's name: the 128K of the card,
    # as RetroArch keeps it for this core.
    CARD_FILE_EXTENSION = ".srm"

    RAM_SIZE = 0x20_0000
    SCRATCHPAD_SIZE = 0x400
    VRAM_WIDTH = 1024
    VRAM_HEIGHT = 512

    # libretro's joypad: the number it asks about each button by. The PlayStation's pad as the core lays
    # it out: its "B" is cross, its "A" circle, its "Y" square and its "X" triangle.
    BUTTONS = { cross: 0, square: 1, select: 2, start: 3, up: 4, down: 5, left: 6, right: 7,
                circle: 8, triangle: 9, l1: 10, r1: 11, l2: 12, r2: 13 }.freeze

    # The graphics chip's settings in the order the probe patch hands them over.
    GPU_STATE_NAMES = %i[display_mode display_off display_x display_y horizontal_start horizontal_end
                         vertical_start vertical_end clip_left clip_top clip_right clip_bottom offset_x offset_y
                         upscale_shift scanline].freeze

    # The processor's registers in the order the probe patch hands them over.
    REGISTER_NAMES = (%i[zero at v0 v1 a0 a1 a2 a3 t0 t1 t2 t3 t4 t5 t6 t7 s0 s1 s2 s3 s4 s5 s6 s7 t8 t9 k0 k1 gp sp fp ra] +
                      %i[lo hi pc]).freeze

    # The widths the display mode's low two bits choose, and the one bit 6 chooses over them.
    WIDTHS = [256, 320, 512, 640].freeze
    WIDTH_368 = 1 << 6

    # The settings the core asks for, as libretro names them: its own for everything but the second port,
    # which holds a pad unless a Multitap is plugged in (#plug_in_multitap). The core reads that one as it
    # loads a program and makes its ports then, so it cannot be changed while one plays. It is always
    # given: the core keeps what it read last in the library's own memory, and a copy of the library a
    # console with a Multitap gave back (KeptCopy) would otherwise keep the tap for the next.
    MULTITAP_SETTING = "beetle_psx_enable_multitap_port2"
    SETTINGS = Ractor.make_shareable({ MULTITAP_SETTING => "disabled" })
    MULTITAP_SETTINGS = Ractor.make_shareable({ MULTITAP_SETTING => "enabled" })

    # The picture format the core is let draw in: whichever it asks for, since the picture is read
    # from video RAM and never from what the core hands over.
    ANY_PIXEL_FORMAT = nil

    JOYPAD = 1

    # The name Beetle looks for a North American console's BIOS under in its system folder, the region
    # it takes a PS-X EXE to be for. It takes a file of that name whichever console it was dumped from.
    BIOS_NAME = "scph5501.bin"

    attr_reader :frames

    # How many pairs of sound samples the console has made since power-on. The sound chip makes 44100 a
    # second, one every 768 cycles of the processor, so this is a clock: how long the frames played took.
    attr_reader :sound_frames

    # +exe_path+ is the program. +save_dir+ is where the core is told to keep files; a core made without
    # one keeps them in a folder of its own that is gone with it. With one, the core starts with the
    # memory card kept there for the program, and leaves it there when it is destroyed if it changed
    # (CARD_FILE_EXTENSION, #memory_card).
    #
    # +bios+ is the path of a BIOS file to start the console under, the player's own (see "A BIOS FROM
    # SONY" above). Without one the console has OpenBIOS.
    def initialize(exe_path, save_dir: nil, bios: nil)
      raise ArgumentError, "there is no BIOS file at #{bios}" if bios && !File.file?(bios)

      @frames = 0
      @sound_frames = 0
      @audio = []
      @picture_bytes = String.new(encoding: Encoding::BINARY)
      @last_picture_bytes = String.new(encoding: Encoding::BINARY)
      @colors_of_last_picture = nil
      @opened = Opened.new(exe_path: exe_path, save_dir: save_dir, bios: bios)
      power_on(SETTINGS)
    end

    # What a Core was made with, to make it again (#plug_in_multitap).
    Opened = Data.define(:exe_path, :save_dir, :bios)

    # Sony's Multitap (SCPH-1070) in the second port, in place of the pad there: four plugs, each a pad
    # of its own, ports 1 to 4 of #set_buttons, the first port's pad staying port 0. The core makes its
    # ports as it loads the program, so the console is switched on again with the tap in, and only
    # before its first frame. A program reads the tap through the second port's serial line, all four
    # plugs in one exchange (psx-spx, "Controllers and Memory Cards", Multitap).
    def plug_in_multitap
      return self if @multitap
      raise ArgumentError, "a Multitap is plugged in before the first frame, and #{@frames} have run" unless @frames.zero?

      card = memory_card
      slot = memory(CARD_SLOT)
      destroy
      power_on(SETTINGS.merge(MULTITAP_SETTINGS))
      @multitap = true
      self.memory_card = card
      @frontend.memory_write(CARD_SLOT, 0, slot)
      self
    end

    # Whether a Multitap is in the second port (#plug_in_multitap).
    def multitap? = @multitap == true

    # What can be in a port (#plug), as libretro names its devices: Sony's digital pad, its Dual Analog
    # pad (SCPH-1180, which answers as an analog pad, kind 73h, its sticks after its buttons), or nothing
    # (Beetle's RETRO_DEVICE_PS_ANALOG and RETRO_DEVICE_NONE, in its input.h).
    PLUGGED = { pad: JOYPAD, analog: 0x105, nothing: 0 }.freeze

    # +kind+ (PLUGGED) in controller +port+ (0 for the first, 1 to 4 a Multitap's plugs), in place of
    # what was there.
    def plug(port, kind)
      @frontend.set_controller_port_device(port, PLUGGED.fetch(kind))
      self
    end

    # The buttons down on controller +port+ (0 for the first), by name (BUTTONS). Ports 2 to 4 are read
    # only through a Multitap (#plug_in_multitap); without one, nothing asks for them.
    def set_buttons(buttons, port: 0)
      unknown = buttons - BUTTONS.keys
      raise ArgumentError, "a PlayStation pad has no #{unknown.join(', ')} button" unless unknown.empty?

      @frontend.set_buttons(port, buttons.uniq.sum { |button| 1 << BUTTONS.fetch(button) })
    end

    # Plays one frame.
    def run_frame
      @frontend.run
      take_sound(@frontend.drain_audio)
      @frames += 1
      note_program_start if @watching_start
      self
    end

    # WHEN THE PROGRAM BEGAN. A program is copied into RAM before its first instruction runs: by
    # Beetle's loader here, reading it from the expansion port a byte at a time, and on a console by
    # the BIOS from a disc, which takes seconds. A longer program takes longer, so a program cannot
    # count the screen's blanks from power-on, only those since it began, and a test of what it counts
    # asks the emulator when that was.
    #
    # Asked for before the first frame (it counts where the processor's time goes, which costs the
    # emulator a little, so only a core asked for it does): #take_processor_time is started, and each
    # frame until the program begins is taken, the loader's time all counted at 80000000h, outside main
    # RAM. The frame that ends with the processor in the program's own code (#program_running?), which
    # it never leaves, is the frame it began in, and the loader's cycles in that frame are how far into
    # it the program began. A profiler opened on the same core afterwards starts its count with an ask
    # whose answer it does not use, as it always does.
    def watch_program_start!
      raise ArgumentError, "the program's start is watched from power-on, and #{@frames} frames have run" unless @frames.zero?

      take_processor_time
      @watching_start = true
      @frame_cycles = []
    end

    # The frame from power-on the program's first instruction ran in, or nil before it has.
    attr_reader :program_started_on

    # HOW MANY OF THE SCREEN'S BLANKS CAME BEFORE THE PROGRAM BEGAN. Every frame ends as a blank
    # begins (the graphics chip's line is the last shown line then), so a blank ends each frame; and
    # Beetle's first frame is two of the screen's, with a blank between them, one frame's cycles before
    # its end. A blank is before the program when it is at or before the cycle the program began on.
    # Nil until the program has begun and a frame after it has run, which says how long a frame is.
    def blanks_before_program
      return nil unless @program_start_cycle && @frame_cycles.length > @program_started_on

      field = @frame_cycles.last
      ends = @frame_cycles.each_with_index.flat_map do |cycles, i|
        finish = @frame_cycles.first(i + 1).sum
        cycles > field + (field / 2) ? [finish - field, finish] : [finish]
      end
      ends.count { |blank| blank <= @program_start_cycle }
    end

    private def note_program_start
      time = take_processor_time
      @frame_cycles << time.values.sum
      return unless @program_started_on.nil? && program_running?

      @program_started_on = @frames
      @program_start_cycle = @frame_cycles[0...-1].sum + time.fetch(OUTSIDE_MAIN_RAM, 0)
    end

    # Where #take_processor_time counts the time of code outside main RAM: the BIOS's and the loader's.
    OUTSIDE_MAIN_RAM = 0x8000_0000

    # --- the picture ---

    # The graphics chip's display and drawing settings by name (GPU_STATE_NAMES).
    def gpu_state
      values = memory(GPU_STATE).unpack("l<*")
      GPU_STATE_NAMES.zip(values).to_h
    end

    # The size of the picture the chip shows: its width from the display mode, its height 240 lines (or
    # 480 when interlaced, bit 5 with bit 2).
    def width
      mode = gpu_state.fetch(:display_mode)
      mode.anybits?(WIDTH_368) ? 368 : WIDTHS.fetch(mode & 3)
    end

    def height = gpu_state.fetch(:display_mode).allbits?(0x24) ? 480 : 240

    # The picture shown: #width × #height 15-bit colours, row by row, read from video RAM where the chip
    # is told the picture starts. A row that runs past video RAM's right edge goes round to its left,
    # as the chip's own reading does.
    def colors
      state = gpu_state
      colors_at(state.fetch(:display_x), state.fetch(:display_y), width, height)
    end

    # The +width+ × +height+ pixels of video RAM whose top left is (+left+, +top+), row by row, each the
    # 15 bits the chip shows (its top bit, the mask bit, dropped). Only those rows are read, in place: a
    # row that runs past video RAM's right edge goes round to its left, and one past the bottom to the
    # top, as the chip's own reading does.
    #
    # The rows are read into one String the Core keeps, and a picture of the same bytes as the last one
    # asked for is the same list again: most frames of a game change little, and comparing bytes is far
    # quicker than turning them into colours. So the list must not be changed by whoever is given it.
    def colors_at(left, top, width, height)
      left %= VRAM_WIDTH
      before_edge = [width, VRAM_WIDTH - left].min
      @picture_bytes.clear
      height.times do |row|
        line = ((top + row) % VRAM_HEIGHT) * VRAM_WIDTH * 2
        @frontend.memory_read_into(VIDEO_RAM, line + (left * 2), before_edge * 2, @picture_bytes)
        @frontend.memory_read_into(VIDEO_RAM, line, (width - before_edge) * 2, @picture_bytes) if width > before_edge
      end
      return @colors_of_last_picture if @colors_of_last_picture && @picture_bytes == @last_picture_bytes

      @picture_bytes, @last_picture_bytes = @last_picture_bytes, @picture_bytes
      @colors_of_last_picture = @last_picture_bytes.unpack("v*").map! { |color| color & 0x7FFF }.freeze
    end

    # THE CONSOLE'S WHOLE STATE, as Beetle PSX saves it: every chip's memory and registers, in its own
    # format, for #unserialize to put back on a console playing the same program.
    def serialize = @frontend.serialize

    def unserialize(state)
      raise ArgumentError, "Beetle PSX did not take this state. It must be one this core saved." unless @frontend.unserialize(state)

      self
    end

    # --- the memories ---

    # All 2 megabytes of main RAM, from 80000000h.
    def ram = memory(SYSTEM_RAM)

    # Video RAM: 1024 × 512 pixels of 16 bits, row by row, low byte first.
    def vram = memory(VIDEO_RAM)

    # The scratchpad: 1K at 1F800000h.
    def scratchpad = memory(SCRATCHPAD)

    # The processor's registers by name (REGISTER_NAMES): the 32 general ones, LO, HI and the
    # program counter.
    def registers = REGISTER_NAMES.zip(memory(CPU_REGISTERS).unpack("L<*")).to_h

    # --- the sound ---

    # The sound chip's registers as the program last wrote them: 256 halfwords from 1F801C00h, by their
    # distance from there in bytes (a voice's are 10h apart from 0, the chip's own from 180h). What a
    # register reads back on the console is not always what was written (key on and key off read as
    # nought, a voice's envelope as where it has got to), so these are kept as written, which is what a
    # check of the program's writes wants.
    def spu_registers = memory(SPU_REGISTERS).unpack("v*").each_with_index.to_h { |value, i| [i * 2, value] }

    # Sound RAM, all 512K of it, as bytes: the ADPCM blocks the program put there.
    def sound_ram = memory(SOUND_RAM)

    # Every write the processor made to the sound chip's registers since this was last asked, oldest first:
    # [dropped, writes], where a write is [register, value] (the register's distance from 1F801C00h, and the
    # half it was given), and dropped is how many more than a million came and were counted, not kept. +timed+
    # adds the console's clock (#take_arrivals says what it counts) as the write was made, as a third item.
    # Unlike #spu_registers this keeps each write, not the last to each register. The first ask starts the
    # log and answers nothing.
    def take_spu_writes(timed: false)
      bytes = memory(SPU_WRITES)
      return [0, []] if bytes.empty?

      writes = bytes.byteslice(4..).unpack("S<S<Q<" * ((bytes.bytesize - 4) / 12)).each_slice(3).map do |register, value, clock|
        [register, value, *(clock if timed)]
      end
      [bytes.unpack1("L<"), writes]
    end

    # --- where the program has been ---

    # Starts keeping each time the processor is about to run the instruction at one of +places+, for
    # #take_arrivals: an Array of the addresses of instructions (a routine's first, as the program's code laid it
    # out), or a Hash of each address to the main RAM addresses of up to two words (a number the program keeps)
    # to read at the arrival. Addresses add up over calls. Nothing is checked at the other instructions until
    # this is first called, so a run that never watches pays nothing.
    def watch_arrivals(places)
      places = places.to_h { |address| [address, []] } unless places.is_a?(Hash)
      places.each do |address, words|
        raise ArgumentError, "an arrival keeps at most two words, and #{words.size} were named" if words.size > 2

        slot = (address & (RAM_SIZE - 1)) >> 2
        @frontend.memory_write(WATCHED, slot, "\x01".b)
        @frontend.memory_write(WATCHED_WORDS, slot * 8, (words + [0, 0]).first(2).pack("L<2")) unless words.empty?
      end
      take_arrivals
      self
    end

    # Each arrival at a watched address since this was last asked, oldest first: [dropped, arrivals], where an
    # arrival is [address, clock, first_word, second_word] and dropped is how many more than a million came and
    # were counted, not kept. The clock is the processor's own count of cycles (33,868,800 a second), running on
    # across frames from power-on, as the instruction was reached. The words are the two main RAM words named
    # for the address (#watch_arrivals) as they stood then, nought where none was named.
    def take_arrivals
      bytes = memory(ARRIVALS)
      return [0, []] if bytes.empty?

      arrivals = bytes.byteslice(4..).unpack("L<Q<L<L<" * ((bytes.bytesize - 4) / 20)).each_slice(4).to_a
      [bytes.unpack1("L<"), arrivals]
    end

    # One interrupt the console raised: its kind (:blank, the vertical blank's, or :line_timer, the second root
    # counter's), the console's clock as it rose, and the clock of the last tick of the line timer's count at or
    # before it (nought where none has come, or none since a saved state was put back). The clock is the one
    # #take_arrivals says. A raise is the console's own, whether the processor takes the interrupt or not.
    Raise = Data.define(:kind, :clock, :line_tick)

    # Every time the console raised the blank's interrupt or the line timer's since this was last asked, oldest
    # first: [dropped, raises] (Raise), where dropped is how many more than a million came and were counted, not
    # kept. The line timer's raise is stamped at the line boundary the graphics chip steps over, not at the end of
    # the step that found it. The first ask starts the log and answers nothing.
    def take_raises
      bytes = memory(RAISES)
      return [0, []] if bytes.empty?

      kinds = %i[blank line_timer]
      raises = bytes.byteslice(4..).unpack("L<Q<Q<" * ((bytes.bytesize - 4) / 20)).each_slice(3).map do |kind, clock, tick|
        Raise.new(kind: kinds.fetch(kind), clock: clock, line_tick: tick)
      end
      [bytes.unpack1("L<"), raises]
    end

    # The sound made since this was last asked: left and right in turn, each a signed 16-bit sample, at
    # 44100 pairs a second. What is not asked for piles up, so a reader that plays many frames asks
    # after each.
    def take_audio
      samples = @audio
      @audio = []
      samples
    end

    # --- the time ---

    # Where the processor's time went since this was last asked: each address an instruction started
    # at (as 8xxxxxxxh, where a program runs), and the processor's cycles from its fetch to the next
    # instruction's, whatever it stood still for included (a copy that stops it, a wait on the
    # graphics chip). Code outside main RAM, the BIOS's, is all counted at 80000000h, where no
    # program runs. The first ask starts the count and
    # answers nothing.
    def take_processor_time
      bytes = memory(PROCESSOR_TIME)
      bytes.unpack("L<Q<" * (bytes.bytesize / 12)).each_slice(2).to_h
    end

    # HOW LONG THE GRAPHICS CHIP HAS SPENT DRAWING since power-on, in the processor's cycles. The chip
    # draws while the processor goes on, so this is time of its own: a frame whose chip was busy for
    # most of it is a frame the chip, not the processor, made long, once the processor waits for it.
    def gpu_busy_cycles = memory(GPU_BUSY).unpack1("Q<")

    # Main RAM read in place, at +address+ (only its low 21 bits matter, so 80010000h, A0010000h and
    # 00010000h are the same byte), low byte first as the console keeps a number. Each address is
    # taken within the 2 megabytes as the first is, so a read that runs past the end goes on from the
    # start, as the console's mirrors of RAM do.
    def ram_read8(address) = ram_bytes(address, 1).getbyte(0)
    def ram_read16(address) = ram_bytes(address, 2).unpack1("v")
    def ram_read32(address) = ram_bytes(address, 4).unpack1("V")
    def ram_bytes(address, count) = read_around(SYSTEM_RAM, RAM_SIZE, address, count)
    def ram_write32(address, value) = write_around(SYSTEM_RAM, RAM_SIZE, address, [value & 0xFFFF_FFFF].pack("V"))

    # The scratchpad read and written in place, +offset+ bytes from its start (1F800000h), going on
    # from its start past its end as RAM does.
    def scratchpad_bytes(offset, count) = read_around(SCRATCHPAD, SCRATCHPAD_SIZE, offset, count)
    def scratchpad_write32(offset, value) = write_around(SCRATCHPAD, SCRATCHPAD_SIZE, offset, [value & 0xFFFF_FFFF].pack("V"))

    # --- the memory card ---

    # The memory card in the first slot, all 128K of it (MEMORY_CARD_BYTES), as the core keeps it,
    # in it or taken out. The core keeps it in memory and writes no file of it of its own: a
    # frontend that wants it kept reads it here, or gives the core a save folder (#initialize),
    # where this gem keeps it.
    def memory_card = memory(MEMORY_CARD)

    # The memory card in the first slot, written over from its start (for a console that starts from
    # a card a frontend kept). It is what is on the card, not a new card put in: the program is not
    # told, as it is by #put_memory_card_in.
    def memory_card=(bytes)
      size = @frontend.memory_size(MEMORY_CARD)
      @frontend.memory_write(MEMORY_CARD, 0, bytes.byteslice(0, size)) if size.positive?
    end

    # Takes the card out of the first slot: nothing answers there until one is put in.
    def take_memory_card_out
      @frontend.memory_write(CARD_SLOT, 0, CARD_OUT)
      self
    end

    # Puts a card in the first slot, holding +bytes+, all 128K of a card (or what it held before),
    # and tells the program it is a card just put in, as the card's own flag does.
    def put_memory_card_in(bytes = nil)
      if bytes
        refuse_wrong_card_size!(bytes, "the card")
        self.memory_card = bytes
      end
      @frontend.memory_write(CARD_SLOT, 0, CARD_JUST_PUT_IN)
      self
    end

    # Unloads the program, shuts the core and lets go of its library.
    def destroy
      return unless @shutdown

      begin
        write_card_file
      ensure
        ObjectSpace.undefine_finalizer(self)
        @shutdown.call
        @shutdown = nil
      end
    end

    # A CONSOLE NOBODY DESTROYED IS SHUT BY RUBY when it collects the Core, the same way #destroy shuts
    # it. It must not be left as it is. Ruby closes the copy's lock when it collects it, and the copy is
    # handed to the next console made in this process, while the library is still open here with the
    # old program in it, never shut: the next console's start goes on top of it, and the old console's
    # memory is kept for as long as the process runs. So the frontend is closed first and the copy given
    # back after.
    #
    # The finalizer must hold nothing that holds the Core, or the Core is never collected. The
    # frontend's callbacks are C and hold nothing of Ruby's, so holding the frontend is enough.
    class Shutdown
      def initialize(frontend, copy, dir)
        @frontend = frontend
        @copy = copy
        @dir = dir
      end

      # Unloads the program, shuts the core, closes the library and gives the copy back. A finalizer is
      # handed the Core's object id, which is not needed here.
      def call(_object_id = nil)
        return unless @frontend

        @frontend.close
        @copy.give_back
        @frontend = nil
        FileUtils.rm_rf(@dir)
      end
    end

    private

    def memory(id) = @frontend.memory(id)

    # +count+ bytes of memory +id+, which is +size+ bytes (a power of two), from +offset+ taken within
    # it, going on from its start past its end.
    def read_around(id, size, offset, count)
      start = offset & (size - 1)
      before_end = [count, size - start].min
      bytes = @frontend.memory_read(id, start, before_end)
      bytes << @frontend.memory_read(id, 0, count - before_end) if count > before_end
      bytes
    end

    # +bytes+ written over memory +id+ as #read_around reads it.
    def write_around(id, size, offset, bytes)
      start = offset & (size - 1)
      before_end = [bytes.bytesize, size - start].min
      @frontend.memory_write(id, start, bytes.byteslice(0, before_end))
      @frontend.memory_write(id, 0, bytes.byteslice(before_end..)) if bytes.bytesize > before_end
    end

    # The sound the frame just played made, kept until #take_audio asks for it, and counted.
    def take_sound(bytes)
      @sound_frames += bytes.bytesize / 4
      @audio.concat(bytes.unpack("s<*"))
    end

    # A system folder of its own, with the BIOS linked in, the core started in it with +settings+, and
    # the program loaded.
    def power_on(settings)
      @dir = Dir.mktmpdir("ruby-ps1-emulator")
      File.symlink(File.expand_path(@opened.bios), File.join(@dir, BIOS_NAME)) if @opened.bios
      start_frontend(@opened.save_dir || @dir, settings)
      load_program(@opened.exe_path)
      read_card_file
    end

    # A core made with a save folder starts with the card the folder keeps for this program, if any
    # (CARD_FILE_EXTENSION), and leaves the card there when it is destroyed, if the program changed
    # it. One made without keeps the card in memory alone.
    def read_card_file
      return unless @opened.save_dir

      path = File.join(@opened.save_dir, "#{File.basename(@opened.exe_path, '.*')}#{CARD_FILE_EXTENSION}")
      load_card_file(path) if File.file?(path)
      @card_file = path
      @card_at_power_on = memory_card
    end

    # A file that is not a card's size is refused before the core has a card file to write, so the
    # file is left as it is.
    def load_card_file(path)
      bytes = File.binread(path)
      begin
        refuse_wrong_card_size!(bytes, path)
      rescue ArgumentError
        destroy
        raise
      end
      self.memory_card = bytes
    end

    def refuse_wrong_card_size!(bytes, what)
      return if bytes.bytesize == MEMORY_CARD_BYTES

      raise ArgumentError, "a memory card is #{MEMORY_CARD_BYTES} bytes (128K), and #{what} is #{bytes.bytesize}. " \
                           "To fix this, give all of a card's bytes."
    end

    def write_card_file
      return unless @card_file

      card = memory_card
      File.binwrite(@card_file, card) unless card == @card_at_power_on
    end

    # Opens a copy of the core of this Core's own and starts it, with the system folder (where a BIOS
    # is linked), the save folder it is told and the core's +settings+.
    def start_frontend(save_dir, settings)
      copy = KeptCopy.take
      begin
        @frontend = Frontend.new(copy.path, @dir, save_dir, settings, ANY_PIXEL_FORMAT)
      rescue StandardError, LoadError
        copy.give_back
        FileUtils.rm_rf(@dir)
        raise
      end
      @shutdown = Shutdown.new(@frontend, copy, @dir)
      ObjectSpace.define_finalizer(self, @shutdown)
      refuse_unpatched_core!
    end

    def refuse_unpatched_core!
      return if @frontend.memory_size(GPU_STATE).positive? && @frontend.memory_size(CARD_SLOT).positive?

      destroy
      raise LoadError, "#{CoreLibrary.path} is a Beetle PSX core built without this gem's probe patch or with an older one, so it " \
                       "cannot hand over the console's memories. Build it with `rake compile_core` in " \
                       "ruby-ps1-emulator/."
    end

    # Hands the core the program's path and bytes, and plugs a pad into the first port. Where the
    # program's code goes in RAM, and where it starts, are read from its header
    # (DiscProgram::Program). A disc image (+exe_path+ a .cue sheet) is started by the BIOS from the
    # disc, as a console starts one, and its program is the one the disc's SYSTEM.CNF names
    # (DiscProgram).
    def load_program(exe_path)
      bytes = File.binread(exe_path)
      loaded = @frontend.load_game(File.expand_path(exe_path), bytes)
      raise ArgumentError, "Beetle PSX would not load #{exe_path}" unless loaded

      @frontend.note_native_memory(NATIVE_BYTES)

      @program = Core.disc?(exe_path) ? DiscProgram.program_of(exe_path) : DiscProgram::Program.of(bytes)
      @frontend.set_controller_port_device(0, JOYPAD)
    end

    # Whether +path+ is a disc image's cue sheet, which a console starts through its BIOS, rather than a
    # program.
    def self.disc?(path) = File.extname(path).casecmp?(".cue")

    # Whether the processor is inside the program's code now: at one of its addresses, with the
    # program's own first instructions at its entry point. The BIOS runs code of its own from
    # 80030000h before it loads a disc's program (psx-spx, "BIOS Memory Map"), at addresses a long
    # program covers.
    def program_running?
      @program.code.cover?(registers.fetch(:pc)) &&
        @frontend.memory_read(SYSTEM_RAM, @program.entry & (RAM_SIZE - 1), 8) == @program.first_instructions
    end
  end
end
