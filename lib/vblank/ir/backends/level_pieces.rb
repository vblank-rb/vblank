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
      # scene's own section, and uses what the names in it lead to: its code, its tables and its art
      # are all found from those names, with nothing listed by hand.
      #
      # What stays in memory is what the code that runs whatever level is up reaches, and what every
      # level uses, where a copy would save nothing. What some levels use and not all goes into
      # each of them, a copy in each, as the consoles' games put whatever a level needed into its
      # own file: storage is free beside memory.
      #
      # A level loaded over the code that called it could not return to it. So an entry that can be
      # reached while another level runs, by any chain of names, is no level, and it stays with what
      # it reaches. A chain through the +main+ routine does not count: only the start of the program
      # calls it. A scene kept in memory is no level: it has no say in what every level uses, and
      # what it uses stays in memory with it.
      module LevelPieces
        # +resident+ is what is always in memory, and +levels+ each level's sections by the name of
        # its entry, a section in more than one of them where each has a copy. Both keep the order
        # the sections came in.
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
        # section is that level's unless another level uses it too, and then it stays, since code
        # in memory names it at one address.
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
            called_into = entries_reached_while_level_runs(entries, shared, interrupting)
            reached = reach(pinned + claims.keys)
            levels = (entries - called_into - pinned).select { |entry| reached.key?(entry) }
            always = reach(pinned + called_into, stops_at: levels) { |_, to| !levels.include?(claims[to]) }
            used = levels.to_h do |entry|
              starts = [entry, *claims.select { |_, claimant| claimant == entry }.keys]
              [entry, reach(starts, stops_at: shared + (levels - [entry]))]
            end
            copied = sections_copied_into_levels(reached, always, used, claims: claims)
            per_level = levels.to_h do |entry|
              [entry, names_of_sections { |name| copied.key?(name) && used.fetch(entry).key?(name) }]
            end
            Split.new(resident: names_of_sections { |name| !copied.key?(name) }, levels: per_level)
          end

          private

          # The entries another entry leads to, or an interrupting routine does.
          def entries_reached_while_level_runs(entries, shared, interrupting)
            looping = entries.to_h { |entry| [entry, reach([entry], stops_at: shared)] }
            interrupted = reach(interrupting, stops_at: shared)
            entries.select do |entry|
              interrupted.key?(entry) || looping.any? { |other, found| other != entry && found.key?(entry) }
            end
          end

          # The sections that go into levels, as a Hash: of those +reached+ and not in +always+,
          # each that some of the levels of +used+ use and not all of them. With one level, what it
          # alone uses is its own. Then any section in memory that names one of these keeps it in
          # memory too, unless the name is a claimed section's, read only while its level is up.
          def sections_copied_into_levels(reached, always, used, claims: claims)
            copied = @named.keys.select do |name|
              users = used.each_value.count { |found| found.key?(name) }
              reached.key?(name) && !always.key?(name) && users.positive? && (users < used.size || used.size == 1) &&
                !(claims.key?(name) && users > 1)
            end.to_h { |name| [name, true] }
            kept = reach(@named.keys.reject { |name| copied.key?(name) }, stops_at: used.keys) do |_, to|
              !(claims.key?(to) && copied.key?(to))
            end
            copied.except(*kept.keys)
          end

          # Every section reached from +starts+ by the names in them, as a Hash. The walk does not
          # go into +stops_at+. A block is asked of each name, from one section to another, whether
          # the walk follows it.
          def reach(starts, stops_at: [])
            found = {}
            waiting = starts.dup
            until waiting.empty?
              name = waiting.pop
              next if found.key?(name)

              found[name] = true
              onward = @named.fetch(name) - stops_at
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
