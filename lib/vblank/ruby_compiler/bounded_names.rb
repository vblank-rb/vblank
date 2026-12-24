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
    module BoundedNames
      # The number the variable +name+ is known to be below, or nil.
      def var_below(name) # :nodoc:
        return @ruby_compiler_bound_of_writes.call(name) if @ruby_compiler_bound_of_writes

        below = @ruby_compiler_places.bound_of(name)
        (@ruby_compiler_bounds_asked ||= Set.new) << name unless below
        below
      end

      # Keeps each variable's writes as the game's lines were built, for #complete_bounded_names.
      def note_built_writes # :nodoc:
        wanted = @ruby_compiler_bounds_asked || !@ruby_compiler_places.bounded_names.empty?
        @ruby_compiler_built_writes = (writes_by_variable if wanted)
      end

      # Asks each bound this build was given and each it wanted of the lines that write the
      # variable.
      def complete_bounded_names # :nodoc:
        given = @ruby_compiler_places.bounded_names
        asked = @ruby_compiler_bounds_asked || []
        @ruby_compiler_bounds_asked = nil
        return if given.empty? && asked.empty?

        built = @ruby_compiler_built_writes
        now_written = built && writes_by_variable
        writes = now_written && built.merge(now_written) { |_, before, after| before + after }
        given.each do |name, below|
          now = writes && bound_of_writes(name, writes)
          holds = now && now <= below
          fact = holds ? Places::BoundedName.new(name: name, below: below) : Places::UnprovenLoop.new(index: name, proof: :set)
          @ruby_compiler_places.note_found(fact)
        end
        asked.each do |name|
          next if given.key?(name) || @ruby_compiler_places.known?(Places::UnprovenLoop.new(index: name, proof: :set))

          below = writes && bound_of_writes(name, writes)
          @ruby_compiler_places.note_found(Places::BoundedName.new(name: name, below: below)) if below
        end
      end

      private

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

      # The number +name+ is below where every write of it is a set to a number with a bound, or
      # nil. A variable set from another asks that one's writes, and one set from itself has none.
      def bound_of_writes(name, writes, open = [])
        return if open.include?(name)

        lines = writes[name]
        return unless lines&.all? { |line| line.kind == :set }

        open.push(name)
        outer = @ruby_compiler_bound_of_writes
        @ruby_compiler_bound_of_writes = ->(other) { bound_of_writes(other, writes, open) }
        begin
          bounds = lines.map { |line| number_below(line.value) }
          bounds.max if bounds.all?
        ensure
          @ruby_compiler_bound_of_writes = outer
          open.pop
        end
      end
    end
  end
end
