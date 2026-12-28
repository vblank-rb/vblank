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
      # tools a project loads beside the game, and the constants the test class finds in the
      # modules it includes before it finds the game's.
      TEST_TOOL_CONSTANTS = %w[Minitest Rake Test LifecycleHooks RunningGame WaitFailed].freeze

      # The longest name a project takes. The names of its files are made from it.
      LONGEST_NAME_CHARACTERS = 100

      # The longest name a disk keeps for one file or folder.
      LONGEST_FILE_NAME_BYTES = 255

      # The consoles +text+ (--consoles) names: DEFAULT_CONSOLES when it is nil, and every console
      # for "all".
      def self.consoles_named(text)
        return DEFAULT_CONSOLES if text.nil?

        every = VBlank::Console.kits.map(&:name)
        names = text.split(",").map(&:strip).reject(&:empty?)
        return every if names == ["all"]
        if names.include?("all")
          raise Thor::Error, '"all" is every console there is, so write it alone: --consoles all'
        end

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

      # The script that plays the game with nobody at the controls. A Mac takes PLAY.rb and
      # play.rb for one file, so the name is compared without regard to case.
      def script_file = @name.casecmp?("play") ? "script.rb" : "play.rb"

      def test_file = "test/test_#{@name}.rb"

      # The game's title, as the cartridge holds it: 12 characters at most.
      def title = title_within(12)

      # The title on the screen. On a tiled screen its letters are sprites, and the Game Boy Color
      # shows ten sprites in a row.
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
        if agents
          files["AGENTS.md"] = render("AGENTS.md")
          files["CLAUDE.md"] = "@AGENTS.md\n"
        end
        files
      end

      # Whether the game is for a console that libmgba plays, so needs ruby-gba-emulator.
      def needs_mgba? = consoles.intersect?(%i[gba gbc])

      # The reference page of each of the game's consoles, as a path in the installed gem.
      def console_pages
        console_titles.map { |title| ".claude/dsl/#{title.downcase.tr(' ', '-')}.md" }
      end

      # The consoles of the game whose build draws no 3D place (Console::HardwareFeatures).
      def consoles_without_places
        drawing = Console::HardwareFeatures::TARGETS.select do |target|
          target.features.any? { |feature| feature.driven? && feature.verbs.include?(:draw_place) }
        end
        consoles - drawing.map(&:console)
      end

      # The consoles of the game besides the PlayStation that draw 3D places.
      def other_consoles_with_places = consoles - consoles_without_places - %i[ps1]

      # The console `vblank memory` can list, or nil.
      def memory_console
        consoles.find { |console| VBlank::Console.for(console).memory_listed? }
      end

      # The console `vblank compare` can compare, or nil.
      def compared_console
        consoles.find { |console| VBlank::Console.for(console).compared_side_by_side? }
      end

      # Where a copy of an earlier build of +console+ goes, to compare or film beside the game:
      # in the build folder, under a name that is never one a build writes, whatever the case,
      # since a game titled OLD builds old.gba.
      def old_build(console)
        ending = VBlank::Console.described(console).extension
        copy = "old#{ending}"
        name = built_files.any? { |file| file.casecmp?(copy) } ? "before#{ending}" : copy
        File.join(Cartridge::BuildFolder::NAME, name)
      end

      # The game file alone. +bundled+ is whether a Gemfile beside it makes its commands
      # `bundle exec` ones.
      def game_source(bundled:) = render("game.rb", bundle: bundled ? "bundle exec " : "")

      # The cartridge each console's build writes, as `vblank build` names it.
      def built_files = consoles.map { |console| built_file(console) }

      def built_file(console) = Cartridge::Game.filename_for(title, console: console, consoles: consoles)

      # Where `vblank build` writes the cartridge of +console+, from the project's folder.
      def built_path(console) = File.join(Cartridge::BuildFolder::NAME, built_file(console))

      # " --console gba" where a command that runs one cartridge needs to be told which.
      def console_flag(console = consoles.first) = consoles.size > 1 ? " --console #{console}" : ""

      def consoles_literal = "%i[#{consoles.join(' ')}]"

      def console_titles = titles_of(consoles)

      def titles_of(names) = names.map { |console| VBlank::Console.described(console).title }

      def in_words(words) = words.size == 1 ? words.first : "#{words[0...-1].join(', ')} and #{words.last}"

      # What to type after the files are written in +folder+.
      def next_steps(folder, single_file:)
        if single_file
          written = File.join(folder, game_file).delete_prefix("./")
          return "Wrote #{written}. Next:\n  vblank run #{shell_word(written)}\n  vblank build #{shell_word(written)}"
        end

        lines = ["Wrote #{written_folder(folder)}. Next:"]
        lines << "  cd #{shell_word(folder)}" unless File.expand_path(folder) == Dir.pwd
        lines.push("  bundle install", "  bundle exec vblank run #{game_file}",
                   "To make a video of the game: bundle exec vblank film #{game_file} --script #{script_file}")
        lines.join("\n")
      end

      # +word+ as a person types it in a shell. On Windows a name with a character no shell reads
      # apart goes bare, and most others in double quotes, which PowerShell, cmd and Git Bash all
      # read. PowerShell and Git Bash read a `$` or a backtick inside double quotes as more than a
      # character, so such a name goes in single quotes, which cmd does not read. A single quote
      # inside those is written twice, as PowerShell reads it and Git Bash does not.
      private def shell_word(word)
        return word.shellescape unless Gem.win_platform?
        return word if word.match?(%r{\A[\w./:-]+\z})

        word.match?(/[$`]/) ? "'#{word.gsub("'", "''")}'" : "\"#{word}\""
      end

      # Writes +files+ (path in +folder+ => text). A file that is there already is refused unless
      # +force+. Every file is checked before the first is written, so a refusal leaves no half of
      # a project. No other file is touched.
      def self.write(files, folder, force:)
        if folder.empty?
          raise Thor::Error, "--in needs a folder. To write in this folder, use: --in ."
        end

        refuse_folder_of_films!(folder)
        paths = files.keys.map { |path| File.join(folder, path) }
        refuse_links!(paths)
        refuse_folder_in_place_of_file!(paths)
        refuse_file_in_place_of_folder!(paths)
        refuse_overwrite!(paths.select { |path| File.exist?(path) }) unless force
        refuse_unwritable!(paths)
        paths.zip(files.values) { |path, text| write_file(path, text) }
      end

      # +path+ as a message names it.
      def self.shown_path(path) = path.delete_prefix("./")
      private_class_method :shown_path

      # Written byte for byte: a text file written on Windows gets line endings of its own, and
      # a project is the same files on every system.
      def self.write_file(path, text)
        FileUtils.mkdir_p(File.dirname(path))
        File.binwrite(path, text)
      rescue SystemCallError => e
        # The checks before the first file pass what only the disk can refuse, as a full one does.
        raise Thor::Error, "vblank new cannot write #{shown_path(path)}. #{e.class.new.message}."
      end
      private_class_method :write_file

      def self.refuse_folder_of_films!(folder)
        return unless File.basename(File.expand_path(folder)) == Diagnostics::FilmSettings::DEFAULT_FOLDER

        raise Thor::Error, "A folder named films holds film files, so vblank film cannot film a game in it. " \
                           "Name another folder with --in DIR."
      end
      private_class_method :refuse_folder_of_films!

      # A link where a file goes is refused: writing through it changes the file it leads to, or
      # makes one where it leads, which can be anywhere on the disk. A folder that is a link to a
      # folder is written in. A link to nothing where a folder goes is refused.
      def self.refuse_links!(paths)
        paths.each do |path|
          step = path
          until step == File.dirname(step)
            if File.symlink?(step) && (step == path || !File.exist?(step))
              raise Thor::Error, "#{shown_path(step)} is a link, and vblank new does not " \
                                 "write through it. Remove the link, or name another folder " \
                                 "with --in DIR."
            end
            step = File.dirname(step)
          end
        end
      end
      private_class_method :refuse_links!

      def self.refuse_folder_in_place_of_file!(paths)
        folder = paths.find { |path| File.directory?(path) } or return
        raise Thor::Error, "#{shown_path(folder)} is a folder, and vblank new writes a file " \
                           "there. Name another folder with --in DIR."
      end
      private_class_method :refuse_folder_in_place_of_file!

      def self.refuse_file_in_place_of_folder!(paths)
        paths.each do |path|
          parent = nearest_there(File.dirname(path))
          unless File.exist?(parent)
            raise Thor::Error, "vblank new cannot write #{shown_path(path)}, because there is " \
                               "no #{parent}. Name another folder with --in DIR."
          end
          next if File.directory?(parent)

          raise Thor::Error, "#{parent} is not a folder, so no folder can be made there. " \
                             "Name another folder with --in DIR."
        end
      end
      private_class_method :refuse_file_in_place_of_folder!

      # +path+, or the nearest folder above it that is there. A path on a drive that is not there, as
      # Windows can name, has none: then the last folder, which is above itself, is given.
      def self.nearest_there(path)
        path = File.dirname(path) until File.exist?(path) || path == File.dirname(path)
        path
      end
      private_class_method :nearest_there

      def self.refuse_overwrite!(there)
        return if there.empty?

        names = there.map { |path| shown_path(path) }
        names = names.size == 1 ? "#{names.first} is" : "#{names[0...-1].join(', ')} and #{names.last} are"
        raise Thor::Error, "#{names} there already. vblank new does not write over a file. " \
                           "To write over the files it writes, add --force."
      end
      private_class_method :refuse_overwrite!

      def self.refuse_unwritable!(paths)
        paths.each do |path|
          if path.split("/").any? { |part| part.bytesize > LONGEST_FILE_NAME_BYTES }
            raise Thor::Error, "vblank new cannot write #{shown_path(path)}. " \
                               "A name in it is too long for a disk."
          end

          # The file, or where it is not there yet, the folder it is made in.
          there = nearest_there(path)
          next if writable_path?(path, there)

          raise Thor::Error, "vblank new cannot write #{shown_path(path)}, because " \
                             "#{shown_path(there)} is locked against you. Change its " \
                             "permissions, or name another folder with --in DIR."
        end
      end
      private_class_method :refuse_unwritable!

      # Whether +path+ can be written, where +there+ is the nearest of it and the folders above it
      # that is there: the file itself, its folder, or a folder that a folder must be made in first.
      def self.writable_path?(path, there)
        return Cartridge::WriteAccess.file?(there) if there == path
        return Cartridge::WriteAccess.new_file_in?(there) if there == File.dirname(path)

        Cartridge::WriteAccess.new_folder_in?(there)
      end
      private_class_method :writable_path?

      private

      def refuse_unusable_name!(name)
        if name.length > LONGEST_NAME_CHARACTERS
          raise Thor::Error, "That name has #{name.length} characters. A name can have at most " \
                             "#{LONGEST_NAME_CHARACTERS}."
        end
        return if name.match?(/\A[A-Za-z0-9][A-Za-z0-9_-]*\z/)

        raise Thor::Error, "vblank new cannot make a game named #{name.inspect}. A name can have " \
                           "letters, digits, - and _. For example: vblank new my-game"
      end

      # +folder+ as the last words of `vblank new` name it.
      def written_folder(folder)
        return "the project in this folder" if File.expand_path(folder) == Dir.pwd

        %w[. ..].include?(File.basename(folder)) ? File.expand_path(folder) : folder
      end

      def render(template, bundle: "bundle exec ", agents: true)
        source = File.read(File.join(TEMPLATES, "#{template}.erb"), encoding: "UTF-8")
        ERB.new(source, trim_mode: "-").result_with_hash(project: self, bundle: bundle, agents: agents)
      end
    end
  end
end
