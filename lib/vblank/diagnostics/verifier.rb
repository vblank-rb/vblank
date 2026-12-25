# frozen_string_literal: true

# Required here and not where they are used, which is the opposite of the usual advice about
# a cost you may not pay. Asking for a file reads the list of places Ruby looks for one, and
# that list is a global — which a worker may not read at all. So a `require` reached while a
# cartridge is being verified stops the run, and these are on that path: a verified ROM goes
# through a temporary file every time.
require "tempfile"
require "tmpdir"
require "fileutils"

module VBlank
  module Diagnostics
    # Loads a ROM in mGBA and reads back actual rendered pixels.
    #
    # This is the definitive answer to "did my ROM actually draw anything?"
    # Instead of squinting at an emulator window, assert exact pixel values.
    #
    # One reader for every console. The picture, memory by address, the variables, the save
    # memory, the sound that came out, playing on, and leaving layers or voices out are read the
    # same way whichever console a cartridge is for, and are read here. What a console keeps its
    # own way — which sprite is whose, how its colours are laid out, how it counts its passes, its
    # mixer of recordings, the processor — a reader is given when it is made, from the module its
    # console's kit names (Console::Kit#reading: AdvanceReading, ColorReading). A reader over one
    # console's cartridge has only the questions that console answers: a Color reader has no
    # `registers`, rather than one that is asked and refuses, and no question is ever answered with
    # another console's layout, which would come back as a number and a wrong one.
    #
    # Requires ruby-gba-emulator to be available (loads RubyGBAEmulator::Core) — the headless
    # libmgba probe, a gem of its own in this repository.
    #
    # @example Verify a pixel
    #   rom = VBlank.build("TEST", console: :gba) do
    #     screen :bitmap
    #     pixel 120, 80, :red
    #     halt
    #   end
    #
    #   v = VBlank::Diagnostics::Verifier.new(rom)
    #   v.pixel(120, 80)        # => { r: 248, g: 0, b: 0 }
    #   v.pixel_gba(120, 80)    # => 0x001F (15-bit GBA color)
    #   v.red?(120, 80)         # => true
    #   v.black?(0, 0)          # => true (no pixel drawn there)
    #
    # @example Check a region
    #   v.all_black?                        # => false (we drew a pixel)
    #   v.region_color?(80, 50, 80, 60, :blue)  # all blue in rect?
    class Verifier
      # How a console's colours are laid out (see #palette): the backgrounds' half first, then the
      # sprites', each +half+ colours long and in groups of +group+, the most one sprite or one
      # square of background draws from. Each console's part of the reader says its own.
      PaletteLayout = Data.define(:half, :group) do
        def halves = { backgrounds: 0, sprites: half }
      end

      # Where a cartridge's save memory ends in the file the emulator keeps it in (see #save_image).
      # A cartridge with a clock has the emulator write the clock's own state after the save
      # memory, +clock_bytes+ of it. The save memory is a whole number of +whole+-byte pieces, so
      # what is over is the clock's, and that alone says whether the cartridge had one. Each
      # console's part of the reader says its own.
      #
      # A cartridge whose save memory is only part of the RAM the emulator keeps, past RAM of a
      # chip's own (a Super FX board's), has it +memory_at+ bytes into the file, +whole+ bytes of
      # it, and nought for every byte before it when the file is written for a run.
      #
      # A cartridge whose save memory is on the odd bytes of its RAM (+odd_bytes+, a Genesis cartridge's) has
      # it in every second byte of the file, and the even bytes between hold $FF, as an erased chip does.
      SaveFileLayout = Data.define(:whole, :clock_bytes, :memory_at, :odd_bytes) do
        def initialize(whole:, clock_bytes:, memory_at: 0, odd_bytes: false) = super

        # The save memory in +file+ (the bytes of the emulator's file), without the clock's bytes.
        #
        # A file no bigger than the save memory is the save memory alone, written on its own (a
        # playthrough's save written with SaveImage#write_sav), and is handed back as it is.
        def memory_in(file)
          return file.bytes.each_slice(2).map(&:last).pack("C*") if odd_bytes

          return file.byteslice(memory_at, whole) if memory_at.positive? && file.bytesize > whole
          return file unless file.bytesize % whole == clock_bytes

          file.byteslice(0, file.bytesize - clock_bytes)
        end

        # The clock's own bytes in +file+, after the save memory, or nil for a file with none.
        def clock_in(file)
          return nil unless clock_bytes.positive? && file.bytesize > whole && file.bytesize % whole == clock_bytes

          file.byteslice(file.bytesize - clock_bytes, clock_bytes)
        end

        # The emulator's file holding +memory+ (the bytes of the save memory), for a run to start
        # from, with the +clock+'s bytes after it where a run before left some (#clock_in).
        def file_of(memory, clock = nil)
          return memory.bytes.flat_map { |byte| [0xFF, byte] }.pack("C*") if odd_bytes

          ("\0".b * memory_at) + memory + (clock || "".b)
        end
      end

      # @param rom [VBlank::Cartridge::ROM, VBlank::Cartridge::GBCROM] a finished cartridge
      # @param frames [Integer] how many frames to run before reading pixels (default: 2)
      # @param keys [Integer, #call, nil] held-button input for each frame — an
      #   active-high bitmask (bit per button, matching Console::Hardware::KEY_*), or a callable given
      #   the frame number returning one. nil means no buttons held.
      # @param vars [Hash{Symbol=>Integer}, nil] variable name → IWRAM address, from the
      #   backend that lowered the ROM (backend.var_addresses) — lets {#var} read a
      #   variable's value back from memory after the run. Left out, it is where the
      #   cartridge's build record put them, so a cartridge built here is read by name as it is.
      # @param count_passes [Boolean] count how many times round the game loop the console
      #   got, readable afterwards as {#passes}. Off by default because it is not free.
      # @param save [IR::SaveImage, nil] what the cartridge's save memory holds when the console
      #   is turned on — the same save memory the interpreter reads and writes, so a save one
      #   backend wrote can be handed to the other. nil is a fresh chip.
      # @param sound [RecordedSound] where the sound of the run is kept. Left out, the reader
      #   holds a minute of play in memory and writes older sound to a scratch file in the
      #   machine's temporary files. Hand one over to say how many frames are held, or where
      #   the file goes: `sound: RecordedSound.new(frames_in_memory: 600, folder: "scratch")`.
      #   Every sound reader answers for the whole run either way.
      # +clock:+ (a Time) gives the cartridge a clock chip reading that moment at power-on and
      # moving on a console frame each frame, the emulator's own and never the computer's (see
      # RubyGBAEmulator::Probe#clock_at); left out, the cartridge has none, as on most emulators.
      # +clock_set: false+ makes it a chip whose battery ran out.
      # +save_dir:+ is the folder the emulator keeps the cartridge's save memory in. Left out, it
      # is the one every reader in this process shares (SAVE_DIR); a Film gives each cartridge
      # it opens a folder of its own, so a cartridge never finds a save another run left.
      def initialize(rom, frames: 2, keys: nil, vars: nil, count_passes: false, save: nil, sound: RecordedSound.new,
                     clock: nil, clock_set: true, save_dir: self.class.save_dir)
        refuse_sound_not_recorded_sound!(sound)
        @rom = rom
        @save_dir = save_dir
        @save = save
        @clock = clock
        @clock_set = clock_set
        @frames = frames
        @keys = keys
        @var_addresses = vars || rom.var_addresses
        @count_passes = count_passes
        # What only this cartridge's console answers, read its own way (see "what each console's
        # cartridge is asked its own way" below).
        kit = Console.for(rom.console)
        @reading = kit.reading
        extend @reading
        @rendered = false
        @played = 0
        @frames_taken_back = 0 # frames stepped and then put back (#try_frame): the emulator's count runs ahead by them
        @pixels = nil
        @sound = sound
        # Fail fast if this console's emulator isn't built. Only its own: a Genesis cartridge has no
        # use for the Advance's emulator, and a game for the Genesis may not have it.
        kit.load_emulator!
        @screen_questions = kit.screen_questions
      end

      # Run on, so a test can watch something happen rather than only see where it ended up.
      #
      # A Verifier plays its +frames:+ the first time anything is read off it. This plays more,
      # carrying on from there, and everything read afterwards is the frame it stopped on —
      # pixels, variables, the sprites the console is drawing. What it is for is the question a
      # fixed-length run cannot put at all: which picture is showing on each frame of a knockback,
      # which colours something is drawn in while it cannot be hit, how many frames a flash lasts,
      # whether a thing vanishes and comes back.
      #
      # It is the same object on purpose rather than a second way into the running cartridge.
      # Everything here reads the console through what the build wrote down — which of its 128
      # places each sprite was given, how far along the build moved each stored pose, where the
      # variables went — and a stepping reader without that record answers the same question
      # differently from this one, for the same frame of the same cartridge. A sprite's position
      # is the one where the two readings look equally plausible: the console's own number is the
      # picture's corner for a sprite facing one way and out by up to a canvas facing the other.
      #
      # +keys+ holds buttons while it runs — a Console::Hardware::KEY_* bitmask, or a callable given the frame
      # number. Left out, it keeps holding whatever the run was built with.
      #
      # @return [self]
      def step(count = 1, keys: nil)
        ensure_rendered!
        play(count, holding: keys)
        self
      end

      # Play one frame holding +keys+ and keep it if the block, run after it, answers true. If it
      # answers false the frame is taken back: the console is put back as it was before the frame
      # (a saved state, #load_state), and what the reader kept of the frame is cut off again, so
      # nothing it answers afterwards shows a frame that never happened: the sound recorded
      # (#audio_samples, #loudest_by_frame), the sound names, the poses read, the sprites kept and
      # the count of frames played (#frames_played). The emulator's own work is not undone: the
      # frame was stepped, and a profile of the work done still counts it.
      #
      # It is how a caller finds out which frame does something (here, which goes past a pass)
      # when the buttons held on that frame depend on the answer.
      #
      # @return [true, false] whether the frame was kept
      def try_frame(keys:)
        ensure_rendered!
        Dir.mktmpdir("try-frame") do |dir|
          path = File.join(dir, "before.state")
          before = FrameMark.new(played: @played, sound: @sound.mark, poses: picked_poses_mark,
                                 sprites: @sprite_frames&.size, names: @sound_names&.mark,
                                 passes: (pass_count_to_save if counts_passes_by_watching?))
          save_state(path)
          step(1, keys: keys)
          return true if yield

          load_state(path)
          take_back_frame(before)
          false
        end
      end

      # How many frames the emulator has stepped this cartridge through since this reader opened
      # it: the work a run cost. A state loaded (#load_state) is not counted, since it played none.
      def frames_played = @played

      # Whether the cartridge's rumble motor is running on the frame just played (`rumble`): never
      # on a cartridge without one.
      def motor_on?
        ensure_rendered!
        @probe.motor_on?
      end

      # The voices a chip's noise generator is playing as this frame ends, on a console that has one
      # on the voices its recordings play on (the Super Nintendo's).
      def noise_voices
        ensure_rendered!
        @probe.noise_voices
      end

      # Get the 8-bit RGB color at a screen coordinate.
      # @return [Hash] { r:, g:, b: } with 0-255 values
      def pixel(x, y)
        held = picture
        validate_coords!(x, y)
        idx = (y * @width + x) * 4
        # mGBA native format is XBGR8 (0xXXBBGGRR) — R in low byte
        { r: held.getbyte(idx), g: held.getbyte(idx + 1), b: held.getbyte(idx + 2) }
      end

      # Get the 15-bit GBA color at a screen coordinate.
      # Quantizes 8-bit channels back to 5-bit for easy comparison
      # with GBA color constants.
      # @return [Integer] 15-bit BGR555 color
      def pixel_gba(x, y)
        c = pixel(x, y)
        (c[:r] >> 3) | ((c[:g] >> 3) << 5) | ((c[:b] >> 3) << 10)
      end

      # Check if a pixel matches a named color (within GBA 5-bit precision).
      # @param x [Integer] screen x
      # @param y [Integer] screen y
      # @param color [Symbol, Integer] color name or 15-bit value
      # @return [Boolean]
      def pixel_is?(x, y, color)
        expected = Graphics::Color.resolve(color)
        pixel_gba(x, y) == expected
      end

      # Convenience color checks
      def black?(x, y) = pixel_is?(x, y, :black)
      def white?(x, y) = pixel_is?(x, y, :white)
      def red?(x, y)   = pixel_is?(x, y, :red)
      def green?(x, y) = pixel_is?(x, y, :green)
      def blue?(x, y)  = pixel_is?(x, y, :blue)

      # The whole rendered frame as 15-bit GBA colors, row-major (index = y*240 + x).
      #
      # {#pixel_gba} answers "what color is this one pixel?"; this answers "what does
      # the whole screen look like?" in one pass, which is what a frame-to-frame
      # comparison needs — asking pixel by pixel would mean 38,400 separate reads.
      # The values line up with the reference interpreter's own framebuffer dump, so
      # the two backends' pictures can be compared directly.
      # @return [Array<Integer>] screen_width * screen_height colors in BGR555
      def frame_gba = @screen_questions.color_list(picture)

      # How many frames a second the cartridge's console draws now, where its emulator says (a PC's
      # card, whose rate the video mode sets), or nil. A film made at that rate (Film.make's
      # +frame_rate:+) lasts as long as the play did.
      def frames_per_second
        ensure_rendered!
        @probe.frames_per_second if @probe.respond_to?(:frames_per_second)
      end

      # How wide and tall the console's picture is, in pixels: the size the emulator draws for
      # the cartridge it was handed, which is 240 by 160 for an Advance cartridge.
      def screen_width
        ensure_rendered!
        @width
      end

      def screen_height
        ensure_rendered!
        @height
      end

      # --- questions about the whole screen ---
      #
      # The emulator answers these, in one pass over the picture (see
      # {Emulator.screen_questions}). Going through the pixels in Ruby is a number made and
      # thrown away for every one of them, which is far more work than running the frame
      # was, so a test that asks something of the whole screen on every frame of a long run
      # was spending nearly all of its time asking. That is the Advance's emulator, for the
      # Advance's and the Color's cartridges; every other console's are asked in Ruby
      # (ScreenQuestions, see Console::Kit#screen_questions), since their games may not have it.
      #
      # They are answered at the precision a console shows, the same fifteen bits
      # {#pixel_gba} reads: five each of red, green and blue. The emulator keeps eight, and
      # what it holds below the five is its own working — it fills a palette colour's low
      # bits in one way, and works a colour the display brightened, darkened or mixed out at
      # eight bits. So it can hold the same five-bit colour as two different numbers, and
      # two pictures that are different bytes can still be one picture here.

      # The whole screen as the console's 15-bit colours in one string: two bytes a pixel,
      # low byte first, a row at a time from the top. It is {#frame_gba} without the list —
      # what to keep a still as, or to hash one, and the same bytes for the same picture, so
      # two of them are compared with `==`. A list of 38,400 numbers costs many times what
      # the string does, so reach for the list to look pixels up in and for this to keep.
      # It is not a {#picture}: {#same_picture_as?} does not take one.
      #
      # @return [String]
      def frame_colors = @screen_questions.colors(picture)

      # The one colour every pixel is, as a 15-bit number, or nil when the screen holds more
      # than one: `only_color == Color.resolve(:white)` is a flash at its brightest.
      #
      # @return [Integer, nil]
      def only_color = @screen_questions.only_color(picture)

      # How bright the screen is: every pixel's red, green and blue added up, each as the
      # level a console shows, 0 to 31. One number that rises and falls with a fade, which
      # is what watching one frame by frame wants.
      #
      # @return [Integer]
      def brightness = @screen_questions.brightness(picture)

      # Whether this reader is showing the same picture as +other+: every pixel the same
      # colour. +other+ is another running cartridge, or a {#picture} kept from earlier.
      #
      # Two cartridges played side by side are asked this after every frame, so it has to
      # cost next to nothing, and it does: two pictures the emulator holds as the same bytes
      # are known to be the same in one comparison of the bytes.
      #
      # It is the colours and nothing else. The same picture built by a different part of
      # the display — a background where the other has a sprite — is the same picture, and
      # so is one the emulator holds as different numbers below the five bits.
      def same_picture_as?(other) = @screen_questions.same?(picture, picture_of(other))

      # HOW this reader's picture differs from +other+'s — another running cartridge, or a
      # {#picture} kept from earlier — or nil when the two are one picture:
      #
      #   { count: 32,                  # how many pixels are a different colour
      #     box: [20, 60, 10, 8],       # the part of the screen they all lie in: x, y, width, height
      #     at: [20, 60],               # the first of them, a row at a time from the top
      #     colors: [0x7C00, 0x7FFF] }  # that pixel's colour here, and its colour there
      #
      # +looked_at+ leaves part of the screen out: a string of one byte for each pixel, a row
      # at a time, nought for a pixel that is not looked at. A pixel left out is not counted,
      # is not in the box and is never the first.
      #
      # @return [Hash, nil]
      def difference_from(other, looked_at: nil)
        @screen_questions.difference(picture, picture_of(other), @width, looked_at)
      end

      # The picture on screen as the emulator holds it — the frame the run stopped on — to
      # keep and compare a later one against: `kept = game.picture`, and some frames on,
      # `game.same_picture_as?(kept)`. Four bytes a pixel: red, green, blue and a byte of
      # nothing. It is the emulator's own numbers and not the colours a console shows;
      # {#frame_colors} is those. It cannot be changed, and each frame played makes a new
      # one, so one that was kept stays as it was.
      #
      # A run told to play no frames has no picture, which is a friendly error rather than a
      # crash on nothing: the console draws when it is run, so there is nothing to read
      # until it has been.
      #
      # @return [String]
      def picture
        ensure_rendered!
        # Kept so that it cannot be changed: it is handed out as `picture`, and the emulator's own
        # reader holds the same string. Read once per step, the first time it is asked for.
        @pixels ||= (shown_picture(@probe.frame_buffer) if @played.positive?)
        @pixels || raise(RuntimeError,
                         "This run has played no frames, so there is no picture to read. " \
                         "Give the Verifier `frames:` of 1 or more, or call `step` first.")
      end

      # Take the backdrop out of the picture, for the rest of the run: every pixel of the colour
      # most of the screen is reads black, in {#picture} and everything read from it. It is for a
      # picture of the sprites alone (`showing(only: :sprites)`), which shows the backdrop wherever
      # no sprite draws: two cartridges can keep that colour differently under a room that hides
      # it, and a comparison of what the sprites draw has no use for it. A sprite pixel of the
      # backdrop's colour reads black with it.
      #
      # @return [self]
      def leave_out_backdrop!
        @backdrop_left_out = true
        @pixels = nil
        self
      end

      private def shown_picture(frame)
        return frame.freeze unless @backdrop_left_out

        @screen_questions.without_commonest_color(frame)
      end

      # The picture on screen written as a PNG at +path+, which is handed back: the frame the run
      # stopped on, in the colours a console shows, for a person to look at. A Film is made of
      # these, one for each frame it shows.
      #
      # @return [String]
      def screenshot(path)
        Graphics::PNG.write(path, width: screen_width, height: screen_height, pixels: frame_gba)
      end

      # The same picture as Film asks for it, with no file: the console's colours and the size.
      def screen_picture = Film::Picture.new(pixels: frame_gba, width: screen_width, height: screen_height)

      # Shut the emulator and remove the cartridge's file now, rather than whenever Ruby collects
      # this reader. Something that opens one cartridge after another (Film plays each side in
      # turn) calls this so only one emulator is running at a time. Nothing can be read after it.
      def close
        @cartridge_file&.close
        nil
      end

      # Put the console back as a saved state left it, the file +path+ an emulator wrote of this
      # same cartridge, and carry on from there: the next frame played is the one after the state
      # was saved. It is how a moment far into a game is reached without playing up to it. The
      # picture read is the last frame played until #step plays one from the state. The state is the
      # emulator's own (libmgba's, bsnes's, Genesis Plus GX's or Beetle PSX's), so one saved by
      # another emulator is not read.
      #
      # @return [self]
      def load_state(path)
        ensure_rendered!
        @probe.load_state(path.to_s)
        self
      end

      # Whether this reader's count of passes lives outside the console's own memory, so that a
      # state saved and loaded (#save_state, #load_state) does not carry it. The Advance's reader
      # counts them by watching the emulator run, and says so when it was asked to count; the other
      # consoles' runtimes keep the count in memory, which a state holds.
      def counts_passes_by_watching? = false

      # The count of passes to keep beside a saved state, for #put_passes_back, or nil for none
      # (a program with no game loop).
      def pass_count_to_save = nil

      # Count on from +count+ passes, the count a saved state was made at, after #load_state.
      def put_passes_back(count) = count

      # Write the console's whole state to the file +path+, for #load_state to put it back: every
      # byte of its memory and where its processor is. It is how a moment that took long to reach is
      # asked several questions, each from the moment itself.
      #
      # @return [self]
      def save_state(path)
        ensure_rendered!
        @probe.save_state(path.to_s)
        self
      end

      # Write a 32-BIT WORD to the bus at +address+ (a multiple of four), in the processor's byte
      # order, into the game while it runs: how a state no drive reaches cheaply is reached. On the
      # Super Nintendo and the Genesis it is the work RAM the reader reads, and on the PlayStation
      # main RAM or the scratchpad.
      #
      # @return [self]
      def write32(address, value)
        ensure_rendered!
        @probe.write32(address, value)
        self
      end

      # Check if the entire screen is black (nothing rendered).
      #
      # This one is asked of what the emulator holds, eight bits a channel, and so it is
      # finer than the rest: a pixel the display has darkened to almost nothing is black to
      # {#black?} and to {#only_color}, and is not black to this. It is left that way so that
      # the frame a fade is called over on does not move for anybody already asking.
      def all_black? = @screen_questions.only_color(picture, 8) == 0

      # Check if every pixel in a rectangle matches a color.
      # @return [Boolean]
      def region_color?(x, y, w, h, color)
        expected = Graphics::Color.resolve(color)
        h.times do |dy|
          w.times do |dx|
            return false unless pixel_gba(x + dx, y + dy) == expected
          end
        end
        true
      end

      # Find the first pixel that doesn't match the expected color in a region.
      # Useful for debugging — tells you exactly where the mismatch is.
      # @return [Hash, nil] { x:, y:, expected:, actual: } or nil if all match
      def region_mismatch(x, y, w, h, color)
        expected = Graphics::Color.resolve(color)
        h.times do |dy|
          w.times do |dx|
            px = x + dx
            py = y + dy
            actual = pixel_gba(px, py)
            if actual != expected
              return { x: px, y: py,
                       expected: format("0x%04X", expected),
                       actual: format("0x%04X", actual),
                       actual_rgb: pixel(px, py) }
            end
          end
        end
        nil
      end

      # --- memory ---
      #
      # Read values back out of the running console, not just the screen. The emulator reads
      # the GBA bus directly, so a hardware test can assert run-time STATE — a variable
      # a program computed, or a hardware register like VCOUNT — the same way it asserts
      # pixels. Reads happen at the final frame boundary (after the frames have run).

      # Read a 32-bit word off the GBA bus at +address+ — an IWRAM variable, or a
      # memory-mapped register. (VCOUNT, the current scanline, is a 16-bit register at
      # 0x04000006; use {#mem16} for it.)
      def mem32(address)
        ensure_rendered!
        @probe.read32(address)
      end

      # Read a 16-bit halfword off the GBA bus at +address+.
      def mem16(address)
        ensure_rendered!
        @probe.read16(address)
      end

      # Read a single byte off the GBA bus at +address+.
      def mem8(address)
        ensure_rendered!
        @probe.read8(address)
      end

      # A Color's switchable half of work memory read in one bank, whichever the console has in view
      # (Probe#read_work_bank): what the runtime keeps in a bank of its own.
      def work_bank_bytes(bank, address, count)
        ensure_rendered!
        @probe.read_work_bank(bank, address, count)
      end

      # The save chip as it is now, as an IR::SaveImage the size the chip is — which is what
      # turning the console off leaves. Hand it to another run's `save:` to turn it on again.
      #
      # The bus shows a 128K flash chip a bank at a time, so the chip is read from the file the
      # emulator keeps it in, which holds all of it. A cartridge with no save chip has nothing
      # in that file, and nil is what it hands back.
      #
      # A cartridge with a clock keeps that clock's own state in the same file, after the save
      # chip, and those bytes are the clock's and not the save chip's, so they are left out of
      # the save memory and kept beside it (IR::SaveImage#clock_state): a run started from this
      # save finds the clock as this one left it, as a cartridge carries its clock from one
      # power-on to the next. How many there are is the console's (SaveFileLayout). A cartridge
      # with a clock and no save chip has only the clock's bytes there, and hands back nil too.
      def save_image
        bytes = save_bytes or return nil
        layout = kit.save_file_of(@rom)
        memory = layout.memory_in(bytes)
        return nil if memory.empty?

        IR::SaveImage.from_sav(memory, from: "The bytes of this cartridge's save memory").keep_clock_state(layout.clock_in(bytes))
      end

      # The save chip as it is now, as the bytes of the file the emulator keeps it in, or nil
      # for a cartridge with no save chip. This is every chip there is, whatever its size;
      # {#save_image} is the same bytes as a chip the framework has a model of.
      #
      # An emulator that writes its file only when the cartridge is taken out (bsnes, and Genesis Plus GX
      # through its gem) hands over
      # those bytes itself (SNESProbe#save_memory_file); libmgba keeps its file written as it goes.
      def save_bytes
        ensure_rendered!
        bytes = if @probe.respond_to?(:save_memory_file) then @probe.save_memory_file
                elsif File.size?(save_path) then File.binread(save_path)
                end
        bytes unless bytes.nil? || bytes.empty?
      end

      # Read a program variable's stored number from IWRAM, by name; #var and #[] give the game's
      # number, a fraction as the fraction (Reference::ReadingBack). Needs where the build put each
      # variable: the cartridge's build record, or `vars: backend.var_addresses`. This is how a
      # test asserts what a program actually computed on real hardware. A name the build does
      # not have is refused, naming the game's own variables (the framework's are left out).
      #
      # It is the number the program counted to, which means a count taken below nothing comes
      # back below nothing. A variable here is a signed whole number by definition (see
      # IR::Int32, the contract every backend keeps), so there is nothing to ask and nothing to
      # guess: the word in memory holds no sign, and reading it out means putting the sign back.
      # Worth saying because handing the word back instead is not obviously wrong — it is four
      # billion where the program says minus one, and a game's own test of it (`count > 0` is
      # false while the count is minus one) then passes while meaning the opposite. It also puts
      # this beside the interpreter's answer for the same variable, which is how anything lining
      # the two backends up compares them at all.
      #
      # {#mem32} is the other half and stays the raw word: an address is whatever is at it, and
      # a hardware register is not a whole number in a program.
      def raw_var(name)
        refuse_unknown_variable_places! unless @var_addresses
        address = @var_addresses[name] || raise(ArgumentError, no_such_message("variable", name, game_variable_names))
        variable_kept_at(name, address)
      end

      # Whether the cartridge keeps a variable +name+, so #var can read it: the build's own record of
      # where each is, the framework's included. A cartridge with no record is refused as #raw_var
      # refuses it, since nothing says what it keeps.
      def var?(name)
        refuse_unknown_variable_places! unless @var_addresses
        @var_addresses.key?(name)
      end

      # Whether the game has started: run the lines it has before its first wait for the screen, so
      # what it keeps holds the numbers it set. Until then the memory a variable is kept in holds
      # whatever it held at power-on, or the nought a runtime clears it to while it sets up, and a
      # read by name would hand that back as the game's number. A Probe asks it to step to the
      # start (Probe#step_until_started).
      #
      # On the Advance one frame played is the answer: its cartridge sets up and reaches the game's
      # own lines within its first frame, so only a game whose own lines before its first wait take
      # longer than a frame is read early. A console whose runtime counts its waits answers from
      # that count (CountedPasses), since its setting up takes several frames.
      def game_started?
        refuse_missing_build_record!("when its game has started")
        ensure_rendered!
        @played.positive?
      end

      private def refuse_unknown_variable_places!
        refuse_missing_build_record!("where its variables are", or_else: "or hand the Verifier where they are: " \
                                                                       "`vars: backend.var_addresses`")
        raise ArgumentError, "This cartridge's build record does not say where its variables are. To read one, " \
                             "hand the Verifier where they are: `vars: backend.var_addresses`."
      end

      # The variables the game named, to offer in place of one it did not. The lowering keeps
      # variables of its own beside them (a list's length, a scratch word), which the program
      # never names, so with the program to hand only the names in it are offered.
      private def game_variable_names
        named = @rom.source_program ? @var_addresses.keys & IR::Reach.variables(@rom.source_program) : @var_addresses.keys
        named.reject { |known| framework_own?(known) }
      end

      # What is kept for +name+ at +address+. A console that keeps some variables narrow says it
      # otherwise (ColorReading).
      private def variable_kept_at(_name, address) = var_at(address)

      # A game's lists and pools, by the names it gave them, in the interpreter's own words: `list`
      # reads everything in a list now, oldest first, and `pool` one field of a pool, an entry for
      # each slot and nil for a free one (Reference::ReadingBack, which is what asks these). Where a
      # list landed is what the build wrote down, so a list the build moved is read where it went.
      # Each console keeps a list its own way (#kept_list_items).
      include IR::Backends::Reference::ReadingBack

      private def list_names
        refuse_missing_build_record!("where its lists are")
        @rom.built.lists.keys
      end

      private def list_items(name)
        place = @rom.built.lists[name] if list_names.include?(name)
        return unless place

        items = kept_list_items(place, moved_slot_place(name))
        unsigned_list?(name) ? items.map { |item| item & 0xFFFF } : items
      end

      # Whether the build keeps list +name+ in two-byte slots read back with no sign, for a build
      # that keeps which (its places' +unsigned_lists+).
      private def unsigned_list?(name)
        built = @rom.built
        built.respond_to?(:unsigned_lists) && built.unsigned_lists.include?(name)
      end

      # Where a pool's layout moved the list +name+'s slots (IR::Backends::PoolLayout::SlotPlace), for a
      # build that keeps where (its places' +slot_places+); nil for a list where it always is.
      private def moved_slot_place(name)
        built = @rom.built
        built.slot_places[name] if built.respond_to?(:slot_places)
      end

      private def variables_now = list_of_variables.to_h { |name| [name, raw_var(name)] }

      private def read_program = @rom.source_program

      # A cartridge with no program beside it has no build record, and says so in those words.
      private def refuse_no_program!(what)
        refuse_missing_build_record!(what)
        super # a build record with no program in it, which nothing VBlank builds makes
      end

      private def list_of_variables
        refuse_missing_build_record!("where its variables are") unless @var_addresses
        @var_addresses.keys
      end

      private def little_slot(address, bytes)
        raw = (0...bytes).sum { |i| mem8(address + i) << (8 * i) }
        raw >= 1 << ((bytes * 8) - 1) ? raw - (1 << (bytes * 8)) : raw
      end

      # The variable at an address, with its sign put back — the rule above, kept in one place so
      # that anything reading a variable the program never named (the framework keeps a few of its
      # own) reads it the same way a game's own variable is read.
      def var_at(address) = IR::Int32.wrap(mem32(address))

      # The colours the console is drawing from — the backgrounds' first and then the sprites',
      # each a 15-bit colour: 512 on an Advance, in groups of sixteen, and 64 on a Color, in
      # groups of four (see PaletteLayout).
      #
      # A game fades, tints, or recolours a character by changing these rather than by redrawing
      # anything, so "did the fade happen" or "is he wearing the hurt colours" asked of the
      # picture is a question about these numbers put the long way round, and one that whatever
      # else is on screen can confuse.
      #
      # Name the half and the group to get a usable answer. An Advance sprite's row (see
      # {#sprites}) says which group it draws from and nothing about where that group sits, so
      # `palette(:sprites, row.palette)` is the sixteen colours that row is wearing. Half on its
      # own (`palette(:sprites)`) is that half; nothing at all is the whole table.
      #
      # @param half [Symbol, nil] +:sprites+ or +:backgrounds+; nil for the whole table
      # @param group [Integer, nil] which group within that half
      # @return [Array<Integer>]
      def palette(half = nil, group = nil)
        ensure_rendered!
        whole = @probe.palette
        return whole if half.nil?

        layout = @reading::PALETTE
        from = layout.halves.fetch(half) do
          raise ArgumentError, "There is no #{half.inspect} half of the colour table. " \
                               "The halves are: #{layout.halves.keys.map(&:inspect).join(', ')}."
        end
        return whole[from, layout.half] if group.nil?

        groups = layout.half / layout.group
        unless group.is_a?(Integer) && group.between?(0, groups - 1)
          raise ArgumentError, "Each half of the colour table has #{groups} groups of #{layout.group}, " \
                               "numbered 0 to #{groups - 1}. #{group.inspect} is not one of them."
        end
        whole[from + (group * layout.group), layout.group]
      end

      # The console's own tables, as the bytes it keeps them in, on the frame the run stopped on.
      # Nothing here needs a build record, so they are what a port reads off its original cartridge
      # and decodes the way the original's code reads them: the tiles and maps a game wrote, the
      # colours, where each sprite is, and what the sound chip was last told.
      #
      #                     video_ram       color_ram   sprite_table   sound_registers
      #   Advance           96K             1K          1K             0x04000060..0x040000A7, 72
      #   Color             16K, 2 banks    128         160            0xFF10..0xFF3F, 48
      #   Super Nintendo    64K             512         544            the DSP's 128
      #   Genesis           64K             128         640 or 512     the FM chip's 512
      #
      # Each is in the console's own byte order: low byte first, but on the Genesis, whose 68000
      # keeps the high byte first. The Genesis's sprite table is the part of its video memory the
      # video chip's register 5 points at, 80 entries of eight bytes on a screen 320 wide and 64 on
      # one 256 wide; its square voices' registers, scroll memory and video registers are GenesisReading's.
      # The Super Nintendo's sprite table is bsnes's: four bytes for each of 128 sprites, then 32
      # bytes holding each one's top bit of across and its size. Its sound unit keeps a memory of its
      # own as well, which #sound_ram reads.
      #
      # @return [String]
      def video_ram = probe_table(:video_ram) { @probe.video_ram }
      def color_ram = probe_table(:color_ram) { @probe.color_ram }
      def sprite_table = probe_table(:sprite_table) { @probe.sprite_table }
      def sound_registers = probe_table(:sound_registers) { @probe.sound_registers }

      # What the sound chip holds in its own memory, on the frame the run stopped on: on the Super
      # Nintendo, the sound chip's 64K, where its program, its table of recordings and the recordings
      # are kept. The table starts at the page the DSP's DIR register (0x5D of #sound_registers) names,
      # four bytes an entry, where a recording starts and then where it loops back to, both low byte
      # first; a voice plays the entry its SRCN register numbers. So a port reads where each recording
      # is and holds its bytes and its loop to its original's:
      #
      #   table = sound_registers.getbyte(0x5D) << 8
      #   start, loop_point = sound_ram.byteslice(table + (source * 4), 4).unpack("vv")
      #
      # The Advance and the Color keep their sound in registers alone. The Genesis's sound processor
      # and the PlayStation's sound chip have memories of their own, which their emulators do not hand
      # over yet. So every reader but the Super Nintendo's refuses it.
      #
      # @return [String]
      def sound_ram
        ensure_rendered!
        refuse_missing_sound_ram_reader! unless @probe.respond_to?(:sound_ram)
        @probe.sound_ram
      end

      private def refuse_missing_sound_ram_reader!
        instead = if @probe.respond_to?(:sound_registers)
                    "Read the sound chip's registers (`sound_registers`) instead."
                  else
                    "Read its memory by address (`mem8`, `mem16`, `mem32`) instead."
                  end
        raise ArgumentError, "This reader cannot read the sound chip's own memory on a #{kit.title} cartridge yet. " \
                             "It reads that memory only on a Super Nintendo cartridge. #{instead}"
      end

      # One write a cartridge made to its sound chip: the register's address, and the value written, as
      # wide as the console writes it (a byte on the Color, sixteen bits on the Advance).
      # +chip+ is :fm or :psg on the Genesis, which has two, and nil elsewhere. On the Super Nintendo it is
      # :dsp, the sound unit's program writing an S-DSP register (+address+ 0 to 0x7F: KON is 0x4C, KOFF
      # 0x5C), or :port, the game writing one of the four ports to the sound unit (+address+ 0x2140 to
      # 0x2143), which is how a game asks its sound driver for something.
      #
      # When it landed, where the console says (the Super Nintendo; nil elsewhere): +sample+, the sound
      # unit's sample it landed in, from when the emulator was switched on, 32000 a second, as a Rational
      # whose fraction is how far through that sample; and +clock+, the game processor's master clocks
      # from then, 1364 a scanline. A port write's +sample+ is exact; a sound register write's +clock+ is
      # as far as the game processor had got, which the sound unit runs a little ahead of.
      SoundWrite = Data.define(:address, :value, :chip, :sample, :clock) do
        def initialize(address:, value:, chip: nil, sample: nil, clock: nil) = super
      end

      # Every write a cartridge makes to its sound chip, from now on, so a test can see each note it
      # starts. #sound_registers says what the registers hold after a step, and that cannot say when a
      # note started: a voice starts when the top bit of its last register is written, and that bit
      # reads back the same whether or not one did, and a register written twice in a frame shows only
      # the second value. Gives back what the registers hold now, by address; after each #step,
      # #sound_writes is what that step wrote.
      #
      # A write that leaves a register holding what it held is not listed: the emulator's watch sees
      # only a change. A start bit is listed even so, as it reads back as 1.
      #
      # The Advance and the Color, which play in mGBA, the Genesis and the Super Nintendo list them; another
      # console's reader cannot yet, and says so. Watching costs the emulator some speed (RubyGBAEmulator::Probe#watch). The Genesis lists
      # every write, a value written twice included, except the DAC's samples and the timers.
      #
      # @return [Hash{Integer => Integer}]
      def watch_sound
        ensure_rendered! # opens the emulator, which is what is asked whether it can watch
        refuse_unlisted_sound_writes!
        sound_register_addresses.each { |address| @probe.watch(address) }
        @sound_writes_seen = @probe.changes.size
        @sound_writes = []
        sound_register_addresses.to_h { |address| [address, @probe.read8(address)] }
      end

      # The writes the last #step made to the sound chip, oldest first, as SoundWrites. Empty until
      # #watch_sound.
      #
      # @return [Array<SoundWrite>]
      def sound_writes = @sound_writes || []

      # Be told which sound effects the game starts and which song it plays, by name, from now on:
      # read back with #sound_names_by_frame. Asked before anything is read, it watches from
      # power-on, so `Verifier.new(rom, frames: 600).tap(&:watch_sound_names).sound_names_by_frame`
      # names every frame of the run.
      #
      # The cartridge knows its sounds by number, and the build kept which name each number is, so
      # this reads a cartridge built here and no other. It watches the words the sound player keeps
      # what it plays in (Diagnostics::SoundNames says why watching, and not a reading once a
      # frame), which costs the emulator some speed while it plays, as #watch_sound does.
      #
      # @return [self]
      def watch_sound_names
        refuse_missing_build_record!("which number is which sound effect or song")
        @sound_names_wanted = true
        start_sound_names if @rendered
        self
      end

      # What #watch_sound_names has seen, a SoundNames::Frame for each frame since: its +frame+,
      # counted as the interpreter counts its frames (the frame its `each_vblank` names); the
      # +effects+ started on it, by the names its audio log gives them (`:"sfx.hit"`), in the order
      # they started; and the +song+ the player was on at its end, as `music_playing` names it, or
      # nil. Frame for frame what the interpreter says of the same game.
      #
      # The cartridge's sound player does a frame's work as the next frame starts, so the frame
      # the reader is stopped on is listed after one more step: to name +n+ frames, play +n+ + 1.
      #
      # @return [Array<SoundNames::Frame>]
      def sound_names_by_frame
        unless @sound_names_wanted
          raise ArgumentError, "Nothing has watched this cartridge's sounds. To fix this, call `watch_sound_names` " \
                               "before the frames to read are played."
        end

        ensure_rendered!
        @sound_names.frames(@played - 1)
      end

      # Watch the sound player's words from the frame the reader is on. The song playing then is
      # read from the cartridge; at power-on nothing has run, and none is.
      private def start_sound_names
        refuse_unwatched_sound_names!
        player = @rom.built.sound_player
        playing = player&.song_playing
        song = playing && @played.positive? ? @probe.read32(playing) : 0
        @sound_names = SoundNames.new(player, from: [@played, 1].max, song: song)
        @sound_names.watched_addresses.each do |address|
          @probe.watch(address) { |change| @sound_names.record(change, @probe.frames_run - @frames_taken_back) }
        end
      end

      private def refuse_unwatched_sound_names!
        return if @probe.respond_to?(:watch)

        raise ArgumentError, "This reader cannot watch a #{kit.title} cartridge's sound player yet. Read the " \
                             "registers as they stand after a step (`sound_registers`) instead."
      end

      # Keep, from now on, the sprites the cartridge shows after each pass of its game loop: read
      # back with #sprites_by_frame. Asked before anything is read, it keeps them from power-on.
      #
      # The cartridge knows its pictures by where they are stored, and the build kept which name
      # each is, so this reads a cartridge built here and no other. It counts the passes, which on
      # the Advance must start before the first frame plays (or give the reader `count_passes:
      # true`), and it reads the sprites after every frame, so frames are played one at a time.
      #
      # @return [self]
      def watch_sprites
        refuse_missing_build_record!("which picture each of its sprites shows")
        refuse_late_sprite_watch! if @rendered && !@count_passes
        @count_passes = true
        watch_sprite_rooms if @rendered && @sprite_frames.nil?
        @sprite_frames ||= []
        self
      end

      # Keep track of what the console holds that its table of sprites does not say, for
      # #sprites_by_frame: a console whose cartridges keep it watches it here
      # (AdvanceReading#watch_sprite_rooms); the rest keep nothing of the kind.
      private def watch_sprite_rooms = nil

      # What #watch_sprites has kept, a SpritesFrame for each pass since: its +frame+, counted as
      # the interpreter counts its frames, by the passes of the game loop; and the +sprites+ shown
      # once that pass is placed, each a DrawnSprite with the +name+, +x+, +y+ and +picture+ that
      # `sprites` gives after the interpreter's `run(program, frames: frame)`. Name a sprite and
      # only its rows come back.
      #
      # A console that draws its sprites in the gap before the next frame (the Advance) shows a
      # pass's sprites as that gap ends, a frame after the pass, so to read +n+ passes there play
      # +n+ + 1 frames. A pass that takes several frames is read once, on the first frame after it.
      # A sprite is one row however many pieces the console draws it in, and +x+ and +y+ are as
      # #sprites reads them, in the ranges the console keeps them in. The rows are in the order
      # the console holds them, which need not be the interpreter's: compare them as a set. A row
      # the console's table cannot tell between two pictures has an AmbiguousPicture and no +x+
      # or +y+ (see SpriteRow).
      #
      # @param name [Symbol, nil] keep only this declared sprite's rows; nil for every row
      # @return [Array<SpritesFrame>]
      def sprites_by_frame(name = nil)
        unless @sprite_frames
          raise ArgumentError, "Nothing has watched this cartridge's sprites. To fix this, call `watch_sprites` " \
                               "before the frames to read are played."
        end

        ensure_rendered!
        sprites(name) if name # refuses a name the game gave no sprite
        @sprite_frames.map do |kept|
          name ? SpritesFrame.new(frame: kept.frame, sprites: kept.sprites.select { |row| row.name == name }) : kept
        end
      end

      # Keep the sprites the frame just played shows, under the pass that placed them, the first
      # time the count of passes reaches it.
      private def keep_sprite_frame
        pass = passes
        return if pass.nil? || pass < 1 || pass <= (@sprite_frames.last&.frame || 0)

        shown = sprites.filter_map do |row|
          DrawnSprite.new(name: row.name, x: row.x, y: row.y, picture: row.picture) if row.picture
        end
        @sprite_frames << SpritesFrame.new(frame: pass, sprites: shown)
      end

      private def refuse_late_sprite_watch!
        raise ArgumentError, "This reader has played frames without counting the game's passes, so it cannot " \
                             "watch the sprites from here. To fix this, call `watch_sprites` before anything is " \
                             "read, or make the reader with `count_passes: true`."
      end

      # What a reader keeps of the frames it played, as it was before a frame that #try_frame
      # may take back.
      FrameMark = Data.define(:played, :sound, :poses, :sprites, :names, :passes)
      private_constant :FrameMark

      private def take_back_frame(mark)
        @frames_taken_back += @played - mark.played
        @played = mark.played
        @sound.cut_back_to(mark.sound)
        put_picked_poses_back(mark.poses)
        @sprite_frames.pop(@sprite_frames.size - mark.sprites) if mark.sprites
        @sound_names.put_back(mark.names) if mark.names
        put_passes_back(mark.passes) if counts_passes_by_watching?
        @pixels = nil
      end

      private def take_sound_writes
        all = @probe.changes
        registers = sound_register_addresses
        @sound_writes = all.drop(@sound_writes_seen).filter_map do |change|
          next unless registers.include?(change.address)

          SoundWrite.new(address: change.address, value: change.now & sound_write_mask)
        end
        @sound_writes_seen = all.size
      end

      private def refuse_unlisted_sound_writes!
        return if respond_to?(:sound_register_addresses) && @probe.respond_to?(:watch)

        raise ArgumentError, "This reader cannot list the writes to a #{kit.title} cartridge's sound chip yet. " \
                             "Read the registers as they stand after a step (`sound_registers`) instead."
      end

      private def probe_table(table)
        ensure_rendered!
        unless @probe.respond_to?(table)
          raise ArgumentError, "This reader cannot read `#{table}` off a #{kit.title} program yet. Read its memory by " \
                               "address (`mem8`, `mem16`, `mem32`) or its screen instead."
        end

        yield
      end

      # Draw the picture without some of it, so a test can ask which layer drew what.
      #
      #   v.showing(only: :sprites) { v.step; v.pixel_is?(44, 44, :red) }
      #
      # The console composes one picture out of four backgrounds and the sprites, and the finished
      # picture cannot be asked which of them drew a given pixel. So "is the hero there at all",
      # asked of a hero standing behind a fence, has no answer in it. Leave the rest out and the
      # question is just "what is left".
      #
      # Nothing is redrawn by asking — this changes the console, not the reading — so the block
      # has to {#step} before it reads anything, or it reads the picture from before the layer
      # went. With a block the layers go back as they were afterwards, which is why the block form
      # is the one to reach for; without one the change stands for the rest of the run.
      #
      # +only:+ keeps the layers named and leaves out the rest; +without:+ leaves out the ones
      # named. Either takes one name or a list, from {#layers}.
      #
      # @return [Object] the block's value, or self when there is no block
      def showing(only: nil, without: nil)
        ensure_rendered!
        return @probe.showing(only: only, without: without) { yield self } if block_given?

        @probe.showing(only: only, without: without)
        self
      end

      # Mix the sound without some of it, so a test can ask which voice sounded.
      #
      #   v.hearing(only: :noise) { v.step(10); v.audio_energy_by_frame.last(10).sum }
      #
      # A game with music under its effects mixes down to one loudness, and that number cannot say
      # which voice put what into it — so "did the explosion sound" cannot be asked of it at all
      # while the music plays. Silence the rest and it can.
      #
      # Same words and the same warning as {#showing}: +only:+ keeps, +without:+ leaves out, a
      # block puts the voices back afterwards, and the block has to {#step} to hear anything. The
      # sound readers here cover the whole run, so a block reads the frames it just played —
      # `audio_energy_by_frame.last(n)` — rather than the total.
      #
      # Taking a voice out from under a note it is holding is a cut, not a rest. The mix steps
      # down where that note was and drifts back over about half a second, so a reading taken
      # straight after is a reading of the cut and "has it gone quiet" wants half a second first.
      #
      # @return [Object] the block's value, or self when there is no block
      def hearing(only: nil, without: nil)
        ensure_rendered!
        return @probe.hearing(only: only, without: without) { yield self } if block_given?

        @probe.hearing(only: only, without: without)
        self
      end

      # The layers {#showing} can name — four backgrounds and the sprites.
      def layers
        ensure_rendered!
        @probe.layers
      end

      # The voices {#hearing} can name — two square voices, the wave voice, the noise voice, and
      # the two the recorded sound comes out of.
      def channels
        ensure_rendered!
        @probe.channels
      end

      # --- what each console's cartridge is asked its own way ---
      #
      # A reader is given its console's questions when it is made, from the console's kit
      # (Console::Kit#reading). Every console's has +sprites+ and +passes+, each read the way that
      # console keeps them; an Advance cartridge's has the processor as well (+registers+,
      # +run_until+, +wave_rate+, +pad_reads+) and its mixer of recordings (+voices+, +sounding+,
      # +sample_clock+, +sound_drops+). A reader over a Color cartridge has none of those, so it is
      # never asked them. See AdvanceReading and ColorReading.
      #
      # +sprites+ rows answer +name+, +x+ and +y+ the same on every console: the sprite the game
      # declared, and where the game put the corner of its picture. What else a row carries is the
      # console's — an Advance cartridge's rows are SpriteRows, off its table of 128, and a Color
      # cartridge's are DrawnSprites, the list its runtime keeps of what it placed.
      #
      # +passes+ is how many times round the game loop the console got, in the frames it ran. This
      # is not the frame count, and the difference is the reason it exists: the console runs the
      # loop once per frame it has time for, so a game whose pass does not fit in a frame plays less
      # game per frame than one that does. Anything lining this run up against a run somewhere
      # else — the interpreter, an earlier build — has to line up on passes.

      # --- audio ---
      #
      # The counterpart to reading pixels: read the sound that actually came out.
      # The emulator mixes each frame to stereo PCM and we keep the whole run, so
      # these ask "what did the speaker do?" rather than trusting the ROM's bytes.
      #
      # The whole run, however long. The sound of a long run is mostly in a scratch file and
      # not in memory (see RecordedSound). The energy readers go through each frame once and
      # keep its figure, so they can be asked after every frame of a long run: the only sound
      # an asking reads is the frames played since the last. #audio_samples is the one that
      # keeps nothing: it hands back every sample of the run at once, read from the file
      # each time, which for a long run is all of it in memory after all.

      # The console the cartridge is for, as its Symbol (:gba, :snes, ...): which rate its sound comes at
      # (SoundRecording::CARTRIDGE_RATES).
      def console = @rom.console

      # Total absolute amplitude across every PCM sample captured — 0 is perfect
      # silence. A deliberately crude "did any sound come out?" measure that doesn't
      # care about pitch or waveform, only whether the hardware made noise.
      def audio_energy = audio_energy_by_frame.sum

      # The sound itself: one Integer per 16-bit sample, the two channels interleaved.
      #
      # What this answers that #audio_energy cannot is what shape the sound had. A break in the
      # stream — the mixer handing the hardware a buffer that does not line up with what it eats
      # — is a jump from one sample to the next, and a run full of them has exactly the same
      # total energy as a clean one.
      def audio_samples
        ensure_rendered!
        @sound.bytes.unpack("s<*")
      end

      # Each speaker's samples over the frame played last, with the limits the console's mixer held
      # them to: what Clipping counts from. A console whose mixer holds its sum below the top of
      # what the emulator hands over answers in its own reading module.
      def last_mixer_speakers = speakers_held_to(Clipping::FULL_SCALE)

      # Keeps +playing+, how many sounds the frame just played had in it, as its reader counts
      # them, and gives the most that may have played on it: what one frame started can be heard
      # on the next, so the frame before counts too. Called once after each frame.
      private def record_sounds_playing(playing)
        most = [playing, @sounds_playing_before.to_i].max
        @sounds_playing_before = playing
        most
      end

      # Called once before the first frame Clipping::Counter is to count, for a console whose
      # reader has to ask the emulator to watch for a cut.
      def watch_cut_off = nil

      # Adds what the frame just played had cut off to +counter+, as frame +frame+. Called after
      # each #step of one frame.
      def count_cut_off(counter, frame) = counter.add(frame, last_mixer_speakers)

      # The frame's samples as two Clipping::Speaker, each held to its own limits.
      private def speakers_held_to(left, right = left)
        samples = last_frame_samples
        [left, right].each_with_index.map do |limits, side|
          Clipping::Speaker.new(samples: samples.values_at(*(side...samples.size).step(2)), limits: limits)
        end
      end

      # The samples of the frame played last, the two speakers side by side.
      def last_frame_samples
        ensure_rendered!
        @sound.last_frame.unpack("s<*")
      end

      # What the cartridge put out on the frame played last, as a FrameSound: its samples, and the
      # loudest of them. One name and one meaning on every console whose emulator hands its sound
      # over, for a cartridge built here or anybody's file: 16-bit samples, left and right by turns,
      # and the loudest the furthest any is from nought on either speaker. A run that has played no
      # frame has no samples, and its loudest is 0.
      def last_frame_sound
        ensure_rendered!
        FrameSound.from_bytes(@sound.last_frame)
      end

      # The loudest sample of every frame played so far, oldest first: FrameSound#loudest for each,
      # worked out once a frame and kept, so it can be asked after every frame of a long run.
      def loudest_by_frame
        ensure_rendered!
        @sound.loudest_by_frame
      end

      # True when the run produced no sound at all (energy exactly 0).
      def silent?
        audio_energy.zero?
      end

      # True when the run produced any sound.
      def sound?
        !silent?
      end

      # ...and the same figure frame by frame: one energy per displayed frame, in order.
      #
      # What this answers that #audio_energy cannot is whether the sound arrived evenly. A game
      # that hands the hardware sound more slowly than the hardware plays it still makes plenty
      # of noise over a run — the total says nothing — but the noise comes in bursts with holes
      # between them, and a run of frames with far less energy than their neighbours is what a
      # hole looks like from here.
      #
      # It can be asked after every frame. Each frame's figure is worked out once and kept
      # (see RecordedSound#energy_by_frame), so asking again reads the sound of the frames
      # played since and not of the run so far: `audio_energy_by_frame.last` after each step
      # is how loud that frame was.
      def audio_energy_by_frame
        ensure_rendered!
        @sound.energy_by_frame
      end

      # Dump a text grid showing what colors are on screen.
      # Each character represents an 8x8 tile area.
      # @return [String] visual map of the screen
      def screen_map(tile_size: 8)
        ensure_rendered!
        lines = []
        (@height / tile_size).times do |ty|
          row = +""
          (@width / tile_size).times do |tx|
            # Sample center of each tile
            sx = tx * tile_size + tile_size / 2
            sy = ty * tile_size + tile_size / 2
            c = pixel_gba(sx, sy)
            row << color_char(c)
          end
          lines << row
        end
        lines.join("\n")
      end

      # Summary report of what's on screen.
      # @return [String]
      def report
        ensure_rendered!
        lines = []
        lines << "=== Frame Verifier Report ==="
        lines << "  Frames rendered: #{@played}"

        # Count unique colors
        colors = frame_gba.tally

        total = @width * @height
        lines << "  Unique colors: #{colors.size}"
        colors.sort_by { |_, count| -count }.first(10).each do |color, count|
          pct = (count * 100.0 / total).round(1)
          name = color_name(color)
          lines << "    0x#{format('%04X', color)} #{name}: #{count} pixels (#{pct}%)"
        end

        lines << "  Screen map (8x8 tiles):"
        screen_map.each_line { |l| lines << "    #{l}" }

        lines.join("\n")
      end

      private

      # A question another console's cartridges answer, asked of this one — the registers of a
      # Color game, say. This reader does not have the question (it does not answer respond_to?
      # for it), but a playthrough script written for one console and played on another is an
      # ordinary slip, so it is told in plain words which consoles have the question and what to
      # read instead, rather than handed Ruby's word that the method is undefined.
      def method_missing(question, *, **, &)
        answering = Console.kits.select { |kit| kit.reading.method_defined?(question) }.map(&:title)
        return super if answering.empty?

        raise NoMethodError.new("A #{Console.for(@rom.console).title} cartridge has no `#{question}`. Only a " \
                                "cartridge for the #{answering.join(' or the ')} has it. Read the cartridge's memory " \
                                "by address (`mem8`, `mem16`, `mem32`), its variables (`var`), its sprites " \
                                "(`sprites`) or its screen instead.", question)
      end

      # Only the questions this cartridge's console answers are this reader's (see #method_missing).
      def respond_to_missing?(_question, _include_private = false) = false

      # What a cartridge with no build record says when asked for what only the build knew
      # which variable is where, which sprite is which, where a routine or a voice is. All
      # of that is worked out as a cartridge is built and kept beside it, never in it.
      #
      # There are two ways to have none, and they want different words. A cartridge that was
      # not built here — somebody else's, or one of this framework's once it is only a file
      # — never had one to give, which is a fact about the cartridge: it is told what can be
      # read instead. One assembled here from machine code, with the record left out, is a
      # slip in a test: it is told how to put the record in. +or_else+ is another way round
      # for that second case.
      def refuse_missing_build_record!(what, or_else: nil)
        return if @rom.built

        unless @rom.is_a?(Cartridge::ROM)
          raise ArgumentError, "This cartridge was not built here, so nothing says #{what}. A build works that out, and " \
                               "it is kept beside the cartridge and never in the file. Read the cartridge's memory by " \
                               "address (`mem8`, `mem16`, `mem32`) or its screen (`pixel_gba`, `frame_gba`) instead."
        end
        raise ArgumentError, "This cartridge was assembled without its build record, so nothing says #{what}. Assemble it " \
                             "with the record: `ROM.assemble(code, ..., built: backend.build_record(program))`" \
                             "#{", #{or_else}" if or_else}."
      end

      # Where the cartridge's save memory goes: one directory for the whole process, made on
      # first use and taken away when the process ends.
      #
      # A GBA cartridge can carry a chip the game saves into, which the emulator keeps as a
      # .sav file. Left alone it writes that file beside the ROM and creates it whether the
      # game saves anything or not, so a suite that verifies thousands of ROMs abandons
      # thousands of save files. One directory is enough to hold them all, because every ROM
      # here is written to a uniquely named temp file and its save takes that name too.
      #
      # Per process rather than per Verifier on purpose. Tying it to one object means
      # removing it when that object is collected, and a Verifier still alive at exit is
      # never collected — so a suite leaves behind exactly the ones garbage collection did
      # not get round to. Exit is the moment that always arrives.
      # Made when this file loads rather than the first time a cartridge saves, which reads
      # as wasteful and is the only arrangement that works. Several cartridges can now be
      # verified at once, on different cores, and a core may not write anything kept by a
      # class — so whichever one got there first could not make this, and the run stopped.
      # Made before there are any cores, it is only ever read.
      #
      # An empty directory and one entry in the list of things to tidy up at exit is what
      # that costs somebody who only ever builds cartridges and never runs one.
      #
      # Taken away after every at_exit hook, not by one. A test suite commonly runs its tests
      # FROM an at_exit hook — minitest does — and Ruby runs those hooks newest first, so a
      # hook registered here, after the test runner's, ran before a single test and took the
      # directory away. The emulator quietly made it again the first time it opened a
      # cartridge, which hid this until a test wanted to put a save in it beforehand. What
      # Ruby does after the last at_exit hook is finish the objects still alive, so the
      # directory goes when this constant's keeper is finished.
      #
      # Ruby finishes objects in the order their finalizers were defined, so the keeper, defined
      # as this file loads, runs before the finalizer of every reader still alive at exit — while
      # their emulators are still running, each holding its save file open here. Windows refuses
      # to remove an open file, so the keeper cannot empty the directory then. Where it is left
      # standing, the keeper defines one more finalizer, which Ruby runs after those it already
      # had: after the readers have shut their emulators and removed their files
      # (PlayedCartridgeFile).
      SAVE_DIR = Dir.mktmpdir("verify-save").freeze
      SAVE_DIR_KEEPER = Object.new.tap do |keeper|
        remove_save_dir = ->(_) { FileUtils.remove_entry(SAVE_DIR, true) }
        ObjectSpace.define_finalizer(keeper, lambda do |id|
          remove_save_dir.call(id)
          ObjectSpace.define_finalizer(Object.new, remove_save_dir) if Dir.exist?(SAVE_DIR)
        end)
      end.freeze

      def self.save_dir = SAVE_DIR

      # The directory taken away now, by a process about to replace itself with another program
      # (Live::WindowProcess), which finishes no objects and so never runs the keeper. Something
      # that opens a cartridge afterwards makes it again, as the emulator always has.
      def self.remove_save_dir = FileUtils.remove_entry(SAVE_DIR, true)

      # Fill the chip before the console is turned on. The emulator looks for it as a file
      # named after the ROM, in the save directory, and reads it in as the chip's contents.
      # The file is as big as the cartridge's chip: a save memory made without a size takes the
      # cartridge's, and one of another size is refused, as the interpreter refuses it. The clock
      # a run before left beside the save goes after it, where the emulator reads it back.
      def write_save_memory
        program = @rom.source_program
        @save.use_memory!(IR::SaveLayout.memory_of(program)) if program
        File.binwrite(save_path, kit.save_file_of(@rom).file_of(@save.to_sav, @save.clock_state))
      end

      def save_path = File.join(@save_dir, "#{File.basename(@cartridge_file.path, '.*')}#{kit.save_file_extension}")

      # What says how this cartridge's console is played.
      def kit = Console.for(@rom.console)

      # Whether the cartridge plays with the console's adapter for more controllers in its second
      # port: a cartridge file opened with `multitap: true` (CartridgeFile#multitap?). A built
      # cartridge answers no such question, and plays with a plain controller there.
      def multitap? = @rom.respond_to?(:multitap?) && @rom.multitap?

      # The picture to compare this reader's with: another reader's, or one that was kept.
      #
      # Anything else is refused here, by size: a picture is four bytes a pixel, and the one
      # thing most easily handed over in its place is {#frame_colors}, which is two.
      def picture_of(other)
        return other.picture if other.respond_to?(:picture)
        return other if other.is_a?(String) && other.bytesize == picture.bytesize

        given = other.is_a?(String) ? "a string of #{other.bytesize} bytes" : "an object of class #{other.class}"
        raise ArgumentError,
              "A picture can be compared with another running cartridge, or with a picture kept from " \
              "one. This was #{given}, and a picture here is #{picture.bytesize} bytes. Give another " \
              "reader, or what `picture` handed back earlier. `frame_colors` and `frame_gba` are the " \
              "colours of a picture, and are not one."
      end

      def ensure_rendered!
        return if @rendered

        # Write ROM to a temp file, open the emulator on it, and play the frames the run was
        # built with.
        #
        # Keep the emulator (and its ROM file) alive on the instance rather than tearing them
        # down here: memory reads (#mem32 / #var) run against the same console after the frames,
        # at the final frame boundary. Both are released when this Verifier is garbage-collected.
        #
        # The file and the emulator are taken down together, the emulator first, by one object
        # that is also this reader's finalizer (PlayedCartridgeFile says why the order matters).
        # It is made and registered before the emulator opens, so a cartridge the emulator
        # refuses still has its file removed.
        @cartridge_file = PlayedCartridgeFile.create(kit.description.extension)
        @cartridge_file.removing_save(save_path) if @save_dir == SAVE_DIR
        ObjectSpace.define_finalizer(self, @cartridge_file)
        @rom.write(@cartridge_file.path)
        @cartridge_file.removing_files_written(kit.files_written(@rom, @cartridge_file.path))
        write_save_memory if @save
        @probe = kit.open_probe(@rom, kit.played_path(@rom, @cartridge_file.path), save_dir: @save_dir, multitap: multitap?)
        @cartridge_file.playing_in(@probe)
        read_picture_size
        @probe.clock_at(@clock, set: @clock_set) if @clock
        @rendered = true
        watch_passes! # the console's own; before any frame runs, or the first passes go uncounted
        start_sound_names if @sound_names_wanted # from power-on, for the same reason
        watch_sprite_rooms if @sprite_frames # ...and so do the sprites' rooms
        play(@frames)
      end

      # Play +count+ frames and keep what they produced: the picture the last of them left, and
      # the sound each one made, kept frame by frame so a run can be asked whether the sound
      # arrived evenly rather than only how much of it there was.
      #
      # The frames go over in one go when the same buttons are held throughout, which is the
      # usual case and which reads the picture once rather than once per frame. Input that
      # changes frame by frame has to be handed over a frame at a time, so it is, and so are
      # frames whose sprites are watched (#watch_sprites).
      #
      # A long run of frames is played in several steps, none longer than the frames of sound
      # this reader holds in memory. The emulator holds the sound of a step until the step
      # ends, so an hour played as one step would be an hour of sound in memory on its way to
      # a reader that was built not to hold it.
      def play(count, holding: nil)
        return unless count.positive?

        one_at_a_time = (holding || @keys).respond_to?(:call) || @sprite_frames || picks_poses_each_frame?
        (one_at_a_time ? Array.new(count, 1) : frames_in_steps(count)).each do |frames|
          @probe.step(frames, keys: keys_for(@played, holding: holding))
          @sound.keep(@probe.audio_by_frame)
          @played += frames
          keep_sprite_frame if @sprite_frames
          keep_picked_poses
        end
        take_sound_writes if @sound_writes_seen
        # The picture is read from the emulator only when something asks for it (#picture): a
        # caller stepping a frame at a time and reading memory would otherwise copy the whole
        # screen into Ruby on every frame, several times what playing the frame costs.
        @pixels = nil
        read_picture_size
        warn_of_losses
      end

      # Say, in the library's log, what the frames just played lost that the picture alone does
      # not show. A console whose cartridges keep such a count says it in its own reading
      # (AdvanceReading#warn_of_losses); the rest lose nothing they count.
      def warn_of_losses = nil

      # Whether this cartridge's sprites need what the game picked read after every frame, and
      # the reading of it (AdvanceReading#keep_picked_poses). A console whose cartridges never
      # need it reads nothing.
      def picks_poses_each_frame? = false
      def keep_picked_poses = nil
      def picked_poses_mark = nil
      def put_picked_poses_back(_mark) = nil

      # The picture is the size the console draws, which the emulator knows: from the cartridge on the
      # Advance and the Color, and from the mode the program set its graphics chip to on the
      # PlayStation, which the program chooses as it starts (and could change). So it is read again
      # with each picture.
      def read_picture_size
        @width = @probe.width
        @height = @probe.height
      end

      # +count+ frames as the steps they are played in, none longer than the sound kept in memory.
      def frames_in_steps(count)
        whole, rest = count.divmod(@sound.frames_in_memory)
        Array.new(whole, @sound.frames_in_memory) + (rest.zero? ? [] : [rest])
      end

      def refuse_sound_not_recorded_sound!(given)
        return if given.is_a?(RecordedSound)

        raise ArgumentError, "`sound:` was #{given.inspect}. It must be a RecordedSound, which says how many frames " \
                             "of sound the reader holds in memory: " \
                             "`sound: VBlank::Diagnostics::RecordedSound.new(frames_in_memory: 600)`."
      end

      # The held-button bitmask for a given frame: what a step was told to hold, else what the
      # run was built with, else nothing.
      def keys_for(frame, holding: nil)
        held = holding || @keys
        return 0 unless held

        refuse_players_past_controllers!(held.respond_to?(:call) ? held.call(frame) : held)
      end

      # +keys+, when every button in it is on a controller the cartridge's console has. Each
      # player's buttons sit IR::Buttons::PLAYER_SHIFT bits above the one before's
      # (IR::Buttons.mask), so a third player's are past the 32 bits a console's keys hold, and the
      # emulator would stop on them with no word of why.
      def refuse_players_past_controllers!(keys)
        return keys unless keys.is_a?(Integer) && keys.positive?

        pad = keys & ((1 << IR::Buttons::KEYBOARD_SHIFT) - 1)
        IR::Buttons.refuse_keys_without_keyboard!([IR::Buttons.key_in(keys)], Console.described(@rom.console)) if keys != pad
        return keys if pad.zero?

        player = ((pad.bit_length - 1) / IR::Buttons::PLAYER_SHIFT) + 1
        IR::Buttons.refuse_player_past_controllers!(player, Console.described(@rom.console))
        keys
      end

      def validate_coords!(x, y)
        raise ArgumentError, "x=#{x} out of range (0-#{@width - 1})" unless (0...@width).cover?(x)
        raise ArgumentError, "y=#{y} out of range (0-#{@height - 1})" unless (0...@height).cover?(y)
      end

      def color_char(gba_color)
        case gba_color
        when 0x0000 then "."  # black
        when 0x7FFF then "#"  # white
        when 0x001F then "R"  # red
        when 0x03E0 then "G"  # green
        when 0x7C00 then "B"  # blue
        when 0x03FF then "Y"  # yellow
        when 0x7FE0 then "C"  # cyan
        when 0x7C1F then "M"  # magenta
        else "?"              # other
        end
      end

      def color_name(gba_color)
        Graphics::Color::PRESETS.each do |name, val|
          return "(#{name})" if val == gba_color
        end
        ""
      end
    end
  end
end
