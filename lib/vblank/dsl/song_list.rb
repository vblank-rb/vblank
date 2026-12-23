# frozen_string_literal: true

module VBlank
  module DSL
    # A list of songs
    #
    # The game's music, played by name or by number. `songs` hands one back.
    #
    # ```ruby
    # music = songs :music, [title_theme, file_select, forest]
    # music.play 0          # the title theme
    # music.play track      # whichever song a number the game keeps names
    # music.stop
    # ```
    #
    # Playing works the way `play_song` does: it sets which song plays now. Naming the song
    # already playing changes nothing, and naming another starts that one from its first note.
    # A number the game works out that names no song leaves the music as it is, the same as
    # Background#show_map with a number that names no map.
    class SongList
      include ScoreList

      # Plays a song of the list, and returns the list so calls chain.
      #
      # A plain request waits for the end of the pass, so the song is first heard on the next
      # frame. `now: true` starts it at the line that asks, for a game that must match an
      # original whose sounds start at once, or a sound that must not wait for a long pass. It
      # costs time in the pass, and a game with little time to spare can lose frames. See
      # `play_song`.
      #
      # ```ruby
      # music.play :forest
      # music.play level, now: true
      # ```
      #
      # * `which` - the song: a name the list was given, a number counting from 0, or a number the
      #   game works out as it runs.
      # * `now:` - true to start the song at this line, as with `play_song`.
      # * `sent_after_rows:` - the screen row the request is sent at, as with `play_song`.
      def play(which, now: false, sent_after_rows: nil, **renamed_options)
        @builder.play_from_list(@name, entry_number(which), now: now, sent_after_rows: sent_after_rows, **renamed_options)
        self
      end

      # Stops the music, the same as `stop_music`, and returns the list.
      #
      # ```ruby
      # music.stop
      # ```
      def stop
        @builder.stop_music
        self
      end

      private

      def entry_noun = "song"
    end
  end
end
