# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # What a cartridge lowering does to give the numbers needed only for a moment one place
      # between them (IR::ScratchSlots), written once for each console that does it.
      #
      # Mixed into a lowering beside ControlFlow, and after it, so that #keep_turn_number is this
      # one. The lowering keeps its own variables and loop numbers where its console keeps them: it
      # asks #shared_variable_places which names need no place of their own, then, with the others
      # placed, gives each of those the place of its holder (#alias_shared_places). Its
      # #keep_local takes a +label:+, and numbers kept with the same label have one place.
      #
      # A place two numbers share holds only the one written last, so the checked run of such a
      # lowering leaves their names out of its comparison (Compared).
      module SharedPlaces
        # The variables whose place another of the build's own numbers has too.
        attr_reader :sharing_variables

        # The count and the limit of the loop +node+, in one place for every loop that can never
        # be running at once with another.
        def keep_turn_number(node, what)
          place = shared_loop_places[node]
          return keep_local(what) if place.nil?

          keep_local(what, label: "the game's number of a loop's #{what} #{place}")
        end

        private

        # Whether this build shares places at all.
        def shares_places? = true

        def shared_loop_places
          @shared_loop_places ||=
            if shares_places?
              apart = @plan.routines_reentered_at_frame_boundary
              ScratchSlots.loop_places(@program, apart_in: apart)
            else
              {}
            end
        end

        # The build's own numbers among +names+ that share the place of another, {name => the name
        # whose place it takes}, only names the block answers alike, the bytes a place takes. A
        # number read as a pass ends, after the lines that name it, keeps its own.
        def shared_variable_places(names, &bytes)
          return {} unless shares_places?

          ScratchSlots.variable_places(@program, names, apart: @plan.names_read_at_pass_end, &bytes)
        end

        # Each name of +shared+ (#shared_variable_places) given the place of its holder, which
        # must have one by now.
        def alias_shared_places(shared)
          shared.each { |name, holder| @variables[name] = @variables.fetch(holder) }
          @sharing_variables = (shared.keys + shared.values).to_set
        end

        # Mixed into the checked run of a lowering that shares places, after CartridgeCheck. Its
        # built cartridge names them (+sharing_variables+). What a game works out with them is
        # still compared.
        module Compared
          private

          def moments_difference(interpreted)
            uncompared = @uncompared | rom.built.sharing_variables
            self.class.first_difference(interpreted, moments, uncompared: uncompared)
          end
        end
      end
    end
  end
end
