# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of a value that is true or false at one moment and a whole number at
    # another (Kinds::Mixed). The call is walked once for the number and once for the flag, each
    # side of a branch on the byte that says which it holds, as ChoiceCalls walks a call once for
    # each object a place may hold. A call the flag side has no method for stops the game there, as
    # Ruby's NoMethodError does.
    module MixedCalls
      private

      def mixed?(value) = value.is_a?(Kinds::Mixed)

      # The kind, :number or :flag, of what +name+, `==` or a relative, compares the value with, or
      # nil where +name+ is no comparison or the other side is a Mixed too
      # (#mixed_compared_with_mixed). An argument that is neither a number nor a flag is refused.
      def mixed_compare_kind(node, name, arguments)
        return nil unless Walk::VALUE_COMPARES.include?(name)

        refuse_argument_count!(node, name, arguments, 1)
        return nil if mixed?(arguments.first)

        kind = Kinds.of(arguments.first)
        return kind if %i[number flag].include?(kind)

        refuse_not_built!(node, "`#{name}` of a value that is true or false, then a number, and #{Kinds::Variable.class_words(arguments.first)},")
      end

      # +name+ asked of +receiver+, which holds a number or a flag as the game plays.
      def mixed_call(node, receiver, name, arguments, keywords)
        return opposite(truth(receiver)) if name == :!
        return false if name == :nil?
        return mixed_compared_with_mixed(node, receiver, name, arguments.first) if Walk::VALUE_COMPARES.include?(name) && arguments.one? && mixed?(arguments.first)

        compared = mixed_compare_kind(node, name, arguments)
        played_branch(node, receiver.number_test, [], wanted: true, answer_name: :mixed_answer) do |holds_number|
          if compared && compared != (holds_number ? :number : :flag)
            # A number is never equal to true or false, and a flag never to a number.
            name == :!=
          elsif holds_number
            apply(node, receiver.number, name, arguments, keywords)
          elsif true.respond_to?(name)
            apply(node, receiver.flag, name, arguments, keywords)
          else
            @builder.stop_here!("#{place(node)}: undefined method '#{name}' for true or false (NoMethodError)")
          end
        end
      end

      # The operators that take a number and the ones that order it, whose answer Ruby stops on
      # where the number is given true or false.
      ARITHMETIC = %i[+ - * / % ** & | ^ << >>].freeze
      ORDERING = %i[< <= > >=].freeze

      # +name+ asked of +receiver+, a number or a flag, given +arguments+ one of which holds a
      # number or a flag as the game plays: walked once for each, each side of a branch on the byte.
      # A number is never equal to true or false; arithmetic and ordering with true or false stop
      # the game as Ruby does. Any other call is NOT_ANSWERED.
      def mixed_argument_call(node, receiver, name, arguments, keywords)
        kind = Kinds.of(receiver)
        comparing = Walk::VALUE_COMPARES.include?(name)
        return Walk::NOT_ANSWERED unless arguments.one? && keywords.empty? && %i[number fraction flag].include?(kind) && (comparing || ARITHMETIC.include?(name) || ORDERING.include?(name))

        other = arguments.first
        played_branch(node, other.number_test, [], wanted: true, answer_name: :mixed_answer) do |holds_number|
          if comparing && (kind == :flag) == holds_number
            # A number is never equal to true or false, and a flag never to a number.
            name == :!=
          elsif kind == :flag
            apply(node, receiver, name, [other.flag], {})
          elsif holds_number
            apply(node, receiver, name, [other.number], {})
          elsif comparing
            name == :!=
          else
            @builder.stop_here!(mixed_flag_operand_message(node, receiver, name))
          end
        end
      end

      # What Ruby says where a number is combined with true or false by +name+.
      def mixed_flag_operand_message(node, receiver, name)
        written = receiver.is_a?(DSL::Value) && receiver.fraction? ? "Float" : "Integer"
        return "#{place(node)}: comparison of #{written} with true or false failed (ArgumentError)" if ORDERING.include?(name)

        "#{place(node)}: true or false can't be coerced into #{written} (TypeError)"
      end

      # +name+, `==` or a relative, asked of +receiver+ with +other+, which holds a number or a flag
      # too: the byte of each is asked, and two of one kind are compared as that kind.
      def mixed_compared_with_mixed(node, receiver, name, other)
        played_branch(node, receiver.number_test, [], wanted: true, answer_name: :mixed_answer) do |holds_number|
          played_branch(node, other.number_test, [], wanted: true, answer_name: :mixed_answer) do |other_holds_number|
            if holds_number != other_holds_number
              # A number is never equal to true or false, and a flag never to a number.
              name == :!=
            elsif holds_number
              apply(node, receiver.number, name, [other.number], {})
            else
              apply(node, receiver.flag, name, [other.flag], {})
            end
          end
        end
      end
    end
  end
end
