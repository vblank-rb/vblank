# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What the counter of a `while` the game runs is known to be while its body runs, where the
    # loop counts it up: `@scan = 0; while @scan < 64; ...; @scan += 1; end`. A `repeat` has this
    # from its own number (LoopPlaces). A local counter often has it from the walk, which goes round
    # a short loop while building, but a counter a part keeps is a number of the game's.
    #
    # The proof rests on three things: the lines before the loop set the counter to a number not
    # below 0 and only add to it after that, the body's last line adds to it, and nothing else in
    # the body writes it, or calls a routine that does. The lines before can include rounds of the
    # loop that the walk went round while building. The body is built first, on the assumption that
    # the three hold. They are asked once every line of the game is built, since a routine a line
    # calls can be built later. A loop that breaks them is noted (Places::UnprovenLoop) and the
    # game is built again with no proof.
    #
    # Method: a bound on an induction variable, a narrow form of interval analysis (Cousot and
    # Cousot, 1977), read from the shape of the loop.
    module CountedWhiles
      # A loop built on the proof: +counter+, the variable, +below+, the number it is below at the
      # top of each round, +lead+, the lines between the one that sets it and the loop, and +body+,
      # the loop's own lines. Both are lists of the lines as built, so a line stays in its list
      # where the build later moves it into a routine.
      CountedWhile = Data.define(:counter, :below, :lead, :body)

      # The counter of a `while` on +test+ that is about to be built, or nil.
      def while_counter(test) # :nodoc:
        counter, below = counter_and_bound(test.node)
        return unless counter && below <= PerFrameVerbs::FIRST_NUMBER_PAST_INT32
        return if @ruby_compiler_places.known?(Places::UnprovenLoop.new(index: counter, proof: :below))

        lines = @container_stack.last.children
        set = lines.rindex { |node| node.kind == :set && node.var == counter }
        return unless set && set_to_count?(lines[set])

        shortcuts.proved(:loop_places) { CountedWhile.new(counter: counter, below: below, lead: lines.drop(set + 1), body: nil) }
      end

      # Builds the body of +loop+, which #while_counter gave, with what is known of its counter.
      def counting_while(loop) # :nodoc:
        body = @container_stack.last
        counting_below(loop.counter, loop.below) { yield }
        (@ruby_compiler_counted_whiles ||= []) << loop.with(body: body.children.dup)
      end

      # Notes each loop built on the proof whose lines break it.
      def complete_counted_whiles # :nodoc:
        loops = @ruby_compiler_counted_whiles or return
        @ruby_compiler_counted_whiles = nil
        outside = IR::UnneededCopies.names_outside_main_flow(@program)
        routines = @program.children.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        loops.each do |loop|
          next if outside && !outside.include?(loop.counter) && counts_up?(loop, routines)

          @ruby_compiler_places.note_found(Places::UnprovenLoop.new(index: loop.counter, proof: :below))
        end
      end

      private

      # The variable and the number above it that +test+, `name < n` or `name <= n`, holds it to.
      def counter_and_bound(test)
        return unless test.kind == :binop && %i[< <=].include?(test.op) && test.lhs.kind == :var_ref && test.rhs.kind == :int
        return if test.rhs.value.negative?

        [test.lhs.name, test.op == :< ? test.rhs.value : test.rhs.value + 1]
      end

      def set_to_count?(node) = node.value.kind == :int && !node.value.value.negative?

      # A step small enough that a counter below the loop's bound cannot go round past the largest
      # number to a negative one.
      def step_up?(node, counter)
        node.kind == :add && node.var == counter && node.operand.kind == :int && node.operand.value.between?(1, PerFrameVerbs::FIRST_NUMBER_PAST_INT32)
      end

      # Is every write of the counter of +loop+ after the line that sets it a step up of it, with
      # the body's last line one of them?
      def counts_up?(loop, routines)
        *before, last = loop.body
        return false unless last && step_up?(last, loop.counter)

        seen = {}
        (loop.lead.reject { |line| step_up?(line, loop.counter) } + before).none? { |line| writes_counter?(line, loop.counter, routines, seen) }
      end

      # Does +statement+, or a routine it may run, write +counter+?
      def writes_counter?(statement, counter, routines, seen)
        statement.walk.any? do |node|
          next true if may_write?(node, counter)

          routines_named(node, routines).any? do |name|
            next false if seen.key?(name)

            seen[name] = true
            writes_counter?(routines.fetch(name), counter, routines, seen)
          end
        end
      end

      # A statement of a kind that writes one known operand writes that one. Any other statement
      # that names +counter+ is taken to write it, which at worst leaves a loop with no proof.
      def may_write?(node, counter)
        operand = IR::Unchanging::VARIABLE_WRITERS[node.kind]
        return node.operand_named(operand) == counter if operand

        !node.value? && node.attrs.value?(counter)
      end

      # The routines +node+ names among its operands: a `call`'s, and those a dispatch picks from.
      def routines_named(node, routines) = node.attrs.values.flat_map { |held| Array(held).flatten }.grep(Symbol).select { |name| routines.key?(name) }
    end
  end
end
