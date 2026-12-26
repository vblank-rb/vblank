# frozen_string_literal: true

require_relative "cartridge_run"
require_relative "lowering"

module VBlank
  module Testing
    # A play run on one console's own build, as `rake test:consoles` runs a game's tests.
    #
    # The block plays on the model built as that console, so what it asserts is what that console
    # is given. The same presses then play the console's cartridge in its emulator, compared with
    # the model on every pass (the console's checked run, CartridgeRun). A difference fails the
    # test, naming the pass and the step.
    #
    # ### A pass that takes more than a frame
    #
    # On a slower console a pass can take several frames, and a game can count them. The model has
    # no clock, so it is told what the cartridge took, and the block plays again. A step's frame is
    # a pass either way. When the two still differ after MOST_TRIES, the test fails.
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

      private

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
      # the cartridge. Gives the playing whose presses the cartridge played.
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
            # its failure stands once the cartridge takes what the model was told, or cannot say.
            outcome = outcome_after_failure(console, cartridge, presses, told) or raise failure
          else
            refuse_unplugged_controller!(console, presses)
            outcome = cartridge.play(presses, told)
            not_checked_on!(console, "the cartridge's run cannot answer. #{outcome.cannot_answer}") if outcome.cannot_answer
          end

          pace = outcome.pace
          next unless pace == told.up_to(presses.size)

          raise failure if failure

          difference = outcome.difference || save_difference_after(playing, read, outcome)
          if difference
            fail_console_play!(console, difference_words(console, difference, playing, outcome.pass),
                               outcome, playing, game, report)
          end

          return [playing, outcome.save]
        end
        words = unsettled_words(console, told, outcome.pace)
        words = "#{words}\nThe test failed too, on the last try: #{failure.message.lines.first.chomp}" if failure
        fail_console_play!(console, words, outcome, playing, game, report)
      end

      # What the cartridge did with the presses of a block that failed, or nil where it cannot
      # tell: a press its console cannot take, or a run that cannot answer for the game.
      def outcome_after_failure(console, cartridge, presses, told)
        return unless every_controller_plugged_in?(console, presses)

        outcome = cartridge.play(presses, told)
        outcome unless outcome.cannot_answer
      rescue StandardError
        nil # the block's own failure says more than a second one met after it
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
        return unless IR::SaveLayout.named_by?(read.source_program)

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
        error.set_backtrace((step_of_pass(playing, outcome.pass) || playing.steps.last)&.written_at || caller)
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
