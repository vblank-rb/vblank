# frozen_string_literal: true

module VBlank
  module DSL
    # A list of sound effects
    #
    # The game's sound effects, played by name or by number. `sound_effects` hands one back.
    #
    # ```ruby
    # sfx = sound_effects :sfx, { hit: hit, spark: SPARK }
    # sfx.play :hit
    # sfx.play which        # whichever effect a number the game keeps names
    # ```
    #
    # Each effect plays once, over the song that is playing, from the frame after it is asked
    # for, or from the line that asks with `now: true`. Asked for again while it still sounds,
    # it starts again from its first note. A number the game works out that names no effect
    # plays nothing.
    class SoundEffectList
      include ScoreList

      # Plays a sound effect of the list, and returns the list so calls chain.
      #
      # A plain request waits for the end of the pass (the game's work for one frame), so the
      # effect is first heard on the next frame. That is right for most games.
      #
      # `now: true` does not wait: the effect starts at the line that asks. Write it in a game
      # that must match an original whose sounds start at once, or for a sound that must not
      # wait for a long pass. It costs time in the pass, since the game does the work of
      # starting the effect there, and a game with little time to spare can lose frames.
      #
      # ```ruby
      # sfx.play :spark, now: true
      # ```
      #
      # * `which` - the effect: a name the list was given, a number counting from 0, or a number
      #   the game works out as it runs.
      # * `now:` - true to start the effect at this line. With no `sound_driver` its first frame
      #   plays here. With a driver's timer the effect goes to the driver at the call, and
      #   starts there or on the driver's next wake (`sound_driver`). The DOS build refuses that,
      #   and so does the Advance's cartridge unless the driver wakes once a frame at the
      #   screen's own rate.
      # * `sent_after_rows:` - the screen row the request is sent at, counted from the start of the
      #   vertical blank, in the pass that asks: the sound driver picks it up on its next wake, part way
      #   through the frame (`sound_driver`).
      def play(which, now: false, sent_after_rows: nil, **renamed_options)
        @builder.play_sound_effect(@name, entry_number(which), now: now, sent_after_rows: sent_after_rows, **renamed_options)
        self
      end

      private

      def entry_noun = "sound effect"
    end
  end
end
