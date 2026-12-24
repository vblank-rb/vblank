# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A breadth-first search from setup's locals through the objects they hold, that answers for many targets in turn.
    #
    # Each object it pops has its path noted, so a later target the search already passed is answered at once, and one it
    # has not reached continues the same search where it stopped. The search for each target alone starts from the
    # locals again, so asking for N objects costs N walks of the whole graph; this one costs one walk and the N lookups.
    #
    # A search holds what the graph was when it began. Where a part, a root or a local changes, a new search is made
    # (Places#forget_unreached).
    #
    # Method: breadth-first search, with its queue kept from one question to the next.
    class PathSearch
      # A queue entry: the +object+ to look at, and how it is reached, as a +parent+ entry and the +step+ from it. A start
      # (a local, a field of the builder) has no parent, and its +step+ is its whole path.
      Entry = Data.define(:object, :parent, :step)

      # +starts+ is [object, path] for each place the search begins; +later_starts+ are those it begins from only where
      # +starts+ lead to nothing more. +places+ lists an object's parts (Places#parts_to_search).
      def initialize(places, starts, later_starts)
        @places = places
        @phases = [starts, later_starts].map { |each| each.map { |object, path| Entry.new(object, nil, path) } }
        @seen = {}.compare_by_identity
        @queue = @phases.shift
        @entries = {}.compare_by_identity
      end

      # The steps to +target+ from a start, nearest first, or nil where none leads there.
      def path_to(target)
        pop_until(target) unless @entries.key?(target)
        entry = @entries[target]
        entry && path_of(entry)
      end

      # Can +object+ be given to the search as one more start, where that changes no answer but its
      # own? The search has gone over everything it can reach, none of that is +object+, and
      # +object+ never holds anything (a handle of the framework's, not a Hash or Array a walk may
      # fill after it is noted). A new search from the same starts and this one would answer every
      # other object the same.
      def adds_start_without_parts?(object)
        @queue.empty? && @phases.empty? && !@entries.key?(object) &&
          @places.never_holds_parts?(object)
      end

      # Answers +object+ by +path+, its start's.
      def add_start_without_parts(object, path)
        @entries[object] = Entry.new(object, nil, path)
      end

      private

      # Pops entries until +target+ is one, or no entry is left in any phase.
      def pop_until(target)
        loop do
          entry = next_entry or return
          next if @seen.key?(entry.object)

          @seen[entry.object] = true
          @entries[entry.object] ||= entry
          # The parts are queued before the answer is known, so the next target continues from here.
          queue_parts_of(entry)
          return if Places.same?(entry.object, target)
        end
      end

      # The next entry in line. Where the first phase has none, the next phase starts with a search of its own.
      def next_entry
        while @queue.empty?
          return nil if @phases.empty?

          @queue = @phases.shift
          @seen = {}.compare_by_identity
        end
        @queue.shift
      end

      def queue_parts_of(entry)
        @places.parts_to_search(entry.object).each { |step, part| @queue << Entry.new(part, entry, step) }
      end

      # The path of +entry+: its start's, then the step of each entry below it. Made when asked, not for each entry popped.
      def path_of(entry)
        steps = []
        while entry.parent
          steps.unshift(entry.step)
          entry = entry.parent
        end
        [*entry.step, *steps]
      end
    end
  end
end
