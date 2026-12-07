# frozen_string_literal: true

module VBlank
  module IR
    # What a kept copy's life looks like, for a lowering to choose where it lives: in no memory at all, in a
    # register, in a slot shared with others, or in a slot of its own.
    #
    # The answer is the same for every console, since it is read off the program: which routine sets a copy,
    # which read it, and whether a call or a wait comes between its first line and its last. Where each kind of
    # copy goes is the lowering's to decide.
    #
    # A copy's #life is one of:
    #
    # - +:never_named+, which no line names, so it needs no place;
    # - +:between_lines+, set and last read in one routine with no call and no wait between, so no routine and no
    #   frame runs while it is alive, and it can live in a register;
    # - +:across_call+, set and last read in one routine with a call between: what the call runs can run while it
    #   is alive;
    # - +:across_wait+, the same with a wait for the next frame between and no call: a timer's handler or the
    #   console's own interrupts run in the wait;
    # - +:across_routines+, named by more than one routine, one setting it and another reading it (an argument
    #   handed to a callee, a result handed back, or a number kept for later), so it must survive the call;
    # - +:not_plain+, which is not set before each of its reads in one list of lines, or is named by a handler or
    #   by more than a plain set and read: nothing is proven of it.
    module Liveness
      # The life of the variable +name+, and the routines that name it (nil stands for the main flow).
      Reading = Data.define(:name, :life, :routines)

      module_function

      # The Reading of each of +names+ in +program+. +outside+ is UnneededCopies.names_outside_main_flow's answer:
      # the names a timer's handler or a bend uses, whose lines run between any two lines.
      def of(program, names, outside)
        return names.to_h { |name| [name, Reading.new(name: name, life: :not_plain, routines: [])] } if outside.nil?

        scan = SharedSlots::Scan.new(names.to_set - outside)
        scan.run(program)
        names.to_h { |name| [name, reading_of(scan, name, outside)] }
      end

      # The routines that can run inside +name+, a routine of +program+, however deep its calls go.
      def calls_inside(program, name) = SharedSlots::Nesting.of(program).inside(name).to_a

      def reading_of(scan, name, outside)
        mentions = scan.mentions_of(name)
        routines = mentions.map(&:group).uniq
        life =
          if outside.include?(name) then :not_plain
          elsif mentions.empty? then :never_named
          elsif routines.size > 1 then :across_routines
          elsif scan.refused?(name) || !scan.plain_start?(name) then :not_plain
          else life_inside_one_routine(scan, name, routines.first)
          end
        Reading.new(name: name, life: life, routines: routines)
      end

      def life_inside_one_routine(scan, name, routine)
        first, last = scan.stretch_of(name)
        between = scan.breaks.select { |stop| stop.group == routine && stop.position > first && stop.position < last }
        if between.empty? then :between_lines
        elsif between.any? { |stop| stop.kind == :call } then :across_call
        else :across_wait
        end
      end
    end
  end
end
