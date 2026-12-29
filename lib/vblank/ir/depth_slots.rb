# frozen_string_literal: true

module VBlank
  module IR
    # Which slot a depth falls in. The faces of a run of shapes are drawn farthest slot first, and
    # faces in one slot in the order written, on every console (IR::PlaceDrawing).
    #
    # There are COUNT slots, PER_DOUBLING of them to each doubling of the distance, from half a
    # whole on: a slot is a sixty-fourth of a doubling's nearer end wide, so faces close to the
    # viewer are told apart finely and far ones coarsely, and no game picks a scale. Every depth
    # nearer than half a whole, those behind the viewer too, is slot 0. A console whose chip draws
    # from a table of lists in order of depth (an ordering table, psx-spx, "DMA Channels", OTC)
    # takes each slot as one entry.
    module DepthSlots
      COUNT = 2048
      PER_DOUBLING = 128
      DOUBLING_BITS = PER_DOUBLING.bit_length - 1

      # The bits a depth is shifted down by before it is normalised: half a whole, a fraction with
      # sixteen bits, then reads PER_DOUBLING.
      FIRST_SHIFT = 8

      # Each shift the normalising tries, biggest first: the most a depth can need is their sum.
      SHIFTS = [8, 4, 2, 1].freeze

      # The slot #statements works out, as a number, for a target that sorts its own way.
      def self.of(depth)
        within = depth >> FIRST_SHIFT
        return 0 if within < PER_DOUBLING

        shift = within.bit_length - 1 - DOUBLING_BITS
        (shift << DOUBLING_BITS) + (within >> shift) - PER_DOUBLING
      end

      # The statements that leave in the variable +slot+ the slot of +depth+, a fraction with
      # sixteen bits (a value node). +scratch+ is a variable they work in.
      #
      # The slot is the doubling the depth is in, then the DOUBLING_BITS bits below its highest.
      def self.statements(depth, slot:, scratch:)
        held = Build.var_ref(scratch)
        normalise = SHIFTS.map do |shift|
          Build.if_(Build.binop(:>=, held, PER_DOUBLING << shift),
                    Build.set(scratch, Build.shift_right(held, shift)),
                    Build.add(slot, shift << DOUBLING_BITS))
        end
        within = Build.binop(:-, held, PER_DOUBLING)
        [Build.set(slot, 0),
         Build.set(scratch, Build.shift_right(depth, FIRST_SHIFT)),
         Build.if_(Build.binop(:>=, held, PER_DOUBLING), *normalise,
                   Build.set(slot, Build.binop(:+, Build.var_ref(slot), within)))]
      end
    end
  end
end
