# frozen_string_literal: true

module VBlank
  module Playthroughs
    # A playthrough whose steps are played as each one is written, for a test that plays a game and
    # asserts between the steps (Testing::Play). The words and their checks are a script's
    # (Playthrough::Script), and the steps are played as a script's are (Playthrough::Playing), so
    # a step does the same in a test as in a script.
    #
    # It plays on the interpreter, from power-on, with a save where it is given one.
    class ImmediatePlaying
      # One step as it was written, and the frames it played, counted from 1. A step that played no
      # frame (a moment) has a +last_frame+ before its +first_frame+. +written_at+ is the backtrace
      # of the line that wrote it, which an error from inside the game does not have.
      Step = Data.define(:words, :first_frame, :last_frame, :written_at)

      # The game as it runs (a LoweredGame), and the steps so far.
      attr_reader :game, :steps

      # The last step that pressed buttons, as [its number from 1, the Step], or nil for none.
      def last_button_step = @last_button_step && [@last_button_step + 1, @steps[@last_button_step]]

      # +cartridge+ is an UnbuiltGame, and +title+ the game's, which the errors of a step name.
      # +save+ is the save memory it powers on with (an IR::SaveImage), or nil for none, and +pace+
      # the frames each pass takes (LoweredGame), or nil for one a pass. +frame_failure+ is called
      # after each frame with the playing and the frame's number, and gives the error the play
      # stops with there, or nil.
      def initialize(title, cartridge, save: nil, pace: nil, frame_failure: nil)
        where = "in this play of #{title.inspect}"
        @cartridge = cartridge
        @script = Playthrough::Script.new(title, where: where)
        started = Playthrough.power_on_and_lead_in(cartridge, save: save, on: "interpreter", pace: pace)
        @game = started.game
        stepper = started.stepper
        stepper = EachFrameStepper.new(stepper) { |frame| stop_at(frame, frame_failure) } if frame_failure
        @playing = Playthrough::Playing.new(title, cartridge, @game, nil, save: save, folder: nil,
                                                                          stepper: stepper, where: where,
                                                                          keeps_picture_of_giving_up: false)
        @steps = []
        @step_running = false
      end

      def press(*buttons) = play_step("press #{buttons.join(', ')}", buttons: true) { @script.press(*buttons) }

      def hold(*buttons, frames:)
        words = "hold #{buttons.join(', ')} for #{frames_in_words(frames)}"
        play_step(words, buttons: true) { @script.hold(*buttons, frames: frames) }
      end

      def wait(frames:) = play_step("wait #{frames_in_words(frames)}") { @script.wait(frames: frames) }

      def wait_until(words, within: Playthrough::Script::LONGEST_WAIT, &condition)
        play_step("wait_until #{words}") { @script.wait_until(words, within: within, &condition) }
      end

      def hold_until(words, *buttons, within: Playthrough::Script::LONGEST_WAIT, &condition)
        play_step("hold_until #{words}, holding #{buttons.join(', ')}", buttons: true) do
          @script.hold_until(words, *buttons, within: within, &condition)
        end
      end

      def steer(words, within: Playthrough::Script::LONGEST_WAIT, &chooser)
        play_step("steer #{words}", buttons: true) { @script.steer(words, within: within, &chooser) }
      end

      def repeat_until(var, is:, within: Playthrough::Until::LONGEST, &presses)
        play_step("repeat_until #{var} is #{is}", buttons: true) do
          @script.repeat_until(var, is: is, within: within, &presses)
        end
      end

      def moment(name) = play_step("moment #{name}") { @script.moment(name) }

      # The name of the console it is played as, such as :gba.
      def console = @cartridge.console

      # The program that is played.
      def program = @cartridge.source_program

      # Its fonts made of its own pictures (UnbuiltGame#picture_fonts).
      def picture_fonts = @cartridge.picture_fonts

      # The fonts it wrote words with (UnbuiltGame#font_names).
      def font_names = @cartridge.font_names

      def sprite_objects = @cartridge.sprite_objects

      # Did the game itself stop with +error+, as it played a frame?
      def game_stopped_by?(error) = @game.stopped_by.equal?(error)

      # The buttons held on each frame played so far, a list a frame.
      def presses
        played.tape.steps.grep(Playthrough::Hold).flat_map { |hold| [hold.buttons] * hold.frames }
      end

      # The records, by name, still to be written into save memory.
      def unwritten_records = @game.unwritten_records

      # How many frames have been played.
      def frames_played = @playing.frames_played

      # What the playing has come to so far (a Playthrough::Played).
      def played = @playing.played

      # The run of the game stopped where it stands.
      def finish = @game.finish

      # A stepper that plays one frame at a time and calls its block after each with the number
      # of frames played, the game's every step being one of them.
      class EachFrameStepper
        def initialize(stepper, &after_frame)
          @stepper = stepper
          @after_frame = after_frame
          @frames = 0
        end

        def step(count = 1, keys: nil)
          count.times do |frame|
            # The keys stay down until others are given, so they are given once: working out
            # which buttons a mask holds costs more than a frame of a small game.
            @stepper.step(1, keys: (keys if frame.zero?))
            @frames += 1
            @after_frame.call(@frames)
          end
          self
        end
      end

      private

      # Raises what +frame_failure+ finds after the frame +frame+. The tape then ends on that frame,
      # though the step that wrote it can hold more.
      def stop_at(frame, frame_failure)
        error = frame_failure.call(self, frame) or return

        @playing.end_tape_at(frame)
        raise error
      end

      def frames_in_words(frames) = frames == 1 ? "1 frame" : "#{frames} frames"

      # The block writes a step on the script, which checks it, and what it wrote is then played. A
      # step that stops part way, with a wait that gave up or an error in the game, is in #steps
      # with the frames it did play.
      def play_step(words, buttons: false)
        if @step_running
          raise ArgumentError, "A step cannot run inside the block of another step, and #{words.inspect} did. " \
                               "The block of a step reads the game. To fix this, write the step after it."
        end
        written = @script.steps.size
        yield
        at = @steps.size
        earlier_button_step = @last_button_step
        @steps << Step.new(words: words, first_frame: frames_played + 1, last_frame: nil, written_at: caller)
        @last_button_step = at if buttons
        @step_running = true
        begin
          @script.steps.drop(written).each { |step| step.play(@playing) }
        rescue StandardError => e
          # The frames of the hold that were never played come off the tape, which then ends on the
          # frame the game stopped in, and stops there again when it is played.
          @playing.end_tape_at(@game.passes + 1) if game_stopped_by?(e)
          raise
        ensure
          @step_running = false
          @steps[at] = @steps[at].with(last_frame: frames_played)
          # A step that played no frame pressed nothing, such as a `steer` done at once.
          @last_button_step = earlier_button_step if frames_played < @steps[at].first_frame
        end
        self
      end
    end
  end
end
