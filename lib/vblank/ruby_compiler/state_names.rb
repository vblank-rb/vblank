# frozen_string_literal: true

require "set"

module VBlank
  module RubyCompiler
    # The Symbols each variable of a Symbol may hold, as the build finds them: those it is given, and those of
    # each variable it is given from. A variable given one the build cannot follow, a room's field read, may
    # hold any the game names.
    #
    # Method: points-to analysis by inclusion (Andersen, 1994), of the names a variable may hold
    # (docs/research/ruby-compiler-prior-art.md, 3).
    class StateNames
      def initialize
        @given = Hash.new { |hash, variable| hash[variable] = Set.new }
        @sources = Hash.new { |hash, variable| hash[variable] = Set.new }
        @read = {}.compare_by_identity
      end

      # The handle of a State, read from a table, holds one of +names+ or nil.
      def note_read(handle, names) = @read[handle] = names

      # +value+, a Symbol or a State, is put in the variable named +variable+.
      def note(variable, value)
        return @given[variable] << value unless value.is_a?(Kinds::State)

        return @given[variable].merge(@read.fetch(value.handle)) if @read.key?(value.handle)

        @sources[variable] << (value.handle.handle? ? value.handle.name : nil)
      end

      # The variable named +variable+ is given a Symbol the build cannot name, one read from an Array the game
      # changes: it may hold any the game names.
      def note_any(variable) = @sources[variable] << nil

      # The Symbols the variable named +variable+ may hold, or nil where it may hold any.
      def held_by(variable, seen = Set.new)
        return Set.new unless seen.add?(variable)

        @sources[variable].to_a.reduce(@given[variable].dup) do |names, source|
          found = source && held_by(source, seen) or return nil
          names | found
        end
      end
    end
  end
end
