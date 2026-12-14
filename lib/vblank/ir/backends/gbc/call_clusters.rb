# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # The routines that call each other often, grouped to share a bank of the cartridge.
        #
        # A call within a bank is a plain CALL; a call into another goes through the runtime's far
        # call, many times the work (Pan Docs, "MBC5"; Runtime::Calls). Which routines share a bank
        # is the whole difference, and it is chosen here from how often each call is made rather
        # than from the order the routines were made in. That order changes whenever code is added
        # anywhere in the game, and a routine that moved away from its caller then cost a far call
        # on every pass, though nothing the pass runs had changed.
        #
        # ### How often a call is made
        #
        # Nothing is run, so it is ranked from the program: a routine no other calls runs once a
        # pass, and a call runs as often as the routine holding it, times the call's weight
        # (SM83#weigh_calls: more in a loop, less under a test, and next to nothing for code that
        # runs only as the game starts).
        #
        # ### How they are grouped
        #
        # The busiest call first, its caller's group and its routine's are joined, where the two
        # together still fit a bank. So the busy calls are settled before any quieter one is looked
        # at, and code that is seldom run can only take the room that is left. Among calls made
        # equally often, the pair taking the least room is joined first, which saves the most calls
        # for the bytes.
        class CallClusters
          # Routines that are to share a bank: their sections in the order they were made, +heat+
          # the busiest call inside them.
          Cluster = Data.define(:sections, :heat)

          Call = Data.define(:caller, :callee, :weight)

          # A group as it is being made: what is in it, the bytes that comes to, and the busiest
          # call inside it.
          Group = Struct.new(:members, :bytes, :heat)

          # +sections+ are the routines the linker is free to put in any bank; +bank_size+ what a
          # bank holds.
          def initialize(sections, bank_size:)
            @sections = sections
            @bank_size = bank_size
            @owner = sections.flat_map { |section| section.labels.keys.map { |label| [label, section] } }.to_h
            @calls = sections.flat_map { |section| calls_from(section) }
            @runs = runs_by_section
          end

          # The groups holding at least one call, the busiest first. A routine that shares no call
          # with another is in none.
          def clusters
            groups = @sections.to_h { |section| [section.name, Group.new([section], section.size, 0.0)] }
            calls_by_heat.each { |call, heat| join_groups(groups, call, heat) }
            order = @sections.each_with_index.to_h { |section, at| [section.name, at] }
            found = groups.values.uniq(&:object_id).select { |group| group.members.length > 1 }
            found = found.map { |group| Cluster.new(sections: group.members.sort_by { |s| order.fetch(s.name) }, heat: group.heat) }
            found.sort_by { |cluster| [-cluster.heat, order.fetch(cluster.sections.first.name)] }
          end

          private

          # The groups of +call+'s two routines made one, where that fits a bank. The smaller is
          # added to the bigger, so a routine changes groups only a few times however many join.
          def join_groups(groups, call, heat)
            kept = groups.fetch(call.caller.name)
            added = groups.fetch(call.callee.name)
            return if kept.equal?(added) || kept.bytes + added.bytes > @bank_size

            kept, added = added, kept if added.members.length > kept.members.length
            kept.members.concat(added.members)
            kept.bytes += added.bytes
            kept.heat = [kept.heat, added.heat, heat].max
            added.members.each { |section| groups[section.name] = kept }
          end

          # Each call between two of the sections, once a pair, with how often it is made, the
          # busiest first.
          def calls_by_heat
            made = Hash.new(0.0)
            @calls.each { |call| made[[call.caller.name, call.callee.name]] += call.weight }
            by_pair = @calls.uniq { |call| [call.caller.name, call.callee.name] }
            with_heat = by_pair.map do |call|
              [call, @runs.fetch(call.caller.name) * made.fetch([call.caller.name, call.callee.name])]
            end
            with_heat.sort_by.with_index { |(call, heat), at| [-heat, call.caller.size + call.callee.size, at] }
          end

          def calls_from(section)
            section.fixups.filter_map do |fixup|
              next unless fixup.kind == :call_in_view

              callee = @owner[fixup.label]
              Call.new(caller: section, callee: callee, weight: fixup.weight) if callee && !callee.equal?(section)
            end
          end

          # How many times a pass each section runs, by name: once where no other routine calls it,
          # else what its callers make of it. Worked out callers first, without recursion, so a long
          # chain of calls is no deeper than a short one. A routine that calls itself is refused
          # before anything is lowered; one caught in such a ring is never reached and runs once.
          def runs_by_section
            out_of = @calls.group_by { |call| call.caller.name }
            waiting = @calls.each_with_object(Hash.new(0)) { |call, into| into[call.callee.name] += 1 }
            runs = @sections.to_h { |section| [section.name, waiting.key?(section.name) ? 0.0 : 1.0] }
            ready = @sections.map(&:name).reject { |name| waiting.key?(name) }
            until ready.empty?
              name = ready.pop
              out_of.fetch(name, []).each do |call|
                into = call.callee.name
                runs[into] += runs[name] * call.weight
                ready << into if (waiting[into] -= 1).zero?
              end
            end
            runs.transform_values { |count| count.zero? ? 1.0 : count }
          end
        end
      end
    end
  end
end
