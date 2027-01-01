# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # Where the processor of a PlayStation program on its sound driver's timer reached the
        # routines
        # that say when its sound was made, in order, each with the console's clock as it was
        # reached.
        #
        # Nothing is added to the program to say so: a checked program is the same bytes as the
        # shipped
        # one. The emulator records the processor each time it is about to run the instruction at
        # one of
        # these labels (RubyPS1Emulator::Core#watch_arrivals), with the main RAM words that say
        # where the
        # wake clock stood, and the labels take no bytes. An arrival is stamped as the processor is
        # about
        # to run the instruction at its label.
        #
        # ### An instruction an interrupt stopped
        #
        # An interrupt that comes as the processor is about to run an instruction stops it before
        # it runs, and the handler goes back to it afterwards (psx-spx, "COP0 - Exception
        # Handling": EPC holds the instruction not yet run). The emulator records it both times.
        # So the instruction after each one watched is watched too: the processor gets there only
        # when the one before it ran, and one recorded again first never ran and is taken back. The
        # pad's answers raise such interrupts just after a blank, where a pass's wait ends.
        #
        # Must not count a watched jump whose code runs with interrupts on: one stopped at the
        # instruction after it (its delay slot) runs again, and reads as two. Only `rt_halt` can be
        # one, and only its first arrival is read.
        class SoundClock
          # One place the processor reached: its kind (KINDS), the console's clock (the processor's
          # own
          # count of cycles, running on across frames from power-on) and the words kept with it.
          Arrival = Data.define(:kind, :cycle, :words)

          # What each label is, and the runtime places whose words are kept with its arrivals.
          Watch = Data.define(:kind, :places)

          WATCHED = {
            # The program's first instruction, before which nothing is the program's (#started?).
            "rt_boot" => Watch.new(:program_starts, []),
            # The first pass's end is served and the wake clock starts: the blanks that pass took.
            "rt_timer_start" => Watch.new(:clock_starts, [Runtime::Frame::FRAMES_TAKEN]),
            # The count of the line timer has been read: the lines since the clock's nought.
            "rt_timer_step_due_looked" => Watch.new(:look, [Runtime::DriverTimer::NOW]),
            "rt_timer_step_due_as_set_looked" => Watch.new(:look, [Runtime::DriverTimer::NOW]),
            "rt_timer_wake" => Watch.new(:wake, []), # one wake of the timer's begins
            "rt_timer_wake_done" => Watch.new(:wake_returns, []), # ...and is about to return
            "rt_sound_wake" => Watch.new(:blank_wake, []), # the wake of one blank begins
            "rt_sound_wake_done" => Watch.new(:blank_wake_returns, []),
            # A request with `now: true` is being stamped, and has been: the row stamped,
            # and the blank the row is counted from.
            "rt_sound_send_now" => Watch.new(:calling, []),
            "rt_sound_send_now_reading" => Watch.new(:count_reading, []), # ...the line counter read
            "rt_sound_send_now_read" => Watch.new(:count_read, []),
            "rt_sound_send_now_stamped" => Watch.new(:called, [Runtime::DriverTimer::CALL_ROW, Runtime::DriverTimer::END_FRAME]),
            "rt_sound_stopping" => Watch.new(:stopping, []), # the last pass's requests are played as the game stops...
            "rt_sound_stopping_done" => Watch.new(:stopping_returns, []),
            # The blank's wakes are about to be looked for, with whether the pass is ending, and
            # where a blank waits for its wake and the pass is not ending, the interrupt must serve
            # it.
            "rt_sound_blank_next" => Watch.new(:blank_looks, [Runtime::SoundClock::ENDING]),
            "rt_sound_blank_serving" => Watch.new(:blank_serving, [Runtime::SoundClock::ENDING]),
            # An interrupt is about to ask for its wakes: whether the game's code holds the player,
            # and
            # whether the first pass's end has been served.
            "rt_interrupt_timer_wakes" => Watch.new(:timer_irq, [Runtime::SoundClock::LOCK, Runtime::SoundClock::STARTED]),
            "rt_interrupt_blank_wakes" => Watch.new(:blank_irq, [Runtime::SoundClock::LOCK, Runtime::SoundClock::STARTED]),
            "rt_sound_log" => Watch.new(:entry, []), # an entry is put in the sound log
            "rt_wait_vblank" => Watch.new(:wait_begins, []), # the game's pass reaches its wait...
            "rt_wait_return" => Watch.new(:wait_over, []), # ...and the game's next pass begins
            "rt_halt" => Watch.new(:halt, []), # the game stops itself
            "rt_timer_song_kept" => Watch.new(:pass_logged, []) # a pass's count of entries has been kept
          }.freeze

          # What a game with no driver's timer is watched for, to check its slides and what it
          # logged in a pass the run stopped in: each blank, each frame's wake, each pass's wait
          # and its end, the game stopping, each entry of the sound log, and each sound asked for
          # `now: true`.
          FRAMES_WATCHED = WATCHED.slice("rt_interrupt_blank_wakes", "rt_sound_wake", "rt_sound_wake_done", "rt_wait_vblank",
                                         "rt_wait_return", "rt_halt", "rt_sound_log", "rt_boot")
                                  .merge(Runtime::SoundClock::HERE.to_h { |routine| [routine, Watch.new(:sound_called, [])] })
                                  .freeze

          INSTRUCTION_BYTES = 4 # An R3000 instruction, so the next one is this far on

          # +code+ is where each label of the program went (Places#code), +place+ the address of a
          # runtime place by its name, and +watched+ the labels watched. +first_instructions+ is the
          # program's first two, as its EXE holds them, which say when it has started; with none,
          # every arrival counts.
          def initialize(code, place, watched: WATCHED, first_instructions: nil)
            @watched = watched.filter_map { |label, watch| [code.fetch(label) & 0x1FFF_FFFF, watch] if code.key?(label) }.to_h
            @places = place
            @arrivals = []
            @counts = Hash.new(0)
            # The last arrival at each watched address the processor has not been seen to go past.
            @unconfirmed = {}
            @raises = []
            @spu_writes = []
            @first_instructions = first_instructions
            @started = first_instructions.nil? || @watched.values.none? { |watch| watch.kind == :program_starts }
          end

          # Every arrival so far, oldest first.
          attr_reader :arrivals

          # Raises where the program was never seen to start (#started?): every arrival was left out
          # as other code's, so a check of the sound would have nothing to hold it to, and pass.
          def refuse_unseen_start!
            return if @started

            raise RunComparison::CannotAnswer, "the program was never seen to start, so nothing of its sound could be checked"
          end

          # How many arrivals of +kind+ there have been.
          def count(kind) = @counts[kind]

          # Every interrupt of the blank's and of the line timer's the console raised so far, oldest
          # first (RubyPS1Emulator::Core::Raise), on the same clock as the arrivals.
          attr_reader :raises

          # Every write to the sound chip's registers the program made, as [register, value, clock],
          # oldest first. A console started from a disc runs its BIOS first, which sets the sound
          # chip up and plays its own start-up sound before the program's first instruction, so
          # writes made before that (#started?) are left out. Where the program was never seen to
          # start, every write is given.
          def spu_writes
            started = @arrivals.find { |arrival| arrival.kind == :program_starts } or return @spu_writes
            @spu_writes.drop_while { |_, _, clock| clock < started.cycle }
          end

          # What the emulator is told to watch: each address, with the RAM words kept at it, and the
          # instruction after each.
          def watches
            kept = @watched.to_h { |address, watch| [address, words_kept(address, watch)] }
            @watched.each_key { |address| kept[address + INSTRUCTION_BYTES] ||= [] }
            kept
          end

          # Reads what Core#take_arrivals gave: how many arrivals were dropped, and +records+
          # ([address, clock, word, word] each), oldest first. An order of arrivals with some lost
          # proves
          # nothing, so a drop stops the run.
          def read(dropped, records)
            if dropped.positive?
              raise RunComparison::CannotAnswer, "the emulator kept no more than a million arrivals of the sound routines and dropped " \
                                                 "#{dropped}; play fewer frames to check the order of the wakes"
            end

            records.each { |address, clock, *words| note_arrival(address & 0x1FFF_FFFF, clock, words) }
            self
          end

          # Reads what Core#take_spu_writes(timed: true) gave.
          def read_spu_writes(dropped, writes)
            if dropped.positive?
              raise RunComparison::CannotAnswer, "the emulator kept no more than a million writes to the sound chip and dropped " \
                                                 "#{dropped}; play fewer frames to check the order of the wakes"
            end

            @spu_writes.concat(writes)
            self
          end

          # Reads what Core#take_raises gave, as #read does the arrivals.
          def read_raises(dropped, raises)
            if dropped.positive?
              raise RunComparison::CannotAnswer, "the emulator kept no more than a million interrupts and dropped #{dropped}; " \
                                                 "play fewer frames to check the order of the wakes"
            end

            @raises.concat(raises)
            self
          end

          private

          # The RAM words kept with each arrival at +address+: the runtime's numbers it is watched
          # for, and at the program's start the two instructions there.
          def words_kept(address, watch)
            return [address, address + INSTRUCTION_BYTES] if watch.kind == :program_starts && @first_instructions

            watch.places.map { |name| @places.call(name) }
          end

          # Whether the program has started, as of an arrival at +watch+ with +words+ in RAM. The
          # console's BIOS runs code of its own from 80030000h, its shell, before it loads a
          # program from a disc (psx-spx, "BIOS Memory Map"), so a program loaded over those
          # addresses has its places passed before it is there. It has started when its entry point
          # is reached with its own instructions in it.
          def started?(watch, words)
            @started ||= watch.kind == :program_starts && words.first(2) == @first_instructions
          end

          # One record of the emulator's: an arrival at a watched +address+, the proof that the
          # instruction before it ran, or both.
          def note_arrival(address, clock, words)
            @unconfirmed.delete(address - INSTRUCTION_BYTES)
            watch = @watched[address] or return
            return unless started?(watch, words)

            take_back(@unconfirmed.delete(address))
            arrival = Arrival.new(watch.kind, clock, words.first(watch.places.size))
            @arrivals << arrival
            @counts[watch.kind] += 1
            @unconfirmed[address] = arrival
          end

          # Removes an arrival whose instruction never ran, where there is one.
          def take_back(arrival)
            return unless arrival

            @arrivals.delete_at(@arrivals.rindex { |kept| kept.equal?(arrival) })
            @counts[arrival.kind] -= 1
          end
        end
      end
    end
  end
end
