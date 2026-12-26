# frozen_string_literal: true

require_relative "cartridge_run"
require_relative "lowering"

module VBlank
  module Testing
    # A play run on one console's own build, as `rake test:consoles` runs a game's tests.
    #
    # The block plays on the model built as that console, so what it asserts is what that console
    # is given. The same presses then play the console's cartridge in its emulator, each pass given
    # its own, compared with the model on every pass (the console's checked run, CartridgeRun). A
    # difference, or a cartridge that stops, fails the test, naming the pass and the step.
    #
    # ### A pass that takes more than a frame
    #
    # On a slower console a pass can take several frames, and a game can count them. The model has
    # no clock, so where a game does something that depends on it, the model is told what the
    # cartridge took and the block runs again. A step's frame is a pass either way. When the two
    # still differ after MOST_TRIES, the test fails.
    #
    # ### What is not checked
    #
    # A test that cannot be checked on the console is skipped as NotCheckedOnConsole, and never
    # passes there: on the Advance, which has no checked run; for a game that does not name the
    # console; for a press on a controller the console does not have; and where the cartridge's
    # run cannot answer for the game.
    module ConsolePlay
      MOST_TRIES = 4

      # How many of this test's plays were checked on a console's cartridge and agreed.
      def console_plays_checked = @console_plays_checked || 0

      # The approved pictures this test did not compare on the console it is checked on.
      def console_pictures_not_compared = @console_pictures_not_compared || []

      # How many of this test's plays with no steps had no picture compared.
      def console_plays_without_picture = @console_plays_without_picture || 0

      # Every console a game this test played names.
      def console_games_consoles = @console_games_consoles || []

      private

      def note_game_consoles(game) = @console_games_consoles = console_games_consoles | game.consoles

      # The console every `play` of this process is checked on, or nil for the model alone.
      def console_asked
        name = ENV.fetch(Lowering::CHECKED_CONSOLE_SETTING, "")
        name.to_sym unless name.empty?
      end

      # The class that plays a game's cartridge for +console+.
      def cartridge_player(console) = CartridgeCheckedPlayer.for(console)

      def refuse_uncheckable_console!(console, game)
        title = Console.described(console).title
        unless Console.for(console).is_a?(Console::CheckedKit)
          not_checked_on!(console, "it has no checked run yet. `rake test` plays this test on the model.")
        end
        return if game.consoles.include?(console)

        not_checked_on!(console, "the game does not name it. To check it on the #{title}, add :#{console} " \
                                 "to the game's `consoles:`.")
      end

      def not_checked_on!(console, why)
        raise NotCheckedOnConsole, "Not checked on the #{Console.described(console).title}: #{why}"
      end

      # The play of +read+ checked on +console+: the block run on the model, then its presses on
      # the cartridge, each pass given its own. Gives the playing and the save the cartridge ended
      # with.
      #
      # The block runs once, unless the game does something that depends on how long a pass takes
      # and a pass takes longer on the console. The model is then told what the cartridge took, and
      # the block runs again.
      def play_on_console(console, game, read, image, given, report)
        cartridge = CartridgeRun.new(cartridge_player(console), read.source_program,
                                     cartridge_saves_by_save.fetch(given, image))
        cartridge.build or fail_unbuilt_console!(console, cartridge)
        pace = CartridgeRun::PassPace.kept_up
        told = playing = outcome = failure = nil
        MOST_TRIES.times do
          told = pace
          failure = nil
          begin
            playing = play_on_model(game, read, image, given, report, pace: told) { yield }
          rescue Minitest::Skip
            raise
          rescue Minitest::Assertion, StandardError => e
            failure = e
            playing = @model_playing or raise
          end
          presses = playing.presses

          if failure
            # A block can fail only because the model was not yet told the console's frames, so
            # its failure stands once the model was told enough, or the cartridge cannot say.
            outcome = outcome_after_failure(console, cartridge, presses) or raise failure
          else
            refuse_unplugged_controller!(console, presses)
            outcome = cartridge.play(presses)
          end

          wrong = wrong_play_words(console, outcome, playing)
          if wrong
            # A difference is from the model at the cartridge's own pace, so it stands whatever the
            # block did, and a failure the test expects does not hide it.
            wrong = "#{wrong}\nThe test failed too: #{failure.message.lines.first.chomp}" if failure
            fail_console_play!(console, wrong, outcome, playing, game, report)
          end
          not_checked_on!(console, "the cartridge's run cannot answer. #{outcome.cannot_answer}") if outcome.cannot_answer

          unless stopped_alike?(outcome, playing)
            pace = outcome.pace
            next unless model_told_enough?(told, outcome, presses.size)

            wrong = stop_difference_words(console, outcome, playing) ||
                    end_difference_words(console, outcome, playing, read, failed: !failure.nil?)
            fail_console_play!(console, wrong, outcome, playing, game, report) if wrong
          end

          compare_first_picture(console, cartridge, playing, game, report) if presses.empty? && !outcome.stopped

          # Checked here, so that a play a test expects to fail counts too.
          @console_plays_checked = console_plays_checked + 1
          raise failure if failure

          return [playing, outcome.save]
        end
        words = unsettled_words(console, told, outcome.pace)
        words = "#{words}\nThe test failed too, on the last try: #{failure.message.lines.first.chomp}" if failure
        fail_console_play!(console, words, outcome, playing, game, report)
      end

      # A play with no steps ends before its console shows a picture, so one more pass with no
      # buttons is played on both sides and compared. A game that cannot play that pass has its
      # picture counted as not compared. The block's model and save are left as the play ended.
      def compare_first_picture(console, cartridge, playing, game, report)
        outcome = cartridge.play([[]])
        if outcome.stopped || outcome.cannot_answer
          @console_plays_without_picture = console_plays_without_picture + 1
          return
        end

        wrong = wrong_play_words(console, outcome, playing) or return
        wrong = "#{wrong}\nThe play has no steps, so this is from one more pass with no buttons."
        fail_console_play!(console, wrong, outcome, playing, game, report)
      end

      # What the cartridge did with the presses of a block that failed, or nil where it cannot
      # tell: a press its console cannot take, or a run that cannot answer for the game.
      def outcome_after_failure(console, cartridge, presses)
        return unless every_controller_plugged_in?(console, presses)

        outcome = cartridge.play(presses)
        outcome unless outcome.cannot_answer
      rescue StandardError
        nil # the block's own failure says more than a second one met after it
      end

      # Whether what the block read is what the console's game holds: the model was told the frames
      # each pass took, or it was told one a pass and how long a pass takes changes nothing here.
      def model_told_enough?(told, outcome, passes)
        told = told.up_to(passes)
        return true if told == outcome.pace.up_to(passes)

        told == CartridgeRun::PassPace.kept_up.up_to(passes) && !outcome.timing_changes_play
      end

      # Did the game stop on the model and on the cartridge in the same pass, for the same reason?
      # The reason is the sentence both give. A cartridge that stopped for a fault only its console
      # has (IR::Backends::RunComparison::CartridgeStopped) gives one of its own, so never matches.
      def stopped_alike?(outcome, playing)
        model = model_stop(playing)
        !model.nil? && model.message == outcome.stopped && outcome.pass == model_stop_pass(playing)
      end

      # The error the game stopped with on the model, or nil.
      def model_stop(playing)
        error = playing.game.stopped_by
        error if error.is_a?(IR::ProgramError)
      end

      # The pass the model stopped in. The first pass takes no presses, and each frame of a play is
      # one pass after it.
      def model_stop_pass(playing) = playing.game.passes + 2

      # How the cartridge failed to play the play, or nil where it did not. A pass that got other
      # buttons than it was given comes first, since what differs after it follows from that.
      def wrong_play_words(console, outcome, playing)
        return other_buttons_words(console, outcome, playing) if outcome.other_buttons

        difference_words(console, outcome.difference, playing, outcome.pass) if outcome.difference
      end

      def other_buttons_words(console, outcome, playing)
        pass, told, held = outcome.other_buttons
        "The check did not give the #{Console.described(console).title} the buttons of pass #{pass}, " \
          "#{differing_step_words(playing, pass)}, so this play is not checked.\n" \
          "The play gives that pass #{buttons_words(told)}, and the cartridge held #{buttons_words(held)}.\n" \
          "This is a fault of the check, not of your game. To fix this, report it to VBlank with this test."
      end

      def buttons_words(buttons) = buttons.empty? ? "no buttons" : buttons.join(" and ")

      # How the two stopped differently, or nil where neither stopped.
      def stop_difference_words(console, outcome, playing)
        title = Console.described(console).title
        model = model_stop(playing)
        if outcome.stopped && model
          "The #{title} cartridge of this game stopped, and not as the model did.\n" \
            "#{stopped_pass_words('The cartridge', outcome.pass, outcome.stopped, playing)}\n" \
            "#{stopped_pass_words('The model', model_stop_pass(playing), model.message, playing)}"
        elsif outcome.stopped
          "The #{title} cartridge of this game stopped, and the model did not.\n" \
            "#{stopped_pass_words('It', outcome.pass, outcome.stopped, playing)}"
        elsif model
          "The model stopped, and the #{title} cartridge of this game did not.\n" \
            "#{stopped_pass_words('The model', model_stop_pass(playing), model.message, playing)}"
        end
      end

      def stopped_pass_words(who, pass, reason, playing)
        "#{who} stopped in pass #{pass}, #{differing_step_words(playing, pass)}.\n#{reason}"
      end

      # How the end of the cartridge's run differs from the end of the model's, or nil. A play whose
      # block failed stopped part way, so only its save memory is compared.
      def end_difference_words(console, outcome, playing, read, failed:)
        difference = (state_difference_after(console, playing, read, outcome) unless failed) ||
                     save_difference_after(playing, read, outcome)
        difference_words(console, difference, playing, nil) if difference
      end

      # How the game the cartridge ended with differs from the one the block ended with, or nil.
      def state_difference_after(console, playing, read, outcome)
        return unless outcome.state

        uncompared = IR::Backends::RunComparison.uncompared_variables(read.source_program)
        difference = cartridge_player(console).game_state_difference(playing.game.game_state, outcome.state,
                                                                     uncompared: uncompared)
        "how the play ended: #{difference}" if difference
      end

      # A person approves a picture for one console at a time (PlayPictures), so on a console with
      # none the screen is checked against the model alone, and the run says which.
      def note_picture_not_compared(name)
        @console_pictures_not_compared = console_pictures_not_compared | [name]
        pass
      end

      # The presses of a controller the console does not have never reach its cartridge.
      def refuse_unplugged_controller!(console, presses)
        return if every_controller_plugged_in?(console, presses)

        controllers = Console.described(console).controllers
        not_checked_on!(console, "the play presses a button of another player, and the console has " \
                                 "#{controllers} #{controllers == 1 ? 'controller' : 'controllers'}.")
      end

      def every_controller_plugged_in?(console, presses)
        controllers = Console.described(console).controllers
        presses.all? { |held| IR::Buttons.within_controllers(held, controllers) == held }
      end

      def fail_unbuilt_console!(console, cartridge)
        title = Console.described(console).title
        flunk("The game names the #{title}, and its cartridge cannot be built. #{cartridge.unbuilt_reason}")
      end

      # A console's checked run compares save memory where its build keeps one that the run reads
      # back. It is compared here too, so no console passes with it unread.
      def save_difference_after(playing, read, outcome)
        return unless outcome.save && IR::SaveLayout.named_by?(read.source_program)

        player = cartridge_player(read.console)
        player.save_difference(playing.played.save, outcome.save)
      end

      def difference_words(console, difference, playing, pass)
        title = Console.described(console).title
        where = pass ? "The first pass that differs is pass #{pass}, #{differing_step_words(playing, pass)}.\n" : ""
        "The #{title} does not play this game as the model does.\n#{where}" \
          "What differs (the cartridge is the #{title}, and Reference is the model that the test read):\n#{difference}"
      end

      def differing_step_words(playing, pass)
        step = step_of_pass(playing, pass) or return pass == 1 ? "before the first step" : "after the last step"

        "in step #{playing.steps.index(step) + 1}, #{step.words}"
      end

      # The step whose presses pass +pass+ took: the first pass takes none, and frame 1 of a play
      # is what pass 2 takes.
      def step_of_pass(playing, pass)
        pass && playing.steps.find { |step| (step.first_frame..step.last_frame).cover?(pass - 1) }
      end

      def unsettled_words(console, told, took)
        title = Console.described(console).title
        pass = (1..took.took.size).find { |number| told.frames_for(number) != took.frames_for(number) }
        on_last = if pass
                    "pass #{pass} took #{frames_words(took.frames_for(pass))}, and the model was told #{told.frames_for(pass)}"
                  else
                    "setting up took #{frames_words(took.setting_up)}, and the model was told #{told.setting_up}"
                  end
        "#{self.class.name}##{name} did not settle on the #{title} in #{MOST_TRIES} tries.\n" \
          "The model is told how many frames each pass took on the cartridge, and the two still differ.\n" \
          "On the last try, #{on_last}.\n" \
          "A block that chooses its presses by what it reads can do this. To fix this, write presses that do not " \
          "depend on how long a pass takes."
      end

      def frames_words(count) = count == 1 ? "1 frame" : "#{count} frames"

      # Fails the test with +words+ and the report of the play, at the line that wrote the step the
      # difference is in.
      def fail_console_play!(console, words, outcome, playing, game, report)
        picture = write_console_screen(report, outcome.screen)
        words = "#{words}\nThe screen of the #{Console.described(console).title}: #{picture}" if picture
        error = Minitest::Assertion.new(words)
        written_at = (step_of_pass(playing, outcome.pass) || playing.steps.last)&.written_at || caller
        error.set_backtrace(written_at.drop_while { |line| PlayReport.library_line?(line) })
        raise(report.failure_of(error, playing, game, @play_start) || error)
      end

      # The cartridge's last picture, beside the model's in the play's folder; nil where it could
      # not be written.
      def write_console_screen(report, screen)
        return unless screen

        path = "#{report.folder}/#{PlayReport::CONSOLE_SCREEN_FILE}"
        FileUtils.mkdir_p(report.folder)
        Graphics::PNG.write(path, width: screen.width, height: screen.height, pixels: screen.shown)
        path
      rescue SystemCallError, IOError
        nil
      end
    end
  end
end
