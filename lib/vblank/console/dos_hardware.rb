# frozen_string_literal: true

module VBlank
  module Console
    # DOS'S HARDWARE, NAMED: where a PC keeps its memory, the ports a program talks to its video card,
    # sound cards and keyboard through, and the numbers it sends. Names and numbers follow Michael
    # Abrash's Graphics Programming Black Book (the VGA), Creative's Sound Blaster programming guide
    # and Yamaha's YM3812 sheet (the AdLib's OPL2), so anyone who has read them recognises each.
    #
    # THE PROCESSOR IS A 486, run in 32-bit protected mode (an 80386 in real mode for the 16-bit
    # variant), and it is little-endian: a number's low byte is at the
    # lower address. An address is a SEGMENT and an OFFSET, each 16 bits, and the byte it names is at
    # segment * 16 + offset. So memory is seen in windows of 64K, and a number a program keeps in one
    # window is reached through the register that holds the window's segment. The 32-bit registers
    # work in real mode too, through the operand-size prefix (66h), which is how a 32-bit number is
    # one operation here.
    #
    #   00000h-9FFFFh  conventional memory, 640K. DOS and the program are here.
    #   A0000h-AFFFFh  the VGA card's memory, 64K, a window onto the card's own
    #   B8000h-BFFFFh  text mode's memory, which no game here uses
    #   F0000h-FFFFFh  the BIOS
    #
    # THE VGA CARD keeps a picture in memory of its own and shows it. In MODE 13H (320 × 200, 256
    # colours) each byte at A000:0000 is one pixel, a number into the card's PALETTE of 256 colours.
    # The palette is set through two ports: write the number of the first colour to 3C8h, then write
    # red, green and blue, six bits each (0 to 63), to 3C9h, once for each colour. MODE X is the same
    # card unchained: the four planes of memory are written one at a time (by the sequencer's map mask,
    # port 3C4h, index 2), which gives 320 × 240 and more than one page of memory. VESA mode 101h
    # (640 × 480, 256 colours) shows more than 64K of picture, so the card's memory is reached in
    # banks, 64K at a time, which the VESA BIOS (INT 10h, AX = 4F05h) switches.
    #
    # A FRAME is one vertical retrace: bit 3 of the card's status port (3DAh) is 1 while the electron
    # beam returns from the bottom of the screen to the top, and a program waits for it to be 0 and
    # then 1 to start a frame on the first line of the retrace. A line is 800 dots of DOT_CLOCK. Mode 13h
    # draws 449 lines a frame, about 70 frames a second. The 640 × 480 mode draws 525, the 480-line
    # timing, about 60. Mode X draws 527: it sets the card's register for the lines of a frame to
    # 525, and the card adds two to what that register holds (LINES_A_FRAME; the values are
    # Runtime::ModeX::CRTC_VALUES).
    module DOSHardware
      # --- memory ---
      CONVENTIONAL_MEMORY = 640 * 1024
      SEGMENT_SIZE = 0x1_0000
      VIDEO_SEGMENT = 0xA000

      # --- buttons ---
      # The buttons a game names, as ruby-dos-emulator names the keys they are (Core::KEYS).
      BUTTON_KEYS = Ractor.make_shareable({ a: :ctrl, b: :alt, start: :enter, select: :shift, l: :z, r: :x,
                                            up: :up, down: :down, left: :left, right: :right })

      # --- video ---
      MODE_13H = 0x13
      MODE_X_COLUMNS = 320
      MODE_X_ROWS = 240
      VESA_MODE_640X480 = 0x101
      DAC_WRITE_INDEX = 0x3C8
      DAC_DATA = 0x3C9
      INPUT_STATUS = 0x3DA
      RETRACE_BIT = 0x08
      SEQUENCER_INDEX = 0x3C4
      SEQUENCER_DATA = 0x3C5
      MAP_MASK = 2
      # The dots and lines of one frame, and the speed the card counts dots at.
      DOT_CLOCK = 25_175_000
      DOTS_A_LINE = 800
      LINES_A_FRAME = { mode_13h: 449, mode_x: 527, vesa_640x480: 525 }.freeze
      # The card keeps six bits of each colour.
      DAC_BITS = 6

      # --- time: the timer chip (the 8253/8254 PIT) ---
      # Its first counter counts down from a number at PIT_CLOCK and interrupts the processor (IRQ 0,
      # interrupt 8) each time it reaches nought. The BIOS sets the number to 65536, about 18 interrupts a
      # second, and counts the time of day by them.
      PIT_CLOCK = 1_193_182
      PIT_COMMAND = 0x43
      PIT_COUNTER_0 = 0x40
      # The command for "counter 0, the number's low byte then its high byte, a square wave".
      PIT_SET_COUNTER_0 = 0x36
      # The same with a rate generator (mode 2) in place of the square wave: the counter counts down
      # once from its number to 1 and starts again, so a reading of it says how long ago the
      # interrupt came. A square wave counts down twice a period, and a reading cannot say which
      # half it is in.
      PIT_RATE_GENERATOR_COUNTER_0 = 0x34
      # Reading what the interrupt controller has raised and not yet delivered: OCW3 asks, and the
      # next read of the controller's port answers.
      PIC_READ_RAISED = 0x0A
      TIMER_VECTOR = 8 * 4

      # --- sound: the AdLib (an OPL2, the YM3812) ---
      ADLIB_REGISTER = 0x388
      ADLIB_DATA = 0x389
      ADLIB_VOICES = 9
      ADLIB_RATE = 49_716

      # --- sound: the Sound Blaster, at the settings every game assumes (BLASTER=A220 I5 D1) ---
      SOUND_BLASTER_BASE = 0x220
      SOUND_BLASTER_IRQ = 5
      SOUND_BLASTER_DMA = 1
      BLASTER_SETTING = "A220 I5 D1"
      # The card's own ports, from its base: the DSP's reset, what it reads, what it is written, and what says
      # whether it is ready (reading it also tells the card the processor has heard its interrupt).
      SOUND_BLASTER_RESET = SOUND_BLASTER_BASE + 0x6
      SOUND_BLASTER_READ = SOUND_BLASTER_BASE + 0xA
      SOUND_BLASTER_WRITE = SOUND_BLASTER_BASE + 0xC
      SOUND_BLASTER_STATUS = SOUND_BLASTER_BASE + 0xE
      # The DSP plays at 1,000,000 / (256 - a time constant) samples a second, the constant a byte. A card of
      # the first kind plays up to 23,000 a second without a high-speed command, and every game is held under that. The
      # card's auto-init command (1Ch) needs a DSP of version 2.00, which the Sound Blaster 2.0 and every card after it
      # has, and which DOSBox plays: the first Sound Blaster has only the single-block command.
      SOUND_BLASTER_RATES = (131..211).map { |constant| 1_000_000 / (256 - constant) }.freeze
      # The interrupt controller's mask for the card's IRQ (the 8259 at 21h), and the DMA controller's ports for
      # channel 1 (its address, count and page registers, mask, mode and flip-flop reset).
      PIC_MASK = 0x21
      DMA_ADDRESS = 0x02
      DMA_COUNT = 0x03
      DMA_PAGE = 0x83
      DMA_MASK = 0x0A
      DMA_MODE = 0x0B
      DMA_CLEAR_FLIPFLOP = 0x0C
      SOUND_BLASTER_VECTOR = (8 + SOUND_BLASTER_IRQ) * 4

      # --- keyboard: the scan codes the keyboard port (60h) says, from IBM's set 1 ---
      KEYBOARD_PORT = 0x60
      KEYBOARD_IRQ = 1
      # Where the processor finds the keyboard interrupt's routine: interrupt 9 (IRQ 1 is the second of the
      # eight that start at 8), whose offset and segment are the two words at four times its number.
      KEYBOARD_VECTOR = 9 * 4
      # The interrupt controller's command port, and the command that tells it an interrupt was served,
      # without which it sends no more.
      INTERRUPT_CONTROLLER = 0x20
      END_OF_INTERRUPT = 0x20
      EXTENDED_KEY = 0xE0
      # Pause sends this, then two more bytes that are no key of their own (they read as Ctrl and Num Lock).
      PAUSE_KEY = 0xE1
      PAUSE_BYTES_AFTER = 2
      # The two Shift keys. A keyboard sends one after EXTENDED_KEY around an arrow while a Shift or Num Lock
      # is on, to undo it for old programs: a "fake shift", which no finger pressed.
      SHIFT_KEYS = [0x2A, 0x36].freeze
      # A key is let go with its scan code plus this.
      RELEASE_BIT = 0x80
      # The buttons a game names, to the keys that are them. The arrows send EXTENDED_KEY first.
      SCAN_CODES = {
        a: 0x1D,      # Ctrl
        b: 0x38,      # Alt
        start: 0x1C,  # Enter
        select: 0x36, # Right Shift
        l: 0x2C,      # Z
        r: 0x2D,      # X
        up: 0x48, down: 0x50, left: 0x4B, right: 0x4D
      }.freeze
      ARROWS = %i[up down left right].freeze
    end
  end
end
