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
    # A line watch sees a line as it starts. Code after `game_loop` on its own line would run unseen, so the loop must
    # be a line of its own, with nothing after it there and nothing kept of what it gives back.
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

      # Starts watching the lines setup runs once its loop came back, the loop run by the builder's `game_loop`, whose
      # frame is the first of +frames+, and those above it after. +setup+ is the tree of the game's block (Source::Found).
      # Refuses a loop with more code after it on its line.
      def initialize(frames, setup)
        steps = calls_out(frames)
        trees = steps.map { |step| step.frame.path }.uniq.to_h { |file| [file, Prism.parse_file(file).value] }
        statements = trees.transform_values { |tree| nodes_of(tree, Prism::StatementsNode).flat_map(&:body) }
        refuse_more_on_loop_line!(steps, statements, trees, setup)
        @allowed = statements.transform_values { |found| declaration_lines(found) }
        @watch = TracePoint.new(:line) { |point| (NOT_THE_GAMES.match?(point.path) || @allowed.fetch(point.path, NONE).include?(point.lineno)) or raise Reached, "#{File.basename(point.path)}:#{point.lineno}" }
        @watch.enable(target_thread: Thread.current)
      end

      # A line of a game file the loop was reached from (+frame+), and the name of the call it makes on the way there.
      Step = Data.define(:frame, :name)

      NONE = Set.new.freeze

      def stop = @watch.disable

      # The error for the line +reached+ (Reached) found.
      def self.refusal(reached)
        Refused.at(reached.message, "A line below `game_loop`",
                   why: "Ruby never comes back from `game_loop`, so it never runs this line. The build runs it, and the blocks of " \
                        "`func` and `scene` then read what the line changed.",
                   fix: "To fix this, move the line above `game_loop`. Only a `func` or a `scene` can be below `game_loop`, " \
                        "with a Symbol for its name and plain values for its settings.")
      end

      private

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
      # +statements+ and +trees+ are each file's.
      def refuse_more_on_loop_line!(steps, statements, trees, setup)
        answer = nil
        refused = steps.find { |step| !(answer = alone_on_line(step, statements.fetch(step.frame.path), trees.fetch(step.frame.path), setup)).nil? }
        return if answer

        refused = (refused || steps.first).frame
        raise Refused.at("#{File.basename(refused.path)}:#{refused.lineno}", "`game_loop` with more code on its line",
                         why: "Ruby never comes back from `game_loop`, so it never runs the code after it. The build runs that code.",
                         fix: "To fix this, write `game_loop` on a line of its own. Move the other code above `game_loop`.")
      end

      # Is the call +step+ names, on its line, a statement of its own with nothing after it on its lines in the method or
      # block it is in, and that the game's block (+setup+)? Nil where it is a method or block of the game's, and the line
      # that ran it is to be asked; false where something runs after the call. The call is the first of that name on the
      # line, in the game's block where the line is in it.
      def alone_on_line(step, statements, tree, setup)
        frame = step.frame
        calls = statements.select { |each| each.location.start_line == frame.lineno && each.is_a?(Prism::CallNode) && each.name == step.name }
        call = calls.find { |each| frame.path == setup.file && inside?(each, setup.node) } || calls.first or return false

        ends = call.location.end_line
        scope = nodes_of(tree, *Source::SCOPES).select { |each| inside?(call, each) }.max_by { |each| each.location.start_offset }
        after = statements.any? do |each|
          inside?(each, scope) && each.location.start_offset > call.location.start_offset && each.location.start_line <= ends && !inside?(each, call)
        end
        return false if after

        # A method or block that runs the loop returns to the line that ran it, and code after the call there runs
        # unseen, whatever lines the method has below the loop. Only the game's block is not run by a line of the game's.
        true if frame.path == setup.file && scope.location.start_offset == setup.node.location.start_offset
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
