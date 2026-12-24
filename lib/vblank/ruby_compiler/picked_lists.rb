# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # A list picked from several by a number the game works out, mixed into Walk: `lists[channel]`
    # of an Array of lists, and `state.fetch(field)` of a Hash of lists read at a name the game
    # goes round.
    #
    # A list is a place in the console's memory, so which one is read is a test of the number:
    # the call on the picked list is made on each list, on a side of a test of which one it is,
    # as a call on one of several objects is (ChoiceCalls). Only `[]` and `[]=` are asked of it.
    # A number that is none of the lists' stops the game, as Ruby's KeyError does for a Hash, or
    # its nil with no `[]` does for an Array.
    #
    # Method: The Trick (Jones, Gomard and Sestoft, 4.8.3), on which list is read.
    module PickedLists
      # The lists, in the order of their numbers, and the number the game works out.
      Picked = Data.define(:lists, :number, :stop_message)

      # What a picked list is asked.
      READS = %i[[]].freeze
      WRITES = %i[[]=].freeze

      private

      # Are +items+ two or more lists the game keeps?
      def lists_only?(items) = items.size > 1 && items.all?(DSL::List)

      # +lists+ picked at +number+, stopping the game where the number is none of theirs.
      def pick_list(node, lists, number, message)
        stop_where((number < 0) | (number >= lists.size)) { message } if number.is_a?(DSL::Value) # rubocop:disable Style/NumericPredicate -- the game's test
        Picked.new(lists: lists, number: number, stop_message: message)
      end

      # +name+ asked of +picked+ at +node+, with +arguments+.
      def picked_lists_call(node, picked, name, arguments)
        unless (READS.include?(name) && arguments.one?) || (WRITES.include?(name) && arguments.size == 2)
          refuse_not_built!(node, "`#{name}` of a list the game picks from several by a number it works out,")
        end
        return apply(node, picked.lists[picked.number], name, arguments, {}) if picked.number.is_a?(Integer)

        at_each_picked_list(node, picked, wanted: READS.include?(name)) { |list| apply(node, list, name, arguments, {}) }
      end

      # Runs the block for each of +picked+'s lists, on a side of a test of the number being its
      # own. The last list has no test, since the number is one of them. Gives what the block gave.
      def at_each_picked_list(node, picked, wanted:, &arm)
        sides = lambda do |at|
          list = picked.lists[at]
          return arm.call(list) if at == picked.lists.size - 1

          played_branch(node, truth(picked.number == at), [], wanted: wanted) { |held| held ? arm.call(list) : sides.call(at + 1) }
        end
        sides.call(0)
      end
    end
  end
end
