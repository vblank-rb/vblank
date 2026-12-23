# frozen_string_literal: true

require "erb"
require "fileutils"

module VBlank
  class CLI < Thor
    # The project `vblank new NAME` writes: a small game that runs on every console it names, its
    # test, what builds and tests it, a script that plays it, and pages for a person and for their
    # AI. Each file is a template in templates/. With `single_file`, the game alone.
    #
    # It renders text and writes files. It runs no other program, git least of all.
    class NewProject
      # The consoles of a new game unless --consoles names others. Two, so the game is laid out
      # from the screen it is given from the start. Each console more is one more to build, test
      # and fit the game to.
      DEFAULT_CONSOLES = %i[gba gbc].freeze

      TEMPLATES = VBlank.root.join("lib/vblank/cli/templates").to_s.freeze

      # Constants a game's constant must not take the place of, besides Ruby's own: the test
      # tools a project loads beside the game.
      TEST_TOOL_CONSTANTS = %w[Minitest Rake Test].freeze

      # The consoles +text+ (--consoles) names: DEFAULT_CONSOLES when it is nil, and every console
      # for "all".
      def self.consoles_named(text)
        return DEFAULT_CONSOLES if text.nil?

        every = VBlank::Console.kits.map(&:name)
        names = text.split(",").map(&:strip).reject(&:empty?)
        return every if names == ["all"]

        unknown = names.find { |name| !every.include?(name.to_sym) }
        if unknown || names.empty?
          said = unknown ? "There is no console named #{unknown.inspect}." : "--consoles names no console."
          raise Thor::Error, "#{said} Name #{every.join(', ')} or all, with commas between them."
        end

        names.map(&:to_sym).uniq
      end

      # +name+ is the game's, the name of its file without the ending.
      def initialize(name, consoles:)
        refuse_unusable_name!(name)
        @name = name
        @consoles = consoles
      end

      attr_reader :consoles

      def game_file = "#{@name}.rb"

      # The script that plays the game with nobody at the controls.
      def script_file = @name == "play" ? "script.rb" : "play.rb"

      def test_file = "test/test_#{@name}.rb"

      # The game's title, as the cartridge holds it: 12 characters at most.
      def title = title_within(12)

      # The title on the screen. Each letter there is a sprite on a tiled screen, and the Game Boy
      # Color shows ten in a row.
      def screen_title = title_within(10)

      # The name in capitals, as many of its words as +length+ characters hold, or its first word
      # cut to that.
      private def title_within(length)
        words = @name.upcase.split(/[^A-Z0-9]+/).reject(&:empty?)
        return "GAME" if words.empty?

        fitting = words.size.downto(1).lazy.map { |count| words.first(count).join(" ") }.find { |text| text.size <= length }
        fitting || words.first[0, length]
      end

      # The name of the Ruby constant that holds the game.
      def constant
        constant = CLI.constantize(@name)
        taken = Object.const_defined?(constant) || TEST_TOOL_CONSTANTS.include?(constant)
        taken ? "#{constant}Game" : constant
      end

      # Each file of the whole project, by its path in the project's folder. Without +agents+ there
      # are no notes for an AI.
      def files(agents: true)
        files = {
          game_file => game_source(bundled: true),
          "Gemfile" => render("Gemfile"),
          "Rakefile" => render("Rakefile"),
          test_file => render("test.rb"),
          script_file => render("play.rb"),
          "README.md" => render("README.md", agents: agents),
          ".gitignore" => render("gitignore")
        }
        files.merge!("AGENTS.md" => render("AGENTS.md"), "CLAUDE.md" => "@AGENTS.md\n") if agents
        files
      end

      # Whether the game is for a console that libmgba plays, so needs ruby-gba-emulator.
      def needs_mgba? = consoles.intersect?(%i[gba gbc])

      # The reference page of each of the game's consoles, as a path in the installed gem.
      def console_pages
        console_titles.map { |title| ".claude/dsl/#{title.downcase.tr(' ', '-')}.md" }
      end

      # The console `vblank memory` can list, or nil: it cannot list the memory of DOS.
      def memory_console = consoles.find { |console| console != :dos }

      # The console `vblank compare` can compare, or nil.
      def compared_console
        consoles.find { |console| VBlank::Console.for(console).compared_side_by_side? }
      end

      # A copy of an earlier build of +console+, to compare or film beside the game.
      def old_build(console) = "old#{VBlank::Console.described(console).extension}"

      # The game file alone. +bundled+ is whether a Gemfile beside it makes its commands
      # `bundle exec` ones.
      def game_source(bundled:) = render("game.rb", bundle: bundled ? "bundle exec " : "")

      # The cartridge each console's build writes, as `vblank build` names it.
      def built_files = consoles.map { |console| built_file(console) }

      def built_file(console) = Cartridge::Game.filename_for(title, console: console, consoles: consoles)

      # " --console gba" where a command that runs one cartridge needs to be told which.
      def console_flag(console = consoles.first) = consoles.size > 1 ? " --console #{console}" : ""

      def consoles_literal = "%i[#{consoles.join(' ')}]"

      def console_titles = consoles.map { |console| VBlank::Console.described(console).title }

      def in_words(words) = words.size == 1 ? words.first : "#{words[0...-1].join(', ')} and #{words.last}"

      # What to type after the files are written in +folder+.
      def next_steps(folder, single_file:)
        if single_file
          written = File.join(folder, game_file).delete_prefix("./")
          return "Wrote #{written}. Next:\n  vblank run #{written.shellescape}\n  vblank build #{written.shellescape}"
        end

        lines = ["Wrote #{folder}. Next:"]
        lines << "  cd #{folder.shellescape}" unless File.expand_path(folder) == Dir.pwd
        lines.push("  bundle install", "  bundle exec vblank run #{game_file}",
                   "To make a video of the game: bundle exec vblank film #{game_file} --script #{script_file}")
        lines.join("\n")
      end

      # Writes +files+ (path in +folder+ => text). A file that is there already is refused unless
      # +force+, and nothing is written when one is. No other file is touched.
      def self.write(files, folder, force:)
        refuse_folder_of_films!(folder)
        paths = files.keys.map { |path| File.join(folder, path) }
        refuse_folder_in_place_of_file!(paths)
        refuse_file_in_place_of_folder!(paths)
        refuse_overwrite!(paths.select { |path| File.exist?(path) }) unless force
        paths.zip(files.values) do |path, text|
          FileUtils.mkdir_p(File.dirname(path))
          File.write(path, text)
        end
      end

      def self.refuse_folder_of_films!(folder)
        return unless File.basename(File.expand_path(folder)) == Diagnostics::FilmSettings::DEFAULT_FOLDER

        raise Thor::Error, "A folder named films holds film files, so vblank film cannot film a game in it. " \
                           "Name another folder with --in DIR."
      end
      private_class_method :refuse_folder_of_films!

      def self.refuse_folder_in_place_of_file!(paths)
        folder = paths.find { |path| File.directory?(path) } or return
        raise Thor::Error, "#{folder.delete_prefix('./')} is a folder, and vblank new writes a file there. " \
                           "Name another folder with --in DIR."
      end
      private_class_method :refuse_folder_in_place_of_file!

      def self.refuse_file_in_place_of_folder!(paths)
        paths.each do |path|
          parent = File.dirname(path)
          parent = File.dirname(parent) until File.exist?(parent)
          next if File.directory?(parent)

          raise Thor::Error, "#{parent} is a file, so no folder can be made there. " \
                             "Name another folder with --in DIR."
        end
      end
      private_class_method :refuse_file_in_place_of_folder!

      def self.refuse_overwrite!(there)
        return if there.empty?

        names = there.map { |path| path.delete_prefix("./") }
        names = names.size == 1 ? "#{names.first} is" : "#{names[0...-1].join(', ')} and #{names.last} are"
        raise Thor::Error, "#{names} there already. vblank new does not write over a file. " \
                           "To write over the files it writes, add --force."
      end
      private_class_method :refuse_overwrite!

      private

      def refuse_unusable_name!(name)
        return if name.match?(/\A[A-Za-z0-9][A-Za-z0-9_-]*\z/)

        raise Thor::Error, "vblank new cannot make a game named #{name.inspect}. A name can have " \
                           "letters, digits, - and _. For example: vblank new my-game"
      end

      def render(template, bundle: "bundle exec ", agents: true)
        source = File.read(File.join(TEMPLATES, "#{template}.erb"), encoding: "UTF-8")
        ERB.new(source, trim_mode: "-").result_with_hash(project: self, bundle: bundle, agents: agents)
      end
    end
  end
end
