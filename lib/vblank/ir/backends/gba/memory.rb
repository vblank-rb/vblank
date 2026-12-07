# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # The IWRAM allocator, which hands memory out from both ends.
        #
        # Every variable, list, mixer buffer, row-bend table, and the block of moved
        # code itself claims its space here. There is no freeing, because nothing in a
        # running program ever gives its memory back.
        #
        # Why two ends rather than one, which is the whole point of this class. A
        # variable is reached by naming the base of this memory and riding the distance
        # to it inside the load instruction — and that distance is twelve bits. So a
        # variable within 4096 bytes of the base is two instructions, and one past that
        # line is up to four, because the whole address has to be built again on every
        # read and every write.
        #
        # With one pointer, who lands inside that window is decided by the order things
        # are first needed, which is not a decision anybody made. A game with a lot of
        # state declares its lists and pools early, those claim the first few thousand
        # bytes, and the variables land past the line — so the games with the most going
        # on are exactly the ones that pay for every variable, which is the wrong way
        # round. Measured on the Wolfenstein port: 248 of its 288 variables sat past the line,
        # and a fifth of the instructions in its per-frame routines were the address
        # arithmetic that costs.
        #
        # So variables grow UP from the base and everything else grows DOWN from the
        # ceiling, and what is free is the gap between them. Nothing has to guess how
        # much room to set aside for variables: they take what they need, at the one end
        # where being near the base is worth anything, and the gap they leave is what
        # the moved code gets.
        #
        # Everything is rounded up to a whole word, so both ends stay aligned however
        # odd a size is asked for — a list of bytes, say.
        # And the other memory, which this hands out too because there should be one
        # owner of both. The console has 256K more of it on a separate chip — eight times
        # the room, and about six times the wait on a read — and until this it was touched
        # by nothing but the audio mixer's two output buffers, through six private lines
        # with no bounds check. A quarter of a megabyte, idle, while everything a program
        # declared competed for the 32K that also holds the hot code.
        class Memory
          WORD = 4

          # What a claim is for, so a listing of the memory can say what each part of it holds
          # (Diagnostics::MemoryListing). +kind+ is :variable, :list, :pool, :code or :framework,
          # and +name+ is the game's name for it, or for :code and :framework the words for what
          # the build kept it for.
          Purpose = Data.define(:kind, :name) do
            def self.variable(name) = new(:variable, name)
            def self.list(name) = new(:list, name)
            def self.pool(name) = new(:pool, name)
            def self.code(words) = new(:code, words)
            def self.framework(words) = new(:framework, words)
          end

          # One thing handed out: +place+ is :near (beside the base), :far (from the ceiling),
          # :roomy (the other memory, from its bottom) or :roomy_top (a variable, from its top).
          Claim = Data.define(:place, :bytes, :purpose)

          # What a claim says when its caller did not say what it was for.
          UNSTATED = Purpose.framework("something the build keeps for itself")
          def initialize(start:, ceiling:, roomy: nil, roomy_ceiling: nil)
            @base = start
            @near = start
            @ceiling = ceiling
            @far = ceiling
            @roomy_base = roomy
            @roomy_next = roomy
            @roomy_ceiling = roomy_ceiling
            @roomy_far = roomy_ceiling
            @claims = []
          end

          # Every claim handed out, in order.
          attr_reader :claims

          # Where the far end starts, once it is known what is held back above it (see
          # TopOfQuickMemory). Only before anything has been claimed there — or again where it
          # already is, as a program lowered a second time sets it.
          def ceiling=(address)
            return if address == @ceiling
            raise ArgumentError, "the quick memory's far end is set after something was claimed there" unless @far == @ceiling

            @ceiling = address
            @far = address
          end

          # Claim +bytes+ next to the base, for something that is cheaper to reach there:
          # the variables, and the small lists read only at slots written in the program
          # (Lists#near_list?).
          def alloc_near_base(bytes, purpose = UNSTATED)
            addr = @near
            @near += whole_words(bytes)
            @claims << Claim.new(:near, whole_words(bytes), purpose)
            addr
          end

          # Claim +bytes+ at the far end, for anything that does not care where it sits.
          def alloc(bytes, purpose = UNSTATED)
            @claims << Claim.new(:far, whole_words(bytes), purpose)
            @far -= whole_words(bytes)
          end

          # Claim +bytes+ in the roomy memory, for something that does not fit in the quick
          # one or was told it does not need to be there. Nil when there is no more, which
          # a caller reports as the friendly error it is — this one really is a program
          # asking for more than the console has.
          def alloc_roomy(bytes, purpose = UNSTATED)
            return nil if @roomy_next.nil? || @roomy_next + whole_words(bytes) > @roomy_far

            addr = @roomy_next
            @roomy_next += whole_words(bytes)
            @claims << Claim.new(:roomy, whole_words(bytes), purpose)
            addr
          end

          # Claim a variable in the roomy memory: one a collection kept there owns, which goes
          # where the collection went (see Lists#roomy_counter?). These come down from the top
          # while the collections go up from the bottom, so the two never move each other. The
          # build lowers a program twice and names variables in a different order the second
          # time, and a collection's address has to come out the same both times, since what
          # building it costs depends on its bits. Nil when there is no more.
          def alloc_roomy_var(purpose = UNSTATED)
            return nil if @roomy_next.nil? || @roomy_far - WORD < @roomy_next

            @claims << Claim.new(:roomy_top, WORD, purpose)
            @roomy_far -= WORD
          end

          # Is there room in the quick memory for one more thing of this size, with the two
          # ends where they are now?
          def room_for?(bytes) = free >= whole_words(bytes)

          def roomy_used = @roomy_next ? (@roomy_next - @roomy_base) + (@roomy_ceiling - @roomy_far) : 0
          def roomy_free = @roomy_next ? @roomy_far - @roomy_next : 0

          # How much of this memory is spoken for, both ends added together.
          def used = near_bytes + far_bytes

          # How much the base end holds (the variables and the small lists beside them), and how
          # much the far end (everything else).
          def near_bytes = @near - @base
          def far_bytes = @ceiling - @far

          # The gap left in the middle, which is what is still to be had. Negative would
          # mean the two ends have passed each other, so a caller asking how much room
          # there is gets nought rather than a number it might act on.
          def free = [@far - @near, 0].max

          # By how much the two ends have run into each other, or nought if they have
          # not. This is the one failure this memory can have, and both of the guards
          # that report it (see Divide and Placement) ask it here.
          def overrun = [@near - @far, 0].max

          # +bytes+ rounded up to a whole word, as every claim here is.
          def self.whole_words(bytes) = bytes + ((-bytes) % WORD)

          private

          def whole_words(bytes) = Memory.whole_words(bytes)
        end
      end
    end
  end
end
