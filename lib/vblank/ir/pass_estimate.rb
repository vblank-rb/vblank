# frozen_string_literal: true

module VBlank
  module IR
    # How much work a pass of a game is, estimated from its lines alone, and how much longer a pass
    # gets where work is added to some of its routines.
    #
    # The work of a line is the number of nodes it is made of. How often a line runs is guessed:
    #
    # - A loop runs its lines as many times as its count says, and where the count is worked out as
    #   the game plays, as many times as the estimate is made with: ROUNDS_WHERE_UNKNOWN is the
    #   usual guess, and .bounds asks with that, with one round and with very many.
    # - Each side of an `if` runs half the time.
    # - A routine runs once for each run of a call of it, and a line that calls one of several runs
    #   each as often as the others.
    #
    # A game in several states (a title, a level, a menu) runs the lines of one of them on a pass,
    # so the arms of a `case` over one variable are not halved. Each is asked about as a pass of its
    # own, and the answer is about the one that gets longest, by its own length: a menu that runs
    # half as fast is not made good by a level that runs as it did. Each game loop is a pass of its
    # own too, and setup, which runs once, is in none.
    #
    # It is an estimate, for choices that are safe either way. A build has no play of the game to
    # count, so a test that is nearly always true is still counted as half. And a node counts the
    # same here wherever it stands, which on a console it does not: a list read or a comparison
    # takes longer than an assignment. What matters most to a merge is how much longer a line is
    # with a number read from a variable than with it written in. That is about a node on most
    # consoles, and more where the console's description says so
    # (Console::Description#variable_read_nodes).
    #
    # Method: static profile estimation, with the two guesses of Wu and Larus, "Static Branch
    # Frequency and Program Profile Analysis" (1994): a branch nothing is known about goes either
    # way half the time, and a loop goes round again 88 times in 100, as they took from Ball and
    # Larus's counts of real programs, which makes about 8 rounds. Their other guesses, by what a
    # test compares, are left out. That each state is a pass of its own, and asking with one round
    # and very many as well as eight, are ours.
    class PassEstimate
      ROUNDS_WHERE_UNKNOWN = 8

      # So many rounds that what a loop does in each is nearly all of the pass.
      ROUNDS_THAT_FILL_A_PASS = 1000

      # A `while` is a loop counted to a number no game reaches, which a test inside it ends. A
      # count from here up is one of those, and no count that the game wrote.
      LEAST_COUNT_OF_A_WHILE = 1 << 16

      # Some lines run once: how many +nodes+ they are, the +calls+ in them, each [routine, times],
      # and the +choices+ between states in them, each [a Run for each state, times].
      Run = Data.define(:nodes, :calls, :choices)

      # Three estimates of +program+: one where a loop of unknown rounds goes round once, as a loop
      # that catches up with the clock does, one where it goes round ROUNDS_WHERE_UNKNOWN times, and
      # one where it goes round ROUNDS_THAT_FILL_A_PASS times. No line tells such loops apart, so a
      # choice is safe where it holds by all three.
      #
      # For a pass with one such loop, the first and the last are enough. The work added to the pass
      # and its length each grow by the same amount with every round, so the one as a share of the
      # other moves steadily from what it is with one round towards what it is of a round alone, and
      # no count between gives a larger share than both ends.
      #
      # That is not so of two such loops, one in the other: the share can be largest at some count
      # between, which is why the usual guess is asked too. All unknown loops are taken to go round
      # equally often. So a pass where one of them goes round many times and another hardly ever is
      # not asked about, and there the choice rests on the guess.
      def self.bounds(program)
        [1, ROUNDS_WHERE_UNKNOWN, ROUNDS_THAT_FILL_A_PASS].map { |rounds| new(program, rounds_where_unknown: rounds) }
      end

      def initialize(program, rounds_where_unknown: ROUNDS_WHERE_UNKNOWN)
        @rounds_where_unknown = rounds_where_unknown
        routines, others = program.children.partition { |node| node.kind == :func }
        @routines = routines.to_h { |routine| [routine.name, run_of(routine.children)] }
        loops = program.walk.select { |node| node.kind == :loop }
        @passes = (loops.empty? ? [others] : loops.map(&:children)).map { |lines| run_of(lines) }
      end

      # Is every pass longer by +share+ of its length at most, where each run of a routine in
      # +added+ (its name => nodes) has that much more to do?
      def longer_by_at_most?(share, added) = most_over(share, added) <= 0

      # How many of the routines +names+ one pass can run: of the states it picks between, the one
      # that comes to most of them. Two picks in one pass by the same variable are each taken at
      # their own most, as they are for the length of a pass.
      def most_run_per_pass(names)
        names = names.to_set
        by_routine = {}
        @passes.map { |pass| routines_run(pass, names, by_routine).size }.max
      end

      # How often each node of +lines+, a routine's, runs for each run of the routine.
      def runs_by_node(lines)
        lines.each_with_object({}.compare_by_identity) { |line, runs| note_runs(line, 1, runs) }
      end

      private

      # What is +added+ to a pass less +share+ of its length, of the pass where that is most.
      def most_over(share, added)
        by_routine = {}
        @passes.map { |pass| over(pass, share, added, by_routine) }.max
      end

      def over(run, share, added, by_routine)
        called = run.calls.sum { |name, times| times * over_in_routine(name, share, added, by_routine) }
        chosen = run.choices.sum { |states, times| times * states.map { |state| over(state, share, added, by_routine) }.max }
        called + chosen - (share * run.nodes)
      end

      def over_in_routine(name, share, added, by_routine)
        by_routine.fetch(name) do
          by_routine[name] = 0 # a routine that comes back to itself is counted once
          by_routine[name] = added.fetch(name, 0) + (@routines.key?(name) ? over(@routines.fetch(name), share, added, by_routine) : 0)
        end
      end

      # Those of the routines +names+ that +run+ comes to, by any calls of calls.
      def routines_run(run, names, by_routine)
        called = run.calls.map { |name, _| routines_run_by(name, names, by_routine) }
        chosen = run.choices.map { |states, _| states.map { |state| routines_run(state, names, by_routine) }.max_by(&:size) }
        (called + chosen).reduce(Set.new, :|)
      end

      def routines_run_by(name, names, by_routine)
        by_routine.fetch(name) do
          own = names.include?(name) ? Set[name] : Set.new
          by_routine[name] = own # a routine that comes back to itself is counted once
          by_routine[name] = @routines.key?(name) ? own | routines_run(@routines.fetch(name), names, by_routine) : own
        end
      end

      def note_runs(node, times, runs)
        runs[node] = times
        inside = times * rounds_of(node)
        node.operand_nodes.each do |operand|
          asked = asked_every_round?(node, operand) ? inside : times
          operand.walk { |inner| runs[inner] = asked }
        end
        node.children.each { |child| note_runs(child, inside, runs) }
        note_runs(node.else, inside, runs) if node.branching? && node.else
      end

      def run_of(lines)
        counted = { nodes: 0, calls: [], choices: [] }
        lines.each { |line| count(line, 1, counted) }
        Run.new(**counted)
      end

      # Adds +node+, run +times+ times, to +counted+.
      def count(node, times, counted)
        states = states_of(node)
        # Two nodes for each state: the test of the variable, or its place in a table.
        counted[:nodes] += times * (states ? states.size * 2 : 1 + operand_work(node))
        return counted[:choices] << [states.map { |lines| run_of(lines) }, times] if states

        node.callees.each { |name| counted[:calls] << [name, times.fdiv(node.callees.size)] }
        inside = times * rounds_of(node)
        node.children.each { |child| count(child, inside, counted) }
        node.else.children.each { |child| count(child, inside, counted) } if node.branching? && node.else
      end

      # The nodes that +node+'s operands are worked out with, each as often as it is.
      def operand_work(node)
        node.operand_nodes.sum { |operand| operand.walk.count * (asked_every_round?(node, operand) ? rounds_of(node) : 1) }
      end

      # Is +operand+ of +node+ the test that a loop asks at the top of each round, as a `while`
      # does?
      def asked_every_round?(node, operand) = node.kind == :repeat && operand.equal?(node.stop_when) && operand.kind != :int

      # How many times the lines in +node+ run for each time it does.
      def rounds_of(node)
        case node.kind
        when :if then 0.5
        when :repeat
          known = node.count.kind == :int && node.count.value < LEAST_COUNT_OF_A_WHILE
          known ? node.count.value : @rounds_where_unknown
        else 1
        end
      end

      # The lines of each state that +node+ picks between by one variable: a `case` that calls a
      # routine for each, or an `if` and the `elsif`s after it that each ask for another number.
      # Nil for any other node.
      def states_of(node)
        return node.callees.map { |name| [Build.call(name)] } if node.kind == :case && node.callees.size > 1

        variable = compared_variable(node) or return
        states = [node.children]
        while node.else
          rest = node.else.children
          break states << rest unless rest.size == 1 && compared_variable(rest.first) == variable

          node = rest.first
          states << node.children
        end
        states if states.size > 1
      end

      # The variable that +node+, an `if`, asks to be one number.
      def compared_variable(node)
        test = node.cond if node.kind == :if
        test.lhs.name if test.is_a?(Node) && test.kind == :binop && test.op == :== && test.lhs.kind == :var_ref && test.rhs.kind == :int
      end
    end
  end
end
