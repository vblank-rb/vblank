# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # Where the processor of a DOS program on its sound driver's timer reached the routines that
        # say when its sound was made, and what the machine's hardware did meanwhile, all on the
        # machine's own clock (RubyDOSEmulator::Core::CYCLES_A_SECOND a second, from power-on).
        #
        # Nothing is added to the program to say so: a checked program is the same bytes as the
        # shipped
        # one. The emulator records the processor each time it is about to run the instruction at
        # one of
        # the labels below (RubyDOSEmulator::Core#watch_arrivals), with the words of the data
        # segment
        # that say how the wake clock stood, and the labels take no bytes. It records the timer chip
        # raising IRQ 0 and the card's retrace beginning (Core#take_raises), and each write to the
        # AdLib (Core#take_opl_writes), each with the same clock.
        class SoundClock
          # One place the processor reached: its kind (WATCHED), the machine's clock as the
          # instruction
          # began, and the words kept with it.
          Arrival = Data.define(:kind, :cycle, :words)

          # What each label is, and the runtime places whose words are kept with its arrivals.
          Watch = Data.define(:kind, :places)

          WATCHED = {
            # The first pass's end is served and the wake clock starts, at the retrace that ends it.
            "rt_music_clock_starts" => Watch.new(:clock_starts, [Runtime::Frame::FRAMES_TAKEN]),
            # The timer's interrupt asks the player for its wakes: whether wakes play at all now,
            # and
            # whether a reader holds the pass (Runtime::Music::WAKES_HELD).
            "rt_music_timer_wake" => Watch.new(:tick, [Runtime::Music::WAKES_LIVE, Runtime::Music::WAKES_HELD]),
            "rt_music_timer_wake_frame" => Watch.new(:wake, []), # one wake of the interrupt's begins...
            "rt_music_timer_wake_framed" => Watch.new(:wake_returns, []), # ...and has played
            # A wake the pass's end plays: of a frame the interrupts did not play, and of the
            # stretch
            # between the frame's eighth tick and its retrace.
            "rt_music_pass_close_wake_frame" => Watch.new(:close_wake, []),
            "rt_music_pass_close_wake_framed" => Watch.new(:close_wake_returns, []),
            "rt_music_pass_close_late_frame" => Watch.new(:close_wake, []),
            "rt_music_pass_close_late_framed" => Watch.new(:close_wake_returns, []),
            "rt_music_pass_close_blank_frame" => Watch.new(:close_wake, []),
            "rt_music_pass_close_blank_framed" => Watch.new(:close_wake_returns, []),
            # The pass's close has turned interrupts off, with the frames the pass took and the
            # frames the interrupts have played; and it ends and lets them in.
            "rt_music_pass_close_shut" => Watch.new(:close_begins, [Runtime::Frame::FRAMES_TAKEN, Runtime::Music::FRAMES_DONE]),
            "rt_music_pass_close_done" => Watch.new(:close_ends, []),
            # A song started where the game asks for it (`this_frame: true`), and its first frame
            # played.
            "rt_music_start_here" => Watch.new(:here, []),
            "rt_music_play_now_done" => Watch.new(:here_returns, []),
            # What the pass asked for is played where it ends, among it the game's own sound.
            "rt_music_deliver_begins" => Watch.new(:deliver, []),
            "rt_music_deliver_ends" => Watch.new(:deliver_returns, []),
            # The timer chip's counter is read as the pass's wait ends, and the wake clock set from
            # it. Between a retrace beginning and that read only these may be reached: the poll loop
            # that sees it and the routine that reads the counter.
            "rt_retrace_seen" => Watch.new(:retrace_seen, []),
            "rt_music_mark_retrace" => Watch.new(:read_path, []),
            "rt_music_retrace_latched" => Watch.new(:retrace_latched, []),
            "rt_music_clock_set" => Watch.new(:clock_set, []),
            "rt_sound_log" => Watch.new(:entry, []) # an entry is put in the sound log
          }.freeze

          # +code_at+ is the linear address of the program's code segment, +labels+ every label of
          # the code by
          # its offset in it (Places#labels), +data_at+ the linear address of the data segment and
          # +place+ the
          # offset of a runtime place in it by its name.
          def initialize(code_at:, labels:, data_at:, place:)
            @watched = WATCHED.select { |label, _| labels.key?(label) }.transform_keys { |label| code_at + labels.fetch(label) }
            @words = @watched.transform_values { |watch| watch.places.map { |name| data_at + place.call(name) } }
            @arrivals = []
            @raises = []
            @opl_writes = []
          end

          # Every arrival so far, oldest first.
          attr_reader :arrivals

          # Every IRQ 0 the timer chip raised and every retrace the card began so far, oldest first
          # (RubyDOSEmulator::Core::Raise).
          attr_reader :raises

          # Every write to the AdLib, as [frame, register, value, clock], oldest first.
          attr_reader :opl_writes

          # What the emulator is told to watch: each address, with the linear addresses of the words
          # kept at it.
          def watches = @words

          # Adds what the emulator recorded (Core#take_arrivals).
          def read(dropped, records)
            refuse_dropped(dropped, "arrivals at the program's sound routines")
            records.each do |address, clock, first, second|
              watch = @watched.fetch(address)
              @arrivals << Arrival.new(kind: watch.kind, cycle: clock, words: [first, second].first(watch.places.size))
            end
          end

          # Adds what the emulator recorded (Core#take_raises).
          def read_raises(dropped, raised)
            refuse_dropped(dropped, "interrupts and retraces")
            @raises.concat(raised)
          end

          # Adds the writes to the AdLib the emulator logged (Core#take_opl_writes with timed).
          def read_opl_writes(writes) = @opl_writes.concat(writes)

          private

          def refuse_dropped(dropped, what)
            return if dropped.zero?

            raise RunComparison::CannotAnswer, "the emulator dropped #{dropped} records of #{what}, so the sound's timing cannot be held to the machine's clock"
          end
        end
      end
    end
  end
end
