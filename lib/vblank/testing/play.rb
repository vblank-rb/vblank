# frozen_string_literal: true

require_relative "console_play"
require_relative "play_crowding"
require_relative "play_pictures"
require_relative "play_report"
require_relative "play_saves"
require_relative "play_sounds"
require_relative "play_sprites"
require_relative "sound_names"
require_relative "play_text"

module VBlank
  module Testing
    # A game played step by step by its own test, each step run as its line runs, so that plain
    # assertions stand between them:
    #
    #   class CheckersTest < Minitest::Test
    #     include VBlank::Testing::Play
    #
    #     def test_the_title_opens_the_board
    #       play Checkers::GAME do
    #         press :a
    #         wait_until("the board is up") { game.var(:screen) == 1 }
    #         assert_equal 23, game[:play].pointer.square
    #       end
    #     end
    #   end
    #
    # The steps are a playthrough's (Playthroughs::Playthrough): +press+, +hold+, +wait+,
    # +wait_until+, +hold_until+, +steer+, +repeat_until+ and +moment+. Inside the block +game+ is
    # the running game. The game plays on the interpreter, from power-on, and no cartridge is built.
    #
    # The end of a play's block is the console switched off. What `play` gives back has +save+, what
    # the save memory held at that moment (an IR::SaveImage, nil for a game that keeps nothing), and
    # `play GAME, save: first.save` powers on with it (PlaySaves).
    #
    # `assert_text "YOU WIN"` and `refute_text` check the words on the screen (PlayText), and
    # `assert_shown :hero` and `refute_shown` check a sprite (PlaySprites). `assert_played :coin`
    # and `refute_played` check a sound or a song (PlaySounds). `assert_looks_like :title` holds
    # the whole screen to a picture a person approved (PlayPictures).
    #
    # A test reads the game's state by the names the game's author gave it: `game[:score]` for the
    # local or the `@score` of the game block, and `game[:play].pointer.square` for a field of the
    # object in `play` (Playthroughs::KeptReader). A value comes back as Ruby holds it, a Symbol
    # as a Symbol and nil as nil, an Array as an Array, a Struct as one of the game's own class.
    # Everything read is a copy of the state at that moment, so a test reads again after a step. A
    # name that never changes as the game plays is not kept.
    #
    # A play also fails at the frame where a row of the screen holds more sprites than the console
    # draws, or the screen more than its sprite table holds, so that a player would see pieces
    # missing (PlayCrowding, SpritesLeftOut).
    #
    # A failure in the block says where it was, the steps with their frames, the state of the game,
    # where a picture of the screen is, and the command that plays the same presses again.
    #
    # A frame is one picture of the screen, about 60 a second, so a step's frames are its time. The
    # report of a failure keeps a tape: a text file of the buttons held on each frame, which
    # `vblank run --tape` plays again.
    #
    # Where a whole suite includes this module in Minitest::Test, Minitest refuses `let(:game)`,
    # since `game` is a method here. To fix this, give the `let` another name.
    module Play
      include PlayText     # assert_text and refute_text
      include PlaySprites  # assert_shown and refute_shown
      include PlaySounds   # assert_played and refute_played
      include PlayPictures # assert_looks_like
      include ConsolePlay  # `rake test:consoles`: the same play on a console's cartridge
      include PlayCrowding # a screen with more sprites than the console draws fails

      # A test class that takes this module also has a waiting picture end its test after an
      # `after_teardown` of its own that calls no `super` (PlayPictures::AtEndOfRun).
      def self.included(base)
        super
        base.prepend(PlayPictures::AtEndOfRun)
      end

      # A wait of a play that gave up (+wait_until+, +hold_until+, +steer+, +repeat_until+): a
      # failure of the test, as an assertion that does not hold is. It is raised by the step, so a
      # test can assert that a wait gives up.
      class WaitFailed < Minitest::Assertion
      end

      # A screen of a play with sprites the console cannot draw (PlayCrowding): a row with more of
      # them than it draws, or more than its sprite table holds. A failure of the test.
      class SpritesLeftOut < Minitest::Assertion
      end

      # Plays +game+ (what `VBlank.game` gives back) with the steps in the block, and gives back
      # what a playthrough gives (a Playthroughs::Playthrough::Played). +save+ is the save memory
      # the game powers on with: the +save+ of an earlier play, or the path of a save file. Left
      # out, the cartridge is new.
      def play(game, save: PlaySaves::NONE_GIVEN)
        raise ArgumentError, "`play` needs a block of steps, like `play GAME do press :a end`." unless block_given?

        unless game.is_a?(Cartridge::Game)
          raise ArgumentError, "`play` takes a game, what `VBlank.game` gives back, such as `play Checkers::GAME`. " \
                               "It was given #{game.inspect}."
        end

        if @running_play
          raise ArgumentError, "A `play` cannot start inside another. To play a second game, or the same game " \
                               "again, write it after the first `play` ends."
        end

        console = console_asked
        if console
          note_game_consoles(game)
          refuse_uncheckable_console!(console, game)
        end
        read = Play.read_once(game, console)
        image = PlaySaves.image_of(game, read, save)
        extend(RunningGame)
        @plays_started = (@plays_started || 0) + 1
        report = PlayReport.new(test_class: self.class.name, test_name: name, place: @plays_started, console: console)
        @pictures_project = project_prefix(caller_locations)
        if @plays_started == 1
          @pictures_left = report.waiting_pictures_left(@pictures_project)
          report.remove_earlier_reports(@pictures_project)
        end
        @play_folder = report.folder
        if console
          playing, cartridge_save = play_on_console(console, game, read, image, save, report) { yield }
        else
          playing = play_on_model(game, read, image, save, report) { yield }
        end
        finished = playing.played
        if finished.save
          unwritten_records_by_save[finished.save] = playing.unwritten_records
          cartridge_saves_by_save[finished.save] = cartridge_save if cartridge_save
        end
        finished
      end

      # +game+ read and checked as +console+'s cartridge is built from it, or, where no console is
      # given, as the computer's build of it on its first console. It is read once in each Ractor
      # however many plays and tests of it there are.
      def self.read_once(game, console = nil)
        read = (Ractor.current[:vblank_games_read_to_play] ||= {}.compare_by_identity)
        (read[game] ||= {})[console] ||=
          console ? read_for_cartridge(game, console) : Playthroughs::UnbuiltGame.of(game)
      end

      # +game+ read as its cartridge for +console+ is built from it. Where the checks stop that
      # build, the test fails with what they found.
      def self.read_for_cartridge(game, console)
        found = StringIO.new
        read = Playthroughs::UnbuiltGame.of(game, console: console, for_computer: false, err: found)
        $stderr.write(found.string)
        read
      rescue StoppedByChecks
        raise Minitest::Assertion, "The game names the #{Console.described(console).title}, and its cartridge " \
                                   "cannot be built.\n#{found.string}"
      end
      private_class_method :read_for_cartridge

      def press(*buttons) = running_play(:press).press(*buttons)
      def hold(*buttons, frames:) = running_play(:hold).hold(*buttons, frames: frames)
      def wait(frames:) = running_play(:wait).wait(frames: frames)
      def wait_until(words, **limits, &condition)
        failing_wait(words) { running_play(:wait_until).wait_until(words, **limits, &condition) }
      end

      def hold_until(words, *buttons, **limits, &condition)
        failing_wait(words) { running_play(:hold_until).hold_until(words, *buttons, **limits, &condition) }
      end

      def steer(words, **limits, &chooser)
        failing_wait(words) { running_play(:steer).steer(words, **limits, &chooser) }
      end

      def repeat_until(var, is:, **limits, &presses)
        failing_wait("#{var} is #{is}", watched: var) do
          running_play(:repeat_until).repeat_until(var, is: is, **limits, &presses)
        end
      end

      def moment(name) = running_play(:moment).moment(name)

      # The running game, inside a play.
      def game = running_play(:game).game

      private

      # One run of the block on the model, from power-on, at +pace+ (CartridgeRun::PassPace) where a
      # console's cartridge sets one. Gives the playing.
      def play_on_model(game, read, image, given, report, pace: nil)
        @model_playing = nil # none yet, where powering on itself fails
        playing = @model_playing = Playthroughs::ImmediatePlaying.new(
          game.title, read, save: image, pace: pace,
                            frame_failure: ->(playing_now, frame) { crowded_screen_failure(playing_now, frame) },
        )
        start = @play_start = (start_of_play(playing, image, given) if image)
        begin
          @running_play = playing
          yield
          playing
        rescue Minitest::Skip
          raise
        rescue Minitest::Assertion, StandardError => e
          failure = report.failure_of(e, playing, game, start)
          raise unless failure

          raise failure, cause: e.cause
        ensure
          @running_play = nil
          playing.finish
        end
      end

      # For the save of each of this test's plays on a console, the save its cartridge ended with.
      def cartridge_saves_by_save = @cartridge_saves_by_save ||= {}.compare_by_identity

      # For the save of each of this test's plays, the records not yet written when it ended.
      def unwritten_records_by_save = @unwritten_records_by_save ||= {}.compare_by_identity

      # +given+ is what `save:` was, and +image+ the save memory made of it.
      def start_of_play(playing, image, given)
        PlaySaves::Start.new(image: image, found: PlaySaves.found_in(playing.program, playing.game, image),
                             unwritten: unwritten_records_by_save.fetch(given, []))
      end

      # Raises a wait that gave up as a WaitFailed, its backtrace starting at the test's line.
      # +watched+ is the variable the step waited on, to say what it reads.
      def failing_wait(words, watched: nil)
        yield
      rescue Playthroughs::GaveUp => e
        still = " #{watched} still reads #{game.var(watched)}." if watched
        failure = WaitFailed.new("\"#{words}\" did not happen in #{e.waited} frames.#{still}\n" \
                                 "If the game is right and only needs longer, give the step a bigger `within:`.")
        failure.set_backtrace(e.backtrace.drop_while { |line| PlayReport.library_line?(line) })
        raise failure
      end

      def running_play(word)
        @running_play or
          raise ArgumentError, "`#{word}` is a step of a play, and no play is running. To fix this, write it " \
                               "inside `play GAME do ... end`."
      end

      # What a test that has played answers to +game+: the running game inside a play, over a
      # method of that name the test has of its own, and that method outside one or with arguments.
      module RunningGame
        def game(*args, **named, &block)
          return @running_play.game if @running_play && args.empty? && named.empty? && !block

          super
        end
      end
    end
  end
end
