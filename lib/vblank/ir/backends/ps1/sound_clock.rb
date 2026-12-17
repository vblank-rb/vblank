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
            # An interrupt is about to ask for its wakes: whether the game's code holds the player,
            # and
            # whether the first pass's end has been served.
            "rt_interrupt_timer_wakes" => Watch.new(:timer_irq, [Runtime::SoundClock::LOCK, Runtime::SoundClock::STARTED]),
            "rt_interrupt_blank_wakes" => Watch.new(:blank_irq, [Runtime::SoundClock::LOCK, Runtime::SoundClock::STARTED]),
            "rt_sound_log" => Watch.new(:entry, []) # an entry is put in the sound log
          }.freeze

          # +code+ is where each label of the program went (Places#code), +place+ the address of a
          # runtime
          # place by its name.
          def initialize(code, place)
            @watched = WATCHED.filter_map { |label, watch| [code.fetch(label) & 0x1FFF_FFFF, watch] if code.key?(label) }.to_h
            @places = place
            @arrivals = []
          end

          # Every arrival so far, oldest first.
          attr_reader :arrivals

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
            end
            self
          end
        end
      end
    end
  end
end
