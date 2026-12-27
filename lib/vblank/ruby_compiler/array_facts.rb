# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # What a whole Array of plain values holds, asked of its items once for what it holds. A line
    # that reads an Array at a place worked out in play asks these of all of them, and a game may
    # keep a big level in one, read at hundreds of places.
    #
    # ### When an Array is asked again
    #
    # Once it holds anything else. Setup is Ruby and changes Arrays between the lines that read
    # them, so each answer is kept beside a copy of the items it was given for. Only an Array of
    # numbers, Symbols, true, false and nil has its answers kept: nothing can change one of those
    # in itself, so the same items are the same answers. An object's answer can change while the
    # Array holds it (a Struct frozen later in setup), so an Array with one is asked every time.
    class ArrayFacts
      def initialize = @items_and_answers = {}.compare_by_identity

      # The block's answer to +question+ of +array+, kept while the Array holds what it did.
      def fetch(array, question)
        held, answers = @items_and_answers[array]
        unless held&.eql?(array)
          held = array.dup.freeze
          answers = ({} if held.all? { |item| unchanging?(item) })
          @items_and_answers[array] = [held, answers]
        end
        return yield unless answers

        answers.fetch(question) { answers[question] = yield }
      end

      private

      def unchanging?(item)
        case item
        when Integer, Float, Symbol, NilClass, TrueClass, FalseClass then true
        else false
        end
      end
    end
  end
end
