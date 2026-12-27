# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # Which reads tried as nil can give the nil that a refused line was handed (#behind). A build
    # stops those reads again and keeps the rest (RubyCompiler.stop_again).
    #
    # The answer is read off the program the reading recorded. Each place a value moves through, a
    # variable or a list, is written by a statement there, so the walk notes only the two ends:
    # where each read's nil went first (#note_read), and what each line was handed (#note_given).
    # The statements are then followed back from the second to the first. What only picks a value
    # (the number of an item) or tests for one brings no nil with it, and is not followed.
    #
    # ### A line that ends the walk early
    #
    # What a refused line would have given its names, the lines after it may not do without, so the
    # reading that refuses does not walk all of them, and its program may lack a write that brings
    # the nil to the line. So at the end of each reading with tries the build notes, for each
    # variable, the reads its nil came from (#noted_after), and carries the notes on.
    #
    # Too many reads named costs those the nil they would have given, and naming none stops every
    # read. Neither makes a game that runs on where Ruby would not.
    #
    # Method: a backward slice (Weiser's program slicing, as Tip's survey of 1995 tells it), over
    # the writes of values alone. The notes carried from reading to reading are our own.
    class NilSlice
      # The places of a value that pick it out: the value comes from the list or table alone.
      PICKED = %i[list_get table_get].freeze

      def initialize
        @reads = Hash.new { |hash, site| hash[site] = Set.new }
        @given = []
        @refused = []
        # An error is found again only while something still holds it, so one the build has
        # dropped goes with its backtrace.
        @given_to_error = ObjectSpace::WeakKeyMap.new
      end

      # Runs the block, the walk of one line. What stops it is found again by what the line was
      # given (#note_error_kept).
      def walking_line
        outside = @given
        @given = []
        yield
      rescue StandardError => e
        @given_to_error[e] ||= @given
        raise
      ensure
        @given = outside
      end

      # The line being walked was given +given+: the site of a read, a value that may be nil, or an
      # Array.
      def note_given(given) = @given << given

      # +error+ is told of the game, so what its line was given is refused.
      def note_error_kept(error) = @refused.concat(given_to(error))

      # The read known by +site+ gives +answer+, which may be nil.
      def note_read(site, answer) = @reads[site].merge(nil_places(answer))

      # The reads of +tried+ that can give the nil of what the refused lines were handed, +error+'s
      # among them, in +program+ or by the notes of earlier readings (+noted+).
      def behind(error, program, tried:, noted:)
        handed = [*@refused, *given_to(error)]
        direct, values = handed.partition { |each| each.is_a?(Array) }
        reached = places_behind(values.flat_map { |value| nil_places(value) }, program)
        shown = tried.select do |site|
          direct.include?(site) || @reads.fetch(site, []).any? { |place| reached.include?(place) }
        end.to_set
        shown | (reached.flat_map { |place| noted.fetch(place, []).to_a }.to_set & tried)
      end

      # +noted+, with the reads of +tried+ added that +program+ brings a nil from to each place. A
      # number the build kept between two statements has another name at the next reading, so none
      # is noted.
      def noted_after(program, tried, noted)
        written_from = writes(program).each_with_object({}) do |(place, sources), found|
          sources.each { |source| (found[source] ||= []) << place }
        end
        noted = noted.dup
        tried.each do |site|
          spread(@reads.fetch(site, []), written_from).each do |place|
            next if place.start_with?(IR::Build::KEPT_VARIABLE_PREFIX)

            sites = noted[place]
            noted[place] = sites ? sites | [site] : Set[site] unless sites&.include?(site)
          end
        end
        noted.freeze
      end

      private

      def given_to(error) = (error && @given_to_error[error]) || []

      # The variables and lists that hold the nil of +value+, or say that it is one.
      def nil_places(value)
        case value
        when Kinds::OrNil then (value.absent ? [value.absent.node] : value.nodes).flat_map { |node| places_read(node) }
        when Kinds::Mixed then places_read(value.tag.node)
        when ArrayRoom then value.nil_list_names
        else []
        end
      end

      # The variables and lists the value +node+ works out takes a value from.
      def places_read(node)
        return [*listed(node.own_lists_read)] if PICKED.include?(node.kind)

        sources_within(node)
      end

      # The places +node+ and the values it is worked out from take a value from.
      def sources_within(node)
        [*listed(node.own_variables_read), *listed(node.own_lists_read), *node.operand_nodes.flat_map { |each| places_read(each) }]
      end

      def listed(names) = names.equal?(IR::ANY) ? [] : names

      # Each place +program+ writes, with the places it writes it from.
      def writes(program)
        @writes ||= program.walk.each_with_object({}) do |node, found|
          written = [*listed(node.own_variables_written), *listed(node.own_lists_written)]
          next if written.empty?

          sources = sources_of(node)
          written.each { |place| (found[place] ||= []).concat(sources) }
        end
      end

      # The places the statement +node+ takes the values it writes from.
      def sources_of(node)
        case node.kind
        when :list_set, :list_push then places_read(node.value)
        else sources_within(node)
        end
      end

      def places_behind(places, program) = places.empty? ? Set[] : spread(places, writes(program))

      # +from+, and every place +edges+ leads to from one of them, through any number of places.
      def spread(from, edges)
        found = from.to_set
        left = found.to_a
        while (place = left.pop)
          edges.fetch(place, []).each { |each| left << each if found.add?(each) }
        end
        found
      end
    end
  end
end
