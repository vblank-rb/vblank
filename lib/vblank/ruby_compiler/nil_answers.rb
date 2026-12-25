# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # The reads of an Array where Ruby may give nil (an item past the end, `pop` of an empty one), and what a
    # game does with what they give.
    #
    # A read whose answer is used as a number and nothing else needs no nil: Ruby raises where it is nil, so
    # the game stops there and goes on with a number on every other path, at the cost of one check. A read
    # whose nil the game can tell (asked `nil?`, held against something, the left of `||`, kept in a place that
    # is, or that may be nil) gives nil as Ruby does (Kinds::OrNil), at the cost of keeping whether it is.
    # Which it is, the walk knows only after it met the read, so a build notes where each answer goes and what
    # is asked of it (#flow, #note_asked), and the game is built again with the reads found to give nil
    # (Places::NilAnswerSite).
    #
    # What an answer goes into is a variable or a room's list, and it is followed through those whatever order
    # the lines run in. So a place given the answer of one read and asked anything anywhere has all its
    # reads give nil. An answer put in an Array is followed to the reads of the Array that are asked for nil.
    # One only compared keeps its stop where it goes into an Array, so no Array is made to hold nil for that.
    #
    # Held against a number (`x == 3`, `when 3`), nil is false. That is asked by many games that never read past
    # an end, and some use the number where nothing but a number is built yet (an end of a Range). So a
    # read that is only compared keeps its stop where its answer reaches such a use (#note_number_use).
    #
    # One that is missed stops the game where Ruby has nil, in plain words, and never goes on with a
    # wrong number.
    #
    # Method: points-to analysis (Andersen, 1994) of where each answer goes, over what the walk
    # notes.
    class NilAnswers
      def initialize
        @sites = {}.compare_by_identity
        @flows = Hash.new { |hash, from| hash[from] = Set.new }
        @asked = Set.new
        @compared = Set.new
        @number_uses = Set.new
        @variables_lent = Hash.new(0)
      end

      # The variable +name+, which held one call's local, now holds another's
      # (PerFrameVerbs#local_copy_for): what goes into it from here has nothing to do with what went
      # into it before.
      def note_variable_lent(name) = @variables_lent[name] += 1

      # +value+ is what the read known by +site+ gives.
      def note(value, site) = value.handle? ? @flows[site] << spot_of(value) : @sites[value] = site

      # +value+ was put in +target+: a variable's handle, or the name of a list.
      def flow(value, target)
        from = spot_of(value)
        @flows[from] << spot_of(target) if from
      end

      # +made+, an object kept by value, was put in a place whose objects are known by +spot+: what asks the place
      # for nil asks the read that gave it.
      def flow_to_made_place(made, spot)
        from = spot_of(made)
        @flows[from] << spot if from
      end

      # +value+ is put in +array+, Ruby's own, and what a read known by +site+ gives is from it.
      def flow_into_array(value, array)
        from = spot_of(value)
        @flows[from] << [:array, array.__id__].freeze if from
      end

      def flow_from_array(array, site) = @flows[[:array, array.__id__].freeze] << site

      # +answer+ is worked out from +value+, and is nil where that is: what asks it of nil asks +value+ too.
      def flow_to_answer(value, answer)
        from = spot_of(value) or return
        @sites[answer] ||= [:answer, answer.__id__].freeze unless answer.handle?
        @flows[from] << spot_of(answer)
      end

      # +value+ is read from +array+ at a place that has an item.
      def note_array_read(value, array) = @sites[value] ||= [:array, array.__id__].freeze

      # +value+ is read from the list named +list+.
      def note_list_read(value, list) = @sites[value] = spot_of(list)

      # +value+, or the place of it, was asked what tells nil from a number.
      def note_asked(value) = note_in(@asked, value)

      # +value+ was held against another, which nil is not equal to.
      def note_compared(value) = note_in(@compared, value)

      # +value+ was used where what may be nil is not built.
      def note_number_use(value) = note_in(@number_uses, value)

      # The sites of the reads asked what tells nil from a number, as far as the walk has come.
      def sites_told = sites.select { |site| reaches?(site, @asked) }

      # The sites of the reads whose answer +value+ may be.
      def sites_of(value)
        spot = spot_of(value)
        spot ? sites.select { |site| reaches?(site, [spot]) } : []
      end

      # The sites of those only compared, and used nowhere that takes no nil.
      def sites_compared
        sites.select { |site| reaches?(site, @compared, into_arrays: false) && !reaches?(site, @number_uses, into_arrays: false) && !reaches_array?(site) }
      end

      private

      def sites = [*@flows.keys, *@asked, *@compared].select { |spot| spot.first == :nil_answer }.uniq

      def spot_of(value)
        case value
        when Kinds::Made then value.nil_spot
        when Symbol then [:list, value].freeze
        when DSL::Value then @sites[value] || (value.handle? ? [:variable, value.name, @variables_lent.fetch(value.name, 0)].freeze : nil)
        end
      end

      def note_in(spots, value)
        spot = spot_of(value)
        spots << spot if spot
      end

      # Does what +from+ gives go into one of +spots+, through any number of places?
      def reaches?(from, spots, seen = Set.new, into_arrays: true)
        return true if spots.include?(from)
        return false if from.first == :array && !into_arrays
        return false unless seen.add?(from) && @flows.key?(from)

        @flows[from].any? { |target| reaches?(target, spots, seen, into_arrays: into_arrays) }
      end

      def reaches_array?(from, seen = Set.new)
        return true if from.first == :array
        return false unless seen.add?(from) && @flows.key?(from)

        @flows[from].any? { |target| reaches_array?(target, seen) }
      end
    end
  end
end
