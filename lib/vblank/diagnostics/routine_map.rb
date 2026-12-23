# frozen_string_literal: true

module VBlank
  module Diagnostics
    # The names of a cartridge's routines and where each runs, kept in a file beside the cartridge
    # (`game.gba` has `game.routines`), so a cartridge that is only a file can still be measured by
    # routine without building the game again.
    #
    # A routine kept in the console's quick memory runs from the copy made there as the game starts,
    # so its address cannot be found in the cartridge's bytes. Only the build knows it, and this is
    # how the build leaves it behind. A line is the routine's name, the first address it runs at and
    # the last, separated by tabs. A routine that lives in a scene's own set of the quick memory
    # shares its addresses with the sets of other scenes, so its name starts `set<number>:`.
    module RoutineMap
      # The file that holds the names of the routines of the cartridge at +cartridge_path+.
      def self.path_for(cartridge_path) = cartridge_path.to_s.sub(/\.[^.\/]*\z/, "") + ".routines"

      # One routine of the map: its +name+ and the +addresses+ it runs at.
      Routine = Data.define(:name, :addresses)

      # Write the map of a built cartridge +rom+ beside the file it was written to at +cartridge_path+.
      # A cartridge with no build record has no names to write, and nothing is written.
      def self.write(rom, cartridge_path)
        built = rom.built
        return unless built

        lines = built.routines.map { |name, span| line_for(name, span) }
        (built.scene_sets&.routines || {}).each do |number, set|
          set.each { |name, span| lines << line_for("set#{number}:#{name}", span) }
        end
        File.binwrite(path_for(cartridge_path), lines.join)
      end

      # The routines in the map beside +cartridge_path+, or nil where there is no such file.
      def self.read(cartridge_path)
        path = path_for(cartridge_path)
        return nil unless File.file?(path)

        File.readlines(path, chomp: true).filter_map do |line|
          name, first, last = line.split("\t")
          Routine.new(name: name, addresses: Integer(first, 10)..Integer(last, 10)) if last
        end
      end

      def self.line_for(name, span)
        last = span.exclude_end? ? span.end - 1 : span.end
        "#{name}\t#{span.begin}\t#{last}\n"
      end
      private_class_method :line_for
    end
  end
end
