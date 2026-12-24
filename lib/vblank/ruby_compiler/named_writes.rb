# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A verb that writes a number by a name it is given (`roll :hearts, 1..6`) writes the number of
    # that name the game keeps, as `hearts = rand(1..6)` does.
    #
    # Such a verb writes a variable named by the Symbol, where the compiler finds what a game writes
    # by Ruby's own writes of a local. Without this, `hearts` with no other write is a constant, and
    # the game never reads what the verb wrote.
    #
    # ### The builder says which verbs they are
    #
    # There is no list of them. When game code hands a verb the name of one of its numbers, the walk
    # watches the verb as it runs: one that asks for the variable of that name (Builder#ensure_var)
    # and records a statement that changes it writes by name. That is kept for the next build
    # (Places::NamedWriteKey), which the finding starts. From then on the local of that name is a
    # number the game keeps wherever the verb is handed it.
    #
    # A Symbol that names something else (a scene, a picture, a sound) records no change of a
    # variable of its name, so it is left as it is.
    module NamedWrites
      # A local of the game that a name given to a verb can mean: +depth+ scopes out of the code
      # walked, or nil for a local of the game block that this code cannot see (a method of the
      # game's own).
      Local = Data.define(:name, :depth)

      private

      # Is +given+, set into a local of the pass named +name+, a number a verb writes by that name?
      # The local is then kept in a variable from the line that sets it.
      def written_by_name?(name, given) = @places.number_written_by_name?(name) && number_held_by_setup?(given)

      # Runs the block, the verb +verb+ at +node+, with +arguments+ and +keywords+, and gives back
      # its answer. A name of a number the verb is known to write is handed to it as the variable
      # that number is kept in (#variable_handed_for).
      def writing_numbers_by_name(node, verb, arguments, keywords)
        locals = [*arguments, *keywords.values].grep(Symbol).uniq.filter_map { |name| number_local_named(name) }
        return yield(arguments, keywords) if locals.empty?

        written_here, unknown = locals.partition { |local| @places.named_write?(verb, local.name) }
        handed = written_here.to_h { |local| [local.name, variable_handed_for(node, local)] }
        rename = ->(given) { given.is_a?(Symbol) ? handed.fetch(given, given) : given }
        answer, written = @builder.noting_named_writes(unknown.map(&:name)) do
          yield(arguments.map(&rename), keywords.transform_values(&rename))
        end
        unknown.each { |local| note_named_write(verb, local) if written.include?(local.name) }
        written_here.each { |local| assign_written_number(node, local, handed.fetch(local.name)) }
        answer
      end

      # The local of the game that `:name` means where the walk is, if it holds a number: a local of
      # the code walked, then one of the code around it, then one of the game block.
      def number_local_named(name)
        depth = (0...pass_scope_count).find { |at| pass_scope(at).key?(name) }
        return (Local.new(name: name, depth: depth) if number_held_by_walk?(pass_scope(depth)[name].value)) if depth

        outer = @found.scopes.index { |scope| scope.locals.include?(name) }
        binding = outer ? @binding : @builder.setup_binding
        # Asked of the list of locals: a Symbol such as `:C3` names none, and Ruby raises on it.
        return unless binding&.local_variables&.include?(name) && number_held_by_setup?(binding.local_variable_get(name))

        Local.new(name: name, depth: outer && (outer + pass_scope_count))
      end

      def number_held_by_walk?(held)
        held.instance_of?(Kinds::Variable) || held.instance_of?(Kinds::NilVariable) || number_held_by_setup?(held)
      end

      # Is +held+ what a local holds where it is a number of the game's: a plain value, or the
      # variable of a draw (`x = rand(1..6)` above the loop), which VBlank named and the game did
      # not? A local that holds a `var` handle is that variable already.
      def number_held_by_setup?(held)
        case held
        when Integer, Float, Symbol, true, false, nil then true
        # VBlank's own names start with two underscores.
        when DSL::Value then held.handle? && held.name.start_with?("__")
        else false
        end
      end

      # The variable the verb is handed for +local+: its own, where that is a whole number named as
      # the local is, and else a hidden one, assigned to the local once the verb has run
      # (#assign_written_number). A fraction, a Symbol or a nil is then changed as Ruby's
      # assignment changes it.
      def variable_handed_for(node, local)
        variable = number_local_variable(node, local)
        return local.name if variable && whole_number_named?(variable, local.name)

        @builder.hidden_variable(:named_write).name
      end

      # The variable the number of +local+ is kept in, made now where it is one of setup's. Nil for
      # a local of the pass that is not kept in one yet.
      def number_local_variable(node, local)
        if local.depth && pass_local?(local.depth)
          held = pass_scope(local.depth)[local.name].value
          return held.is_a?(Kinds::Variable) ? held : nil
        end
        return setup_variable(node, local.depth, local.name) if local.depth

        @builder.note_walking_body(self)
        @places.write(@builder.game_block_key(local.name), @builder.setup_binding, place(node))
      end

      def whole_number_named?(variable, name)
        variable.instance_of?(Kinds::Variable) && variable.kind == :number && !variable.or_nil? && !variable.mixed? &&
          variable.handle.name == name
      end

      # `local = handed`, after a verb wrote the hidden variable +handed+ for it.
      def assign_written_number(node, local, handed)
        return if handed == local.name

        given = DSL::Value.new(@builder, IR::Build.var_ref(handed))
        return write_local(node, local.name, local.depth, given) if local.depth

        number_local_variable(node, local).write(given, place(node))
      end

      # +verb+ was seen to write the number of +local+'s name, so the next build keeps it.
      def note_named_write(verb, local)
        @places.note_named_write(verb, local.name)
        return if local.depth && pass_local?(local.depth)

        depth = local.depth
        @places.note_found(depth ? place_key(depth, local.name) : @builder.game_block_key(local.name))
      end
    end
  end
end
