# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # The reads of an Array where Ruby may give nil (an item past the end, `pop` of an empty one),
    # and what a game does with what they give.
    #
    # - One whose nil the game handles (asked `nil?`, tested by `if`, the left of `||`, asked with
    #   `&.`, kept in a place the game gives nil) gives nil as Ruby does (Kinds::OrNil), at the cost
    #   of keeping whether it is.
    # - Any other needs no nil: the game stops at the read where Ruby has nil, at the cost of one
    #   check. A read the build can show is inside its Array needs no check.
    #
    # So a read is a plain number unless the game's own lines say it can be nil, and no build has to
    # find out by trying.
    #
    # Which it is, the walk knows only after it met the read, so a build notes where each answer
    # goes and what is asked of it (#flow, #note_asked), and the game is built again with the reads
    # found to give nil (Places::NilAnswerSite).
    #
    # ### Where an answer goes
    #
    # What an answer goes into is a variable or a room's list, and it is followed through those
    # whatever order the lines run in. So a place given the answer of one read and asked for nil
    # anywhere has all its reads give nil. An answer put in an Array is followed to the reads of the
    # Array that are asked for nil.
    #
    # Method: points-to analysis (Andersen, 1994) of where each answer goes, over what the walk
    # notes.
    class NilAnswers
      def initialize
        @sites = {}.compare_by_identity
        @flows = Hash.new { |hash, from| hash[from] = Set.new }
        @asked = Set.new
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
      def note_asked(value)
        spot = spot_of(value)
        @asked << spot if spot
      end

      # The sites of the reads asked what tells nil from a number, as far as the walk has come.
      def sites_told = sites.select { |site| reaches?(site, @asked) }

      # The sites of the reads whose answer +value+ may be.
      def sites_of(value)
        spot = spot_of(value) or return []
        (sites | [spot].select { |each| each.first == :nil_answer }).select { |site| reaches?(site, [spot]) }
      end

      private

      def sites = [*@flows.keys, *@asked].select { |spot| spot.first == :nil_answer }.uniq

      def spot_of(value)
        case value
        when Kinds::OrNil then spot_of(value.handle)
        when Kinds::Made then value.nil_spot || (spot_of(value.index) if value.in_room?)
        when Order::Taken then spot_of(value.value)
        when Symbol then [:list, value].freeze
        when DSL::Value then @sites[value] || (value.handle? ? [:variable, value.name, @variables_lent.fetch(value.name, 0)].freeze : nil)
        end
      end

      # Does what +from+ gives go into one of +spots+, through any number of places?
      def reaches?(from, spots, seen = Set.new)
        return true if spots.include?(from)
        return false unless seen.add?(from) && @flows.key?(from)

        @flows[from].any? { |target| reaches?(target, spots, seen) }
      end
    end
  end
end
