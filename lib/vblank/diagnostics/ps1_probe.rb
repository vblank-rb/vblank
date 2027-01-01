# frozen_string_literal: true

module VBlank
  module Diagnostics
    # A running PlayStation program, answering what the one reader (Verifier) asks of a running
    # cartridge. The Advance and the Color play in libmgba, whose probe (RubyGBAEmulator::Probe) the
    # reader was written over; this plays a PS-X EXE in Beetle PSX (ruby-ps1-emulator) and takes the
    # same calls, as SNESProbe does for bsnes.
    #
    # What differs underneath stops here. The picture is read from video RAM where the graphics chip is
    # told to show it, at the size it shows, as 15-bit colours, and the reader takes four bytes a pixel
    # with red in the low byte. The reader gives buttons as one number with a bit each, and the core takes the pad's own
    # names (PS1::HeadlessRun::PAD_BUTTONS lists which is which). The sound is Beetle's mix of every
    # voice, taken from the core after each frame.
    class PS1Probe
      # +multitap+ plugs Sony's Multitap into the second port before the first frame
      # (RubyPS1Emulator::Core#plug_in_multitap).
      #
      # A +path+ that is a disc's is played up to its program's start (#play_to_program_start).
      def initialize(path, save_dir: nil, multitap: false)
        @core = Emulator.open_ps1(path, save_dir: save_dir)
        @core.plug_in_multitap if multitap
        @last_audio = []
        @played_to_program_start = RubyPS1Emulator::Core.disc?(path)
        play_to_program_start if @played_to_program_start
      end

      # Frames within which a disc's program starts, if it ever does: a minute of them.
      DISC_START_FRAMES = 3600

      # The picture is the size the graphics chip shows now, which the program sets: 320 × 240 for every
      # screen VBlank's build makes, and whatever another program chose. Before the first frame the chip
      # is still in the mode the BIOS left, 256 wide, so the reader asks again after each step.
      def width = @core.width
      def height = @core.height

      # +keys+ is a button mask (IR::Buttons.mask), the second player's on the second pad. The third and
      # fourth players' go to the next plugs of a Multitap there. Without one (+multitap+), the second port
      # has a plain pad, and the third and fourth players' buttons reach nothing.
      def step(frames, keys: 0)
        held = IR::Buttons::HOLDABLE.select { |name| keys.anybits?(IR::Buttons.mask(name)) }
        IR::Backends::PS1::HeadlessRun.pad_buttons_by_port(held).each_with_index do |buttons, port|
          @core.set_buttons(buttons, port: port)
        end
        @last_audio = Array.new(frames) do
          @core.run_frame
          @core.take_audio.pack("s<*")
        end
      end

      # The picture as four bytes a pixel: red, green, blue and one unused, each five-bit channel
      # widened to eight by repeating its top bits: the picture the chip shows, as the core reads it
      # (RubyPS1Emulator::Core#colors).
      def frame_buffer
        @core.colors.map do |color|
          widened(color & 0x1F) | (widened((color >> 5) & 0x1F) << 8) | (widened((color >> 10) & 0x1F) << 16)
        end.pack("V*")
      end

      # The sound of the last step, a String of samples for each frame of it: 16 bits each, left and
      # right by turns, at 44,100 pairs a second, the sound chip's own rate (psx-spx, "Sound
      # Processing Unit"), as Beetle PSX mixes them.
      def audio_by_frame = @last_audio.dup

      def read8(address) = PS1Memory.read8(@core, address)
      def read16(address) = PS1Memory.read16(@core, address)
      def read32(address) = PS1Memory.read32(@core, address)
      def write32(address, value) = PS1Memory.write32(@core, address, value)

      # The console's whole state, written to the file +path+ in Beetle PSX's own format, and put back
      # from one (Verifier#save_state, #load_state).
      def save_state(path) = File.binwrite(path, @core.serialize)
      def load_state(path) = @core.unserialize(File.binread(path))

      # The pad the build reads has no motor.
      def motor_on? = false

      # Beetle PSX mixes the sound chip's 24 voices into one output and has no setting to leave a voice
      # out, so no voice is heard alone and none is named.
      def channels = []

      def hearing(**)
        raise ArgumentError, "This reader cannot play one voice alone on a PlayStation program. Its emulator mixes " \
                             "all the voices together. To fix this, remove `only:` and `without:`."
      end

      # When the program began (RubyPS1Emulator::Core#watch_program_start!, #blanks_before_program),
      # counted from the first frame stepped here: a disc's program has begun by then, so none of
      # the screen's blanks came before it.
      def watch_program_start!
        @core.watch_program_start! unless @played_to_program_start
      end

      def blanks_before_program = @played_to_program_start ? 0 : @core.blanks_before_program

      # Shut the core, so the next side of a film starts with only its own emulator running.
      def close
        @core.destroy
        @closed = true
      end

      def closed? = @closed == true

      private

      # A console started from a disc runs its BIOS first, which spends seconds reading the disc
      # and shows screens of its own, at another size (psx-spx, "BIOS Memory Map"). A film and a
      # playthrough count frames from the program's start, as they do for a program loaded straight
      # in, so the frames up to the one it starts in are played here, before any is counted
      # (RubyPS1Emulator::Core#program_started_on).
      #
      # The frame it starts in is one of them. A short program loaded straight in starts in the
      # console's first frame, which holds two of the screen's blanks (Core#blanks_before_program),
      # and a disc's starts in a frame that holds one. So each one's first frame counted here ends
      # at the second blank after its start, and the two are the same frame for frame. A longer
      # program takes the emulator frames to load straight in, which are counted, so there its first
      # pass comes some frames later than from a disc.
      def play_to_program_start
        @core.watch_program_start!
        DISC_START_FRAMES.times do
          @core.run_frame
          @core.take_audio
          return if @core.program_started_on
        end
        raise ArgumentError, "The disc's program did not start in #{DISC_START_FRAMES} frames. Make sure that " \
                             "the disc is a PlayStation game's."
      end

      def widened(channel) = (channel << 3) | (channel >> 2)
    end
  end
end
