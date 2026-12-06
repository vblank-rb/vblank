# frozen_string_literal: true

module VBlank
  module IR
    # Variables that are never alive together, given one variable between them.
    #
    # A game's own code keeps a copy of each number a method works from, and a game of a hundred methods
    # keeps a hundred such copies, though no two of them hold a number at the same moment: each is set,
    # read a few lines on, and then never read again until a later pass sets it afresh. The console's quick
    # memory is small, so this finds copies that cannot overlap and renames them to one variable.
    #
    # A variable is given up to another's slot only where every condition is proven:
    #
    # - it is named only by `set` and plain reads, in lines of the main flow or of one routine, under tests
    #   and loops and nothing else;
    # - its first line, in the order the lines run, is a `set` that does not read it, and every other line
    #   that names it is a later line of the same list of lines, so each time the `set` runs its reads follow it
    #   and what it held before is never read (a number made once and kept for later passes is not one);
    # - nothing outside the main flow names it (a timer's handler runs between any two lines);
    # - it holds the same kind of number as the other (a fraction of other bits is another kind);
    # - the lines from its first to its last name, widened over any loop that holds one of them (a loop
    #   runs its lines again), do not meet the other's.
    #
    # A routine's own variables are only given to one another: two routines can run one inside the other.
    module SharedSlots
      # The statements a variable's lines may sit under. A loop widens the variable's lines to the whole loop.
      PATH_KINDS = %i[program loop if else func repeat].freeze

      # The statements that run their lines again: a `repeat`, and the game's loop, which runs them every pass.
      LOOP_KINDS = %i[loop repeat].freeze

      # One mention of a variable: where it falls in the order the lines run, and what it is a line of.
      Mention = Data.define(:position, :node, :group, :loops, :lists)

      module_function

      # Rename the variables in +candidates+ that can share a slot, in +program+, and answer the names given
      # up, so a caller can forget them. +outside+ is UnneededCopies.names_outside_main_flow's answer, and
      # +kind_of+ answers the kind of number a variable holds (equal kinds may share).
      def share!(program, candidates, outside, &kind_of)
        return [] if outside.nil?

        scan = Scan.new(candidates.to_set - outside)
        scan.run(program)
        spans = scan.spans.group_by { |span| [span.group, kind_of.call(span.name)] }
        renames = spans.values.flat_map { |group| slots_of(group) }.to_h
        scan.rename!(renames)
        renames.keys
      end

      # What the variables of +group+ take as the names they share: each one's name, by the name of the first
      # variable whose slot it takes. Greedy, in the order the lines first name them.
      def slots_of(group)
        slots = [] # [name, last line] of each
        group.sort_by(&:first).filter_map do |span|
          slot = slots.find { |_, last| last < span.first }
          if slot
            slot[1] = span.last
            [span.name, slot[0]]
          else
            slots << [span.name, span.last]
            nil
          end
        end
      end

      # The lines of a variable from its first to its last, and the routine it is in (nil for the main flow).
      Span = Data.define(:name, :first, :last, :group)

      # One walk of a program in the order its lines run (an `if`'s test, then its lines, then its `else`'s).
      class Scan
        def initialize(wanted)
          @wanted = wanted
          @count = 0
          @mentions = Hash.new { |all, name| all[name] = [] }
          @refused = Set.new
          @loop_lines = {}.compare_by_identity
        end

        def run(program) = visit(program, nil, [], [])

        # A Span for each variable that meets every condition of the module.
        def spans
          @mentions.filter_map do |name, mentions|
            next if @refused.include?(name) || !first_is_a_set?(mentions)

            group = mentions.first.group
            next unless mentions.all? { |mention| mention.group == group }

            first, last = lines_of(mentions)
            Span.new(name: name, first: first, last: last, group: group)
          end
        end

        # Each name of +renames+ (given up, by the name that takes its slot) taken out of the program.
        def rename!(renames)
          @mentions.each do |name, mentions|
            into = renames[name] or next
            mentions.each { |mention| mention.node.set_operand(mention.node.kind == :set ? :var : :name, into) }
          end
        end

        private

        # +lists+ is each list of lines above +node+ it is in, as [the node holding the list, the line's place in it].
        def visit(node, group, loops, lists)
          group = node.name if node.kind == :func
          start = @count
          @count += 1
          note(node, start, group, loops, lists)
          loops = [*loops, node] if LOOP_KINDS.include?(node.kind)
          operands, after = node.operand_nodes.partition { |operand| operand.kind != :else }
          operands.each { |inner| visit_inner(node, inner, group, loops, lists) }
          node.children.each_with_index { |inner, at| visit_inner(node, inner, group, loops, [*lists, [node, at]]) }
          after.each { |inner| visit_inner(node, inner, group, loops, lists) }
          @loop_lines[node] = start..(@count - 1) if LOOP_KINDS.include?(node.kind)
        end

        # A line inside +parent+, refusing every variable it names where +parent+ holds lines and is not a kind
        # a variable's lines may sit under.
        def visit_inner(parent, inner, group, loops, lists)
          refuse_names_under(parent, inner) unless PATH_KINDS.include?(parent.kind) || parent.children.none? { |child| child.equal?(inner) }
          visit(inner, group, loops, lists)
        end

        def refuse_names_under(_parent, inner)
          inner.walk { |node| names_of(node).each { |name| @refused << name if @wanted.include?(name) } }
        end

        def note(node, position, group, loops, lists)
          names_of(node).each do |name|
            next unless @wanted.include?(name)

            @refused << name unless (node.kind == :set && node.var == name) || (node.kind == :var_ref && node.name == name)
            @mentions[name] << Mention.new(position: position, node: node, group: group, loops: loops, lists: lists)
          end
        end

        def names_of(node) = UnneededCopies.names_in(node)

        # Is the first line to name the variable a `set` that does not read it, and every other line that names it
        # a later line of the list the `set` is a line of?
        def first_is_a_set?(mentions)
          first = mentions.min_by(&:position)
          node = first.node
          return false unless node.kind == :set && node.value.walk.none? { |inner| inner.kind == :var_ref && inner.name == node.var }

          holder, place = first.lists.last
          return false if holder.nil?

          mentions.all? { |mention| mention.equal?(first) || mention.lists.any? { |list, at| list.equal?(holder) && at > place } }
        end

        # The first and the last line of +mentions+, widened over each loop that holds one of them, except a loop
        # that holds the first line too and is not a `repeat`: each time it runs its lines again the first line
        # sets the variable before any read. A loop that holds a read and not the `set` reads what an earlier
        # round left, so the variable is alive for the whole loop.
        def lines_of(mentions)
          first = mentions.min_by(&:position)
          lines = mentions.flat_map do |mention|
            widened = mention.loops.reject { |loop_node| loop_node.kind == :loop && first.loops.include?(loop_node) }
            [mention.position, *widened.flat_map { |loop_node| @loop_lines.fetch(loop_node).minmax }]
          end
          lines.minmax
        end
      end
    end
  end
end
