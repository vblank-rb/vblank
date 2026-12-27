# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # A console's own cartridge played in the emulator, and then the same buttons, pass for pass,
      # played on the interpreter — stopping at the first pass the two disagree on, about any variable,
      # any list or pool, or any pixel. Every checked run makes the same comparison and says it in the
      # same words (RunComparison).
      #
      # A console's checked run is a kind of its headless run with this check included, so it takes
      # the interpreter's calls and answers every question the headless run answers, and a test written
      # against Reference.new can be handed one of these instead and play its game on the console with
      # nothing else changed:
      #
      #   run = VBlank::IR::Backends::Genesis::CheckedRun.new
      #   run.input_each_frame { |frame| frame < 30 ? [:right] : [] }.run(game.program, frames: 60)
      #   run[:x]
      #
      # The interpreter plays the program on the screen of the console it was built for, and the two
      # pictures are compared over that console's screen. What a console adds to the comparison is its
      # checked run's to give: #further_difference for its sound unit and save memory, #prepare_interpreter
      # for what the interpreter is told before it plays, #sounding_levels, #motor_of and #picture_check
      # for what a moment holds, and #moments_difference for what it says of them.
      module CartridgeCheck
        Moment = RunComparison::Moment

        # The cartridge and the interpreter disagreed. The message says the pass and everything that
        # differs there.
        Disagreement = RunComparison::Disagreement

        # What the class of a checked run answers: the comparisons, and what a difference calls the
        # cartridge's side.
        module Comparisons
          include RunComparison

          def lowered_side = "cartridge"
        end

        def self.included(run) = run.extend(Comparisons)

        def initialize(save: SaveImage.new)
          super
          @played = {}
        end

        def run(program, max_steps: nil, frames: nil)
          build_before_playing(program)
          frames ||= max_steps ? frames_within(program, max_steps) : Reference::DEFAULT_FRAMES
          refuse_endless_game_without_frames!(program)
          before = @save.dup # the interpreter starts from the save memory the cartridge started from
          @uncompared = self.class.uncompared_variables(program)
          super(program, frames: frames)
          @uncompared |= unkept_variables
          width, height = screen.then { |picture| [picture.width, picture.height] }
          interpreted = first_moment_of_each_frame(play_on_interpreter(program, frames, width, height, before))
          late = late_moments_difference
          raise Disagreement, "the #{kit.title} lowering and the interpreter disagree at #{late}" if late

          refuse_passes_missed!(interpreted)
          difference = moments_difference(interpreted)
          difference ||= further_difference(program, before)
          raise Disagreement, "the #{kit.title} lowering and the interpreter disagree at #{difference}" if difference

          self
        end

        private

        # A moment read only after the next pass was shown
        # (CartridgeHeadlessRun#record_moment_read_late) is reported first, since the passes the run
        # missed meanwhile follow from it: nil where none was. A console that knows why its sounds
        # came late reports it in its own words.
        def late_moments_difference
          return if moments_read_late.empty?

          "pass #{moments_read_late.first}, whose sounds the cartridge counted only after the next pass was shown" \
            "#{" (and #{moments_read_late.size - 1} more)" if moments_read_late.size > 1}"
        end

        # A pass the cartridge ended without being found waiting has no moment to compare
        # (CartridgeHeadlessRun#passes_missed). Where the interpreter has a moment of that frame, that is a
        # fault of the checked run's cartridge, which is built to wait at every pass
        # (CartridgeHeadlessRun#cartridge_builder), so it fails the run, naming the pass.
        #
        # Where the interpreter has none either, the pass ended inside a frame boundary: a tick handler
        # that waits ends the boundary's pass with its own wait, before the game is found waiting there,
        # and the interpreter's boundary reports no moment for that frame (Reference#advance_frame runs the
        # timers before each_vblank, and the handler's wait is a boundary of its own). Both skip it alike.
        def refuse_passes_missed!(interpreted)
          reported = interpreted.to_set(&:frame)
          missed = passes_missed.find { |pass| reported.include?(pass) } or return

          raise Disagreement, "the #{kit.title} cartridge went on from pass #{missed} without waiting for the " \
                              "screen, so the checked run never read that pass to compare it"
        end

        # The interpreter's first moment of each frame. A tick handler that waits reports one frame twice: the
        # handler's last wait reports it as that wait ends, and the boundary that ran the handler reports the
        # same frame again as it ends (Reference#advance_frame calls each_vblank after the timers, by the frame
        # the handler's wait reached). The cartridge reads a pass once, as the game is first found waiting at
        # its end, which is the handler's wait: the first of the two.
        def first_moment_of_each_frame(moments) = moments.uniq(&:frame)

        # Each frame's buttons as they are sent, kept to play the same ones on the interpreter.
        def buttons_sent(frame) = (@played[frame] = super)

        # The cartridge is built before the interpreter plays a frame, so that what the build does not
        # make yet (NotMadeYet) is raised before a game it could never be held to is played. Any other
        # refusal is left for the cartridge's own run to make, after the interpreter has had its say:
        # a program the interpreter calls wrong is wrong in the interpreter's words.
        def build_before_playing(program)
          build(program)
        rescue NotMadeYet
          raise
        rescue StandardError
          nil
        end

        # The first moment the two sides differ at, in words, or nil.
        def moments_difference(interpreted) = self.class.first_difference(interpreted, moments, uncompared: @uncompared)

        # What else the console's cartridge is held to the interpreter on, past the moments: the first
        # difference in words, or nil. +before+ is the save memory the run started from, and the
        # interpreter's log of sounds is @interpreter_sounds.
        def further_difference(_program, _before) = nil

        # The variables the build keeps nowhere to be read back, left out of the comparison: none,
        # unless a console's checked run knows of some. Read once the cartridge has been built.
        def unkept_variables = []

        # What the interpreter is told before it plays, past what every console tells it: the frames the
        # cartridge spent setting up, which move only the count of frames since power-on
        # (CartridgeHeadlessRun#setting_up_counted).
        def prepare_interpreter(interpreter) = interpreter.frames_setting_up(setting_up_counted)

        # A game that never waits for the screen has no frames to count, so it is played on the
        # interpreter first, with the buttons held from power-on, to find whether it comes to an
        # end by itself: the cartridge keeps no count of its steps.
        def refuse_endless_game_without_frames!(program)
          return if program.walk.any? { |node| node.kind == :wait_vblank }
          return unless Reference.new(save: @save.dup).hold(*@held).run(program).stopped_at_budget?

          raise RunComparison::AsksTheInterpreter, "its step budget to stop a game that never waits for the screen"
        end

        # A step budget is played as the frames it covers: the interpreter plays the game first with the
        # test's buttons and stops at the frame boundary after the budget runs out, and the cartridge
        # then plays that many frames.
        def frames_within(program, max_steps)
          lead = Reference.new(save: @save.dup).hold(*@held).input_each_frame { |frame| scripted_buttons(frame) }
                          .run(program, max_steps: max_steps)
          return lead.frame unless lead.frame.zero? && lead.stopped_at_budget?

          raise RunComparison::AsksTheInterpreter, "its step budget to stop a game before it first waits for the screen"
        end

        # The interpreter is told how many frames each pass took on the cartridge, so whatever keeps
        # real time moves on by the same frames on both. It plays on +save+, which it leaves as the
        # save memory it ended with.
        def play_on_interpreter(program, frames, width, height, save)
          interpreter = Reference.new(save: save).hold(*@held)
          interpreted = []
          interpreter.frames_each_pass { |pass| frames_took(pass) }
          prepare_interpreter(interpreter)
          interpreter.input_each_frame(&interpreter_buttons(frames))
                     .each_vblank { |frame| interpreted << moment_of(interpreter, frame, width, height) }
                     .run(program, frames: frames)
          @interpreter_sounds = interpreter.audio.dup
          @interpreter_own_sounds_at_end = interpreter.own_sounds_at_run_end
          @interpreter_timed_sounds = interpreter.timed_audio
          @interpreter_timeline = interpreter.sound_timeline
          @interpreter_wake_moments = interpreter.sound_wake_moments.dup
          @interpreter_frame = @interpreter_timeline&.blank(1)
          @interpreter_places = interpreter.sound_places.dup
          interpreted << moment_of(interpreter, :end, width, height)
          after_interpreter_run(interpreter)
          interpreted
        end

        # What a console asks the interpreter once its run is over and everything compared has
        # been read from it: the last thing done with it, so it can be moved on (UnendedPassCheck).
        def after_interpreter_run(_interpreter) = nil

        # The buttons the interpreter is given for each frame: the ones sent to the cartridge for
        # that frame, or, on a run told them by pass, the next pass's through every frame of a pass.
        def interpreter_buttons(frames)
          return ->(frame) { @played.fetch(frame, []) } unless @pass_presses

          script = (1..frames).flat_map { |pass| [buttons_of_pass(pass + 1)] * frames_took(pass) }
          ->(frame) { script.fetch(frame - 1, []) }
        end

        def moment_of(interpreter, frame, width, height)
          Moment.new(frame: frame, variables: interpreter.vars.dup, picture: picture_check(interpreter.screen, width, height),
                     sounds: interpreter.audio.size, sprites: interpreter.sprites_by_depth,
                     collections: interpreter.game_state.except(:vars), sounding: sounding_levels(interpreter),
                     motor: motor_of(interpreter))
        end

        # The recordings sounding at a moment: none for a console whose build makes no sound.
        def sounding_levels(_run) = []

        # Whether the cartridge's motor runs at a moment: off on a console without one.
        def motor_of(_run) = false

        # The interpreter's picture over the cartridge's screen, as the cartridge's Moments hold it.
        def picture_check(screen, width, height) = RunComparison.picture_check(RunComparison.pixels_over(screen, width, height))
      end
    end
  end
end
