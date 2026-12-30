# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of a value that is true or false at one moment and a whole number at
    # another (Kinds::Mixed). The call is walked once for the number and once for the flag, each
    # side of a branch on the byte that says which it holds, as ChoiceCalls walks a call once for
    # each object a place may hold. A call the flag side has no method for stops the game there, as
    # Ruby's NoMethodError does.
    #
    # Method: The Trick (Jones, Gomard and Sestoft, 4.8.3), on the kind a place holds.
    module MixedCalls
      ANSWER_NAME = :mixed_answer # The variable a call on a place of two kinds answers in

      # Is the place at +site+ one of those variables, the compiler's own and no place of the game?
      def self.answer_site?(site) = site.is_a?(Array) && site[1] == ANSWER_NAME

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
        # A String is never equal to a number or to true or false.
        return :words if arguments.first.instance_of?(String)
        # So is a Symbol.
        return :symbol if arguments.first.is_a?(Symbol)
        return :fraction if Kinds::Variable.fraction_value?(arguments.first)

        refuse_not_built!(node, "`#{name}` of a value that is true or false, then a number, and #{Kinds::Variable.class_words(arguments.first)},")
      end

      # A verb handed +given+, a place that holds a number at one moment and something else at
      # another, is refused in the game's words.
      def refuse_two_kinds_for_verb!(node, name, given)
        other = if given.words? then "words"
                elsif given.symbol? then "a name (a Symbol)"
                else "true or false"
                end
        raise Refused.new("#{place(node)}: `#{name}` cannot use this value. It holds a number at one moment and #{other} " \
                          "at another. To fix this, give it a number, and keep the other value in a variable of its own.")
      end

      # Where the colour is in the arguments of the verbs that write text.
      TEXT_COLOUR_PLACES = { draw_text: 3, draw_number: 3 }.freeze

      # A colour is one of the names or numbers the build knows, never one of two kinds of value.
      def refuse_two_kinds_for_colour!(node, name, arguments)
        place = Walk::COLOUR_PLACES[name] || TEXT_COLOUR_PLACES[name] or return
        refuse_two_kinds_for_verb!(node, name, arguments[place]) if mixed?(arguments[place])
      end

      # A sprite's or another handle's method handed a place that holds a number or true or false.
      def refuse_truth_for_number!(node, name, given)
        mixed = given.find { |each| mixed?(each) && !each.fraction? && !each.words? && !each.symbol? }
        refuse_two_kinds_for_verb!(node, name, mixed) if mixed
      end

      # +given+, what the verb or handle method +name+ is handed at +node+, where it is a place that
      # holds a whole number or a fraction (`x = 1`, then `x += 0.5`): one number, the fraction the
      # place holds now, as a place that started as 1.0 would hand over. The game stops where the
      # place holds true, false or nil, as the verb does in Ruby. Anything else is as it is.
      def number_for_verb(node, name, given)
        return given unless mixed?(given) && given.fraction? && !given.words? && !given.symbol?

        # The verb may want a whole number, which is the number itself, or a fraction, which holds
        # no more than 32767.
        whole = @builder.hidden_variable(:copy)
        whole.write_value(given.number)
        held = @builder.hidden_variable(:copy, like: given.fraction)
        held.write_value(given.number.clamp(-32_768, 32_767).to_f)
        given.fraction_test.record_branch do
          held.write_value(given.fraction)
          whole.write_value(given.fraction.floor)
        end
        held.keep_whole_form(whole)
        given.flag_test.record_branch { @builder.record_flag_stop("#{place(node)}: `#{name}` is given true or false, and it needs a number. To fix this, give it a number.") }
        if given.nilable?
          message = "#{place(node)}: `#{name}` is given nil, and it needs a number. To fix this, test the value for nil before this line."
          given.nil_test.record_branch { @builder.record_stop(message) }
        end
        held
      end

      # +name+ asked of +receiver+, which holds a number or a flag as the game plays.
      def mixed_call(node, receiver, name, arguments, keywords)
        return opposite(truth(receiver)) if name == :!
        return nil_test(receiver) if name == :nil?
        return class_question(node, arguments.first, receiver) if %i[is_a? kind_of?].include?(name) && arguments.one? && arguments.first.is_a?(Module)
        return mixed_compared_with_nil(receiver, name) if Walk::VALUE_COMPARES.include?(name) && arguments.size == 1 && arguments.first.nil?
        return mixed_compared_with_mixed(node, receiver, name, arguments.first) if Walk::VALUE_COMPARES.include?(name) && arguments.one? && mixed?(arguments.first)

        return mixed_words_call(node, receiver, name, arguments, keywords) if receiver.words?
        return mixed_symbol_call(node, receiver, name, arguments, keywords) if receiver.symbol?
        return mixed_fraction_call(node, receiver, name, arguments, keywords) if receiver.fraction?

        compared = mixed_compare_kind(node, name, arguments)
        played_branch(node, receiver.number_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_number|
          if compared && (compared == :fraction ? :number : compared) != (holds_number ? :number : :flag)
            # A number is never equal to true or false, and a flag never to a number.
            name == :!=
          elsif holds_number && compared == :fraction
            # 3 == 3.0 in Ruby: the whole number is read as the fraction it equals.
            apply(node, receiver.number.to_f, name, arguments, keywords)
          elsif holds_number
            apply(node, receiver.number, name, arguments, keywords)
          elsif receiver.nilable?
            mixed_flag_or_nil_call(node, receiver, name, arguments, keywords, compared)
          else
            mixed_flag_call(node, receiver, name, arguments, keywords)
          end
        end
      end

      # +name+ asked of +receiver+, which may hold a String: a String is asked as a picked one is
      # (WordsCalls), and anything else as the rest is.
      def mixed_words_call(node, receiver, name, arguments, keywords)
        played_branch(node, receiver.words_test, [], wanted: choice_answer_wanted?(node, name), answer_name: ANSWER_NAME) do |holds_words|
          if holds_words
            words_call(node, receiver.words_read, name, arguments, keywords)
          else
            mixed_call(node, receiver.without_words, name, arguments, keywords)
          end
        end
      end

      # +name+ asked of +receiver+, which may hold a fraction: a fraction is asked as one is, and
      # anything else as the rest is. Where the answers of the two sides are of different kinds (a
      # whole number and a fraction), the answer is held by a place that mixes them.
      def mixed_fraction_call(node, receiver, name, arguments, keywords)
        played_branch(node, receiver.fraction_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_fraction|
          if holds_fraction
            mixed_fraction_side_call(node, receiver.fraction, name, arguments, keywords)
          else
            mixed_call(node, receiver.without_fraction, name, arguments, keywords)
          end
        end
      end

      # +name+ asked of +fraction+, what the place holds where it holds a fraction. A flag is never
      # equal to it, and a whole number the game works out is read as the fraction it equals where
      # it is compared with it.
      def mixed_fraction_side_call(node, fraction, name, arguments, keywords)
        return name == :!= if Walk::VALUE_COMPARES.include?(name) && arguments.one? && [true, false].include?(arguments.first)

        compares = Walk::VALUE_COMPARES.include?(name) || ORDERING.include?(name)
        arguments = arguments.map { |each| compares && each.is_a?(DSL::Value) && !each.fraction? ? each.to_f : each }
        apply(node, fraction, name, arguments, keywords)
      end

      # +name+ asked of +receiver+, which may hold a Symbol: a Symbol is asked as a state is, and
      # anything else as the rest is.
      def mixed_symbol_call(node, receiver, name, arguments, keywords)
        played_branch(node, receiver.symbol_test, [], wanted: choice_answer_wanted?(node, name), answer_name: ANSWER_NAME) do |holds_symbol|
          if holds_symbol
            apply(node, receiver.symbol_read, name, arguments, keywords)
          else
            mixed_call(node, receiver.without_symbol, name, arguments, keywords)
          end
        end
      end

      # +name+ asked of +receiver+ with +arguments+ where one holds a String as the game plays and
      # the receiver is not a number or true or false: a verb that draws it, or a String of the
      # game's compared with it. Anything else is NOT_ANSWERED.
      def mixed_words_argument_call(node, receiver, name, arguments, keywords)
        other = arguments.first
        return Walk::NOT_ANSWERED unless mixed?(other)

        if name == :draw_text && other.words?
          return played_branch(node, other.words_test, [], wanted: false) do |holds_words|
            if holds_words
              apply(node, receiver, name, [other.words_read, *arguments.drop(1)], keywords)
            else
              @builder.stop_here!("#{place(node)}: draw_text draws words (a String, or a list of character codes). " \
                                  "It was given a number or true or false, and draw_number draws a number (ArgumentError)")
            end
          end
        end
        return Walk::NOT_ANSWERED unless receiver.instance_of?(String) && arguments.one? && keywords.empty? && %i[== != === eql?].include?(name)

        # A String is equal only to a String that says the same.
        return name == :!= unless other.words?

        played_branch(node, other.words_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_words|
          holds_words ? words_call(node, other.words_read, name, [receiver], {}) : name == :!=
        end
      end

      # +name+ asked of a Symbol, or a place that holds one, with +arguments+ where one holds a Symbol as
      # the game plays: they are equal where the other holds a Symbol of that name. Anything else is
      # NOT_ANSWERED.
      def mixed_symbol_argument_call(node, receiver, name, arguments, keywords)
        other = arguments.first
        return Walk::NOT_ANSWERED unless (receiver.is_a?(Symbol) || receiver.is_a?(Kinds::State)) && mixed?(other) && arguments.one? && keywords.empty? && Walk::VALUE_COMPARES.include?(name)
        return name == :!= unless other.symbol?

        played_branch(node, other.symbol_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_symbol|
          holds_symbol ? apply(node, receiver, name, [other.symbol_read], {}) : name == :!=
        end
      end

      # +name+ asked of the true or false +receiver+ holds. The game stops where true or false has
      # no such method.
      def mixed_flag_call(node, receiver, name, arguments, keywords)
        return apply(node, receiver.flag, name, arguments, keywords) if true.respond_to?(name)

        @builder.stop_for_flag!("#{place(node)}: undefined method '#{name}' for true or false (NoMethodError)")
      end

      # +name+ asked of +receiver+ where it holds true, false or nil: the byte says which.
      def mixed_flag_or_nil_call(node, receiver, name, arguments, keywords, compared)
        played_branch(node, receiver.nil_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_nil|
          if holds_nil
            if compared
              # nil is never equal to true or false.
              name == :!=
            elsif nil.respond_to?(name)
              apply(node, nil, name, arguments, keywords)
            else
              @builder.stop_here!("#{place(node)}: undefined method '#{name}' for nil (NoMethodError)")
            end
          else
            mixed_flag_call(node, receiver, name, arguments, keywords)
          end
        end
      end

      # `receiver == nil`, `nil == receiver` and their relatives.
      def mixed_compared_with_nil(receiver, name) = name == :!= ? present_test(receiver) : nil_test(receiver)

      # `range === subject`, +subject+ a place that mixes kinds: a number or a fraction is asked
      # whether it lies in +range+, and nothing else does.
      def mixed_range_test(node, subject, range) = number_of_mixed_test(node, subject) { |number| given_matches(node, number, range) }

      # The test the block gives of the number that +mixed+ holds, handed as a whole number, and
      # as a fraction where it may be one: false where it holds neither.
      def number_of_mixed_test(node, mixed)
        whole = test_where(node, mixed.number_test, false) { yield mixed.number }
        return whole unless mixed.fraction?

        either_test(whole, test_where(node, mixed.fraction_test, false) { yield mixed.fraction })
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
        if arguments.one? && keywords.empty? && mixed?(arguments.first)
          range = receiver.is_a?(Range) || receiver.is_a?(Walk::PlayedRange)
          return mixed_compared_with_nil(arguments.first, name) if receiver.nil? && Walk::VALUE_COMPARES.include?(name)
          return mixed_range_test(node, arguments.first, receiver) if name == :=== && range
        end

        answer = mixed_words_argument_call(node, receiver, name, arguments, keywords)
        return answer unless answer.equal?(Walk::NOT_ANSWERED)

        answer = mixed_symbol_argument_call(node, receiver, name, arguments, keywords)
        return answer unless answer.equal?(Walk::NOT_ANSWERED)

        kind = Kinds.of(receiver)
        comparing = Walk::VALUE_COMPARES.include?(name)
        return Walk::NOT_ANSWERED unless arguments.one? && keywords.empty? && %i[number fraction flag].include?(kind) && (comparing || ARITHMETIC.include?(name) || ORDERING.include?(name))

        other = arguments.first
        if other.words?
          # A String is never equal to a number or to true or false, and stops arithmetic.
          return played_branch(node, other.words_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_words|
            if !holds_words then mixed_argument_call(node, receiver, name, [other.without_words], keywords)
            elsif comparing then name == :!=
            else @builder.stop_here!(mixed_flag_operand_message(node, receiver, name, "String"))
            end
          end
        end
        if other.symbol?
          # A Symbol is never equal to a number or to true or false, and stops arithmetic.
          return played_branch(node, other.symbol_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_symbol|
            if !holds_symbol then mixed_argument_call(node, receiver, name, [other.without_symbol], keywords)
            elsif comparing then name == :!=
            else @builder.stop_here!(mixed_flag_operand_message(node, receiver, name, "Symbol"))
            end
          end
        end
        if other.fraction?
          # A fraction beside the whole numbers and flags the place holds: asked as a fraction
          # where it is one, and as the rest where it is not.
          test = other.fraction_test
          return played_branch(node, test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_fraction|
            if holds_fraction then apply(node, receiver, name, [other.fraction], {})
            else mixed_argument_call(node, receiver, name, [other.without_fraction], keywords)
            end
          end
        end
        if other.nilable?
          # nil is never equal to a number or to true or false, and stops arithmetic and ordering.
          return played_branch(node, other.nil_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_nil|
            if !holds_nil then mixed_argument_call(node, receiver, name, [other.without_nil], keywords)
            elsif comparing then name == :!=
            else @builder.stop_here!(mixed_flag_operand_message(node, receiver, name, "nil"))
            end
          end
        end
        played_branch(node, other.number_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_number|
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
      def mixed_flag_operand_message(node, receiver, name, operand = "true or false")
        written = receiver.is_a?(DSL::Value) && receiver.fraction? ? "Float" : "Integer"
        return "#{place(node)}: comparison of #{written} with #{operand} failed (ArgumentError)" if ORDERING.include?(name)

        "#{place(node)}: #{operand} can't be coerced into #{written} (TypeError)"
      end

      # +name+, `==` or a relative, asked of +receiver+ with +other+, which holds a number or a flag
      # too: the byte of each is asked, and two of one kind are compared as that kind.
      # +fraction+ compared with +whole+, a place with no fraction in it now: a whole number is read
      # as the fraction it equals, and a flag is never equal to a fraction.
      def fraction_against_whole(node, fraction, name, whole, fraction_first:)
        played_branch(node, whole.number_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_number|
          if !holds_number then name == :!=
          elsif fraction_first then apply(node, fraction, name, [whole.number.to_f], {})
          else apply(node, whole.number.to_f, name, [fraction], {})
          end
        end
      end

      def mixed_compared_with_mixed(node, receiver, name, other)
        if receiver.nilable?
          # nil is equal only to nil.
          return played_branch(node, receiver.nil_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_nil|
            if !holds_nil then mixed_compared_with_mixed(node, receiver.without_nil, name, other)
            elsif other.nilable? then mixed_compared_with_nil(other, name)
            else name == :!=
            end
          end
        end
        if other.nilable?
          return played_branch(node, other.nil_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_nil|
            if holds_nil then name == :!=
            else mixed_compared_with_mixed(node, receiver, name, other.without_nil)
            end
          end
        end

        if receiver.words?
          return played_branch(node, receiver.words_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_words|
            if holds_words then words_call(node, receiver.words_read, name, [other], {})
            else mixed_compared_with_mixed(node, receiver.without_words, name, other)
            end
          end
        end
        if other.words?
          # A String is equal only to a String.
          return played_branch(node, other.words_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_words|
            if holds_words then name == :!=
            else mixed_compared_with_mixed(node, receiver, name, other.without_words)
            end
          end
        end

        if receiver.symbol?
          return played_branch(node, receiver.symbol_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_symbol|
            if !holds_symbol then mixed_compared_with_mixed(node, receiver.without_symbol, name, other)
            elsif other.symbol?
              played_branch(node, other.symbol_test, [], wanted: true, answer_name: ANSWER_NAME) do |other_holds_symbol|
                other_holds_symbol ? apply(node, receiver.symbol_read, name, [other.symbol_read], {}) : name == :!=
              end
            else name == :!=
            end
          end
        end
        if other.symbol?
          # A Symbol is equal only to a Symbol.
          return played_branch(node, other.symbol_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_symbol|
            if holds_symbol then name == :!=
            else mixed_compared_with_mixed(node, receiver, name, other.without_symbol)
            end
          end
        end

        if receiver.fraction?
          return played_branch(node, receiver.fraction_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_fraction|
            if !holds_fraction then mixed_compared_with_mixed(node, receiver.without_fraction, name, other)
            elsif other.fraction?
              played_branch(node, other.fraction_test, [], wanted: true, answer_name: ANSWER_NAME) do |other_holds_fraction|
                if other_holds_fraction then apply(node, receiver.fraction, name, [other.fraction], {})
                else fraction_against_whole(node, receiver.fraction, name, other, fraction_first: true)
                end
              end
            else fraction_against_whole(node, receiver.fraction, name, other, fraction_first: true)
            end
          end
        end
        if other.fraction?
          return played_branch(node, other.fraction_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_fraction|
            if holds_fraction then fraction_against_whole(node, other.fraction, name, receiver, fraction_first: false)
            else mixed_compared_with_mixed(node, receiver, name, other.without_fraction)
            end
          end
        end

        played_branch(node, receiver.number_test, [], wanted: true, answer_name: ANSWER_NAME) do |holds_number|
          played_branch(node, other.number_test, [], wanted: true, answer_name: ANSWER_NAME) do |other_holds_number|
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
