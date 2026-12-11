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
      # nil where
      # +name+ is no comparison. Two values that each hold either are refused.
      def mixed_compare_kind(node, name, arguments)
        return nil unless Walk::VALUE_COMPARES.include?(name)

        refuse_argument_count!(node, name, arguments, 1)
        kind = Kinds.of(arguments.first)
        return kind if %i[number flag].include?(kind) && !mixed?(arguments.first)

        refuse_not_built!(node, "`#{name}` of a value that is true or false, then a number, and #{Kinds::Variable.class_words(arguments.first)},")
      end

      # +name+ asked of +receiver+, which holds a number or a flag as the game plays.
      def mixed_call(node, receiver, name, arguments, keywords)
        return opposite(truth(receiver)) if name == :!
        return false if name == :nil?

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
    end
  end
end
