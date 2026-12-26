# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # The names of the two routines of a build that a program gives no name. What a build records,
      # checks and reports knows them by these, with nothing of a console's lowering loaded.
      module RoutineNames
        FRAME = :__frame          # The game loop's own body
        INTERRUPT = :__interrupt  # What the console jumps into when the display or a timer interrupts
      end
    end
  end
end
