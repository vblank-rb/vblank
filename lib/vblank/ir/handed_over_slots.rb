# frozen_string_literal: true

module VBlank
  module IR
    # Numbers one routine hands to another, as an argument (set by a caller, read by the routine it calls) or as a
    # result (set by a routine, read by its caller), given one variable between them where they are never alive
    # together. IR::SharedSlots does this for numbers that one routine alone names; these are named by two or more.
    #
    # A handed-over number is alive from the line that sets it to the last line that reads it, and all of that is
    # inside one run of its owner: the routine every other routine that names it can run inside. That holds when
    # the main flow reaches each of those other routines only by running the owner first, and when each read is
    # preceded by a set of the number, inside the same run of the owner, on every path (ReadBeforeSet). Then two of
    # them can share a variable where:
    #
    # - no routine that names one can run inside a run of the other's owner, however deep the calls go, so while
    #   one is alive nothing that names the other runs;
    # - they hold the same kind of number;
    # - nothing outside the main flow (a timer's handler) names either.
    #
    # A number the main flow can reach a read of with no set before it, one kept from one run of the owner to the
    # next, and one a routine is reached by other than through its owner names keep a variable of their own.
    module HandedOverSlots
      # What a routine does to the numbers in question: the ones it can read before it sets them, however it is
      # called, and the ones it sets on every path to its end.
      CallEffect = Data.define(:reads_before_sets, :sets)

      # A handed-over number: the routine that owns it, the routines that name it, and where its first line falls.
      HandedNumber = Data.define(:name, :owner, :routines, :first_position, :kind)

      # A variable the handed-over numbers of one kind share: its name, and the routines named by the numbers in it
      # and the routines that can run inside their owners (both change as numbers take it).
      Slot = Data.define(:name, :kind, :routines, :inside_owners)

      module_function

      # The renames, by the name that takes the slot, of the handed-over numbers of +scan+'s program that can share.
      def renames(scan, nesting, apart = nil, &)
        numbers = handed_numbers(scan, nesting, &)
        return {} if numbers.empty?

        reads = ReadBeforeSet.new(scan.program, numbers.to_h { |number| [number.name, number.owner] })
        unset_at_main = reads.reads_before_sets_from_main
        shareable = numbers.reject { |number| unset_at_main.include?(number.name) || reads.reached_outside_owner?(number) }
        assign_slots(shareable, nesting, apart)
      end

      # The numbers of +scan+ named by more than one routine, plain, with one routine all the others run inside.
      def handed_numbers(scan, nesting)
        scan.names.filter_map do |name|
          mentions = scan.mentions_of(name)
          routines = mentions.map(&:group).uniq
          next if routines.size < 2 || routines.include?(nil) || scan.refused?(name)

          owner = routines.find { |routine| (routines - [routine]).all? { |other| nesting.inside(routine).include?(other) } }
          next unless owner

          HandedNumber.new(name: name, owner: owner, routines: routines.to_set, first_position: mentions.map(&:position).min, kind: yield(name))
        end
      end

      # Greedy, in the order the lines first name them: a number takes the first slot of its kind where none of
      # its routines can run inside an owner already there, and no routine there can run inside its owner.
      def assign_slots(numbers, nesting, apart = nil)
        slots = []
        renames = {}
        numbers.sort_by(&:first_position).each do |number|
          inside = Set[number.owner].merge(nesting.inside(number.owner))
          slot = slots.find { |open| open.kind == number.kind && open.inside_owners.disjoint?(number.routines) && open.routines.disjoint?(inside) && !apart&.apart?(number.name, open.name) }
          if slot
            apart&.join(number.name, slot.name)
            slot.routines.merge(number.routines)
            slot.inside_owners.merge(inside)
            renames[number.name] = slot.name
          else
            slots << Slot.new(name: number.name, kind: number.kind, routines: number.routines.dup, inside_owners: inside)
          end
        end
        renames
      end

      # Which of some numbers can be read before they are set, walking the program in the order its lines run with
      # each call run where it is made, as +owners+ (each number's owner) are set and read. A number is set at a line
      # when every path to the line sets it: both arms of a test, and the one routine a call runs, where it sets it
      # on every path. A call of one of several routines, or a case, may run none, so it sets nothing. A loop may run
      # no turns, so what its lines set is not counted after it. A number is dead once its owner ends, so a routine's
      # call sets for its caller only the numbers it does not own.
      class ReadBeforeSet
        def initialize(program, owners)
          @program = program
          @owners = owners
          @names = owners.keys.to_set
          @owned = owners.group_by(&:last).transform_values { |pairs| pairs.map(&:first).to_set }
          @routines = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
          @effects = {}
          @running = Set.new
        end

        # The numbers the main flow can read before it sets them, however a routine it calls got there.
        def reads_before_sets_from_main
          reads = Set.new
          visit_lines(@program.children, Set.new, reads)
          reads
        end

        # Can the main flow run a routine that names +number+, other than the owner, without running the owner?
        # Then the number could be set by a run outside any run of its owner.
        def reached_outside_owner?(number)
          reachable = reachable_without(number.owner)
          number.routines.any? { |routine| routine != number.owner && reachable.include?(routine) }
        end

        private

        # The routines the main flow can run without running +owner+, however deep the calls go.
        def reachable_without(owner)
          @reachable_without ||= {}
          @reachable_without[owner] ||= begin
            found = Set.new
            waiting = Reach.routines_named(Reach.statements_under(@program))
            until waiting.empty?
              routine = waiting.shift
              next if routine == owner || found.include?(routine) || !@routines.key?(routine)

              found << routine
              waiting.concat(direct_calls_of(routine))
            end
            found
          end
        end

        def direct_calls_of(name)
          @direct_calls ||= {}
          @direct_calls[name] ||= Reach.routines_named(Reach.statements_under(@routines.fetch(name)))
        end

        def effect_of(name)
          @effects[name] ||= begin
            return CallEffect.new(reads_before_sets: @names, sets: Set.new) if @running.include?(name) # a routine that calls itself

            @running << name
            reads = Set.new
            sets = visit_lines(@routines.fetch(name).children, Set.new, reads)
            @running.delete(name)
            CallEffect.new(reads_before_sets: reads, sets: sets - @owned.fetch(name, Set.new))
          end
        end

        def visit_lines(lines, state, reads) = lines.reduce(state) { |now, line| visit(line, now, reads) }

        def visit(node, state, reads)
          case node.kind
          when :func, *UnneededCopies::HANDLER_KINDS then state
          when :var_ref
            reads << node.name if @names.include?(node.name) && !state.include?(node.name)
            state
          when :if then visit_if(node, visit_operands(node, state, reads), reads)
          when :loop, :repeat
            visit_lines(node.children, visit_operands(node, state, reads), reads)
            state
          else visit_lines_that_may_not_run(node, state, reads)
          end
        end

        def visit_if(node, state, reads)
          then_state = visit_lines(node.children, state, reads)
          else_state = node.else ? visit_lines(node.else.children, state, reads) : state
          then_state & else_state
        end

        # A line that holds lines of a kind not known here: they may not run, so what they set does not count after it.
        def visit_lines_that_may_not_run(node, state, reads)
          now = visit_operands(node, state, reads)
          visit_lines(node.children, now, reads)
          now = now.dup << node.var if node.kind == :set && @names.include?(node.var)
          add_callee_sets(node, now, reads)
        end

        def visit_operands(node, state, reads)
          node.operand_nodes.reject { |operand| operand.kind == :else }.reduce(state) { |now, operand| visit(operand, now, reads) }
        end

        # +state+ after +node+ runs the routines it calls: what each reads before it sets is read here, and the one
        # routine a call runs sets what it sets. A call of one of several, or a case, may run none: nothing it sets
        # counts after it.
        def add_callee_sets(node, state, reads)
          callees = node.callees.select { |callee| @routines.key?(callee) }
          return state if callees.empty?

          effects = callees.map { |callee| effect_of(callee) }
          effects.each { |effect| reads.merge(effect.reads_before_sets - state) }
          node.kind == :call ? state | effects.first.sets : state
        end
      end
    end
  end
end
