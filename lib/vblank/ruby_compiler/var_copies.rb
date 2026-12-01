# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The locals that took the number of a variable that is an object to Ruby: one a `var` line made,
    # or a handle gives (a sprite's `x`).
    #
    # A local keeps the number it was given, and a changing word asked of it (`x.store!(3)`) changes
    # the local alone. To Ruby the local is another name for that object, which the word would
    # change. So the word is refused on such a local (Walk#verb_call), where nothing has given it
    # another number since. A word asked of the variable itself, or of a block's own name for it, is right.
    class VarCopies
      # What the builder names the number a loop counts with, which no line of the game made.
      LOOP_NUMBER = /\A__/

      def initialize
        @own = Set.new
        @copies = {}
      end

      # +handle+ is a variable the compiler made for a place of the game's.
      def note_own(handle) = @own << handle.name

      # The local whose variable is +handle+ was given +value+.
      def note_copy(handle, value)
        return unless value.is_a?(DSL::Value) && value.handle? && !@own.include?(value.name) && !value.name.match?(LOOP_NUMBER)

        @copies[handle.name] = value.name
      end

      # The local whose variable is +handle+ was given another number.
      def note_written(handle) = @copies.delete(handle.name)

      # The name of the variable that +receiver+ is a copy of, or nil.
      def copied(receiver) = receiver.is_a?(DSL::Value) && receiver.handle? ? @copies[receiver.name] : nil
    end
  end
end
