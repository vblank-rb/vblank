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
    # Only a method whose copies make a program much bigger is made one routine: a copy of many
    # lines, made many times (LEAST_COPY_NODES, LEAST_NODES_SAVED). A copy that keeps its numbers
    # written in is the quicker one, so the rest stay as they were built. So does a routine that can
    # reach itself by calls, since a run inside a run would write over what the first was handed.
    #
    # The program does what it did. Every number was worked out while building, with Ruby's own
    # arithmetic, and only where it is written changes. So a number is taken out only where every
    # console takes a variable in its place (OPEN_OPERANDS), and copies that differ in anything else
    # (a name, a picture, a color, the shape of their lines) stay apart.
    #
    # A copy may also have named one of its variables otherwise. The one routine then holds a new
    # one in its place, and where that variable's number goes into the copy or comes out of it
    # (RoutineFlows), it is copied over before the call and back after it.
    module CopiedRoutines
      # The operands, by the kind of node, where a variable can stand for a number on every console.
      OPEN_OPERANDS = Ractor.make_shareable({ set: %i[value], add: %i[operand], sub: %i[operand],
                                              list_get: %i[index], list_set: %i[index value] })

      # The operators of a :binop whose two sides are open the same way. A multiply, a divide and a
      # shift are not: a lowering writes a number there as quicker code than it has for a variable.
      OPEN_OPERATORS = %i[+ - & | ^ == != < <= > >=].freeze

      # Where the two limits below came from: they were tried on one large game and on a few made-up
      # games of a few lines each. Copies of a short method made one routine ran slower, on the Game
      # Boy Color at half the frame rate, and the large game's copies are above both limits. So they
      # are safe defaults, not any console's limit: a wrong one costs a game size or speed, and
      # never changes what the game does.

      # A copy of fewer nodes than this is left as it is: setting its numbers before each call, and
      # the work a build can no longer do for a number it does not know, show in the time a pass
      # takes.
      LEAST_COPY_NODES = 200

      # Copies are made one routine only where that takes out at least this many nodes, as the
      # copies of a method that make a game too big for its console do.
      LEAST_NODES_SAVED = 6_000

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
                           .group_by { |name| origins.fetch(name) }.values.select { |names| worth_reading?(names) }
          @temporaries = (temporaries - outside.to_a - read_later.to_a).to_set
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
          # A routine's callees first: a call made one routine sets its numbers in the lines of its
          # caller, where they are numbers that differ from one copy of the caller to the next.
          @groups.sort_by { |names| names.map { |name| depth_of(name) }.max }.each { |names| merge_group(names) }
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

        # Would making one of all of +names+ take out as much as a merge must? Most games have no
        # such copies, and then nothing more is read of them.
        def worth_reading?(names)
          sizes = names.map { |name| @funcs.fetch(name).walk.count }
          names.size > 1 && sizes.max >= LEAST_COPY_NODES && sizes.sum - sizes.max >= LEAST_NODES_SAVED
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

        # The variables that a line can read after it has run, as a light reads its numbers again
        # before every frame: a number handed to such a line must stay in the variable it names.
        def read_later
          standing = @program.walk.select do |node|
            node.kind == :shade_outside || (node.kind != :func && node.class.role == :declaration)
          end
          standing.flat_map { |node| node.walk.flat_map { |inner| UnneededCopies.names_in(inner) } }.to_set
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
          size = @funcs.fetch(names.first).walk.count
          saved = ((names.size - 1) * size) - (names.size * differing.size * 2)
          return if size < LEAST_COPY_NODES || saved < LEAST_NODES_SAVED

          source = @calls.fetch(names.first, []).first&.source
          renamed = rename_own(names.first, outlines, source)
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
          otherwise = node.branching? && node.else ? shape_of(node.else, numbers, temporaries, first_lines) : nil
          [node.kind, operands, lines, otherwise]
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
