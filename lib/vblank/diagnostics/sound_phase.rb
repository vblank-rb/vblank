# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Where the Advance's frame sequencer falls against a game's first pass, read from the
    # cartridge's own run, so the desktop build's sound can step its volumes on the same beat.
    #
    # ### What the console does
    #
    # The sound chip steps every voice's volume envelope from a frame sequencer. The emulator
    # (mGBA, gba/audio.c and gb/audio.c) schedules it on a grid of 32,768 console clocks counted
    # from power-on. Writing 1 to bit 7 of SOUNDCNT_X (turning the sound on) starts the sequencer's
    # eight-step count at the next grid point, and the envelope is clocked on the eighth step. So
    # the envelope ticks are 262,144 clocks apart, the first of them 7 grid steps after the grid
    # point that follows the write. How long the cartridge's setup takes before that write moves
    # every tick, and a note's steps with it.
    #
    # ### What this reads
    #
    # The clock of that write, and the clock of the vertical blank that starts the game's first
    # pass (the last one before the game loop's routine is first reached). The desktop build plays
    # the first pass at the start of its run, so the first tick falls where the console's does
    # that many clocks after the vertical blank, taken round the 262,144-clock period.
    #
    # A cartridge is read this way only on the Advance. The Color's sequencer is scheduled from
    # its own power-on, and its recordings still play at the default phase.
    class SoundPhase
      # The console's processor clocks in a second.
      CLOCKS_A_SECOND = 16_777_216
      # Clocks between the grid points the sequencer is scheduled on (gba/audio.c).
      GRID_CLOCKS = 32_768
      # The envelope is clocked on the eighth step of the sequencer's count, 7 grid steps after the
      # first.
      ENVELOPE_AFTER_GRID_POINT = 7 * GRID_CLOCKS
      PERIOD_CLOCKS = 8 * GRID_CLOCKS
      # The most frames a cartridge may take to reach its game loop before there is nothing to read.
      MOST_SETUP_FRAMES = 120
      SOUND_ON_BIT = 0x80

      # Samples into a run, at +sample_rate+ a second, the sequencer's first tick falls when the
      # first pass starts at the clock +pass_clock+ and the sound is turned on at +write_clock+.
      def self.first_tick_samples(write_clock:, pass_clock:, sample_rate:)
        grid_point = ((write_clock / GRID_CLOCKS) + 1) * GRID_CLOCKS
        clocks = (grid_point + ENVELOPE_AFTER_GRID_POINT - pass_clock) % PERIOD_CLOCKS
        samples = (clocks * sample_rate).fdiv(CLOCKS_A_SECOND).round
        samples.zero? ? sample_rate / 64 : samples
      end

      # The samples into a run of +program+ (built for the Advance) the sequencer's first tick falls
      # at the console's phase, at +sample_rate+ a second; nil when the cartridge never turns its
      # sound on or never reaches its game loop in MOST_SETUP_FRAMES frames.
      def self.of(program, sample_rate:)
        kit = Console.for(program.described_console.name)
        kit.load_emulator!
        cartridge = kit.builder.cartridge_for(program, title: "PHASE")
        span = cartridge.built.routines[Cartridge::BuildRecord::FRAME_ROUTINE] or return nil
        Dir.mktmpdir do |dir|
          path = File.join(dir, "phase.gba")
          cartridge.write(path)
          core = RubyGBAEmulator::Core.new(path)
          begin
            read(core, cartridge.built.frame_in_quick_memory? ? span.begin : span.end, sample_rate)
          ensure
            core.destroy
          end
        end
      end

      def self.read(core, entry, sample_rate)
        core.record_arrivals([entry])
        core.watch_raises
        core.watch(Console::Hardware::REG_SOUNDCNT_X, true)
        writes = []
        blanks = []
        reached = nil
        MOST_SETUP_FRAMES.times do
          core.run_frame
          writes.concat(core.take_changes)
          blanks.concat(core.take_raises.select { |kind, _| kind == :vblank }.map(&:last))
          reached = core.take_arrivals.first&.last
          break if reached
        end
        turned_on = writes.find { |change| change[:now].anybits?(SOUND_ON_BIT) && !change[:was].anybits?(SOUND_ON_BIT) }
        return nil unless reached && turned_on

        pass_clock = blanks.select { |clock| clock <= reached }.max or return nil
        first_tick_samples(write_clock: turned_on[:cycle], pass_clock: pass_clock, sample_rate: sample_rate)
      end
      private_class_method :read
    end
  end
end
