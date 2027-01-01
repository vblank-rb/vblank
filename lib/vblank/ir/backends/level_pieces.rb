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
          # The entries of the smallest levels that can stay in memory in +spare+ bytes, the
          # smallest first. Memory has room for the biggest level whatever else, so what is left
          # over is best given to the small ones, a pause screen or a menu, which then do not push a
          # big one out.
          def small_levels(spare)
            size_of = levels.transform_values { |sections| sections.sum(&:size) }
            biggest = size_of.max_by { |_, size| size }&.first
            size_of.except(biggest).sort_by { |_, size| size }.take_while { |_, size| (spare -= size) >= 0 }.map(&:first)
          end
        end

        # +sections+ split into a Split. +entries+ names the sections levels may start at, and
        # +pinned+ every section that stays whatever reaches it: the one the program starts in, and
        # any the console cannot read again later.
        #
        # +shared+ names the routines in memory that work for whichever level is up, the main
        # routine among them: a level that calls one does not, by that, use what it names.
        # +interrupting+ names the routines that can run in the middle of a level's code, as a
        # timer's handler does, so what they reach can be no level.
        #
        # +claims+ is sections that code in memory names but reads only while one level is up, each
        # with that level's entry: the placing of a scene's sprites names their pictures, and places
        # them only while the scene runs. Names alone cannot tell, so the caller says. A claimed
        # section is that level's unless another level reaches it too.
        def self.split(sections, entries:, shared:, pinned:, claims: {}, interrupting: [])
          Graph.new(sections).split(entries: entries, shared: shared, pinned: pinned, claims: claims,
                                    interrupting: interrupting)
        end

        # Which sections each section names.
        class Graph
          def initialize(sections)
            @sections = sections
            home = sections.each_with_object({}) { |section, map| section.labels.each_key { |label| map[label] = section.name } }
            @named = sections.to_h { |section| [section.name, section.fixups.filter_map { |fixup| home[fixup.label] }.uniq] }
          end

          def split(entries:, shared:, pinned:, claims:, interrupting:)
            reached = reach(pinned + claims.keys)
            looping = entries.to_h { |entry| [entry, reach([entry], stops_at: shared)] }
            interrupted = reach(interrupting, stops_at: shared)
            called_into = entries.select do |entry|
              interrupted.key?(entry) || looping.any? { |other, found| other != entry && found.key?(entry) }
            end
            kept = reach(called_into, stops_at: shared)
            levels = (entries - called_into - pinned).select { |entry| reached.key?(entry) }.to_h do |entry|
              elsewhere = looping.except(entry).values.inject({}, :merge)
              others = claims.reject { |_, claimant| claimant == entry }.keys
              without = reach(pinned + others, without: entry) { |from, to| claims[to] != entry || elsewhere.key?(from) }
              [entry, names_of_sections { |name| reached.key?(name) && !without.key?(name) && !kept.key?(name) }]
            end
            owned = levels.values.flatten.to_h { |section| [section.name, true] }
            Split.new(resident: names_of_sections { |name| !owned.key?(name) }, levels: levels)
          end

          private

          # Every section reached from +starts+ by the names in them, as a Hash. The walk does not
          # go into +stops_at+, and goes as if the section +without+ were not there. A block is
          # asked of each name, from one section to another, whether the walk follows it.
          def reach(starts, stops_at: [], without: nil)
            found = {}
            waiting = starts - [without]
            until waiting.empty?
              name = waiting.pop
              next if found.key?(name)

              found[name] = true
              onward = @named.fetch(name) - stops_at - [without]
              waiting.concat(block_given? ? onward.select { |to| yield(name, to) } : onward)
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
