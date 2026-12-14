# frozen_string_literal: true

module VBlank
  module Playthroughs
    class Comparison
      # Two cartridges played step by step, not frame by frame: the first plays the tape a frame
      # at a time, as it always does, and the second is played on as far as each step the first
      # takes. A step is what each cartridge counts for itself: a pass of the game loop (Passes),
      # or a frame whose picture changed (StillFrames). The two are compared on the first frame
      # each shows each step, or at each pass's end where that was asked for (Passes, AT THE END OF
      # each pass), so a step that takes more frames on one than on the other is still like with
      # like.
      #
      # The buttons depend on what a step is. A game reads its buttons once a pass, so where the
      # steps are passes the second is held, on each frame it plays, the buttons the first held
      # on the frame that pass began on: the ones the first read. The first's buttons on its
      # other frames of that pass are given to neither (see Passes). A game that reads them on
      # every frame instead (in its frame interrupt, say; `reads_buttons_every_frame: true`) is
      # held, on every frame toward a pass, each button the first held on any of its frames since
      # the pass before: a press is caught by the same pass on both, though two quick presses
      # inside one pass become one. A game whose pass can
      # stand still (its screen off, its buttons not read) gives a block instead of `true`, which is
      # given the first cartridge after each frame and answers whether that frame read the buttons.
      # The game sees only what the last frame that read them held, so the second is given that on a
      # frame that did not read them, and not the presses of the frames between. Compared at the end of
      # each pass, the first's frame the pass ended on is the next pass's first read, so the second
      # is given its buttons from the time it shows the pass, and not on the frames before: only on
      # the frame its own count goes past the pass, which is where its game reads them for the next
      # one, and never on the pass's other frames, even ones its game reads the buttons on. Where
      # the steps are frames whose picture changed, the game reads its buttons on the still frames
      # too (a title screen waits for START on one), so the second is held the first's buttons of
      # every frame since the step before, in order, one a frame: the last of them again if it
      # takes more frames, and the rest never if it takes fewer.
      #
      # A count of steps (Passes, StillFrames) answers `lined_up_on(first, second, part)` (one of
      # these; +part+ is the part of the screen looked at on every frame),
      # `refuse_unreadable_on!(cartridges)` (before a frame is played), `game_loop_count?(side)`
      # (whether that console has to keep the game loop's count) and `setting_name`.
      #
      # +first+ and +second+ are the two cartridges' counts as they play. Each answers
      # `read_after_frame!` (the step it shows after the frame just played, read once a frame),
      # `current_step` (that step again), `step_and_read!(keys)` (one frame played and read),
      # `counted_words` (what a step is, in words) and `refuse_stood_still!(wanted, past:)` (the error
      # for a count that stopped short). +passes+ marks whether a step is a pass, which a drift
      # names.
      class LinedUp
        # How many frames the second cartridge can play with its count standing still, short of
        # the step the first took, before the comparison stops: a minute.
        MOST_FRAMES_STILL = PassStepper::MOST_FRAMES_STILL

        # How many frames the second cartridge has played.
        attr_reader :second_frames

        # +every_frame+ marks that the game reads its buttons on every frame and not once a pass (see
        # the buttons); it matters only where the steps are passes. It is true, or a block that is
        # given the first cartridge after each frame it plays and answers whether that frame read
        # the buttons (see the buttons, a pass that stands still). +at_end+ marks that each step is
        # compared at its end and not on its first frame (Passes, at the end of each pass).
        def initialize(first, second, passes:, every_frame: false, at_end: false)
          @first = first
          @second = second
          @passes = passes
          @every_frame = every_frame ? true : false
          @reads_on = every_frame.respond_to?(:call) ? every_frame : nil
          @at_end = at_end
          @shown = nil
          @second_frames = 0
          @both_shown = 0
          @buttons_since_step = []
          @latched_buttons = nil
          @crossing_buttons = nil
          @catch_up_keys = nil
        end

        # Whether a step is a pass of the game loop.
        def passes? = @passes

        # Whether each step is compared at its end: the readings on its last frame and the picture
        # on the frame after it.
        def at_end? = @at_end

        # After a lead-in, comparing starts on the first cartridge's pass, whichever cartridge is
        # ahead. A lead-in of the same frames on both can leave them passes apart, since one runs
        # late on frames the other does not, and starting at the later of the two would silently
        # leave out the passes in between on the one behind.
        #
        # The first's count is read as its lead-in left it. That pass is under way, and the frame it
        # began on is behind it, so it is not compared on its first frame: comparing starts at the
        # pass after it. Compared at their ends, that pass is compared too, since its end is still
        # ahead. The second is then played on to it as to any pass, from where its own lead-in left
        # it, or from power-on where it had none (+second_led_in+ false).
        #
        # A second whose lead-in left it past the first's pass has played the passes the comparison
        # starts on, and they cannot be played again: SecondAheadAfterLeadIns. Where the count wraps,
        # which of the two is ahead is the nearer way round (Passes::Count#count_in_lap_of!). A
        # second from power-on is read only once it has played a frame, and is refused the same way
        # if that first frame already shows a pass past the first's (see play_second_to_step!).
        # Its count is never put in the first's lap: it is behind, and plays on until its count
        # first shows the first's pass, modulo the wrap.
        #
        # The presses while the second catches up continue the first's lead-in, frame by frame,
        # where the second's lead-in is the first's cut short: where it held, on every frame it
        # played, what the first's held on that frame (+first_lead_in_keys+ and +second_lead_in_keys+,
        # one key mask a frame, empty for none). Then on the frame the second plays that is its Nth
        # since power-on, it is held what the first's lead-in held on its Nth, and a press after the
        # cut still reaches it. A second from power-on has played nothing, so it is held the first's
        # lead-in from its first frame: the one road to where comparing starts that is known. A
        # second whose lead-in took a road of its own (a press on another frame) is held none of
        # the first's, since that would press again what it pressed already. Once it has played as
        # many frames as the first's lead-in, or reached the first step compared, it is held the
        # buttons of the pass as ever (the buttons). A press on a frame of the first's lead-in after
        # the second has caught up comes too late for the second, which is already comparing.
        def start_after_lead_ins!(second_led_in:, first_lead_in_keys:, second_lead_in_keys:)
          start_on_first_pass!(second_led_in: second_led_in, first_lead_in_keys: first_lead_in_keys,
                               second_lead_in_keys: second_lead_in_keys, left_by: :lead_in)
        end

        # The same, for two cartridges that were each played to one frame of the tape without being
        # looked at (`starting_after:`), from a snapshot or from power-on. Neither has a lead-in, and
        # each has played the tape's presses frame by frame, so the second is on the pass those
        # presses took it to, behind the first's or ahead of it. Behind, it is played on to the first's
        # pass as after a lead-in. Ahead, the passes it is past cannot be played again, and it is refused.
        def start_after_frame!(frames)
          start_on_first_pass!(second_led_in: true, first_lead_in_keys: [], second_lead_in_keys: [], left_by: :start)
          @second_frames = frames
        end

        private def start_on_first_pass!(second_led_in:, first_lead_in_keys:, second_lead_in_keys:, left_by:)
          return unless @passes

          @left_by = left_by

          cut_short = first_lead_in_keys.take(second_lead_in_keys.size) == second_lead_in_keys
          @catch_up_keys = cut_short ? first_lead_in_keys.drop(second_lead_in_keys.size) : []
          @start_pass = @first.read_after_frame!
          @start_pass_as_read = @first.count_as_read
          @second_from_power_on = !second_led_in
          if second_led_in
            @second.read_after_frame!
            second_pass = @second.count_in_lap_of!(@start_pass)
            refuse_second_ahead!(second_pass, second_left_words) if second_pass > @start_pass
          end
          @shown = @at_end ? @start_pass - 1 : @start_pass
        end

        # The step to compare now, read off the first cartridge after the frame it has just played
        # holding +keys+, or nil for none: the step it began on this frame, or, compared at the end
        # of each step, the step this frame went past. A step compared already is never compared
        # again.
        def read_step_compared_on_first!(keys)
          @buttons_since_step = [] if @passes && !@every_frame
          before = @first.current_step
          after = @first.read_after_frame!
          add_buttons_of_frame(keys, ended: @at_end && !step_ended(before, after).nil?)
          step = @at_end ? step_ended(before, after) : after
          return nil if step.nil? || (@shown && step <= @shown)

          @shown = step
        end

        # Keep +keys+, what the first held on the frame it just played, for the second. Where a block
        # says which frames read the buttons, the game only ever sees what the last frame that read
        # them held: a frame that did not read them is given the buttons of the one before. Compared
        # at the end of each step, the frame the step ended on is kept apart, since the game's read on it
        # is the next step's first read: the second is given it once it shows the step.
        private def add_buttons_of_frame(keys, ended:)
          return @buttons_since_step << keys unless @reads_on

          @latched_buttons = keys if @first.reads_buttons_on_last_frame?(@reads_on)
          if ended
            @crossing_buttons = @latched_buttons
          else
            @buttons_since_step << @latched_buttons
          end
        end

        # The step a count that went from +before+ to +after+ on one frame went past, or nil where it
        # did not move on (or had shown nothing before).
        private def step_ended(before, after) = before && after > before ? before : nil

        # Play the second cartridge on, held the buttons the first was (see the buttons; the first
        # time after lead-ins, the first's lead-in's while it catches up: start_after_lead_ins!), until
        # its count shows +step+ or a later one, and answer whether it shows that very step,
        # which is then compared. It plays at least one frame the first time, since nothing is
        # shown before a frame is played. Compared at the end of each step, it plays on until its
        # count goes past +step+, and the step is compared when the frame before that showed it.
        # The block, if given, is called after each frame the second plays.
        def play_second_to_step!(step)
          buttons = @buttons_since_step
          @buttons_since_step = []
          # A game that reads every frame is held, on each frame toward the pass, every button the
          # first held on any frame since its pass before, so a press on one of those frames is caught
          # by the same pass on both.
          buttons = [buttons.compact.reduce(0, :|)] if @every_frame && @passes
          still = 0
          shown_before_last_frame = nil
          catch_up_keys = @catch_up_keys || []
          @catch_up_keys = nil
          crossing = @crossing_buttons
          @crossing_buttons = nil
          until second_reached?(step)
            before = @second.current_step
            keys = catch_up_keys.shift
            catching_up = !keys.nil?
            keys ||= buttons.size > 1 ? buttons.shift : buttons.first
            if crossing && !catching_up && @reads_on && @at_end && @second.current_step == step
              @second.step_giving_press_on_pass_end!(keys, crossing, step)
            else
              @second.step_and_read!(keys)
            end
            @second_frames += 1
            yield if block_given?
            refuse_second_past_from_power_on!(step) if before.nil?
            still = @second.current_step == before ? still + 1 : 0
            @second.refuse_stood_still!(step, past: @at_end) if still >= MOST_FRAMES_STILL
            shown_before_last_frame = before
          end
          shown = @at_end ? shown_before_last_frame == step : @second.current_step == step
          shown.tap { @both_shown += 1 if shown }
        end

        # The playing has ended. A comparison in which the second never showed a step the first
        # did compared nothing, and would pass whatever the two did: two counts that do not
        # count the same steps, most likely.
        def refuse_nothing_compared!
          return if @both_shown.positive? || @shown.nil?

          counted = @first.counted_words
          raise PassNotReached, "The second cartridge showed none of the #{counted} the first cartridge showed, so " \
                                "nothing was compared. The first cartridge's last was #{@shown}, and the second cartridge's " \
                                "count was #{@second.current_step}. Make the two counts count the same #{counted}, from " \
                                "the same number."
        end

        private

        # A second from power-on whose first frame shows a pass past +step+, the first step compared,
        # would go past the steps before it without showing them: a counter that starts high.
        def refuse_second_past_from_power_on!(step)
          return unless @second_from_power_on && @second.current_step > step

          refuse_second_ahead!(@second.current_step, "the first frame of the second cartridge from power-on shows its count")
        end

        # The second is on +second_pass+, past the pass the first's lead-in left it on, where
        # comparing starts. Both are counted in one lap. +where+ says how the second got there.
        def refuse_second_ahead!(second_pass, where)
          ahead = second_pass - @start_pass
          raise SecondAheadAfterLeadIns, "#{first_left_message} pass #{@start_pass_as_read}, and " \
                                         "#{where} at pass #{@second.count_as_read}. The second cartridge is #{ahead} " \
                                         "#{ahead == 1 ? 'pass' : 'passes'} ahead. The comparison starts on the pass of the first cartridge, so the " \
                                         "passes before it on the second cartridge cannot be compared. #{second_ahead_fix_message}"
        end

        private def first_left_message
          @left_by == :start ? "The start of the comparison put the first cartridge at" : "The lead-in of the first cartridge left its count of passes at"
        end

        private def second_left_words
          @left_by == :start ? "the start put the second cartridge" : "the lead-in of the second cartridge left its count"
        end

        private def second_ahead_fix_message
          if @left_by == :start
            "Give the cartridge that is ahead as the first, so the other plays on to its pass. Or start the comparison " \
              "earlier in the tape. If the count of the second cartridge starts past that pass, count from the same number on both."
          else
            "Make the lead-in of the second cartridge shorter, or give it no lead-in, like `lead_ins: [lead_in, nil]`. " \
              "Then the second cartridge plays on to the pass of the first cartridge. If the count of the second cartridge " \
              "starts past that pass, count from the same number on both."
          end
        end

        # Whether the second cartridge's count has reached +step+: shows it, or a later one; or,
        # compared at the end of each step, shows a later one.
        def second_reached?(step)
          current = @second.current_step or return false

          @at_end ? current > step : current >= step
        end
      end
      private_constant :LinedUp
    end
  end
end
