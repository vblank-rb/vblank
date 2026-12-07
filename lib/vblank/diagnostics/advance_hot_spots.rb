# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Where the frames of a tape went on a Game Boy Advance cartridge that is already built: the
    # cartridge's own file is played in the emulator, so a long game is measured in seconds and not
    # after its whole build. `vblank profile game.gba --tape t.tape --frames 480..560` is this.
    #
    # Each frame asked for is played with the tape's buttons and reported by itself: how much of it
    # the game was awake, and the routines it spent that time in. The names of the routines come from
    # the file `vblank build` writes beside the cartridge (see RoutineMap); without one the frames
    # are still measured, and the report says which file to get.
    #
    # The readings are the time the processor spent at each address (see RubyGBAEmulator::Profile),
    # put against the routines' addresses. A routine kept in a scene's own set of the quick memory
    # shares its addresses with the sets of other scenes, so a name starting `set<number>:` is one
    # of the sets that could have been in, not a certainty.
    module AdvanceHotSpots
      # How many routines a frame's line, and the whole report's table, list.
      ROUTINES_KEPT = 6

      # One frame: its number, the buttons held, how much of it the game was awake (0.0 to 1.0) and
      # its busiest routines as [name, share of the frame's awake time].
      Reading = Data.define(:frame, :buttons, :awake_share, :routines)

      # Every frame read, and the routines over all of them.
      Result = Data.define(:readings, :routines, :named) do
        def busiest = readings.max_by { |reading| [reading.awake_share, -reading.frame] }
      end

      # Play +cartridge_path+ on the +tape+'s presses from power-on and read each of the +frames+.
      def self.read(cartridge_path, tape:, frames:)
        TapeProfile.refuse_unplayable!(tape, frames, keys: [], settle: nil)
        routines = RoutineMap.read(cartridge_path)
        buttons = TapeProfile.buttons_by_frame(tape, frames.end)
        probe = Emulator.probe(cartridge_path.to_s)
        begin
          (1...frames.begin).each { |frame| probe.step(1, keys: buttons[frame - 1] || []) }
          total = Hash.new(0)
          # An address keeps its routine for the whole run, so each is looked up once.
          names = Hash.new { |known, address| known[address] = routine_at(address, routines) }
          readings = frames.map do |frame|
            held = buttons[frame - 1] || []
            profile = probe.profile(frames: 1, keys: held)
            by_name = time_by_name(profile.cycles, names)
            by_name.each { |name, time| total[name] += time }
            Reading.new(frame: frame, buttons: held, awake_share: 1.0 - profile.idle_share,
                        routines: shares(by_name))
          end
          Result.new(readings: readings, routines: shares(total), named: !routines.nil?)
        ensure
          probe.close
        end
      end

      # The time at each address put under the name +names+ gives it (see routine_at).
      def self.time_by_name(cycles, names)
        by_name = Hash.new(0)
        cycles.each { |address, time| by_name[names[address]] += time }
        by_name
      end

      # The name of the routine that runs at +address+: one of the build's own where one holds it, then
      # one of a scene's sets, then where in the console it is.
      def self.routine_at(address, routines)
        if routines
          own = routines.find { |routine| !routine.name.start_with?("set") && routine.addresses.cover?(address) }
          return own.name if own

          set = routines.find { |routine| routine.addresses.cover?(address) }
          return set.name if set
        end
        address < 0x08000000 ? "memory in the console (no name known)" : "the cartridge (no name known)"
      end
      private_class_method :time_by_name, :routine_at

      # +by_name+'s busiest, as [name, share of all of it].
      def self.shares(by_name)
        all = by_name.values.sum
        return [] if all.zero?

        by_name.sort_by { |_, time| -time }.first(ROUTINES_KEPT).map { |name, time| [name, time.to_f / all] }
      end
      private_class_method :shares

      # The report, for a person.
      def self.render(result, out: $stdout, map_file: nil)
        first = result.readings.first.frame
        last = result.readings.last.frame
        busiest = result.busiest
        out.puts "Frames #{first} to #{last} of the tape. The busiest frame was #{busiest.frame}: the game was " \
                 "awake for #{percent(busiest.awake_share)} of it."
        out.puts "No names for the routines: there is no #{File.basename(map_file)} beside the cartridge. " \
                 "`vblank build` writes it." unless result.named
        result.readings.each do |reading|
          holding = reading.buttons.empty? ? "nothing held" : "holding #{reading.buttons.map(&:to_s).join(' + ').upcase}"
          out.puts "", "Frame #{reading.frame} (#{holding}): awake #{percent(reading.awake_share)}"
          out.puts "  #{list(reading.routines)}"
        end
        out.puts "", "Over all of them:"
        result.routines.each { |name, share| out.puts "  #{percent(share)} #{name}" }
      end

      def self.list(routines) = routines.map { |name, share| "#{percent(share)} #{name}" }.join(", ")
      def self.percent(share) = format("%.1f%%", share * 100)
      private_class_method :list, :percent
    end
  end
end
