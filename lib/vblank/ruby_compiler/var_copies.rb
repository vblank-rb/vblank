# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The places that take the number of a variable that is an object to Ruby: one a `var` line made,
    # or one a handle gives (a sprite's `x`).
    #
    # A place keeps the number it was given, and a changing word asked of it (`x.store!(3)`) changes
    # the place alone. To Ruby the place is another name for that object, which the word would
    # change. So a word asked of a place that is ever given such a variable's number, straight or
    # through other places, is refused. Which places those are is read from the finished program:
    # what each store holds, whichever path it is on and whichever comes first.
    class VarCopies
      # What VBlank names the variables that no line of the game made.
      MADE_BY_VBLANK = /\A__/

      Change = Data.define(:name, :word, :place)

      def initialize
        @own = Set.new
        @changes = []
      end

      # The compiler made the variable +name+ for a place of the game's.
      def note_own(name) = @own << name

      # The changing +word+ was asked of +receiver+ at +place+.
      def note_change(receiver, word, place)
        @changes << Change.new(name: receiver.name, word: word, place: place) if receiver.is_a?(DSL::Value) && receiver.handle?
      end

      # Refuses a changing word asked of a place that takes a variable's number in +program+.
      def refuse_lost_changes!(program)
        return if @changes.all? { |change| variable?(change.name) }

        taken = numbers_taken(program)
        @changes.each do |change|
          next if variable?(change.name)

          variable = variable_reached(change.name, taken) or next
          raise Refused.at(change.place, "`#{change.word}` on a place that takes the number of `#{variable}`",
                           why: "The place holds a copy of the number, so `#{change.word}` would not change `#{variable}`.",
                           fix: "To fix this, call `#{change.word}` on the variable itself, or give the place its new number with `=`.")
        end
      end

      private

      # Is +name+ a variable that is an object to Ruby?
      def variable?(name) = !@own.include?(name) && !name.match?(MADE_BY_VBLANK)

      # What each variable and list of +program+ is given the number of: a variable's name, or a list's in an Array.
      def numbers_taken(program)
        program.walk.each_with_object(Hash.new { |all, name| all[name] = Set.new }) do |node, taken|
          case node.kind
          when :set then taken[node.var].merge(origins(node.value))
          when :list_push, :list_set, :list_fill then taken[[node.name]].merge(origins(node.value))
          end
        end
      end

      # Whose number +value+ may be as it is: the bigger of two is one of them, and a sum is a number of its own.
      def origins(value)
        case value.kind
        when :var_ref then [value.name]
        when :list_get then [[value.name]]
        when :clamped then [value.operand, value.min, value.max].flat_map { |each| origins(each) }
        else []
        end
      end

      def variable_reached(name, taken)
        seen = Set.new
        waiting = [name]
        until waiting.empty?
          each_name = waiting.shift
          next unless seen.add?(each_name)
          return each_name if each_name.is_a?(Symbol) && variable?(each_name)

          waiting.concat(taken[each_name].to_a)
        end
        nil
      end
    end
  end
end
