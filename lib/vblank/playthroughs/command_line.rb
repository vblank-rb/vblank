# frozen_string_literal: true

module VBlank
  module Playthroughs
    # WHAT `vblank run` with a script or a tape, `vblank compare` and `vblank film` DO once the
    # command line has been taken apart into options: find what to press, read the settings a
    # command line can only give as text, play, compare or film, and say what came of it.
    #
    # It is here and not in the command-line program so that it sits with what it drives, and
    # so that nothing in it knows which library read the command line. +options+ answers
    # `options[:tape]` for each flag by its name, +out+ is where it prints, and +build+ turns
    # the path of a game file into a cartridge the way `vblank build` would.
    #
    # What it cannot do it refuses in a sentence, with a Refused, before a game file is built
    # wherever that can be known: building takes a while, and the mistake is as often in the
    # second file's name as in the first.
    class CommandLine
      # What was written on the command line cannot be played or compared. The message says
      # what happened and what to write.
      class Refused < StandardError; end

      # The ways `vblank run --on` runs a game, by the word the command line takes, and the way of
      # LoweredGame each is. None is the emulator: the command runs the game, and a console is
      # reached by writing a tape out for an emulator a person already has (--write-mgba-script,
      # --write-bk2). Ruby is first, the default, and the one a person plays in a window.
      WAYS = { "ruby" => "ruby", "js" => "web", "native" => "native", LoweredGame::LOGIC => LoweredGame::LOGIC,
               "interpreter" => "interpreter" }.freeze

      # The ways a game can be shown, as a film shows it: the cartridge in its console's emulator,
      # the first and the one meant when none is given, then every word of WAYS but logic, which
      # plays the game's rules alone and has no picture.
      SHOWN_WAYS = [LoweredGame::EMULATOR, *(WAYS.keys - [LoweredGame::LOGIC])].freeze

      # The way of LoweredGame that +word+ (a word of SHOWN_WAYS, or nil) names, or nil for the
      # cartridge in its emulator. A word that is not one of them is refused, saying the ones there
      # are.
      def self.shown_way_named(word)
        word = word&.to_s
        return nil if word.nil? || word == LoweredGame::EMULATOR
        return WAYS.fetch(word) if SHOWN_WAYS.include?(word)

        no_picture = word == LoweredGame::LOGIC ? " It plays the rules of the game alone, and it shows no picture." : ""
        raise ArgumentError, "A game cannot be shown on #{word.inspect}.#{no_picture} The ways to show a game are " \
                             "#{SHOWN_WAYS[0...-1].join(', ')} and #{SHOWN_WAYS.last}. To show the cartridge in its " \
                             "emulator, give #{LoweredGame::EMULATOR.inspect} or give no way."
      end

      # +err+ is where a run warns of what the console will not show.
      def initialize(options, out:, build:, err: $stderr)
        @options = options
        @out = out
        @err = err
        @build = build
      end

      # Play the script or the tape on the game the block gives (an UnbuiltGame) the way +on+ names
      # (a word of WAYS), in a window if +window+ asks for one, say the frames and the moments, and
      # write what was asked for. The block is called once what was written has been found good,
      # since it builds the game, and that takes a while. +export_cartridge+ makes the Advance's
      # cartridge, which only a tape written out for another emulator needs. +progress+ is told how
      # far the playing has got. Hands back what the playing came to.
      #
      # A run written out for another emulator is counted in passes (unless --in-passes names a
      # variable to count), since a pass is the one thing the run here and the cartridge share:
      # the export then plays those passes on the cartridge in the emulator to find the frame each
      # fell on (Tape#in_frames_on). A tape of frames is refused for an export, since its frames
      # are the run's here and not the cartridge's.
      def play(on:, window:, export_cartridge:, progress: Messages::Progress.silent)
        @settings_with_flags = RUN_SETTINGS_WITH_FLAGS
        saying_errors_plainly do
          refuse_flags_beside_logic!(on)
          refuse_in_passes_beside_tape!
          refuse_unusable_seed!(on)
          refuse_unusable_save_file!
          playing = tape_or_playthrough(lead_in_flag: :lead_in)
          refuse_export_of_frames!(playing)
          lead_in = lead_in_named(options[:lead_in])
          refuse_unwritable_file!(:write_tape)
          game = yield
          in_window_if_asked(game, window) do |device|
            settings = { lead_in: lead_in, pictures_in: options[:pictures_in], on: WAYS.fetch(on), window: device,
                         progress: progress,
                         on_crowded_row: ->(words) { progress.interrupt { @err.puts("warning: #{words}") } } }
            counted = in_passes_asked || (true if exporting? && !options[:tape])
            settings[:in_passes] = counted if counted
            settings[:seed] = options[:seed] if options[:seed]
            # The game takes a copy of the save: the file is read and never written.
            settings[:save] = options[:save] if options[:save]
            playing.play(game, **settings).tap do |played|
              say_frames_and_moments(played, playing, game)
              write_tapes(played, export_cartridge)
            end
          end
        end
      end

      # Whether the presses are to be written out for another emulator.
      def exporting? = !!(options[:write_mgba_script] || options[:write_bk2])

      # Everything a playing with nobody at the controls is told on the command line, and so
      # nothing a person playing needs: each is refused without --tape or --script.
      PLAYING_FLAGS = %i[playthrough lead_in pictures_in write_tape write_mgba_script write_bk2 in_passes seed save].freeze

      # Compare the cartridges at the two paths and say where they drift, or that they agree.
      # Hands back what the comparison found: a Comparison's result, or with --sound a
      # HeardComparison.
      def compare(first_file, second_file)
        saying_errors_plainly do
          refuse_missing_cartridges!(first_file, second_file)
          refuse_sound_flags_without_sound! unless options[:sound]
          presses = tape_or_playthrough(lead_in_flag: :lead_ins)
          next compare_sound(presses, first_file, second_file) if options[:sound]

          settings = comparison_settings
          cartridges = [first_file, second_file].map { |file| cartridge_at(file) }
          presses.compare(*cartridges, **settings).tap { |found| say_drifts_or_agreement(found) }
        end
      end

      # The settings of a comparison of heard sound a command line has a flag for
      # (HeardComparison.play), each the flag of the same name.
      SOUND_SETTINGS = %i[gain_db max_lag_seconds max_lag_reason hearing].freeze

      # ...and the settings of a comparison of pictures that a comparison of sound takes too.
      SETTINGS_SOUND_SHARES = %i[lead_ins starting_after snapshots].freeze

      # How many frames `vblank film` shows with no tape, no script and no --frames: ten seconds.
      FILM_FRAMES_WITH_NO_PRESSES = 600

      # The options a film file says for itself, so `vblank film` refuses them with a film's name.
      FILM_FILE_WORDS = %i[script playthrough tape frames beside set slice].freeze

      # `vblank film`: +target+ is a film file's name (Diagnostics::FilmProject), or a game or
      # cartridge file, or nil to list the project's films. Hands back the MP4's path, or nil for a
      # list.
      def film(target = nil, progress: Messages::Progress.silent, search_path: ENV.fetch("PATH", ""))
        saying_errors_plainly do
          unless target
            refuse_options_with_nothing_to_film!
            next list_films(Diagnostics::FilmProject.find)
          end

          project, film_file = film_file_given(target, search_path)
          next make_film_file(project, film_file, search_path) if film_file

          film_game(target, progress, search_path)
        end
      end

      # Make a film (Diagnostics::Film) of the game at +game_file+, and of the one --beside names
      # next to it on the same presses, and write it to --out, or where #film_path says. Each is a
      # game file or a cartridge file, and a game file is built (`build`, given to #initialize)
      # once what was written has been found good and ImageMagick and ffmpeg are found, since
      # building takes a while. +search_path+ is where those two are looked for. Hands back the
      # film's path.
      private def film_game(game_file, progress, search_path)
        files = [game_file, *options[:beside]]
        refuse_missing_cartridges!(*files)
        refuse_game_file_options_without_one!(files)
        refuse_unusable_way!(files)
        out = film_out_asked
        Cartridge::BuildFolder.refuse_unusable!(File.dirname(game_file), instead: "--out") if !out && ruby_file?(game_file)
        part = film_part_asked
        refuse_two_sources_of_presses!
        labels = film_labels(files)
        sound = film_sound_asked(labels)
        Diagnostics::Film.find_commands!(search_path)
        LoweredGame.program_needed(CommandLine.shown_way_named(options[:on]))&.find!
        presses = film_presses
        cartridges = film_cartridges(files)
        tape = film_tape(presses, cartridges.first, progress)
        part ||= 1..(tape&.frames || FILM_FRAMES_WITH_NO_PRESSES)
        write_film(out || film_path(game_file), labels.zip(cartridges), sound, part, tape, search_path)
      end

      private

      attr_reader :options

      # --- film ---

      # With nothing given to film the only thing to do is list the films, so any option is refused.
      def refuse_options_with_nothing_to_film!
        sound = options[:sound]
        if sound && File.file?(sound)
          raise Refused, "--sound took #{sound} as its word. Put --sound after the game or the film: " \
                         "vblank film #{sound} --sound."
        end
        given = [*FILM_FILE_WORDS, :console, :on, :sound, :out].find { |name| option_given?(name) } or return
        raise Refused, "#{flag_of(given)} needs a game or a film to work on. Give one, such as vblank film pong.rb, or " \
                       "run vblank film to list the films."
      end

      def option_given?(name) = Array(options[name]).any?

      # The film file +target+ asks for, as [project, FilmProject::FilmFile], or nil where it is a
      # game or cartridge file. ImageMagick and ffmpeg are looked for before any of the project's
      # files are read, since reading them runs its code.
      def film_file_given(target, search_path)
        file = film_target_file?(target)
        return nil if file && !film_file_path?(target)

        Diagnostics::Film.find_commands!(search_path)
        project, film = file ? film_at_path(target) : film_named(Diagnostics::FilmProject.find, target)
        return nil unless film

        refuse_film_file_words!(film)
        [project, film]
      end

      # Whether +file+ is Ruby, a game or a film file, by its ending in any case.
      def ruby_file?(file) = File.extname(file).casecmp?(".rb")

      # A word is a file, not a film's name, where it has a slash, ends as a game or a cartridge
      # file does, or names a file that is there.
      def film_target_file?(target)
        endings = Console.kits.map { |kit| kit.description.extension }
        target.include?("/") || ruby_file?(target) || target.downcase.end_with?(*endings) ||
          (!File.extname(target).empty? && File.file?(target))
      end

      def film_file_path?(path)
        ruby_file?(path) && File.file?(path) && Diagnostics::FilmProject.can_be_film_file?(path)
      end

      # The project of the film file at +path+ and the film, or nil where the file is a game file.
      def film_at_path(path)
        project = Diagnostics::FilmProject.of_film_file(path)
        film = project.film_at(path)
        unless film
          refuse_film_outside_folders!(project, path) if Diagnostics::FilmProject.says_parts?(path)
          return nil
        end
        say "#{path} is a film file in #{film.folder.path}/, so this makes the film #{film.name}."
        [project, film]
      end

      def refuse_film_outside_folders!(project, path)
        folders = project.folders.map { |folder| "#{folder.path}/" }.join(" or ")
        raise Refused, "#{path} says which frames to show, so it is a film file. It is not in a folder of films. Move " \
                       "it into #{folders}, or name its folder with `folder` in film_settings.rb."
      end

      def film_named(project, name)
        found = project.named(name)
        game = "#{name}.rb"
        refuse_unknown_film!(project, name, game) if found.empty?
        refuse_film_in_two_folders!(name, found) if found.size > 1
        if File.file?(game)
          say "Making the film #{name} (#{shown_path(found.first.path)}). To film the game file #{game}, give #{game}."
        end
        [project, found.first]
      end

      def refuse_unknown_film!(project, name, game)
        names = project.films.map(&:name).uniq.sort
        there = names.empty? ? no_films_line(project) : "The films are: #{names.join(', ')}."
        game_hint = " To film the game file #{game}, run vblank film #{game}." if File.file?(game)
        raise Refused, "There is no film called #{name}. #{there}#{game_hint}"
      end

      def refuse_film_in_two_folders!(name, found)
        folders = found.map { |film| film.folder.path }
        raise Refused, "There are films called #{name} in #{folders.join(' and ')}. Give the file, such as " \
                       "vblank film #{shown_path(found.first.path)}."
      end

      def refuse_film_file_words!(film)
        given = FILM_FILE_WORDS.find { |name| option_given?(name) } or return
        raise Refused, "#{flag_of(given)} films a game file. The film #{film.name} says its own presses, frames and " \
                       "sides. Remove #{flag_of(given)}, or give a game file."
      end

      # A path as typed from the folder the command runs in.
      def shown_path(path) = Messages::ShownPath.typed_from(path, File.realpath(Dir.pwd))

      # The film's path as the person types it: --out as they typed it, else from their folder.
      def shown_film_path(path) = options[:out] || shown_path(path)

      def no_films_line(project)
        folders = project.folders.map { |folder| "#{folder.path}/" }.join(" or ")
        "There are no films in #{folders}."
      end

      def list_films(project)
        films = project.films
        if films.empty?
          say "#{no_films_line(project)} A film is a .rb file in that folder that says which frames to show, " \
              "such as `parts 1..90`. To film a game with no film file, give the game: vblank film pong.rb"
          return
        end
        films.group_by(&:folder).each do |folder, in_folder|
          say "Films in #{folder.path}/:"
          in_folder.each { |film| say "  #{film.name}" }
        end
        first = films.first
        say "Make one with: vblank film #{project.named(first.name).size > 1 ? shown_path(first.path) : first.name}"
        nil
      end

      def make_film_file(project, film, search_path)
        say "Making the film #{film.name}."
        path = project.make(film, out: film_out_asked, console: options[:console], lowering: options[:on],
                                  sound: options[:sound], search_path: search_path)
        say "Wrote the film to #{shown_film_path(path)}."
        path
      end

      # --on asks to show a game another way than its cartridge in the emulator, which only a game
      # file can be.
      def refuse_unusable_way!(files)
        way = options[:on]
        return unless Playthroughs::CommandLine.shown_way_named(way)

        cartridge = files.find { |file| !ruby_file?(file) } or return
        raise Refused, "--on #{way} plays a game, and #{cartridge} is a cartridge, which plays only in its emulator. " \
                       "Give the game file, or remove --on."
      end

      # --set and --slice change a game file, and a cartridge file is built already.
      def refuse_game_file_options_without_one!(files)
        return if files.any? { |file| ruby_file?(file) }

        flag = %i[set slice].find { |name| Array(options[name]).any? } or return
        raise Refused, "#{flag_of(flag)} changes a game file, and #{files.join(' and ')} is a cartridge, which is " \
                       "built already. Give the game file, or remove #{flag_of(flag)}."
      end

      # Where the film of +game_file+ goes when --out is not given: the file's name with .mp4 in
      # place of its ending. A game file's film goes in the build folder beside it, which is made
      # here, and a cartridge's goes beside the cartridge, which a build has often put there.
      def film_path(game_file)
        stem = game_file.delete_suffix(File.extname(game_file))
        return "#{stem}.mp4" unless ruby_file?(game_file)

        Cartridge::BuildFolder.make_path(File.dirname(game_file), "#{File.basename(stem)}.mp4", instead: "--out")
      end

      # --out, refused where no film can be written there; nil where it is not given. A shell leaves
      # the ~ of --out=~/film.mp4 as written, so it is read here as the home folder.
      def film_out_asked
        refuse_unwritable_file!(:out)
        path = options[:out] or return nil
        return path.start_with?("~") ? File.expand_path(path) : path if path.downcase.end_with?(".mp4")

        raise Refused, "--out #{path} does not end in .mp4. A film is an MP4 video. Give a name that ends in .mp4."
      end

      # The frames --frames asks for, a range: a count of them from the first, or a part. Nil where
      # it is not given.
      def film_part_asked
        written = options[:frames] or return nil
        asked = begin
          Diagnostics::TapeProfile.frames_from_text(written)
        rescue ArgumentError
          nil
        end
        part = asked.is_a?(Integer) ? 1..asked : asked
        return part if part && part.begin >= 1 && part.any?

        raise Refused, "--frames #{written} is not a number of frames. Give a number, 1 or more, such as --frames " \
                       "600, or a part, such as --frames 300..600."
      end

      def refuse_two_sources_of_presses!
        if options[:tape] && options[:script]
          raise Refused, "--tape and --script cannot go together, since both say what to press. Remove one of them."
        end
        return unless options[:playthrough] && !options[:script]

        raise Refused, "--playthrough needs --script, the file that declares it."
      end

      # What says the buttons of a film, read before anything is built: the tape, the script's
      # playthrough, or nil for no buttons.
      def film_presses
        if options[:tape]
          Tape.read(options[:tape]).tap { |tape| Diagnostics::FilmCartridge.refuse_tape_start!(tape) }
        elsif options[:script]
          playthrough_to_play
        end
      end

      # Each file's cartridge, in order: a cartridge file read, or a game file built. --console asks
      # for a console, which a cartridge file must be for already. A file given twice is read once,
      # since loading a game file again would define its constants again.
      def film_cartridges(files)
        read = files.uniq.to_h do |file|
          cartridge = cartridge_at(file)
          refuse_cartridge_of_other_console!(file, cartridge) unless ruby_file?(file)
          [file, cartridge]
        end
        files.map { |file| read.fetch(file) }
      end

      def refuse_cartridge_of_other_console!(file, cartridge)
        asked = options[:console]
        return if asked.nil? || cartridge.console.to_s == asked

        title = Console.described(cartridge.console).title
        raise Refused, "#{file} is a #{title} cartridge, and --console #{asked} asks for another console. A " \
                       "cartridge plays only on its own console. Remove --console, or give the game file."
      end

      # The frames of +presses+ as a tape counted in frames, on +cartridge+: a script is played on
      # it once to find them, and a tape that counts passes of the game loop is turned into frames
      # there.
      def film_tape(presses, cartridge, progress)
        case presses
        when nil then nil
        when Tape then presses.in_passes ? presses.in_frames_on(cartridge) : presses
        else presses.play(cartridge, progress: progress).tape
        end
      end

      # The film's +sound:+ setting for --sound, refused before anything is built; nil where it is
      # not given.
      def film_sound_asked(labels)
        word = options[:sound] or return nil
        if options[:on] == "interpreter"
          raise Refused, "--sound cannot go with --on interpreter. The interpreter makes no sound to hear. To hear the " \
                         "game, remove --on, or give --on ruby, js or native."
        end

        Diagnostics::FilmSound.setting_asked(word, labels)
      end

      def write_film(path, labelled_cartridges, sound, part, tape, search_path)
        heard = sound ? Diagnostics::FilmSound.heard_labels(sound, labelled_cartridges.map(&:first)) : []
        sides = labelled_cartridges.to_h do |label, cartridge|
          [label, -> { Diagnostics::FilmCartridge.open(cartridge, lowering: options[:on], sound: heard.include?(label)) }]
        end
        down = tape ? tape.presses_within(1..part.end).flat_map { |run| run.frames.map { |frame| [frame, run.buttons] } }.to_h : {}
        say "Filming #{part.size} frames."
        Diagnostics::Film.make(path, sides: sides, parts: [part], keys: ->(frame) { down[frame] }, sound: sound,
                                     search_path: search_path)
        say "Wrote the film to #{shown_film_path(path)}."
        path
      end

      # Each side's name, written above its pictures: its file's name, or its path where two files
      # have one name, and the second is numbered where one file is given twice.
      def film_labels(files)
        names = files.map { |file| File.basename(file) }
        names = files if names.uniq.size < names.size
        names.uniq.size < names.size ? [names.first, "#{names.last} (2)"] : names
      end

      # The block, handed a window on +game+'s screen where +wanted+ asks for one, which is closed
      # however the playing ends. A window takes SDL3, which only this needs, so it is loaded here.
      # Closing it is how a person stops watching, so that ends the command quietly. --scale,
      # --settings-file and --config-dir mean what they mean in a person's window.
      def in_window_if_asked(game, wanted)
        return yield(nil) unless wanted

        require "vblank/live"
        console = window_console(game)
        title = Tape.title_and_checksum_of(game).first
        window = Live::SDL.new(title: title, caption: "#{title} (automated playthrough)", width: console.screen_width,
                               height: console.screen_height, pixel_size: console.pixel_size, scale: options[:scale],
                               settings_file: options[:settings_file] || :usual, config_dir: options[:config_dir],
                               buttons: console.buttons)
        say window.settings_problems_message if window.settings_problems_message
        say "Press F1 or ` for the menu. Press P to pause. Hold Tab to play fast. Press Escape to stop."
        yield window
      rescue WindowStepper::WindowClosed
        say "The window was closed, so the playing stopped."
      ensure
        window&.close
      end

      # The screen the window shows +game+ on (a Console::Description). A game played itself (an
      # UnbuiltGame: as Ruby, C, JavaScript or on the interpreter) hands over the picture its
      # checked program was laid out on: a screen of its own size where the game asked one, the
      # small picture of big pixels shown at the console's size. A cartridge's emulator hands over
      # the console's whole screen.
      def window_console(game)
        game.is_a?(UnbuiltGame) ? game.source_program.described_console : Console.described(game.console)
      end

      # Each line goes out as it is said. What a command says and what stops it go to two
      # places, and a line held back would come out after the error that followed it.
      def say(text)
        @out.puts(text)
        @out.flush
      end

      # The settings the library names in its own messages, written the way Ruby writes them.
      # On the command line each is the flag of the same name.
      SETTINGS_WITH_FLAGS = (Comparison.settings + %i[lead_in pictures_in]).freeze

      # ...and the ones `vblank run` has a flag for, which are fewer.
      RUN_SETTINGS_WITH_FLAGS = %i[lead_in pictures_in in_passes seed save].freeze

      # What a playing or a comparison stops with that is the caller's to fix: a setting that
      # makes no sense, a game that would not build (the checks stopped it, or its console's
      # lowering refused it), a wait that never ended, a reading that could not be read, a
      # report that could not be written. Each already says what happened and what to do, so its
      # message is passed on as it is.
      def saying_errors_plainly
        yield
      rescue ArgumentError, VBlank::BuildError, GaveUp, Diagnostics::Film::MissingTool, Comparison::ReadingFailed, Comparison::ReportNotWritten,
             Comparison::PassCountFell, Comparison::PassNotReached, Comparison::SecondAheadAfterLeadIns,
             Comparison::PictureStoodStill => e
        raise Refused, message_with_flags(e.message)
      end

      # A message from the library names a setting the way Ruby writes it (`ignoring_frames:`).
      # The message is kept as it is, and a line under it says which flag that setting is.
      def message_with_flags(message)
        named = message.scan(/`(\w+):/).flatten.uniq.map(&:to_sym) & (@settings_with_flags || SETTINGS_WITH_FLAGS)
        return message if named.empty?

        "#{message}\nOn the command line, #{named.map { |setting| "`#{setting}:` is #{flag_of(setting)}" }.join(', and ')}."
      end

      def flag_of(setting) = "--#{setting.to_s.tr('_', '-')}"

      # `--in-passes passes` counts the game loop's passes, and any other word is a variable's name.
      def in_passes_asked
        said = options[:in_passes] or return nil
        said == Tape::COUNTS_PASSES ? true : said.to_sym
      end

      # --save names a save file to start from. It is asked for before the game is built, and a run
      # written out for an emulator starts its cartridge with empty save memory.
      def refuse_unusable_save_file!
        path = options[:save] or return
        said = %i[write_mgba_script write_bk2].find { |flag| options[flag] }
        if said
          raise Refused, "--save cannot go with #{flag_of(said)}. That writes a run which starts with empty save " \
                         "memory. To fix this, remove --save or remove #{flag_of(said)}."
        end
        raise Refused, "There is no save file at #{path}. Give --save the path of a save file." unless File.file?(path)
      end

      # A tape of frames made here is a pass a frame, which is not how the cartridge plays it.
      def refuse_export_of_frames!(playing)
        return unless exporting? && playing.is_a?(Tape) && playing.in_passes.nil?

        raise Refused, "The tape #{options[:tape]} counts frames. Here a game plays one pass each frame, and on the " \
                       "cartridge a pass can take more than one frame, so the frames of the tape are not the frames " \
                       "of the cartridge. To write a run for an emulator, play the script with --script and " \
                       "--write-mgba-script or --write-bk2. The run is then counted in passes."
      end

      # A tape records for itself what it counts.
      def refuse_in_passes_beside_tape!
        return unless options[:in_passes] && options[:tape]

        raise Refused, "--in-passes cannot go with --tape. A tape says what it counts. To fix this, remove --in-passes."
      end

      # --seed is added by the ways in Playthrough::SEEDED_WAYS, which the command's words name
      # another way (CommandLine::WAYS); a tape keeps its own seed, and a run written out for an
      # emulator plays a cartridge, which takes none. All of it is known before the game is built.
      def refuse_unusable_seed!(on)
        return unless options[:seed]

        if options[:tape]
          raise Refused, "--seed cannot go with --tape. A tape keeps the seed it was played with. To fix this, " \
                         "remove --seed."
        end
        said = %i[write_mgba_script write_bk2].find { |flag| options[flag] }
        if said
          raise Refused, "--seed cannot go with #{flag_of(said)}. That writes the run for a cartridge, which cannot " \
                         "add a seed. To fix this, remove --seed, and build the game with the seed it needs (--set)."
        end
        return if Playthrough::SEEDED_WAYS.include?(WAYS.fetch(on, on))

        raise Refused, "--seed cannot go with --on #{on}. The ways that add a seed are " \
                       "#{WAYS.select { |_, way| Playthrough::SEEDED_WAYS.include?(way) }.keys.join(', ')}. " \
                       "To fix this, use --on logic."
      end

      # `--on logic` has no picture and no sound, and its frames are not the console's, so a tape
      # of frames made there does not play on a cartridge, and a tape counted in passes does.
      def refuse_flags_beside_logic!(on)
        return unless on == LoweredGame::LOGIC

        refused = %i[window pictures_in write_mgba_script write_bk2]
        refused << :write_tape unless options[:in_passes]
        said = refused.find { |flag| options[flag] }
        return unless said

        raise Refused, "#{flag_of(said)} cannot go with --on logic. That way plays a game's rules with no picture and no " \
                       "sound, and its frames are not the console's. To fix this, use --on ruby or remove #{flag_of(said)}."
      end

      # Every file has to be there before anything is built: building the first game file
      # takes a while, and the second file's name can be the one spelled wrong.
      def refuse_missing_cartridges!(*files)
        missing = files.find { |file| !File.file?(file) } or return

        raise Refused, "I cannot find #{missing}. Give a game file (a .rb that declares a game) or a cartridge file (a .gba)."
      end

      # The cartridge a file is: a game file is built, the way `build` builds it, and
      # anything else is taken for a cartridge file and read.
      def cartridge_at(file)
        return Playthrough.cartridge_from(file) unless ruby_file?(file)

        @build.call(file)
      end

      # What decides which buttons to press: the tape, where one was given, or else the
      # playthrough picked from the script file. +lead_in_flag+ is the option this command
      # takes a lead-in by, which a tape recorded after one needs.
      def tape_or_playthrough(lead_in_flag:)
        return playthrough_to_play unless options[:tape]

        refuse_tape_with_same_script!
        Tape.read(options[:tape]).tap { |tape| refuse_tape_missing_start!(tape, lead_in_flag) }
      end

      def refuse_tape_with_same_script!
        return unless same_script?

        raise Refused, "--same script plays a script on each cartridge by itself, and a tape holds no script. " \
                       "Give the script with --script in place of --tape, or leave --same out."
      end

      # A tape records what it was recorded from, and the same presses from anywhere else are a
      # different game. What it needs is asked for by its flag, before anything is built.
      def refuse_tape_missing_start!(tape, lead_in_flag)
        if tape.recorded_from_save? && !options[:save] && !Array(options[:saves]).then { it.size == 2 && it.none?("-") }
          each_cartridge = ", or a save for each cartridge with --saves" unless lead_in_flag == :lead_in
          raise Refused, "The tape #{options[:tape]} was recorded from a save. Give that save with --save#{each_cartridge}."
        end
        return unless tape.recorded_after_lead_in? && !options[lead_in_flag]

        raise Refused, "The tape #{options[:tape]} was recorded after a lead-in. Name the lead-in with " \
                       "#{flag_of(lead_in_flag)}, and give the script file that declares it with --script."
      end

      # Every playthrough the script file declares. The file only declares them, so the
      # list is cleared, the file loaded, and what it added taken — once, however many
      # times it is asked.
      def declared_playthroughs
        @declared_playthroughs ||= begin
          file = options[:script] or
            raise Refused, "I need to know what to press. Give a script file with --script, or a tape with --tape."
          raise Refused, "I cannot find the script file #{file}." unless File.file?(file)

          VBlank.forget_registered_playthroughs!
          Messages::SourceError.naming_syntax_errors { load File.expand_path(file) }
          VBlank.registered_playthroughs.tap do |declared|
            next unless declared.empty?

            raise Refused, <<~MSG.chomp
              #{file} does not declare a playthrough. Add:
                VBlank.playthrough "NAME" do
                  # ...the steps...
                end
            MSG
          end
        end
      end

      def playthrough_to_play
        return playthrough_named(options[:playthrough]) if options[:playthrough]
        return declared_playthroughs.first if declared_playthroughs.one?

        raise Refused, "#{options[:script]} declares #{declared_playthroughs.size} playthroughs, and I do not know which " \
                       "to play. Say which with --playthrough. They are: #{playthrough_names}."
      end

      # A playthrough by its name, which a command line can only give as text: one declared
      # with a symbol for a name is found by the same letters.
      def playthrough_named(name)
        declared_playthroughs.find { |declared| declared.name.to_s == name } or
          raise Refused, "#{options[:script]} declares no playthrough named #{name.inspect}. " \
                         "Its playthroughs are: #{playthrough_names}."
      end

      def playthrough_names = declared_playthroughs.map { |declared| declared.name.to_s.inspect }.join(", ")

      # A lead-in is a playthrough from the script file, by its name, and `-` or nothing
      # given is none. A tape holds what to press and declares no playthrough, so a lead-in
      # needs the script file whatever the presses come from.
      def lead_in_named(name)
        return nil if name.nil? || name == "-"
        return playthrough_named(name) if options[:script]

        raise Refused, "A lead-in is a playthrough in a script file, and no script file was given. " \
                       "Give the file that declares #{name.inspect} with --script."
      end

      # The lead-in of each cartridge, the first one's and then the second's.
      def lead_ins_named(names)
        return names.map { |name| lead_in_named(name) } if names.size == 2

        raise Refused, "--lead-ins needs two names, the first cartridge's lead-in and then the second's. " \
                       "It was given #{names.size}. Write - for a cartridge with no lead-in, for example --lead-ins intro -."
      end

      # The save file of each cartridge, the first one's and then the second's; - is none.
      def save_files_named(paths)
        return paths.map { |path| path == "-" ? nil : path } if paths.size == 2

        raise Refused, "--saves needs two save files, the first cartridge's and then the second's. " \
                       "It was given #{paths.size}. Write - for a cartridge with no save, for example --saves ours.sav -."
      end

      # A tape and a save are written after the whole playing, so a place that cannot be
      # written to is refused before a frame is played.
      def refuse_unwritable_file!(flag)
        path = options[flag] or return
        raise Refused, "#{flag_of(flag)} #{path} is a folder. Give the name of a file to write." if File.directory?(path)

        folder = File.dirname(File.expand_path(path))
        return if File.directory?(folder) && Cartridge::WriteAccess.new_file_in?(folder)

        raise Refused, "#{flag_of(flag)} #{path} cannot be written. The folder #{File.dirname(path)} is not there, " \
                       "or cannot be written to. Make the folder, then run this again."
      end

      def say_frames_and_moments(played, playing, cartridge)
        title = Tape.title_and_checksum_of(cartridge).first
        what = options[:tape] ? "the tape #{options[:tape]}" : playing.name.to_s.inspect
        say "Played #{played.frames} frames of #{what} on #{title}."
        say_moments(played.moments) { |frame| "frame #{frame}" }
        say "Wrote #{played.picture_files.size} pictures in #{options[:pictures_in]}." if options[:pictures_in]
      end

      # One line a moment, the names in a column, and after each whatever the block makes of
      # the frame or frames it was reached on.
      def say_moments(moments)
        width = moments.keys.map { |name| name.to_s.size }.max
        moments.each { |name, reached| say "  #{name.to_s.ljust(width)}  #{yield reached}" }
      end

      # The tape, and the tape written out for another emulator, which is the Advance's cartridge's
      # list of frames: that cartridge is built for it, and only then.
      def write_tapes(played, export_cartridge)
        say "Wrote the tape to #{played.tape.write(options[:write_tape])}." if options[:write_tape]
        return unless options[:write_mgba_script] || options[:write_bk2]

        cartridge = export_cartridge.call
        say "Wrote the mGBA script to #{played.tape.write_mgba_script(cartridge, options[:write_mgba_script])}." if options[:write_mgba_script]
        say "Wrote the BizHawk movie to #{played.tape.write_bizhawk_movie(cartridge, options[:write_bk2])}." if options[:write_bk2]
      end

      # Every setting that was given, as `compare` takes them from Ruby: each is the option of
      # the same name, and the ones a command line can only give as text are read here. One
      # that was not given is left out, so that what it is with nothing given stays the
      # library's to decide.
      def comparison_settings
        if options[:sprite_sizes] && !options[:ignoring_sprites]
          raise Refused, "--sprite-sizes was given without --ignoring-sprites. Add --ignoring-sprites, or remove --sprite-sizes."
        end

        said =Comparison.settings.to_h { |setting| [setting, options[setting]] }.compact
        said.to_h do |setting, written|
          [setting, case setting
                    when :ignoring_rectangles, :looking_at then written.map { |one| parse_rectangle(one, setting) }
                    when :layers, :forgiving_torn_frames_of, :skipping_still_frames_of, :passes_compared_at then written.to_sym
                    when :ignoring_frames then written.map { |one| parse_frame_stretch(one) }
                    when :ignoring_sprites then written && options[:sprite_sizes] ? parse_sprite_sizes(options[:sprite_sizes]) : written
                    when :readings then written.to_h { |one| parse_reading(one) }
                    when :by_passes then parse_pass_count(written)
                    when :comparing then written.map(&:to_sym)
                    when :same then written.to_sym
                    when :lead_ins then lead_ins_named(written)
                    when :saves then save_files_named(written)
                    when :starting_after then parse_start(written)
                    when :snapshots then SnapshotCache.new(written)
                    else written
                    end]
        end
      end

      def parse_rectangle(written, setting)
        numbers = written.split(",")
        return numbers.map(&:to_i) if numbers.size == 4 && numbers.all? { |number| number.match?(/\A\d+\z/) }

        flag = "--#{setting.to_s.tr('_', '-')}"
        raise Refused, "#{flag} #{written} is not a rectangle. Write it as X,Y,WIDTH,HEIGHT, for example #{flag} 0,128,240,32."
      end

      # --sprite-sizes as it is written on a command line: the two sizes of a Super Nintendo
      # cartridge's sprites, small then large, as WIDTHxHEIGHT with a comma between them.
      def parse_sprite_sizes(written)
        sizes = written.split(",").map { |size| size.match(/\A(\d+)x(\d+)\z/)&.captures&.map(&:to_i) }
        return sizes if sizes.size == 2 && sizes.all?

        raise Refused, "--sprite-sizes #{written} is not two sprite sizes. Write the two sizes, small then large, " \
                       "for example --sprite-sizes 8x8,16x16."
      end

      # A stretch as it is written on a command line: two ends with two dots between them,
      # or three to leave the last one out. An end is a frame number or a moment's name, and
      # either can be left off.
      def parse_frame_stretch(written)
        match = written.match(/\A(\w*)(\.{2,3})(\w*)\z/) or raise ArgumentError
        first, last = [match[1], match[3]].map { |text| parse_stretch_end(text) }
        Range.new(first, last, match[2].size == 3)
      rescue ArgumentError
        raise Refused, "--ignoring-frames #{written} is not a range. Write a range of frame numbers or of moments, " \
                       "for example --ignoring-frames 1..120 title..in_the_world."
      end

      # --starting-after as a command line writes it: a frame number, or a moment's name, with or
      # without the colon Ruby writes before one.
      def parse_start(written)
        name = written.delete_prefix(":")
        return name.match?(/\A\d+\z/) ? name.to_i : name.to_sym if name.match?(/\A\w+\z/)

        raise Refused, "--starting-after #{written} is not a frame. Give a frame number, 1 or more, or the name of a " \
                       "moment, for example --starting-after 300 or --starting-after at_the_door."
      end

      def parse_stretch_end(text)
        return nil if text.empty?

        text.match?(/\A\d+\z/) ? text.to_i : text.to_sym
      end

      # A reading as it is written on a command line, which can only be variables: a name
      # alone is the variable of that name on both, and after `=` it is one variable for
      # both, or two with a comma between them, the first cartridge's and the second's.
      def parse_reading(written)
        name, variables = written.split("=", 2)
        variables = (variables || name).split(",").map(&:to_sym)
        if name.to_s.empty? || variables.empty? || variables.size > 2
          raise Refused, "--readings #{written} is not a reading. Write NAME, or NAME=VARIABLE, or NAME=FIRST,SECOND, " \
                         "for example --readings steps hero_x=px,hx."
        end
        [name.to_sym, variables.one? ? variables.first : variables]
      end

      # A count of passes as it is written on a command line: `passes` is the game loop's own
      # count, as for `--in-passes`, and any other word a variable's name; two with a comma
      # between them are the first cartridge's and the second's.
      def parse_pass_count(written)
        counts = written.split(",").map { |one| one == "passes" ? true : one.to_sym }
        return counts.one? ? counts.first : counts if counts.size.between?(1, 2) && !written.end_with?(",")

        raise Refused, "--by-passes #{written} is not a count of passes. Write passes, or VARIABLE, or FIRST,SECOND, " \
                       "for example --by-passes passes or --by-passes ticks,passes."
      end

      # --- compare --sound ---

      # The two cartridges' heard sound compared on +presses+ (HeardComparison.play), both written
      # to --wav where it is given, and what was found said. Hands back the HeardComparison.
      def compare_sound(presses, first_file, second_file)
        @settings_with_flags = SOUND_SETTINGS + SETTINGS_SOUND_SHARES
        refuse_picture_flags_beside_sound!
        refuse_unwritable_file!(:wav)
        settings = sound_settings
        cartridges = [first_file, second_file].map { |file| cartridge_at(file) }
        compared = HeardComparison.play(presses, *cartridges, **settings)
        say "Wrote both sounds to #{compared.write_wav(options[:wav], layout: :in_turn)}." if options[:wav]
        say_sound_alike_or_different(compared)
        compared
      end

      # Every setting of a comparison of sound that was given, as HeardComparison.play takes it.
      def sound_settings
        said = (SOUND_SETTINGS + SETTINGS_SOUND_SHARES).to_h { |setting| [setting, options[setting]] }.compact
        said.to_h do |setting, written|
          [setting, case setting
                    when :hearing then hearing_named(written)
                    when :lead_ins then lead_ins_named(written)
                    when :starting_after then parse_start(written)
                    when :snapshots then SnapshotCache.new(written)
                    else written
                    end]
        end
      end

      # --hearing as a command line writes it: each cartridge's voices, the first's and then the
      # second's, with a comma between voices, or sound_effects.
      def hearing_named(written)
        unless written.size == 2
          raise Refused, "--hearing needs two lists of voices, the first cartridge's and then the second's. It was given " \
                         "#{written.size}. Put a comma between the voices of one cartridge, for example " \
                         "--hearing square1 square1,square2."
        end

        written.map do |voices|
          voices == HeardComparison::SOUND_EFFECTS.to_s ? HeardComparison::SOUND_EFFECTS : voices.split(",").map(&:to_sym)
        end
      end

      # A flag of a comparison of sound given without --sound would be quietly unused.
      def refuse_sound_flags_without_sound!
        said = (SOUND_SETTINGS + [:wav]).find { |flag| options[flag] } or return

        raise Refused, "#{flag_of(said)} is for a comparison of sound. To compare the sound, add --sound. To compare the " \
                       "picture, remove #{flag_of(said)}."
      end

      # A flag of a comparison of pictures given with --sound would be quietly unused.
      def refuse_picture_flags_beside_sound!
        said = (Comparison.settings - SETTINGS_SOUND_SHARES).find { |flag| options[flag] } or return

        raise Refused, "#{flag_of(said)} is for a comparison of pictures, and --sound compares the sound. Remove " \
                       "#{flag_of(said)}, or remove --sound."
      end

      def say_sound_alike_or_different(compared)
        if compared.alike?
          say "The two cartridges sound alike. #{format('%.1f', compared.first.samples.size.fdiv(compared.first.rate))} seconds were heard."
          (HeardReport.lag_lines(compared) + HeardReport.not_compared_lines(compared)).each { |line| say line }
        else
          say "The two cartridges sound different."
          HeardReport.difference_message(compared).each_line { |line| say "  #{line.chomp}" }
        end
      end

      def same_script? = options[:same] == "script"

      def say_drifts_or_agreement(result)
        if result.drift?
          result.drifts.each { |drift| say_drift(drift, result) }
        elsif same_script?
          say "The two cartridges agree at every named moment."
        else
          say "The two cartridges agree. #{result.frames} frames were played, and no frame drifted."
        end
        return unless same_script?

        say "The frame each cartridge reached each moment on:"
        say_moments(result.moments) { |ours, theirs| "first #{ours}, second #{theirs}" }
      end

      def say_drift(drift, result)
        if same_script?
          ours, theirs = result.moments.fetch(drift.moment)
          say "The two cartridges drifted at the moment #{drift.moment}: frame #{ours} on the first, frame #{theirs} on the second."
        else
          before = drift.moment ? " The moment named before it was #{drift.moment}." : ""
          say "The two cartridges drifted on frame #{drift.frame}.#{before}"
        end
        if drift.second_frame
          say "  #{"on pass #{drift.pass}: " if drift.pass}frame #{drift.frame} on the first, frame #{drift.second_frame} " \
              "on the second"
        end
        say "  what differed: #{drift.differed.join(', ')}"
        say "  it lasted to frame #{drift.last_frame} (#{HOW_A_DRIFT_ENDED.fetch(drift.ended)})" if drift.last_frame
        say "  report: #{drift.report}" if drift.report
      end

      HOW_A_DRIFT_ENDED = { back_in_step: "then the two were back in step", not_looked_at: "the next frame was not looked at",
                            tape_ran_out: "the last frame that was played" }.freeze
    end
  end
end
