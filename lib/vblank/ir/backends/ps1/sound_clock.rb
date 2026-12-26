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
        class SoundClock
          # One place the processor reached: its kind (KINDS), the console's clock (the processor's
          # own
          # count of cycles, running on across frames from power-on) and the words kept with it.
          Arrival = Data.define(:kind, :cycle, :words)

          # What each label is, and the runtime places whose words are kept with its arrivals.
          Watch = Data.define(:kind, :places)

          WATCHED = {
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
                                         "rt_wait_return", "rt_halt", "rt_sound_log")
                                  .merge(Runtime::SoundClock::HERE.to_h { |routine| [routine, Watch.new(:sound_called, [])] })
                                  .freeze

          # +code+ is where each label of the program went (Places#code), +place+ the address of a
          # runtime place by its name, and +watched+ the labels watched.
          def initialize(code, place, watched: WATCHED)
            @watched = watched.filter_map { |label, watch| [code.fetch(label) & 0x1FFF_FFFF, watch] if code.key?(label) }.to_h
            @places = place
            @arrivals = []
            @counts = Hash.new(0)
            @raises = []
            @spu_writes = []
          end

          # Every arrival so far, oldest first.
          attr_reader :arrivals

          # How many arrivals of +kind+ there have been.
          def count(kind) = @counts[kind]

          # Every interrupt of the blank's and of the line timer's the console raised so far, oldest
          # first (RubyPS1Emulator::Core::Raise), on the same clock as the arrivals.
          attr_reader :raises

          # Every write to the sound chip's registers, as [register, value, clock], oldest first.
          attr_reader :spu_writes

          # What the emulator is told to watch: each address, with the RAM words kept at it.
          def watches = @watched.transform_values { |watch| watch.places.map { |name| @places.call(name) } }

          # Reads what Core#take_arrivals gave: how many arrivals were dropped, and +records+
          # ([address, clock, word, word] each), oldest first. An order of arrivals with some lost
          # proves
          # nothing, so a drop stops the run.
          def read(dropped, records)
            if dropped.positive?
              raise RunComparison::CannotAnswer, "the emulator kept no more than a million arrivals of the sound routines and dropped " \
                                                 "#{dropped}; play fewer frames to check the order of the wakes"
            end

            records.each do |address, clock, *words|
              watch = @watched.fetch(address & 0x1FFF_FFFF)
              @arrivals << Arrival.new(watch.kind, clock, words.first(watch.places.size))
              @counts[watch.kind] += 1
            end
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
        end
      end
    end
  end
end
