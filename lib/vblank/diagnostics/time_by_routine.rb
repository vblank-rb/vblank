# frozen_string_literal: true

module VBlank
  module Diagnostics
    # A frame's time, by routine, for a console whose emulator adds up the time each instruction took
    # by the address it started at (Core#take_processor_time on the Super Nintendo and the Genesis).
    # Every address is in a routine: one of the game's, which +routine_at+ names, or the runtime's,
    # found by the label before it. +waits+ matches the runtime's labels that are only waiting for
    # the screen: time there is time the game had to spare, and the fewest lines of it in any frame
    # is how near that frame came to running over.
    class TimeByRoutine
      # One routine and its share of all the time measured, from 0 to 1.
      Spent = Data.define(:routine, :share)

      # How much of the time went on waiting, the fewest lines any frame had to spare, and the
      # routines by share, the game's and the runtime's apart. +fewest_lines_spare+ is whole lines,
      # rounded down, for a person; +fewest_lines_spare_unrounded+ is the same frame's spare time
      # with the part of a line kept, for a test that subtracts two readings: each rounded reading
      # is up to a line under the time, so their difference can move a line when nothing it
      # measures changed.
      Report = Data.define(:idle_share, :fewest_lines_spare, :fewest_lines_spare_unrounded, :game, :runtime)

      # Only the Advance's profile can put a button down as the measured frames begin.
      def self.refuse_press!(press, console)
        return if press.empty?

        raise ArgumentError, "A #{console} profile cannot press a button as the measuring starts yet. To fix this, leave " \
                             "out --press. To press a button on a given frame, give a tape of presses (--tape)."
      end

      # Only the Advance's build keeps where each line of a routine is (Diagnostics::RoutineLines).
      # The others name each routine's time, and with a tape each frame's.
      def self.refuse_lines!(lines, console)
        return if lines.nil?

        raise ArgumentError, "A #{console} profile cannot show the lines of a routine yet. A Game Boy Advance profile " \
                             "can. To fix this, remove lines: (--lines). The profile still names the time of each routine."
      end

      # +code+ is a build's labels and their addresses, and +line+ how much of the emulator's count a
      # line of the picture takes. +game_labels+ matches the labels of the game's own code, for a
      # build that keeps no record of it to give +routine_at+. +probes+ are labels that only mark a
      # place for a test to watch the processor reach: they cost no bytes and start no routine, so
      # the time after one is still its routine's.
      def initialize(code:, waits:, line:, routine_at: ->(_) {}, game_labels: nil, probes: [])
        @labels = code.reject { |label, _| probes.include?(label) }.map { |label, address| [address, label] }.sort
        @starts = @labels.map(&:first)
        @waits = waits
        @line = line
        @routine_at = game_labels ? game_label_at(game_labels) : routine_at
      end

      # +by_frame+ is what the emulator counted in each frame.
      def report(by_frame)
        game = Hash.new(0)
        runtime = Hash.new(0)
        by_frame.each do |spent|
          spent.each do |address, time|
            routine = @routine_at.call(address)
            routine ? game[routine] += time : runtime[label_before(address)] += time
          end
        end
        total = (game.values.sum + runtime.values.sum).to_f
        waiting = runtime.select { |label, _| label.match?(@waits) }
        fewest = by_frame.map { |spent| lines_spare(spent) }.min
        Report.new(idle_share: waiting.values.sum / total, fewest_lines_spare: fewest&.floor, fewest_lines_spare_unrounded: fewest,
                   game: by_share(game, total), runtime: by_share(runtime.except(*waiting.keys), total))
      end

      # The report's routines, for a person.
      def self.render(report, out:)
        { "Your routines" => report.game, "The runtime" => report.runtime }.each do |heading, spent|
          next if spent.empty?

          out.puts "", "#{heading}:"
          spent.first(12).each { |row| out.puts format("  %5.1f%%  %s", row.share * 100, row.routine) }
        end
      end

      private

      # A label inside a routine, as a lowering names the places its loops and tests jump to: the
      # routine, what the place is, and a count ("main.end_if#7").
      PLACE_IN_ROUTINE = /\.\w+#\d+\z/

      # The routine an address is in, by the label before it. A routine's time is all under its own
      # name, never under the places inside it: a game loop has hundreds of those, and listed one
      # by one each is too small to show, so most of a pass went unlisted.
      def game_label_at(game_labels)
        lambda do |address|
          label = label_before(address)
          label.sub(PLACE_IN_ROUTINE, "") if label.match?(game_labels)
        end
      end

      # The lines a frame's time +spent+ waited through, with the part of a line kept.
      def lines_spare(spent)
        spent.sum { |address, time| !@routine_at.call(address) && label_before(address).match?(@waits) ? time : 0 }.fdiv(@line)
      end

      def by_share(time_by_routine, total)
        time_by_routine.sort_by { |_, time| -time }.map { |routine, time| Spent.new(routine: routine, share: time / total) }
      end

      def label_before(address)
        at = (@starts.bsearch_index { |start| start > address } || @starts.length) - 1
        at.negative? ? "somewhere with no label" : @labels[at][1]
      end
    end
  end
end
