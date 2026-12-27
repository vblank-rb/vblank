# frozen_string_literal: true

module VBlank
  module Live
    # A recording played again with no window: it stands where a window does for a game built as
    # Ruby, loads the state the recording began from at the first frame boundary, and answers each
    # reading of the buttons from the file. No save file is read or written.
    #
    #   replay = InputReplay.new(InputRecording.read(path))
    #   replay.play(game) { |pixels, left, right| ... }
    #
    # The block is handed every recorded frame's picture (15-bit colours, a row at a time) and both
    # speakers' samples, which the game writes over next frame, so a block that keeps them copies
    # them. It names only the recording and the game, so it can run in a Ractor.
    class InputReplay
      def initialize(recording) = @recording = recording

      # Plays +game+ (a LiveGame not yet played, handed its data pack already where it needs one)
      # to the end of the recording, and gives back how many frames it handed over.
      # InputRecording::Unreadable when the recording was made on another build of the game, or a
      # state in it cannot be read.
      def play(game, &each_frame)
        @game = game
        @each_frame = each_frame
        @at = 0 # the run being answered from
        @taken = 0 # readings taken from it
        @played = 0
        @loading = false # whether the game is reading a state from the file
        game.play(self)
        @played
      rescue IR::ProgramError
        raise unless @loading

        refuse_damaged_state!
      end

      # --- what a LiveGame asks of whoever plays it (LiveGame) ---

      def picture_wanted? = true
      def sound_wanted? = true

      # The state comes from the file, so the slot the request names is not used.
      def take_state_request
        return nil unless @taken.zero? && @recording.runs[@at]&.state

        WindowMenu::StateRequest.new(action: :load, slot: WindowMenu::QUICK_SLOT)
      end

      def state_to_load(_slot)
        @loading = true
        state = @recording.runs[@at].state
        # The two lines that name a state's format and build. Damage there is not another version.
        refuse_damaged_state! unless state.match?(/\Avblank-state \d+\nbuild \S+ \S+\n/)

        state
      end

      def state_loaded(_slot) = @loading = false

      # The game reads the state's first two lines before the rest, and refuses another build here.
      def state_refused(_words)
        raise InputRecording::Unreadable, "This recording was made on another version of the game, so it cannot be played."
      end

      def buttons_after(pixels, left, right = left)
        run = @recording.runs[@at] or return nil

        @each_frame&.call(pixels, left, right)
        @played += 1
        @game.read_clock(run.clock) if run.clock
        @taken += 1
        if @taken == run.count
          @at += 1
          @taken = 0
        end
        @at < @recording.runs.length ? run.masks : nil
      end

      private

      def refuse_damaged_state!
        raise InputRecording::Unreadable, "This recording is damaged: the game's state in it cannot be read."
      end
    end
  end
end
