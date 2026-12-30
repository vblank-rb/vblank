# frozen_string_literal: true

module VBlank
  module Messages
    # What a build did, told to the log (VBlank.logger) at the info level: a line as each phase
    # ends, with the time it took. VBLANK_LOG=info shows them. The phases are the ones the progress
    # shows, so the log and the window name them alike.
    #
    #     [build] setup 6.1 s
    #     [build] Checking for mistakes 1.2 s
    #
    # It is a progress itself, put around the one the build was handed (.around), which is told
    # everything as before.
    #
    # ### Parts of a phase
    #
    # Some work has no phase of its own: the walk of the per-frame code happens as setup runs, and
    # the data pack is unpacked there too. Each adds its time as it goes (.timed), and a build that
    # reads a game several times adds it all up, so there is one line for each part, written as
    # its phase ends. Where the per-frame code was walked while the game was read, the reading's own
    # line is "setup", with the walk's time taken off. The data pack's lines are inside that time.
    class PhaseLog < Progress
      READING_PHASE = "Reading game" # The phase a build reads the game in
      WALK = "per-frame walk"
      OPEN = :vblank_phase_log_open # Thread variable: the PhaseLog whose phase is open

      # What a build's record calls a phase the game or an effect pack of its own names: the record
      # holds VBlank's words and none of the game's.
      GAME_PHASE = "named by the game"

      # The time a phase, or a part of one, took.
      Took = Data.define(:seconds, :cpu_seconds)
      NO_TIME = Took.new(0, 0)

      # +progress+ with its phases logged, or as it is where neither the log takes info lines nor
      # a build's record is open (BuildStats), or it logs them already.
      def self.around(progress)
        return progress if progress.is_a?(PhaseLog) || !(VBlank.logger.info? || BuildStats.current)

        new(progress)
      end

      # Runs the block, adding the time it takes to the part +label+ of the phase that is open.
      # Where no phase is being logged the block just runs.
      def self.timed(label, &)
        open = Thread.current.thread_variable_get(OPEN)
        open ? open.time_part(label, &) : yield
      end

      # Has the open phase write "+label+ +words+" as it ends; a later note of the same label
      # takes its place.
      def self.add_note(label, words)
        Thread.current.thread_variable_get(OPEN)&.note(label, words)
      end

      def initialize(progress, clock: Process)
        super()
        @progress = progress
        @clock = clock
        @name = nil
      end

      def step(name)
        write_phase
        @name = name
        @recorded_name = recorded_name(name, caller_locations(1, 1).first) if BuildStats.current
        @began = now
        @began_cpu = cpu
        BuildStats.current&.step_started(@recorded_name)
        @parts = {}
        @notes = {}
        @timing_part = false
        # A build can build another part way through a phase: the outer log's phase is open again
        # when the inner one's ends.
        @outer = Thread.current.thread_variable_get(OPEN)
        Thread.current.thread_variable_set(OPEN, self)
        @progress.step(name)
      end

      # ::timed, on the log whose phase is open. A part inside another is the outer part's time.
      def time_part(label)
        return yield if @timing_part

        began = now
        began_cpu = cpu
        begin
          @timing_part = true
          yield
        ensure
          @timing_part = false
          sofar = @parts.fetch(label, NO_TIME)
          @parts[label] = Took.new(sofar.seconds + now - began, sofar.cpu_seconds + cpu - began_cpu)
        end
      end

      # ::add_note, on the log whose phase is open.
      def note(label, words) = @notes[label] = words

      def done
        write_phase
        @progress.done
      end

      def report_count(done, total, name = nil) = @progress.report_count(done, total, name)
      def tick(&label) = @progress.tick(&label)
      def show_detail(text) = @progress.show_detail(text)
      def interrupt(&) = @progress.interrupt(&)
      def begin_inner_phase(name) = @progress.begin_inner_phase(name)

      def as_one_line(name)
        step(name)
        Folded.new(self)
      end

      private

      def now = @clock.clock_gettime(Process::CLOCK_MONOTONIC)
      # Only a build's record wants it.
      def cpu = BuildStats.current ? BuildStats.cpu_seconds_with_children : 0

      # The record's name for the phase +name+, begun by the line +caller+ names.
      def recorded_name(name, caller) = caller.path.start_with?("#{VBlank.root}/lib/") ? name : GAME_PHASE

      # The lines of the phase that is open, if one is: its parts, its notes, then itself.
      def write_phase
        return unless @name

        took = Took.new(now - @began, cpu - @began_cpu)
        Thread.current.thread_variable_set(OPEN, @outer)
        @parts.each { |label, part| write_time(label, part) }
        @notes.each { |label, words| VBlank.logger.info("build") { "#{label} #{words}" } }
        walked = @parts[WALK] if @name == READING_PHASE
        rest = Took.new(took.seconds - walked.seconds, took.cpu_seconds - walked.cpu_seconds) if walked
        write_time(walked ? "setup" : @name, rest || took, recorded: walked ? "setup" : @recorded_name)
        @name = nil
      end

      def write_time(label, took, recorded: label)
        VBlank.logger.info("build") { format("%s %.1f s", label, took.seconds) }
        BuildStats.current&.add_step(recorded, took.seconds, took.cpu_seconds)
      end
    end
  end
end
