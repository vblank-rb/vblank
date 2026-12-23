# frozen_string_literal: true

module VBlank
  module Diagnostics
    # What a project's film_settings.rb sets for its film files, read into a Folder for each folder
    # of films. It is plain Ruby, and these are the words it has besides:
    #
    #   # film_settings.rb, at the top of the project
    #   folder "games/door/films"            # where the film files are; films/ if none is named
    #   out "films-out"                      # where the videos go; .cache/films if none
    #   libs "lib", "test/support"           # folders a film can require from by bare name
    #   requires "my_game"                   # loaded before a film is made, not to list them
    #   side("ours") { MyGame.build_rom }    # a side of every film: a block, or
    #   side "retail", "baserom.gba"         # a cartridge's path
    #   shell { MyGame::GAME }               # a port whose shell every film shows (FilmShell)
    #   console :ps1                         # the console each game to build is built for
    #   lowering "ruby"                      # how each side is shown (FilmCartridge)
    #   sound "ours"                         # hear a side in every film (FilmSound)
    #
    # A repository of more than one game gives each folder a block of its own, and what is said
    # outside every block holds for all of them. In a block, `out`, `shell`, `console`, `lowering`
    # and `sound` replace the outside one; `libs`, `requires` and `side` are added to it.
    #
    #   requires "shared"
    #   folder "games/door/films" do
    #     requires "door_game"
    #     side("ours") { DoorGame.build_rom }
    #   end
    #
    # A block given to `side` or `shell` runs only when a film is made, after `libs` and `requires`,
    # so it can name the game's own constants.
    class FilmSettings
      # The file's name, and the folder of films where the file names none.
      FILE = "film_settings.rb"
      DEFAULT_FOLDER = "films"

      # The file's words, and what a mistake in it calls it (FilmFileError).
      WORDS = %w[folder out libs requires side shell console lowering sound].freeze
      KIND = "a settings file"

      # What the films in the folder +path+ get, +path+ as the settings file gives it.
      Folder = Data.define(:path, :out, :libs, :requires, :sides, :shell, :console, :lowering, :sound)

      # A file `requires` names, and the line of the settings file that names it.
      Requirement = Data.define(:name, :line)

      # A side to hear, as `sound` gives it, and where: the file and the line.
      Heard = Data.define(:setting, :path, :line)

      # What one block, or the top of the file, has said so far.
      Words = Struct.new(:out, :libs, :requires, :sides, :shell, :console, :lowering, :sound) do
        def self.none = new(nil, [], [], {}, nil, nil, nil, nil)

        # These words with +own+, a folder block's, over them.
        def with(own)
          Words.new(own.out || out, libs + own.libs, requires + own.requires, sides.merge(own.sides),
                    own.shell || shell, own.console || console, own.lowering || lowering, own.sound || sound)
        end
      end

      # The folders of the settings file at +path+, or the one folder films/ where there is no file.
      def self.folders(path)
        settings = new
        settings.evaluate_file(path) if File.file?(path)
        settings.folder_list
      end

      def initialize
        @top = Words.none
        @words = @top
        @folders = {}
      end

      def evaluate_file(path) = instance_eval(File.read(path), path.to_s, 1)

      # Each folder named, with the words of the whole file under its own, or films/ with those of
      # the whole file where none is named.
      def folder_list
        folders = @folders.empty? ? { DEFAULT_FOLDER => Words.none } : @folders
        folders.map do |path, own|
          words = @top.with(own)
          Folder.new(path: path, out: words.out, libs: words.libs, requires: words.requires, sides: words.sides,
                     shell: words.shell, console: words.console, lowering: words.lowering, sound: words.sound)
        end
      end

      # --- the words of the file ---

      def folder(path, &block)
        unless @words.equal?(@top)
          raise ArgumentError, "`folder #{path.to_s.inspect}` is inside another folder's block in #{FILE}. Move it " \
                               "outside the block."
        end
        own = @folders[path.to_s.delete_suffix("/")] ||= Words.none
        return unless block

        @words = own
        begin
          instance_eval(&block)
        ensure
          @words = @top
        end
      end

      def out(path) = @words.out = path.to_s

      def libs(*paths) = @words.libs += paths.flatten.map(&:to_s)

      def requires(*names)
        line = caller_locations(1, 1).first.lineno
        @words.requires += names.flatten.map { |name| Requirement.new(name: name.to_s, line: line) }
      end

      def side(label, cartridge = nil, &block)
        unless cartridge.nil? ^ block.nil?
          raise ArgumentError, "`side #{label.inspect}` in #{FILE} must have a label and a cartridge, or a label and " \
                               "a block: `side(\"ours\") { MyGame.build_rom }`."
        end
        @words.sides[label.to_s] = cartridge || block
      end

      def shell(&block)
        raise ArgumentError, "`shell` in #{FILE} takes a block that answers the port: `shell { MyGame::GAME }`." unless block

        @words.shell = block
      end

      # A console or a way to show a game that is not one is refused as it is named, so the
      # mistake has its line.
      def console(name) = @words.console = Console.named(name)

      def lowering(way)
        Playthroughs::CommandLine.shown_way_named(way)
        @words.lowering = way.to_s
      end

      def sound(heard)
        at = caller_locations(1, 1).first
        @words.sound = Heard.new(setting: heard, path: at.path, line: at.lineno)
      end
    end
  end
end
