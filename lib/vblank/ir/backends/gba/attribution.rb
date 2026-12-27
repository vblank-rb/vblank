# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # What each Node of the program turned into — counted while the code is emitted,
        # which is the only moment anybody knows.
        #
        # The cost model's weights are measured on the emulator, one operation at a time, and
        # most of them turn out to be a whole number of instructions at one instruction's
        # price. That number is not really a measurement: it is a fact the lowering has
        # exactly and the calibration recovers approximately, so the same decision ends up
        # written twice — once here, where it is executed, and once there, where it is
        # guessed at. Written once, by the side that knows, there is no pair left to drift.
        #
        # Instructions are attributed exclusively. A statement is charged for what it emitted
        # on its own, never for what its nested statements and its operands emitted, so the
        # counts down a tree add up instead of counting the same instruction at every level
        # of it. That matches how the estimate prices: a `set` and the variable read inside
        # it are two separate charges. The weights reach the same split by hand — each one is
        # measured with an operand in front of it and then has that operand taken back out —
        # and here it falls out of where the code came from.
        #
        # Jumps are counted beside the instructions, because a count on its own is not a
        # price. A count is static and a frame is dynamic: where a node's own code holds a
        # loop, the count sees the body once and the frame runs it many times; where it holds
        # a call, the count sees the handful of instructions that set the call up and none of
        # the routine; and where it holds a branch over an alternative, the frame runs one side
        # and the count has both. Straight-line code is exactly the case where what was
        # emitted is what runs, and a node that emitted no jump is marked so.
        #
        # Keyed by identity, not by value. Two `score += 1` statements written in
        # different places are equal as trees — {IR::Node} compares by shape — and they are
        # not the same statement. A Hash comparing them by value would merge the two and
        # report one statement that cost twice as much.
        #
        # And counted per use, because the tree shares nodes. A `Value` handle held in a Ruby
        # variable and written into sixty-nine places is one node object in sixty-nine
        # positions of the tree — measured on examples/breakout.rb, which really does that
        # with one variable read. The lowering emits it at each of them and anything reading
        # the tree meets it at each of them, so a plain total would be sixty-nine times what
        # one use costs, charged sixty-nine times over. What is kept is the total and how
        # many places it came from; what is asked for is one use.
        class Attribution
          # Every ARM instruction is four bytes, which is what makes counting them the same
          # question as counting the bytes they came to.
          INSTRUCTION_BYTES = 4

          # What one node emitted, across every place in the tree it was lowered from.
          # +jumps+ is how many branches are among those instructions — see the note above on
          # why a jump changes what a count means — and +times+ is how many places there
          # were, so that what one of them came to can be asked for.
          Emitted = Data.define(:instructions, :jumps, :times) do
            def initialize(instructions:, jumps:, times: 1) = super

            # What ONE use of this node came to. The places a shared node is lowered from
            # emit the same code, so their mean is what each of them costs — and it is a
            # fraction rather than a whole number only where they genuinely differ.
            def instructions_per_use = times.zero? ? 0 : instructions.to_f / times

            # Whether what was emitted is what a frame runs: no loop to go round, no call
            # into code that was counted somewhere else, no alternative to skip. Asked of
            # every place it was lowered from at once, so one awkward place speaks for all.
            def branch_free? = jumps.zero?
          end

          # What each node emitted, keyed by the node itself. Valid once a lowering pass has
          # run; a node the pass never reached is absent rather than zero, which is the
          # difference between "it emitted nothing" and "this build never saw it".
          attr_reader :emitted

          # Where each statement's code is: the line of the game that wrote it, and the stretch
          # of the emitted code it came to, nested statements included. A statement's code is
          # one stretch because it is emitted in one go. This is what lets a measured run say
          # which part of a routine its time went to, by the line an author would open, and what
          # lets a listing of the code (Diagnostics::FuncDumper) group instructions under the
          # statement they came from, which +label+ names: its kind and, where it has one, its name.
          StatementSpan = Data.define(:source, :label, :from, :to)

          # Every statement lowered this pass that knows its line, in the order lowered.
          attr_reader :statement_spans

          # +emit+ is the code buffer being written — this watches it rather than being told,
          # since where the bytes and the branches come from is its whole subject.
          def initialize(emit)
            @emit = emit
            @emitted = {}.compare_by_identity
            # What the nested nodes of each node still being lowered have claimed so far: two
            # numbers a node, instructions then jumps, the innermost node's last.
            @nested = []
            @statement_spans = []
            @statement_bytes = {}.compare_by_identity
          end

          # Nothing counted so far belongs to this pass. Called at the top of one, so a
          # backend lowered twice reports the second run rather than the two added together.
          def reset
            @emitted.clear
            @nested.clear
            @statement_spans.clear
            @spans_by_start = nil
            @statement_bytes.clear
          end

          # The statements lowered inside +span+ of the emitted code, in the order lowered. A build
          # asks this for every routine, so they are looked up by where they start: reading every
          # statement for every routine takes longer the bigger the game is, twice over.
          def statements_within(span)
            by_start = @spans_by_start ||=
              @statement_spans.each_index.sort_by { |at| @statement_spans[at].from }
            first = by_start.bsearch_index { |at| @statement_spans[at].from >= span.begin }
            found = []
            ((first || by_start.size)...by_start.size).each do |index|
              at = by_start[index]
              part = @statement_spans[at]
              break unless span.cover?(part.from)

              found << at if part.to <= span.end
            end
            found.sort!.map! { |at| @statement_spans[at] }
          end

          # Lower statement +node+ as #measure_node does, and remember where its code is.
          def measure_statement(node, &)
            from = @emit.pos
            result = measure_node(node, &)
            @spans_by_start = nil
            @statement_spans << StatementSpan.new(source: node.source, label: statement_label(node), from: from, to: @emit.pos) if node.source && @emit.pos > from
            @statement_bytes[node] = (@statement_bytes[node] || ZERO_BYTES).merge_site(@emit.pos - from)
            result
          end

          # What a statement is called in a listing: its kind, and its name where it has one.
          def statement_label(node)
            node.respond_to?(:name) && node.name ? "#{node.kind} :#{node.name}" : node.kind.to_s
          end

          # How many bytes one use of statement +node+ came to, nested statements included, or nil
          # for one this pass never lowered. What RoutinePieces cuts a routine by.
          def statement_bytes(node) = @statement_bytes[node]&.per_use

          # A statement's bytes over every place it was lowered from, and how many places.
          Bytes = Data.define(:total, :times) do
            def merge_site(bytes) = Bytes.new(total: total + bytes, times: times + 1)
            def per_use = times.zero? ? 0 : total / times
          end
          ZERO_BYTES = Bytes.new(total: 0, times: 0)

          # Lower +node+ (whatever the block does) and remember what it alone emitted.
          #
          # Every node of the program comes through here in every lowering, so what a node emitted
          # is worked out in plain numbers and only what is kept is made into an object.
          def measure_node(node)
            from = emitted_instructions
            jumps_from = @emit.branches
            @nested.push(0, 0)
            result = yield
            inner_jumps = @nested.pop
            inner = @nested.pop
            whole = emitted_instructions - from
            whole_jumps = @emit.branches - jumps_from
            # Tell whoever contains me that all of this is spoken for.
            unless @nested.empty?
              @nested[-2] += whole
              @nested[-1] += whole_jumps
            end
            count_node(node, whole - inner, whole_jumps - inner_jumps)
            result
          end

          private

          def emitted_instructions = @emit.pos / INSTRUCTION_BYTES

          # Adds what +node+ alone emitted here to what it emitted at its other places.
          def count_node(node, instructions, jumps)
            had = @emitted[node]
            unless had
              @emitted[node] = Emitted.new(instructions: instructions, jumps: jumps)
              return
            end
            @emitted[node] = Emitted.new(instructions: had.instructions + instructions,
                                         jumps: had.jumps + jumps, times: had.times + 1)
          end
        end
      end
    end
  end
end
