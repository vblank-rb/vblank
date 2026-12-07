# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # Where everything the game keeps lives while it runs.
        #
        # A Game Boy Color has 32K of work memory, but only 8K of it is in view at once: 4K always
        # (0xC000), and one of seven more banks of 4K beside it (0xD000). The game's variables, its
        # lists and the runtime's own state go in those 8K, the always-there half first. The stack
        # — where the processor keeps where to come back to from each call — takes the top of the
        # always-there half, so no bank switch can ever take it out of view. The other six banks are
        # for big things the runtime switches in when it works on them (a painted screen's tiles).
        #
        # The processor's own quick memory, 127 bytes at 0xFF80, is quicker to reach than any other
        # (LDH, one byte shorter): the copy routine that fills the sprite table lives there, since
        # nothing else can run while that copy runs, and so does the scratch the arithmetic uses.
        #
        # Nothing here is placed by the cartridge's linker: work memory is the same addresses on
        # every console, so every place is known as soon as it is asked for.
        class Memory
          # The sprite table's copy in work memory, which the console's sprite-table DMA copies in
          # whole every frame. That copy reads from a whole page (an address ending 00), so it is
          # first in work memory.
          SHADOW_OAM = 0xC000
          FIRST = 0xC0A0

          # The stack: the top of the always-there half, growing down.
          STACK_TOP = 0xD000
          STACK_BYTES = 0x200
          LOW_END = STACK_TOP - STACK_BYTES

          # The banked half, as bank 1 leaves it in view.
          HIGH_START = 0xD000
          HIGH_END = 0xE000

          # The quick memory: the sprite table's copy routine, the bank in view, and the scratch.
          OAM_DMA = 0xFF80
          OAM_DMA_BYTES = 10
          CURRENT_BANK = 0xFF8A
          QUICK_FIRST = 0xFF8B
          QUICK_END = 0xFFFE

          # Where the arithmetic keeps what it is working on (see Runtime::Int32).
          Scratch = Data.define(:cmp_top, :mul_by, :product, :div_n, :div_d, :div_r, :div_r_top,
                                :sign_n, :sign_d, :fraction_bits, :wide, :wide_by)

          # Raised when the game keeps more than there is room for. It is the game's to fix, so it
          # is a refusal like the lowering's others, said to the author in the same way.
          class Full < LoweringError
            # +memory+ is the memory as it was when it ran out, so a listing of what was in it can be made;
            # +short_by+ is how many bytes the place it asked for was larger than the most room left in one place.
            attr_reader :memory, :short_by

            def initialize(message, memory: nil, short_by: 0)
              super(message)
              @memory = memory
              @short_by = short_by
            end
          end

          attr_reader :scratch

          # Where a runtime routine copies the numbers it was handed (see Runtime::Calls).
          attr_reader :args

          # The most numbers a runtime routine is handed.
          MOST_ARGS = 8

          def initialize
            @next = FIRST
            @next_high = HIGH_START
            @next_quick = QUICK_FIRST
            @places = {}
            @claims = []
            @scratch = Scratch.new(cmp_top: quick(1), mul_by: quick(4), product: quick(4), div_n: quick(4),
                                   div_d: quick(4), div_r: quick(4), div_r_top: quick(1), sign_n: quick(1),
                                   sign_d: quick(1), fraction_bits: quick(1), wide: quick(8), wide_by: quick(8))
            @args = quick(4 * MOST_ARGS)
          end

          # +bytes+ of work memory for +name+, and its address. The same name asked again is the same
          # place.
          #
          # Each half is filled from its start, the always-there half first. A place too big for
          # what is left of that half goes in the banked half, and a smaller place asked for later
          # still goes in the always-there half if it fits (first fit). So nothing that would have
          # gone in the always-there half goes in the banked one instead, and room left at the end
          # of the always-there half is not lost.
          def reserve(name, bytes, kind: :framework, subject: nil)
            @places.fetch(name) { @places[name] = place(name, bytes, kind: kind, subject: subject) }
          end

          # +bytes+ of work memory for +name+ that all share one page (one high byte of the address), for a
          # table read by putting its page in one register and its index in another. Asked first, it
          # lands at FIRST with nothing lost; asked later, a place that would cross a page moves up
          # to the next one.
          def reserve_in_page(name, bytes)
            raise ArgumentError, "#{bytes} bytes do not fit in one page" if bytes > 0x100

            @places.fetch(name) { @places[name] = place(name, bytes, in_page: true) }
          end

          # +bytes+ of quick memory, and its address.
          def quick(bytes, name = QUICK_UNNAMED)
            if @next_quick + bytes > QUICK_END
              raise Full.new("the processor's quick memory is full", memory: self, short_by: @next_quick + bytes - QUICK_END)
            end

            @claims << Claim.new(name, bytes, :framework, nil, :quick)
            @next_quick.tap { @next_quick += bytes }
          end

          # +bytes+ of quick memory for +name+, kept among the names as work memory's places are: for
          # what an interrupt reads thousands of times a second, where the shorter reach counts.
          def reserve_quick(name, bytes) = @places.fetch(name) { @places[name] = quick(bytes, name) }

          # The address +name+ was given.
          def [](name) = @places.fetch(name)

          def reserved?(name) = @places.key?(name)

          # Whether anything was given a place in the banked half.
          def banked_half_used? = @next_high > HIGH_START

          # What each place took, in the order they were asked for: its name, and the bytes it
          # holds, with any bytes skipped to start a place on a page of its own (a claim of
          # PAGE_SKIP). The bytes add up to #used, so a listing of the memory equals its own figure.
          #
          # +kind+ is what the claim holds, said by whoever reserved it: :variable or :list (with +subject+
          # the game's name for it) or :framework. +memory+ is :work or :quick (the processor's own).
          Claim = Data.define(:name, :bytes, :kind, :subject, :memory)
          QUICK_UNNAMED = "what the runtime keeps here for its routines"
          PAGE_SKIP = "bytes left unused to start a table on a page of its own"
          attr_reader :claims

          # Every work-memory byte there is for a game: both halves, less the stack.
          def total = (LOW_END - FIRST) + (HIGH_END - HIGH_START)

          # Every name and where it went, for reading a running game back.
          def places = @places.dup

          # How many bytes of work memory are in use, in both halves.
          def used = (@next - FIRST) + (@next_high - HIGH_START)

          # The processor's own quick memory: what there is, and how many bytes are in use.
          def quick_total = QUICK_END - QUICK_FIRST

          def quick_used = @next_quick - QUICK_FIRST

          private

          # The first of the two halves +bytes+ fit in, moving that half's next place on.
          def place(name, bytes, in_page: false, kind: :framework, subject: nil)
            low = start_in(@next, bytes, in_page)
            if low + bytes <= LOW_END
              claim_with_skip(name, bytes, low - @next, kind, subject)
              return low.tap { @next = low + bytes }
            end

            high = start_in(@next_high, bytes, in_page)
            raise Full.new(full_message(name, bytes), memory: self, short_by: high + bytes - HIGH_END) if high + bytes > HIGH_END

            claim_with_skip(name, bytes, high - @next_high, kind, subject)
            high.tap { @next_high = high + bytes }
          end

          def claim_with_skip(name, bytes, skipped, kind, subject)
            @claims << Claim.new(PAGE_SKIP, skipped, :framework, nil, :work) if skipped.positive?
            @claims << Claim.new(name, bytes, kind, subject, :work)
          end

          # Where +bytes+ start from +at+: there, or at the next page where they would cross one.
          def start_in(at, bytes, in_page) = in_page && (at & 0xFF) + bytes > 0x100 ? (at | 0xFF) + 1 : at

          def full_message(name, bytes)
            "This game keeps more than a Game Boy Color's work memory holds. #{name.sub(/\A./, &:upcase)} needs #{bytes} " \
              "bytes, and #{[LOW_END - @next, HIGH_END - @next_high].max} are left in one place. A list is the usual cause. To fix this, give the " \
              "game's lists smaller capacities."
          end
        end
      end
    end
  end
end
