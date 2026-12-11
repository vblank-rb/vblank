# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # `call :"level#{level}"` where `level` is a whole number the game works out. Ruby makes the
    # Symbol as the game plays, so the routine it names is not known while the game is built. The
    # routines it can name are: every routine whose name is the written words around a whole
    # number. The call is a pick among them, as a `case` on the number that calls each one is, and
    # a number that names none stops the game.
    module MadeNameCalls
      # Is +node+ a `call` of a Symbol made with a whole number the game works out in it? Where it
      # is, the call is built and the answer is [true, what the call gives]; otherwise [false,
      # nil].
      def call_by_made_name(node)
        symbol = node.arguments&.arguments&.first
        one_symbol = symbol.is_a?(Prism::InterpolatedSymbolNode) && node.arguments.arguments.one?
        return [false, nil] unless one_symbol

        parts = symbol.parts.map { |part| name_part(part) }
        played = parts.select { |part| part.is_a?(DSL::Value) }
        return [false, nil] unless played.one? && parts.none?(Symbol)

        [true, pick_routine_by_number(node, parts)]
      end

      private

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

        TEXT_PART_CLASSES.any? { |kind| given.instance_of?(kind) } ? given.to_s : :other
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

      def pick_routine_by_number(node, parts)
        number = parts.find { |part| part.is_a?(DSL::Value) }
        routines = routines_named_like(parts)
        if routines.empty?
          raise Refused.at(place(node), "`call` of a Symbol made with a number the game works out",
                           why: "No routine has a name like it.",
                           fix: "To fix this, name a routine with a number, such as `func(:level1)`.")
        end

        kept = Kinds::Variable.made(@builder, :level, number, place(node)).read
        stop_unless_named(node, kept, routines)
        routines.each do |at, name|
          apply(node, kept, :==, [at], {}).open_branch
          @builder.call(name)
          @builder.close_branch
        end
        nil
      end

      # The game stops when +kept+ is none of the numbers of +routines+: Ruby has no routine of
      # that name.
      def stop_unless_named(node, kept, routines)
        routines.each_key { |at| apply(node, kept, :!=, [at], {}).open_branch }
        numbers = routines.keys.sort.join(', ')
        words = "#{place(node)}: `call` names no routine: the number is none of #{numbers}"
        @builder.record_stop(words, checked: true)
        routines.size.times { @builder.close_branch }
      end
    end
  end
end
