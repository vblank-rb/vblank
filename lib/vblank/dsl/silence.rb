# frozen_string_literal: true

module VBlank
  module DSL
    # What a sound verb hands back in a silent build (Builder::SilentSound): the song list, effect
    # list, recording, instrument or AdLib handle the game would have had, which takes every
    # call a game makes on it and does nothing. It lets game code that plays what it declared build
    # unchanged, with no sound anywhere in the program.
    class Silence
      # The name the game gave what this stands in for, or nil where it never named one.
      attr_reader :name

      def initialize(name = nil) = @name = name

      # Plays nothing. Takes whatever the real handle's `play` takes.
      def play(*_what, **_how) = self

      # Stops nothing.
      def stop = self

      # How many entries the list this stands in for holds: none are built.
      def count = 0
    end
  end
end
