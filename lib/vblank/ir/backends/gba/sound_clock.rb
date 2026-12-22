# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # What an Advance cartridge's sound driver did while it played, on the console's own clock
        # (processor cycles from power-on, as RubyGBAEmulator::Core#global_time counts them): where
        # the processor reached the places the driver's clock is checked by, which interrupts the
        # hardware raised and when, and each write to the sound chip's registers.
        #
        # Nothing is added to the cartridge to say so: the cartridge played is the one that ships.
        # The emulator records the processor each time it is about to run the instruction at one of
        # the marked places (Core#record_arrivals; the marks take no bytes, see Emit#mark), the
        # interrupts as the timers and the screen raise them (Core#watch_raises), and the writes to
        # the sound registers (Core#watch), each with the clock it happened at.
        class SoundClock
          # One place the processor reached: its kind (a name of DriverTimer::MARKS, :here,
          # :here_returns or :enters) and the clock as the instruction was about to run.
          Arrival = Data.define(:kind, :cycle)

          # One interrupt the hardware raised: :timer0 to :timer3, :vblank or :vcount, and the
          # clock it was raised at.
          Raised = Data.define(:kind, :cycle)

          # One write to a sound register, by the register's address and the value written.
          ChipWrite = Data.define(:address, :value, :cycle)

          H = Console::Hardware

          # The register each of the chip's four voices is started by (a write with its top bit
          # set).
          TRIGGERS = { 1 => H::REG_SOUND1CNT_X, 2 => H::REG_SOUND2CNT_H, 3 => H::REG_SOUND3CNT_X, 4 => H::REG_SOUND4CNT_H }.freeze
          TRIGGER_BIT = 0x8000

          # The chip's registers and the wave voice's memory, whose contents say which waveform a
          # `wave` loaded.
          WATCHED = [*H.constants.grep(/\AREG_SOUND\d?CNT_[LHX]\z/).map { |name| H.const_get(name) },
                     *(0...GameBoySound::WAVE_WORDS).map { |word| H::REG_WAVE_RAM + (word * 2) }].freeze

          # Plays +rom+ (a Cartridge::ROM built for the Advance, with its build record) for +frames+
          # frames and gives back what was recorded.
          def self.play(rom, frames:)
            Diagnostics::Emulator.load!
            places = rom.built.sound_clock_places or raise ArgumentError, "the cartridge has no sound driver clock to watch"
            Dir.mktmpdir do |dir|
              path = File.join(dir, "driver.gba")
              rom.write(path)
              core = RubyGBAEmulator::Core.new(path)
              begin
                new(places).tap { |clock| clock.record(core, frames) }
              ensure
                core.destroy
              end
            end
          end

          def initialize(places)
            @places = places
            # Two places may be one instruction, so an address can be reached as several kinds.
            @kinds_at = Hash.new { |table, address| table[address] = [] }
            places.marks.each { |name, addresses| addresses.each { |address| @kinds_at[address] << name } }
            @kinds_at[places.enters] << :enters
            @arrivals = []
            @raises = []
            @writes = []
          end

          attr_reader :arrivals, :raises, :writes, :places

          # Which of the raises is the clock's own interrupt.
          def clock_raise_kind = @places.raise_kind

          def record(core, frames)
            core.record_arrivals(@kinds_at.keys)
            core.watch_raises
            (WATCHED + timer_registers).each { |address| core.watch(address, true) }
            frames.times do
              core.run_frame
              take(core)
            end
          end

          private

          # The clock's own timer's reload and control registers, where there is one: what the
          # program wrote to start it and to set each period, so a raise can be held to them.
          def timer_registers
            kind = clock_raise_kind.to_s
            return [] unless kind.match?(/\Atimer\d\z/)

            low = H::REG_TM0CNT_L + (4 * kind[-1].to_i)
            [low, low + 2]
          end

          def take(core)
            refuse_dropped(core.arrivals_missed, "arrivals at the sound driver's clock")
            refuse_dropped(core.raises_missed, "interrupts")
            refuse_dropped(core.changes_missed, "writes to the sound chip")
            core.take_arrivals.each do |address, cycle|
              @kinds_at.fetch(address).each { |kind| @arrivals << Arrival.new(kind: kind, cycle: cycle) }
            end
            core.take_raises.each { |kind, cycle| @raises << Raised.new(kind: kind, cycle: cycle) }
            core.take_changes.each { |change| @writes << ChipWrite.new(address: change[:address], value: change[:now] & 0xFFFF, cycle: change[:cycle]) }
          end

          def refuse_dropped(dropped, what)
            return if dropped.zero?

            raise RunComparison::CannotAnswer, "the emulator dropped #{dropped} records of #{what}, so the sound's timing cannot be held to the console's clock"
          end
        end
      end
    end
  end
end
