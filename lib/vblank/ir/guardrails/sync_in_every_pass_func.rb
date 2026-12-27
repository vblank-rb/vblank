# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a `wait_vblank` in a `func` that the game loop calls on every pass:
        #
        # > `:tick` has a `wait_vblank`, and the game loop calls `:tick` on every pass.
        # > `game_loop` already waits once per pass, so each pass takes two frames.
        #
        # The wait is kept, since a `func` waits where it is called. A game that means to take two
        # frames a pass writes `hold_frame` in place of the wait, which does the same and is not
        # warned about.
        #
        #--
        # Only a call that runs on every pass is told of, one written straight in the loop's body
        # or a scene's, to a func whose wait is written straight in it: under a test, in a `repeat`
        # or through either the wait is a pause the game may mean. The builder finds them
        # (Builder#note_waits_every_pass), since only it knows a `wait_vblank` from a `hold_frame`.
        #++
        class SyncInEveryPassFunc
          NAME = :sync_in_every_pass_func
          PLAIN_NAME = "a wait for the screen in every pass"
          TOPIC = :speed

          # +waits+ is a Builder::WaitEveryPass for each such func.
          def initialize(waits)
            @waits = waits
          end

          def detect(_program)
            @waits.map do |wait|
              Finding.new(check: NAME, severity: :warning, message: message(wait.routine), node: wait.node)
            end
          end

          private def message(routine)
            "`:#{routine}` has a `wait_vblank`, and the game loop calls `:#{routine}` on every pass. " \
              "`game_loop` already waits once per pass, so each pass takes two frames. If you do not " \
              "want that, remove the `wait_vblank`. If you want it, use `hold_frame` in its place."
          end
        end
      end
    end
  end
end
