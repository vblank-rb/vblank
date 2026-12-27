# frozen_string_literal: true

module VBlank
  module Testing
    # A play (Testing::Play) fails at the frame where the screen holds a row with more sprites
    # than its console draws, or more sprites than its sprite table holds, so that a player would
    # see pieces missing: a game that cannot be drawn right there must not pass. The words are
    # `vblank run`'s (IR::Backends::CrowdedRows). A game with `allow_crowded_rows: true` passes, as
    # it does the build's check.
    module PlayCrowding
      # How many rows of one screen a failure names, the fullest first.
      CROWDS_NAMED = 5

      private

      # The failure of +playing+ for the screen it shows after its frame +frame+, or nil where
      # every sprite of it shows whole enough that no pixel is lost.
      def crowded_screen_failure(playing, frame)
        crowds = playing.game.crowded_row_messages
        return if crowds.empty?

        failure = Play::SpritesLeftOut.new(crowded_screen_message(playing, frame, crowds))
        failure.set_backtrace(caller.drop_while { |line| PlayReport.library_line?(line) })
        failure
      end

      def crowded_screen_message(playing, frame, crowds)
        title = Console.described(playing.console).title
        step = playing.steps.last
        more = crowds.size - CROWDS_NAMED
        lines = ["The #{title} cannot draw all the sprites of the screen in step #{playing.steps.size}, " \
                 "#{step.words}, at frame #{frame}.", *crowds.first(CROWDS_NAMED)]
        lines << more_crowds_words(more) if more.positive?
        lines.join("\n")
      end

      def more_crowds_words(count)
        count == 1 ? "1 more row of this screen loses pieces too." : "#{count} more rows of this screen lose pieces too."
      end
    end
  end
end
