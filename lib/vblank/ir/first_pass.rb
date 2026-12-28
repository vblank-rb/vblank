# frozen_string_literal: true

module VBlank
  module IR
    # Which statements have always run by the time a body has run through once: the program up to
    # the end of its game loop's first pass, or a scene on the first pass it is up.
    #
    # The body is followed in the order it runs, with every number that is known on the way: what
    # the program starts with and what the statements before gave. A test of known numbers takes one
    # side, a call goes into its routine, and a loop of a known count goes round. Where a test
    # reads a number nobody knows yet (a button, a random number, a timer), neither side has
    # always run, and what either could write is known no more.
    #
    # An unsure answer is always no: a statement left out here can still run on that pass.
    #
    # Method: a sparse conditional constant propagation over one pass, which keeps the statements
    # it reached instead of the numbers.
    class FirstPass
      include PureValues

      # +starts+ are the `set`s the console runs at power-on that are not in +program+ yet, and
      # +each_frame+ the routines it calls where the game loop waits for a frame.
      def initialize(program, starts: [], each_frame: [])
        @program = program
        @starts = starts
        @each_frame = each_frame
        @routines = program.children.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        @written_in_routine = {}
        @callees_in_routine = {}
        # A handler runs between any two statements, so what it writes is never known.
        @unsteady = names_written(Reach.handlers(program))
      end

      # The statements that have always run once the program's first pass ends, by identity.
      def of_program
        # What a scene's number starts as decides which scene is up first, though a button on that
        # very pass can pick another.
        follow(@program.children, numbers_at_power_on, untested: numbers_at_power_on)
      end

      # The same of the body of the scene +name+, on the first pass the scene is up. Only what is
      # written nowhere but on the way through the scene is still known then: whether a `once` of
      # its own has run.
      def of_scene(name)
        elsewhere = written_without(name)
        follow(@routines.fetch(name).children, numbers_at_power_on.reject { |number, _| elsewhere.include?(number) }, untested: {})
      end

      private

      def numbers_at_power_on
        @starts.each_with_object({}) { |start, known| known[start.var] = number(start.value, known) if start.kind == :set }
      end

      # Follows +body+ from the numbers +known+, and gives the statements that ran. +untested+ is
      # each number as it is where none of the tests on the way that nobody knows holds.
      def follow(body, known, untested:)
        @known = known
        @untested = untested
        @ran = Set.new.compare_by_identity
        @entered = []
        run_all(body)
        @ran
      end

      # Runs +body+ and gives true, or :left where a jump may have left the loop round it before the
      # end of it.
      def run_all(body)
        body.each_with_index do |node, at|
          next if run(node) == true

          forget(body.drop(at + 1))
          return :left
        end
        true
      end

      def run(node)
        return true if node.kind == :func

        @ran << node
        case node.kind
        when :set then write(node.var, number(node.value))
        when :add then write(node.var, sum(node.var, node.operand))
        when :if then return run_if(node)
        when :repeat then run_repeat(node)
        when :inside then return run_all(node.children)
        when :loop then run_loop(node)
        when :call then run_routine(node.target)
        when :case then run_picked(node)
        when :wait_vblank then @each_frame.each { |name| run_routine(name) }
        when :break_repeat, :next_repeat, :halt, :stop then return :left
        else forget([node], tested: false)
        end
        node.kind == :loop ? :left : true
      end

      # The first pass ends where the game loop's body does, and nothing after the loop runs.
      def run_loop(node) = run_all(node.children)

      def run_if(node)
        test = number(node.cond)
        if test.nil?
          forget(node.statement_bodies)
          return jump_in?(node.statement_bodies) ? :left : true
        end
        run_all(test.zero? ? (node.else&.children || []) : node.children)
      end

      def run_repeat(node)
        count = number(node.count)
        # The routines of `once_a_frame` run for each frame that has gone by, at least one.
        count = 1 if node.count.is_a?(Node) && node.count.kind == :var_ref && node.count.name == Frames::STEP
        write(node.index, 0) if node.index
        round = count&.positive? && (node.stop_when.nil? || number(node.stop_when)&.zero?)
        run_all(node.children) if round
        forget([node]) unless count&.<=(0)
      end

      def run_routine(name)
        routine = @routines[name]
        return start_over if routine.nil?
        return forget([routine]) if @entered.include?(name)

        @entered.push(name)
        run_all(routine.children)
        @entered.pop
      end

      # The scene the dispatch +node+ picks. Where its number is not known for sure, any other can
      # have been picked too.
      def run_picked(node)
        value = @known[node.var]
        scene = node.clauses.to_h[value || unchanged_since_power_on(node.var)]
        run_routine(scene) if scene
        forget([node]) unless value
      end

      # The number +name+ starts as, or nil where it is another by now though none of the tests that
      # nobody knows held: then any scene can be the first one up.
      def unchanged_since_power_on(name)
        number = @untested[name]
        number if number == numbers_at_power_on[name]
      end

      def write(name, value)
        value = nil if @unsteady.include?(name)
        @known[name] = value
        @untested[name] = value
      end

      # What +nodes+ and the routines they call can write is known no more. Where they run in any
      # case, not under a test (+tested+), that is so of the numbers unless a test holds too.
      def forget(nodes, tested: true)
        names = names_written(nodes)
        (tested ? [@known] : [@known, @untested]).each do |numbers|
          names.equal?(ANY) ? numbers.clear : names.each { |name| numbers.delete(name) }
        end
        start_over if routines_called(nodes).any? { |name| !@routines.key?(name) }
      end

      # The one routine that is not in the program yet puts numbers of the game back to what they
      # start as (Builder::Parts#start_over). Only the numbers that are that now are still known.
      def start_over
        starts = numbers_at_power_on
        @known.select! { |name, value| starts[name] == value }
      end

      def sum(name, operand)
        before, added = @known[name], number(operand)
        eval_binop(:+, before, added) if before && added
      end

      # The number +value+ is known to be, or nil.
      def number(value, known = @known)
        return value unless value.is_a?(Node)

        case value.kind
        when :int then value.value
        when :var_ref then known[value.name] unless @unsteady.include?(value.name)
        when :binop
          lhs, rhs = number(value.lhs, known), number(value.rhs, known)
          eval_binop(value.op, lhs, rhs) if lhs && rhs && !(%i[/ %].include?(value.op) && rhs.zero?)
        end
      end

      # Is there a jump out of the loop round +nodes+, among them?
      def jump_in?(nodes)
        nodes.any? do |node|
          %i[break_repeat next_repeat].include?(node.kind) || (node.kind != :repeat && jump_in?(node.statement_bodies))
        end
      end

      # Every variable +nodes+ can write, with all they hold and every routine they call, or ANY.
      def names_written(nodes)
        Accesses.names(written_in(nodes), *routines_reached(nodes).map { |name| written_in_routine(name) })
      end

      def written_in(nodes) = Accesses.names(*nodes.flat_map { |node| node.walk.map(&:own_variables_written) })

      def written_in_routine(name) = @written_in_routine[name] ||= written_in([@routines.fetch(name)])

      # Every variable written on a way through the program that does not go through the scene
      # +name+, or ANY. A routine the scene shares with another body is on one.
      def written_without(name)
        outside = @program.children.reject { |child| child.kind == :func } + @routines.values_at(*@each_frame).compact
        reached = routines_called(outside, past: name).select { |called| @routines.key?(called) }
        Accesses.names(written_in(outside), *reached.map { |called| written_in_routine(called) })
      end

      # The names of the routines in the program that +nodes+ call, however deep.
      def routines_reached(nodes) = routines_called(nodes).select { |name| @routines.key?(name) }

      # The names of the routines +nodes+ call, however deep, but for +past+ and what only it calls.
      def routines_called(nodes, past: nil)
        called = Set.new
        waiting = callees_in(nodes)
        while (name = waiting.pop)
          next if name == past || !called.add?(name) || !@routines.key?(name)

          waiting.concat(@callees_in_routine[name] ||= callees_in([@routines.fetch(name)]))
        end
        called
      end

      def callees_in(nodes) = nodes.flat_map { |node| node.walk.flat_map(&:callees) }.uniq
    end
  end
end
