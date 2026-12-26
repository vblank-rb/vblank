# frozen_string_literal: true

module VBlank
  module IR
    # A copy kept in a variable of its own, set once and read only before anything can change the
    # number it copied, is not needed: each read can work the number out again and get the same
    # answer. This finds such a copy in a finished tree and leaves it out, giving each read the
    # working-out instead. A copy is left as it is unless every condition is proven:
    #
    # - one `set` writes the copy, and nothing but plain reads names it anywhere else;
    # - the working-out reads only variables (Unchanging::READ_ONLY_VARIABLES);
    # - every read is in the lines that follow the `set` in the same block, before the first line
    #   that is not proven to leave those variables alone (Unchanging.left_alone_by?);
    # - nothing that runs outside the main flow names those variables: a timer's handler or a bend
    #   runs between any two lines of the game, and so does every routine either calls.
    #
    # A read may be in a routine that one line calls and nothing else names, where that line follows the `set` before
    # anything may change those variables and the routine's own lines read before they do: the routine's lines are the
    # lines that follow the call. The copy must not be named outside the main flow either, or the routine runs there too.
    #
    # The caller may know more: that a list is never read past its end, so a copy of its item reads it
    # later and gets the same answer where no line between changes the list (#drop!'s block); and that a
    # working-out costs more than a variable's read, so it is worth doing in the copy's place at most once.
    module UnneededCopies
      # The statements whose bodies run outside the main flow, when the console says so.
      HANDLER_KINDS = %i[on_timer scroll_rows].freeze

      # The statements that change a variable before they work out all they read: a loop sets its
      # index, then asks its stop test.
      WRITES_BEFORE_READING = %i[repeat].freeze

      module_function

      # Every name the statements outside the main flow mention (HANDLER_KINDS, and the routines
      # they call), or nil where one of them holds raw instructions, which can change anything.
      def names_outside_main_flow(program)
        handlers = program.walk.select { |node| HANDLER_KINDS.include?(node.kind) }
        routines = Reach.routines_called_from(program, handlers)
        bodies = handlers + program.walk.select { |node| node.kind == :func && routines.include?(node.name) }
        names = Set.new
        bodies.each do |body|
          body.walk do |node|
            return nil if node.kind == :raw

            names.merge(names_in(node))
          end
        end
        names
      end

      # Leave out the copy kept in the variable +name+ of +program+, if it is not needed (see the
      # module), and answer whether it was. +outside+ is #names_outside_main_flow's answer. The block
      # answers whether a list, by name, is never read past its end; with +worked_out_once+ a copy that is
      # read more than once as its block runs is kept.
      def drop!(program, name, outside, worked_out_once: false, &list_kept_to)
        drop_each!(program, [name], outside, worked_out_once: worked_out_once, &list_kept_to).any?
      end

      # Leave out each copy in +names+ that is not needed, in turn, as #drop! does, and answer the names
      # left out. The program is walked once for them all (Copies), not once for each: a big game makes
      # thousands of copies.
      def drop_each!(program, names, outside, worked_out_once: false, lists_read_surely: false, &list_kept_to)
        return [] if outside.nil?

        copies = Copies.new(program, names)
        later = LaterReads.of(program)
        names.select { |name| drop_copy!(copies, name, outside, worked_out_once, lists_read_surely, later, &list_kept_to) }
      end

      def drop_copy!(copies, name, outside, worked_out_once, lists_read_surely, later)
        set, reads = copies.writer_and_reads(name)
        worked_out_once ||= set && divides?(set.value)
        return false if set.nil? || (worked_out_once && reads > 1)

        unvouched = false
        read = Unchanging.reads(set.value) do |list|
          next true if block_given? && yield(list)

          unvouched = lists_read_surely
        end
        return false if read.nil? || [*read.variables, *read.lists].any? { |each_name| outside.include?(each_name) }
        # One read after its lines have run would be worked out there, from what the pass left.
        return false if later.include?(name) && !(read.variables.empty? && read.lists.empty?)

        container = copies.container(set)
        slots = slots_before_change(container, set, name, read, reads, (copies unless outside.include?(name)))
        return false unless slots && slots.length == reads
        return false if unvouched && !slots.all? { |slot| sure_test?(container, set, slot) }
        return false if worked_out_once && slots.any? { |slot| in_loop?(slot.node, container) }

        slots.each { |slot| fill_slot(slot, set.value) }
        container.children.delete_if { |child| child.equal?(set) }
        copies.note_dropped(name, set.value, slots.length)
        true
      end

      # Is the read at +slot+ one that runs every time +set+ does? A list read past its end stops
      # the game, so a copy of one is left out, where nobody vouches for the list, only where each
      # read asks whether the comparison it copied holds (#test_of_test?), is in a line that
      # follows +set+ in its own lines or in the question of a test there, never in the lines a
      # test holds, which may not run, and is not in a loop (#drop_copy!), where it would be worked
      # out on each round and the copy only once. The stop is then as sure to come as before, with
      # no line between that changes anything it reads. Any other read may work the number out
      # more than once as the lowering writes it, which costs more than the variable's.
      def sure_test?(container, set, slot)
        test_of_test?(slot, set.value) && read_surely?(container, set, slot) && !in_loop?(slot.node, container)
      end

      def read_surely?(container, set, slot)
        container.children.drop_while { |child| !child.equal?(set) }.drop(1).any? do |statement|
          statement.equal?(slot.node) || statement.operand_nodes.any? { |part| part.walk.any? { |inner| inner.equal?(slot.node) } }
        end
      end

      # Does working out +node+ take a division, a remainder or a fraction's division by a number the program does not
      # write in? A divisor written in (not 0, 1 or -1) is a number a lowering can work with at build time, but one the
      # game works out is a real division on any console, dearest for a fraction. A copy of that is worth working out
      # in place of its reads only once: a walk that reads it on each round would divide on each round.
      def divides?(node)
        node.walk.any? do |inner|
          next false unless inner.kind == :div_fix || (inner.kind == :binop && %i[/ %].include?(inner.op))

          divisor = inner.rhs
          !(divisor.kind == :int && divisor.value.abs > 1)
        end
      end

      # What a program holds of each copy by name, from one walk: its `set`s, how many times it is
      # read, how many other nodes name it, and the statement each `set` is a line of. Kept true as
      # copies are left out (#note_dropped), so each answer is the one a fresh walk would give.
      class Copies
        def initialize(program, names)
          @wanted = names.to_set
          @sets = Hash.new { |sets, name| sets[name] = [] }
          @reads = Hash.new(0)
          @others = Hash.new(0)
          @containers = {}.compare_by_identity
          @mentions = Hash.new(0)
          @routines = {}
          program.walk do |node|
            names = UnneededCopies.names_in(node).uniq
            count(node, 1, names)
            note_routine_mentions(node, names)
            node.children.each { |child| @containers[child] ||= node if wanted_set?(child) }
          end
        end

        # The one `set` of +name+ and how many times +name+ is read, or nil where anything else names it.
        def writer_and_reads(name)
          return nil if @others[name].positive? || !@sets[name].one?

          [@sets[name].first, @reads[name]]
        end

        # The statement whose lines hold +set+: the first met in the walk.
        def container(set) = @containers.fetch(set)

        # The func +statement+ calls, where it is a `call` and nothing else in the program names that func: its one call.
        def routine_called_once_by(statement)
          return nil unless statement.kind == :call && @mentions[statement.target] == 1

          @routines[statement.target]
        end

        # The copy +name+ is left out: its `set` is gone and its reads became +filled+ fresh copies of
        # +working_out+, so what that reads is read +filled+ times where it was read once.
        #--
        # A working-out reads only variables and lists (Unchanging.reads), so it holds no `set`.
        #++
        def note_dropped(name, working_out, filled)
          [@sets, @reads, @others].each { |counts| counts.delete(name) }
          working_out.walk { |node| count(node, filled - 1, UnneededCopies.names_in(node).uniq) }
        end

        private

        # A func is told apart from the nodes that name it, so each name counts the nodes outside the func that hold it.
        def note_routine_mentions(node, names)
          return @routines[node.name] = node if node.kind == :func

          names.each { |each_name| @mentions[each_name] += 1 }
        end

        def wanted_set?(node) = node.kind == :set && @wanted.include?(node.var)

        # +names+ is each name +node+'s operands hold, once.
        def count(node, times, names)
          names.each do |name|
            next unless @wanted.include?(name)

            if node.kind == :var_ref && node.name == name then @reads[name] += times
            elsif node.kind == :set && node.var == name then @sets[name] << node
            else @others[name] += times
            end
          end
        end
      end

      # Is +node+ in lines inside +container+ that may run more than once as it runs: those of anything but a test?
      def in_loop?(node, container)
        container.children.any? do |statement|
          statement.walk.any? { |inner| !inner.leaf? && !Unchanging::TESTS.include?(inner.kind) && inner.walk.any? { |each_node| each_node.equal?(node) } }
        end
      end

      # Leave out each copy in +names+ that one `set` gives another variable's number and nothing
      # else writes: every read of it reads that variable instead. Answers the names left out.
      #
      # Such a copy is what a place handed another's variable keeps of its own, in case game code
      # gives it a number. Where no line does, the place only reads
      # the number, and it reads the other's variable as it stands, as one handed it always has:
      # no copy, and the same program as with none.
      def drop_unwritten!(program, names)
        wanted = names.to_set
        sets = {}
        written = Set.new
        program.walk do |node|
          next if node.kind == :var_ref

          if node.kind == :set && wanted.include?(node.var) && node.value.kind == :var_ref
            written << node.var if sets.key?(node.var)
            sets[node.var] = node
          else
            names_in(node).each { |name| written << name if wanted.include?(name) }
          end
        end
        dropped = sets.reject { |name, _| written.include?(name) }
        return [] if dropped.empty?

        replace_reads(program, dropped)
        remove_sets(program, dropped.values)
        dropped.keys
      end

      # Where a draw into a hidden variable (three lines: the state set in, made positive, and
      # reduced to the range) is followed by one line that copies it to a variable, draw into that
      # variable and leave the copy out, so `x = rand(0..4)` costs what `roll :x, 0..4` does.
      # Only where the hidden variable is named nowhere else, +usable+ says the variable may be
      # drawn into, and the three lines do not name it. Answers the hidden variables left out.
      def draw_into_copies!(program, temps, &usable)
        wanted = temps.to_set
        named = Hash.new(0)
        program.walk { |node| names_in(node).each { |name| named[name] += 1 if wanted.include?(name) } }
        gone = []
        program.walk do |node|
          next if node.leaf?

          lines = node.children
          lines.each_index do |at|
            temp = drawn_temp(lines, at, wanted)
            next unless temp

            to = lines[at + 3].var
            window = lines[at, 3]
            mentions = Hash.new(0)
            window.each { |line| line.walk { |each| names_in(each).each { |name| mentions[name] += 1 } } }
            next unless mentions[temp] == named[temp] - 1 && mentions[to].zero? && usable.call(to)

            lines[at, 4] = window.map { |line| rename_draw(line, temp, to) }
            gone << temp
          end
        end
        gone
      end

      # The temporary +lines+ draws into at +at+, where four lines there are the draw and its copy.
      def drawn_temp(lines, at, wanted)
        first, second, third, copy = lines[at, 4]
        return nil unless copy && first.kind == :set && second.kind == :abs && third.kind == :set && copy.kind == :set

        temp = first.var
        return nil unless wanted.include?(temp) && second.var == temp && third.var == temp
        return nil unless copy.value.kind == :var_ref && copy.value.name == temp && copy.var != temp

        temp
      end

      # +line+ with the variable +from+ it writes and reads named +to+.
      def rename_draw(line, from, to)
        renamed = line.copy
        renamed.walk do |node|
          node.set_operand(:var, to) if %i[set abs].include?(node.kind) && node.var == from
          node.set_operand(:name, to) if node.kind == :var_ref && node.name == from
        end
        renamed
      end

      # Leave out each variable in +names+ that nothing reads: every node naming it is a `set` whose working-out
      # changes nothing (Unchanging.value?), so the sets go and nothing else changes. Answers the names left out.
      def drop_unread!(program, names)
        wanted = names.to_set
        sets = Hash.new { |found, name| found[name] = [] }
        named = Set.new
        program.walk do |node|
          if node.kind == :set && wanted.include?(node.var) && Unchanging.value?(node.value)
            sets[node.var] << node
            names_in(node.value).each { |name| named << name if wanted.include?(name) }
          else
            names_in(node).each { |name| named << name if wanted.include?(name) }
          end
        end
        unread = sets.keys.reject { |name| named.include?(name) }
        remove_sets(program, unread.flat_map { |name| sets[name] }) unless unread.empty?
        unread
      end

      # Leave out each `set` of a name in +names+ that a later `set` of it in the same lines gives
      # another number before anything can read the first: the lines between are proven to leave the
      # name alone (Unchanging.left_alone_by?, so no call, wait or loop) and none of them names it. The
      # set left out changes nothing as it is worked out (Unchanging.value?), and the later one does not
      # read the name. Answers how many sets were left out.
      #
      # A number written in the game that a later line of the pass changes is one such set: by hand the
      # build keeps it known until it is first written, and writes nothing for it.
      def drop_overwritten!(program, names)
        wanted = names.to_set
        overwritten = []
        program.walk { |node| overwritten.concat(overwritten_in(node.children, wanted)) unless node.leaf? }
        remove_sets(program, overwritten) unless overwritten.empty?
        overwritten.size
      end

      # The `set`s in +lines+ that a later line overwrites (#drop_overwritten!).
      def overwritten_in(lines, wanted)
        lines.each_with_index.filter_map do |line, at|
          next unless line.kind == :set && wanted.include?(line.var) && Unchanging.value?(line.value)

          line if overwritten_after?(lines.drop(at + 1), line.var)
        end
      end

      # Does a `set` of +name+ in +lines+ give it a number on every way on from before them, before
      # any way reads it? That is when an earlier set is dead (live variable analysis). Only the way
      # straight down is proven: a line passed neither names nor may change the variable, and
      # control goes on from it to the next one. A `break` or a `next` in it is another way on,
      # which the later set is not on.
      def overwritten_after?(lines, name)
        lines.each do |line|
          return !line.value.walk.any? { |node| read_of?(node, name) } if line.kind == :set && line.var == name
          return false if LoopJumps.escapes?(line) || !Unchanging.left_alone_by?(line, [name])
          return false if line.walk.any? { |node| names_in(node).include?(name) }
        end
        false
      end

      # Each read of a name in +sets+ becomes a read of what its `set` gave it.
      def replace_reads(program, sets)
        program.walk do |node|
          node.attrs.each do |field, held|
            if held.is_a?(Array)
              next unless held.any? { |each_held| dropped_read?(each_held, sets) }

              node.set_operand(field, held.map { |each_held| dropped_read?(each_held, sets) ? sets[each_held.name].value.copy : each_held })
            elsif dropped_read?(held, sets)
              node.set_operand(field, sets[held.name].value.copy)
            end
          end
        end
      end

      def dropped_read?(held, sets) = held.is_a?(Node) && held.kind == :var_ref && sets.key?(held.name)

      def remove_sets(program, sets)
        removed = ->(child) { sets.any? { |set| set.equal?(child) } }
        containers = program.walk.select { |node| node.children.any?(&removed) }
        containers.each { |node| node.children.delete_if(&removed) }
      end

      # Where +name+ is read in the lines after +set+ in +container+, each a Slot, or nil where it is
      # read after a line that may change what +read+ (Unchanging::Reads) names. A line that changes one and reads
      # +name+ too works the number out first only where it holds no lines of its own, and is no
      # loop: a `repeat` sets its index before it asks its stop test (Reference#exec_repeat), so
      # a stop test reads after the write. A line that changes a list works its numbers out first
      # where it only puts one in an item. Once the +reads+ the whole program holds are found, no later
      # line can hold one, so the lines after are not looked at.
      def slots_before_change(container, set, name, read, reads, copies = nil)
        after = container.children.drop_while { |child| !child.equal?(set) }.drop(1)
        slots_in_lines(after, name, read, reads, copies)
      end

      # Where +name+ is read in +lines+, run in turn, each a Slot, or nil where one is read after a line that may change
      # what +read+ names (#slots_before_change). The walk stops once +reads+ are found, where it is given.
      def slots_in_lines(lines, name, read, reads = nil, copies = nil)
        slots = []
        open = true
        lines.each do |statement|
          break if reads && slots.length == reads

          routine = copies&.routine_called_once_by(statement)
          found = routine ? slots_in_lines(routine.children, name, read, nil, copies) : slots_holding(statement, name)
          return nil if found.nil? || (!found.empty? && !open)
          next slots.concat(found) if routine.nil? && Unchanging.reads_left_alone_by?(statement, read)
          if routine
            # What the routine's lines change is not looked at past the call: the reads are all found by then.
            slots.concat(found)
            open = false
            next
          end

          unless found.empty?
            read_first = slots_read_first(statement, name, read, found, copies) or return nil
            slots.concat(read_first)
          end
          open = false
        end
        slots
      end

      # The reads +found+ of +name+ in +statement+, a line that may change what +read+ names, where each comes before
      # any change: or nil. A line with no lines of its own does where it works its numbers out first. A test works its
      # question out before either side runs, and each side's lines run in turn, so a read in the question, or in a
      # side before the side's first line that may change them, comes first too. A loop's test is asked again after
      # its lines run, so a loop is none of these.
      def slots_read_first(statement, name, read, found, copies = nil)
        return found if statement.leaf? && works_out_first?(statement, read)
        return nil unless statement.kind == :if

        sides = [statement.children, statement.else&.children || []].map { |lines| slots_in_lines(lines, name, read, nil, copies) }
        return nil if sides.any?(&:nil?)

        # A test holds lines in its question and its two sides alone, so these are every read +found+ holds.
        [*slots_holding(statement.cond, name), *sides.flatten]
      end

      # The statements that put a number in a variable or a list, once it is worked out.
      PUT_A_NUMBER = [*(Unchanging::VARIABLE_WRITERS.keys - WRITES_BEFORE_READING), *Unchanging::LIST_ITEM_WRITES, :list_push].freeze

      # Does +statement+, which holds no lines of its own, work its numbers out before it changes what +read+ names?
      def works_out_first?(statement, read)
        read.lists.empty? ? !WRITES_BEFORE_READING.include?(statement.kind) : PUT_A_NUMBER.include?(statement.kind)
      end

      # One operand that holds a read of the copy: +node+'s operand +field+, at +index+ where the
      # operand is an Array of nodes.
      Slot = Data.define(:node, :field, :index)

      def slots_holding(statement, name)
        found = []
        statement.walk.each do |node|
          node.attrs.each do |field, held|
            if held.is_a?(Array)
              held.each_index { |at| found << Slot.new(node, field, at) if read_of?(held[at], name) }
            elsif read_of?(held, name)
              found << Slot.new(node, field, nil)
            end
          end
        end
        found
      end

      def read_of?(held, name) = held.is_a?(Node) && held.kind == :var_ref && held.name == name

      # The comparisons, whose answer is 1 where they hold and 0 where they do not.
      COMPARISONS = %i[== != < <= > >=].freeze

      # Put a fresh copy of +working_out+ where +slot+ read the copy. A copy of a test asked whether it
      # holds (`copy != 0`) is the test itself, so the read becomes the test rather than a test of it:
      # a true or false handed on through methods is one comparison however many it passed through.
      def fill_slot(slot, working_out)
        return become_test(slot.node, working_out) if test_of_test?(slot, working_out)

        if slot.index.nil?
          slot.node.set_operand(slot.field, working_out.copy)
        else
          held = slot.node.operand_named(slot.field).dup
          held[slot.index] = working_out.copy
          slot.node.set_operand(slot.field, held)
        end
      end

      # Is +slot+ the left side of `copy != 0`, and +working_out+ a comparison?
      def test_of_test?(slot, working_out)
        node = slot.node
        slot.index.nil? && slot.field == :lhs && node.kind == :binop && node.op == :!= && node.rhs.kind == :int && node.rhs.value.zero? &&
          working_out.kind == :binop && COMPARISONS.include?(working_out.op)
      end

      # +node+, a `copy != 0`, made the comparison +test+ itself.
      def become_test(node, test)
        node.set_operand(:op, test.op)
        node.set_operand(:lhs, test.lhs.copy)
        node.set_operand(:rhs, test.rhs.copy)
      end

      # Every name +node+'s operands hold, a variable's among them.
      def names_in(node)
        found = []
        node.attrs.each_value { |held| add_names(held, found) }
        found
      end

      # Adds to +found+ the Symbols in +held+, an operand, or in the Arrays inside it at any depth.
      def add_names(held, found)
        if held.is_a?(Array)
          held.each { |inside| add_names(inside, found) }
        elsif held.is_a?(Symbol)
          found << held
        end
      end
    end
  end
end
