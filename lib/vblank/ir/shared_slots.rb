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
    # - it holds the same kind of number as the other (a fraction of other bits is another kind, and so
    #   is a number the console keeps in fewer bytes: sharing, it would take as many as the other);
    # - the lines from its first to its last name, widened over any loop that holds one of them (a loop
    #   runs its lines again), do not meet the other's.
    #
    # A routine's variables are given to another routine's only where neither can run inside the other, however
    # deep the calls go (Nesting): then at most one of them is running at any moment, and what one held is dead
    # when it ends. The main flow's own variables are given only to one another, since it calls any routine
    # from the middle of its lines.
    module SharedSlots
      # The statements a variable's lines may sit under. A loop widens the variable's lines to the whole loop.
      PATH_KINDS = %i[program loop if else func repeat].freeze

      # The statements that run their lines again: a `repeat`, and the game's loop, which runs them every pass.
      LOOP_KINDS = %i[loop repeat].freeze

      # One mention of a variable: where it falls in the order the lines run, and what it is a line of.
      Mention = Data.define(:position, :node, :group, :loops, :lists)

      # A line that runs another routine or waits for the next frame, where it falls in the order the lines run and
      # the routine it is a line of (nil for the main flow). A variable held across one is held across what it runs.
      Break = Data.define(:position, :group, :kind)

      module_function

      # Rename the variables in +candidates+ that can share a slot, in +program+, and answer the names given
      # up, so a caller can forget them. With +across_routines+ false a routine's variables are given only to its own, as
      # a program built in parts needs, where each part's text must be the same built alone. +outside+ is UnneededCopies.names_outside_main_flow's answer, and
      # +kind_of+ answers the kind of variable a name is, its fraction bits and its width (equal kinds may share).
      #
      # A variable in +narrow+ is one proven to hold a small number. It takes no slot where that
      # would undo the proof, as it does where the two would then be worked out from themselves by a
      # sum (SumChains).
      def share!(program, candidates, outside, across_routines: true, narrow: Set.new, &kind_of)
        return [] if outside.nil?

        scan = Scan.new(candidates.to_set - outside)
        scan.run(program)
        apart = NarrowNumbersApart.new(program, narrow) unless narrow.empty?
        renames = across_routines ? renames_across_routines(scan, apart, &kind_of) : renames_within_routines(scan, apart, &kind_of)
        scan.rename!(renames)
        renames.keys
      end

      # Each routine's variables given only to that routine's own, and the main flow's to its own.
      def renames_within_routines(scan, apart = nil, &kind_of)
        scan.spans.group_by { |span| [span.group, yield(span.name)] }.values.flat_map { |group| slots_of(group, apart) }.to_h
      end

      # The main flow's variables given only to its own, and each routine's to those of a routine it is not nested with.
      def renames_across_routines(scan, apart = nil, &kind_of)
        nesting = Nesting.of(scan.program)
        spans = span_renames(scan, scan.spans, nesting, apart, &kind_of)
        spans.merge(HandedOverSlots.renames(scan, nesting, apart, &kind_of))
      end

      # The renames, by the name whose slot is taken, of those of +spans+, lines of +scan+'s
      # program, that can share one (see #renames_across_routines).
      def span_renames(scan, spans, nesting, apart = nil)
        brief, kept = spans.partition { |span| brief?(scan, span) }
        grouped = kept.group_by { |span| [span.group.nil?, yield(span.name)] }
        within = grouped.flat_map do |(main_flow, _), group|
          main_flow ? slots_of(group, apart) : slots_across_routines(group, nesting, apart)
        end.to_h
        briefs = brief.group_by { |span| yield(span.name) }.values
        within.merge(briefs.flat_map { |group| slots_of(group, apart) }.to_h)
      end

      # Does nothing else run between the first line of +span+ and its last? With no call and no
      # wait between, no routine and no frame runs while the variable is alive, so it is never alive
      # with a variable of any other routine, however the routines call each other, and the main
      # flow's can share with them too. A span can end on the call or the wait itself: where the
      # variable's lines take in a whole loop, the loop's last statement can be one, and the next
      # turn reads the variable after it.
      def brief?(scan, span)
        scan.breaks.none? do |stop|
          stop.group == span.group && stop.position > span.first && stop.position <= span.last
        end
      end

      # What the variables of +group+ take as the names they share: each one's name, by the name of the first
      # variable whose slot it takes. Greedy, in the order the lines first name them.
      def slots_of(group, apart = nil)
        slots = [] # [name, last line] of each
        group.sort_by(&:first).filter_map do |span|
          slot = slots.find { |name, last| last < span.first && !apart&.apart?(span.name, name) }
          if slot
            apart&.join(span.name, slot[0])
            slot[1] = span.last
            [span.name, slot[0]]
          else
            slots << [span.name, span.last]
            nil
          end
        end
      end

      # Like #slots_of, for the variables of routines: a variable takes a slot where each routine already using it
      # cannot run inside this variable's routine, or inside which this one cannot run, and where one of the
      # same routine ended before this one's first line.
      def slots_across_routines(group, nesting, apart = nil)
        slots = [] # [name, the last line of each routine's variables in it] of each
        group.sort_by(&:first).filter_map do |span|
          slot = slots.find { |name, lasts| fits_slot?(lasts, span, nesting) && !apart&.apart?(span.name, name) }
          if slot
            apart&.join(span.name, slot[0])
            slot[1][span.group] = span.last
            [span.name, slot[0]]
          else
            slots << [span.name, { span.group => span.last }]
            nil
          end
        end
      end

      def fits_slot?(lasts, span, nesting)
        return lasts[span.group] < span.first if lasts.key?(span.group)

        lasts.keys.none? { |other| nesting.nested?(span.group, other) }
      end

      # Which of the variables +narrow+, each proven to hold a small number, may not take another's
      # slot: those that would then be worked out from themselves by a sum (SumChains), which no
      # proof bounds.
      class NarrowNumbersApart
        def initialize(program, narrow)
          @narrow = narrow
          @chains = SumChains.new(program)
        end

        def apart?(name, slot) = @narrow.include?(name) && @chains.loop_if_joined?(name, slot)

        def join(name, slot) = @chains.join(name, slot)
      end

      # Which routines can run inside which, from the calls the routines make: a call, a call of one of a few, a case.
      class Nesting
        def self.of(program) = new(program)

        # The routines that can run inside +name+, however deep the calls go.
        def inside(name) = @inside.fetch(name)

        def initialize(program)
          direct = program.walk.select { |node| node.kind == :func }.to_h do |func|
            [func.name, Reach.routines_named(Reach.statements_under(func))]
          end
          @inside = direct.keys.to_h { |name| [name, reached_from(name, direct)] }
        end

        # Can either of +one+ and +other+, routines of the program, run inside the other?
        def nested?(one, other)
          @inside.fetch(one).include?(other) || @inside.fetch(other).include?(one)
        end

        private

        def reached_from(name, direct)
          found = Set.new
          waiting = direct.fetch(name).dup
          until waiting.empty?
            callee = waiting.shift
            next if found.include?(callee) || !direct.key?(callee)

            found << callee
            waiting.concat(direct.fetch(callee))
          end
          found
        end
      end

      # The lines of a variable from its first to its last, and the routine it is in (nil for the main flow).
      Span = Data.define(:name, :first, :last, :group)

      # One walk of a program in the order its lines run (an `if`'s test, then its lines, then its `else`'s).
      class Scan
        # With +places_only+, the caller gives the variables one place without renaming them
        # (IR::ScratchSlots), so more can share: a counter added to after its first set, and a
        # `repeat`'s index, which the loop sets for its whole length and only its own lines read.
        def initialize(wanted, places_only: false)
          @wanted = wanted
          @places_only = places_only
          @count = 0
          @mentions = Hash.new { |all, name| all[name] = [] }
          @refused = Set.new
          @loop_lines = {}.compare_by_identity
          @loop_groups = {}.compare_by_identity
          @breaks = []
        end

        # A Span for each `repeat`, the lines of its loop and the routine it is in, named by its
        # first line.
        def loop_spans
          @loop_groups.map do |node, group|
            lines = @loop_lines.fetch(node)
            Span.new(name: lines.first, first: lines.first, last: lines.last, group: group)
          end
        end

        # The `repeat` nodes, by the first line of each, which names its Span (#loop_spans).
        def loops_by_line = @loop_groups.keys.to_h { |node| [@loop_lines.fetch(node).first, node] }

        # The Break of each line that calls a routine (:call) or waits for the next frame (:wait), in the order the lines run.
        attr_reader :breaks

        def run(program)
          @program = program
          visit(program, nil, [], [])
        end

        # The program last run.
        attr_reader :program

        # A Span for each variable that meets every condition of the module.
        def spans
          @mentions.filter_map do |name, mentions|
            next if @refused.include?(name) || !starts_with_plain_set?(name, mentions)

            group = mentions.first.group
            next unless mentions.all? { |mention| mention.group == group }

            first, last = lines_of(mentions)
            Span.new(name: name, first: first, last: last, group: group)
          end
        end

        # The names the scan was asked about that some line names.
        def names = @mentions.keys

        # The lines of the program that name +name+, one Mention each, in the order the lines run; none for a name
        # no line names or one the scan was not asked about.
        def mentions_of(name) = @mentions.fetch(name, [])

        # Does a line name +name+ other than by a plain `set` or read, or sit under a statement a variable's lines
        # may not sit under?
        def refused?(name) = @refused.include?(name)

        # Is the first line to name +name+ a `set` that does not read it, and every other line a later line of the
        # list that `set` is a line of (see the module)?
        def plain_start?(name) = (mentions = mentions_of(name)).any? && starts_with_plain_set?(name, mentions)

        # The first and the last line of +name+, widened over each loop that holds one of its lines.
        def stretch_of(name) = lines_of(mentions_of(name))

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
          @loop_groups[node] = group if node.kind == :repeat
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
          @breaks << Break.new(position: position, group: group, kind: :wait) if node.kind == :wait_vblank
          @breaks << Break.new(position: position, group: group, kind: :call) unless node.callees.empty?
          names_of(node).each do |name|
            next unless @wanted.include?(name)

            set = node.kind == :set && node.var == name
            read = node.kind == :var_ref && node.name == name
            @refused << name unless set || read || repeat_counting_in?(node, name) || added_to?(node, name)
            @mentions[name] << Mention.new(position: position, node: node, group: group, loops: loops, lists: lists)
          end
        end

        def names_of(node) = UnneededCopies.names_in(node)

        # Is +node+ an add to +name+, one the scan treats as such (#initialize)?
        def added_to?(node, name) = @places_only && node.kind == :add && node.var == name

        # Does the `repeat` +node+ count its turns in +name+, as the scan asks (#initialize)?
        def repeat_counting_in?(node, name) = @places_only && node.kind == :repeat && node.index == name

        # Is the first line to name the variable a `set` that does not read it, and every line that reads it after a
        # `set` that does not, either an earlier line of a list that holds the read or a test that sets it in both arms?
        # A line that sets it without reading it needs no `set` before: it is another write inside the lines the
        # variable is alive over.
        def starts_with_plain_set?(name, mentions)
          first = mentions.min_by(&:position)
          return index_read_inside?(name, first, mentions) if repeat_counting_in?(first.node, name)
          return false unless plain_set?(first.node) && first.lists.last

          mentions.all? { |mention| mention.equal?(first) || plain_set?(mention.node) || set_before?(name, mention, mentions) }
        end

        def plain_set?(node) = node.kind == :set && node.value.walk.none? { |inner| inner.kind == :var_ref && inner.name == node.var }

        # Is every other line naming the loop's index +name+ a read inside the loop, +first+'s, and
        # none in its count? A read after it would find what the loop left, or, where it made no
        # turns, what was there before.
        def index_read_inside?(name, first, mentions)
          counts = first.node.count.walk
          return false if counts.any? { |inner| inner.kind == :var_ref && inner.name == name }

          mentions.all? do |mention|
            next true if mention.equal?(first)

            mention.node.kind == :var_ref && mention.loops.include?(first.node)
          end
        end

        # Does a `set` that does not read the variable come before +mention+ on every path to it?
        def set_before?(name, mention, mentions)
          mentions.any? { |other| other.position < mention.position && plain_set?(other.node) && later_line_of?(mention, other) } ||
            mention.lists.any? { |list, at| (0...at).any? { |index| sets_on_every_path?(list.children.fetch(index), name) } }
        end

        # Is +mention+ a line of a list +other+'s line is an earlier line of, or under such a later line?
        def later_line_of?(mention, other)
          holder, place = other.lists.last
          !holder.nil? && mention.lists.any? { |list, at| list.equal?(holder) && at > place }
        end

        # Does +line+, a line of the program, set +name+ without reading it on every path through it: itself such a
        # `set`, or a test with an else whose two arms each do?
        def sets_on_every_path?(line, name)
          return line.var == name && plain_set?(line) if line.kind == :set
          return false unless line.kind == :if && line.else

          [line.children, line.else.children].all? { |arm| arm.any? { |inner| sets_on_every_path?(inner, name) } }
        end

        # The first and the last line of +mentions+, widened over each loop that holds one of them, except a loop
        # that holds the first line too and is not a `repeat`: each time it runs its lines again the first line
        # sets the variable before any read. A loop that holds a read and not the `set` reads what an earlier
        # round left, so the variable is alive for the whole loop.
        def lines_of(mentions)
          first = mentions.min_by(&:position)
          # A loop's index is alive for the whole of its loop, and every loop outside that one sets
          # it afresh.
          index = @places_only && first.node.kind == :repeat
          lines = mentions.flat_map do |mention|
            widened = mention.loops.reject do |loop_node|
              (index || loop_node.kind == :loop) && first.loops.include?(loop_node)
            end
            [mention.position, *widened.flat_map { |loop_node| @loop_lines.fetch(loop_node).minmax }]
          end
          lines.concat(@loop_lines.fetch(first.node).minmax) if index
          lines.minmax
        end
      end
    end
  end
end
