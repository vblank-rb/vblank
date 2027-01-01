# frozen_string_literal: true

module VBlank
  module IR
    # Routines built from copies of one method, made one routine.
    #
    # The plain Ruby compiler works out every number it knows as it builds, so a method called in
    # each round of a loop written out with the round's number is built once for each number: a
    # board game that looks at each of its squares holds that method dozens of times. The copies are
    # alike but for the numbers written into them and the names of the variables each made for
    # itself. Where that is all that differs, one routine stands for them all: each number that
    # differs is a variable, set before each call to what that call's copy held.
    #
    # A copy that keeps its numbers written in is the quicker one, and all the copies together are
    # the bigger program. Both are weighed as shares of the whole, at one rate: copies are made one
    # routine where no pass gets longer by more than LONGER_FOR_SMALLER of what the program gets
    # smaller by, by every bound of the estimate (PassEstimate.bounds). So the many copies of a long
    # method are made one though most of a pass goes to them, and two copies of a loop over the
    # number they were built for are not, since that takes little out and is felt in every round.
    #
    # The numbers handed over take work memory, so a game with too little of it left for them is
    # built once more with no copies made one (VBlank.build).
    #
    # A routine that can reach itself by calls stays as its copies, since a run inside a run would
    # write over what the first was handed.
    #
    # The program does what it did. Every number was worked out while building, with Ruby's own
    # arithmetic, and only where it is written changes. So a number is taken out only where every
    # console takes a variable in its place (OPEN_OPERANDS), and copies that differ in anything else
    # (a name, a picture, a color, the shape of their lines) stay apart.
    #
    # A copy may also have named one of its variables otherwise. The one routine then holds a new
    # one in its place, and where that variable's number goes into the copy or comes out of it
    # (RoutineFlows), it is copied over before the call and back after it.
    #
    # Method: function merging, the numbers that differ made parameters. Rocha and others, "Function
    # Merging by Sequence Alignment" (2019), merge where the code saved is more than what is added,
    # and found the program slowed by it to be quick again once the routines that run most were left
    # out. Their count of runs came from playing the program; the estimate in place of it, and the
    # rate in place of a list of routines to leave out, are ours.
    module CopiedRoutines
      # The operands, by the kind of node, where a variable can stand for a number on every console.
      OPEN_OPERANDS = Ractor.make_shareable({ set: %i[value], add: %i[operand], sub: %i[operand],
                                              list_get: %i[index], list_set: %i[index value] })

      # The operators of a :binop whose two sides are open the same way. A multiply, a divide and a
      # shift are not: a lowering writes a number there as quicker code than it has for a variable.
      OPEN_OPERATORS = %i[+ - & | ^ == != < <= > >=].freeze

      # What a smaller program is worth: one part in a hundred of a pass for each ten in a hundred
      # of the program. That is VBlank's own choice, a cartridge smaller by some forty parts in a
      # hundred being worth a pass longer by four, and it is held to for one method's copies as for
      # a whole game's.
      #
      # Both sides are counts of nodes and not measurements, and a console may make a pass longer
      # by more or by less than its estimate (PassEstimate). test/merged_copies_cost_games.rb holds
      # the estimate to what the consoles take.
      LONGER_FOR_SMALLER = 0.1

      # A node is about one instruction, so this many bytes of code at least on a console whose
      # instructions are four bytes each, as those with a quick memory for code have.
      BYTES_A_NODE = 4

      # What a routine reads as, with the numbers that may differ taken out: +shape+ to compare two
      # copies by, +numbers+ each [node holding it, operand, number], and +temporaries+ the
      # variables of its own, in the order it names them.
      Outline = Data.define(:shape, :numbers, :temporaries)

      module_function

      # Makes one routine of the copies of +program+'s routines that differ only in numbers.
      # +origins+ maps a routine's name to what it was made from (a receiver and a method), and only
      # copies of one origin are made one. +temporaries+ are the variables the build made to hold a
      # value part way through a method. Routines in +kept+ are left alone, and so are those a
      # handler can run, between any two lines. The block declares each variable made to hand a
      # number over, told what it is like and the line of a call. Gives the temporaries no line
      # names any more.
      def merge!(program, origins, temporaries, kept:, kept_as:, &declare)
        outside = UnneededCopies.names_outside_main_flow(program)
        return [] if outside.nil? || origins.empty?

        Merge.new(program, origins, temporaries, outside, kept, kept_as, declare).run
      end

      # One run of #merge!.
      class Merge
        def initialize(program, origins, temporaries, outside, kept, kept_as, declare)
          @program = program
          @kept_as = kept_as
          @declare = declare
          @funcs = program.children.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
          handlers = program.walk.select { |node| UnneededCopies::HANDLER_KINDS.include?(node.kind) }
          excluded = Reach.routines_called_from(program, handlers).to_set.merge(kept).merge(named_by_number)
          @groups = origins.keys.select { |name| @funcs.key?(name) && !excluded.include?(name) }
                           .group_by { |name| origins.fetch(name) }.values.select { |names| names.size > 1 }
          # A number handed to a line that reads it later must stay in the variable the line names.
          @temporaries = (temporaries - outside.to_a - LaterReads.of(program).to_a).to_set
          @flows = RoutineFlows.new(program, @temporaries.to_a) unless @groups.empty?
          @merged_since_flows_read = Set.new
          @made = 0
          @removed = Set.new
          @handed = Set.new
          @unnamed = []
        end

        def run
          return [] if @groups.empty?

          separate_grouped_routines
          callees # read before any routine is made one, which changes what calls what
          @calls = @program.walk.select { |node| node.kind == :call }.group_by(&:target)
          @coalescing = CopyCoalescing.new(@program, @calls)
          @estimates = PassEstimate.bounds(@program)
          @nodes = @program.walk.count
          in_order_of_merging.each { |names| merge_group(names) }
          delete_removed_routines
          named = Set.new
          @program.walk { |node| node.attrs.each_value { |value| named << value if value.is_a?(Symbol) } }
          @unnamed.uniq.reject { |name| named.include?(name) }
        end

        private

        # The routines named by something other than a plain call, which only a call can hand a
        # number to.
        def named_by_number
          @program.walk.flat_map { |node| node.kind == :call ? [] : node.callees }
        end

        # Gives each routine that may be made one a copy of every value that another line of the
        # program holds too. The compiler can hold one read of a variable both in the routine that
        # sets it and in the caller's line that uses it, and a new name written into the routine's
        # must not reach the caller's, which may read its answer after a later call has written the
        # new one. Every other node stays the one it was: the builder knows some by the node itself
        # (the lines of a `drawing_for_local_player` block).
        def separate_grouped_routines
          grouped = @groups.flatten.to_set
          routines, others = @program.children.partition { |node| node.kind == :func && grouped.include?(node.name) }
          held = Set.new.compare_by_identity
          others.each { |node| node.walk { |each| held << each } }
          routines.each { |routine| copy_values_held_elsewhere(routine, held) }
        end

        # Puts a copy in place of each value under +node+ that is in +held+ already, and adds the
        # others to it.
        def copy_values_held_elsewhere(node, held)
          held << node
          node.children.each { |child| copy_values_held_elsewhere(child, held) }
          node.attrs.each do |name, value|
            own = value_of_its_own(value, held)
            node.set_operand(name, own) unless own.equal?(value)
          end
        end

        # +value+, what an operand holds, or where +held+ has it, or a value in it, one with a copy
        # of that.
        def value_of_its_own(value, held)
          case value
          when Node
            return value.copy if held.include?(value)

            copy_values_held_elsewhere(value, held)
            value
          when Array
            own = value.map { |each| value_of_its_own(each, held) }
            own.each_with_index.all? { |each, at| each.equal?(value[at]) } ? value : own
          else value
          end
        end

        # A routine's callees come first: a call made one routine sets its numbers in the lines of
        # its caller, where they are numbers that differ from one copy of the caller to the next.
        def in_order_of_merging
          @groups.sort_by.with_index { |names, at| [names.map { |name| depth_of(name) }.max, at] }
        end

        # The routines each routine calls by name, as the program now stands.
        def callees
          @callees ||= @funcs.transform_values do |func|
            Reach.routines_named(Reach.statements_under(func)).uniq.select { |name| @funcs.key?(name) }
          end
        end

        # Does the routine +from+ reach one of +targets+ by a call, or by calls of calls?
        def reaches?(from, targets)
          seen = Set.new
          waiting = callees.fetch(from).dup
          until waiting.empty?
            name = waiting.shift
            return true if targets.include?(name)

            waiting.concat(callees.fetch(name)) if seen.add?(name)
          end
          false
        end

        def depth_of(name)
          @depths ||= {}
          @depths.fetch(name) do
            @depths[name] = 0 # held while its callees are asked, so a routine that reaches itself ends
            @depths[name] = callees.fetch(name).map { |callee| depth_of(callee) + 1 }.max || 0
          end
        end

        def delete_removed_routines
          @program.children.delete_if { |node| node.kind == :func && @removed.include?(node.name) }
        end

        # Reads the flows again where one of the routines +names+ calls a routine made since they
        # were read. A caller shares with its callee the variable the callee answers in, and each
        # copy of the caller has another one, so the callers read as unlike. Once the callee is one
        # routine, the answer is copied out of it after each call (#call_one), and the variable it
        # is copied to is the caller's own.
        def read_flows_after_merges(names)
          return if names.none? { |name| callees.fetch(name).any? { |callee| @merged_since_flows_read.include?(callee) } }

          delete_removed_routines
          @flows = RoutineFlows.new(@program, @temporaries.to_a)
          @merged_since_flows_read.clear
        end

        def merge_group(names)
          read_flows_after_merges(names)
          outlines = names.to_h { |name| [name, outline_of(name)] }
          names.group_by { |name| outlines.fetch(name).shape }.each_value do |alike|
            # Copies that call one another, or themselves through any chain, stay apart.
            next if alike.size < 2 || alike.any? { |name| reaches?(name, alike) }

            merge_alike(alike, alike.map { |name| outlines.fetch(name) })
          end
        end

        def merge_alike(names, outlines)
          # The numbers that differ, one variable for all the places that differ alike.
          differing = (0...outlines.first.numbers.size).group_by { |at| outlines.map { |outline| outline.numbers[at].last } }
                                                       .reject { |values, _| values.uniq.size == 1 }
          coalesced = coalescible(names, outlines)
          return unless worth_merging?(names, outlines, differing, coalesced: coalesced)

          source = @calls.fetch(names.first, []).first&.source
          renamed = rename_own(names.first, outlines, source)
          renamed = coalesce(renamed, coalesced)
          handed = differing.map do |values, places|
            variable = make_variable(nil, source)
            places.each do |at|
              node, operand, = outlines.first.numbers[at]
              node.set_operand(operand, Build.var_ref(variable))
            end
            [variable, values]
          end
          call_one(names, handed, renamed)
          names.drop(1).each { |name| @removed << name }
          outlines.each { |outline| @unnamed.concat(outline.temporaries) }
          rename_routine(names)
        end

        # The variables of the copies' own, one for each place they name otherwise, as [the name
        # each copy has].
        def differing_temporaries(outlines)
          outlines.first.temporaries.each_index.map { |at| outlines.map { |outline| outline.temporaries[at] } }
                  .reject { |had| had.uniq.size == 1 }
        end

        # Of those that a call would copy in or out, the ones no call has to: each copy's routine
        # sets it before it reads it, and the lines that read it after a call can read the one
        # variable the routine will set (CopyCoalescing). Gives each with those reads.
        def coalescible(names, outlines)
          differing_temporaries(outlines).each_with_object({}) do |had, found|
            next unless names.each_with_index.any? { |name, member| copied?(name, had[member]) }

            answers = names.zip(had)
            next unless answers.all? { |name, variable| set_before_read?(name, variable) }

            reads = @coalescing.reads_after_calls(answers)
            found[had] = reads if reads
          end
        end

        def copied?(name, variable) = @flows.taken_in?(name, variable) || @flows.left_out?(name, variable)

        def set_before_read?(name, variable)
          @assignments ||= {}
          @assignments[name] ||= DefiniteAssignment.new(@funcs.fetch(name), flags: @temporaries - @flows.exchanged(name).to_a)
          @assignments[name].set_before_read?(variable)
        end

        # Makes each line that read a coalesced variable after a call read the routine's one
        # variable, and gives the renamed variables that are still copied.
        def coalesce(renamed, coalesced)
          done, copied = renamed.partition { |_, had| coalesced.key?(had) }
          done.each { |fresh, had| coalesced[had].each { |read| read.set_operand(:name, fresh) } }
          copied
        end

        # How many nodes longer a line of a copy is where the number in its +operand+ is read from a
        # variable, the copies that one pass can run being +nodes_in_a_pass+ nodes together. The
        # console's description gives it, for code in the quick memory of a console with one. Copies
        # too big for that memory together run from the cartridge, where every instruction takes
        # longer to fetch, and the one routine in their place can run from the quick memory. So for
        # those a read is counted as any other node is. Copies that only other states run are left
        # out of the sum: that memory can hold the few of one state where it could never hold all.
        def nodes_to_read_variable(operand, nodes_in_a_pass)
          console = @program.described_console
          return 1 if console.quick_code_bytes && nodes_in_a_pass * BYTES_A_NODE > console.quick_code_bytes

          operand == :index ? console.slot_at_variable_nodes : console.variable_read_nodes
        end

        # Is the program that much smaller with the copies +names+ made one that a pass may get as
        # much longer as it does? Setting a variable is two nodes at each call, and a number read
        # from a variable costs #nodes_to_read_variable, each time its line runs.
        def worth_merging?(names, outlines, differing, coalesced:)
          renamed = differing_temporaries(outlines).reject { |had| coalesced.key?(had) }
          at_a_call = names.each_with_index.to_h do |name, member|
            copied = renamed.sum { |had| [@flows.taken_in?(name, had[member]), @flows.left_out?(name, had[member])].count(true) }
            [name, 2 * (differing.size + copied)]
          end
          size = @funcs.fetch(names.first).walk.count
          saved = ((names.size - 1) * size) - names.sum { |name| at_a_call.fetch(name) * @calls.fetch(name, []).size }
          return false unless saved.positive?

          nodes_in_a_pass = @estimates.first.most_run_per_pass(names) * size
          @estimates.all? do |estimate|
            runs = estimate.runs_by_node(@funcs.fetch(names.first).children)
            read = differing.sum do |_, places|
              places.sum do |at|
                node, operand, = outlines.first.numbers[at]
                runs.fetch(node) * nodes_to_read_variable(operand, nodes_in_a_pass)
              end
            end
            estimate.longer_by_at_most?(LONGER_FOR_SMALLER * saved.fdiv(@nodes), at_a_call.transform_values { |nodes| nodes + read })
          end
        end

        # Gives the one routine of the copies +names+, called by the first of them until now, the
        # method's name with no copy's number. A method whose copies come in more than one shape
        # has a routine for each.
        def rename_routine(names)
          kept = names.first
          func = @funcs.delete(kept)
          method = kept.to_s.sub(/_\d+\z/, "")
          name = method.to_sym
          shape = 1
          name = :"#{method}_shape#{shape += 1}" while @funcs.key?(name)
          func.set_operand(:name, name)
          @funcs[name] = func
          @merged_since_flows_read << name
          names.each { |old| @calls.fetch(old, []).each { |call| call.set_operand(:target, name) } }
          callees[name] = callees.delete(kept)
          callees.each_value { |list| list.map! { |callee| names.include?(callee) ? name : callee }.uniq! }
        end

        # A variable of the routine +name+ that another copy named otherwise is given a new
        # variable, which the routine now holds in place of either. Gives each as [the new one, the
        # name each copy had].
        def rename_own(name, outlines, source)
          outlines.first.temporaries.each_with_index.filter_map do |temporary, at|
            had = outlines.map { |outline| outline.temporaries[at] }
            next if had.uniq.size == 1

            fresh = make_variable(temporary, source)
            @funcs.fetch(name).walk do |node|
              node.attrs.each { |operand, value| node.set_operand(operand, fresh) if value == temporary }
            end
            [fresh, had]
          end
        end

        def make_variable(like, source)
          variable = :"__handed_#{@made += 1}"
          @declare.call(variable, like, source)
          @handed << variable
          variable
        end

        # Every call of the routines +names+ made a call of the first, with what it is handed set
        # before it. A renamed variable whose number goes into a copy or out of it is copied to the
        # new one before the call and back after it.
        def call_one(names, handed, renamed)
          names.each_with_index do |name, member|
            carried_in = renamed.select { |_, had| @flows.taken_in?(name, had[member]) }
            carried_out = renamed.select { |_, had| @flows.left_out?(name, had[member]) }
            @calls.fetch(name, []).each do |call|
              before = carried_in.map { |fresh, had| Build.set(fresh, Build.var_ref(had[member])) }
              before += handed.map do |variable, values|
                value = values[member]
                Build.set(variable, value.is_a?(Symbol) ? Build.var_ref(value) : Build.int(value))
              end
              after = carried_out.map { |fresh, had| Build.set(had[member], Build.var_ref(fresh)) }
              put_around(call, before, after)
            end
          end
        end

        def put_around(call, before, after)
          lines = call.parent
          place = lines.children.index { |child| child.equal?(call) }
          [*before, *after].each { |line| line.source = call.source }
          after.reverse_each { |line| lines.insert_child(place + 1, line) }
          before.reverse_each { |line| lines.insert_child(place, line) }
          @coalescing.index_added_lines([*before, *after])
        end

        def outline_of(name)
          func = @funcs.fetch(name)
          @own = @temporaries - @flows.exchanged(name).to_a
          numbers = []
          temporaries = {}
          first_lines = func.children.take_while { |line| handed_on?(line) }.to_set
          shape = shape_of(func, numbers, temporaries, first_lines, root: true)
          Outline.new(shape: shape, numbers: numbers, temporaries: temporaries.keys)
        end

        # Is +line+ one that only hands a number or a variable's number on to the lines below it, as
        # a method's lines do with what it was given? At the start of a routine, where nothing has
        # written that variable yet, its number is the same read before the call.
        def handed_on?(line)
          line.kind == :set && own?(line.var) &&
            (line.value.kind == :int || (line.value.kind == :var_ref && !own?(line.value.name)))
        end

        def own?(name) = @own.include?(name) || @handed.include?(name)

        def shape_of(node, numbers, temporaries, first_lines, root: false)
          open = node.kind == :binop ? (OPEN_OPERATORS.include?(node.op) ? %i[lhs rhs] : []) : OPEN_OPERANDS.fetch(node.kind, [])
          operands = node.attrs.filter_map do |operand, value|
            next if root && operand == :name

            if operand == :value && first_lines.include?(node)
              numbers << [node, operand, value.kind == :int ? value.value : value.name]
              next [operand, :handed]
            end
            if value.is_a?(Node) && value.kind == :int && open.include?(operand)
              numbers << [node, operand, value.value]
              next [operand, :number]
            end
            [operand, part_of(value, numbers, temporaries, first_lines)]
          end
          lines = node.children.map { |child| shape_of(child, numbers, temporaries, first_lines) }
          [node.kind, operands, lines]
        end

        def part_of(value, numbers, temporaries, first_lines)
          case value
          when Node then shape_of(value, numbers, temporaries, first_lines)
          when Array
            value.map { |held| held.is_a?(Node) ? shape_of(held, numbers, temporaries, first_lines) : held }
          when Symbol
            @own.include?(value) ? [:own, temporaries[value] ||= temporaries.size, @kept_as.call(value)] : value
          else value
          end
        end
      end
    end
  end
end
