# frozen_string_literal: true

require "digest"
require "json"
require "rbconfig"
require "tmpdir"

module VBlank
  module Live
    # What a build read, recorded as it read it, so a game written out by an earlier build can be
    # played again only while everything it was built from is as it was (WrittenGames). Nothing is
    # guessed: the build's own reads are watched while it runs (#recording), and each is asked again
    # (#current?).
    #
    # It records three kinds of thing:
    #
    #   a path    a file read, or a file or folder asked about (whether it is there, its size), or a
    #             folder listed; kept as the path's state then: a file's digest, a folder's names,
    #             or that nothing is there. The system's temporary folder, asked about and not
    #             listed, is kept as being there
    #   a glob    a Dir.glob or Dir[] and what it found
    #   a setting an environment variable read, and its value then; or the whole environment
    #             (ENV.to_h, ENV.each), kept as a digest of every variable
    #
    # The Ruby files the build loaded (require, load) are paths too. A path inside VBlank's own
    # library or Ruby's standard library is left out: the library's key and Ruby's version stand
    # for those (WrittenGames).
    #
    # ### What is VBlank's own is no input
    #
    # A build writes what it learns into caches of VBlank's own (RubyCompiler::KnownSeed,
    # Original::PackCache), and reads them on the next build. They change nothing about what is
    # built, and a record of their reads would be out of date as the first build ends, so the next
    # launch of an unchanged game would build it again. Each cache reads and keeps its own files
    # unrecorded (.unrecorded). Only those reads are left out: a file of the game's in the same
    # folder is an input like any other. The temporary folder a build of VBlank's writes in and
    # reads back is named where it is made (.leave_out).
    #
    # A temporary folder the game makes is not left out, since the game can fill it from files no
    # Ruby read sees (a program it runs). Such a folder can outlive the build, its copy as it was,
    # so a record that holds a file read in the system's temporary folder, not one of a game kept
    # there (+game_folder+), is never current. The first such read is told (+on_temporary_read+).
    #
    # A thread that is noting a read, or runs unrecorded, records nothing; other threads of the
    # build record as ever.
    #
    # How the reads are seen: the methods Ruby reads files, folders and the environment with are
    # wrapped (PATH_METHODS and the modules after it), each noting what it was asked and then doing
    # what it always does. Only the main Ractor records; a build runs on it.
    #
    # A read made outside Ruby is seen only through .note_read. A child process (ImageMagick decoding
    # a picture) or C code opening a file itself reads past every wrapped method, so the library
    # calls BuildInputs.note_read(path) wherever it hands a file to one (Graphics::Image::Adapters::
    # ImageMagick). A new place that does must call it too, or an edit to that file plays the old game.
    class BuildInputs
      # A glob as the build made it, and the paths it found.
      Glob = Data.define(:patterns, :flags, :base, :found)

      # The methods that take the path they read first, wrapped while recording, by the object they
      # are called on. Dir's globs (GlobNoting), the environment's reads (SettingNoting) and a file
      # opened for reading (FileOpenNoting) are wrapped too.
      PATH_METHODS = Ractor.make_shareable(
        {
          IO => %i[read binread readlines foreach],
          File => %i[exist? file? directory? size size? zero? empty? mtime stat lstat ftype readable? symlink?],
          Dir => %i[exist?]
        }
      )
      # The methods that list the folder they are handed, wrapped as PATH_METHODS are.
      LISTING_METHODS = Ractor.make_shareable({ Dir => %i[children entries each_child foreach empty?] })

      QUIET = :vblank_build_inputs_quiet # Thread variable: true while the thread records nothing
      FOLDER = "folder"                  # The state of a folder, and all of it where it was not listed

      class << self
        # The recording under way, or nil: read only on the main Ractor.
        attr_reader :under_way

        # A BuildInputs of what the block read as it ran. Where +game_folder+ is given, a file read
        # in the system's temporary folder and not under it makes the record never current, and
        # +on_temporary_read+, where given, is called with the first one's path.
        def recording(game_folder: nil, on_temporary_read: nil)
          recorder = new(game_folder: game_folder, on_temporary_read: on_temporary_read, loaded_before: $LOADED_FEATURES.dup)
          wrap_read_methods
          @under_way = recorder
          yield
          recorder.note_loaded_features
          recorder
        ensure
          @under_way = nil
        end

        # The recording under way when this is the main Ractor, else nil.
        def recorder_here = (under_way if Ractor.current.equal?(Ractor.main))

        # The file at +path+ is read by something no wrapped method sees (a child process, C code):
        # recorded as a read, when a recording is under way. Does nothing otherwise.
        def note_read(path) = recorder_here&.note_path(path)

        # Runs the block with nothing this thread reads in it recorded: VBlank reading what is its
        # own, which is no input of the build.
        def unrecorded
          before = Thread.current.thread_variable_get(QUIET)
          Thread.current.thread_variable_set(QUIET, true)
          yield
        ensure
          Thread.current.thread_variable_set(QUIET, before)
        end

        # Nothing read in +folder+, a temporary folder VBlank made and reads back, is an input of
        # the build under way.
        def leave_out(folder) = recorder_here&.leave_out(folder)

        # A BuildInputs as #to_plain wrote it.
        def from_plain(plain)
          new(paths: plain.fetch("paths"), settings: plain.fetch("settings"), temporary_file: plain["temporary_file"],
              globs: plain.fetch("globs").map { |glob| Glob.new(**glob.transform_keys(&:to_sym)) })
        end

        private

        # The read methods wrapped, once for the process. A wrapped method does nothing new while no
        # recording is under way.
        def wrap_read_methods
          return if @wrapped

          @wrapped = true
          PATH_METHODS.each { |owner, names| owner.singleton_class.prepend(path_noting(names)) }
          LISTING_METHODS.each { |owner, names| owner.singleton_class.prepend(path_noting(names, listed: true)) }
          Dir.singleton_class.prepend(GlobNoting)
          ENV.singleton_class.prepend(SettingNoting)
          ENV.singleton_class.prepend(EnvironmentNoting)
          File.prepend(FileOpenNoting)
          Dir.prepend(FolderOpenNoting)
          Kernel.prepend(LoadNoting)
          Prism.singleton_class.prepend(path_noting(%i[parse_file])) if defined?(Prism)
        end
      end

      def initialize(paths: {}, globs: [], settings: {}, temporary_file: nil, game_folder: nil, on_temporary_read: nil, loaded_before: [])
        @paths = paths
        @globs = globs
        @settings = settings
        @left_out = [VBlank.root.join("lib").to_s, RbConfig::CONFIG["rubylibdir"]].compact.map { |root| File.join(root, "") }
        @left_out_folders = []
        @temporary_file = temporary_file
        @game_folder = game_folder && File.join(File.expand_path(game_folder), "")
        @on_temporary_read = on_temporary_read
        @temporary_folder = File.expand_path(Dir.tmpdir)
        @loaded_before = loaded_before
      end

      # The paths read, each to its state then; the globs made; the settings read, each to its value.
      attr_reader :paths, :globs, :settings

      # Whether everything the build read is as it was: each path in the same state, each glob
      # finding the same, each setting the same value, and no temporary file of the game's read.
      def current? = first_change.nil?

      # The first thing read that is not as it was, in words ("lib/sizes.rb changed"), or nil.
      def first_change
        return "the build read the temporary file #{@temporary_file}" if @temporary_file

        BuildInputs.unrecorded { changed_path || changed_folder_listing || changed_setting }
      end

      def to_plain
        { "paths" => @paths, "globs" => @globs.map { |glob| glob.to_h.transform_keys(&:to_s) }, "settings" => @settings,
          "temporary_file" => @temporary_file }
      end

      # --- noting, as the wrapped methods do ---

      # Notes the Ruby files loaded since the recording began.
      def note_loaded_features = ($LOADED_FEATURES - @loaded_before).each { |path| note_path(path) }

      # +listed+ is whether the names in +path+, a folder, were read.
      def note_path(path, listed: false)
        return if quiet?
        return unless path.is_a?(String) || path.respond_to?(:to_path)

        full = File.expand_path(path.to_s)
        return if recorded?(full, listed) || in_left_out_folder?(full)
        return if @left_out.any? { |root| full.start_with?(root) }

        BuildInputs.unrecorded do
          state = path_state(full, listed)
          @paths[full] = state
          note_temporary_read(full, state)
        end
      end

      def leave_out(folder)
        @left_out_folders |= [File.expand_path(folder)]
        @paths.delete_if { |path, _state| in_left_out_folder?(path) }
        @globs.delete_if { |glob| glob.patterns.all? { |pattern| in_left_out_folder?(File.expand_path(pattern, glob.base)) } }
      end

      def note_glob(patterns, flags, base, found)
        return if quiet? || Array(patterns).all? { |pattern| in_left_out_folder?(File.expand_path(pattern.to_s, base || Dir.pwd)) }

        @globs << Glob.new(patterns: Array(patterns).map(&:to_s), flags: flags, base: File.expand_path(base || Dir.pwd),
                           found: found.sort)
      end

      def note_setting(name)
        return if quiet? || @settings.key?(name.to_s)

        BuildInputs.unrecorded { @settings[name.to_s] = ENV.to_h[name.to_s] }
      end

      def note_whole_environment
        return if quiet? || @settings.key?(WHOLE_ENVIRONMENT)

        BuildInputs.unrecorded { @settings[WHOLE_ENVIRONMENT] = environment_digest(ENV.to_h) }
      end

      # The name the whole environment is kept under among the settings: no variable's name can be
      # empty.
      WHOLE_ENVIRONMENT = ""

      private

      def quiet? = Thread.current.thread_variable_get(QUIET)

      # A folder recorded as asked about is recorded again when it is listed.
      def recorded?(path, listed) = @paths.key?(path) && !(listed && @paths[path] == FOLDER)

      # The first file read in the system's temporary folder, not one of a game kept there: what it
      # was made from can change while it stays as it is, or is gone by the next start.
      def note_temporary_read(path, state)
        return if @temporary_file || !@game_folder || !state.start_with?("file ")
        return unless path.start_with?(File.join(@temporary_folder, "")) && !path.start_with?(@game_folder)

        @temporary_file = path
        @on_temporary_read&.call(path)
      end

      def changed_path
        path, = @paths.find { |each, state| path_state(each, state != FOLDER) != state }
        "#{path} changed" if path
      end

      def changed_folder_listing
        glob = @globs.find { |each| glob_found(each) != each.found }
        "the files that match #{Array(glob.patterns).join(', ')} changed" if glob
      end

      def changed_setting
        environment = ENV.to_h
        name, = @settings.find { |each, value| (each == WHOLE_ENVIRONMENT ? environment_digest(environment) : environment[each]) != value }
        return unless name

        name == WHOLE_ENVIRONMENT ? "the environment changed" : "the environment variable #{name} changed"
      end

      def in_left_out_folder?(path) = @left_out_folders.any? { |folder| path == folder || path.start_with?(File.join(folder, "")) }

      def environment_digest(environment) = Digest::SHA256.hexdigest(JSON.generate(environment.sort))

      # A file's digest, or "none", or FOLDER and a digest of the names in it: what was done after
      # a question about a folder can turn on them. The system's temporary folder is FOLDER alone
      # unless it was +listed+, since it is asked about to make one in it, and other programs
      # change its names at any time.
      def path_state(path, listed)
        if File.file?(path) then "file #{Digest::SHA256.file(path).hexdigest}"
        elsif !File.directory?(path) then "none"
        elsif path == @temporary_folder && !listed then FOLDER
        else "#{FOLDER} #{Digest::SHA256.hexdigest(Dir.children(path).sort.join("\0"))}"
        end
      end

      def glob_found(glob) = Dir.glob(glob.patterns, glob.flags, base: glob.base).sort

      # The wrappers are written as plain methods (module_eval of their text, never define_method
      # with a block): a method made from a block can be called only from the Ractor that made it,
      # and every Ractor in the process reads files through these.
      #
      # A module whose methods take the path they read first, one for each of +names+.
      def self.path_noting(names, listed: false)
        Module.new.tap do |wrapper|
          names.each do |name|
            wrapper.module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
              def #{name}(path, *, **, &)
                ::VBlank::Live::BuildInputs.recorder_here&.note_path(path, listed: #{listed})
                super
              end
            RUBY
          end
        end
      end

      # Wraps Dir.glob and Dir[]: what was found is noted, and handed to a block where one was given.
      module GlobNoting
        def glob(patterns, flags = 0, base: nil, **options, &block)
          flags = options.delete(:flags) || flags # given by name or in its place, it is one setting
          found = super(patterns, flags, base: base, **options)
          ::VBlank::Live::BuildInputs.recorder_here&.note_glob(patterns, flags, base, found)
          return found unless block

          found.each(&block)
          nil
        end

        def [](*patterns, base: nil, **options)
          found = super
          ::VBlank::Live::BuildInputs.recorder_here&.note_glob(patterns, 0, base, found)
          found
        end
      end

      # Wraps the environment's reads.
      module SettingNoting
        %i[[] fetch key? include? has_key? member?].each do |name|
          module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(key, *, &)
              ::VBlank::Live::BuildInputs.recorder_here&.note_setting(key)
              super
            end
          RUBY
        end
      end

      # Wraps the environment's reads of every variable at once, and of several named ones.
      module EnvironmentNoting
        %i[to_h to_hash to_a each each_pair each_key each_value keys values select filter reject].each do |name|
          module_eval(<<~RUBY, __FILE__, __LINE__ + 1)
            def #{name}(*, &)
              ::VBlank::Live::BuildInputs.recorder_here&.note_whole_environment
              super
            end
          RUBY
        end

        def values_at(*names)
          names.each { |name| ::VBlank::Live::BuildInputs.recorder_here&.note_setting(name) }
          super
        end

        def slice(*names)
          names.each { |name| ::VBlank::Live::BuildInputs.recorder_here&.note_setting(name) }
          super
        end
      end

      # The modules above that stand in front of `ENV`. Each calls `super` whatever it notes, which
      # RubyCompiler::MachineReads relies on.
      ENV_NOTING = [SettingNoting, EnvironmentNoting].freeze

      # Notes a folder opened (Dir.new, Dir.open), which is then listed.
      module FolderOpenNoting
        def initialize(path, *, **)
          ::VBlank::Live::BuildInputs.recorder_here&.note_path(path, listed: true)
          super
        end
      end

      # Notes a Ruby file loaded with Kernel#load, which $LOADED_FEATURES does not list.
      module LoadNoting
        private

        def load(path, *)
          ::VBlank::Live::BuildInputs.recorder_here&.note_path(path)
          super
        end
      end

      # Notes a file opened for reading (File.open, File.new, Kernel#open of a path).
      module FileOpenNoting
        def initialize(path, *rest, **options, &block)
          BuildInputs.recorder_here&.note_path(path) if FileOpenNoting.reading?(rest.first || options[:mode] || "r")
          super
        end

        # Whether a file opened with +mode+ (text such as "rb", or File's flags) is only read.
        def self.reading?(mode)
          return mode.start_with?("r") && !mode.include?("+") if mode.is_a?(String)

          mode.is_a?(Integer) && (mode & (File::WRONLY | File::RDWR)).zero?
        end
      end
    end
  end
end
