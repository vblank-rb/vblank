# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A variable that every line writing it sets to a number below a bound the number itself shows,
    # a remainder or a mask say, is below that bound wherever it is read, where the value it starts
    # with is below it too. So `i = frame % 4` is a place inside an Array of four, and
    # `@dir = (@dir + 1) % 4` is one too.
    #
    # Which lines write a variable is known only once every line is built. So a build asks each
    # variable it needed a bound for, at its end, and notes the ones that have it
    # (Places::BoundedName) for the next build to use. That build asks again, of every bound it was
    # given, and one that no longer holds is noted (Places::UnprovenLoop) and not used after that.
    #
    # The lines are read twice. The passes that finish a build take some copies out, and the writes
    # go with them, so they are read once before those passes; and again after the last pass that
    # adds lines.
    #
    # A variable the build makes for itself is named by its number, and a build that knows more
    # makes more of them or fewer, which gives every variable after them another number. So such a
    # variable is known from build to build by where it was made (#name_across_builds): the game's
    # line and calls, and the line of the compiler that made it. The variables made alike share that
    # name, and a bound of it holds for each of them. No count tells them apart, since a count of
    # variables depends on what a build knows, and a bound would go to another variable.
    #
    # Method: interval analysis (Cousot and Cousot, 1977), kept to what one line shows, where
    # IR::Backends::NumberRanges proves more and can take its place.
    module BoundedNames
      # The number the variable +name+ is known to be below, or nil.
      def var_below(name) # :nodoc:
        return @ruby_compiler_bound_of_writes.call(name) if @ruby_compiler_bound_of_writes

        below = @ruby_compiler_places.bound_of(name_across_builds(name))
        (@ruby_compiler_bounds_asked ||= Set.new) << name unless below
        below
      end

      # Runs the block, the walk of the call +node+, with the variables it makes noted as made
      # there.
      def making_variables_at(node) # :nodoc:
        before = @ruby_compiler_making_at
        @ruby_compiler_making_at = [node.start_offset, node.end_offset].freeze
        yield
      ensure
        @ruby_compiler_making_at = before
      end

      # Runs the block with the variables it makes noted as the ones of +thing+: a local's or a
      # parameter's name, a field, or which round of a loop. One line of the compiler makes a
      # variable for each of several such things, and one with no bound would otherwise take the
      # bound from all of them. It is never a count of the variables made, which changes with what
      # the build knows.
      def making_variables_for(thing) # :nodoc:
        before = @ruby_compiler_making_for
        @ruby_compiler_making_for = before ? [*before, thing].freeze : [thing].freeze
        yield
      ensure
        @ruby_compiler_making_for = before
      end

      # A variable of the build's own, noted by where it is made: what it is for, the line and the
      # call of the game being walked, the calls the walk is in, the line of the compiler that
      # made it and what that line made it of (#making_variables_for).
      def hidden_variable(why, like: nil) # :nodoc:
        maker = caller_locations(1, 1).first
        super.tap do |made|
          site = [why, @walked_source, @ruby_compiler_making_at, @ruby_compiler_calls, maker.path, maker.lineno, @ruby_compiler_making_for]
          (@ruby_compiler_hidden_sites ||= {})[made.name] = site.freeze
        end
      end

      # What the variable +name+ is known by from one build of the game to the next.
      def name_across_builds(name) = @ruby_compiler_hidden_sites&.fetch(name, name) || name # :nodoc:

      # Keeps each variable's writes as the game's lines were built, for #complete_bounded_names.
      def note_built_writes # :nodoc:
        wanted = @ruby_compiler_bounds_asked || !@ruby_compiler_places.bounded_names.empty?
        @ruby_compiler_built_writes = (writes_by_variable if wanted)
      end

      # Asks each bound this build was given and each it wanted of the lines that write the
      # variable.
      def complete_bounded_names # :nodoc:
        given = @ruby_compiler_places.bounded_names
        asked = (@ruby_compiler_bounds_asked || []).map { |name| name_across_builds(name) }
        @ruby_compiler_bounds_asked = nil
        return if given.empty? && asked.empty?

        built = @ruby_compiler_built_writes
        now_written = built && writes_by_variable
        writes = now_written ? built.merge(now_written) { |_, before, after| before + after } : {}
        named = variables_by_known_name([*given.keys, *asked], writes)
        bounds = bounds_of_writes(named.values.flatten, writes)
        # A bound given for a variable that this build did not make was used by nothing.
        given.each { |known, below| note_given_bound(known, below, named[known], bounds) if named.key?(known) }
        asked.uniq.each do |known|
          next if given.key?(known) || @ruby_compiler_places.known?(unproven_bound(known))

          below = bound_of_all(named[known], bounds)
          @ruby_compiler_places.note_found(Places::BoundedName.new(name: known, below: below)) if below
        end
      end

      private

      def unproven_bound(known) = Places::UnprovenLoop.new(index: known, proof: :set)

      # A bound that no longer holds can be one that a round thrown away learnt, before it knew
      # something the game does: the number this round finds is learnt in its place, once. A name
      # whose second bound fails too is not bounded at all, so the rounds end.
      def note_given_bound(known, below, variables, bounds)
        now = bound_of_all(variables, bounds)
        learnt = @ruby_compiler_places.bounds_learnt(known)
        # Each bound a build kept is found again, or the build is taken to hold what the game lacks.
        learnt.each { |each| @ruby_compiler_places.note_found(each) }
        return if now && now <= below

        looser = Places::BoundedName.new(name: known, below: now) if now && learnt.size == 1
        @ruby_compiler_places.note_found(looser || unproven_bound(known))
      end

      # The variables of this build that each of +known+, names as they are known across builds,
      # stands for: those that a line of +writes+ writes or, where none does, the last one made. Two
      # variables have shared a name where one lent to a call in a walk taken back was lent again to
      # a later call. PerFrameVerbs#undo_to gives those back now, but nothing proves that no two can
      # share one another way, so a bound of the name has to hold for each of them.
      def variables_by_known_name(known, writes)
        wanted = known.to_set
        made = wanted.grep(Symbol).to_h { |name| [name, [name]] }
        (@ruby_compiler_hidden_sites || {}).each { |name, site| (made[site] ||= []) << name if wanted.include?(site) }
        made.transform_values do |names|
          written = names.select { |name| writes.key?(name) }
          written.empty? ? names.last(1) : written
        end
      end

      # The number each of +variables+ is below, or nil where one has no bound.
      def bound_of_all(variables, bounds)
        found = variables.map { |name| bounds[name] }
        found.max if found.all?
      end

      # Each variable's name, and the statements that write it or may: the game's lines and those
      # that set it up at power-on, where a saved variable is loaded with whatever number the
      # cartridge kept. Nil where the program holds raw instructions, which can write anything.
      def writes_by_variable
        writes = {}
        [@program, *@boot_inits].each do |top|
          top.walk do |node|
            return nil if node.kind == :raw
            next if node.value?

            names_written(node).each { |name| (writes[name] ||= []) << node }
          end
        end
        writes
      end

      # A statement of a kind that writes one known operand writes that one. Any other statement is
      # taken to write each variable it names, which at worst leaves a variable with no bound.
      def names_written(node)
        operand = IR::Unchanging::VARIABLE_WRITERS[node.kind]
        return [node.operand_named(operand)] if operand

        names_among(node.attrs.values)
      end

      def names_among(held)
        case held
        when Symbol then [held]
        when Array then held.flat_map { |each| names_among(each) }
        when Hash, Data then names_among(held.to_h.values)
        else []
        end
      end

      # Each of +names+, and each name one of their lines reads, that has a bound, with the number
      # it is below.
      #
      # One variable is often set from another that is set from the first, as in a swap, so no name
      # is followed into the next. Each is asked of what is known so far, and asked again each time
      # a name its lines read gets a bound or a lower one, until none does. So no answer reached
      # before another was known is the one kept.
      def bounds_of_writes(names, writes)
        bounds = {}
        readers = {}
        waiting = names.uniq
        seen = waiting.to_set
        outer = @ruby_compiler_bound_of_writes
        until waiting.empty?
          name = waiting.shift
          @ruby_compiler_bound_of_writes = lambda do |other|
            (readers[other] ||= Set.new) << name
            waiting << other if seen.add?(other)
            bounds[other]
          end
          below = bound_of_lines(writes[name])
          next unless below && (!bounds[name] || below < bounds[name])

          bounds[name] = below
          waiting |= readers.fetch(name, []).to_a
        end
        bounds
      ensure
        @ruby_compiler_bound_of_writes = outer
      end

      # The number every one of +lines+ sets its variable below, or nil where one is no set, or a
      # set to a number with no bound.
      def bound_of_lines(lines)
        return unless lines&.all? { |line| line.kind == :set }

        bounds = lines.map { |line| number_below(line.value) }
        bounds.max if bounds.all?
      end
    end
  end
end
