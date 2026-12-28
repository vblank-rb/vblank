# frozen_string_literal: true

require "set"

module VBlank
  module IR
    # Which drawings of moved shapes can share a run, and the most faces and shapes a run can
    # hold, read from a finished program.
    #
    # A run is the shapes drawn at a spot one after another: its faces are kept and drawn farthest
    # first where something else draws, or the pass ends (IR::PlaceRun). Where the game draws them
    # makes no difference, an `if`, a loop, a routine or a scene: only what runs does. So this walks
    # every way the program can run, keeping for each the faces a run holds by then.
    #
    # A drawing the build is asked about is a "line": a `draw_place` node, with the most faces it
    # can draw. A line no other line can share a run with is drawn where it is written, as a fixed
    # place is, so a game pays for a run only where one can hold two shapes.
    #
    # A run is one viewer's, standing still, so each viewer's lines are walked on their own. To
    # such a walk, a statement of the game that moves or turns the viewer ends the run as a drawing
    # does, and so does a line of another viewer. A move by a handler is not on any way through
    # the program, so it ends nothing.
    class RunSharing
      # Each statement that draws on the picture, or ends the pass, which ends a run.
      ENDS_RUN = %i[clear_screen fill_rect draw_rect_at pixel draw_text draw_digit blit blit_pose
                    draw_column_at draw_place fill_face background affine_background box_background
                    place_bar save_region restore_region camera screen wait_vblank halt stop].freeze

      # A run that can grow with no end the build can find, raised with a line in it.
      class Unbounded < StandardError
        attr_reader :line

        def initialize(line)
          @line = line
          super("a run of shapes has no most")
        end
      end

      # What a run holds: how many faces and how many shapes, and which lines drew them.
      Held = Data.define(:faces, :things, :lines) do
        def +(other) = Held.new(faces: faces + other.faces, things: things + other.things, lines: lines | other.lines)
        def times(count) = with(faces: faces * count, things: things * count)

        # The most of either, as of two ways the program can run; nil is a way it cannot.
        def self.most(one, other)
          return one || other unless one && other

          new(faces: [one.faces, other.faces].max, things: [one.things, other.things].max, lines: one.lines | other.lines)
        end
      end

      NOTHING = Ractor.make_shareable(Held.new(faces: 0, things: 0, lines: Set.new.compare_by_identity))

      # What running some statements does to a run.
      #
      #   +kept+         added to the run on the ways through that end no run, or nil for none
      #   +left+         held at the end on the ways that ended a run, or nil for none
      #   +before_end+   the most added before the first end of a run
      #   +after_end+    the most held after an end of a run, or nil for none
      #   +shared+       the lines found to share a run with another shape
      Effect = Data.define(:kept, :left, :before_end, :after_end, :shared) do
        def self.drawing(line, faces)
          held = Held.new(faces: faces, things: 1, lines: Set[line].compare_by_identity)
          new(kept: held, left: nil, before_end: held, after_end: nil, shared: Set.new.compare_by_identity)
        end

        def self.nothing
          new(kept: NOTHING, left: nil, before_end: NOTHING, after_end: nil, shared: Set.new.compare_by_identity)
        end

        def self.end_of_run
          new(kept: nil, left: NOTHING, before_end: NOTHING, after_end: nil, shared: Set.new.compare_by_identity)
        end

        # This, then +following+.
        def then(following)
          into = Held.most(kept, left)
          return self unless into

          met = into.lines.empty? || following.before_end.lines.empty? ? [] : into.lines | following.before_end.lines
          Effect.new(kept: kept && following.kept && (kept + following.kept),
                     left: Held.most(left && following.kept && (left + following.kept), following.left),
                     before_end: Held.most(before_end, kept && (kept + following.before_end)),
                     after_end: Held.most(Held.most(after_end, left && (left + following.before_end)), following.after_end),
                     shared: shared | following.shared | met)
        end

        # This or +other+, whichever runs.
        def either(other)
          Effect.new(kept: Held.most(kept, other.kept), left: Held.most(left, other.left),
                     before_end: Held.most(before_end, other.before_end), after_end: Held.most(after_end, other.after_end),
                     shared: shared | other.shared)
        end

        # The most a run holds anywhere in this.
        def most = Held.most(before_end, after_end)
      end

      # +lines+ is each line asked about => the most faces it draws; +capacities+ each list's name
      # => how many items it has room for. Where they are one viewer's, +moved_by+ is the names of
      # the variables that say where it stands and looks, and +others+ the lines of other viewers.
      def initialize(program, lines, capacities, moved_by: [], others: Set.new.compare_by_identity)
        @program = program
        @lines = lines
        @capacities = capacities
        @moved_by = moved_by
        @others = others
        @routines = program.children.select { |node| node.kind == :func }.to_h { |func| [func.name, func] }
        @called_by_handlers = Reach.routines_called_from(program, Reach.handlers(program)).to_set
      end

      # The effect of the whole program.
      def effect
        @effects = {}
        @running = Set.new
        @recursive = Set.new
        chain(@program.children, ends: true)
      end

      # Where a run that may hold a face ends: the statements that end one with something to draw,
      # and the drawing areas and game loop bodies left with one. Asked after #effect.
      def ends_reached
        @before = Set.new.compare_by_identity
        @leaving = Set.new.compare_by_identity
        @flows = {}
        flow_chain(@program.children, false)
        [@before, @leaving]
      end

      private

      # Runs +statements+ with a face held where +held+, noting the ends reached with one; whether
      # a face can be held after them.
      def flow_chain(statements, held)
        statements.reduce(held) { |now, statement| statement.kind == :func ? now : flow(statement, now) }
      end

      def flow(node, held)
        return true if @lines.key?(node)
        # A line of another viewer draws the run itself, so nothing is put before it.
        return false if @others.include?(node)

        if ends_at?(node)
          @before << node if held
          return false
        end

        case node.kind
        when :loop, :repeat then flow_loop(node, held)
        when :if then flow_chain(node.children, held) | (node.else ? flow_chain(node.else.children, held) : held)
        when :every, :after then flow_chain(node.children, held) | held
        when :inside then flow_area(node, held)
        when :call then flow_routine(node.target, held)
        when :case, :call_one_of then node.callees.map { |name| flow_routine(name, held) }.any? || held
        when :on_timer then held
        else flow_chain(node.children, held)
        end
      end

      # Does a run end where +node+ stands? A drawing, a move of the viewer, or a call of a
      # routine that ends one and is a handler's too: the run is drawn before the call, since
      # anything put inside that routine would run in the handler as well.
      def ends_at?(node)
        return true if ENDS_RUN.include?(node.kind) || moves_viewer?(node)

        called_by_both?(node) { |name| ending_routine?(name) }
      end

      def moves_viewer?(node)
        written = node.own_variables_written
        return !@moved_by.empty? if written.equal?(IR::ANY)

        @moved_by.any? { |name| written.include?(name) }
      end

      def called_by_both?(node)
        return false unless %i[call case call_one_of].include?(node.kind)

        node.callees.any? { |name| @called_by_handlers.include?(name) && !draws_lines?(name) && yield(name) }
      end

      # Does the routine +name+, or one it calls, hold a line?
      def draws_lines?(name, seen = Set.new)
        body = @routines[name]
        return false unless body && seen.add?(name)

        body.walk.any? do |node|
          @lines.key?(node) || @others.include?(node) || node.callees.any? { |callee| draws_lines?(callee, seen) }
        end
      end

      # Does the routine +name+, or one it calls, end a run?
      def ending_routine?(name, seen = Set.new)
        body = @routines[name]
        return false unless body && seen.add?(name)

        body.walk.any? do |node|
          ENDS_RUN.include?(node.kind) || moves_viewer?(node) ||
            node.callees.any? { |callee| ending_routine?(callee, seen) }
        end
      end

      # A loop's body may run again with what the turn before left, and a `next` or a `break` can
      # leave a turn with a face held.
      def flow_loop(node, held)
        return flow_paced_loop(node, held) if paced?(node)

        leaked = leaves_early?(node) && chain(node.children, ends: false).kept.faces.positive?
        once = flow_chain(node.children, held)
        again = flow_chain(node.children, held | once | leaked)
        held | once | again | leaked
      end

      # A game loop that waits for the screen at its top.
      def paced?(loop) = loop.kind == :loop && loop.children.first&.kind == :wait_vblank

      # A run left open at the end of a paced loop's body is drawn there, before the next wait, so
      # that each pass shows what it drew, and the wait stays the first thing the loop does. A run
      # held as the loop is come to is drawn before it.
      def flow_paced_loop(node, held)
        @before << node if held
        @leaving << node if flow_chain(node.children.drop(1), false)
        false
      end

      def flow_area(node, held)
        @before << node if held
        left_held = flow_chain(node.children, false)
        @leaving << node if left_held
        false
      end

      def flow_routine(name, held)
        body = @routines[name] or return held
        key = [name, held]
        return @flows[key] if @flows.key?(key)

        @flows[key] = held
        @flows[key] = flow_chain(body.children, held)
      end

      def leaves_early?(node)
        node.children.any? { |child| child.each.any? { |each| %i[next_repeat break_repeat].include?(each.kind) } }
      end

      def chain(statements, ends:)
        statements.reduce(Effect.nothing) do |effect, statement|
          statement.kind == :func ? effect : effect.then(effect_of(statement, ends: ends))
        end
      end

      def effect_of(node, ends:)
        return Effect.drawing(node, @lines.fetch(node)) if @lines.key?(node)
        return ends ? Effect.end_of_run : Effect.nothing if @others.include?(node) || ends_at?(node)

        case node.kind
        when :loop then repeated(chain(node.children, ends: ends), nil)
        when :repeat then repeated(loop_body(node, ends), turns(node))
        when :if then chain(node.children, ends: ends).either(node.else ? chain(node.else.children, ends: ends) : Effect.nothing)
        when :every, :after then chain(node.children, ends: ends).either(Effect.nothing)
        when :inside then around_area(node, ends)
        when :call then routine(node.target, ends)
        when :case, :call_one_of then either_of(node.callees, ends)
        when :on_timer then Effect.nothing
        else chain(node.children, ends: ends)
        end
      end

      # Faces drawn in one drawing area are drawn while it is up, so entering and leaving it each
      # end a run.
      def around_area(node, ends)
        edge = ends ? Effect.end_of_run : Effect.nothing
        edge.then(chain(node.children, ends: ends)).then(edge)
      end

      def either_of(names, ends)
        names.reduce(Effect.nothing) { |effect, name| effect.either(routine(name, ends)) }
      end

      # A `next` or a `break` can leave a turn before the drawing that ends a run, so a body with
      # one may also run with nothing ending it.
      def loop_body(node, ends)
        body = chain(node.children, ends: ends)
        leaves_early?(node) ? body.either(chain(node.children, ends: false)) : body
      end

      def routine(name, ends)
        body = @routines[name] or return Effect.nothing
        key = [name, ends]
        if @running.include?(key)
          @recursive << key
          return Effect.nothing
        end

        @effects[key] ||= begin
          @running << key
          effect = chain(body.children, ends: ends)
          @running.delete(key)
          refuse_recursion!(effect) if @recursive.include?(key)
          effect
        end
      end

      def refuse_recursion!(effect)
        line = effect.most.lines.first
        raise Unbounded, line if line
      end

      # A body run at most +count+ times, or any number with +count+ nil; it may run not at all.
      def repeated(body, count)
        return Effect.nothing if count&.zero?

        more = body.kept ? kept_each_turn(body, count) : (count == 1 ? body : body.then(body))
        Effect.nothing.either(more)
      end

      def kept_each_turn(body, count)
        added = body.kept
        raise Unbounded, added.lines.first if count.nil? && added.faces.positive?

        turns = count || 1
        return body if turns == 1

        earlier = added.times(turns - 1)
        Effect.new(kept: added.times(turns), left: body.left && (body.left + earlier),
                   before_end: body.before_end + earlier,
                   after_end: Held.most(body.after_end, body.left && (body.left + added.times(turns - 2) + body.before_end)),
                   shared: body.then(body).shared)
      end

      # The most turns the `repeat` +loop+ takes, or nil where the build cannot know: its count, or
      # where it stops at the end of a list (an Array's `each`), the most items that list holds.
      def turns(loop)
        [most(loop.count), stop(loop)].compact.min
      end

      # The most the value +count+ can be, or nil where the build cannot know.
      def most(count)
        case count.kind
        when :int then [count.value, 0].max if count.value < Int32::MAX
        when :list_len then @capacities[count.name]
        when :clamped then most(count.max)
        end
      end

      # The most turns the loop +loop+ takes before the test it stops at holds, where that test is
      # its index reaching a number the build knows the most of.
      def stop(loop)
        test = loop.stop_when
        return unless test&.kind == :binop && test.op == :>=
        return unless test.lhs.kind == :var_ref && test.lhs.name == loop.index

        most(test.rhs)
      end
    end
  end
end
