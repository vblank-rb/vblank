# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # The reads of an Array where Ruby may give nil (an item past the end, `pop` of an empty one), and what a
    # game does with what they give.
    #
    # - One whose nil the game can tell (asked `nil?`, the left of `||`, kept in a place that may be
    #   nil) gives nil as Ruby does (Kinds::OrNil), at the cost of keeping whether it is.
    # - One used at once as a number needs no nil. Ruby raises on that line where it is nil, so the
    #   game stops there, at the cost of one check.
    # - Any other may be used on a later line, on some passes, or never, and Ruby goes on until it is.
    #   It is tried as nil (#unproven).
    #
    # Which it is, the walk knows only after it met the read, so a build notes where each answer
    # goes and what is asked of it (#flow, #note_asked), and the game is built again with the reads
    # found to give nil (Places::NilAnswerSite).
    #
    # ### The reads tried as nil
    #
    # A build is read again for many things, so a read left unproven is tried as nil from the next
    # reading on (Places::NilTriedEarly), and one first met once the build has settled is tried
    # then. Some lines take no value that may be nil yet, such as the end of a Range. Where one
    # refuses the game, the reads whose answers it was given (#met_by) stop the game again, and it
    # is built once more (RubyCompiler.stop_again, .without_refused_tries). So no game is refused
    # for a try, and a read that keeps its stop stops in plain words where Ruby has nil. It never
    # goes on with a wrong number.
    #
    # A refused try costs the readings since it was first tried, and nothing of it stays. What was
    # learnt in them may rest on a nil that is not there, so the build goes back to what it knew
    # before, gives the read its stop, and learns the rest again (RubyCompiler::GameBlock#taking_back).
    # A try whose answer a later reading puts in an Array is taken back the same way. Every reading
    # walks the whole game with its tries, the kept one too, so a line that takes no nil is met even
    # where earlier readings left it out.
    #
    # ### Where an answer goes
    #
    # What an answer goes into is a variable or a room's list, and it is followed through those
    # whatever order the lines run in. So a place given the answer of one read and asked for nil
    # anywhere has all its reads give nil. An answer put in an Array is followed to the reads of the
    # Array that are asked for nil. No other read whose answer goes into an Array is tried, so no
    # Array is made to hold nil for a try.
    #
    # Method: points-to analysis (Andersen, 1994) of where each answer goes, over what the walk
    # notes. The try and the way back from it are our own.
    class NilAnswers
      def initialize
        @sites = {}.compare_by_identity
        @flows = Hash.new { |hash, from| hash[from] = Set.new }
        @asked = Set.new
        @unproven = Hash.new(0)
        @open_reads = {}
        @met = []
        @refused = Set.new
        @named = Set.new
        @refused_as_nil = Set.new
        # An error is found again only while something still holds it, so one the build has
        # dropped goes with its backtrace. Keys are compared with `eql?`, as a Hash's are, so two
        # errors of a game's own class that defines it can be taken for one.
        @met_by_error = ObjectSpace::WeakKeyMap.new
        @variables_lent = Hash.new(0)
      end

      # The variable +name+, which held one call's local, now holds another's
      # (PerFrameVerbs#local_copy_for): what goes into it from here has nothing to do with what went
      # into it before.
      def note_variable_lent(name) = @variables_lent[name] += 1

      # The read known by +site+ gives a String or a handle, whose answers #note does not follow
      # into an Array for a read that stops the game.
      def note_named(site) = @named << site

      # The sites of +sites+ whose answer, a number, is put in an Array.
      def into_arrays(sites) = sites.select { |site| !@named.include?(site) && reaches_array?(site) }

      # +value+ is what the read known by +site+ gives.
      def note(value, site) = value.handle? ? @flows[site] << spot_of(value) : @sites[value] = site

      # The read known by +site+ stops the game past the end, where Ruby has a nil that the line
      # does not use at once.
      def note_unproven(site) = @unproven[site] += 1

      # The read known by +site+ is written straight into a call that refuses a value that may be
      # nil.
      def note_refused_as_nil(site) = @refused_as_nil << site

      # The sites to try as nil: of those, each met more often than the lines after it used it at
      # once (#close_read), and none that a call would refuse.
      def unproven = @unproven.select { |site, times| times.positive? && !@refused_as_nil.include?(site) && !reaches_array?(site) }.keys

      # The local kept in the variable +name+ was given what the read known by +site+ gives, a
      # number or a stop, and +mark+ is where the program has come to (Builder#statement_mark).
      def open_read(site, name, mark) = @open_reads[name] = [site, mark]

      # The local kept in the variable +name+ is used where nil stops Ruby. If nothing between the
      # read and here shows, or may not run, the read's own stop is Ruby's: the game stops on the
      # read's line and Ruby on this one, with nothing to tell between them.
      def close_read(name, mark)
        site, opened = @open_reads.delete(name)
        return unless opened&.container.equal?(mark.container)

        since = mark.container.children.reverse_each.take_while { |statement| !statement.equal?(opened.last) }
        @unproven[site] -= 1 if since.all? { |statement| unseen?(statement, name) }
      end

      # The line being walked was given +met+: the site of a read, a value or an Array.
      def note_met(met) = @met << met

      # Runs the block, the walk of one line. What stops it is found again by what the line was
      # given (#note_error_kept).
      def walking_line
        outside = @met
        @met = []
        yield
      rescue StandardError => e
        @met_by_error[e] ||= @met
        raise
      ensure
        @met = outside
      end

      # +error+ is told of the game: the reads whose answers its line was given are #refused.
      def note_error_kept(error) = @refused.merge(met_by(error))

      # The sites of the reads whose answers a refused line was given.
      attr_reader :refused

      # The sites of the reads whose answers the line that +error+ stopped was given.
      def met_by(error) = (@met_by_error[error] || []).flat_map { |met| met.is_a?(Array) ? [met] : sites_of(met) }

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
        spots = value.is_a?(ArrayRoom) ? [[:array, value.array.__id__], *value.list_names.map { |name| [:list, name] }] : [spot_of(value)].compact
        spots.empty? ? [] : (sites | spots.select { |spot| spot.first == :nil_answer }).select { |site| reaches?(site, spots) }
      end

      private

      # Does +statement+ show nothing: a variable of the build's own set, not the one named +name+,
      # or a stop tested for?
      def unseen?(statement, name)
        case statement.kind
        when :set then statement.var != name && statement.var.start_with?(IR::Build::KEPT_VARIABLE_PREFIX)
        when :if then statement.else.nil? && statement.children.all? { |inner| inner.kind == :stop || unseen?(inner, name) }
        else false
        end
      end

      def sites = [*@flows.keys, *@asked].select { |spot| spot.first == :nil_answer }.uniq

      def spot_of(value)
        case value
        when Kinds::OrNil then spot_of(value.handle)
        when Kinds::Made then value.nil_spot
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

      def reaches_array?(from, seen = Set.new)
        return true if from.first == :array
        return false unless seen.add?(from) && @flows.key?(from)

        @flows[from].any? { |target| reaches_array?(target, seen) }
      end
    end
  end
end
