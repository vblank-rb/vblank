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
        @known = numbers_at_power_on
        # What a scene's number starts as decides which scene is up first, though a button on that
        # very pass can pick another.
        @started = @known.dup
        follow(@program.children)
      end

      # The same of the body of the scene +name+, on the first pass the scene is up. Only what no
      # other body writes is still known then: whether a `once` of its own has run.
      def of_scene(name)
        routine = @routines.fetch(name)
        own = routines_reached([routine]) << name
        others = written_in(@program.children.reject { |child| child.kind == :func && own.include?(child.name) })
        @known = numbers_at_power_on.reject { |name, _| others.include?(name) }
        @started = {}
        follow(routine.children)
      end

      private

      def numbers_at_power_on
        @starts.each_with_object({}) { |start, known| known[start.var] = number(start.value, known) if start.kind == :set }
      end

      def follow(body)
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
        else forget([node])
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
        return if routine.nil?
        return forget([routine]) if @entered.include?(name)

        @entered.push(name)
        run_all(routine.children)
        @entered.pop
      end

      # The scene the dispatch +node+ picks. Where its number is not known for sure, any other can
      # have been picked too.
      def run_picked(node)
        value = @known[node.var]
        scene = node.clauses.to_h[value || @started[node.var]]
        run_routine(scene) if scene
        forget([node]) unless value
      end

      def write(name, value)
        @known[name] = @unsteady.include?(name) ? nil : value
      end

      # What +nodes+ and the routines they call can write is known no more.
      def forget(nodes)
        names = names_written(nodes)
        names.equal?(ANY) ? @known.clear : names.each { |name| @known.delete(name) }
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

      # The names of the routines +nodes+ call, however deep.
      def routines_reached(nodes)
        reached = Set.new
        waiting = callees_in(nodes)
        while (name = waiting.pop)
          next unless @routines.key?(name) && reached.add?(name)

          waiting.concat(@callees_in_routine[name] ||= callees_in([@routines.fetch(name)]))
        end
        reached
      end

      def callees_in(nodes) = nodes.flat_map { |node| node.walk.flat_map(&:callees) }.uniq
    end
  end
end
