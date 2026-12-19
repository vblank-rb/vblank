# frozen_string_literal: true

require "rake"
require "rake/tasklib"

module VBlank
  module Diagnostics
    # A game's rake task for films: `rake film NAME=door` makes the film written in films/door.rb
    # (FilmScript) and writes it as an MP4 a person can watch without running anything. In the
    # game's Rakefile:
    #
    #   require "vblank/diagnostics/film_tasks"
    #
    #   VBlank::Diagnostics::FilmTasks.new do |t|
    #     t.films = "films"                            # where the film files are (the default)
    #     t.out = "films-out"                          # where the MP4s go; unset: .cache/films
    #     t.libs = %w[lib test/support]                # folders a film file can require from by bare name
    #     t.requires = %w[my_game]                     # what every film needs loaded first
    #     t.sides = { "ours" => -> { MyGame.build_rom },          # a built cartridge, or a path to one
    #                 "retail cartridge" => "baserom.gba" }
    #     t.console = :ps1                             # build each game for this console
    #     t.lowering = "ruby"                          # show each side this way (the emulator if unsaid)
    #     t.shell = -> { MyGame::GAME }                # a port whose shell every film shows (FilmShell)
    #     t.sound = "ours"                             # hear a side in every film (none if unsaid)
    #   end
    #
    # A side is a label (written over its pictures) and its cartridge: a path to a cartridge file,
    # a built cartridge, a game to build (MY_GAME, what `VBlank.game` hands back), or a lambda
    # answering any of them, called only when that film is made. Either side can be any cartridge,
    # so a game with no retail cartridge to set beside it films two builds of its own. A film file
    # can name sides of its own (FilmScript#side).
    #
    # Console and lowering. `rake film NAME=door CONSOLE=ps1 LOWERING=ruby` sets them for one film,
    # over what the Rakefile sets (an empty one sets nothing); a side the film file names with its own
    # keeps its own. The console is the one a game to build is built for (the first the game names
    # unless set); a built cartridge or a file is for one console already, and a side that names
    # another is refused. The lowering is how the game is shown: the cartridge in its console's
    # emulator unless set, or ruby, js, native or interpreter
    # (Playthroughs::CommandLine::SHOWN_WAYS), which play the game itself, so a cartridge file is
    # shown only in the emulator.
    #
    # SOUND. A film is silent unless something asks to hear it: `rake film NAME=door SOUND=ours` hears
    # that side, `SOUND=side_by_side` two sides one on each speaker, and `SOUND=in_turn` shows the film
    # once for each side, one heard each time (FilmSound). That is over the film file's `sound`, which is
    # over the Rakefile's #sound.
    #
    # A shell. A port made from an original (a game with a data_pack) sets #shell, the game or a
    # lambda answering it, and each film shows two sides before the others: "shell", the port's shell
    # from its first start, and "all-in-one", the same game built all-in-one, on the same pass
    # (FilmShell). A film file with `start_from :game` counts its frames from the shell's game's
    # first frame, so it comes out alike on any machine; without it, from the shell's menu.
    #
    # The task loads the library, the game's code and the film only when it runs, so defining it
    # costs a Rakefile nothing, and it starts no test framework. Making a film needs ImageMagick and
    # ffmpeg; nothing else a game does needs either, and a missing one stops the task saying what
    # to install.
    class FilmTasks < Rake::TaskLib
      KEEP_FILMS_DAYS = 90
      KEEP_FILMS_MEGABYTES = 4096

      attr_accessor :name, :films, :libs, :requires, :sides, :console, :lowering, :shell, :sound

      # +env+ is where a person's cache settings are read (Cartridge::KeptFolder); for tests.
      def initialize(name = :film, env: ENV)
        super()
        @name = name
        @env = env
        @films = "films"
        @out = nil
        @libs = []
        @requires = []
        @sides = {}
        @console = nil
        @lowering = nil
        @shell = nil
        @sound = nil
        yield self if block_given?
        define_film_task
      end

      # Where the MP4s go: the folder the Rakefile named (+out=+), which is the person's own and
      # is never cleared, or else `.cache/films` of the repository, a kept folder that clears
      # itself (Cartridge::KeptFolder): films unused for KEEP_FILMS_DAYS go, and the oldest past
      # KEEP_FILMS_MEGABYTES. A person sets VBLANK_CACHE_FILMS_DAYS, `_MB` or `_PATH` to change
      # them.
      def out
        @out || Cartridge::KeptFolder.for("films", matching: "*.mp4", path: ".cache/films",
                                                   adopt: true, days: KEEP_FILMS_DAYS,
                                                   megabytes: KEEP_FILMS_MEGABYTES, env: @env).path
      end

      attr_writer :out

      # The names of the films there are, from the files in #films.
      def film_names = Dir[File.join(films, "*.rb")].map { |path| File.basename(path, ".rb") }.sort

      # Make the film +film_name+ and answer the MP4's path. +search_path+ is where ImageMagick and
      # ffmpeg are looked for (see Film.make). +console+ and +lowering+ are what each side is opened
      # with unless it sets its own: the Rakefile's unless set. +sound+ is which side is heard
      # (Film.make's +sound:+), over the film file's; nil leaves the film file's, or the Rakefile's.
      def make_film(film_name, search_path: ENV.fetch("PATH", ""), console: self.console, lowering: self.lowering,
                    sound: nil)
        refuse_unknown_film!(film_name)
        load_game
        plan = FilmScript.read(File.join(films, "#{film_name}.rb"), sides: sides, console: console, lowering: lowering,
                                                                     shell: shell, sound: self.sound)
        plan = plan.with(sound: sound_named(sound)) if sound
        plan.make(File.join(out, "#{film_name}.mp4"), search_path: search_path)
      end

      private

      def define_film_task
        desc "Make a film as an MP4 in #{@out || '.cache/films'} " \
             "(NAME=<a film in #{films}/>; " \
             "CONSOLE=<gba, gbc, snes, genesis or " \
             "ps1> builds the game for that console; LOWERING=<emulator, ruby, js, native or interpreter> shows it " \
             "that way, the cartridge in its emulator if unsaid; SOUND=<a side's label, side_by_side or in_turn> " \
             "puts sound in the film)"
        task(name) do
          # Must stay outside the rescue: it can stop the task before the library is loaded, and the
          # rescue names a class the library defines, which raises NameError when the stop meets it.
          refuse_unknown_film!(ENV.fetch("NAME", nil))
          begin
            path = make_film(ENV.fetch("NAME", nil), console: setting_from_environment("CONSOLE") || console,
                                                     lowering: setting_from_environment("LOWERING") || lowering,
                                                     sound: setting_from_environment("SOUND"))
            puts "The film is at #{path}."
          rescue Film::MissingTool => e
            abort e.message
          end
        end
      end

      # What the command line gives for +key+, or nil where it gives nothing: `CONSOLE=` empty is unset,
      # and leaves the Rakefile's.
      def setting_from_environment(key)
        value = ENV.fetch(key, nil)
        value unless value.nil? || value.empty?
      end

      # A sound setting as Film.make takes it: `side_by_side` and `in_turn` written as words on a
      # command line are FilmSound's settings, and any other word is a side's label.
      def sound_named(sound)
        setting = FilmSound::SETTINGS.find { |known| known.to_s == sound.to_s }
        setting || sound.to_s
      end

      def load_game
        libs.reverse_each { |lib| $LOAD_PATH.unshift(File.expand_path(lib)) unless $LOAD_PATH.include?(File.expand_path(lib)) }
        require_relative "../../vblank"
        requires.each { |path| require path }
      end

      def refuse_unknown_film!(film_name)
        names = film_names
        if names.empty?
          abort "There are no films in #{films}. A film is a .rb file in that folder that says which frames to show: " \
                "`parts 1..90`."
        end
        listed = "The films in #{films} are: #{names.join(', ')}."
        abort "Say which film to make: `rake #{name} NAME=#{names.first}`. #{listed}" if film_name.to_s.empty?
        abort "There is no film called #{film_name}. #{listed}" unless names.include?(film_name)
      end
    end
  end
end
