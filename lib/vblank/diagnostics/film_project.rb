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
      # file, looking no higher than the top of its repository, else +from+ itself, with its films
      # in films/.
      def self.find(from = Dir.pwd) = new(folder_of_settings(from) || File.realpath(from))

      # The project the film file at +path+ is in: the one of its folder (.find), or where there is
      # no settings file and it is in a films folder, the folder that holds films/.
      def self.of_film_file(path)
        folder = File.dirname(File.realpath(path))
        root = folder_of_settings(folder)
        root ||= File.dirname(folder) if File.basename(folder) == FilmSettings::DEFAULT_FOLDER
        new(root || folder)
      end

      # Whether the .rb file at +path+ can be a film file, so that settings are read for it. A game
      # file declares a game and names no `parts`, and filming one reads no settings file, unless it
      # is in a films folder.
      def self.can_be_film_file?(path)
        return true if File.basename(File.dirname(File.expand_path(path))) == FilmSettings::DEFAULT_FOLDER

        says_parts?(path) || !File.read(path).match?(/\bVBlank\.game\b/)
      end

      # Every film file says which frames it shows.
      def self.says_parts?(path) = File.read(path).match?(/^\s*parts\b/)

      def self.folder_of_settings(from)
        Pathname(File.realpath(from)).ascend do |folder|
          return folder.to_s if folder.join(FilmSettings::FILE).file?
          return nil if folder.join(".git").exist?
        end
        nil
      end
      private_class_method :folder_of_settings

      attr_reader :root, :folders

      # Mistakes in the project's files are told with their names from the folder the process is
      # in now (FilmFileError).
      def initialize(root)
        @root = root
        @typed_from = File.realpath(Dir.pwd)
        @folders = telling_mistakes(settings_path) { FilmSettings.folders(settings_path) }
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
        telling_mistakes(film.path, settings_path) do
          Dir.chdir(@root) do
            load_requirements(folder)
            plan = FilmScript.read(film.path, sides: folder.sides, console: console || folder.console,
                                              lowering: lowering || folder.lowering, shell: folder.shell,
                                              sound: folder.sound, sound_asked: sound)
            path = out || File.join(out_folder(folder), video_name(film))
            plan.make(path, search_path: search_path)
          end
        end
      end

      private def settings_path = File.join(@root, FilmSettings::FILE)

      # The block, which runs code of the project's files +paths+, its mistakes told with the file
      # and line.
      private def telling_mistakes(*paths, &block)
        FilmFileError.naming_file_and_line(paths, &block)
      rescue FilmFileError => e
        raise e.relative_to(@typed_from)
      end

      # NAME.mp4, or where another folder's film of that name is written to the same folder, with
      # this film's folder in front, so that neither video is written over the other.
      private def video_name(film)
        shared = named(film.name).any? { |other| other.path != film.path && other.folder.out == film.folder.out }
        return "#{film.name}.mp4" unless shared

        "#{film.folder.path.split('/').reject { |step| ['', '.', '..'].include?(step) }.join('-')}-#{film.name}.mp4"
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
        folder.requires.each do |needed|
          require needed.name
        rescue LoadError => e
          raise FilmFileError.new(settings_path, needed.line, "#{needed.name.inspect} cannot be loaded: #{e.message}. " \
                                                             "Check the name, and the folders `libs` names.")
        end
      end
    end
  end
end
