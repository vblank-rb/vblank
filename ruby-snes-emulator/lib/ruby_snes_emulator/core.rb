# frozen_string_literal: true

require "fileutils"
require "rbconfig/sizeof"
require "tmpdir"

module RubySNESEmulator
  # ONE SUPER NINTENDO, PLAYED A FRAME AT A TIME with nobody watching: a cartridge loaded into
  # bsnes (a libretro core, see CoreLibrary), its buttons set from Ruby, and everything a test
  # wants to read back handed over as plain bytes — the picture of the last frame, the work RAM,
  # the video RAM, the colour memory, the sprite table, the processor's registers and the
  # cartridge's battery-backed RAM.
  #
  #   core = RubySNESEmulator::Core.new("game.sfc")
  #   core.set_buttons(%i[right])
  #   core.run_frame
  #   core.wram_read8(0x0100)
  #   core.destroy
  #
  # A LIBRETRO CORE IS ONE CONSOLE PER LIBRARY: it keeps the whole machine in the library's own
  # globals. So each Core loads a copy of the library of its own (KeptCopy), and two Cores in one
  # process are two consoles that cannot see each other. The copy is loaded with its names kept
  # to itself (no RTLD_GLOBAL), or the second copy's code would call into the first's. Closing it
  # lets go of those globals, so a Core made later from the same copy is a console just out of
  # the box.
  #
  # The core is played through Frontend, this gem's C extension: it opens the copy, answers what
  # the core asks, and keeps the picture and the sound the core hands over until they are asked
  # for here (ext/ruby_snes_emulator_ext/libretro_frontend.c says why that is C). So a Core can be
  # made and played in any Ractor.
  class Core
    # libretro's names for the memories, and the probe patch's own (core/bsnes-vblank-probe.patch).
    # What one bsnes console holds that Ruby cannot see, in bytes: it allocates the memory itself, and
    # the whole of it is touched as the console starts. Measured as the resident memory a process gains
    # for each console it keeps (test_core_memory.rb holds the count this makes the collector allow).
    # Told to the collector (Frontend#note_native_memory) so a console nobody destroyed is collected,
    # and its finalizer shuts it, before consoles pile up.
    NATIVE_BYTES = 150 * 1024 * 1024

    SAVE_RAM = 0
    SYSTEM_RAM = 2
    VIDEO_RAM = 3
    CGRAM = 0x8001
    OAM = 0x8002
    REGISTERS = 0x8003
    APU_RAM = 0x8004
    DSP_REGISTERS = 0x8005
    MANIFEST = 0x8006
    PROCESSOR_TIME = 0x8007
    OBSEL = 0x8008
    VOICES_SILENT = 0x8009
    SOUND_WRITES = 0x800A
    PORT_READS = 0x800B
    TIMER_TICKS = 0x800C
    WATCH = 0x800D
    ARRIVALS = 0x800E
    ARRIVAL_WATCH = 0x800F
    TIMER_LOOKS = 0x8010
    RAM_WATCH = 0x8011
    TIMER_STATES = 0x8012

    # The S-DSP's eight voices, numbered as its registers are ($x0 to $xF for voice x).
    VOICES = (0..7)

    # libretro's joypad: the number it asks about each button by.
    BUTTONS = { b: 0, y: 1, select: 2, start: 3, up: 4, down: 5, left: 6, right: 7,
                a: 8, x: 9, l: 10, r: 11 }.freeze

    # The settings the core asks for, as libretro names them. The PPU and the sound DSP are the
    # accurate ones — the fast PPU keeps its memories elsewhere, and the probe reads the accurate
    # one's — and nothing is run ahead.
    SETTINGS = Ractor.make_shareable({ "bsnes_ppu_fast" => "OFF", "bsnes_dsp_fast" => "OFF",
                                       "bsnes_run_ahead_frames" => "OFF", "bsnes_ppu_show_overscan" => "OFF",
                                       "bsnes_cpu_fastmath" => "OFF", "bsnes_hotfixes" => "OFF",
                                       "bsnes_entropy" => "None" })

    # libretro's picture format of four bytes a pixel, the one bsnes is let draw in.
    XRGB8888 = 1

    JOYPAD = 1
    # libretro's joypad with a subclass of bsnes's own: a Super Multitap (RETRO_DEVICE_SUBCLASS of
    # the joypad, in bsnes's target-libretro/libretro.cpp).
    MULTITAP = 0x101

    # The console's picture: 256 pixels across and 224 lines down, the lines a television showed
    # of a game that does not ask for the taller 239.
    WIDTH = 256
    HEIGHT = 224

    # Work RAM's size: banks $7E and $7F.
    WORK_RAM_SIZE = 0x20000

    attr_reader :frames, :drawn_width, :drawn_height

    # +rom_path+ is the cartridge; its battery-backed RAM is kept in a .srm file in +save_dir+,
    # read when the cartridge is loaded and written when the core is destroyed. Without
    # +save_dir+ the file goes in a folder of the core's own that is gone with it.
    def initialize(rom_path, save_dir: nil)
      @dir = Dir.mktmpdir("ruby-snes-emulator")
      @frames = 0
      @picture = nil
      @picture_buffer = String.new(encoding: Encoding::BINARY)
      @picture_changed = false
      @drawn_width = WIDTH * 2
      @drawn_height = HEIGHT * 2
      @audio = []
      start_frontend(save_dir || @dir)
      load_cartridge(rom_path)
    end

    # The buttons down on controller +port+ (0 for the first), by name (BUTTONS). Ports 2 to 4 are
    # read only through a Super Multitap (#plug_in_multitap); without one, nothing asks for them.
    def set_buttons(buttons, port: 0)
      unknown = buttons - BUTTONS.keys
      raise ArgumentError, "a Super Nintendo controller has no #{unknown.join(', ')} button" unless unknown.empty?

      @frontend.set_buttons(port, buttons.sum { |button| 1 << BUTTONS.fetch(button) })
    end

    # A Super Multitap in the second port, in place of the controller there: four plugs, each a
    # controller of its own (ports 1 to 4 of #set_buttons). The console reads two of them at a
    # time, picked by its I/O port's top bit (WRIO, $4201), and a game finds the tap by reading
    # the port while the latch is high (fullsnes, "SNES Controllers Multiplayer 5").
    def plug_in_multitap
      @frontend.set_controller_port_device(1, MULTITAP)
      self
    end

    # Plays one frame: up to the moment the console starts its next picture. A run stopped at a
    # watched address (#watch_at) goes on from there to the frame's end.
    def run_frame
      nil until run_to_watch_or_frame_end == :frame_ended
      self
    end

    # Plays on until the console starts its next picture or the 65816 is about to start an instruction at an
    # address #watch_at names, whichever comes first: :frame_ended, or which address (0 or 1) it reached. At a
    # watch the picture and the frame count stay as they were, the sound made so far is kept for #take_audio,
    # and the next call goes on from the instruction itself. A pass of a program that has an interrupt taken at
    # the address comes back to it, and reaches it again.
    def run_to_watch_or_frame_end
      @frontend.run
      @audio << @frontend.drain_audio
      reached = @frontend.memory_read(WATCH, 8, 1).getbyte(0)
      return reached - 1 if reached.positive?

      update_picture
      @frames += 1
      :frame_ended
    end

    # Makes #run_to_watch_or_frame_end stop where the 65816 is about to start an instruction at one of
    # +addresses+, two at most, each 24 bits: the bank and the address, as the program counter holds them
    # (#registers). None watches nothing, which is how a core starts.
    def watch_at(*addresses)
      raise ArgumentError, "at most two addresses can be watched" if addresses.size > 2

      refuse_core_without_watch!
      @frontend.memory_write(WATCH, 0, (addresses + [0xFFFFFFFF] * (2 - addresses.size)).pack("V2"))
      self
    end

    # A core built from the probe patch before it could stop at an address.
    private def refuse_core_without_watch!
      return if @frontend.memory_size(WATCH) == 9

      raise LoadError, "#{CoreLibrary.path} was built from an older probe patch, which cannot stop at an address. " \
                       "Build it again with `rake compile_core` in ruby-snes-emulator/."
    end

    # The last frame's picture as bsnes drew it: drawn_width × drawn_height pixels, four bytes
    # each — blue, green, red and one unused — row by row. The accurate PPU always draws a frame
    # twice the console's size each way, so that its high-resolution and interlaced modes fit;
    # a game in neither has each of its pixels drawn as a square of four.
    # A copy: the Core keeps one String for every frame's picture and writes the next frame into it.
    def video_buffer = @picture&.dup || ("\0".b * (@drawn_width * @drawn_height * 4))

    # The last frame's picture as the console's own colours, at the console's own size (#width
    # × #height): a 15-bit number for each pixel, red in the low five bits, then green, then blue,
    # as the colour memory keeps them. Of each square of four bsnes drew, the top-left is taken.
    def width = WIDTH
    def height = HEIGHT

    #
    # A picture that has not changed since the last one asked for is the same list again: most
    # frames of a game change little, and the frontend says whether the bytes it handed over differ
    # from the ones it handed over before, which is far quicker than turning them into colours. So
    # the list must not be changed by whoever is given it.
    def colors
      return @colors if @colors && !@picture_changed

      @picture_changed = false
      @colors = Core.picture_colors(@picture || video_buffer, @drawn_width, @drawn_height).freeze
    end

    # +buffer+, a picture bsnes drew at +drawn_width+ × +drawn_height+ (#video_buffer), as the
    # console's own colours at its own size (#colors). Public for the gem's own test, which holds it
    # to the arithmetic pixel by pixel on a picture no cartridge would draw.
    #
    # ONE UNPACK AND ONE LOOKUP, NOT A BLOCK PER PIXEL. A single pattern reads the whole picture:
    # each kept row starts at its own byte (@) and is read as one number per square, the whole
    # square's width at once (a pixel, V, or two side by side, Q, where that costs no object), so
    # the pixels in between are never made into numbers of their own. The square's top-left pixel
    # is that number's low four bytes, all #console_color looks at. A picture has few distinct
    # squares, so a hash works out each the first time it is asked for and answers every other
    # square from memory.
    def self.picture_colors(buffer, drawn_width, drawn_height)
      colors = Hash.new { |known, square| known[square] = console_color(square) }
      colors.values_at(*buffer.unpack(picture_pattern(drawn_width, drawn_height)))
    end

    # The unpack pattern #picture_colors reads a picture of this size with. A row read as one
    # directive and a count is parsed once; a directive per pixel is parsed a pixel at a time,
    # which is most of the work. So a square two pixels wide is one 8-byte number, and only some
    # other width falls back to a pixel and a skip each.
    #
    # The pattern is 224 rows long and depends on nothing but the size, so each Ractor makes it once
    # for a size and keeps it.
    def self.picture_pattern(drawn_width, drawn_height)
      patterns = Ractor.current[:snes_picture_patterns] ||= {}
      patterns[[drawn_width, drawn_height]] ||= picture_pattern_for(drawn_width, drawn_height)
    end

    # Whether eight bytes read as one number are a small Integer, which costs no object. That is so
    # where C's long is 64 bits. Windows keeps it to 32, and there each such number would be a new
    # object for each square of each picture.
    EIGHT_BYTE_NUMBERS_ARE_FREE = RbConfig::SIZEOF.fetch("long") >= 8

    # The pattern itself, made for #picture_pattern to keep.
    def self.picture_pattern_for(drawn_width, drawn_height)
      across = drawn_width / WIDTH
      down = drawn_height / HEIGHT
      row = if across == 1
              "V#{WIDTH}"
            elsif across == 2 && EIGHT_BYTE_NUMBERS_ARE_FREE
              "Q<#{WIDTH}"
            else
              "Vx#{(across - 1) * 4}" * WIDTH
            end
      Array.new(HEIGHT) { |y| "@#{y * down * drawn_width * 4}#{row}" }.join
    end

    # A square as bsnes drew its top-left pixel in the low four bytes (blue, green, red, unused)
    # as a 15-bit colour: the top five bits of each, red lowest.
    def self.console_color(square)
      ((square >> 19) & 0x1F) | (((square >> 11) & 0x1F) << 5) | (((square >> 3) & 0x1F) << 10)
    end

    # The sound of the frames since this was last asked, as signed 16-bit samples, left and right
    # by turns, at 48000 samples a second for each side.
    def take_audio
      samples = @audio.join.unpack("s<*")
      @audio.clear
      samples
    end

    # WHERE THE PROCESSOR'S TIME WENT since this was last asked: each address an instruction started
    # at, as its bank × 0x10000 plus its address, and the master clocks spent there, whatever it
    # stood still for included, so a copy to video memory is charged to the line that started it. A
    # scanline is 1364 of them. The first ask starts the count and answers nothing.
    def take_processor_time
      bytes = memory(PROCESSOR_TIME)
      bytes.unpack("L<Q<" * (bytes.bytesize / 12)).each_slice(2).to_h
    end

    # One write to the sound unit (#take_sound_writes): +to+ is :port, the 65816 writing one of the four
    # APU ports ($2140 to $2143, +address+ 0 to 3); :dsp, the sound unit's program writing an S-DSP
    # register (+address+ 0 to 0x7F; KON is 0x4C, KOFF 0x5C); or :ram, the program writing one of the
    # sound RAM addresses named (#log_ram_writes_at). +dsp_clocks+ is the S-DSP's clocks since the
    # core was switched on, 32 a sample at 32000 samples a second, and +master_clocks+ the 65816's master
    # clocks (a scanline is 1364). A port write's S-DSP clocks are exact, the sound unit being brought up
    # to the 65816 before it; an S-DSP or RAM write's master clocks are as far as the 65816 had run, which
    # the sound unit runs ahead of by up to its slice.
    SoundWrite = Data.define(:to, :address, :value, :dsp_clocks, :master_clocks)
    SOUND_WRITE_TARGETS = %i[port dsp ram].freeze

    # EVERY WRITE TO THE SOUND UNIT since this was last asked, oldest first: [dropped, writes], writes an
    # Array of SoundWrites and dropped how many more than a million came in one take, counted and not
    # kept. The first ask starts the log and answers nothing. Where RAM addresses are logged, a take that
    # dropped any raises: a log with a write missing cannot be read as what the program did.
    def take_sound_writes
      bytes = memory(SOUND_WRITES)
      return [0, []] if bytes.empty?

      dropped = bytes.unpack1("L<")
      raise "#{dropped} writes to the sound unit were not kept: the log is full. Take it more often." if dropped.positive? && @ram_watched

      writes = bytes.byteslice(4..).unpack("CCCCL<Q<" * ((bytes.bytesize - 4) / 16)).each_slice(6).map do |to, address, value, high, dsp, master|
        SoundWrite.new(to: SOUND_WRITE_TARGETS.fetch(to), address: address | (high << 8), value: value, dsp_clocks: dsp, master_clocks: master)
      end
      [dropped, writes]
    end

    # Makes the core log the sound unit program's writes to the sound RAM +addresses+, four at most, in the
    # log of sound writes (#take_sound_writes), in the order of its other writes. None logs nothing, which is
    # how a core starts.
    def log_ram_writes_at(*addresses)
      raise ArgumentError, "at most four addresses can be logged" if addresses.size > 4

      refuse_core_without_ram_watch!
      @ram_watched = !addresses.empty?
      @frontend.memory_write(RAM_WATCH, 0, (addresses + [0xFFFFFFFF] * (4 - addresses.size)).pack("V4"))
      self
    end

    # A core built from the probe patch before it could log RAM writes.
    private def refuse_core_without_ram_watch!
      return if @frontend.memory_size(RAM_WATCH) == 16

      raise LoadError, "#{CoreLibrary.path} was built from an older probe patch, which cannot log the sound unit's " \
                       "writes to its memory. Build it again with `rake compile_core` in ruby-snes-emulator/."
    end

    # One word the 65816 wrote to an APU port as the sound unit's program first saw it (#take_port_reads):
    # +port+ is 0 to 3 ($2140 to $2143, the sound unit's $F4 to $F7). +dsp_clocks+ is the S-DSP's clocks since
    # the core was switched on, which are also the sound unit's own cycles (32 a sample, a sample 1/32000
    # of a second), and +master_clocks+ the 65816's, which bsnes has brought up to the sound unit for the
    # read, so the pair says how long after a write (SoundWrite) the program saw it.
    PortRead = Data.define(:port, :value, :dsp_clocks, :master_clocks)

    # EVERY NEW WORD THE SOUND UNIT'S PROGRAM READ FROM A PORT since this was last asked, oldest first:
    # [dropped, reads], reads an Array of PortReads. A read that finds the value the port gave last time
    # leaves no entry, so a program polling a port in a loop shows one entry for each word it saw (the
    # first read of a port counts), and a word written twice running with the same value is seen once.
    # The first ask starts the log and answers nothing.
    def take_port_reads
      bytes = memory(PORT_READS)
      return [0, []] if bytes.empty?

      dropped = bytes.unpack1("L<")
      reads = bytes.byteslice(4..).unpack("CCxxL<Q<" * ((bytes.bytesize - 4) / 16)).each_slice(4).map do |port, value, dsp, master|
        PortRead.new(port: port, value: value, dsp_clocks: dsp, master_clocks: master)
      end
      [dropped, reads]
    end

    # One time the sound unit's program saw a timer come round (#take_timer_ticks): a read of T0OUT ($FD) that
    # returned +count+, never nought. +timer+ is 0, the only timer logged. +dsp_clocks+ and +master_clocks+ are
    # as for a PortRead. The moment is the program's read, so a program that polls the timer in a loop of a few
    # cycles sees each tick that many cycles after the timer made it, and a wake that starts on this read starts
    # exactly here.
    TimerTick = Data.define(:timer, :count, :dsp_clocks, :master_clocks)

    # EVERY TIME THE SOUND UNIT'S PROGRAM FOUND TIMER 0 HAD COUNTED since this was last asked, oldest first:
    # [dropped, ticks], ticks an Array of TimerTicks. The first ask starts the log and answers nothing.
    def take_timer_ticks
      bytes = memory(TIMER_TICKS)
      return [0, []] if bytes.empty?

      dropped = bytes.unpack1("L<")
      ticks = bytes.byteslice(4..).unpack("CCxxL<Q<" * ((bytes.bytesize - 4) / 16)).each_slice(4).map do |timer, count, dsp, master|
        TimerTick.new(timer: timer, count: count, dsp_clocks: dsp, master_clocks: master)
      end
      [dropped, ticks]
    end

    # What the sound unit's program found in mailbox 0 (port 0) at its first read of it after a tick
    # (#take_timer_looks): +value+, or nil where the next tick came with no read between, the tick's
    # +tick_dsp_clocks+ (the dsp_clocks of its TimerTick) and the 65816's +master_clocks+ at the
    # read.
    TimerLook = Data.define(:value, :tick_dsp_clocks, :master_clocks)

    # THE FIRST READ OF MAILBOX 0 AFTER EACH TICK since this was last asked, oldest first: [dropped,
    # looks], looks an Array of TimerLooks. The log of port reads (#take_port_reads) keeps a read
    # only where the word changed, so a program that looked and found the old word shows here alone.
    # The order of a tick, this read and any other read of a port is the sound unit's own. The first
    # ask starts the log and answers nothing. A tick whose read has not come yet is listed once it
    # has.
    def take_timer_looks
      bytes = memory(TIMER_LOOKS)
      refuse_core_without_timer_looks! if bytes.empty?

      dropped = bytes.unpack1("L<")
      looks = bytes.byteslice(4..).unpack("CCxxL<Q<" * ((bytes.bytesize - 4) / 16)).each_slice(4).map do |looked, value, dsp, master|
        TimerLook.new(value: looked.zero? ? nil : value, tick_dsp_clocks: dsp, master_clocks: master)
      end
      [dropped, looks]
    end

    # A core built from the probe patch before it logged the look after a tick.
    private def refuse_core_without_timer_looks!
      raise LoadError, "#{CoreLibrary.path} was built from an older probe patch, which cannot log what the sound " \
                       "unit reads after a timer tick. Build it again with `rake compile_core` in ruby-snes-emulator/."
    end

    # What the sound unit held when its program found timer 0 had counted (#take_timer_states):
    # +dsp_clocks+ as the TimerTick of that read, +registers+ the S-DSP's 128, and +direct_page+ the
    # first 256 bytes of its memory, where a program keeps its counts.
    TimerState = Data.define(:dsp_clocks, :registers, :direct_page)

    REGISTER_BYTES = 128
    DIRECT_PAGE_BYTES = 256
    STATE_BYTES = 4 + REGISTER_BYTES + DIRECT_PAGE_BYTES

    # WHAT THE SOUND UNIT HELD AT EACH TICK since this was last asked, oldest first: [dropped,
    # states], states an Array of TimerStates. A program that wakes on its timer starts a wake on
    # that read, so the state at one tick is what the wake before left, which a look at the end of a
    # frame misses where the next wake has begun by then. The first ask starts the log and answers
    # nothing.
    def take_timer_states
      bytes = memory(TIMER_STATES)
      refuse_core_without_timer_states! if bytes.empty?

      dropped = bytes.unpack1("L<")
      states = (4...bytes.bytesize).step(STATE_BYTES).map do |at|
        TimerState.new(dsp_clocks: bytes.byteslice(at, 4).unpack1("L<"), registers: bytes.byteslice(at + 4, REGISTER_BYTES),
                       direct_page: bytes.byteslice(at + 4 + REGISTER_BYTES, DIRECT_PAGE_BYTES))
      end
      [dropped, states]
    end

    # A core built from the probe patch before it kept the states.
    private def refuse_core_without_timer_states!
      raise LoadError, "#{CoreLibrary.path} was built from an older probe patch, which cannot keep what the sound " \
                       "unit held at each timer tick. Build it again with `rake compile_core` in ruby-snes-emulator/."
    end

    # Makes the core log each time the 65816 is about to start an instruction at one of +addresses+, sixteen at
    # most, each 24 bits as for #watch_at, without stopping (#take_arrivals). None logs nothing, which is how a
    # core starts. The log starts at the first #take_arrivals.
    def log_arrivals_at(*addresses)
      raise ArgumentError, "at most sixteen addresses can be logged" if addresses.size > 16

      refuse_core_without_arrivals!
      @frontend.memory_write(ARRIVAL_WATCH, 0, (addresses + [0xFFFFFFFF] * (16 - addresses.size)).pack("V16"))
      self
    end

    # A core built from the probe patch before it could log arrivals.
    private def refuse_core_without_arrivals!
      return if @frontend.memory_size(ARRIVAL_WATCH) == 64

      raise LoadError, "#{CoreLibrary.path} was built from an older probe patch, which cannot log arrivals. " \
                       "Build it again with `rake compile_core` in ruby-snes-emulator/."
    end

    # One time the 65816 was about to start an instruction at an address #log_arrivals_at names (#take_arrivals):
    # +which+ is that address's place in the list, 0 to 15. +dsp_clocks+ and +master_clocks+ are as for a PortRead.
    # The sound unit is brought up to the 65816 before the entry is made, as a write to a port does it, so every
    # PortRead the sound unit made before the 65816 got there is in the log of port reads, and +master_clocks+ is
    # on the same axis as theirs.
    Arrival = Data.define(:which, :dsp_clocks, :master_clocks)

    # EVERY ARRIVAL AT AN ADDRESS #log_arrivals_at names since this was last asked, oldest first: [dropped,
    # arrivals], arrivals an Array of Arrivals. The first ask starts the log and answers nothing.
    def take_arrivals
      bytes = memory(ARRIVALS)
      return [0, []] if bytes.empty?

      dropped = bytes.unpack1("L<")
      arrivals = bytes.byteslice(4..).unpack("CxxxL<Q<" * ((bytes.bytesize - 4) / 16)).each_slice(3).map do |which, dsp, master|
        Arrival.new(which: which, dsp_clocks: dsp, master_clocks: master)
      end
      [dropped, arrivals]
    end

    # THE CONSOLE'S WHOLE STATE, as bsnes saves it: every chip's memory and registers, in bsnes's
    # own format, for #unserialize to put back on a console playing the same cartridge.
    def serialize = @frontend.serialize

    def unserialize(state)
      raise ArgumentError, "bsnes did not take this state. It must be one this core saved." unless @frontend.unserialize(state)

      self
    end

    # --- the memories ---

    def wram = memory(SYSTEM_RAM)
    def vram = memory(VIDEO_RAM)
    def cgram = memory(CGRAM)
    def oam = memory(OAM)
    def save_ram = memory(SAVE_RAM)

    # OBSEL ($2101) as the cartridge last wrote it, which the console cannot read back: the two
    # sizes its sprites come in (the top three bits), then where their tiles are in video RAM.
    def obsel = memory(OBSEL).getbyte(0)

    # THE SOUND UNIT, which the console's own processor cannot see: the 64K the SPC700 runs its
    # program from and keeps its recorded sounds in, and the S-DSP's 128 registers, which say what
    # each of its eight voices is playing — the sound as it was told to sound, not as it was mixed.
    def apu_ram = memory(APU_RAM)
    def dsp_registers = memory(DSP_REGISTERS)

    # The voices left out of what is heard, by number (VOICES), from the next sample on. The S-DSP adds
    # each voice's sound into the main mix and the echo mix (fullsnes, "SNES APU DSP Mixer"); the probe
    # patch adds nothing there for a voice left out, and changes nothing else. Its pitch, its sample,
    # its envelope and its OUTX and ENVX go on as on the console, so a voice heard again sounds as if
    # it had never been left out, and the game reading those registers reads the same. Empty hears all
    # eight. It is the listener's choice and not the console's state: a save state does not keep it,
    # and a core switched on hears every voice.
    def silence_voices(voices)
      unknown = voices - VOICES.to_a
      raise ArgumentError, "the S-DSP has no voice #{unknown.join(', ')}; its voices are 0 to 7" unless unknown.empty?

      refuse_core_without_voice_mask!
      @frontend.memory_write(VOICES_SILENT, 0, [voices.uniq.sum { |voice| 1 << voice }].pack("C"))
      self
    end

    # The voices left out of what is heard now (#silence_voices).
    def silent_voices
      refuse_core_without_voice_mask!
      mask = memory(VOICES_SILENT).getbyte(0)
      VOICES.select { |voice| mask.anybits?(1 << voice) }
    end

    # A core built from the probe patch before it could leave a voice out hands over no such byte.
    private def refuse_core_without_voice_mask!
      return if @frontend.memory_size(VOICES_SILENT) == 1

      raise LoadError, "#{CoreLibrary.path} was built from an older probe patch, which cannot leave a voice out. " \
                       "Build it again with `rake compile_core` in ruby-snes-emulator/."
    end

    # HOW BSNES TOOK THE CARTRIDGE: the manifest its heuristics wrote from the cartridge's header (its
    # text: the board, the ROM and RAM and where each is mapped), and the board's name from it, such
    # as "LOROM-RAM" — the ground truth for which hardware the header asks for.
    def manifest = memory(MANIFEST).force_encoding(Encoding::UTF_8)
    def board = manifest[/^\s*board:\s*(\S+)/, 1]

    # The 65816's registers: pc (bank and address, 24 bits), a, x, y, s, d, db, p, and whether
    # it is in emulation mode.
    def registers
      bytes = memory(REGISTERS)
      pc = bytes.getbyte(0) | (bytes.getbyte(1) << 8) | (bytes.getbyte(2) << 16)
      a, x, y, s, d = bytes.byteslice(3, 10).unpack("v5")
      { pc: pc, a: a, x: x, y: y, s: s, d: d, db: bytes.getbyte(13), p: bytes.getbyte(14), e: bytes.getbyte(15) == 1 }
    end

    # Work RAM read and written in place, at +address+ from 0 to 0x1FFFF (bank $7E's first byte
    # is 0, bank $7F's is 0x10000), lowest byte first as the console keeps a number. Each address
    # is taken within the 128K as the first is, so a read that runs past the end of bank $7F goes
    # on from bank $7E's first byte.
    def wram_read8(address) = wram_bytes(address, 1).getbyte(0)
    def wram_read16(address) = wram_bytes(address, 2).unpack1("v")
    def wram_read32(address) = wram_bytes(address, 4).unpack1("V")

    def wram_bytes(address, count)
      start = address & 0x1FFFF
      within = [count, WORK_RAM_SIZE - start].min
      bytes = @frontend.memory_read(SYSTEM_RAM, start, within)
      within == count ? bytes : bytes + wram_bytes(0, count - within)
    end

    def wram_write8(address, value) = @frontend.memory_write(SYSTEM_RAM, address & 0x1FFFF, [value & 0xFF].pack("C"))
    def wram_write32(address, value) = @frontend.memory_write(SYSTEM_RAM, address & 0x1FFFF, [value & 0xFFFFFFFF].pack("V"))

    # +count+ bytes of the cartridge's RAM from +address+, read in place. On a board with a chip
    # (a Super FX) that RAM is the chip's. A read past its end reads what there is.
    def save_ram_bytes(address, count)
      size = @frontend.memory_size(SAVE_RAM)
      return nil if address > size

      @frontend.memory_read(SAVE_RAM, address, [count, size - address].min)
    end

    # The cartridge's battery-backed RAM, written over (for a save that starts with something in it).
    def save_ram=(bytes)
      size = @frontend.memory_size(SAVE_RAM)
      raise ArgumentError, "this cartridge has no battery-backed RAM" if size.zero?

      @frontend.memory_write(SAVE_RAM, 0, bytes.byteslice(0, size))
    end

    # Unloads the cartridge (writing its .srm), shuts the core and lets go of its library.
    def destroy
      return unless @shutdown

      ObjectSpace.undefine_finalizer(self)
      @shutdown.call
      @shutdown = nil
    end

    # A CONSOLE NOBODY DESTROYED IS SHUT BY RUBY when it collects the Core, the same way #destroy
    # shuts it. It must not be left as it is. Ruby closes the copy's lock when it collects it,
    # and the copy is handed to the next console made in this process, while the library is
    # still open here with the old cartridge in it. bsnes takes a cartridge still in the console
    # out as the next one goes in, and writes its RAM to the new cartridge's save file, which the
    # new one then reads: the new console starts from the old one's save. So the frontend is
    # closed first and the copy given back after.
    #
    # The finalizer must hold nothing that holds the Core, or the Core is never collected. The
    # frontend's callbacks are C and hold nothing of Ruby's, so holding the frontend is enough.
    class Shutdown
      def initialize(frontend, copy, dir)
        @frontend = frontend
        @copy = copy
        @dir = dir
      end

      # Takes the cartridge out (writing its .srm), shuts the core, closes the library and gives
      # the copy back. A finalizer is handed the Core's object id, which is not needed here.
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

    # Opens a copy of the core of this Core's own and starts it, keeping the picture to the format
    # #picture_colors reads.
    def start_frontend(save_dir)
      copy = KeptCopy.take
      begin
        @frontend = Frontend.new(copy.path, @dir, save_dir, SETTINGS, XRGB8888)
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
      return if @frontend.memory_size(REGISTERS) == 16

      destroy
      raise LoadError, "#{CoreLibrary.path} is a bsnes core built without this gem's probe patch, so it cannot hand " \
                       "over the console's memories. Build it with `rake compile_core` in ruby-snes-emulator/."
    end

    # The picture handed over by the frame just played, if there was one. A frame the core drew
    # nothing new for keeps the last.
    def update_picture
      different = @frontend.drain_picture_into(@picture_buffer)
      return if different.nil?

      width = @frontend.picture_width
      height = @frontend.picture_height
      @picture_changed = true if different || width != @drawn_width || height != @drawn_height
      @drawn_width = width
      @drawn_height = height
      @picture = @picture_buffer
    end

    # libretro's retro_game_info: the path and the bytes.
    def load_cartridge(rom_path)
      loaded = @frontend.load_game(File.expand_path(rom_path), File.binread(rom_path))
      raise ArgumentError, "bsnes would not load #{rom_path}" unless loaded

      @frontend.note_native_memory(NATIVE_BYTES)
      @frontend.set_controller_port_device(0, JOYPAD)
    end
  end
end
