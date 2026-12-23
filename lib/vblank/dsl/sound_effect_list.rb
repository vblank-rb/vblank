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
    # for. Asked for again while it still sounds, it starts again from its first note. A number
    # the game works out that names no effect plays nothing.
    class SoundEffectList
      include ScoreList

      # Plays a sound effect of the list, and returns the list so calls chain.
      #
      # ```ruby
      # sfx.play :spark, now: true
      # ```
      #
      # * `which` - the effect: a name the list was given, a number counting from 0, or a number
      #   the game works out as it runs.
      # * `now:` - true to start the effect here, its first frame played where it is asked
      #   for, rather than on the next frame. In a game whose sound driver has a timer, the effect
      #   is sent at the moment of the call instead, and the first wake after it takes it up. The
      #   PlayStation's cartridge and the builds for a computer make that; the other cartridges
      #   refuse it.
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
