# frozen_string_literal: true

require "pathname"
require "prism"

module VBlank
  module Testing
    # The line a failed play prints to play the same presses again: `vblank run` on the game's file,
    # with the tape. It is printed as a command only where that plays the very game the test played,
    # pasted into the folder the tests were run in. Where it might not, the report says so instead.
    class ReplayCommand
      # A file that registers a smaller build of a game it declares, which `vblank run` then plays.
      SMALLER_BUILD_REGISTERED = /
        \b(with_features|with_settings|starting_with|leaving_out|slice)\b
        .*\.(write_if_main|register)\b
      /x

      TEST_FILE_NAME = /\A(test_.*|.*_test)\.rb\z/

      # A word every shell reads as it is written, and what no word between double quotes can hold
      # and be read the same by all of them.
      PLAIN_WORD = %r{\A[A-Za-z0-9_./:=-]+\z}
      UNQUOTABLE = /[$`\\!"%\r\n]/

      # What marks the top folder of a project.
      PROJECT_MARKS = %w[Rakefile Gemfile .git *.gemspec].freeze

      # What a file says of the games it declares and of the files it requires, each with where in
      # the file it is written.
      class GameFile < Prism::Visitor
        # A `VBlank.game` line: the title it gives (nil where that is not written as a String), and
        # whether it runs once, standing outside any method, block or loop.
        Declared = Data.define(:title, :once, :offset)

        # A `require` or `require_relative` of a written name: +beside+ for the second.
        Required = Data.define(:name, :beside, :offset)

        attr_reader :games, :requires

        def self.of(path) = new.tap { |found| Prism.parse(File.read(path)).value.accept(found) }

        def initialize
          super
          @games = []
          @requires = []
          @depth = 0
        end

        def visit_def_node(node) = inside { super }
        def visit_block_node(node) = inside { super }
        def visit_lambda_node(node) = inside { super }
        def visit_for_node(node) = inside { super }
        def visit_while_node(node) = inside { super }
        def visit_until_node(node) = inside { super }

        def visit_call_node(node)
          case node.name
          when :game then note_game(node) if %w[VBlank ::VBlank].include?(node.receiver&.slice)
          when :require, :require_relative then note_required(node) if [nil, "Kernel"].include?(node.receiver&.slice)
          end
          super
        end

        private

        def inside
          @depth += 1
          yield
        ensure
          @depth -= 1
        end

        def first_string(node)
          first = node.arguments&.arguments&.first
          first.unescaped if first.is_a?(Prism::StringNode)
        end

        def note_game(node)
          @games << Declared.new(title: first_string(node), once: @depth.zero?, offset: node.location.start_offset)
        end

        def note_required(node)
          name = first_string(node) or return
          @requires << Required.new(name: name, beside: node.name == :require_relative, offset: node.location.start_offset)
        end
      end

      # What loading a game's file brings with it: the file, and every project file it requires, in
      # the order Ruby loads them.
      class LoadedFiles
        # The folders Ruby must be given for the files required by name alone, from the folder the
        # tests run in: nil among them where more than one folder holds the name.
        attr_reader :load_folders

        # Whether a file loaded after the game's line declares a game, or registers a smaller
        # build: `vblank run` would then play that one.
        attr_reader :later_game

        def initialize(file, found, roots)
          @roots = roots
          @seen = {}
          @ruby_files = {}
          @load_folders = []
          @later_game = false
          walk(file, found, later: false, after: found.games.first.offset)
        end

        private

        # +later+ is whether this file is loaded after the game's line; +after+ is where in it that
        # line is, for the game's own file alone.
        def walk(file, found, later:, after: nil)
          @seen[file] = true
          @later_game ||= later && (!found.games.empty? || File.read(file).match?(SMALLER_BUILD_REGISTERED))
          found.requires.sort_by(&:offset).each do |required|
            behind = later || (!after.nil? && required.offset > after)
            paths_of(required, file).each do |path|
              walk(path, GameFile.of(path), later: behind) unless @seen[path]
            end
          end
        end

        def paths_of(required, from)
          return [beside(required.name, from)].compact if required.beside

          by_name(required.name)
        end

        def beside(name, from)
          path = File.expand_path(name, File.dirname(from))
          path = "#{path}.rb" unless path.end_with?(".rb")
          path if File.file?(path)
        end

        # The project's files a `require` of +name+ could load, noting the folder Ruby must be
        # given to find it. A path, and a name of the gem's, need none.
        def by_name(name)
          return [] if name.start_with?("/", ".") || name.match?(/\A[A-Za-z]:/)
          return [] if name == "vblank" || name.start_with?("vblank/")

          tail = "#{name.delete_suffix('.rb')}.rb"
          paths = @roots.flat_map { |root| files_ending(root, tail).map { File.join(root, _1) } }
                        .uniq.reject { |path| path.include?("/vendor/") }
          return [] if paths.empty?

          folders = paths.map { |path| path.delete_suffix("/#{tail}") }.uniq
          @load_folders |= [(folders.one? ? from_here(folders.first) : nil)]
          paths
        end

        # The Ruby files under +root+ whose path ends in +tail+. The tree is listed once: a game's
        # file and those it requires ask for many names, and a walk for each takes seconds, which
        # a test's writer waits for at every failure.
        def files_ending(root, tail)
          listed = (@ruby_files[root] ||= Dir.glob("**/*.rb", base: root))
          listed.select { |path| path == tail || path.end_with?("/#{tail}") }
        end

        def from_here(folder) = Pathname(folder).relative_path_from(Dir.pwd).to_s
      end

      # +program+ is the one the play played, and +save+ the file of the save it started from,
      # nil for none.
      def initialize(game, tape, program, save: nil)
        @game = game
        @tape = tape
        @program = program
        @save = save
      end

      # The line, or the lines where no command can be told.
      def to_s
        return smaller_build_words if smaller_build?

        set = settings_words
        set ? command(set) : unmade
      end

      private

      def bundle = ("bundle exec " if defined?(Bundler)).to_s

      # The words that play the presses again: the tape, the save they started from, and the
      # console, where the play was not as the game's first one.
      def press_words = ["--tape", quoted(@tape), *(["--save", quoted(@save)] if @save), *console_words]

      def console_words
        console = @program.console
        console && console != @game.consoles.first ? ["--console", console.to_s] : []
      end

      def unmade
        "Replay  The command line cannot make this build of the game, so there is no command. The presses are in\n" \
          "        #{@tape}#{"\n        and the save they started from is in #{@save}" if @save}"
      end

      # A build with features, starts or parts of its own: `--slice` makes it where it is a slice
      # the game names. Starts given by hand are all a command line cannot make.
      def smaller_build_words
        names = slice_names
        return command(["--slice", *names.map(&:to_s)]) if names

        options = @game.options
        set = settings_words
        return unmade if set.nil? || (options.features_built.nil? && options.left_out.empty?)

        "Replay  This is a smaller build of the game. Run `#{bundle}vblank run` on its file\n" \
          "        with the --slice that makes this build, and #{[*press_words, *set].join(' ')}"
      end

      # The names that `--slice` takes to make this build, or nil.
      def slice_names
        declared = @game.slices.keys
        silent = Cartridge::Slices::SILENT
        tried = declared.map { [_1] } + [[silent]] + declared.map { [_1, silent] }
        whole = @game.as_declared
        tried.find do |names|
          whole.slice(*names).builds_as?(@game)
        rescue ArgumentError
          false
        end
      end

      # The whole command, given the words that follow the tape, or the words for it where no file
      # can be named.
      def command(words)
        file = @game.declared_in
        found = game_in(file)
        loaded = LoadedFiles.new(file, found, [Dir.pwd, project_folder(file)].uniq) if found
        return untold(words) unless loaded && !loaded.later_game

        shown = file.delete_prefix("#{Dir.pwd}/")
        return untold(words) if shown.match?(UNQUOTABLE)

        tail = ["run", quoted(shown), *press_words, *words].join(" ")
        folders = loaded.load_folders
        return "Replay  #{bundle}vblank #{tail}" if folders.empty?

        load_path = folders.map { |folder| "-I #{folder && !folder.match?(UNQUOTABLE) ? quoted(folder) : 'FOLDER'}" }
        "Replay  The game's file needs the folders the tests load from. Give each to Ruby with -I:\n" \
          "        #{bundle}ruby #{load_path.join(' ')} -S vblank #{tail}"
      end

      def untold(words)
        "Replay  Run `#{bundle}vblank run` on the file that declares #{@game.title} alone, with:\n" \
          "        #{[*press_words, *words].join(' ')}"
      end

      # What the game's own file says, where `vblank run` on it can play this game: it declares
      # this game alone, on a line that runs once, registers no smaller build, and is no test
      # file, which `vblank run` would run. Nil otherwise.
      def game_in(file)
        return unless File.file?(file) && !File.basename(file).match?(TEST_FILE_NAME)
        return if File.read(file).match?(SMALLER_BUILD_REGISTERED)

        found = GameFile.of(file)
        only = found.games.first if found.games.one?
        found if only&.once && only.title == @game.title
      end

      # The top folder of the project +file+ is in, or its own folder where nothing marks one.
      def project_folder(file)
        folder = File.dirname(File.expand_path(file))
        each_above = Pathname(folder).ascend.map(&:to_s)
        each_above.find { |dir| PROJECT_MARKS.any? { |mark| !Dir.glob(mark, base: dir).empty? } } || folder
      end

      # The words of --set for the game's settings, none for a game given none, or nil where a
      # command line cannot give one of them back as it is.
      def settings_words
        settings = @game.settings
        return [] if settings.empty?
        return unless settings.all? { |name, value| given_back?(name, value) }

        words = settings.map { |name, value| "#{name}=#{value}" }
        ["--set", *words.map { |word| quoted(word) }] if words.none? { |word| word.match?(UNQUOTABLE) }
      rescue StandardError
        nil # a value that cannot say itself, or is no text of its kind
      end

      # Would `--set` give the game +value+ again, read as the game's own lines read it?
      def given_back?(name, value)
        @program.given_setting_kinds.fetch(name, []).all? do |kind|
          Builder::Settings.value_of_text(value.to_s, kind).eql?(value)
        end
      end

      def smaller_build?
        options = @game.options
        !options.features_built.nil? || !options.starts.empty? || !options.left_out.empty?
      end

      def quoted(word) = word.match?(PLAIN_WORD) ? word : "\"#{word}\""
    end
  end
end
