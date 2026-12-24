# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The lines of setup below the game's `game_loop`, which Ruby never runs: `game_loop` never comes back. The build
    # does come back from it, and runs setup to its end, and it walks the blocks of the `func` and `scene` lines after
    # that. So a line below the loop that changes a value would be seen by those blocks, and by nothing in Ruby.
    #
    # Only a declaration may stand there: a `func` or a `scene`, written with no receiver, a block, and literals for its
    # name and settings, since Ruby would never reach one either and the build needs it. Any other line of the game's
    # that runs once the loop has come back is refused, before it runs. A line watch (TracePoint) finds them, so a
    # method of the game's that a line below calls, or that runs `game_loop` and goes on, is refused too.
    #
    # ### When the source answers instead
    #
    # A line watch marks every method of the process, and Ruby never takes the marks off: its
    # compiler of hot methods (YJIT) then compiles them badly for the rest of the process. So the
    # watch is set only where the source does not say what Ruby runs once the loop came back. It
    # says so where each line on the way out to the game's block is a plain call of the next, in a
    # method or in the game's block, under tests alone: Ruby goes on with the statements after that
    # line, once. A line inside a block or a loop may run again, so there the watch is set
    # (#watch_needed?).
    #
    # A line watch sees a line as it starts. Code after `game_loop` on its own line would run unseen, so the loop must
    # be a line of its own, with nothing after it there and nothing kept of what it gives back.
    #
    # Method: the successors of a statement in structured control flow, read from its tree; ours
    # asks a line trace instead where a frame on the way out is a block's, which the source cannot
    # say runs once.
    class BelowLoop
      # The verbs that may be written below the loop.
      DECLARATIONS = %i[func scene].freeze

      # The folders whose lines are no game's: VBlank's own, Ruby's library, the emulator gems, the
      # installed gems, and Ruby's insides. Ruby runs a finalizer between two lines of the build, so
      # its lines must not count as the game's.
      NOT_THE_GAMES = Regexp.union(VBlank::LIBRARY_FOLDER, Source::RUBY_LIBRARY, *VBlank::EMULATOR_LIBRARIES,
                                   *Gem.path.map { |folder| "#{folder}/" }, "<internal:").then { |folders| /\A(?:#{folders})/ }.freeze

      # The line watch met a line below the loop that may not run there, its place ("game.rb:12") the message. An
      # Exception outside StandardError, so no rescue of the game's takes it for its own.
      class Reached < Exception # rubocop:disable Lint/InheritException -- a signal of the compiler's own
      end

      # Starts watching the lines setup runs once its loop came back, the loop run by the builder's
      # `game_loop`, whose frame is the first of +frames+, and those above it after. +setup+ is the
      # tree of the game's block (Source::Found), and +game+ the builder, whose `func` and `scene`
      # the game may have written over. Refuses a loop with more code after it on its line.
      def initialize(frames, setup, game)
        steps = calls_out(frames)
        trees = steps.map { |step| step.frame.path }.uniq.to_h { |file| [file, Prism.parse_file(file).value] }
        statements = trees.transform_values { |tree| nodes_of(tree, Prism::StatementsNode).flat_map(&:body) }
        # Each step's place in the source, found once, when it is first asked for.
        places = Hash.new { |found, step| found[step] = place_in_source(step, trees.fetch(step.frame.path), setup) }.compare_by_identity
        refuse_more_on_loop_line!(steps, statements, places)
        return unless watch_needed?(frames, steps, places, game)

        @allowed = statements.transform_values { |found| declaration_lines(found) }
        @watch = TracePoint.new(:line) { |point| (NOT_THE_GAMES.match?(point.path) || @allowed.fetch(point.path, NONE).include?(point.lineno)) or raise Reached, "#{File.basename(point.path)}:#{point.lineno}" }
        @watch.enable(target_thread: Thread.current)
      end

      # A line of a game file the loop was reached from (+frame+), and the name of the call it makes on the way there.
      Step = Data.define(:frame, :name)

      # Where in the source the call of a Step is: the +call+, a statement of its own, the +scope+
      # it is written in (a method or a block), the nodes +around+ it inside the scope, outermost
      # first, whether it is the +only_one+ of its name on its line, and whether the scope is the
      # game's block (+in_game_block+).
      Place = Data.define(:call, :scope, :around, :only_one, :in_game_block)

      NONE = Set.new.freeze

      def stop = @watch&.disable

      # The error for the line +reached+ (Reached) found.
      def self.refusal(reached)
        Refused.at(reached.message, "A line below `game_loop`",
                   why: "Ruby never comes back from `game_loop`, so it never runs this line. The build runs it, and the blocks of " \
                        "`func` and `scene` then read what the line changed.",
                   fix: "To fix this, move the line above `game_loop`. Only a `func` or a `scene` can be below `game_loop`, " \
                        "with a Symbol for its name and plain values for its settings.")
      end

      private

      # Can Ruby run a line of the game's below the loop that the source does not show to be a
      # declaration? False where each of +steps+, out to the game's block, was called by the next
      # with nothing of Ruby's or VBlank's in between, and only declarations of VBlank's own verbs
      # follow it. +places+ gives each step's Place.
      def watch_needed?(frames, steps, places, game)
        called = frames.drop_while { |frame| frame.path.start_with?(VBlank::LIBRARY_FOLDER) }
        return true unless steps.first&.name == :game_loop

        steps.each_with_index do |step, at|
          return true unless step.frame.equal?(called[at])

          place = places[step]
          return true unless place&.only_one && (place.in_game_block || place.scope.is_a?(Prism::DefNode))

          after = statements_after(place) or return true
          return true if after.any? && !place.in_game_block
          return after.any? && !(library_declarations?(game) && after.all? { |each| declaration?(each) && !tape_among?(each) }) if place.in_game_block
        end
        true
      end

      # The nodes Ruby goes through once, from the top down, on its way to a statement in one of
      # them.
      RUN_ONCE = [Prism::StatementsNode, Prism::IfNode, Prism::UnlessNode, Prism::ElseNode, Prism::CaseNode, Prism::WhenNode,
                  Prism::BeginNode].freeze

      # The Place of the call +step+ names, in its file's +tree+: the first statement of that name
      # on the line, in the game's block (+setup+) where the line is in it. Nil where no such call
      # is a statement of its own.
      def place_in_source(step, tree, setup)
        paths = paths_to(tree) { |node| node.is_a?(Prism::CallNode) && node.name == step.name && node.location.start_line == step.frame.lineno }
        statements = paths.select { |path| path[-2].is_a?(Prism::StatementsNode) }
        in_setup_file = step.frame.path == setup.file
        *above, call = statements.find { |path| in_setup_file && inside?(path.last, setup.node) } || statements.first
        return unless call

        at = above.rindex { |node| Source::SCOPES.any? { |kind| node.is_a?(kind) } }
        scope = above.fetch(at)
        Place.new(call: call, scope: scope, around: above.drop(at + 1), only_one: paths.one?,
                  in_game_block: in_setup_file && scope.location.start_offset == setup.node.location.start_offset)
      end

      # The nodes from +node+ down to each node the block picks.
      def paths_to(node, above = [], &picks)
        path = [*above, node]
        node.compact_child_nodes.flat_map { |child| paths_to(child, path, &picks) }.tap { |found| found.unshift(path) if picks.call(node) }
      end

      # The statements Ruby goes on with in the scope of +place+ once its call comes back, or nil
      # where the source does not say: a node on the way that may run the call again, or run other
      # code after it.
      def statements_after(place)
        around = place.around
        return unless around.first.equal?(place.scope.body) && around.last.is_a?(Prism::StatementsNode)
        return unless around.all? { |node| RUN_ONCE.any? { |kind| node.is_a?(kind) } }
        return if around.any? { |node| node.is_a?(Prism::BeginNode) && (node.rescue_clause || node.else_clause || node.ensure_clause) }

        [*around, place.call].each_cons(2).flat_map do |outer, inner|
          outer.is_a?(Prism::StatementsNode) ? outer.body.drop(outer.body.index { |each| each.equal?(inner) } + 1) : []
        end
      end

      # Are `func` and `scene` of +game+ VBlank's own, with no method of the game's in front?
      def library_declarations?(game)
        DECLARATIONS.all? { |verb| game.method(verb).source_location.first.start_with?(VBlank::LIBRARY_FOLDER) }
      end

      # Does the declaration +node+ read a tape among its settings? The game can hold a `Tape` of
      # its own by that name, whose `read` is a method of the game's.
      def tape_among?(node) = !node.arguments.nil? && nodes_of(node.arguments, Prism::CallNode).any?

      # Every node of the +kinds+ in +node+'s tree.
      def nodes_of(node, *kinds, found: [])
        found << node if kinds.any? { |kind| node.is_a?(kind) }
        node.compact_child_nodes.each { |child| nodes_of(child, *kinds, found: found) }
        found
      end

      # The lines of game files, outward from the builder's `game_loop`, the first of +frames+, each with the call it
      # makes (Step). A method of Ruby's own (`instance_exec`) has the line of the game's that called it, so it is that
      # line's call.
      def calls_out(frames)
        steps = []
        frames.each_with_index do |frame, at|
          next if NOT_THE_GAMES.match?(frame.path) || !File.file?(frame.path)

          inner = frames[at - 1]
          name = inner.base_label.to_sym
          next steps[-1] = Step.new(frame: frame, name: name) if same_line?(frame, inner)

          steps << Step.new(frame: frame, name: CALLED_AS.fetch(name, name))
        end
        steps
      end

      # The calls a game writes for a method Ruby runs by another name: `new` runs `initialize`, with no frame of its own.
      CALLED_AS = { initialize: :new }.freeze

      def same_line?(frame, other) = frame.path == other.path && frame.lineno == other.lineno

      # Refuses the loop where code runs after it on its line, before the line watch can see it: at each of +steps+ in
      # turn, while the method or block of its call is not the game's block +setup+.
      # +statements+ are each file's, and +places+ gives each step's Place.
      def refuse_more_on_loop_line!(steps, statements, places)
        answer = nil
        refused = steps.find { |step| !(answer = alone_on_line(places[step], statements.fetch(step.frame.path))).nil? }
        return if answer

        refused = (refused || steps.first).frame
        raise Refused.at("#{File.basename(refused.path)}:#{refused.lineno}", "`game_loop` with more code on its line",
                         why: "Ruby never comes back from `game_loop`, so it never runs the code after it. The build runs that code.",
                         fix: "To fix this, write `game_loop` on a line of its own. Move the other code above `game_loop`.")
      end

      # Is the call of +place+ a statement of its own with nothing after it on its lines in the
      # method or block it is in, and that the game's block? Nil where it is a method or block of
      # the game's, and the line that ran it is to be asked; false where something runs after the
      # call, or there is no such statement. +statements+ are those of its file.
      def alone_on_line(place, statements)
        return false unless place

        call = place.call
        ends = call.location.end_line
        after = statements.any? do |each|
          inside?(each, place.scope) && each.location.start_offset > call.location.start_offset && each.location.start_line <= ends && !inside?(each, call)
        end
        return false if after

        # A method or block that runs the loop returns to the line that ran it, and code after the call there runs
        # unseen, whatever lines the method has below the loop. Only the game's block is not run by a line of the game's.
        true if place.in_game_block
      end

      def inside?(node, around) = around.location.start_offset <= node.location.start_offset && node.location.end_offset <= around.location.end_offset

      # The lines on which a declaration, and nothing else, starts: a statement inside another that starts there runs
      # when that one does, as a declaration's block does, and not with the line.
      def declaration_lines(statements)
        statements.group_by { |each| each.location.start_line }.select do |_line, starting|
          outermost = starting.reject { |each| starting.any? { |other| !other.equal?(each) && inside?(each, other) } }
          outermost.all? { |each| declaration?(each) }
        end.keys.to_set.freeze
      end

      # Is +node+ a `func` or a `scene` with no receiver, a block, and plain values for its name and settings?
      def declaration?(node)
        node.is_a?(Prism::CallNode) && node.receiver.nil? && DECLARATIONS.include?(node.name) && node.block.is_a?(Prism::BlockNode) &&
          (node.arguments.nil? || node.arguments.arguments.all? { |each| literal?(each) })
      end

      LITERALS = [Prism::SymbolNode, Prism::IntegerNode, Prism::FloatNode, Prism::StringNode, Prism::TrueNode, Prism::FalseNode,
                  Prism::NilNode].freeze

      # The ways a tape is named where a scene's `measure_holding:` is written.
      TAPES = %w[Tape Playthroughs::Tape VBlank::Playthroughs::Tape ::VBlank::Playthroughs::Tape].freeze

      # Is +node+ a plain value: a literal with nothing worked out in it, an Array of them, settings of them, or a tape
      # read from a file named by one?
      def literal?(node)
        case node
        when Prism::KeywordHashNode then node.elements.all? { |pair| pair.is_a?(Prism::AssocNode) && literal?(pair.key) && literal?(pair.value) }
        when Prism::ArrayNode then node.elements.all? { |each| literal?(each) }
        when Prism::CallNode then tape_read?(node)
        else LITERALS.any? { |kind| node.is_a?(kind) }
        end
      end

      def tape_read?(call)
        call.name == :read && TAPES.include?(call.receiver&.slice) && call.block.nil? &&
          call.arguments&.arguments.to_a.then { |given| given.one? && given.first.is_a?(Prism::StringNode) }
      end
    end
  end
end
