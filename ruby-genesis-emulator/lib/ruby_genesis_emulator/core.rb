# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module RubyGenesisEmulator
  # ONE SEGA GENESIS (MEGA DRIVE), PLAYED A FRAME AT A TIME with nobody watching: a cartridge
  # loaded into Genesis Plus GX (a libretro core, see CoreLibrary), its buttons set from Ruby,
  # and everything a test wants to read back handed over as plain bytes — the picture of the
  # last frame, the work RAM, the video RAM, the colour memory, the vertical scroll memory, the
  # video chip's registers and the 68000's registers.
  #
  #   core = RubyGenesisEmulator::Core.new("game.gen")
  #   core.set_buttons(%i[right a])
  #   core.run_frame
  #   core.wram_read16(0x0100)
  #   core.destroy
  #
  # A LIBRETRO CORE IS ONE CONSOLE PER LIBRARY: it keeps the whole machine in the library's own
  # globals. So each Core loads a copy of the library of its own (KeptCopy), and two Cores in one
  # process are two consoles that cannot see each other. The copy is loaded with its names kept
  # to itself (no RTLD_GLOBAL), or the second copy's code would call into the first's.
  #
  # The core is played through Frontend, this gem's C extension: it opens the copy, answers what
  # the core asks, and keeps the picture and the sound the core hands over until they are asked for
  # here (ext/ruby_genesis_emulator_ext/libretro_frontend.c says why that is C). So a Core can be
  # made and played in any Ractor.
  #
  # ENDIANNESS. The 68000 is big-endian: the high byte of a number is at the lower address. The
  # library keeps work RAM as 16-bit words in the host's own order, so on a little-endian machine
  # every pair of bytes is swapped in the memory it hands over. The reads here put that right, so
  # an address means what it means to the cartridge's code.
  class Core
    # What one Genesis Plus GX console holds that Ruby cannot see, in bytes: the core allocates it itself.
    # Measured as the resident memory a process gains for each console it keeps. Told to the collector
    # (Frontend#note_native_memory) so a console nobody destroyed is collected, and its finalizer shuts
    # it, before consoles pile up.
    NATIVE_BYTES = 12 * 1024 * 1024

    # libretro's names for the memories, and the probe patch's own (core/gpgx-vblank-probe.patch).
    SAVE_RAM = 0
    SYSTEM_RAM = 2
    VIDEO_RAM = 0x8001
    COLOR_RAM = 0x8002
    VERTICAL_SCROLL_RAM = 0x8003
    VDP_REGISTERS = 0x8004
    M68K_REGISTERS = 0x8005
    SPRITE_CACHE = 0x8006
    PSG_REGISTERS = 0x8007
    FM_REGISTERS = 0x8008
    PROCESSOR_TIME = 0x8009
    SOUND_WRITES = 0x800A
    WATCHED_ADDRESSES = 0x800B
    ARRIVALS = 0x800C
    TIMER_OVERFLOWS = 0x800D
    WATCHED_Z80_ADDRESSES = 0x800E
    Z80_ARRIVALS = 0x800F
    Z80_RAM = 0x8010
    DAC_LISTED = 0x8011
    # How many records the probe patch has allocated and not freed, for a test to ask of a closed console.
    RECORDS_HELD = 0x8012
    # How many bytes the Z80's RAM is: 8K, at $0000 to $1FFF as the Z80 sees it and $A00000 as the 68000 does.
    Z80_RAM_BYTES = 0x2000

    # How much each of the PSG's sixteen loudness steps is in the core's numbers, the last being silence,
    # and the bits of its noise setting.
    PSG_LOUDNESS = (Array.new(15) { |step| (2800 * (10**(-step / 10.0))).to_i } + [0]).freeze
    NOISE_SETTING = 7

    # libretro's joypad: the number it asks about each button by, for the buttons of the console's
    # pad as the core lays them out (its own "B" is the Genesis's B, its "A" the Genesis's C, and
    # its "Y" the Genesis's A).
    BUTTONS = { b: 0, a: 1, mode: 2, start: 3, up: 4, down: 5, left: 6, right: 7,
                c: 8, y: 9, x: 10, z: 11 }.freeze

    # The settings the core asks for, as libretro names them: none, so it keeps its own.
    SETTINGS = Ractor.make_shareable({})

    # libretro's picture format of two bytes a pixel, five bits of red, six of green and five of
    # blue: the one the core is let draw in, and the one PIXEL_COLORS reads.
    RGB565 = 2

    JOYPAD = 1
    # The core's "MD Joypad 3 Button" and "MD Joypad 6 Button": RETRO_DEVICE_MDPAD_3B and RETRO_DEVICE_MDPAD_6B,
    # subclasses 0 and 1 of the joypad in the core's libretro/libretro.c.
    MD_PAD_THREE_BUTTONS = 0x101
    MD_PAD_SIX_BUTTONS = 0x201
    # The core's "MD Joypad 3 Button + Teamplayer": Sega's Team Player with a three-button pad in
    # each of its four plugs (RETRO_DEVICE_SUBCLASS of the joypad, in the core's libretro/libretro.c).
    TEAM_PLAYER = 0x601
    # ...and "MD Joypad 6 Button + Teamplayer", a six-button pad in each plug.
    TEAM_PLAYER_OF_SIX_BUTTON_PADS = 0x701

    # The picture of the usual setting: 320 pixels across and 224 lines down. A game that asks the
    # video chip for 256 across (H32) or 240 lines shows a different size, which #width and #height say.
    WIDTH = 320
    HEIGHT = 224

    # The 68000's registers in the order the probe patch hands them over.
    REGISTER_NAMES = (%i[d0 d1 d2 d3 d4 d5 d6 d7 a0 a1 a2 a3 a4 a5 a6 a7] + %i[pc sr]).freeze

    # What each 16 bit pixel of the core's picture is worth in the console's own colours: the
    # core lays a colour out as 5 bits of red, 6 of green and 5 of blue, and the console's three bits
    # of each are in the top of those (a channel at its highest is 29 of 31, as the console's normal
    # brightness is the lower half of the video chip's range). The colour comes back as 9 bits: red
    # in the low three, then green, then blue — the same layout #color_ram reads.
    PIXEL_COLORS = Array.new(0x10000) do |pixel|
      ((pixel >> 13) & 7) | (((pixel >> 8) & 7) << 3) | (((pixel >> 2) & 7) << 6)
    end.freeze

    attr_reader :frames, :width, :height

    # +rom_path+ is the cartridge. +save_dir+ is where the core's save file is kept (#destroy writes it, as a
    # frontend does for this core); a core made without one keeps no save file. +settings+ are core settings
    # by libretro's names, over SETTINGS: "genesis_plus_gx_psg_channel_0_volume" => "0" silences the
    # first square voice. The core reads them as it loads the cartridge, so they hold for its life.
    def initialize(rom_path, save_dir: nil, settings: {})
      @dir = Dir.mktmpdir("ruby-genesis-emulator")
      @frames = 0
      @picture = nil
      @picture_buffer = String.new(encoding: Encoding::BINARY)
      @picture_serial = 0 # counts the pictures that differed from the one before
      @colors_serial = nil
      @colors_as_table = nil
      @colors_as_serial = nil
      @audio = "".b
      @width = WIDTH
      @height = HEIGHT
      @save_path = (File.join(save_dir, "#{File.basename(rom_path, '.*')}.srm") if save_dir)
      start_frontend(save_dir || @dir, SETTINGS.merge(settings))
      @rom_path = rom_path
      load_cartridge(rom_path)
      read_save_file
    end

    # The console switched off and on again with its cartridge in: every chip and processor as at
    # power-on, the frames played and the picture kept.
    def power_cycle
      @frontend.unload_game
      load_cartridge(@rom_path)
      self
    end

    # The buttons down on controller +port+ (0 for the first), by name (BUTTONS). Ports 2 to 4 are
    # read only through a Team Player (#plug_in_team_player); without one, nothing asks for them.
    def set_buttons(buttons, port: 0)
      unknown = buttons - BUTTONS.keys
      raise ArgumentError, "a Genesis controller has no #{unknown.join(', ')} button" unless unknown.empty?

      @frontend.set_buttons(port, buttons.uniq.sum { |button| 1 << BUTTONS.fetch(button) })
    end

    # Sega's Team Player in the second port, in place of the pad there: four plugs, each a
    # three-button pad of its own (ports 1 to 4 of #set_buttons). The core numbers the pads it asks
    # libretro for one after another, so the first port's pad stays port 0 and the tap's plugs come
    # next. A cartridge reads the tap through the port's TH and TR lines (plutiedev, "Sega multitap").
    # +six_buttons+ fills its plugs with six-button pads, which hand over a nibble more each.
    def plug_in_team_player(six_buttons: false)
      @frontend.set_controller_port_device(1, six_buttons ? TEAM_PLAYER_OF_SIX_BUTTON_PADS : TEAM_PLAYER)
      self
    end

    # A pad of three buttons or of six in the port +port+ (0 for the first), in place of the one the core picks
    # for itself, which is a six-button pad when the cartridge's header names one (Genesis Plus GX,
    # core/input_hw/input.c). The cartridge reads a pad's X, Y, Z and Mode only from a six-button one.
    def plug_in_pad(six_buttons:, port: 0)
      @frontend.set_controller_port_device(port, six_buttons ? MD_PAD_SIX_BUTTONS : MD_PAD_THREE_BUTTONS)
      self
    end

    # Plays one frame: up to the moment the console starts its next picture.
    def run_frame
      @frontend.run
      @audio << @frontend.drain_audio
      update_picture
      @frames += 1
      self
    end

    # The last frame's picture as the console's own colours: a 9 bit number for each pixel, #width
    # by #height of them row by row, red in the low three bits, then green, then blue.
    #
    # A picture that has not changed since the last one asked for is the same list again: most
    # frames of a game change little, and the frontend says whether the bytes it handed over differ
    # from the ones it handed over before, which is far quicker than turning them into colours. So the
    # list must not be changed by whoever is given it.
    def colors
      return @colors if @colors && @colors_serial == @picture_serial

      @colors_serial = @picture_serial
      # A lookup Array#values_at makes in C for every pixel, not a Ruby block run for each.
      @colors = PIXEL_COLORS.values_at(*(@picture || video_buffer).unpack("v*")).freeze
    end

    # The last frame's picture with each pixel read through +table+, a list of 65536 entries by the
    # pixel the core drew (the two bytes #video_buffer holds): what a reader wants of each colour, in
    # one step, so it makes one list for a picture where #colors and a second pass over it make two.
    # Like #colors, a picture that has not changed is the same list again for the same +table+, and the
    # list must not be changed by whoever is given it. +table+ must be the same object between asks to
    # get that.
    def colors_as(table)
      return @colors_as if @colors_as && @colors_as_table.equal?(table) && @colors_as_serial == @picture_serial

      @colors_as_table = table
      @colors_as_serial = @picture_serial
      @colors_as = (@picture || video_buffer).unpack("v*").map! { |pixel| table[pixel] }.freeze
    end

    # The last frame's picture as the core drew it: #width × #height pixels, two bytes each, row
    # by row. A copy: the Core keeps one String for every frame's picture and writes the next frame into it.
    def video_buffer = @picture&.dup || ("\0".b * (@width * @height * 2))

    # THE CONSOLE'S WHOLE STATE, as Genesis Plus GX saves it: every chip's memory and registers, in
    # its own format, for #unserialize to put back on a console playing the same cartridge.
    def serialize = @frontend.serialize

    def unserialize(state)
      raise ArgumentError, "Genesis Plus GX did not take this state. It must be one this core saved." unless @frontend.unserialize(state)

      self
    end

    # --- the memories ---

    # All 64K of work RAM, in the order the cartridge's code sees it, at $FF0000 to $FFFFFF.
    def wram = memory(SYSTEM_RAM).unpack("v*").pack("n*")

    # Video RAM, 64K, as the video chip keeps it: the tiles and the maps of them, a word's high
    # byte at the even address.
    def vram = memory(VIDEO_RAM).unpack("v*").pack("n*")

    # The colour memory as the core keeps it: 64 colours, each a number of 9 bits with red in the
    # low three bits, then green, then blue.
    def color_ram = memory(COLOR_RAM).unpack("v*")

    # The same 64 colours as 16-bit words in the layout the console's own code writes them in:
    # 0000 BBB0 GGG0 RRR0.
    def cram = color_ram.map { |color| ((color & 7) << 1) | (((color >> 3) & 7) << 5) | (((color >> 6) & 7) << 9) }.pack("v*")

    # The vertical scroll memory: 40 words, two for each pair of columns of the picture.
    def vsram = memory(VERTICAL_SCROLL_RAM)

    # The video chip's 24 registers, a byte each.
    def vdp_registers = memory(VDP_REGISTERS).bytes.first(24)

    # The sprite table as the video chip keeps its own copy of it (1K, as the chip reads it).
    def sprite_cache = memory(SPRITE_CACHE)

    # The PSG's eight registers as a cartridge wrote them: for each of its three square voices the length of
    # its wave then its loudness (fifteen is silent), then the noise voice's setting and its loudness. The
    # core keeps a loudness as how much that step of two decibels is, so it is turned back into the step.
    def psg_registers
      memory(PSG_REGISTERS).unpack("l<*").each_with_index.map do |value, register|
        next value & NOISE_SETTING if register == 6
        next value if register.even?

        PSG_LOUDNESS.index(PSG_LOUDNESS.min_by { |loudness| (loudness - value).abs })
      end
    end

    # The FM chip's registers as it was last told them, a byte each: 256 for its first three voices
    # and the settings for the whole chip, and 256 for its other three. The chip has no way to read
    # them back, so the probe patch keeps this copy as they are written.
    def fm_registers = memory(FM_REGISTERS)

    # Every sample of sound made since the last call, as signed numbers: left, right, left, right.
    def take_audio
      samples = @audio.unpack("s<*")
      @audio = "".b
      samples
    end

    # WHERE THE PROCESSOR'S TIME WENT since this was last asked: each address an instruction started
    # at, and the core's cycles spent there, seven to a cycle of the 68000, whatever it stood still
    # for included. A line of the picture is 3420 of them. The first ask starts the count and
    # answers nothing.
    def take_processor_time
      bytes = memory(PROCESSOR_TIME)
      bytes.unpack("L<Q<" * (bytes.bytesize / 12)).each_slice(2).to_h
    end

    # Has the DAC's samples (FM register 0x2A) listed by #take_sound_writes too, for a probe that checks a
    # recording sample by sample. A core built from a patch without this raises a LoadError.
    def list_dac_writes
      unless @frontend.memory_size(DAC_LISTED) == 1
        raise LoadError, "This Genesis Plus GX core cannot list the DAC's samples. It was built from an older probe " \
                         "patch. Build it again with `rake compile_core` in ruby-genesis-emulator/."
      end

      @frontend.memory_write(DAC_LISTED, 0, "\x01".b)
      self
    end

    # Every write to the sound chips since this was last asked, oldest first: [dropped, writes], where writes is
    # an Array of [chip, register, value], the chip :psg (its one byte, register 0) or :fm (register 0 to
    # 0x1FF, the second part from 0x100), and dropped is how many more than a million came and were counted, not
    # kept. The DAC's sample (0x2A) and the timers (0x24 to 0x27) are left out: the sound processor writes them
    # every sample of a recording, and they start no note (#list_dac_writes has the DAC's listed). The first ask starts the log and answers nothing.
    # +timed+ adds the console's clock (#take_arrivals says what it counts) as each write was made, as a
    # fourth item.
    def take_sound_writes(timed: false)
      bytes = memory(SOUND_WRITES)
      return [0, []] if bytes.empty?

      dropped = bytes.unpack1("L<")
      writes = bytes.byteslice(4..).unpack("CS<CQ<" * ((bytes.bytesize - 4) / 12)).each_slice(4).map do |chip, register, value, clock|
        [chip.zero? ? :psg : :fm, register, value, *(clock if timed)]
      end
      [dropped, writes]
    end

    # Starts keeping each time the 68000 is about to run the instruction at one of +addresses+ (a routine's
    # first instruction, as the cartridge's code laid it out), for #take_arrivals. Addresses add up over
    # calls. Nothing is checked at the other instructions until this is first called, so a run that never
    # watches pays nothing.
    def watch_arrivals(addresses)
      addresses.each do |address|
        at = (address & 0xFFFFFF) >> 3
        bits = @frontend.memory_read(WATCHED_ADDRESSES, at, 1).getbyte(0)
        @frontend.memory_write(WATCHED_ADDRESSES, at, [bits | (1 << (address & 7))].pack("C"))
      end
      take_arrivals
      self
    end

    # Each arrival at a watched address since this was last asked, oldest first: [dropped, arrivals], where
    # an arrival is [address, clock] and dropped is how many more than a million came and were counted, not
    # kept. The clock is the console's own count, seven to a cycle of the 68000, running on across frames
    # from power-on (a frame is 3420 of them to a line of the picture), as the instruction was reached.
    def take_arrivals
      bytes = memory(ARRIVALS)
      return [0, []] if bytes.empty?

      arrivals = bytes.byteslice(4..).unpack("L<Q<" * ((bytes.bytesize - 4) / 12)).each_slice(2).to_a
      [bytes.unpack1("L<"), arrivals]
    end

    # Starts keeping each time the Z80 is about to run the instruction at one of +addresses+ (a number from 0 to
    # $FFFF, as the Z80 sees its own memory), for #take_z80_arrivals. Like #watch_arrivals, addresses add up over
    # calls and nothing is checked until this is first called.
    def watch_z80_arrivals(addresses)
      addresses.each do |address|
        at = (address & 0xFFFF) >> 3
        bits = @frontend.memory_read(WATCHED_Z80_ADDRESSES, at, 1).getbyte(0)
        @frontend.memory_write(WATCHED_Z80_ADDRESSES, at, [bits | (1 << (address & 7))].pack("C"))
      end
      take_z80_arrivals
      self
    end

    # Each arrival of the Z80 at a watched address since this was last asked, oldest first: [dropped, arrivals],
    # the same as #take_arrivals gives for the 68000, with the address as the Z80 sees it and the clock the same
    # clock (the Z80's count is taken back by a frame at its end as the 68000's is). A record that fills keeps
    # a million and counts the rest in +dropped+, so a caller that reads a nonzero count knows the list is short.
    def take_z80_arrivals
      bytes = memory(Z80_ARRIVALS)
      return [0, []] if bytes.empty?

      arrivals = bytes.byteslice(4..).unpack("L<Q<" * ((bytes.bytesize - 4) / 12)).each_slice(2).to_a
      [bytes.unpack1("L<"), arrivals]
    end

    # Each time one of the FM chip's two timers ran out since this was last asked, oldest first: [dropped,
    # overflows], where an overflow is [timer, clock], the timer :a or :b and the clock the console's count (as
    # #take_arrivals says) at the end of the sample the counter ran out in: the chip counts in samples, one
    # every 1008 of the core's counts, Timer B once in 16 and Timer A once in each. An overflow is logged whether
    # or not the timer's flag is enabled to show it. A record that fills keeps a million and counts the rest in
    # +dropped+. The first ask starts the log and answers nothing.
    def take_timer_overflows
      bytes = memory(TIMER_OVERFLOWS)
      return [0, []] if bytes.empty?

      overflows = bytes.byteslice(4..).unpack("L<Q<" * ((bytes.bytesize - 4) / 12)).each_slice(2).map do |timer, clock|
        [timer.zero? ? :a : :b, clock]
      end
      [bytes.unpack1("L<"), overflows]
    end

    # The Z80's RAM, all 8K of it, as the Z80 sees it from $0000: the program it runs, its stack and what the
    # 68000 hands it. Read while the Z80 runs, it is as the Z80 last left it.
    def z80_ram = memory(Z80_RAM)

    def z80_ram_read8(address) = @frontend.memory_read(Z80_RAM, address, 1).getbyte(0)
    def z80_ram_write8(address, value) = @frontend.memory_write(Z80_RAM, address, [value & 0xFF].pack("C"))

    # The 68000's registers by name (REGISTER_NAMES): the data registers, the address registers,
    # the program counter and the status register.
    def registers = REGISTER_NAMES.zip(memory(M68K_REGISTERS).unpack("L<*")).to_h

    # Work RAM read in place, at +address+ (only its low 16 bits matter, so $FF0100 and $0100 are
    # the same byte), the high byte first as the console keeps a number. Each address is taken within
    # the 64K as the first is, so a read that runs past $FFFFFF goes on from $FF0000.
    def wram_read8(address) = @frontend.memory_read(SYSTEM_RAM, (address & 0xFFFF) ^ 1, 1).getbyte(0)
    def wram_read16(address) = wram_bytes(address, 2).unpack1("n")
    def wram_read32(address) = wram_bytes(address, 4).unpack1("N")
    def wram_bytes(address, count) = Array.new(count) { |i| wram_read8(address + i) }.pack("C*")
    def wram_write8(address, value) = @frontend.memory_write(SYSTEM_RAM, (address & 0xFFFF) ^ 1, [value & 0xFF].pack("C"))
    def wram_write32(address, value) = [value & 0xFFFFFFFF].pack("N").bytes.each_with_index { |byte, i| wram_write8(address + i, byte) }

    # The cartridge's save memory, a byte for each address from $200000 (a cartridge whose RAM is on the
    # odd addresses has its save on the odd bytes), as far as the last byte that is not $FF (what the chip
    # holds where nothing was saved): empty for a cartridge that saved nothing. The core keeps it only in
    # memory and writes no file of it: this class does, as #destroy shuts the core, as RetroArch does for
    # the core, and reads it back as the core starts.
    def save_ram = memory(SAVE_RAM)

    # How big the save file is: the 64K of the cartridge's address space the save memory is in.
    SAVE_FILE_BYTES = 0x10000

    # The bytes of the save file as #destroy would write it now, the bytes past what the core hands over
    # $FF as an erased chip holds them, or nil for a cartridge that holds nothing saved. A reader asks this
    # while the core runs, since the file is written only as it shuts.
    def save_file
      kept = save_ram
      kept.ljust(SAVE_FILE_BYTES, "\xFF".b) unless kept.empty?
    end

    # Unloads the cartridge, shuts the core and lets go of its library.
    def destroy
      return unless @shutdown

      ObjectSpace.undefine_finalizer(self)
      write_save_file
      @shutdown.call
      @shutdown = nil
    end

    # A CONSOLE NOBODY DESTROYED IS SHUT BY RUBY when it collects the Core, the same way #destroy
    # shuts it. It must not be left as it is. Ruby closes the copy's lock when it collects it, and the
    # copy is handed to the next console made in this process, while the library is still open here
    # with the old cartridge in it, never shut: the next console's start goes on top of it. So the
    # frontend is closed first and the copy given back after.
    #
    # The finalizer must hold nothing that holds the Core, or the Core is never collected. The
    # frontend's callbacks are C and hold nothing of Ruby's, so holding the frontend is enough.
    class Shutdown
      def initialize(frontend, copy, dir)
        @frontend = frontend
        @copy = copy
        @dir = dir
      end

      # Unloads the cartridge, shuts the core, closes the library and gives the copy back. A finalizer
      # is handed the Core's object id, which is not needed here.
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

    # The save file, if there is one, put into the cartridge's save memory: as much of it as the core keeps.
    def read_save_file
      return unless @save_path && File.file?(@save_path)

      room = @frontend.memory_size(SAVE_RAM)
      return unless room.positive?

      @frontend.memory_write(SAVE_RAM, 0, File.binread(@save_path).byteslice(0, room))
    end

    # The save memory the run left, written as the file #save_file gives. A cartridge that saved nothing
    # writes none. One started from a file and written back to all $FF is handed over by the core as one
    # with nothing saved, so its file is written all $FF, or the next start would find the save before.
    def write_save_file
      return unless @save_path

      bytes = save_file || ("\xFF".b * SAVE_FILE_BYTES if File.file?(@save_path))
      File.binwrite(@save_path, bytes) if bytes
    end

    # Opens a copy of the core of this Core's own and starts it, keeping the picture to the format
    # PIXEL_COLORS reads.
    def start_frontend(save_dir, settings)
      copy = KeptCopy.take
      begin
        @frontend = Frontend.new(copy.path, @dir, save_dir, settings, RGB565)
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
      return if @frontend.memory_size(VIDEO_RAM) == 0x10000

      destroy
      raise LoadError, "#{CoreLibrary.path} is a Genesis Plus GX core built without this gem's probe patch, so it " \
                       "cannot hand over the console's memories. Build it with `rake compile_core` in " \
                       "ruby-genesis-emulator/."
    end

    # The picture handed over by the frame just played, if there was one. A frame the core drew
    # nothing new for keeps the last.
    def update_picture
      different = @frontend.drain_picture_into(@picture_buffer)
      return if different.nil?

      width = @frontend.picture_width
      height = @frontend.picture_height
      @picture_serial += 1 if different || width != @width || height != @height
      @width = width
      @height = height
      @picture = @picture_buffer
    end

    # Hands the core the cartridge's path and bytes, and plugs a pad into each of the two ports.
    def load_cartridge(rom_path)
      loaded = @frontend.load_game(File.expand_path(rom_path), File.binread(rom_path))
      raise ArgumentError, "Genesis Plus GX would not load #{rom_path}" unless loaded

      @frontend.note_native_memory(NATIVE_BYTES)

      @frontend.set_controller_port_device(0, JOYPAD)
      @frontend.set_controller_port_device(1, JOYPAD)
    end
  end
end
