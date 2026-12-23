# frozen_string_literal: true

module VBlank
  module Audio
    # How many frames of a note's shapes are due on each wake of a sound driver's timer.
    #
    # A vibrato's speed and wait, the list of duties a square note steps through and the count of a
    # swell held under the music volume are all given in frames, or in parts of a second. A player
    # moves them on a frame at a time. Where the sound program wakes once a frame, that is once a
    # wake. A driver's timer can wake more often or less often, so there the player keeps a count:
    # each wake adds the length of a wake, in 65536ths of a frame, and every whole frame in it is
    # one step of the shapes. A rate that does not divide the frame carries its part of a frame to
    # the next wake, so nothing drifts.
    #
    # One count serves the whole player, not one for each voice. A note's first step can then be up
    # to a frame from its time, which is not heard, and each step after it is within a wake: a sound
    # driver that steps its shapes on a tick of its own starts them on that one tick too.
    #
    # The frame is Score::FRAME_RATE's, the one a `song` block's notes are timed by.
    module ShapeClock
      # One frame on the count.
      FRAME = 1 << 16

      # Where the count starts: half a frame, so each step is on the wake nearest its time.
      START = FRAME / 2

      # The rates that are a frame's own pace, where each wake is one step and there is no count. It
      # holds every console's picture: the Advance's and the Color's 59.73 (GBATEK and Pan Docs,
      # "LCD"), the PlayStation's 59.83, the Genesis's 59.92 and the Super Nintendo's 60.1.
      ONE_FRAME_WAKES_A_SECOND = (Rational(119, 2)..Rational(121, 2))

      # What one wake adds to the count at +wakes_a_second+, or nil where a wake is a frame.
      def self.step(wakes_a_second)
        return nil if wakes_a_second.nil? || ONE_FRAME_WAKES_A_SECOND.cover?(wakes_a_second)

        (Rational(Score::FRAME_RATE) / wakes_a_second * FRAME).floor
      end

      # The whole frames the count has passed once +wakes+ wakes have added +step+ to it from
      # its start.
      def self.frames_by_wake(wakes, step) = (START + (wakes * step)) / FRAME

      # The count one wake on from +count+ adding +step+, and the frames that came due in it.
      def self.after_wake(count, step)
        total = count + step
        [total % FRAME, total / FRAME]
      end
    end
  end
end
