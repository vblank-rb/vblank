# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # Which pieces of a program stay in memory all the time, and which belong to one level and can
      # be read from storage as it starts, for a console that loads its program into memory. The
      # consoles' own games did this with overlays: a level's code and data in a file of their own,
      # linked to run at an address every level shares, and read over the last level's (psx-spx,
      # "CDROM Controller").
      #
      # It knows only what an assembler's sections name (Sections). A level starts at its +entry+, a
      # scene's own section. A section belongs to that level when the program reaches it only
      # through that entry, so its code, its tables and its art are all found from the names in
      # them, with nothing listed by hand.
      #
      # A level loaded over the code that called it could not return to it. So an entry that can be
      # reached while another level runs, by any chain of names, is no level, and it stays with what
      # it reaches. A chain through the +main+ routine does not count: only the start of the program
      # calls it.
      module LevelPieces
        # +resident+ is what is always in memory, and +levels+ each level's sections by the name of
        # its entry. Both keep the order the sections came in.
        Split = Data.define(:resident, :levels) do
          # This split with the smallest levels kept in memory, as many as fit in +spare+ bytes.
          # Memory has room for the biggest level whatever else, so what is left over is best given
          # to the small ones, a pause screen or a menu, which then do not push a big one out.
          def keeping_small_levels(spare)
            size_of = levels.transform_values { |sections| sections.sum(&:size) }
            biggest = size_of.max_by { |_, size| size }&.first
            kept = size_of.except(biggest).sort_by { |_, size| size }.take_while { |_, size| (spare -= size) >= 0 }.map(&:first)
            with(resident: resident + levels.values_at(*kept).flatten, levels: levels.except(*kept))
          end
        end

        # +sections+ split into a Split. +entries+ names the sections levels may start at, +main+
        # the main routine's, and +pinned+ every section that stays whatever reaches it: the one the
        # program starts in, and any the console cannot read again later.
        def self.split(sections, entries:, main:, pinned:)
          Graph.new(sections).split(entries: entries, main: main, pinned: pinned)
        end

        # Which sections each section names.
        class Graph
          def initialize(sections)
            @sections = sections
            home = sections.each_with_object({}) { |section, map| section.labels.each_key { |label| map[label] = section.name } }
            @named = sections.to_h { |section| [section.name, section.fixups.filter_map { |fixup| home[fixup.label] }.uniq] }
          end

          def split(entries:, main:, pinned:)
            reached = reach(pinned)
            looping = entries.to_h { |entry| [entry, reach([entry], stops_at: main)] }
            called_into = entries.select { |entry| looping.any? { |other, found| other != entry && found.key?(entry) } }
            kept = reach(called_into, stops_at: main)
            levels = (entries - called_into - pinned).select { |entry| reached.key?(entry) }.to_h do |entry|
              without = reach(pinned, without: entry)
              [entry, names_of_sections { |name| reached.key?(name) && !without.key?(name) && !kept.key?(name) }]
            end
            owned = levels.values.flatten.to_h { |section| [section.name, true] }
            Split.new(resident: names_of_sections { |name| !owned.key?(name) }, levels: levels)
          end

          private

          # Every section reached from +starts+ by the names in them, as a Hash. The walk does not
          # go into +stops_at+, and goes as if the section +without+ were not there.
          def reach(starts, stops_at: nil, without: nil)
            found = {}
            waiting = starts - [without]
            until waiting.empty?
              name = waiting.pop
              next if found.key?(name)

              found[name] = true
              waiting.concat(@named.fetch(name) - [stops_at, without])
            end
            found
          end

          def names_of_sections = @sections.select { |section| yield(section.name) }
        end
        private_constant :Graph
      end
    end
  end
end
