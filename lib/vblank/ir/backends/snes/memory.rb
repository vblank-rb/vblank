# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Where everything the game keeps lives while it runs.
        #
        # A Super Nintendo has 128K of work RAM. Its first 8K is in view from every bank the
        # cartridge's code runs in, at addresses $0000 to $1FFF, so an instruction reaches it with
        # a 16-bit address; all of it is in view at $7E:0000 to $7F:FFFF, reached with a 24-bit
        # (long) address, a cycle slower. So:
        #
        #   $0000-$00FF  the direct page of the game's code: the runtime's working numbers, R0 to R7
        #                (four bytes each, R0 at $00), and its scratch after them; then, from $FF
        #                down, the game's busiest variables (#reserve_direct). An instruction
        #                naming a direct page byte is a byte shorter and a cycle quicker than any
        #                other, which is why the arithmetic works here.
        #   $0100-$01FF  the direct page of the vertical blank's interrupt, which has its own so that
        #                arriving in the middle of a sum never disturbs the sum. It uses only the
        #                runtime's scratch there, so its first bytes are free: on a Super FX cartridge
        #                $0108 to $010C hold the jumps the interrupts take while that chip owns the
        #                ROM (Runtime::Chip)
        #   $0200-...    the runtime's own state, then the game's variables
        #   ...-$1FFF    the stack, 1K of it, growing down from the top
        #   $7E:2000-    the lists and pools, a long address each (reserve_far); the variables the
        #                game names least, when the first 8K cannot hold them all; and the runtime's
        #                tables, when even that was not enough (reserve_table)
        #
        # Nothing here is placed by the linker: work RAM is the same addresses on every console, so
        # every place is known as soon as it is asked for.
        class Memory
          # The working numbers every runtime routine takes and gives (see Runtime): R0 holds a
          # value as the lowering works it out, and a routine's numbers are handed in R0, R1, R2...
          REGISTERS = 8
          SCRATCH = 0x20 # The runtime's scratch on the direct page, past the registers
          SCRATCH_END = 0x100
          INTERRUPT_PAGE = 0x0100

          FIRST = 0x0200
          STACK_TOP = 0x1FFF
          STACK_BYTES = 0x400
          LOW_END = STACK_TOP + 1 - STACK_BYTES

          FAR_FIRST = 0x7E2000
          FAR_END = 0x800000
          LAST_BANK = 0x7F0000

          # The direct page address of working number +n+.
          def self.register(n) = n * 4

          # Raised when the game keeps more than there is room for. It is the game's to fix, so it
          # is a refusal like the lowering's others, said to the author in the same way.
          class Full < LoweringError
            include MemoryFull
          end

          # Room a place left behind it at the end of work RAM's first half, not fitting in it.
          Gap = Data.define(:start, :bytes, :claim)

          # A map `set_tile` changes, to be copied into work RAM: whose, its biggest map's cells,
          # and the name its place is kept by.
          ChangedMap = Data.define(:background, :cells, :place)

          # A block for the rest of work RAM that is placed with others, so they can be split
          # between its two halves: the name its place is kept by, and its claim.
          FarBlock = Data.define(:name, :bytes, :kind, :subject)

          # How far the rest of work RAM had been handed out, to go back to.
          FarState = Data.define(:next_far, :claims, :gaps)

          # The memories a listing names, for a game's author.
          DIRECT_AREA = "processor's quick memory" # The direct page of the game's code
          NEAR_AREA = "quick memory"               # The first 8K, past the direct pages
          FAR_AREA = "roomy memory"                # The rest of the 128K

          REGISTERS_CLAIM = "the working numbers every routine uses"
          SCRATCH_CLAIM = "what the runtime keeps here for its routines"
          SKIP_CLAIM = "bytes left unused to keep a list inside one 64K part of the memory"

          # Raised when the first 8K is what is full. A build can then try again with the runtime's
          # tables far (+far_tables+), and that is only a refusal when it was already trying that.
          class NearFull < Full; end

          # +far_tables+ puts the runtime's tables past the first 8K (#reserve_table).
          def initialize(far_tables: false)
            @far_tables = far_tables
            @next = FIRST
            @next_far = FAR_FIRST
            @next_last = LAST_BANK
            @next_scratch = SCRATCH
            @direct_low = SCRATCH_END
            @scratch_kept = 0
            @direct_held = 0
            @far_end = FAR_END
            @gaps = []
            @changed_maps = []
            @places = {}
            @claims = { DIRECT_AREA => [], NEAR_AREA => [], FAR_AREA => [] }
            claim(DIRECT_AREA, REGISTERS_CLAIM, SCRATCH)
          end

          # +bytes+ of the first 8K for +name+, and its address. The same name asked again is the
          # same place.
          def reserve(name, bytes, kind: :framework, subject: nil)
            @places.fetch(name) do
              raise near_full_error(name, bytes) if @next + bytes > LOW_END

              claim(NEAR_AREA, name, bytes, kind, subject)
              @places[name] = @next.tap { @next += bytes }
            end
          end

          # +bytes+ for +name+, a table of the runtime's that its code only reads and writes through
          # X with an instruction that has a long form (#indexed): in the first 8K, or past it when the
          # build set the tables to go far. A game with room for them near is laid out as it always
          # was; one without keeps its variables near in their place, since the game's code reads
          # those far more often than the runtime reads these.
          def reserve_table(name, bytes) = @far_tables ? reserve_far(name, bytes) : reserve(name, bytes)

          # Whether the runtime's tables are past the first 8K.
          def far_tables? = @far_tables

          # The operand for +name+'s byte +plus+ along, plus X: a 16-bit address in the first 8K, or
          # the whole address past it. The whole address costs a byte and a cycle more each time.
          def indexed(asm, name, plus = 0)
            at = self[name]
            at > 0xFFFF ? asm.long_x(at, plus) : asm.abs_x(at, plus)
          end

          # The error #reserve raises when +bytes+ for +name+ do not fit the first 8K, for a caller
          # that knows sooner that they will not.
          #
          # By the time this is said to the author, everything that can go further on has gone:
          # what is left in the first 8K is the runtime's state, most of it the sound effects'.
          def near_full_error(name, bytes)
            NearFull.new(
              "This game keeps more than the first 8K of a Super Nintendo's work RAM holds. " \
              "#{name.sub(/\A./, &:upcase)} needs #{bytes} bytes there, and #{[LOW_END - @next, 0].max} are left. " \
              "Variables and lists can go into the rest of the work RAM, but the state of the sound effects cannot. " \
              "Each sound effect uses #{Runtime::Effects::STATE_BYTES} bytes of this part. To fix this, use fewer sound effects.",
              memory: self, short: { NEAR_AREA => @next + bytes - LOW_END }
            )
          end

          # How many bytes of the first 8K are still free.
          def near_bytes_left = LOW_END - @next

          # +bytes+ of the rest of work RAM for +name+, and its 24-bit address. A place never
          # straddles the edge of a 64K bank, so a 16-bit index from its start stays inside it.
          def reserve_far(name, bytes, kind: :framework, subject: nil)
            @places.fetch(name) do
              start = (@next_far & 0xFFFF) + bytes > 0x10000 ? next_bank : @next_far
              next @places[name] = reserve_in_gap(name, bytes, kind, subject) if start + bytes > @far_end

              skip_far_to(start)
              claim(FAR_AREA, name, bytes, kind, subject)
              @next_far = start + bytes
              @places[name] = start
            end
          end

          # A place for each of +blocks+ (FarBlock), the lists and pools, and for the copy of each
          # of +maps+ (ChangedMap), two bytes a cell. Work RAM is in two halves and nothing is in
          # both, so they are placed as asked, the maps largest first. Where that leaves one with no
          # room, they are split between the halves another way, if any way holds them all.
          def reserve_far_together(blocks, maps)
            @changed_maps.concat(maps)
            largest_first = maps.sort_by.with_index { |map, at| [-map.cells, at] }
            blocks += largest_first.map { |map| FarBlock.new(map.place, map.cells * 2, :framework, nil) }
            before = FarState.new(next_far: @next_far, claims: @claims.fetch(FAR_AREA).dup, gaps: @gaps.dup)
            begin
              blocks.each { |block| reserve_far_block(block) }
            rescue Full
              first_half = blocks_for_first_half(blocks, before.next_far)
              raise unless first_half

              restore_far(before, blocks)
              first_half.each { |block| reserve_far_block(block) }
              skip_far_to((before.next_far & 0xFF0000) + 0x10000)
              (blocks - first_half).each { |block| reserve_far_block(block) }
            end
          end

          # As many +bytes+ as are left of the rest of work RAM, up to +most+ and in steps of +step+,
          # for +name+, reserved as #reserve_far does once the game's own places are known: and how
          # many that came to. At least +least+, or the game keeps more than there is room for.
          def reserve_far_up_to(name, least:, most:, step:)
            bank_end = (@next_far & 0xFF0000) + 0x10000
            left = [bank_end, @far_end].min - @next_far
            left = [@far_end - bank_end, 0x10000].min if left < least && bank_end < @far_end
            bytes = [[left, most].min / step * step, least].max
            reserve_far(name, bytes)
            bytes
          end

          # +bytes+ of work RAM's last bank, $7F:0000 on, for +name+ — a painted screen's copy, which
          # wants a bank of its own so a 16-bit address is a byte of it, then what the painted screen
          # keeps beside it — each after the one asked for before, and the far places asked for
          # after them end where the bank starts. Asked before any other far place.
          def reserve_last_bank(name, bytes)
            @places.fetch(name) do
              @far_end = LAST_BANK
              if @next_far > LAST_BANK || @next_last + bytes > FAR_END
                raise far_full_error(name, bytes, FAR_END - @next_last, @next_last + bytes - FAR_END)
              end

              claim(FAR_AREA, name, bytes)
              @places[name] = @next_last.tap { @next_last += bytes }
            end
          end

          # +name+ kept at +address+, a long address outside work RAM (a cartridge's own RAM), so it
          # is asked for and read back by name like any other place.
          def name_place(name, address)
            @places[name] = address
          end

          # +bytes+ of the runtime's scratch on the direct page, and its address there.
          def scratch(bytes, name = SCRATCH_CLAIM)
            raise Full, "the runtime's direct page is full" if @next_scratch + bytes > @direct_low

            claim(DIRECT_AREA, name, bytes)
            @next_scratch.tap { @next_scratch += bytes }
          end

          # +bytes+ for +name+ on the blank's interrupt's page ($0100 up), and its 16-bit address there. The
          # interrupt names these by their direct page offset (#interrupt_offset), a byte shorter and a
          # cycle quicker each time than the 16-bit address, which is what the game's code still names
          # them by. The offset comes from the runtime's scratch, so nothing else the interrupt keeps on
          # its page can share it, and the game's page keeps that byte unused.
          def reserve_interrupt_page(name, bytes)
            @places.fetch(name) { @places[name] = INTERRUPT_PAGE + scratch(bytes) }
          end

          # The direct page offset, on the blank's interrupt's page, of a place #reserve_interrupt_page gave.
          def interrupt_offset(name) = self[name] - INTERRUPT_PAGE

          # How many bytes of the direct page are between the runtime's scratch and the variables kept
          # there.
          def scratch_free = @direct_low - @next_scratch

          # The game's variables on the direct page. An instruction naming a direct page byte is a
          # byte shorter and a cycle quicker than one naming a 16-bit address (the WDC 65816 data
          # sheet's cycle table; fullsnes, "CPU Timings"), so what room the page has past the
          # runtime's scratch goes to the variables the game names most. They are placed from the
          # top of the page down, and the scratch from the bottom up. The runtime takes most of its
          # scratch only once the game is lowered (Runtime#sections), so it says first how much
          # that will be (#keep_scratch_room), and no variable takes those bytes.
          def keep_scratch_room(bytes)
            @scratch_kept = bytes
          end

          # How many bytes of the direct page a variable can still have: what neither the scratch nor
          # the numbers to come (#hold_direct_room) are owed.
          def direct_bytes_left = [scratch_free - @scratch_kept - @direct_held, 0].max

          # Holds +bytes+ more of the direct page for numbers the lowering keeps of its own as it goes
          # (#reserve_direct with +held+), which are not known when the variables are placed.
          def hold_direct_room(bytes)
            @direct_held += bytes
          end

          # How many bytes #hold_direct_room still holds.
          def direct_bytes_held = @direct_held

          # +bytes+ of the direct page for +name+, and its address there: an address below $100,
          # which is the same byte whether it is named on the direct page or by a 16-bit address.
          # With +held+, from the room held for it (#hold_direct_room).
          def reserve_direct(name, bytes, held: false, kind: :framework, subject: nil)
            @places.fetch(name) do
              if held
                raise Full, "the direct page holds no room for #{name}" if bytes > @direct_held

                @direct_held -= bytes
              elsif bytes > direct_bytes_left
                raise Full, "the direct page has no room for #{name}"
              end
              claim(DIRECT_AREA, name, bytes, kind, subject)
              @direct_low -= bytes
              @places[name] = @direct_low
            end
          end

          # Whether +address+ is on the game's direct page, where an instruction can name it by its
          # low byte.
          def self.direct?(address) = address < SCRATCH_END

          # #scratch kept for +name+, so it is asked for and read back by name like any other place:
          # a pointer an instruction reads through, which must be on the direct page.
          def reserve_scratch(name, bytes)
            @places.fetch(name) { @places[name] = scratch(bytes, name) }
          end

          # The address +name+ was given.
          def [](name) = @places.fetch(name)

          def reserved?(name) = @places.key?(name)

          # Every name and where it went, for reading a running game back.
          def places = @places.dup

          # How many bytes of the first 8K are in use.
          def used = @next - FIRST

          # Every memory work RAM is handed out as, with what was claimed in each
          # (Backends::MemoryArea). The two direct pages and the stack are not in the first 8K's
          # figures: the game's own direct page is a memory of its own here, and the interrupt's
          # page and the stack are never handed out. +short+ says how many bytes over each memory
          # that ran out was.
          def areas(short: {})
            direct = SCRATCH + (@next_scratch - SCRATCH) + (SCRATCH_END - @direct_low)
            far = (@next_far - FAR_FIRST) + (@next_last - LAST_BANK)
            [[DIRECT_AREA, SCRATCH_END, direct], [NEAR_AREA, LOW_END - FIRST, used], [FAR_AREA, FAR_END - FAR_FIRST, far]]
              .map do |name, total, taken|
                MemoryArea.new(name: name, total: total, used: taken, claims: @claims.fetch(name).dup,
                               overflow: [short.fetch(name, 0), 0].max)
              end
          end

          # The work RAM anything was placed in, as ranges of long addresses: the first 8K whole (the
          # direct pages, the runtime, the variables and the stack), the far places after it, and the
          # last bank's, where any were asked for. Asked once everything has its place.
          def placed_ranges
            ranges = [(FAR_FIRST - 0x2000)...[@next_far, FAR_FIRST].max]
            ranges << (LAST_BANK...@next_last) if @next_last > LAST_BANK
            ranges
          end

          private

          def reserve_far_block(block)
            reserve_far(block.name, block.bytes, kind: block.kind, subject: block.subject)
          end

          # The first address of the 64K bank after the one #reserve_far is in.
          def next_bank = (@next_far & 0xFF0000) + 0x10000

          # Leaves what is between here and +address+ unused, noting it as room for a smaller place.
          def skip_far_to(address)
            return unless address > @next_far

            claim(FAR_AREA, SKIP_CLAIM, address - @next_far)
            @gaps << Gap.new(start: @next_far, bytes: address - @next_far, claim: @claims.fetch(FAR_AREA).last)
            @next_far = address
          end

          # Forgets the places of +blocks+, and every far place made since +state+.
          def restore_far(state, blocks)
            @next_far = state.next_far
            @claims.fetch(FAR_AREA).replace(state.claims)
            @gaps.replace(state.gaps)
            blocks.each { |block| @places.delete(block.name) }
          end

          # The ones of +blocks+ to put in what is left of the half +start+ is in, so that the rest
          # fit in the half after it: as many bytes of them as it takes. nil where no split holds
          # them all, or there is no half after it.
          def blocks_for_first_half(blocks, start)
            bank_end = (start & 0xFF0000) + 0x10000
            second_room = @far_end - bank_end
            return unless second_room.positive?

            # Bit n of reachable[i] is set where some of the first i blocks are n bytes in all.
            within_room = (1 << (bank_end - start + 1)) - 1
            reachable = blocks.each_with_object([1]) do |block, sets|
              sets << (sets.last | ((sets.last << block.bytes) & within_room))
            end
            bytes = reachable.last.bit_length - 1
            return if blocks.sum(&:bytes) - bytes > second_room

            blocks.each_index.reverse_each.with_object([]) do |at, chosen|
              next if reachable[at][bytes] == 1

              chosen.unshift(blocks[at])
              bytes -= blocks[at].bytes
            end
          end

          # +bytes+ for +name+ in room left behind a place at the end of work RAM's first half, or the
          # refusal when none has it. Only a game with nothing left past its last place comes here.
          def reserve_in_gap(name, bytes, kind, subject)
            at = @gaps.index { |gap| gap.bytes >= bytes }
            unless at
              start = (@next_far & 0xFFFF) + bytes > 0x10000 ? (@next_far & 0xFF0000) + 0x10000 : @next_far
              left = [@far_end - start, *@gaps.map(&:bytes), 0].max
              raise far_full_error(name, bytes, left, bytes - left)
            end

            gap = @gaps.fetch(at)
            claims = @claims.fetch(FAR_AREA)
            held = claims.index { |claim| claim.equal?(gap.claim) }
            rest = MemoryClaim.new(name: SKIP_CLAIM, bytes: gap.bytes - bytes, kind: :framework, subject: nil)
            claims[held] = rest
            claims << MemoryClaim.new(name: name, bytes: bytes, kind: kind, subject: subject)
            @gaps[at] = Gap.new(start: gap.start + bytes, bytes: rest.bytes, claim: rest)
            gap.start
          end

          def claim(area, name, bytes, kind = :framework, subject = nil)
            @claims.fetch(area) << MemoryClaim.new(name: name, bytes: bytes, kind: kind, subject: subject)
          end

          def far_full_error(name, bytes, left, short_by)
            Full.new(full_message(name, bytes, left, "its work RAM"), memory: self, short: { FAR_AREA => short_by })
          end

          def full_message(name, bytes, left, part)
            "This game keeps more than a Super Nintendo's work RAM holds. #{name.sub(/\A./, &:upcase)} needs " \
              "#{bytes} bytes in #{part}, and #{[left, 0].max} are left. #{full_cause_and_fix}"
          end

          # What the refusal says after the sizes: the maps `set_tile` changes, where the game has
          # any, since they are most of what work RAM keeps then.
          def full_cause_and_fix
            if @changed_maps.empty?
              return "A list is the usual cause. To fix this, give the game's lists smaller capacities, " \
                     "or use fewer variables."
            end

            maps = @changed_maps.map { |map| "the map of background :#{map.background} (#{map.cells} cells)" }
            "The game changes #{maps.join(' and ')} with `set_tile`, so work RAM keeps a copy of " \
              "#{maps.length > 1 ? 'each' : 'it'}, two bytes a cell. Work RAM is in two halves and no " \
              "map is in both: changed maps of 32,768 cells fit in one half, and about 23,000 in the " \
              "other. To fix this, make a changed map smaller, or change no cell of one of them, or " \
              "give the game's lists smaller capacities."
          end
        end
      end
    end
  end
end
