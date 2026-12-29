# frozen_string_literal: true

module VBlank
  module RubyCompiler
    # The lines of the game that give a place a handle or nil, for a refusal of a place that holds
    # one of several objects to name (ArrayChoiceRefusals). A line in a routine walked after the
    # refused one is known from the build before (Places::GivenLineKey), which did not refuse it.
    class GivenLines
      # A +line+ of the game ("game.rb:12"), and whether it gives nil or an object.
      Line = Data.define(:line, :gives_nil)

      # The name the game wrote for the place at +site+, a local or an instance variable, or nil.
      def self.place_name(site)
        case site
        in [Places::Key => key, *] then key.name
        in [Places::FieldKey => key, *] if key.name.start_with?("@") then key.name
        in [:made, Symbol => name, *] if name != :answer then name
        else nil
        end
      end

      def initialize(places)
        @places = places
        @lines = Hash.new { |hash, site| hash[site] = [] }
        @sources = Hash.new { |hash, site| hash[site] = [] }
        @nil_starts = Set.new
      end

      # The line at +place+ gives +value+ to the place known by +site+. A value read from another
      # place comes from the lines that gave it there.
      def note(site, value, place)
        choice = value.is_a?(Kinds::OrNil) ? value.choice : value
        return @sources[site] |= [choice.source] if choice.is_a?(Kinds::Choice) && choice.source

        @lines[site] |= [Line.new(line: place.to_s, gives_nil: value.nil?)]
      end

      # Setup leaves the place known by +site+ nil.
      def note_nil_start(site) = @nil_starts << site

      # The name of the place that setup leaves nil, and that what the place at +site+ holds comes
      # from, or nil where there is none, or where the game block itself does not set it.
      def name_started_as_nil(site, seen = {})
        return if seen.key?(site)

        seen[site] = true
        return @sources.fetch(site, []).lazy.filter_map { |from| name_started_as_nil(from, seen) }.first unless @nil_starts.include?(site)

        site in [Places::Key, *] | [Places::FieldKey(path: [:self]), *] and GivenLines.place_name(site)
      end

      # Every line met so far, in this build or the one before, that what the place at +site+ holds
      # comes from, in the order of the game's file.
      def of(site, seen = {})
        return [] if seen.key?(site)

        seen[site] = true
        [*known[site], *@lines.fetch(site, []), *@sources.fetch(site, []).flat_map { |from| of(from, seen) }]
          .uniq.sort_by { |each| [each.line[/.*(?=:)/].to_s, each.line[/\d+\z/].to_i] }
      end

      # Tells the next build the lines of the place at +site+.
      def carry_over(site)
        of(site).each { |each| @places.note_found(Places::GivenLineKey.new(site: site, given: each)) }
      end

      private

      def known
        @known ||= @places.known_of(Places::GivenLineKey).group_by(&:site).transform_values { |keys| keys.map(&:given) }.tap { |lines| lines.default = [] }
      end
    end
  end
end
