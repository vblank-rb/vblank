# frozen_string_literal: true

require_relative "approved_pictures"
require_relative "project_folder"
require_relative "waiting_picture"

module VBlank
  module Testing
    # `assert_looks_like` for a play (Testing::Play): the whole screen against a picture a person
    # approved (ApprovedPictures), pixel for pixel.
    #
    # A screen that no person has approved a picture for yet is waiting for a person. The test
    # goes on, and ends as a skip that gives the picture; on CI it ends as a failure. A screen
    # that differs from its approved picture fails at the line. Either way the screen is left for
    # `vblank approve` (WaitingPicture).
    #
    # A play is on the interpreter from power-on, with no real clock, so the same presses make the
    # same screen on every run, and the check takes no screen that is only near. The exception is
    # a game whose setup uses Ruby's own chance (`shuffle`, `sample`, `Random.rand`), which each
    # process draws anew until the game gives it a seed.
    #
    # A game can keep the PNG files out of its repository (ApprovedPictures, "Pictures kept
    # somewhere else"). The list's checksum then answers for a picture that is not on this computer.
    #
    # A name with a picture for another console and none for the play's fails: the game's first
    # console changed, and the check would else only wait while the approved picture is checked
    # by nothing.
    module PlayPictures
      # A picture's name is its file's, and Windows and macOS take two names that differ only in
      # their capitals for one file. Windows keeps a few names for its devices.
      PICTURE_NAME = /\A[a-z0-9_]{1,80}\z/
      DEVICE_NAMES = /\A(con|prn|aux|nul|com\d|lpt\d)\z/

      # How many of the last steps a waiting picture's note lists.
      STEPS_NOTED = 8

      CHANCE_ADVICE = "If the picture is different each time, the game's setup uses chance: give it a seed, " \
                      "`shuffle(random: Random.new(1))`."

      # A picture that waits for a person, as the end of its test reports it. +line+ is the test's
      # line that asked for it.
      Waiting = Data.define(:console, :name, :path, :pixels, :line)

      # The screen is the picture a person approved as +name+.
      def assert_looks_like(name, msg = nil)
        playing = running_play(:assert_looks_like)
        refuse_unusable_picture_name!(name)
        screen = game.frame_gba.map { |color| color & 0x7FFF } # bit 15 is no part of a color
        store = ApprovedPictures.new(approved_pictures_folder)
        kept = store.look_up(playing.console, name)
        case kept.state
        when :approved then compare_with_approved(playing, name, screen, kept, msg)
        when :none
          return note_picture_not_compared(name) if console_asked

          others = store.consoles(name) - [playing.console]
          return refuse_console_without_picture!(playing, name, screen, others, msg) unless others.empty?

          above = picture_above(name)
          return record_new_picture(playing, name, screen) unless above

          refuse_picture_above!(playing, name, screen, above, msg)
        when :missing then compare_with_checksum(playing, name, screen, store, msg)
        else refuse_unapproved_picture!(playing, name, screen, kept.state, msg)
        end
      end

      # Minitest's hook for a library, after the test and its teardown: the pictures that wait end
      # the test as a skip, or on CI as a failure. A test that failed or skipped already is left so.
      def after_teardown
        super
        error = pop_waiting_error
        raise error if error && failures.empty?
      end

      # The same, from minitest's last step of a test, for a test class whose own
      # `after_teardown` calls no `super`: a waiting picture is then still no pass.
      module AtEndOfRun
        def run(...)
          result = super
          error = pop_waiting_error
          result.failures << error if error && result.failures.empty?
          result
        end
      end

      private

      # Where this project keeps its approved pictures.
      def approved_pictures_folder = "#{@pictures_project}#{ApprovedPictures::FOLDER}"

      # Where the running play leaves its waiting pictures.
      def waiting_folder = "#{@pictures_project}#{@play_folder}"

      # "" where the tests run in the project's folder, and else that folder with a slash, so
      # that a test run from another folder finds the same pictures and leaves its own there.
      #
      # The project is the one that holds the file of the test's class, or else the file of the
      # test itself, or else the line that says `play` (+called_from+): a helper, or a test taken
      # from a shared module or class, can be outside the project. Ruby loads a file by its real
      # path, so a test folder that is a link is looked from where it points.
      def project_prefix(called_from)
        caller_file = called_from.find { |at| !PlayReport.library_line?(at.to_s) }&.absolute_path
        test_file = method(name).source_location&.first if respond_to?(name, true)
        files = [test_class_file, test_file, caller_file].compact
        project = files.lazy.filter_map { |file| ProjectFolder.holding(File.dirname(file)) }.first
        project && !File.identical?(project, Dir.pwd) ? "#{project}/" : ""
      end

      def test_class_file
        Object.const_source_location(self.class.name.to_s)&.first
      rescue NameError # a class named by words, as `describe "the title"` names one
        nil
      end

      # A picture of +name+ approved in a folder above the project, or nil. A project made inside
      # the one the picture was approved in (a Gemfile added to a game's folder) has none of its
      # own, and would else only wait.
      def picture_above(name)
        ProjectFolder.above(@pictures_project.empty? ? "." : @pictures_project).each do |folder|
          store = ApprovedPictures.new("#{folder}/#{ApprovedPictures::FOLDER}")
          console = store.consoles(name).first
          return store.path(console, name) if console
        end
        nil
      end

      # Whether the tests run on CI, which sets `CI` in the environment.
      def running_on_ci? = !["", "0", "false"].include?(ENV.fetch("CI", "").downcase)

      def test_id = "#{self.class.name}##{name}"

      def refuse_unusable_picture_name!(name)
        return if name.is_a?(Symbol) && name.match?(PICTURE_NAME) && !name.match?(DEVICE_NAMES)

        raise ArgumentError, "`assert_looks_like` takes a name for the picture: a Symbol of small letters, digits " \
                             "and _, such as `:title_screen`. It was given #{name.inspect}."
      end

      def compare_with_approved(playing, picture_name, screen, kept, msg)
        approved = Graphics::PNG.decode(kept.bytes)
        width = game.screen_width
        same_size = approved.width == width && approved.height == game.screen_height
        return pass if same_size && approved.pixels == screen

        files = [write_waiting_picture(playing, picture_name, screen)]
        if same_size
          differing = screen.each_index.reject { |at| screen[at] == approved.pixels[at] }
          compare = WaitingPicture.compare_path(waiting_folder, console: playing.console, name: picture_name)
          Playthroughs::Comparison::ScreenPair.new(first: approved.pixels, second: screen, differing: differing,
                                                   width: width).write_side_by_side(compare)
          what = differing_message(differing, width, screen.size)
          files = ["Approved, now, difference: #{compare}"]
        else
          what = "The approved picture is #{approved.width} by #{approved.height}, and the screen is " \
                 "#{width} by #{game.screen_height}."
          files = ["The screen now: #{files.first}"]
        end
        flunk(message(msg, "") do
          ["The screen is not the approved picture #{picture_name.inspect} (#{playing.console}).", what, *files,
           "If the change is right, a person runs: #{approve_command}", *other_test_lines(kept),
           *(CHANCE_ADVICE unless drawn_before?(playing, picture_name, screen))].join("\n")
        end)
      end

      # A picture the list names and that is not there. A game that keeps its pictures somewhere
      # else can be on a computer without them, where the list's checksum still says right or wrong.
      def compare_with_checksum(playing, picture_name, screen, store, msg)
        return refuse_unapproved_picture!(playing, picture_name, screen, :missing, msg) unless store.custom_pictures_folder

        bytes = Graphics::PNG.encode(width: game.screen_width, height: game.screen_height, pixels: screen)
        return pass if store.approved_screen?(playing.console, picture_name, bytes)

        path = write_waiting_picture(playing, picture_name, screen)
        looked_for = File.expand_path(store.path(playing.console, picture_name))
        flunk(message(msg, "") do
          ["The screen is not the approved picture #{picture_name.inspect} (#{playing.console}).",
           "The approved picture is not on this computer, so the difference cannot be shown. It was looked " \
           "for at #{looked_for}.",
           "The screen now: #{path}",
           "Get the approved pictures to see the difference. If the change is right, a person runs: " \
           "#{approve_command}"].join("\n")
        end)
      end

      # Whether the last run of this test left this very screen waiting. A screen that two runs
      # draw the same is not chance.
      def drawn_before?(playing, picture_name, screen)
        file = "#{picture_name}.#{playing.console}#{WaitingPicture::PICTURE_ENDING}"
        bytes = @pictures_left["#{waiting_folder}/#{file}"]
        !bytes.nil? && Graphics::PNG.decode(bytes).pixels == screen
      rescue Graphics::PNG::Unreadable
        false
      end

      # Where the approved picture is another test's, one the project still has: the two tests
      # use one name for two screens.
      def other_test_lines(kept)
        return [] if kept.tests.include?(test_id)

        project = ProjectFolder.new(@pictures_project.empty? ? "." : @pictures_project)
        kept.tests.select { |test| project.holds_test?(test) }.map do |test|
          "#{test} uses this name too, and the approved picture is from it. If both screens are right, give " \
            "each a name of its own."
        end
      end

      def refuse_console_without_picture!(playing, picture_name, screen, others, msg)
        path = write_waiting_picture(playing, picture_name, screen)
        console = playing.console
        flunk(message(msg, "") do
          ["The picture #{picture_name.inspect} is approved for #{others.join(' and ')}, and not yet for " \
           "#{console}. With no picture for #{console}, this check checks nothing, so it fails. A play runs " \
           "as the first console that the game names.",
           "The screen now: #{path}",
           "A person looks at it and approves the picture for #{console} with: #{approve_command}",
           "If that is another game's picture, give this one a name of its own."].join("\n")
        end)
      end

      def refuse_picture_above!(playing, picture_name, screen, above, msg)
        path = write_waiting_picture(playing, picture_name, screen)
        folder = File.expand_path(approved_pictures_folder)
        flunk(message(msg, "") do
          ["The picture #{picture_name.inspect} has no approved picture in #{folder}, and a folder above has " \
           "one: #{above}",
           "With no picture here, this check checks nothing, so it fails.",
           "The screen now: #{path}",
           "If it is this game's picture, a person approves the screen for this folder with: #{approve_command}",
           "If that is another game's picture, give this one a name of its own."].join("\n")
        end)
      end

      def differing_message(differing, width, total)
        across = differing.map { |at| at % width }.minmax
        down = differing.map { |at| at / width }.minmax
        count = differing.size == 1 ? "1 of #{total} pixels differs" : "#{differing.size} of #{total} pixels differ"
        "#{count}, from (#{across[0]},#{down[0]}) to (#{across[1]},#{down[1]})."
      end

      def refuse_unapproved_picture!(playing, picture_name, screen, state, msg)
        path = write_waiting_picture(playing, picture_name, screen)
        file = ApprovedPictures.new(approved_pictures_folder).path(playing.console, picture_name)
        what = if state == :missing
                 "The approved picture #{file} is not there, and #{ApprovedPictures::LIST_FILE} names it."
               else
                 "#{file} is a picture that no person approved: it was written or changed without " \
                 "`vblank approve`."
               end
        flunk(message(msg, "") do
          [what, "The screen now: #{path}", "A person looks at it and approves it with: #{approve_command}"].join("\n")
        end)
      end

      # A picture nobody has approved yet: kept, and named for the end of the test.
      def record_new_picture(playing, name, screen)
        @pictures_waiting ||= []
        earlier = @pictures_waiting.find { |one| one.console == playing.console && one.name == name }
        if earlier
          return pass if earlier.pixels == screen

          flunk("This test takes #{name.inspect} two times, and they are two different screens. Give each " \
                "picture a name of its own.")
        end
        path = write_waiting_picture(playing, name, screen)
        line = caller.find { |from| !PlayReport.library_line?(from) }
        @pictures_waiting << Waiting.new(console: playing.console, name: name, path: path, pixels: screen, line: line)
        pass
      end

      # Writes the screen and its note into the play's report folder, and gives the picture's path.
      def write_waiting_picture(playing, name, screen)
        bytes = Graphics::PNG.encode(width: game.screen_width, height: game.screen_height, pixels: screen)
        WaitingPicture.write(waiting_folder, console: playing.console, name: name, bytes: bytes,
                                             note: picture_note(playing))
      end

      def picture_note(playing)
        steps = playing.steps.map { |step| step.words.tr("\r\n", " ") }
        steps = ["...", *steps.last(STEPS_NOTED)] if steps.size > STEPS_NOTED
        "#{test_id}\nafter: #{steps.empty? ? 'power on' : steps.join(', ')}\n"
      end

      # What the pictures that still wait end the test with, or nil where none do. Asked once.
      def pop_waiting_error
        waiting = @pictures_waiting
        @pictures_waiting = nil
        waiting && waiting_error(waiting)
      end

      # What the end of a test with +waiting+ pictures raises.
      def waiting_error(waiting)
        pictures = waiting.map { |one| "#{one.console}/#{one.name}" }
        words = waiting.map do |one|
          "Waiting for a person: the picture #{one.name.inspect} (#{one.console}) is new, and no person has " \
            "approved it.\n#{one.path}"
        end
        words << "A person looks at it and approves it with: #{approve_command}"
        error = if running_on_ci?
                  Minitest::Assertion.new("#{words.join("\n")}\nOn CI (CI is set) a picture that waits is a failure.")
                else
                  Testing::WaitingForPerson.exception(words.join("\n")).tap do |skip|
                    skip.waiting_pictures = pictures
                    skip.approve_folder = approve_folder
                  end
                end
        error.set_backtrace([waiting.first.line].compact)
        error
      end

      def approve_command = WaitingPicture.approve_command(approve_folder)

      # The project's folder, where `vblank approve` run here would not find it; nil where it
      # would.
      def approve_folder
        return if @pictures_project.to_s.empty?

        project = @pictures_project.delete_suffix("/")
        here = ProjectFolder.holding(Dir.pwd)
        project unless here && File.identical?(here, project)
      end
    end
  end
end
