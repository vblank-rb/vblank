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
        # labels are kept in the cartridge's own code (Places#code), at no cost in bytes but one:
        # line interrupt's way out where it leaves a wake to the wait is a jump to the interrupt's
        # end, so that way has an instruction of its own to be told from the others.
        #
        # An arrival is stamped as the processor is about to run the instruction at its label, so a
        # label placed on an instruction that reads or writes something says when it is read or
        # written, and one placed after it says when the next instruction starts, which is later.
        class SoundClock
          # One place the processor reached, by its kind (KINDS) and the console's clock, in the
          # core's own count (seven to a cycle of the 68000, a line of the picture is 3420), running
          # on across frames from power-on.
          Arrival = Data.define(:kind, :cycle)

          # The labels that sit inside a routine only to be watched, which a profile does not take
          # for the start of a routine of its own (Diagnostics::TimeByRoutine).
          PROBE_LABELS = %w[rt_wait_vblank_over rt_music_wake_done rt_wakes_call_now rt_wakes_call_read rt_wakes_call_returns
                            rt_vblank_tick_begins rt_vblank_tick_over].freeze

          # What each routine reached is, to the order checks (WakeOrder).
          KINDS = {
            "rt_vblank_interrupt" => :blank, # the vertical interrupt is taken
            "rt_wakes_begin" => :clock_starts, # the first pass is shown and the wakes' clock starts
            "rt_clock_driver_line_seen" => :clock_line_seen, # the Z80 clock is told the counter's line
            "rt_clock_driver_published" => :batch_put_in, # a pass's requests are in the Z80's ring
            "rt_clock_driver_published_early" => :batch_put_in, # the same, for a queue applied part way through
            "rt_wakes_call_now" => :calling, # a sound asked `now: true` is about to start
            "rt_wakes_call_read" => :call_read, # a call reads the line it serves wakes up to
            "rt_wakes_call_returns" => :call_returns, # ...and has
            "rt_music_wake" => :wake, # one wake of the player begins
            "rt_music_wake_done" => :wake_returns, # that wake is about to return
            "rt_wakes_line_read" => :tick, # the line interrupt has read the beam's line
            "rt_wakes_line_reread" => :tick_again, # the same, after a wake it served
            "rt_wakes_line_defers" => :tick_defers, # the line interrupt leaves what is due to the wait
            "rt_wakes_boundary_defers" => :blank_defers, # the vertical interrupt leaves what is due to the wait
            "rt_wakes_pass_ends" => :wait_serves, # the wait plays the wakes the interrupts left it
            "rt_wakes_copy_serves" => :wait_serves, # ...the same, before a scene's tiles are copied
            "rt_wakes_copy_marks" => :wait_marked, # the pass is about to be marked as waiting again, after that copy
            "rt_wait_vblank" => :wait_begins, # the game's pass reaches its wait
            "rt_wait_vblank_ending" => :wait_marked, # the pass is about to be marked as waiting for its blank
            "rt_wakes_ending_clears" => :wait_unmarked, # the wait is about to stop being marked as waiting
            "rt_wait_vblank_over" => :wait_over, # the wait is over and the game's next pass begins
            "rt_halt" => :halt, # the game stops itself
            "rt_sound_pass_logged" => :pass_logged, # a pass's count of entries is being kept
            "rt_wakes_drain" => :requests_applied, # the game's requests of the pass are about to be applied
            "rt_wakes_publish_done" => :requests_applied_returns, # ...and have been
            "rt_wakes_blank_steps" => :frame_steps, # the frame's own steps (the voices' fades) begin...
            "rt_wakes_not_logged" => :frame_steps_return, # ...and are over
            "rt_sound_log_held" => :entry # an entry is put in the sound log
          }.freeze

          # What a game whose songs are stepped by the blanks is watched for, to check its slides:
          # each frame of the player is its wake, over where the voices' fades begin, and each
          # entry of the sound log.
          FRAME_KINDS = { "rt_music_frame" => :wake, "rt_sound_fades" => :wake_returns, "rt_sound_log" => :entry }.freeze

          # What a game whose blank interrupt moves the sound on is watched for, to know which
          # entries of the log it made and how often it moved the sound on: each blank, each
          # pass's wait and its end, the game stopping, each frame of the sound the interrupt
          # moves and the step itself, each entry, and each sound asked for `now: true`.
          BLANK_TICK_KINDS = { "rt_vblank_interrupt" => :blank, "rt_wait_vblank" => :wait_begins,
                               "rt_wait_vblank_over" => :wait_over, "rt_halt" => :halt,
                               "rt_vblank_tick_begins" => :blank_tick_begins, "rt_vblank_tick_over" => :blank_tick_over,
                               "rt_sound_tick" => :sound_step, "rt_sound_log" => :entry,
                               "rt_music_play_now" => :sound_called, "rt_music_play_from_list_now" => :sound_called,
                               "rt_sfx_play_now" => :sound_called }.freeze

          # The labels of +code+ (as in .new) at the game's writes of the music's volume, watched
          # with BLANK_TICK_KINDS: one a write, each on the instruction that stores the number.
          def self.level_write_kinds(code)
            code.keys.grep(/\.music_level_written#\d+\z/).to_h { |label| [label, :level_written] }
          end

          # +code+ is where each label of the cartridge went (Places#code), and +kinds+ the routines
          # watched.
          def initialize(code, kinds = KINDS)
            @kinds = kinds.filter_map { |label, kind| [code.fetch(label), kind] if code.key?(label) }.to_h
            @arrivals = []
            @counts = Hash.new(0)
            @sound_writes = []
          end

          # How many arrivals of +kind+ there have been.
          def count(kind) = @counts[kind]

          # Every arrival so far, oldest first.
          attr_reader :arrivals

          # Every write to the sound chips so far, as [chip, register, value, clock], oldest first,
          # on the same clock as the arrivals.
          attr_reader :sound_writes

          # The addresses the emulator is told to watch.
          def addresses = @kinds.keys

          # Reads what Core#take_arrivals gave: how many arrivals were dropped, and +records+
          # ([address, clock] each), oldest first. An order of arrivals with some lost proves
          # nothing, so a drop stops the run.
          def read(dropped, records)
            if dropped.positive?
              raise RunComparison::CannotAnswer, "the emulator kept no more than a million arrivals of the sound routines and dropped " \
                                  "#{dropped}; play fewer frames to check the order of the wakes"
            end

            records.each do |address, clock|
              kind = @kinds.fetch(address)
              @arrivals << Arrival.new(kind, clock)
              @counts[kind] += 1
            end
            self
          end

          # Reads what Core#take_sound_writes(timed: true) gave.
          def read_sound_writes(dropped, writes)
            if dropped.positive?
              raise RunComparison::CannotAnswer, "the emulator kept no more than a million writes to the sound chips and dropped " \
                                                 "#{dropped}; play fewer frames to check the order of the wakes"
            end

            @sound_writes.concat(writes)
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
