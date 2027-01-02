# frozen_string_literal: true

module VBlank
  module IR
    # What a run of a program can reach: the statements under the program, the routines it calls
    # however deep, and the variables it keeps. Every lowering asks the same questions of the
    # same tree, so the answers live here and each lowering makes the same routines and keeps the
    # same variables. A routine nothing calls is made by none of them: it never runs, and the
    # interpreter never complains of what is in it.
    module Reach
      # The variables the framework keeps the frame count in, first of every program's (IR::Frames).
      FRAME_VARIABLES = [Frames::COUNT, Frames::SEEN, Frames::STEP].freeze

      # The kinds of statement that hold a handler (#handlers).
      HANDLER_KINDS = %i[on_timer scroll_rows shade_outside].freeze

      module_function

      # The statements under +root+ and everything they hold, stopping at a routine's declaration,
      # at a bend and at what a timer does when it ticks: a routine's body runs where it is called,
      # a bend's as its lines are worked out and a tick's as its timer ticks, not where any of them
      # is written. The bend or the handler itself is still a statement there; what it holds is
      # found by asking for it as a root.
      def statements_under(root)
        found = [root]
        (root.children + root.operand_nodes).each do |node|
          found.concat(case node.kind
                       when :func then []
                       when :scroll_rows, :on_timer then [node]
                       else statements_under(node)
                       end)
        end
        found
      end

      def statements_from(*roots) = roots.flat_map { |root| statements_under(root) }

      # What a timer's ticks, a bend's rows and a light's rows run: each between any two
      # statements of the game.
      def handlers(program) = program.walk.select { |node| HANDLER_KINDS.include?(node.kind) }

      # The routines named by the statements in +nodes+.
      def routines_named(nodes)
        nodes.flat_map do |node|
          case node.kind
          when :call then [node.target]
          when :call_one_of then node.targets
          when :case then node.clauses.map(&:last)
          else []
          end
        end
      end

      # Every routine a run can reach from +program+ and +also+ (what a bend runs, what a timer
      # does when it ticks), following each into the routines it calls, in the order the routines
      # were declared.
      def routines(program, also: []) = routines_called_from(program, [program, *also])

      # Every routine of +program+ the statements under +roots+ call, however deep, in the order the
      # routines were declared. Those named in +without+ are passed over, with what only they call:
      # a lowering that draws what they draw its own way makes none of them.
      def routines_called_from(program, roots, without: [])
        funcs = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        routines_called_among(funcs, roots, without: without)
      end

      # ::routines_called_from for a caller that has the program's routines by name already, in
      # +funcs+: one that asks about many roots finds them once.
      def routines_called_among(funcs, roots, without: [])
        reached = []
        waiting = routines_named(statements_from(*roots))
        until waiting.empty?
          name = waiting.shift
          next if reached.include?(name) || without.include?(name) || !funcs.key?(name)

          reached << name
          waiting.concat(routines_named(statements_under(funcs.fetch(name))))
        end
        funcs.keys & reached
      end

      # Every statement and value a run of +program+ reaches, which is what a lowering builds: the
      # program's own, and what runs from power-on wherever it is written, each timer's handler and
      # each bend in force (+bends+, as RowBends names them), with the routines all of those call.
      def running(program, bends:)
        handlers = Nodes::OnTimer.of(program).values + bends
        funcs = program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        called = routines(program, also: handlers).map { |name| funcs.fetch(name) }
        statements_from(program, *called, *handlers)
      end

      # The nodes of +program+ that #running reaches, each once, in the order they are walked, with
      # the light where a run reaches a line that names it: the light works from power-on wherever
      # it is first written.
      def reachable_nodes(program)
        reached = {}.compare_by_identity
        run = running(program, bends: Backends::RowBends.of(program).nodes)
        run.concat(statements_under(LightScenes.light_of(program))) if light_named_in?(program, run)
        run.each { |node| reached[node] = true }
        program.walk.select { |node| reached.key?(node) }
      end

      # Whether a `spotlight` line of +program+ is in one of the routines among +statements+, or in
      # none. A program made with no verbs keeps no lines (IR::Nodes::Program#verb_sites).
      def light_named_in?(program, statements)
        return false unless LightScenes.light_of(program)

        routines = statements.filter_map { |node| node.name if node.kind == :func }
        program.verb_sites.fetch(:spotlight, []).any? { |site| !site.routine || routines.include?(site.routine) }
      end

      # Every variable +program+ names, the framework's own included, in the order they first
      # appear. Which of its operands name a variable each kind says (IR::Accesses). The
      # interpreter keeps a variable that has never been written as 0, so a lowering keeps every
      # one of these from power-on, at 0, and the program's own `set`s give it its first value.
      def variables(program)
        names = FRAME_VARIABLES.dup
        program.walk { |node| names.concat(node.own_variables_named) }
        names.uniq
      end
    end
  end
end
