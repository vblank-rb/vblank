# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # `:"level#{level}"` where `level` is a whole number the game works out. Ruby makes the Symbol
    # as the game plays, so which Symbol it is is not known while the game is built. The Symbols it
    # can be are: every routine whose name is the written words around a whole number, and any other
    # Symbol that no routine of the game has.
    #
    # ### A pick among known values, kept as a state
    #
    # This is the first of the values that are one of several known when the game is built (the
    # design of the picks). The decision for all of them: the value is a small number, an index
    # into the table of the values the walk found, and every place that holds a number holds it
    # the same way. A Symbol already is that: a state is one number per name for the whole game
    # (Kinds::State), so the made Symbol is a state whose number is looked up from the game's
    # number. Each place that holds a state (a local, a field of an object, a slot of a list)
    # holds it with no change, and `call`, `==` and `case` read it as they read a written one. The
    # number that names no routine is the state of a name no line writes (OTHER_NAME), so it
    # equals no written Symbol and a `call` of it stops the game. The names it can be are noted
    # for the place that holds it (StateNames), which is how a `call` knows which funcs to
    # dispatch over.
    module MadeNameCalls
      # The state of a Symbol made from a number that names no routine. No game writes it.
      OTHER_NAME = :"(a name with no routine)"

      private

      # The state `:"level#{level}"` is: a variable holding the number of the Symbol the game's
      # number makes, or nil where +node+ is no Symbol made with one number the game works out (the
      # ordinary walk takes it).
      def symbol_made_from_number(node)
        parts = node.parts.map { |part| name_part(part) }
        played = parts.select { |part| part.is_a?(DSL::Value) }
        return nil unless played.one? && parts.none?(Symbol)

        at = place(node)
        state = made_name_variable(at)
        state.store!(@builder.state_number(OTHER_NAME, at))
        routines_named_like(parts).each do |each, name|
          apply(node, played.first, :==, [each], {}).open_branch
          state.store!(@builder.state_number(name, at))
          @builder.close_branch
          @builder.state_names.note(state.name, name)
        end
        Kinds::State.new(handle: state)
      end

      def made_name_variable(at)
        Kinds::Variable.state_variable(@builder, :made_name, 0, at).tap do |handle|
          @builder.note_variable_with_no_var_line(handle.name)
          @builder.note_pass_local(handle.name)
          @builder.note_set_each_pass(handle.name)
        end
      end

      # A written piece of the Symbol, or the number the game works out. A piece that is another
      # kind is left to the ordinary walk, which refuses it.
      def name_part(part)
        return part.unescaped if part.is_a?(Prism::StringNode)

        given = known_part_given_or_played(part)
        given.is_a?(DSL::Value) || given.is_a?(String) ? given : :other
      end

      def known_part_given_or_played(part)
        written = part.is_a?(Prism::EmbeddedVariableNode) ? part.variable : part.statements
        given = written && value(written)
        return given if given.is_a?(DSL::Value) && Kinds.of(given) == :number && !given.fraction?

        Walk::TEXT_PART_CLASSES.any? { |kind| given.instance_of?(kind) } ? given.to_s : :other
      end

      # The routines named like +parts+ with a whole number in the place of the played one, as a
      # Hash of that number to the routine's name.
      def routines_named_like(parts)
        before = parts.take_while { |part| !part.is_a?(DSL::Value) }.join
        after = parts.drop_while { |part| !part.is_a?(DSL::Value) }.drop(1).join
        shape = /\A#{Regexp.escape(before)}(-?\d+)#{Regexp.escape(after)}\z/
        names = @builder.declared_function_names.filter_map do |name|
          written = name.to_s.delete_prefix("_scene_")
          written unless name.to_s.start_with?("_") && !name.to_s.start_with?("_scene_")
        end
        names.each_with_object({}) do |name, found|
          digits = shape.match(name)&.captures&.first
          found[digits.to_i] = name.to_sym if digits && digits.to_i.to_s == digits
        end
      end
    end
  end
end
