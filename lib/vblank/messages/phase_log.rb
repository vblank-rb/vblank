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

      # +progress+ with its phases logged, or as it is where the log leaves info lines out, or
      # logs them already.
      def self.around(progress)
        return progress if progress.is_a?(PhaseLog) || !VBlank.logger.info?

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
        @began = now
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
        begin
          @timing_part = true
          yield
        ensure
          @timing_part = false
          @parts[label] = @parts.fetch(label, 0) + now - began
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

      # The lines of the phase that is open, if one is: its parts, its notes, then itself.
      def write_phase
        return unless @name

        took = now - @began
        Thread.current.thread_variable_set(OPEN, @outer)
        @parts.each { |label, seconds| write_time(label, seconds) }
        @notes.each { |label, words| VBlank.logger.info("build") { "#{label} #{words}" } }
        walked = @parts[WALK] if @name == READING_PHASE
        write_time(walked ? "setup" : @name, walked ? took - walked : took)
        @name = nil
      end

      def write_time(label, seconds) = VBlank.logger.info("build") { format("%s %.1f s", label, seconds) }
    end
  end
end
