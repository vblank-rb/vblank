# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The places that take the number of a variable that is an object to Ruby: one a `var` line made,
    # or one a handle gives (a sprite's `x`).
    #
    # A place keeps the number it was given, and a changing word asked of it (`x.write_value(3)`)
    # changes the place alone. To Ruby the place is another name for that object, which the word
    # would change. So a word asked of a place that is ever given such a variable's number, straight
    # or through other places, is refused. Which places those are is read from the finished program:
    # what each store holds, whichever path it is on and whichever comes first.
    #
    # A `var` line's number kept in two of setup's places is one variable on the console. To Ruby an
    # assignment gives the one place another number, and the other keeps what it had, so a number
    # assigned through one name and kept under another is refused as well: where the other is one that
    # setup's locals reach, whether or not anything reads it (Places#other_places_holding), and where
    # per-frame code uses it.
    #
    # Method: points-to analysis (Andersen, 1994) of the places that take a variable's number.
    class VarCopies
      # What VBlank names the variables that no line of the game made.
      MADE_BY_VBLANK = /\A__/

      Change = Data.define(:name, :word, :place)

      def initialize
        @own = Set.new
        @changes = []
        @names = Hash.new { |all, variable| all[variable] = {} }
        @assigned = {}
        @assigned_in = Hash.new { |all, variable| all[variable] = Set.new.compare_by_identity }
        @made_after_assignment = Hash.new { |all, variable| all[variable] = {} }
      end

      # Is +name+ a variable that a `var` line of the game made, which is an object to Ruby?
      def var_line?(name) = variable?(name)

      # The compiler made the variable +name+ for a place of the game's.
      def note_own(name) = @own << name

      # The changing +word+ was asked of +receiver+ at +place+. A number with no name of its own
      # (a field of a pool's thing) is no variable a `var` line made, so it takes none's number.
      def note_change(receiver, word, place)
        return unless receiver.is_a?(DSL::Value) && receiver.handle? && receiver.name && !routine_state?(receiver.name)

        @changes << Change.new(name: receiver.name, word: word, place: place)
      end

      # Per-frame code used +value+, what setup left in the place +key+ (a local, a field or an item), which the
      # game writes as +written+.
      def note_used(value, key, written)
        @names[value.name][key] = written if value.is_a?(DSL::Value) && value.handle?
      end

      # The local +key+ of the pass was made by +body+ (the walk of one routine or of the loop) as
      # another name for +value+'s variable. A local made after +body+ assigned the variable holds
      # the number it has by then, so it is kept only to see whether a later assignment of the same
      # body leaves it behind (#note_assigned).
      def note_made_as_name(value, key, written, body)
        return note_used(value, key, written) unless value.is_a?(DSL::Value) && value.handle? && @assigned_in[value.name].include?(body)

        @made_after_assignment[value.name][key] = written
      end

      # The place +key+ stopped holding +value+'s number: it was given another. Where the variable
      # has been assigned already, the place was read after that and the note stays, so the refusal
      # below still fires; where not, nothing can have read a changed number through the place.
      def note_released(value, key)
        return unless value.is_a?(DSL::Value) && value.handle?

        @made_after_assignment[value.name].delete(key)
        @names[value.name].delete(key) unless @assigned.key?(value.name)
      end

      # +body+, per-frame code, assigned, at +place+, the place +key+ that setup left +value+ in. A local that
      # +body+ made before this line, as another name for the variable, now holds the number the variable had.
      def note_assigned(value, key, written, place, body)
        return unless value.is_a?(DSL::Value) && value.handle? && !SetupWrites.draw?(value)

        note_used(value, key, written)
        @assigned[value.name] ||= [key, written, place]
        @assigned_in[value.name] << body
        left_behind = @made_after_assignment[value.name]
        return if left_behind.empty?

        left_behind.each { |each_key, each_written| note_used(value, each_key, each_written) }
        left_behind.clear
        @assigned[value.name] = [key, written, place]
      end

      # Refuses a `var` line's number that is assigned through one name and kept under another.
      def refuse_two_names!(places)
        other_place = places.other_place_finder
        @assigned.each do |variable, (key, written, place)|
          _, other = @names[variable].find { |each_key, _| each_key != key }
          other ||= other_place.call(variable, key)
          next if other.nil?

          given_to = other.start_with?("@draw_orders") ? "the `by:` of `draw_in_order`" : "`#{other}`"
          raise Refused.at(place, "`#{written}`, given a new number where #{given_to} holds the same `var` line's number,",
                           why: "In Ruby #{given_to} keeps the number `#{written}` had, and `#{written}` alone gets the new one. " \
                                "A `var` line makes one number on the console, so both would change.",
                           fix: "To fix this, give each name a number of its own, " \
                                "or keep the number as a plain number (`hp = 3`).")
        end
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

      # Is +name+ a variable VBlank made to hold the state of one of its own routines, as the pen
      # of words drawn at a column the game works out (DSL::ListText)? The library gives it a
      # `var` line's number and changes it with `write_value`. The game has no name for it, so no
      # other name for it can lose the change.
      def routine_state?(name) = Messages::MadeNames.read(name)&.first == :list_text_part

      # Is +name+ a variable that is an object to Ruby?
      def variable?(name) = !@own.include?(name) && !name.match?(MADE_BY_VBLANK)

      # What each variable and list of +program+ is given the number of: a variable's name, or a list's in an Array.
      # A `copy` statement is one the library writes for places of its own, which no word is asked
      # of.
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
