# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # Which ends of a held number (IR `clamped`) a lowering tests. An end that is the farthest a
      # whole number reaches holds nothing back: every number is at least Int32::MIN and at most
      # Int32::MAX. So `x.clamp(..9)` and `[x, 9].min`, which the plain Ruby compiler builds with
      # the missing end at that extreme, are one compare, not two, on every lowering.
      module ClampEnds
        module_function

        # Is +floor+, a clamp's low end, one a number can be below?
        def floor_tested?(floor) = !(floor.kind == :int && floor.value <= Int32::MIN)

        # Is +ceiling+, a clamp's high end, one a number can be above?
        def ceiling_tested?(ceiling) = !(ceiling.kind == :int && ceiling.value >= Int32::MAX)
      end
    end
  end
end
