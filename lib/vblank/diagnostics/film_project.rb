# frozen_string_literal: true

module VBlank
  module Diagnostics
    # A project's films: the folder its film_settings.rb is in (FilmSettings), the films in each
    # folder that file names, and the making of one as an MP4. `vblank film` is this module's
    # caller.
    #
    #   project = FilmProject.find
    #   project.films.map(&:name)                  #=> ["door", "walk"]
    #   project.make(project.named("door").first)  #=> ".../.cache/films/door.mp4"
    #
    # The films a project keeps are made from its own folder, the one the settings file is in, so a
    # relative path in the settings or a film file is read from there, wherever the command was
    # typed.
    class FilmProject
      KEEP_FILMS_DAYS = 90
      KEEP_FILMS_MEGABYTES = 4096

      # A film file: its name, its full path, and the folder of films it is in
      # (FilmSettings::Folder).
      FilmFile = Data.define(:name, :path, :folder)

      # The project of the folder +from+: the nearest folder at or above it that holds the settings
      # file, else +from+ itself, with its films in films/.
      def self.find(from = Dir.pwd)
        start = Pathname(File.realpath(from))
        root = start.ascend.find { |dir| dir.join(FilmSettings::FILE).file? } || start
        new(root.to_s)
      end

      attr_reader :root, :folders

      def initialize(root)
        @root = root
        @folders = FilmSettings.folders(File.join(root, FilmSettings::FILE))
      end

      # Every film, folder by folder in the order the settings name them, each folder's by name.
      def films
        @folders.flat_map do |folder|
          Dir[File.join(File.expand_path(folder.path, @root), "*.rb")].sort.map do |path|
            FilmFile.new(name: File.basename(path, ".rb"), path: path, folder: folder)
          end
        end
      end

      # The films called +name+: none, one, or one for each folder that has it.
      def named(name) = films.select { |film| film.name == name }

      # The film whose file is at +path+ (from the folder the process is in), or nil where +path+ is
      # no file of a films folder.
      def film_at(path)
        return nil unless File.file?(path)

        full = File.realpath(path)
        films.find { |film| File.realpath(film.path) == full }
      end

      # Make +film+ (a FilmFile) and hand back the path of its MP4. +out+ is that path (from the
      # folder the process is in), else NAME.mp4 in the folder the settings name, else in
      # .cache/films. +console+ and +lowering+ are what each side is opened with unless it sets its
      # own, over the settings'; +sound+ is which side is heard, over the film file's: a side's
      # label, "side_by_side", "in_turn", or FilmSound::EVERY_SIDE. +search_path+ is where
      # ImageMagick and ffmpeg are looked for (see Film.make).
      def make(film, out: nil, console: nil, lowering: nil, sound: nil, search_path: ENV.fetch("PATH", ""))
        out &&= File.expand_path(out)
        folder = film.folder
        Dir.chdir(@root) do
          load_requirements(folder)
          plan = FilmScript.read(film.path, sides: folder.sides, console: console || folder.console,
                                            lowering: lowering || folder.lowering, shell: folder.shell, sound: folder.sound)
          plan = plan.with(sound: FilmSound.setting_named(sound, plan.side_openers.keys)) if sound
          path = out || File.join(out_folder(folder), "#{film.name}.mp4")
          plan.make(path, search_path: search_path)
        end
      end

      # Where the MP4s of +folder+ go: the folder the settings name, which is the person's own and
      # is never cleared, or else .cache/films of the project, a kept folder that clears itself
      # (Cartridge::KeptFolder): films unused for KEEP_FILMS_DAYS go, and the oldest past
      # KEEP_FILMS_MEGABYTES. A person sets VBLANK_CACHE_FILMS_DAYS, `_MB` or `_PATH` to change
      # them.
      private def out_folder(folder)
        return File.expand_path(folder.out, @root) if folder.out

        Cartridge::KeptFolder.for("films", matching: "*.mp4", path: ".cache/films", adopt: true,
                                           days: KEEP_FILMS_DAYS, megabytes: KEEP_FILMS_MEGABYTES).path
      end

      private def load_requirements(folder)
        folder.libs.reverse_each do |lib|
          full = File.expand_path(lib, @root)
          $LOAD_PATH.unshift(full) unless $LOAD_PATH.include?(full)
        end
        folder.requires.each { |name| require name }
      end
    end
  end
end
