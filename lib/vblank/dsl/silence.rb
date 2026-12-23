# frozen_string_literal: true

module VBlank
  module DSL
    # The sounds of a silent build
    #
    # What `sample`, `instrument`, `adlib_song` and `adlib_effect` hand back in a silent build
    # (Builder::SilentSound): the handle the game would have had, which takes every call a game
    # makes on it and does nothing. It lets game code that plays what it declared build unchanged,
    # with no sound anywhere in the program. The song and effect lists are the real ones (SongList,
    # SoundEffectList), which play nothing there, so they answer `count` and `number_of` as they do
    # with sound.
    class Silence
      # The name the game gave what this stands in for.
      attr_reader :name

      def initialize(name) = @name = name

      # Plays nothing. Takes whatever the real handle's `play` takes.
      def play(*_what, **_how) = self

      # Stops nothing.
      def stop = self
    end
  end
end
