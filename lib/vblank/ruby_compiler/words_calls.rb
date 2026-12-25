# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What per-frame code asks of a String the game picks from Strings it knows (Kinds::Words),
    # mixed into Walk.
    #
    # `==` with a String is one test of the number the place holds. Any other call is walked once
    # for each String the place may hold, each side of a branch on the number, with that String in
    # its place: so `draw_text`, `size` and the rest are answered by the one known String they
    # are asked of, as ChoiceCalls walks a call once for each object. The last side has no test,
    # since the place holds one of them.
    #
    # Method: The Trick (Jones, Gomard and Sestoft, 4.8.3), on which String a place holds.
    module WordsCalls
      private

      def words?(value) = value.is_a?(Kinds::Words)

      # Is a call made on a picked String, or given one?
      def words_asked?(receiver, arguments) = words?(receiver) || arguments.any? { |given| words?(given) }

      # +name+ asked of +receiver+ with +arguments+, one of which (or the receiver) is picked.
      def words_call(node, receiver, name, arguments, keywords)
        return words_test(node, receiver, name, arguments.first) if words_compared?(receiver, name, arguments, keywords)
        return words_nil_test(receiver) if receiver.is_a?(Kinds::Words) && %i[nil? !].include?(name) && arguments.empty?

        wanted = choice_answer_wanted?(node, name)
        words_dispatch(node, first_words(receiver, arguments), wanted: wanted) do |known|
          words_known_call(node, receiver, name, arguments, keywords, known)
        end
      end

      # Is +words+ nil: a test of its number where it may be, or never.
      def words_nil_test(words)
        words.consume!
        return false unless words.strings.include?(nil)

        words.handle == @builder.words_number(nil, nil)
      end

      # `kind === words`, a class asked of a picked String, which may be nil.
      def words_class_question(kind, words)
        of_text, of_nil = [String, NilClass].map { |each| each <= kind || false }
        return of_text if of_text == of_nil

        is_nil = words_nil_test(words)
        return is_nil if of_nil

        is_nil.is_a?(DSL::Condition) ? opposite(is_nil) : !is_nil
      end

      # Ruby's truth of +words+: only nil is not true.
      def words_truth(words)
        test = words_nil_test(words)
        test.is_a?(DSL::Condition) ? opposite(test) : true
      end

      def first_words(receiver, arguments) = [receiver, *arguments].find { |given| words?(given) }

      # +name+ asked of +receiver+ with +arguments+ where the first picked String is +known+.
      def words_known_call(node, receiver, name, arguments, keywords, known)
        at = words?(receiver) ? nil : arguments.index { |given| words?(given) }
        receiver = known if at.nil?
        arguments = arguments.each_with_index.map { |given, each| each == at ? known : given } unless at.nil?
        return apply(node, receiver, name, arguments, keywords) unless known.nil?

        # A verb given nil raises in Ruby, which stops the game on the passes the place holds nil.
        begin
          apply(node, receiver, name, arguments, keywords)
        rescue ArgumentError, TypeError => e
          @builder.stop_here!("#{place(node)}: #{e.message} (#{e.class})")
        end
      end

      def words_compared?(receiver, name, arguments, keywords)
        keywords.empty? && arguments.size == 1 && %i[== != === eql?].include?(name) &&
          [receiver, arguments.first].all? { |given| words?(given) || given.instance_of?(String) || given.nil? } &&
          [receiver, arguments.first].none? { |given| words?(given) && given.strings.any?(Kinds::Template) }
      end

      # The words of +template+ as text the game works out, from the numbers in +slots+: made on the
      # side of the branch that holds it, as `"HP #{hp}"` is where it is written.
      def template_text(node, template, slots)
        # A build that has just found the Template, and is built again, has no numbers kept yet.
        pieces = template.parts.map { |part| part.is_a?(Integer) ? (slots[part] || 0).dup : part }
        played_text_of(node, pieces)
      end

      # `one == other` of two Strings, either picked: a test of their numbers, or known where
      # no String is shared.
      def words_test(node, one, name, other)
        [one, other].each { |each| each.consume! if words?(each) }
        same = same_words(node, one, other)
        return same unless name == :!=

        same.is_a?(DSL::Condition) ? opposite(same) : !same
      end

      def same_words(node, one, other)
        return known_words_test(node, one, other) unless words?(other) && words?(one)

        shared = one.strings & other.strings
        return false if shared.empty?

        one.handle == other.handle
      end

      # `when given` on +subject+, where either is a picked String: a class is asked of String, and
      # anything else is `==`.
      def words_when_test(condition, subject, given)
        return words_class_question(given, subject) if words?(subject) && given.is_a?(Module)
        return truth(apply(condition, subject, :==, [given], {})) if mixed?(subject) || mixed?(given)
        return false unless [subject, given].all? { |each| words?(each) || each.instance_of?(String) || each.nil? }

        truth(words_test(condition, subject, :==, given))
      end

      # A String that is not picked compared with one that is: false where the place cannot hold it.
      def known_words_test(node, one, other)
        picked, known = words?(one) ? [one, other] : [other, one]
        return false unless picked.strings.include?(known)
        return true if picked.strings.size == 1 # not `one?`, which counts no nil

        picked.handle == @builder.words_number(known, place(node))
      end

      # The test of whether +words+ holds +known+ now.
      def holds_words_test(node, words, known) = words.handle == @builder.words_number(known, place(node))

      # What the block gives for +words+, handed each String it may be, on a side of a branch on the
      # number the place holds. The answer is kept where it is +wanted+.
      def words_dispatch(node, words, wanted:)
        words.consume!
        spot = choice_spot(node)
        answer = nil
        sides = lambda do |left|
          member, *rest = left
          if rest.empty?
            given = yield(member.is_a?(Kinds::Template) ? template_text(node, member, words.slots) : member)
            # A place that can hold one String only has one answer. An object or a handle (a file
            # of the copy) is kept as it is: no variable holds it.
            if wanted
              answer = held_as_it_is?(words, given) ? given : keep_answer(spot, answer, given, :words_answer)
            else
              unused_until_asked(given)
            end
            next
          end
          played_branch(spot, holds_words_test(node, words, member), [], wanted: false) do |holds|
            sides.call(holds ? [member] : rest)
          end
        end
        words.source.while_read { sides.call(words.strings) }
        answer.note_derived_from(words.source) if answer.is_a?(Kinds::WordsVariable)
        return answer if wanted && held_as_it_is?(words, answer)

        wanted ? answer&.read : nil
      end

      # Is +given+, the one answer of +words+, an object a place holds as it is?
      def held_as_it_is?(words, given) = words.strings.size == 1 && Kinds::FixedField.holds?(given)
    end
  end
end
