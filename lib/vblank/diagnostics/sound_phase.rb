# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Where a console's sound frame sequencer falls against a game's first pass, read from the
    # cartridge's own run, so the desktop build's sound can step its volumes on the same beat.
    #
    # The sound chip steps every voice's volume envelope from a frame sequencer, an eight-step
    # count. Turning the sound on (setting the top bit of the sound-on register) restarts the count,
    # and the envelope is clocked on its last step. The sequencer itself keeps time from power-on,
    # so how long the cartridge's setup takes before it turns the sound on moves every envelope
    # step, and a note's steps with it. A player has no power-on to match, so the desktop build has
    # a default phase; a check against the console reads the console's own and hands it over.
    #
    # ### The Advance
    #
    # The emulator (mGBA, gba/audio.c) schedules the sequencer on a grid of 32,768 console clocks
    # counted from power-on. Turning the sound on starts the count at the next grid point, and the
    # envelope is clocked 7 grid steps after it, then every 8.
    #
    # ### The Color
    #
    # The Color's sequencer is stepped by the divider (DIV): each time bit 12 of its 16-bit clock
    # counter falls, which is every 8,192 processor clocks (Pan Docs, "Audio details"; mGBA,
    # gb/timer.c). The emulator's count (Core#divider) goes up once every 16 clocks from power-on,
    # so that is bit 8 of it, and a tick is every 512 counts. Turning the sound on while that bit
    # is set makes the sequencer pass over its next tick (mGBA, gb/audio.c, GBAudioWriteNR52, which
    # tests 0x100 << doubleSpeed), so the envelope falls one step later.
    #
    # The runtime puts the processor in double speed as it boots, where the counter goes up twice
    # as fast per clock of the processor and both bits are one higher, which is the same moment in
    # time. The volume steps of a game that never switches the sound off are read to a wave of a
    # high note (test_gbc_sound_phase_steps.rb). The branch for a write that turns the sound on
    # counts at the speed of power-on, and no game built here reaches it: the sound is on from boot.
    #
    # ### What this reads
    #
    # The clock of the write that turns the sound on, and the clock at which the game's first pass
    # starts: the vertical blank before the first pass ends. The desktop build plays the first pass
    # at the start of its run, so its first tick falls where the console's does that many clocks
    # after the blank, taken round the envelope's period.
    class SoundPhase
      # What the clock of one console counts in and where its envelope ticks fall: +units_a_second+
      # is the clock's units in a second, +period+ the units between envelope ticks.
      Beat = Data.define(:units_a_second, :period)

      ADVANCE = Beat.new(units_a_second: 16_777_216, period: 8 * 32_768)
      # The Color's clock counts the processor's clocks in double
      # (RubyGBAEmulator::Core#global_time).
      COLOR = Beat.new(units_a_second: 2 * 4_194_304, period: 8 * 2 * 8_192)

      # Clocks between the Advance's grid points, and from a grid point to the envelope's tick.
      GRID_CLOCKS = 32_768
      ENVELOPE_AFTER_GRID_POINT = 7 * GRID_CLOCKS
      # The Color's divider counts once every 32 clock units, and the sequencer ticks when bit 9 of
      # the count falls, so every 512 counts.
      UNITS_A_COUNT = 32
      COUNTS_A_TICK = 512
      # Bit 8 of the divider count, which makes the sequencer pass over its next tick when the sound
      # is turned on while it is set.
      SKIPS_NEXT_TICK_BIT = 0x100

      # The most frames a cartridge may take to reach its game loop before there is nothing to read.
      MOST_SETUP_FRAMES = 120
      SOUND_ON_BIT = 0x80
      # The Color's frame in clock units: 70,224 processor clocks, counted in double.
      COLOR_FRAME_UNITS = 2 * 70_224
      # The Advance's frame in clocks: 280,896 (GBATEK, "LCD Timing").
      ADVANCE_FRAME_CLOCKS = 280_896

      # The first note a cartridge sounds: the +voice+ (:square1, :square2 or :noise) and the
      # samples from the start of the game's first pass to the write that strikes it.
      FirstNote = Data.define(:voice, :samples)

      # The registers that strike a note on one of the Advance's voices with a volume envelope: the
      # one holding the volume it starts at (bits 12 to 15), and the one whose top bit strikes
      # (GBATEK, "GBA Sound Channel 1", 2 and 4).
      Struck = Data.define(:voice, :volume_register, :strike_register)
      ADVANCE_STRIKES = [
        Struck.new(voice: :square1, volume_register: 0x0400_0062, strike_register: 0x0400_0064),
        Struck.new(voice: :square2, volume_register: 0x0400_0068, strike_register: 0x0400_006C),
        Struck.new(voice: :noise, volume_register: 0x0400_0078, strike_register: 0x0400_007C)
      ].freeze
      STRIKE_BIT = 0x8000
      # In a volume register: the envelope's step time, and whether it steps the volume up.
      STEP_TIME_BITS = 0x0700
      STEPS_UP_BIT = 0x0800
      VOLUME_SHIFT = 12

      # The first note the Advance's cartridge of +program+ strikes with a volume, on any voice with
      # an envelope, in +frames+ frames, holding +buttons+ (a game's frame, from 1, to the buttons
      # held), at +sample_rate+; nil where it strikes none, or for another console. A voice whose
      # first note swells up from silence is passed over: it is first heard at an envelope step, so
      # the write that struck it does not say where its sound starts.
      def self.first_note(program, frames:, sample_rate:, buttons: {})
        return nil unless program.described_console.sound_phase_read == :advance

        with_core(program) do |core, cartridge|
          core.record_arrivals([first_pass_address(cartridge)])
          core.watch_raises
          ADVANCE_STRIKES.each do |strike|
            core.watch(strike.volume_register, true)
            core.watch(strike.strike_register, true)
          end
          struck_first(core, cartridge, frames, sample_rate, buttons)
        end
      end

      def self.struck_first(core, cartridge, frames, sample_rate, buttons)
        count_at = cartridge.var_addresses.fetch(IR::Frames::COUNT)
        volumes = Hash.new(0) # each voice's volume register, as last written
        swells = []
        blanks = []
        reached = nil
        frames.times do
          core.set_keys(IR::Buttons.mask(buttons.fetch(core.bus_read32(count_at) + 1, [])))
          core.run_frame
          blanks.concat(core.take_raises.select { |kind, _| kind == :vblank }.map(&:last))
          reached ||= core.take_arrivals.first&.last
          core.take_changes.each do |change|
            ADVANCE_STRIKES.each do |each|
              volumes[each.voice] = change[:now] & 0xFFFF if change[:address] == each.volume_register
            end
            strike = ADVANCE_STRIKES.find { |each| each.strike_register == change[:address] }
            next unless strike && change[:now].anybits?(STRIKE_BIT) && !swells.include?(strike.voice)

            volume = volumes[strike.voice]
            if (volume >> VOLUME_SHIFT).zero?
              swells << strike.voice if volume.anybits?(STEPS_UP_BIT) && volume.anybits?(STEP_TIME_BITS)
              next
            end

            clocks = change[:cycle] - first_pass_clock(blanks, reached)
            return FirstNote.new(voice: strike.voice, samples: (clocks * sample_rate).fdiv(ADVANCE.units_a_second).round)
          end
        end
        nil
      end
      private_class_method :struck_first

      # The samples of one envelope period, at +sample_rate+.
      def self.period_samples(program, sample_rate:)
        beat = program.described_console.sound_phase_read == :color ? COLOR : ADVANCE
        (beat.period * sample_rate).fdiv(beat.units_a_second).round
      end

      # Samples into a run, at +sample_rate+ a second, of the first envelope tick: +envelope_clock+
      # is a clock at which one falls, +pass_clock+ the clock the first pass starts at.
      def self.first_tick_samples(envelope_clock:, pass_clock:, beat:, sample_rate:)
        units = (envelope_clock - pass_clock) % beat.period
        samples = (units * sample_rate).fdiv(beat.units_a_second).round
        samples.zero? ? (beat.period * sample_rate).fdiv(beat.units_a_second).round : samples
      end

      # The envelope's tick after the Advance's sound is turned on at +write_clock+.
      def self.advance_envelope_clock(write_clock)
        (((write_clock / GRID_CLOCKS) + 1) * GRID_CLOCKS) + ENVELOPE_AFTER_GRID_POINT
      end

      # What the Color's sequencer stands at some moment: the divider's +count+ at the clock
      # +clock+, the +step+ of its eight it has counted to, and whether it +skips+ its next tick.
      ColorSequencer = Data.define(:count, :clock, :step, :skips)

      # The sequencer as turning the sound on at +write_clock+ leaves it, when the divider counted
      # +count_at_start+ at +start_clock+: at step 7, passing over the next tick if bit 8 of the count is set.
      def self.color_sequencer_turned_on(write_clock, count_at_start, start_clock)
        count = count_at_start + ((write_clock - start_clock) / UNITS_A_COUNT)
        ColorSequencer.new(count: count, clock: write_clock, step: 7, skips: count.anybits?(SKIPS_NEXT_TICK_BIT))
      end

      # The clock of the envelope's first tick after +sequencer+'s moment. The sequencer ticks each
      # time the count passes a multiple of 512, and the envelope is clocked as the step reaches 7.
      def self.color_envelope_clock(sequencer, count_at_start, start_clock)
        count = sequencer.count
        first_tick = start_clock + ((((count / COUNTS_A_TICK) + 1) * COUNTS_A_TICK) - count_at_start) * UNITS_A_COUNT
        ticks_to_envelope = ((7 - sequencer.step) % 8).then { |ticks| ticks.zero? ? 8 : ticks }
        first_tick + ((ticks_to_envelope - 1 + (sequencer.skips ? 1 : 0)) * COLOR.period / 8)
      end

      # The samples into a run of +program+ the sequencer's first envelope tick falls at the
      # console's phase, at +sample_rate+ a second; nil for a console whose phase is not read.
      # A cartridge that never turns its sound on, or never reaches its game loop, in
      # MOST_SETUP_FRAMES frames has no phase to read, and says so (ArgumentError) rather than
      # leave the desktop build on a phase of its own that the console does not have.
      def self.of(program, sample_rate:)
        read = program.described_console.sound_phase_read
        return nil unless read

        with_core(program) do |core, cartridge|
          read == :advance ? read_advance(core, cartridge, sample_rate) : read_color(core, cartridge, sample_rate)
        end
      end

      # The block with a fresh emulator on +program+'s cartridge, and the cartridge.
      def self.with_core(program)
        kit = Console.for(program.described_console.name)
        kit.load_emulator!
        cartridge = kit.builder.cartridge_for(program, title: "PHASE")
        Dir.mktmpdir do |dir|
          path = File.join(dir, "phase.#{kit.description.extension}")
          cartridge.write(path)
          core = RubyGBAEmulator::Core.new(path)
          begin
            yield core, cartridge
          ensure
            core.destroy
          end
        end
      end
      private_class_method :with_core

      # Where the Advance's cartridge arrives as its first pass starts.
      def self.first_pass_address(cartridge)
        span = cartridge.built.routines[Cartridge::BuildRecord::FRAME_ROUTINE] or refuse_unread!("has no game loop")
        cartridge.built.frame_in_quick_memory? ? span.begin : span.end
      end
      private_class_method :first_pass_address

      # The clock the first pass starts at, from the blanks seen and the clock +reached+ it arrived:
      # the blank before it, or, where setup is short and the pass starts before the first blank,
      # where that blank would have been a frame earlier.
      def self.first_pass_clock(blanks, reached)
        blanks.select { |clock| clock <= reached.to_i }.max || ((blanks.min or refuse_unread!("shows no frame")) - ADVANCE_FRAME_CLOCKS)
      end
      private_class_method :first_pass_clock

      # The game loop is reached when the first pass starts, and sound is switched on before it or
      # in it: the frames are played until both have happened. The first pass is the one the desktop
      # build starts its run with (#first_pass_clock).
      def self.read_advance(core, cartridge, sample_rate)
        core.record_arrivals([first_pass_address(cartridge)])
        core.watch_raises
        core.watch(Console::Hardware::REG_SOUNDCNT_X, true)
        writes = []
        blanks = []
        reached = nil
        MOST_SETUP_FRAMES.times do
          core.run_frame
          writes.concat(core.take_changes)
          blanks.concat(core.take_raises.select { |kind, _| kind == :vblank }.map(&:last))
          reached ||= core.take_arrivals.first&.last
          break if reached && turn_on_write(writes)
        end
        refuse_unread!("never reaches its game loop in #{MOST_SETUP_FRAMES} frames") unless reached
        turned_on = turn_on_write(writes) or refuse_unread!("never switches its sound on in #{MOST_SETUP_FRAMES} frames")
        first_tick_samples(envelope_clock: advance_envelope_clock(turned_on[:cycle]), pass_clock: first_pass_clock(blanks, reached),
                           beat: ADVANCE, sample_rate: sample_rate)
      end
      private_class_method :read_advance

      def self.refuse_unread!(what)
        raise ArgumentError, "The phase of the console's sound cannot be read: the cartridge #{what}. The desktop build would " \
                             "step its volumes on a phase the console does not have. To fix this, switch the sound on " \
                             "(`enable_sound`) in the game's setup or its first passes."
      end
      private_class_method :refuse_unread!

      # The Color's first pass ends where the runtime sets its waiting byte. The Color's sound is
      # already on when the game starts, so unless the game turns it off and on again its sequencer
      # has been counting since power-on, and the phase is read from where it stood at the start.
      def self.read_color(core, cartridge, sample_rate)
        waiting = cartridge.built.runtime[IR::Backends::GBC::Runtime::Frame::WAITING] or refuse_unread!("has no game loop")
        count_at_start, start_clock, step_at_start, skips_at_start = core.divider
        core.watch(Console::GBCHardware::NR52, true)
        core.watch(waiting, true)
        writes = []
        blanks = []
        reached = nil
        MOST_SETUP_FRAMES.times do
          core.run_frame
          blanks << core.global_time
          changes = core.take_changes
          writes.concat(changes.select { |change| change[:address] == Console::GBCHardware::NR52 })
          reached ||= changes.find { |change| change[:address] == waiting && change[:now].anybits?(1) }&.fetch(:cycle)
          break if reached
        end
        after = blanks.find { |clock| reached && clock > reached } or refuse_unread!("never reaches its game loop in #{MOST_SETUP_FRAMES} frames")
        # The first pass runs straight on from the setup, mid-frame; the pass after it starts at the
        # next blank. The desktop's frame 2 is that pass, so its start is a frame before that blank.
        pass_clock = after - COLOR_FRAME_UNITS
        turned_on = turn_on_write(writes)
        sequencer = if turned_on
                      color_sequencer_turned_on(turned_on[:cycle], count_at_start, start_clock)
                    else
                      ColorSequencer.new(count: count_at_start, clock: start_clock, step: step_at_start, skips: skips_at_start)
                    end
        first_tick_samples(envelope_clock: color_envelope_clock(sequencer, count_at_start, start_clock),
                           pass_clock: pass_clock, beat: COLOR, sample_rate: sample_rate)
      end
      private_class_method :read_color

      def self.turn_on_write(writes)
        writes.find { |change| change[:now].anybits?(SOUND_ON_BIT) && !change[:was].anybits?(SOUND_ON_BIT) }
      end
      private_class_method :turn_on_write
    end
  end
end
