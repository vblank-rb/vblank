# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # Where the 68000 of a Genesis cartridge on its sound driver's timer reached the routines
        # that say when its sound was made, each with the console's clock as it was reached.
        #
        # Nothing is added to the cartridge to say so: a checked cartridge is the same bytes as the
        # shipped one. The emulator records the processor each time it is about to run the first
        # instruction of one of these labels (RubyGenesisEmulator::Core#watch_arrivals), and the
        # labels are kept in the cartridge's own code (Places#code) at no cost in bytes.
        class SoundClock
          # One place the processor reached, by its kind (KINDS) and the console's clock, in the
          # core's own count (seven to a cycle of the 68000, a line of the picture is 3420), running
          # on across frames from power-on.
          Arrival = Data.define(:kind, :cycle)

          # What each routine reached is, to the order checks (WakeOrder).
          KINDS = {
            "rt_vblank_interrupt" => :blank, # the vertical interrupt is taken
            "rt_wakes_begin" => :clock_starts, # the first pass is shown and the wakes' clock starts
            "rt_music_wake" => :wake, # one wake of the player begins
            "rt_music_wake_done" => :wake_returns, # that wake is about to return
            "rt_wait_vblank" => :wait_begins, # the game's pass reaches its wait
            "rt_wait_vblank_over" => :wait_over, # the wait is over and the game's next pass begins
            "rt_sound_log_held" => :entry # an entry is put in the sound log
          }.freeze

          # +code+ is where each label of the cartridge went (Places#code).
          def initialize(code)
            @kinds = KINDS.filter_map { |label, kind| [code.fetch(label), kind] if code.key?(label) }.to_h
            @arrivals = []
          end

          # Every arrival so far, oldest first.
          attr_reader :arrivals

          # The addresses the emulator is told to watch.
          def addresses = @kinds.keys

          # Reads +records+ (Core#take_arrivals: [address, clock] each), oldest first.
          def read(records)
            records.each { |address, clock| @arrivals << Arrival.new(@kinds.fetch(address), clock) }
            self
          end

          # The arrivals from the blank the wakes' clock started at: the interpreter's blank 1,
          # where its clock counts a frame and the first pass is shown (Runtime::Wakes#emit_begin).
          # The setting up before it takes frames of the console's time the interpreter does not
          # count. Empty until the clock has started.
          def counted_arrivals
            start = @arrivals.index { |arrival| arrival.kind == :clock_starts } or return []
            from = @arrivals[0...start].rindex { |arrival| arrival.kind == :blank } || start
            @arrivals.drop(from)
          end

          # The console's clock as each vertical interrupt was taken from the interpreter's blank 1
          # on.
          def blank_cycles = counted_arrivals.select { |arrival| arrival.kind == :blank }.map(&:cycle)

          # The console's clock as each entry of the sound log was made, in the order the log holds
          # them.
          def entry_cycles = @arrivals.select { |arrival| arrival.kind == :entry }.map(&:cycle)
        end
      end
    end
  end
end
