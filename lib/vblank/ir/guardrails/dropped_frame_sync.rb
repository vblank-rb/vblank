# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a `wait_vblank` written straight in a `game_loop` or a scene, where
        # the loop already waits once a frame:
        #
        # > This game has a `wait_vblank` straight in its `game_loop` or a scene. `game_loop`
        # > already waits once per frame, so this wait does nothing. To make the pass take one
        # > more frame, use `hold_frame`. To place every wait yourself, build with
        # > `frame_sync: :manual`.
        #
        # Nothing is broken: the extra wait is left out, so the game does not run at half
        # speed. Remove the `wait_vblank`, or build with `frame_sync: :manual` and write every
        # wait yourself. The warning is given once, however many such waits the game has.
        #
        # A wait that a timer's `on_tick` reaches is left out too, with a warning of its own.
        #
        #--
        # A `wait_vblank` written where the game loop already waits once a pass.
        #
        # Under `frame_sync: :auto` the framework opens every `game_loop` pass with the
        # frame boundary, so a wait written straight in the body or a scene records nothing —
        # Builder#wait_vblank counts it rather than emitting it. Two waits in a pass
        # would run the game at half speed.
        #
        # A warning, not an error: the game plays exactly the same, so nothing is
        # broken. This only says where the wait went.
        #
        # Like OrphanedCondition, it reports from data rather than from the tree: a
        # counted wait leaves no node behind, so there is nothing in the program to
        # find. It ignores the program and runs as an ordinary check in the Validator's
        # list, which keeps every message the developer reads on the one Report#print_findings
        # path.
        #++
        class DroppedFrameSync
          NAME = :dropped_frame_sync
          PLAIN_NAME = "a dropped wait for the screen"
          TOPIC = :speed

          MESSAGE =
            "This game has a `wait_vblank` straight in its `game_loop` or a scene. " \
            "`game_loop` already waits once per frame, so this wait does nothing. To make " \
            "the pass take one more frame, use `hold_frame`. For a wait before the " \
            "`game_loop` starts, write `wait_vblank` in the game block and not in a scene. " \
            "To place every wait yourself, build with `frame_sync: :manual`."

          HANDLER_MESSAGE =
            "A timer's `on_tick` has a `wait_vblank`, or calls a func that has one. That wait " \
            "is left out, for every caller of the func, so it does nothing. If the game loop " \
            "needs the pause, write `hold_frame` in the loop."

          # @param dropped [Integer] how many waits the game loop already covered
          # @param in_handlers [Integer] how many a timer's handler reaches
          def initialize(dropped, in_handlers = 0)
            @messages = []
            @messages << MESSAGE if dropped.positive?
            @messages << HANDLER_MESSAGE if in_handlers.positive?
          end

          # One warning however many waits there were — what a developer needs to know
          # is the rule, not each line. So this blames the program rather than any one
          # wait, which is also all it can do: a counted wait leaves no node behind.
          def detect(_program)
            @messages.map { |message| Finding.new(check: NAME, severity: :warning, message:, node: :program) }
          end
        end
      end
    end
  end
end
