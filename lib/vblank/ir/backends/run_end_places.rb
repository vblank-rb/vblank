# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # The recordings a program holds as its run ends, for a checked run of one whose songs play
      # on once it is over (IR::Tunes.plays_past_end?). It is read twice: as the program is found
      # halted, and once its end is shown.
      module RunEndPlaces
        # What one place for a recording holds: the recording's number (nought for none), its
        # level, its loudness and whose it is (nought for the game's own code; nil where not
        # read).
        PlaceState = Data.define(:recording, :level, :loudness, :owner) do
          def initialize(recording:, owner:, level: nil, loudness: nil) = super
        end

        private

        # Each place as the run ends: as it was found halted (+halted+, nil in a program that
        # does not play on), but for a recording the game's own code asked for in its last pass,
        # which is in +now+. By now a song asked for in that pass has begun too, and in the
        # interpreter, whose run is over where the program is, it has not.
        def merge_run_end_places(now, halted)
          return now unless halted

          now.zip(halted).map do |place, at_halt|
            asked = place.owner.zero? && !place.recording.zero? &&
                    (place.recording != at_halt.recording || !at_halt.owner.zero?)
            asked ? place : at_halt
          end
        end
      end
    end
  end
end
