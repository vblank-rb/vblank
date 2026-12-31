# frozen_string_literal: true

require "thor"
require "shellwords"
require_relative "../vblank"
require_relative "cli/new_project"  # What `vblank new` writes
require_relative "live/window_menu" # The names the menu's headings have, for the help

module VBlank
  # Thor is required here and in bin/vblank only — never by the library — so
  # building a ROM in code or in a test does not depend on it.
  #
  # The help is written out by hand, one page a command, beside the options it explains. Thor can
  # make a help page from each option's own line, and what it makes is one line an option, as
  # wide as the longest, with every option of every format in one list and the explaining in a
  # paragraph after. Nobody reads that. A page here is what a person wants first, the commands
  # they came to type, and then the options in groups, short, in 80 columns. The class refuses to
  # load if a page leaves out an option its command takes (#refuse_undocumented_options!), so a
  # new option cannot go unexplained.
  class CLI < Thor
    # Without this, Thor reports a failed command but still exits 0.
    def self.exit_on_failure?
      true
    end

    # How `compare` ends. It ends with 1 when the two cartridges drift, the way `diff` does
    # when two files differ. Thor ends every command it stops with 1 as well, which would
    # leave another program unable to tell a drift from a file name spelled wrong. So a
    # `compare` that could not be made ends with 2, and every other command keeps Thor's 1.
    DRIFTED = 1
    NOT_COMPARED = 2

    # What --console takes: every console a game can name.
    CONSOLES = VBlank::Console::DESCRIPTIONS.keys.map(&:to_s).freeze

    # The words that ask for help, wherever on the line they are.
    HELP_FLAGS = %w[--help -h].freeze

    # Each command's help page, by the command's name: filled as each command is declared
    # below, and frozen after the last.
    HELP_PAGES = {}

    def self.help_page(command, text)
      HELP_PAGES[command] = text.freeze
    end

    # A command whose name Thor keeps for itself, and the method that does it: Thor will not let
    # a command be a method called `run`, so `vblank run` is mapped onto one of another name.
    COMMAND_METHODS = { "run" => "run_game" }.freeze
    map COMMAND_METHODS.transform_values(&:to_sym)

    # The name of the method that does the command a person types as +name+.
    def self.method_for(name) = COMMAND_METHODS.fetch(name, name)

    # Thor's command for the command a person types as +name+.
    def self.command_named(name) = all_commands.fetch(method_for(name))

    # A CamelCase Ruby constant name from an arbitrary string (a file name, a game
    # title) — "PONG" -> "Pong", "grid-cursor" -> "GridCursor". Falls back to "Game"
    # for a string with nothing constant-safe in it (all punctuation, a leading digit).
    def self.constantize(str)
      const = str.to_s.split(/[^a-zA-Z0-9]+/).map(&:capitalize).join
      const.match?(/\A[A-Z]/) ? const : "Game"
    end

    def self.start(given_args = ARGV, config = {})
      refuse_play!(given_args)
      args = route_help_flags(given_args)
      args = checked_args(args) unless args.first == "help"
      super(args, config.merge(debug: true))
    rescue Thor::Error => e
      raise if ENV["THOR_DEBUG"] == "1"

      # Thor raises exactly this class, and none of its kinds, when a command is given too few
      # words or too many; its kinds (a value an option does not take) say something worth keeping.
      warn(e.instance_of?(Thor::InvocationError) ? wrong_words_message(args) : e.message)
      exit(failure_status(given_args.first))
    rescue VBlank::Diagnostics::Emulator::Missing, VBlank::Original::CopyError => e
      # Any command that plays a cartridge can find no emulator, and any that builds a port can find
      # its copy of the original missing or wrong. The words say what to do.
      raise if ENV["THOR_DEBUG"] == "1"

      warn(e.message)
      exit(failure_status(given_args.first))
    rescue NameError => e
      # A misspelled name in a game file shows when the game is built, whichever command builds it.
      mistake = VBlank::Messages::SourceError.of_name_error(e)
      raise if mistake.nil? || ENV["THOR_DEBUG"] == "1"

      warn(mistake.message)
      exit(failure_status(given_args.first))
    end

    # The exit status of +command+ when it could not do what it was asked.
    def self.failure_status(command) = command == "compare" ? NOT_COMPARED : 1

    # There is no `vblank play`. It played a script or a tape on the cartridge, in the emulator, while
    # `vblank run` played the game as Ruby with a person at the controls. Nothing in the two names
    # showed which ran the game how, and a bot was run on the emulator by somebody sure it was Ruby.
    # Now `vblank run` plays a game either way, so the old name is refused with the line to write
    # instead, as is `vblank help play`.
    def self.refuse_play!(args)
      words = args.first == "help" ? args.drop(1) : args
      return unless words.first == "play"

      given = words.drop(1).reject { |word| HELP_FLAGS.include?(word) }
      said = "There is no vblank play now. One command plays a game: vblank run. With --tape or --script, " \
             "nobody is at the controls."
      if given.any? { |word| cartridge_word?(word) }
        raise Thor::Error, "#{said}\n\n#{NO_CARTRIDGE}"
      end

      raise Thor::Error, "#{said} Write:\n  #{['vblank', 'run', *given].join(' ')}" unless given.empty?

      raise Thor::Error, "#{said} Run vblank run --help to see how."
    end

    # A word of a `vblank play` line that is about a cartridge: a cartridge file, a save to write,
    # or the emulator.
    def self.cartridge_word?(word)
      return true if %w[--write-save emulator --on=emulator].include?(word)
      return true if word.start_with?("--write-save=")

      VBlank::Console.kits.any? { |kit| ends_in?(word, kit.description.extension) }
    end

    # Whether the file +name+ has +ending+, whatever its case: a Mac takes BIRD.GBA and bird.gba
    # for one file.
    def self.ends_in?(name, ending) = name.downcase.end_with?(ending)

    # Why `vblank run` takes no cartridge, and how a console is reached instead.
    NO_CARTRIDGE = <<~TEXT.chomp
      vblank run runs the game file itself, as Ruby unless --on says another way.
      It does not play a cartridge. So it takes no cartridge file and no --on
      emulator, and it does not write a save file. To play a tape on a console,
      write the tape for an emulator, then open that file in the emulator:
        vblank run game.rb --tape t.tape --write-mgba-script t.lua   for mGBA
        vblank run game.rb --tape t.tape --write-bk2 t.bk2           for BizHawk
    TEXT

    # `vblank`, `vblank --help` and `vblank build --help` become `vblank help` and
    # `vblank help build`. Thor would take the --help after a command for an argument, and
    # build would go looking for a game file of that name. A word after `--` is never a flag.
    def self.route_help_flags(args)
      asked = args.take_while { |word| word != "--" }
      return ["help"] if asked.empty? || HELP_FLAGS.include?(asked.first)
      return ["help", asked.first] if asked.intersect?(HELP_FLAGS)

      args
    end

    # The list of commands: `vblank help`, and `vblank help help`.
    def self.help(_shell, _subcommand = false)
      $stdout.print COMMAND_LIST
    end

    # One command's page: `vblank help build`.
    def self.command_help(_shell, name)
      return help(nil) if name == "help"
      raise Thor::Error, no_command_message(name) unless HELP_PAGES.key?(name)

      $stdout.print HELP_PAGES.fetch(name)
    end

    def self.no_command_message(name)
      meant = DidYouMean::SpellChecker.new(dictionary: HELP_PAGES.keys).correct(name).first
      "There is no command \"#{name}\".#{" Did you mean #{meant}?" if meant} The commands are: " \
        "#{HELP_PAGES.keys.join(', ')}. Run vblank --help to see what each one does."
    end

    # What a command and its options say, checked before Thor sees them, and given back with each
    # option's value joined to it (-o out.gba becomes --output=out.gba). Thor hands an option it
    # does not know to the command as a word, so a misspelled --format became a file name, or was
    # dropped without a word and a cartridge built where a web page was asked for; it takes an
    # option given no value for its own name, so -o alone wrote a file called "output"; and it
    # takes a value that starts with a dash for an option.
    def self.checked_args(args)
      name = args.first
      raise Thor::Error, no_command_message(name) unless HELP_PAGES.key?(name)

      options = options_by_switch(command_named(name))
      words = args.drop(1)
      checked = [name]
      lists = {}
      until words.empty?
        word = words.shift
        if word == "--"
          checked.push(word, *words)
          break
        end
        unless switch?(word)
          checked << word
          next
        end

        switch, value = word.split("=", 2)
        switch = switch.tr("_", "-")
        option = options[switch] or refuse_unknown_option!(args, word, switch, options.keys)
        # An option that takes several words (--set, --keys) may be written more than once, and
        # Thor keeps only the last: --set floors=1 --set ammo=90 dropped floors=1 without a word.
        # So each writing's words join one list, which goes to Thor once, where the option was
        # first written: the option stands in `checked` for its list until the end. A --set that
        # names a setting twice keeps the later value, as one --set does.
        if option.type == :array
          checked << option unless lists.key?(option)
          (lists[option] ||= []).concat([value].compact, take_list_words!(words))
          next
        end
        if value || option.boolean? || option.lazy_default
          checked << word
          next
        end

        given = words.first
        if given.nil? || options.key?(given.split("=", 2).first)
          raise Thor::Error, "#{switch} needs a value. Write it as: #{switch} #{option.banner}. " \
                             "Run vblank #{name} --help to see the options."
        end
        checked << "#{option.switch_name}=#{words.shift}"
      end
      checked.flat_map { |part| part.is_a?(Thor::Option) ? [part.switch_name, *lists.fetch(part)] : [part] }
    end

    # Removes and returns the words at the front of +words+ that an option taking several words
    # takes: every word up to the next option or `--`, as Thor would.
    def self.take_list_words!(words)
      taken = []
      taken << words.shift while words.first && words.first != "--" && !switch?(words.first)
      taken
    end

    # A word written the way an option is: one or two dashes, then a letter.
    def self.switch?(word) = word.match?(/\A--?[a-zA-Z]/)

    # Every way a command's options can be written, and the option each one is: --format, -o,
    # and --no-stats and --skip-stats for an option that is on or off.
    def self.options_by_switch(command)
      command.options.values.each_with_object({}) do |option, found|
        plain = option.switch_name
        found[plain] = option
        option.aliases.each { |short| found[short] = option }
        next unless option.boolean?

        found["--no-#{plain.delete_prefix('--')}"] = option
        found["--skip-#{plain.delete_prefix('--')}"] = option
      end
    end

    # Other names people reach for, for what a build makes, and the option that asks for it.
    NATIVE = ["--format=native", "a program for this computer"].freeze
    WEB = ["--format=web", "a web page"].freeze
    CARTRIDGE = [nil, "a cartridge for each console the game names"].freeze
    FORMAT_FLAGS = {
      "--native" => NATIVE, "--desktop" => NATIVE, "--web" => WEB, "--html" => WEB,
      "--cartridge" => CARTRIDGE, "--rom" => CARTRIDGE,
      # --gba, --gbc and one for every other console: its cartridge alone.
      **VBlank::Console.kits.to_h { |kit| ["--#{kit.name}", ["--console=#{kit.name}", "the #{kit.title}'s cartridge alone"]] }
    }.freeze

    def self.refuse_unknown_option!(args, word, switch, known)
      name = args.first
      said = "vblank #{name} has no option #{switch}."
      raise Thor::Error, "#{said} #{switch} is for a cartridge.\n\n#{NO_CARTRIDGE}" if name == "run" && cartridge_word?(switch)
      if name == "build" && FORMAT_FLAGS.key?(switch)
        option, what = FORMAT_FLAGS.fetch(switch)
        line = ["vblank", *args].filter_map { |part| part == word ? option : part }.join(" ")
        raise Thor::Error, "#{said} To build #{what}, write:\n  #{line}"
      end

      meant = DidYouMean::SpellChecker.new(dictionary: known).correct(switch).first
      said += " Did you mean #{meant}?" if meant
      said += " To choose what is built, use --format game, native or web." if name == "build"
      raise Thor::Error, "#{said} Run vblank #{name} --help to see the options."
    end

    # A command given too few words, or too many: how it is written, in place of Thor's
    # "was called with arguments". The usual way to get there is an option that takes several
    # words (--set, --keys) written before the game file, which it then takes as one of them, so
    # that is said, with the line put right.
    def self.wrong_words_message(args)
      name = args.first
      command = command_named(name)
      # A part of the usage in brackets is one word that can be left out, whatever it can be.
      usage = command.usage.split(" ", 2).last.to_s
      wanted = usage.start_with?("[") ? [usage.delete("[]")] : usage.split
      plain = wanted.size == 1 ? "one #{wanted.first}" : wanted.join(" and ")
      said = "vblank #{name} takes #{plain}. Write it as: vblank #{command.usage} [options]."
      taken = words_taken_by_lists(args, command, wanted.size)
      if taken
        list, words = taken
        line = ["vblank", name, *words, *(args.drop(1) - words)].join(" ")
        said = "#{list} took #{words.join(' ')}, since it takes every word after it. Put #{plain} first:\n  #{line}"
      end
      "#{said}\nRun vblank #{name} --help to see more."
    end

    # The option that takes several words and the words it took that were meant for the command,
    # when that is what happened; nil otherwise.
    def self.words_taken_by_lists(args, command, wanted)
      lists = command.options.values.select { |option| option.type == :array }.map(&:switch_name)
      at = args.index { |word| lists.include?(word) } or return nil
      before = args[1...at].reject { |word| switch?(word) }
      missing = wanted - before.size
      run = args.drop(at + 1).take_while { |word| !switch?(word) }
      return nil unless missing.positive? && run.size > missing

      [args[at], run.last(missing)]
    end

    # A page that leaves out an option its command takes stops the program loading, so the
    # tests catch it the first time anything runs the command. An option counts as explained
    # where its whole name is on the page: --save is not explained by --save-file.
    def self.refuse_undocumented_options!
      HELP_PAGES.each do |name, page|
        missing = command_named(name).options.values.map(&:switch_name).reject do |switch|
          page.match?(/(?<![\w-])#{Regexp.escape(switch)}(?![\w-])/)
        end
        raise "The help page for vblank #{name} does not explain #{missing.join(', ')}." unless missing.empty?
      end
      # help and tree are Thor's own: help prints these pages, and tree is refused as a command
      # that is not there.
      undescribed = all_commands.keys - HELP_PAGES.keys.map { |name| method_for(name) } - %w[help tree]
      raise "These commands have no help page: #{undescribed.join(', ')}." unless undescribed.empty?
    end

    COMMAND_LIST = <<~TEXT
      Usage: vblank COMMAND [options]

      Make a game:
        vblank new NAME              Start a new project, with a small example
                                       game to replace with your own.
        vblank build GAME_FILE       Build a cartridge for each console, a
                                       program for this computer, or a web page.
        vblank slices GAME_FILE      List the slices: smaller builds of the game
                                       that you name, to work on one part.
        vblank preview GAME_FILE     Play the game in a browser. Reload the page
                                       to build it again.
        vblank run GAME_FILE         Play the game in a window, as Ruby with
                                       YJIT. With --tape or --script, nobody is
                                       at the controls.
        vblank film GAME             Make an MP4 video of the game as it plays,
                                       for somebody who will not run it.

      Play with others:
        vblank bot BOT_FILE          Join a match as a player that is a Ruby script.

      Check a game:
        vblank profile GAME_FILE     Run the game and report what it costs.
        vblank memory GAME_FILE      List what the game keeps in each memory and
                                       how many bytes it takes.
        vblank compare FIRST SECOND  Play two games on the same presses and say
                                       where their screens differ.
        vblank inspect ROM_FILE      Print a .gba's header and first instructions.
        vblank approve               See each new or changed picture of your
                                       tests, and approve it.

      Run vblank COMMAND --help to see a command's options.
    TEXT

    # The consoles, as the help pages name them, from the kits (Console::KITS): every console a game
    # can be for is offered wherever a command takes --console, with nothing to add here for one.
    CONSOLE_NAMES = VBlank::Console.kits.map { |kit| kit.name.to_s }.freeze
    # "gba, gbc or snes"
    CONSOLE_CHOICES = "#{CONSOLE_NAMES[0...-1].join(', ')} or #{CONSOLE_NAMES.last}".freeze
    # A line for each console: its name, the console, and the ending of its cartridge's file.
    CONSOLE_NAME_WIDTH = VBlank::Console.kits.map { |kit| kit.name.to_s.length }.max + 2
    CONSOLE_LINES = VBlank::Console.kits.map do |kit|
      "  #{kit.name.to_s.ljust(CONSOLE_NAME_WIDTH)}the #{kit.title}, a #{kit.description.extension}"
    end.join("\n").freeze
    # The consoles whose cartridges `compare` can line up side by side
    # (Console::Kit#compared_side_by_side?), and how a sentence says them.
    COMPARED = VBlank::Console.kits.select(&:compared_side_by_side?).freeze
    COMPARED_TITLES = [COMPARED[0...-1].map(&:title).join(", "), COMPARED.last.title].reject(&:empty?).join(" and ").freeze
    COMPARED_NAMES = COMPARED.map(&:name).freeze

    # The words for --set, the same on every command that takes it.
    SET = "--set NAME=VALUE ...     Values for the game's `setting` lines."

    # The words for --slice, the same on every command that takes it.
    SLICE = <<~WORDS.chomp
      --slice NAME ...         Build only this slice of the game, one the game
                               names in slices:. Give several to build them
                               together. vblank slices GAME_FILE lists them.
                               Default: the whole game.
    WORDS

    # The words for the buttons --keys holds.
    BUTTONS = VBlank::IR::Buttons::NAMES.join(" ")

    # The words for what to press, the same on `run` and `compare`.
    PRESSES = <<~TEXT.chomp
      --script PATH            The script file.
      --playthrough NAME       Which playthrough, when the script has several.
      --tape PATH              Play this tape, in place of a script.
    TEXT

    desc "build GAME_FILE", "Build a cartridge for each console, a program for this computer, or a web page"
    help_page "build", <<~TEXT
      Usage: vblank build GAME_FILE [--format game|native|web] [options]

      Build the game in GAME_FILE, a Ruby file with this in it:

        VBlank.game "NAME", consoles: %i[gba gbc] do
          # ...the game...
        end

      consoles: names the consoles the game is for. The build makes a cartridge
      for each, named from the game's title:

      #{CONSOLE_LINES}

      The build writes what it makes in a folder called build, beside GAME_FILE.
      VBlank never deletes anything there, because an emulator keeps a game's
      save beside its cartridge.

      If one console's cartridge cannot be built, the build still writes the
      others, says why, and ends as a failure.

      A game for more than one console must lay itself out from `screen_width`
      and `screen_height`, since the screens are not the same size. The build
      says what each console shows differently and what it cannot do.

      Examples:
        vblank build game.rb                    a .gba cartridge, and a .gbc if
                                                  the game is for the Color too
        vblank build game.rb --console gbc      the Game Boy Color cartridge alone
        vblank build game.rb --format=native    a program for this computer
        vblank build game.rb --format=web       a web page that plays the game
        vblank build game.rb --format=ruby      one Ruby file that plays the game
        vblank build game.rb -o roms/pong.gba   a cartridge, written to roms/
        vblank build game.rb --set floors=3     with `setting :floors` as 3

      Put GAME_FILE before --set and --keys: they take every word after them.

      Options:
        -o, --output PATH        Where to write what is built, in place of the
                                 build folder. PATH is one file, so a game for
                                 two consoles needs --console too.
        --format FORMAT          game, ir, native, ruby or web. Default: game.
        --console NAME           #{CONSOLE_CHOICES}:
                                 build that console's cartridge alone.
                                 Default: one for each console the game
                                 names. With --format native, web or ruby:
                                 the console to make the game as.
                                 Default: the first one the game names.
        --variant NAME           The chip on the cartridge, such as superfx
                                 for a Super Nintendo cartridge with a Super
                                 FX 2; color_screen for a Game Boy Color game
                                 shown in a border on the Advance; for DOS,
                                 sixteen_bit (a 16-bit program) or mode_x (the
                                 320x240 screen); or none.
                                 Default: what the game names
                                 in variants:. A game for more than one
                                 console needs --console too.
        --pack-at-start          With --format native, web or ruby: leave the
                                 game's data pack out. The game reads the pack
                                 from a file as it starts (a program takes
                                 --data-pack PATH). A cartridge cannot do this.
        --shell                  With --format ruby, web or native: build the
                                 game as a shell, with none of the original's
                                 data in it. The first time it is played, a
                                 menu asks for the player's copy of the
                                 original (Load ROM). The shell checks it,
                                 makes the data pack from it, and keeps the
                                 pack. After that, the game starts at once.
                                 With native, the output is a folder.
        --unpack-workers N       With --shell and --format web: the page makes
                                 the data pack on N cores where the game cuts
                                 its unpacking in pieces. Default: every core
                                 of the player's computer. The page's address
                                 can ask for another number:
                                 page.html?unpack-workers=2.
        #{SET}
        #{SLICE}

      Measuring (see vblank profile --help):
        --stats                  Say how far packing shrank the pictures and
                                 sounds, and what is kept in quick memory. The
                                 Advance's cartridge only.
        --dump-arm[=NAME]        List the machine code of the Advance's
                                 cartridge: every routine, or only the one
                                 called NAME. For work on VBlank itself.
        --profile                Run the cartridge and report what it costs.
        --scene NAME             Profile this scene. Turns on --profile.
        --keys BUTTON ...        Profile with these buttons held. Turns on
                                 --profile. The buttons are:
                                 #{BUTTONS}

      --format native, a program for this computer:
        --target COMPUTER        windows, linux or linux-arm. Default: this
                                 computer. Not tested on those systems.
        --strip                  Leave the debugging data out. The file is
                                 smaller, and a crash report says much less.
        --bios                   Use the player's own BIOS file for the
                                 console. The program plays the console's
                                 start-up before the game. The build is slower,
                                 because it makes the cartridge too. If the
                                 player has no BIOS file, the game starts at
                                 once. Not every console can use one yet.
        Needs zig 0.17. Run the program with --help to see its keys and options.

      --format web, a web page:
        --js KIND                page, module or script. Default: page.
                                 page: one HTML file that plays the game.
                                 module: an ES module that exports createGame.
                                 script: a script that puts createGame on
                                 window.VBlank.
        --global NAME            With --js script: its name on window.VBlank.
                                 Default: the file's name.
        --template FILE          An .html.erb file with <%= game %> in it, to
                                 make the page from.
        --data WHERE             inline or separate. Default: inline.
                                 separate: the game's big tables go in a .data
                                 file beside the page, which must be served.

      --format ruby, one Ruby file: the game as Ruby, with the window that vblank
        run plays it in. To play it, run `ruby` with the file's name. It needs
        Ruby, the gem `fiddle` and SDL3. It does not need VBlank, the game's
        files or its pictures, so you can copy it to another computer.

      --format ir prints the game's IR as Ruby, for work on VBlank itself. It is
        the IR that the Advance's cartridge is made from, so the game must name
        gba in consoles:.

      A program, a web page and a Ruby file are made from the game as one
      console plays it: with its buttons, its sound and its clock. The screen
      is that console's, unless the game asks for a size of its own with
      `screen :bitmap, size: [320, 200]`. Then the program, the page and the
      Ruby file get that size, and each cartridge keeps its console's screen.
    TEXT
    option :output, aliases: "-o", banner: "PATH"
    option :format, banner: "NAME", default: "game"
    option :console, banner: "NAME", enum: CONSOLES
    option :variant, banner: "NAME"
    option :profile, type: :boolean, default: false
    option :stats, type: :boolean, default: false
    option :dump_arm, banner: "NAME", lazy_default: ""
    option :scene, banner: "NAME"
    option :keys, type: :array, banner: "BUTTON", default: []
    option :set, type: :array, banner: "NAME=VALUE", default: []
    option :slice, type: :array, banner: "NAME", default: []
    option :target, banner: "COMPUTER"
    option :strip, type: :boolean, default: false
    option :bios, type: :boolean, default: false
    option :template, banner: "FILE"
    option :js, default: "page", enum: %w[page module script]
    option :global, banner: "NAME"
    option :data, default: "inline", enum: %w[inline separate]
    option :pack_at_start, type: :boolean, default: false
    option :shell, type: :boolean, default: false
    option :unpack_workers, type: :numeric, banner: "N"
    def build(game_file)
      refuse_web_options_out_of_place!
      refuse_unpack_workers_out_of_place!
      refuse_data_pack_options_on_cartridge!
      VBlank::Cartridge::BuildYJIT.enable
      recording_build_inputs(game_file) do
        case options[:format]
        when "game" then build_cartridges(game_file)
        when "ir", "native", "web", "ruby" then build_program(game_file)
        else refuse_build_format!(options[:format])
        end
      end
    rescue ArgumentError, VBlank::BuildError => e
      # A setting the game does not ask for, or one it cannot read, or a build that stopped (the
      # guardrails' reasons are printed already; a lowering's are the message): say why, not a
      # backtrace.
      raise build_stopped(e)
    end

    desc "profile GAME_FILE", "Run the game and report what it costs"
    help_page "profile", <<~TEXT
      Usage: vblank profile GAME_FILE [options]

      Build the game in GAME_FILE, run the cartridge in an emulator, and report
      two things: what the build made (how big each routine is, and which ones
      fit in the console's quick memory), and where the frames went while it ran
      (the frame rate, and how much of each frame was left over).

      A game for one console is profiled on that console. A game for both needs
      --console. The Game Boy Color's report says where its frames went, by
      routine, the frame rate it played at, and how much of the time it slept.
      The PlayStation's says the same, and how long its graphics chip drew.

      Examples:
        vblank profile game.rb
        vblank profile game.rb --keys right a     with right and A held
        vblank profile game.rb --scene level      in the scene named :level
        vblank profile game.rb --from boss.ss1    from an emulator save state
        vblank profile game.rb --lines busiest    the busiest routines, line by line
        vblank profile game.rb --scene level --lines level
                                                  the scene :level, line by line
        vblank profile game.rb --console gbc      its Game Boy Color cartridge
        vblank profile game.rb --tape t.tape --frames 590..610
                                                  each frame of a tape by itself
        vblank profile build/game.gba --tape t.tape --frames 590..610
                                                  the same on a built Advance
                                                  cartridge, with no build
                                                  (names: build/game.routines)

      Options:
        --console NAME           #{CONSOLE_CHOICES}:
                                 which console's cartridge to run. A game for
                                 several consoles needs it.
        --keys BUTTON ...        Hold these buttons for the whole run. The
                                 buttons are:
                                 #{BUTTONS}
        --press BUTTON ...       Press these buttons as the measuring starts, for
                                 a button the game reads as it goes down.
        --scene NAME             Hold the game in this scene, and measure that.
        --from PATH              Start from an emulator save state, made by
                                 playing to that moment once. The state must come
                                 from this same build of the game.
        --tape PATH              Play the presses of this tape from power-on, and
                                 report each frame of --frames by itself: its
                                 lines to spare, how much of it the game was
                                 awake, and its busiest routines. On the Game
                                 Boy Color, the Super Nintendo, the Genesis and
                                 the PlayStation.
        --lines NAME ...         Also show where the time went in these routines,
                                 line by line: a func's name, a scene's name, or
                                 game_loop. busiest shows the busiest routines.
                                 On the Game Boy Advance.
        --frames N               Measure this many frames. Default: #{VBlank::Diagnostics::Profiler::FRAMES}.
                                 With --tape, a range of the tape's frames,
                                 counted from 1: --frames 590..610.
        --settle N               Run this many frames first, so the game is past
                                 its start. With --scene, the frames the scene
                                 runs first. 0 from power-on measures the start.
                                 Default: #{VBlank::Diagnostics::Profiler::SETTLE}.
        --format FORMAT          human or json. Default: human. json is the
                                 same numbers, to compare two builds.
        #{SET}
    TEXT
    option :format, banner: "NAME", default: "human"
    option :console, banner: "NAME", enum: CONSOLES
    option :frames, banner: "N", default: VBlank::Diagnostics::Profiler::FRAMES.to_s
    option :settle, type: :numeric, banner: "N"
    option :tape, banner: "PATH"
    option :keys, type: :array, banner: "BUTTON", default: []
    option :press, type: :array, banner: "BUTTON", default: []
    option :scene, banner: "NAME"
    option :from, banner: "PATH"
    option :lines, type: :array, banner: "NAME"
    option :set, type: :array, banner: "NAME=VALUE", default: []
    def profile(game_file)
      return profile_built_cartridge(game_file) if self.class.ends_in?(game_file, ".gba")

      format = { "human" => :human, "json" => :json }[options[:format]] or
        raise Thor::Error, "#{options[:format].inspect} is not a profile format. The formats are: human, json."
      measuring = { frames: VBlank::Diagnostics::TapeProfile.frames_from_text(options[:frames]), scene: options[:scene], from: options[:from], keys: held_buttons || [],
                    press: buttons_named(options[:press]) }
      # Each console's profile has its own settling when none is given, and a tape holds its own start.
      measuring[:settle] = options[:settle] if options[:settle]
      measuring[:tape] = VBlank::Playthroughs::Tape.read(options[:tape]) if options[:tape]
      # `--lines busiest` asks for the busiest routines, as `lines: true` does.
      measuring[:lines] = options[:lines] == ["busiest"] ? true : options[:lines].map(&:to_sym) if options[:lines]
      game = load_game(game_file)
      # Built the same way `build` builds it — measured placement included — so this reports on
      # the cartridge somebody would actually ship, not a differently-placed one.
      game.build_rom(settings: given_settings, console: console_to_run(game, "profile")).profile(format: format, **measuring)
    rescue ArgumentError, VBlank::BuildError => e
      raise build_stopped(e)
    end

    # The options `run` and `compare` both take: what sets which buttons to press, and the
    # settings and the console a game file is built with.
    def self.options_for_playing
      option :console, banner: "NAME", enum: CONSOLES
      option :script, banner: "PATH"
      option :playthrough, banner: "NAME"
      option :tape, banner: "PATH"
      option :set, type: :array, banner: "NAME=VALUE", default: []
    end

    desc "compare FIRST SECOND", "Play two games on the same presses and say where they differ"
    help_page "compare", <<~TEXT
      Usage: vblank compare FIRST SECOND [options]

      Play two cartridges on the same presses, and say the first frame on which
      their screens differ. Each is a game file (a .rb, built first) or a .gba.
      Both must be cartridges for one of these consoles, with one screen size:
      #{COMPARED_TITLES}.
      A game file for several consoles needs --console, one of:
      #{COMPARED_NAMES.join(", ")}.

      Exit status: 0 the same, 1 different, 2 not compared (a file that is not
      there, a script that gave up).

      Examples:
        vblank compare build/old.gba build/pong.gba --tape walk.tape
        vblank compare game.rb theirs.gba --script walk.rb --carrying-on
        vblank compare a.gba b.gba --tape walk.tape --ignoring-frames 1..120

      What to press, as for vblank run:
        #{PRESSES.gsub("\n", "\n  ")}
        --console NAME           #{COMPARED_NAMES.join(", ")}:
                                 which console's cartridge to build a game file
                                 for several consoles as.
        --same WHICH             tape or script. Default: tape.
                                 tape: both get the same presses on the same
                                 frames.
                                 script: the script plays each one by itself,
                                 and the two are compared at each moment.
        --frames-apart N         With --same script: how many frames apart the
                                 two can reach a moment.
        --by-passes COUNT        Line the two up by the game's passes, not by
                                 frames: each is compared on the first frame it
                                 shows each pass. passes is the game loop's own
                                 count; any other word is a variable read from
                                 both; FIRST,SECOND is one for each.
        --pass-count-wraps-at N  Where the count comes back round to 0, like
                                 256 for a count kept in a byte.
        --reads-buttons-every-frame
                                 With --by-passes: the game reads its buttons
                                 every frame, not once a pass.
        --passes-compared-at WHERE
                                 With --by-passes: start or end. Default: start.
                                 end: the readings on the last frame that shows
                                 each pass, and the picture on the frame after,
                                 for a game whose slow pass counts itself before
                                 its work is done.
        --skipping-still-frames-of WHICH
                                 first, second or both: skip that cartridge's
                                 frames whose picture is the one before's, as
                                 a room loads, so the two are in step after.

      Where the two start:
        --save PATH              Start both from this save file.
        --saves FIRST SECOND     A save file for each, or - for none.
        --lead-ins FIRST SECOND  A playthrough for each to play first and not
                                 count, or - for none. Needs --script.
        --starting-after FRAME   Compare from the frame after this frame of the
                                 presses: a frame number, or a moment's name.
                                 Each cartridge plays to it, and is not
                                 compared before it.
        --snapshots DIR          With --starting-after: keep a snapshot of each
                                 console at the start in DIR. The next run
                                 starts from the snapshot, and does not play
                                 the frames before the start. Without it, each
                                 run plays to the start.

      What counts as different (with none of these, one pixel is a difference):
        --share-may-differ SHARE
                                 The share of the pixels that can differ, 0 to 1.
        --frames-in-a-row N      How many frames in a row must differ.
        --ignoring-rectangles X,Y,WIDTH,HEIGHT ...
                                 Parts of the screen to leave out.
        --looking-at X,Y,WIDTH,HEIGHT ...
                                 Look only inside these parts of the screen.
        --pixels-apart N         Look at every Nth pixel across and down only.
        --layers WHICH           backgrounds: the picture without its sprites.
                                 sprites: the sprites alone.
        --ignoring-sprites       Leave out the box of every sprite either
                                 cartridge shows, on each frame and the frame
                                 before.
        --sprite-sizes SIZES     With --ignoring-sprites, for a Super Nintendo
                                 cartridge: two sprite sizes, small then large,
                                 like 8x8,16x16, over the ones its game set.
        --forgiving-torn-frames-of WHICH
                                 first or second: forgive that cartridge a frame
                                 unlike the frames either side of it, where the
                                 other already shows the frame after it.
        --ignoring-frames RANGE ...
                                 Frames to leave out: 1..120, 900.., or moments
                                 by name, title..in_the_world.

      What is compared:
        --readings NAME ...      Variables to compare as well as the screen. NAME
                                 reads NAME from both. NAME=VARIABLE reads
                                 VARIABLE from both. NAME=FIRST,SECOND reads a
                                 different one from each. Only a game file has
                                 variable names; a .gba has none.
        --comparing WHAT         picture or readings: compare only that one.
                                 Default: the picture, and any --readings.
        --carrying-on            Go on past the first difference and list them all.
        --reports-in DIR         Write a folder to DIR for each difference: both
                                 screens, where they differ, and a tape that plays
                                 a cartridge to that frame.
        #{SET}

      The sound in place of the picture (a cartridge for any console):
        --sound                  Compare what the two put out of the speakers,
                                 the one standard way: lined up, then every
                                 note's start and end, loudness, pitch and
                                 tone. Each speaker, and each voice where one
                                 can play alone, is compared too. Takes --tape
                                 or --script, --lead-ins, --starting-after and
                                 --snapshots, and none of the picture's flags.
        --gain-db DB             With --sound: how much louder the second
                                 cartridge is than the first by its make.
        --max-lag-seconds N      With --sound: how far apart the two can start.
                                 Give --max-lag-reason WHY with it.
        --max-lag-reason WHY     With --sound: why the two start that far apart.
        --hearing FIRST SECOND   Hear only these voices on each cartridge, with
                                 a comma between voices: square1 square1,wave.
        --wav PATH               Write both sounds to PATH, one after the other.
    TEXT
    options_for_playing
    option :share_may_differ, type: :numeric, banner: "SHARE"
    option :frames_in_a_row, type: :numeric, banner: "N"
    option :ignoring_rectangles, type: :array, banner: "X,Y,WIDTH,HEIGHT"
    option :looking_at, type: :array, banner: "X,Y,WIDTH,HEIGHT"
    option :pixels_apart, type: :numeric, banner: "N"
    option :layers, banner: "WHICH", enum: %w[backgrounds sprites]
    option :ignoring_sprites, type: :boolean
    option :sprite_sizes, banner: "SIZES"
    option :forgiving_torn_frames_of, banner: "WHICH", enum: %w[first second]
    option :ignoring_frames, type: :array, banner: "RANGE"
    option :readings, type: :array, banner: "NAME[=VARIABLE[,VARIABLE]]"
    option :comparing, type: :array, banner: "WHAT", enum: %w[picture readings]
    option :carrying_on, type: :boolean
    option :same, banner: "WHICH", enum: %w[tape script]
    option :frames_apart, type: :numeric, banner: "N"
    option :by_passes, banner: "COUNT"
    option :pass_count_wraps_at, type: :numeric, banner: "N"
    option :reads_buttons_every_frame, type: :boolean
    option :passes_compared_at, banner: "WHERE", enum: %w[start end]
    option :skipping_still_frames_of, banner: "WHICH", enum: %w[first second both]
    option :save, banner: "PATH"
    option :saves, type: :array, banner: "PATH"
    option :lead_ins, type: :array, banner: "NAME"
    option :starting_after, banner: "FRAME"
    option :snapshots, banner: "DIR"
    option :reports_in, banner: "DIR"
    option :sound, type: :boolean
    option :gain_db, type: :numeric, banner: "DB"
    option :max_lag_seconds, type: :numeric, banner: "N"
    option :max_lag_reason, banner: "WHY"
    option :hearing, type: :array, banner: "VOICES"
    option :wav, banner: "PATH"
    def compare(first_file, second_file)
      # A comparison of pictures lines screens up at one size, so only the consoles whose kits allow it
      # are offered; a comparison of sound plays any console's cartridge.
      offered = options[:sound] ? nil : COMPARED_NAMES
      result = with_playthroughs_command_line("compare", offered: offered) do |command|
        command.compare(first_file, second_file)
      end
      exit DRIFTED if options[:sound] ? !result.alike? : result.drift?
    end

    desc "film [GAME or FILM]", "Make a video of a game as it plays"
    help_page "film", <<~TEXT
      Usage: vblank film GAME [options]
             vblank film FILM [options]
             vblank film

      Make an MP4 video of a game as it plays. Other people can watch the video.
      They do not have to run the game.

      A video of one game file

        vblank film pong.rb --script play.rb

      This writes build/pong.mp4, in the build folder beside pong.rb. GAME is a
      game file (a .rb) or a cartridge file. The video of a cartridge file goes
      beside that file. The command builds a game file first. The video shows
      the game on its console, in an emulator, from the time the console starts.
      With --script or --tape, the game gets those button presses. With neither,
      the game gets no button presses.

      More examples:
        vblank film pong.rb --frames 300           five seconds, no buttons
        vblank film pong.rb --tape walk.tape --sound
        vblank film pong.rb --beside build/old.gba --script play.rb --out both.mp4

      Two other programs make the video, ImageMagick and ffmpeg. Install them
      one time:
        On a Mac:            brew install imagemagick ffmpeg
        On Debian or Ubuntu: sudo apt install imagemagick ffmpeg
        On Windows:          winget install ImageMagick.ImageMagick
                             winget install Gyan.FFmpeg

      What to press, as for vblank run:
        #{PRESSES.gsub("\n", "\n  ")}

      A script is a Ruby file that says which buttons to press. A tape is the
      presses of an earlier play. vblank run --help shows both.

      Options for a game file:
        --frames N               How many frames the video shows. The console
                                 draws about 60 frames a second, so 600 is ten
                                 seconds. FIRST..LAST shows one part, such as
                                 300..600. Default: all of the tape or script,
                                 or 600 with neither.
        --beside OTHER           A second game file or cartridge file. The video
                                 shows it next to GAME, with the same presses on
                                 the same frames. Each picture has its file name
                                 above it.
        #{SET}
        #{SLICE.gsub("\n", "\n  ")}

      Options for a game file and for a film:
        --sound [WHICH]          Put the sound of the game in the video. WHICH is
                                 a name above a picture, side_by_side or in_turn.
                                 With no WHICH, you hear each picture: two, one
                                 on each speaker; more than two, one after the
                                 other. A game shown with --on interpreter
                                 makes no sound.
        --out FILE               Where to write the video. FILE must end in .mp4.
        --console NAME           #{CONSOLE_CHOICES}:
                                 which console to build a game file for.
                                 Default: the first one the game names.
        --on WAY                 How to show the game: emulator, interpreter,
                                 ruby, js or native. The emulator plays the
                                 cartridge, and is the default. The others play
                                 the game without a cartridge.

      The video stays on its last picture for a moment. A video is never shorter
      than three seconds.

      Film files

      A film is a .rb file in the films folder that says which frames to show,
      which buttons to hold and what to show side by side. Use one to make the
      same video again.
        vblank film              lists the films
        vblank film door         makes films/door.rb
      A .rb file in a films folder is that film. Any other file is a game file or
      a cartridge file. A word that is not a file is the name of a film.

        # films/door.rb
        side "new", "build/game.gba"
        parts 1..90, 200..240    # the frames to show
        hold :right, on: 10..80  # a button held on those frames
        keys { |frame| :a if frame == 30 }     # or buttons worked out in Ruby
        start_from tape: "walk.tape"           # start after the presses of a tape
        scale 3                  # pictures three times the console's size

      Put what every film needs in film_settings.rb, in the folder of the project:

        folder "films"           # where the film files are
        out "videos"             # where the videos go (default build/films)
        libs "lib"               # folders a film can require files from
        requires "my_game"       # files to load before a film is made
        side("ours") { MyGame.build_rom }
        console :gba             # also lowering, sound and shell

      A film says its own presses, frames and pictures. With a film, use only
      --sound, --out, --console and --on.

      A video of a recording

        vblank film pong.rb --recording FILE

      vblank run records your play when you press F8. This command makes an MP4
      of one recording, with its sound, at the speed of the console. GAME is the
      game file that the recording was made with. vblank run keeps the game as
      each recording starts. If you changed the game after that, this command
      makes the video with the game kept from then. The recordings are in a
      folder named recordings, in the folder that vblank keeps for the game. On
      a Mac, that is in ~/Library/Application Support/vblank/. Leave a recording
      in that folder until its video is made. vblank removes a kept game that no
      recording in the folder needs.

      The video goes beside the recording, with the same name and .mp4 at the
      end. A video that is there already is not replaced. Only ffmpeg 5.1 or
      later is necessary. Ctrl-C stops the work. While it works, it needs free
      space beside the video, about 690 MB for each hour of the recording.

        --recording FILE         The recording. Use only --out, --console,
                                 --set, --slice, --shell and --pack-folder
                                 with it.
        --shell                  The recording was made with vblank run
                                 --shell. The data pack that play made is
                                 read, so play the game once first.
        --pack-folder DIR        With --shell, the folder of the data pack.
    TEXT
    options_for_playing
    option :recording, banner: "FILE"
    option :shell, type: :boolean
    option :pack_folder, banner: "DIR"
    option :frames, banner: "N"
    option :beside, banner: "OTHER"
    option :sound, type: :string, banner: "WHICH", lazy_default: VBlank::Diagnostics::FilmSound::EVERY_SIDE
    option :on, banner: "WAY"
    option :out, banner: "FILE"
    option :slice, type: :array, banner: "NAME", default: []
    def film(target = nil)
      # The words are read by now. A film's code or a game's can require minitest/autorun
      # (vblank/testing does), which reads ARGV as the process exits and would refuse the options.
      ARGV.clear
      return film_recording(target) if options[:recording]

      if options[:shell] || options[:pack_folder]
        raise Thor::Error, "--shell and --pack-folder go with --recording. To film a port's shell from its first " \
                           "start, write a film file (Diagnostics::FilmShell)."
      end

      build = lambda do |file|
        game = load_game(file)
        say "Building #{game.title} - Please wait."
        game.build_rom(progress: build_progress, settings: given_settings, console: console_to_play(game))
      end
      VBlank::Playthroughs::CommandLine.new(options, out: $stdout, build: build).film(target, progress: build_progress)
    rescue VBlank::Playthroughs::CommandLine::Refused => e
      raise build_stopped(e)
    end

    desc "slices GAME_FILE", "List the slices of a game that build, run and preview can make alone"
    help_page "slices", <<~TEXT
      Usage: vblank slices GAME_FILE

      List the slices the game in GAME_FILE names in slices:. A slice is a smaller
      build of the game, to work on one part of it faster. A game names its slices
      where it is named, after consoles:, such as
        slices: { cellar: { settings: { first_room: 2 }, starts: { hero_x: 40 } } }
      Each line of the list says the name of a slice and what it builds. Build
      one with:
        vblank build GAME_FILE --slice NAME
        vblank run GAME_FILE --slice NAME
        vblank preview GAME_FILE --slice NAME
      Give --slice several names to build them together. A slice is for work on
      the game. Do not give a slice to other people as the game.
    TEXT
    def slices(game_file)
      game = load_game(game_file)
      say "#{game.title} names no slices. To name one, add slices: where the game is named." if game.slices.empty?
      features = game.options.features
      game.slices.each { |name, slice| say VBlank::Cartridge::Slices.describe(name, slice, features: features) }
      say "silent  (VBlank) no sound or music, to work on the picture faster"
    rescue ArgumentError, VBlank::BuildError => e
      raise build_stopped(e)
    end

    desc "preview GAME_FILE", "Play the game in a browser, built again on every reload"
    help_page "preview", <<~TEXT
      Usage: vblank preview GAME_FILE [options]

      The same as `vblank run GAME_FILE --browser`. Serve the game in GAME_FILE as
      a web page on this computer, and print its address. Open it in a browser to
      play. Change the game file and reload the page: the page is built again from
      the file. If the build stops, the page says why. Press Ctrl-C to stop the
      server.

      The browser does not run the cartridge. Test the .gba as well before you
      give it to anybody.

      Options:
        --console NAME           #{CONSOLE_CHOICES}:
                                 which console to play the game as. Default:
                                 the first console in consoles:.
        --port N                 The port to serve the page on. Default: 8000.
        --template FILE          Make the page from FILE, an .html.erb file with
                                 <%= game %> in it.
        #{SET}
        #{SLICE}
    TEXT
    option :console, banner: "NAME", enum: CONSOLES
    option :port, type: :numeric, default: 8000
    option :template, banner: "FILE"
    option :set, type: :array, banner: "NAME=VALUE", default: []
    option :slice, type: :array, banner: "NAME", default: []
    def preview(game_file) = serve_in_browser(game_file)

    desc "run GAME_FILE", "Play the game on this computer, with a person or a script at the controls"
    help_page "run", <<~TEXT
      Usage: vblank run GAME_FILE [options]
             vblank run GAME_FILE --tape PATH | --script PATH [options]
             vblank run GAME_FILE --host [PORT] | --join ADDRESS [options]

      Build the game in GAME_FILE as Ruby, and play it on this computer. Ruby
      runs the game, with YJIT, the part of Ruby that makes it run faster.

      With no --tape and no --script, you play the game in a window, at the
      speed of the console. When the play stops, the command prints how fast the
      game ran. The window opens at once and shows the build as it goes. The
      game it builds is kept, and the next time it plays at once, until the game
      file, a file it reads, the console, a --set, the folder you run it from
      or VBlank changes. It is kept
      in ~/Library/Caches/vblank (on a Mac) or ~/.cache/vblank, or in the folder
      that VBLANK_CACHE_WRITTEN_GAMES_PATH names.

      With --tape or --script, nobody is at the controls: the tape or the script
      holds the buttons. The command prints how many frames went by and the
      frame of each moment. If the output is a terminal, a window shows the
      play at the speed of the console. If not, or with --no-window, there is
      no window and the game runs as fast as this computer can. The first line
      then says so, and says what runs the game.

      The command does not play a cartridge. To play a tape on a console, write
      it for an emulator with --write-mgba-script or --write-bk2.

      With --host or --join, you play a match with other people, each on their own
      computer. Every computer runs the whole game, and they send each other only
      what each player presses. One computer hosts: it waits for the players, and
      prints the addresses that the others can join. The others join one of them.
      All the computers must run the same game file, built for the same console,
      so that the game is the same on every computer. The match sends buttons for
      each pass of the game, not pictures, so it needs little from the network. If
      one computer is slow, every computer waits for it, and the game does not
      change. A game with no `players:` for a computer cannot be hosted.

      You can also start a match from the window's menu (F1), under Match: host by
      address or with a room code, or join by address or by room code. The game
      starts again as the match. A game with `menu: false` has no menu, so use
      --host and --join for it.

      With --browser, serve the game as a web page instead, and print its address.
      Open it in a browser to play. Change the game file and reload the page: the
      page is built again from the file, and if the build stops, the page says
      why. Press Ctrl-C to stop the server. The window does not build again: stop
      the play and run the command again.

      In a game for two or more players, two people share the keyboard. Player 1
      has the arrows, X or . for A, Z or , for B, K and L for L and R, Enter for
      Start and Backspace for Select. Player 2 has W, A, S and D for the pad, H
      for A, G for B, V and B for L and R, 2 for Start and 1 for Select. On a
      console with X, Y and C, they are O, I and / for player 1, and Y, T and J
      for player 2. Each gamepad is one player, the first player 1. In the menu,
      under #{Live::WindowMenu::CONTROLS_HEADING}, player 1 can change the keys of each
      player, and the player of each gamepad.

      The keys:
        arrows                   the direction pad
        X, Z                     A, B
        Enter, Backspace         Start, Select
        A key, S key             L, R
        W, Q                     X, Y, on a console that has them (the Super
                                 Nintendo, the PlayStation)
        C key                    C, on a console that has it (the Genesis)
        the game's own keys     a game can add keys and gamepad buttons with
                                 computer_keys and computer_gamepad. The menu's
                                 #{Live::WindowMenu::CONTROLS_HEADING} shows every key a button has.
        F1 or `                  open the menu. On a Mac keyboard, ` (the key
                                 above Tab) needs no fn key. The game pauses
                                 while the menu is open. In the menu, you can
                                 change the speed of fast forward, the size of
                                 the window, fullscreen, the volume, mute and
                                 the frame rate, and you can stop the play. Use
                                 the arrows to move along the bar and down into
                                 a heading, and Enter to choose. A game that
                                 says menu: false has no menu.
        P                        pause the game. Press P again to continue.
        N                        while the game is paused, play one frame.
        Tab                      while you hold Tab, the game plays fast, at up
                                 to four times the speed of the console. You can
                                 change this speed in the menu. The game makes
                                 no sound until you release Tab.
        Escape                   stop the play. Closing the window stops it too.

      A gamepad plays the game too, alongside the keyboard: the D-pad or the left
      stick, the right face button for A and the bottom one for B, Start, Back
      for Select, and the shoulder buttons for L and R. The top face button is X
      and the left one is Y. On a Genesis, the left one is C. You can plug it in
      or pull it out while the game plays. To open the menu with a gamepad, press
      Back and Start together, or the guide button in the middle (macOS can keep
      that button for itself). In the menu, the D-pad moves, A chooses and B
      closes the menu. Pause, fast forward and Escape need the keyboard.

      The window needs SDL3. To install it on macOS, run `brew install sdl3`. On
      Debian or Ubuntu, run `apt install libsdl3-dev`.

      The window shows the screen of the console that the game is for. If the
      game names more than one console in consoles:, the window shows the first
      one. To play the game as a different console, add --console. The sound
      plays on this computer's speaker. When this computer is too slow for the
      game, the sound has gaps.

      Examples:
        vblank run game.rb
        vblank run game.rb --console gbc         the game as the Game Boy Color
        vblank run game.rb --scale 4             a bigger window
        vblank run game.rb --browser             in a browser; a reload rebuilds it
        vblank run game.rb --uncapped --pictures 600
                                                 how fast this computer can play
                                                 600 pictures of the game
        vblank run game.rb --script walk.rb      a script holds the buttons
        vblank run game.rb --tape walk.tape --no-window --pictures-in build/shots
                                                 a tape, as fast as it can go
        vblank run game.rb --tape walk.tape --save door.sav
                                                 a tape that started from a save
        vblank run game.rb --script walk.rb --on native
                                                 the game built as C
        vblank run game.rb --host                host a match of two players
        vblank run game.rb --join 192.168.1.5:7777
                                                 join the match at that address

      A script is a Ruby file that says what to press:

        VBlank.playthrough "walk to the door" do
          wait frames: 10
          hold :right, frames: 40
          moment :at_the_door
        end

      A tape is the presses of an earlier play, written by --write-tape. It
      plays the same presses on the same frames.

      Ways to run the game (--on):
        ruby         The game as Ruby, in this Ruby, with YJIT. The default.
        js           The game as JavaScript, played by node. Needs node.
        native       The game as C. Needs zig.
        logic        The rules of the game as C, with no picture and no sound,
                     for a bot: far faster. Needs zig. It writes a tape only
                     with --in-passes, and it has no window.
        interpreter  The interpreter that VBlank checks the other ways against.
                     It is slow, and it makes no sound.
      A person plays as Ruby only. Two ways are two runs: if the game takes
      longer than a frame over a pass, a counted frame falls at a different
      moment on each. A script that steers, or waits for the game, plays the
      same on each way.

      The window shows a picture each time the game finishes a frame. The
      speaker sets the speed of the game: the game makes each frame's sound,
      and waits while the speaker has enough to play. When this computer is
      too slow for the game, the game runs slower than the console. With no
      speaker, the window keeps the speed of the console by the clock, and
      shows fewer pictures than the game has frames.

      When the play in a window stops, the command says how many frames took
      longer than a frame of the console, and how much of that time Ruby spent
      collecting garbage. With --uncapped, it does not say this.

      Options:
        --console NAME           #{CONSOLE_CHOICES}:
                                 which console to play the game as. Default:
                                 the first console in consoles:.
        --scale N                The window is N times the size of the screen.
                                 Default: the size in the settings file, which
                                 is 3 until you change it. You can change the
                                 size of the window in the menu.
        --settings-file FILE     Read and write the window's settings in FILE
                                 only. Default: the settings.txt files that the
                                 desktop build of a game uses too, so a change
                                 in one is there in the other.
        --config-dir DIR         Keep the settings.txt files in DIR. Default:
                                 $XDG_CONFIG_HOME/vblank if that is set, else
                                 ~/.config/vblank on Linux, else the folder
                                 your computer keeps for programs.
        --shell                  Build the game as a shell, with none of the
                                 original's data in it, as a player gets it.
                                 The first time, a menu asks for your copy of
                                 the original (Load ROM). The shell checks it,
                                 makes the game's data pack from it, and keeps
                                 the pack. After that, the game starts at once.
        --pack-folder DIR        With --shell, keep the data pack in DIR.
                                 Default: the folder your computer keeps for
                                 the game.
        --unpack-workers N       With --shell, make the data pack on N cores
                                 where the game cuts its unpacking in pieces.
                                 Default: every core of this computer. N is
                                 never more than that.
        --pictures N             Stop after the window has shown N pictures.
        --uncapped               Do not wait for the end of each frame. The game
                                 then runs as fast as this computer can play it.
                                 Use this to measure the speed. Tab does nothing
                                 then.
        --no-yjit                Do not use YJIT, the part of Ruby that makes
                                 the game run faster. Use this to measure the
                                 speed without it. Default: --yjit.
        --no-collect-garbage     Do not collect Ruby's garbage once the game
                                 has set itself up. Ruby then collects only
                                 when it needs to, which can stop the game in
                                 the middle of a frame. Default:
                                 --collect-garbage.
        --record-sound FILE      When the play stops, write the sound that the
                                 game gave the speaker to FILE, a .wav file.
                                 Use this to listen to a sound problem again.
        --on WAY                 #{VBlank::Playthroughs::CommandLine::WAYS.keys.join(', ')}: how to
                                 run the game. Default: ruby.
        #{SET}
        #{SLICE}

      In a match with other computers:
        --host [PORT]            Host a match, and listen on PORT. Default: 7777.
                                 0 lets this computer choose. The command
                                 prints the addresses that the others can join.
        --join ADDRESS           Join the match at ADDRESS, written HOST:PORT.
                                 Without :PORT, the port is 7777.
        --relay [URL]            Meet through a relay, so nobody opens a port.
                                 With --host, make a room and print its code.
                                 With --join CODE, join that room. URL is the
                                 relay's address, ws:// or wss://. Default: the
                                 VBLANK_RELAY_URL variable.
        --players N              With --host, how many players the match has,
                                 you included. The match starts when they have
                                 all joined. Default: 2.
        --input-delay PASSES     With --host, how many passes a press waits
                                 before the game uses it, the same on every
                                 computer. A higher number hides a slower network
                                 and makes the buttons feel later. Default: 2.
        --no-window              In a match, play with no window. Needs
                                 --pictures. This computer's player holds the
                                 buttons that --keys names, and nothing else.
        --keys BUTTON ...        With --no-window in a match, the buttons to hold
                                 for the whole play.

      With nobody at the controls:
        #{PRESSES.gsub("\n", "\n  ")}
        --window, --no-window    Show the play in a window, or not. Default: a
                                 window if the output is a terminal. In the
                                 window, the menu, pause and fast forward work.
                                 The keyboard and gamepads do not reach the
                                 game. Close the window to stop.
        --save PATH              Start from this save file, as the console
                                 would with that save in the cartridge. The
                                 file is read and is not written. A tape that
                                 started from a save needs it.
        --lead-in NAME           Play this playthrough first, and do not count
                                 it: a way past logos and a title screen. Needs
                                 --script, even with --tape.
        --in-passes COUNT        Count the script in passes of the game loop,
                                 not frames, so that its tape plays the same
                                 game at any speed on every way. COUNT is
                                 passes, or the name of a variable that the
                                 game adds to.
        --seed N                 Add N to the game's random numbers once the
                                 game has set itself up, so one build plays
                                 another run of them for each N. Works with
                                 --on logic, native and interpreter. The tape
                                 keeps the seed. A cartridge cannot take one:
                                 build it with --set instead.
        --pictures-in DIR        Write the screen at each moment to DIR, as a
                                 PNG named for the moment.
        --write-tape PATH        Write the presses that were made, as a tape.
        --write-mgba-script PATH Write them as a script that mGBA loads in
                                 Tools > Scripting.
        --write-bk2 PATH         Write them as a BizHawk movie. Both are for
                                 the Game Boy Advance cartridge, which is built
                                 for them, from power-on with no BIOS screen.

      In a browser:
        --browser                Play in a browser, not in a window. Only
                                 --console, --port, --template and --set go with
                                 this.
        --port N                 With --browser, the port to serve the page on.
                                 Default: 8000.
        --template FILE          With --browser, make the page from FILE, an
                                 .html.erb file with <%= game %> in it.
    TEXT
    option :browser, type: :boolean, default: false
    option :port, type: :numeric
    option :template, banner: "FILE"
    option :console, banner: "NAME", enum: CONSOLES
    option :scale, type: :numeric, banner: "N"
    option :pictures, type: :numeric, banner: "N"
    option :uncapped, type: :boolean, default: false
    option :yjit, type: :boolean, default: true
    option :collect_garbage, type: :boolean, default: true
    option :record_sound, banner: "FILE"
    option :settings_file, banner: "FILE"
    option :config_dir, banner: "DIR"
    option :on, banner: "WAY"
    option :window, type: :boolean
    option :script, banner: "PATH"
    option :playthrough, banner: "NAME"
    option :tape, banner: "PATH"
    option :save, banner: "PATH"
    option :lead_in, banner: "NAME"
    option :in_passes, banner: "COUNT"
    option :seed, type: :numeric, banner: "N"
    option :pictures_in, banner: "DIR"
    option :write_tape, banner: "PATH"
    option :write_mgba_script, banner: "PATH"
    option :write_bk2, banner: "PATH"
    option :keys, type: :array, banner: "BUTTON", default: []
    option :host, banner: "PORT", lazy_default: VBlank::Network::DirectPlay::DEFAULT_PORT.to_s
    option :join, banner: "ADDRESS"
    option :relay, banner: "URL", lazy_default: ""
    option :players, type: :numeric, banner: "N"
    option :input_delay, type: :numeric, banner: "PASSES"
    option :set, type: :array, banner: "NAME=VALUE", default: []
    option :slice, type: :array, banner: "NAME", default: []
    option :shell, type: :boolean, default: false
    option :pack_folder, banner: "DIR"
    option :unpack_workers, type: :numeric, banner: "N"
    def run_game(game_file)
      refuse_mismatched_play_options!
      refuse_mismatched_match_options!
      refuse_mismatched_shell_options!
      return serve_in_browser(game_file) if options[:browser]

      refuse_cartridge_file!(game_file)
      refuse_unless_whole_and_positive!("--scale", options[:scale]) if options[:scale]
      refuse_unless_whole_and_positive!("--pictures", options[:pictures]) if options[:pictures]
      refuse_unless_whole_and_positive!("--unpack-workers", options[:unpack_workers]) if options[:unpack_workers]
      way = way_to_run
      # YJIT compiles the Ruby that runs most often to machine code as the game plays, which plays
      # a game several times faster. A Ruby built without it plays the game slower, and so does
      # --no-yjit, for measuring both ways. A Ruby started with ZJIT keeps it. It is turned on
      # here, before anything is built, so a script's own blocks have it too.
      #
      # With nobody at the controls this process mostly builds, so it is given YJIT as a build is.
      # The game then plays in a program of its own, which is told by itself (#play_with_yjit?), or
      # on the interpreter in this process, which a build's YJIT suits as well.
      if options[:yjit] && unattended?
        VBlank::Cartridge::BuildYJIT.enable
      elsif options[:yjit] && defined?(RubyVM::YJIT) && !yjit_on? && !zjit_on?
        RubyVM::YJIT.enable
      end
      return play_unattended(game_file, way) if unattended?

      game = load_game(game_file)
      return play_built_in_helper(game_file, game) if build_in_helper?
      return say_rate(game, *play_shell_in_window(game)) if options[:shell]

      program = program_to_run(game)
      require_relative "live"
      network = network_to_play(game_file, game, program)
      say_rate(game, program, play_in_window(game, program, live_session(game, program, network), network))
    end

    desc "bot BOT_FILE", "Join a match as a player that is a Ruby script"
    help_page "bot", <<~TEXT
      Usage: vblank bot BOT_FILE --join ADDRESS [options]
             vblank bot TAPE_FILE --game GAME_FILE --join ADDRESS [options]
             vblank bot BOT_FILE --host [PORT] [options]
             vblank bot BOT_FILE --relay [URL] --join CODE [options]

      Join a match as a bot: a player with no window and no person. The bot is a
      Ruby script. It runs its own copy of the game, like every computer in a
      match, reads that copy, and chooses the buttons of its player on each
      pass. Its only effect on the game is its buttons.

      BOT_FILE says one bot, and the game it plays:

        VBlank.bot "chaser", plays: "wanderers.rb" do |game|
          [:left] if game.var(:__obj2_x) > game.var(:__obj1_x)
        end

      The block runs once for each pass. It is given the game, and answers the
      buttons to hold: a list of button names, one name, or nothing. `game.var(:name)`
      is a variable of the game, `game.list(:name)` a list, `game.player` which
      player the bot is, and `game.pass` the pass that has just ended. The bot
      cannot change the game. A button that the bot answers is used a few passes
      later, on every computer at once (--input-delay on the host), so a bot that
      chases is a little behind, as a person is.

      A bot can play a tape instead: give a .tape file of passes (one that a match kept),
      and --game. The bot presses the buttons of one player on the tape, --tape-player N,
      on the same passes. One bot for each player on a tape gives the match the tape was
      made of.

      `plays:` is the path of the game file, from the folder of BOT_FILE. Instead, you
      can give the game with --game. The bot and the other players must run the same
      game, built for the same console.

      A match is made with --host, --join and --relay, as with vblank run. The bot
      plays with no window and as fast as the match lets it. It stops when
      the match stops, or after --pictures pictures.

      Examples:
        vblank bot chaser.rb --join 192.168.1.5:7777
        vblank bot chaser.rb --relay --join K7QF   through a relay, to room K7QF
        vblank bot chaser.rb --host --players 2    host a match of the bot and one person

      Options:
        --game FILE              The game file the bot plays. Default: `plays:` in
                                 BOT_FILE.
        --tape-player N          With a tape, the player whose presses the bot presses.
                                 Default: 1.
        --console NAME           #{CONSOLE_CHOICES}:
                                 which console to play the game as. Default:
                                 the first console in consoles:.
        --host [PORT]            Host a match, and listen on PORT. See vblank run.
        --join ADDRESS           Join the match at ADDRESS, or with --relay, the room
                                 with this code.
        --relay [URL]            Meet through a relay. See vblank run.
        --players N              With --host, how many players the match has.
        --input-delay PASSES     With --host, how many passes a press waits.
        --pictures N             Stop after N passes.
        #{SET}
    TEXT
    option :game, banner: "FILE"
    option :tape_player, type: :numeric, banner: "N"
    option :console, banner: "NAME", enum: CONSOLES
    option :host, banner: "PORT", lazy_default: VBlank::Network::DirectPlay::DEFAULT_PORT.to_s
    option :join, banner: "ADDRESS"
    option :relay, banner: "URL", lazy_default: ""
    option :players, type: :numeric, banner: "N"
    option :input_delay, type: :numeric, banner: "PASSES"
    option :pictures, type: :numeric, banner: "N"
    option :set, type: :array, banner: "NAME=VALUE", default: []
    def bot(bot_file)
      refuse_bot_without_match!
      refuse_mismatched_match_options!
      bot = load_bot(bot_file)
      game_file = game_file_of_bot(bot, bot_file)
      game = load_game(game_file)
      program = program_to_run(game)
      require_relative "live"
      network = network_to_play(game_file, game, program)
      device = VBlank::Live::BotDevice.new(bot, passes: options[:pictures], on_notice: ->(words) { say words })
      begin
        live_session(game, program, network).play(device)
      rescue *match_failures => e
        raise Thor::Error, match_failure_message(e)
      end
      say_match_summary(network, events_said: true)
    end

    desc "memory GAME_FILE", "List what the game keeps in each of the console's memories"
    help_page "memory", <<~TEXT
      Usage: vblank memory GAME_FILE [options]

      Build the game in GAME_FILE and list what it keeps in each of the console's
      memories: each number, list and pool by the name the game gave it, how many
      bytes it takes, and why. The totals are the build's own figures. A game the
      build refuses for want of memory is listed too, with how far over it is, and
      the command fails. On the Advance it also names each routine kept in quick
      memory with its bytes, and lists the routines that run from the cartridge
      instead.

      This works for the Game Boy Advance's quick and roomy memories, the Game
      Boy Color's work memory, the Super Nintendo's work memory and Super FX chip
      memory, the Sega Genesis's work memory, and the PlayStation's main and
      quick memories.

      To see what changed between two builds, save a list from each build with
      --format json. Then give one as GAME_FILE and the other as --against. The
      command says what grew, what shrank, what is new and what moved between
      memories, the biggest change first:

        vblank memory game.rb --format json > before.json
        (change the game)
        vblank memory game.rb --against before.json

      GAME_FILE can also be a list saved this way, to compare two saved lists.

      Options:
        --console NAME           #{CONSOLE_CHOICES}:
                                 which console's build to list. A game for
                                 several consoles needs it.
        --format FORMAT          human or json. Default: human.
        --against PATH           Compare with a list that --format json saved,
                                 or with another game file.
        --top N                  List only the N biggest values of each memory.
        #{SET}
    TEXT
    option :console, banner: "NAME", enum: CONSOLES
    option :format, banner: "NAME", default: "human"
    option :against, banner: "PATH"
    option :top, type: :numeric, banner: "N"
    option :set, type: :array, banner: "NAME=VALUE", default: []
    def memory(game_file)
      format = options[:format]
      raise Thor::Error, "#{format.inspect} is not a memory format. The formats are: human, json." unless %w[human json].include?(format)

      listing, refusal = memory_listing_of(game_file)
      limit = options[:top]&.to_i
      if options[:against]
        before, = memory_listing_of(options[:against])
        VBlank::Diagnostics::MemoryListing::Comparison.new(before, listing).render(limit: limit)
      elsif format == "json"
        puts listing.to_json
      else
        listing.render(limit: limit)
      end
      # A game the build refused for want of memory is listed, and the command still fails.
      raise build_stopped(refusal) if refusal
    rescue ArgumentError, VBlank::BuildError => e
      raise build_stopped(e)
    end

    desc "inspect ROM_FILE", "Print a .gba's header and first instructions"
    help_page "inspect", <<~TEXT
      Usage: vblank inspect ROM_FILE

      Print the header of a .gba (its title, game code, maker and checksum, and
      whether the checksum is right), then its first instructions, disassembled.
    TEXT
    def inspect(rom_file)
      raise Thor::Error, "I cannot find the ROM file #{rom_file}." unless File.file?(rom_file)

      # The cartridge's own header names which console it is for. A console with no inspector yet
      # is refused by name: the Advance's reads its header and disassembles ARM, so another
      # console's cartridge would come out as numbers that look like an answer and mean nothing.
      bytes = File.binread(rom_file)
      kit = VBlank::Console.kits.find { |each| each.cartridge.header?(bytes) }
      return kit.inspector.new(rom_file).report if kit&.inspector

      inspected = VBlank::Console.kits.select(&:inspector)
      what = kit ? "is a #{kit.title} cartridge" : "is not a cartridge of a console that VBlank builds for"
      raise Thor::Error, "#{rom_file} #{what}. `vblank inspect` reads only the header and the code of a " \
                         "#{inspected.map(&:title).join(' or ')} cartridge. To fix this, give it a " \
                         "#{inspected.map { |each| each.description.extension }.join(' or ')} file."
    end

    desc "new NAME", "Start a new project, with a small example game to replace with your own"
    help_page "new", <<~TEXT
      Usage: vblank new NAME [options]

      Start a new project. NAME sets only the names of the files and the title.
      It does not set the kind of game. The project has a small example game, a
      ball and a paddle, so that something runs at once. Replace it with your own
      game. `vblank new checkers` does not make a game of checkers.

      vblank new writes the folder NAME with the example game, a test for it, and
      the files that build it. It writes README.md for you and AGENTS.md for an AI
      that helps you. It does not run git.

      The game is for the Game Boy Advance and the Game Boy Color, unless
      --consoles names other consoles. Each console that you name is one more to
      build for, to test and to fit the screen to. You can add one later: change
      one line of the game. With two consoles or more, vblank profile, memory and
      compare need --console NAME.

      Examples:
        vblank new pong                        writes the folder pong
        vblank new pong --consoles gba,snes    for the Advance and Super Nintendo
        vblank new pong --single-file          writes only pong.rb

      Options:
        --consoles NAMES         The consoles of the game, with commas between
                                 them: gba, gbc, snes, genesis, ps1, dos, or all.
                                 Default: gba,gbc.
        --single-file            Write only NAME.rb, in this folder.
        --agents, --no-agents    Write AGENTS.md and CLAUDE.md, or do not.
                                 Default: write them.
        --in DIR                 Write in the folder DIR, not in NAME.
        --force                  Write over the files that vblank new writes, if
                                 they are there already. It does not delete or
                                 change other files.
    TEXT
    option :consoles, banner: "NAMES"
    option :single_file, type: :boolean, default: false
    option :agents, type: :boolean, default: true
    option :in, banner: "DIR"
    option :force, type: :boolean, default: false
    def new(name)
      consoles = NewProject.consoles_named(options[:consoles])
      project = NewProject.new(File.basename(name), consoles: consoles)
      if options[:single_file]
        folder = options[:in] || File.dirname(name)
        files = { project.game_file => project.game_source(bundled: false) }
      else
        folder = options[:in] || name
        files = project.files(agents: options[:agents])
      end

      NewProject.write(files, folder, force: options[:force])
      say project.next_steps(folder, single_file: options[:single_file])
    end

    option :keep_pictures_in, banner: "FOLDER"
    desc "approve [FOLDER]", "See each new or changed picture of your tests, and approve it"
    help_page "approve", <<~TEXT
      Usage: vblank approve [FOLDER] [--keep-pictures-in FOLDER]

      A test that says `assert_looks_like :title` holds the screen to a picture that
      a person approved. Run the tests, then run this in the project's folder. It
      shows each new or changed picture, and asks yes or no for each one. Yes keeps
      the picture in test/pictures/, which you commit with the game, or in the
      folder that --keep-pictures-in set.

      A person runs it, at a terminal. It has no option that answers for you, and it
      does not run in the shell of an AI tool.

      FOLDER is the project's folder. Default: this folder.

      Options:
        --keep-pictures-in FOLDER   Keep the approved pictures in this folder from
                                    now on, and move them there. Use it when they
                                    must not be committed. Give a path from the
                                    project's folder, a whole path, or one that
                                    starts with ~.
                                    Outside the project, the game gets a folder of
                                    its own below it. test/pictures/approved.txt
                                    stays, and names it: commit it. To go back,
                                    give test/pictures.
    TEXT
    def approve(folder = ".")
      require_relative "cli/approve"
      Approve.new(root: folder, keep_pictures_in: options[:keep_pictures_in]).run
    end

    refuse_undocumented_options!
    HELP_PAGES.freeze

    private

    # The memory listing of a game file (built first) or of a list saved with --format json.
    def memory_listing_of(path)
      raise Thor::Error, "I cannot find #{path}." unless File.file?(path)
      if self.class.ends_in?(path, ".json")
        begin
          # Windows PowerShell's `>` saves UTF-16. A mark at the front of the file says which it is.
          saved = File.read(path, mode: "rb:BOM|UTF-8").encode(Encoding::UTF_8)
          return [VBlank::Diagnostics::MemoryListing.from_h(JSON.parse(saved)), nil]
        rescue JSON::ParserError, KeyError, EncodingError
          raise Thor::Error, "#{path} is not a list saved by vblank memory --format json."
        end
      end

      game = load_game(path)
      read = nil
      begin
        rom = game.build_rom(settings: given_settings, console: console_to_run(game, "memory"), on_read: ->(evaluated) { read = evaluated.program })
        [VBlank::Diagnostics::MemoryListing.of(rom), nil]
      rescue VBlank::BuildError => e
        refused = VBlank::Diagnostics::MemoryListing.refused_by(e, read) or raise
        [refused, e]
      end
    end

    # `vblank profile game.gba --tape t.tape --frames 480..560`: a cartridge already built, measured
    # where each frame of a tape went, with the routine names `vblank build` left beside it.
    def profile_built_cartridge(path)
      raise Thor::Error, "I cannot find the cartridge #{path}." unless File.file?(path)
      raise Thor::Error, "A built cartridge is profiled over a tape. Add --tape PATH and --frames FIRST..LAST, " \
                         "such as --frames 480..560." unless options[:tape]

      tape = VBlank::Playthroughs::Tape.read(options[:tape])
      frames = VBlank::Diagnostics::TapeProfile.frames_from_text(options[:frames])
      unless frames.is_a?(Range)
        raise Thor::Error, "With a tape, give a range of frames, such as --frames 480..560."
      end

      result = VBlank::Diagnostics::AdvanceHotSpots.read(path, tape: tape, frames: frames)
      VBlank::Diagnostics::AdvanceHotSpots.render(result, map_file: VBlank::Diagnostics::RoutineMap.path_for(path))
    rescue ArgumentError => e
      raise Thor::Error, e.message
    end

    # --- compare ---

    # `compare` is done by the library (see Playthroughs::CommandLine), which is handed the
    # options, somewhere to print, and how a game file is built here. What it refuses, it refuses
    # in a sentence, and that sentence is what the command ends with.
    #
    # +doing+ is what the command does with a game file ("compare"), for the question a game for
    # two consoles is asked when --console does not name which.
    def with_playthroughs_command_line(doing, offered: nil)
      build = lambda do |file|
        game = load_game(file)
        game.build_rom(settings: given_settings, console: console_to_run(game, doing, offered: offered || game.consoles))
      end
      yield VBlank::Playthroughs::CommandLine.new(options, out: $stdout, build: build)
    rescue VBlank::Playthroughs::CommandLine::Refused => e
      raise build_stopped(e)
    end

    # --- run ---

    # The checked program of +game+, as the console --console names plays it, or the first the game
    # names, saying so when there was a choice. The Ruby runtime draws whichever console's screen
    # the program is for. The game plays as Ruby, so no cartridge is made for it.
    #
    # +for_computer+ is what the game's `built_for_computer?` answers. A run written out for an
    # emulator is built as the cartridge is, with false, so the run is the game the cartridge holds.
    def program_to_run(game, console: console_to_play(game), for_computer: true, on_read: nil)
      # A big game takes a while to read and check, and somebody is waiting for the window, so a
      # status line goes out before the first phase starts. It says what is happening and no more.
      say "Building #{game.title} - Please wait."
      game.checked_program(progress: build_progress, settings: given_settings, console: console,
                           for_computer: for_computer, on_read: on_read)
    rescue ArgumentError, VBlank::BuildError => e
      raise build_stopped(e)
    end

    # "DEMO is for the Game Boy Advance and the Game Boy Color. This plays it as the Game Boy
    # Advance. To play it as the Game Boy Color, add --console gbc." Said only for a game that
    # names more than one console, since a person who did not choose should know they can.
    #
    # `profile` and `compare` ask instead (#console_to_run), since they make a cartridge somebody
    # will measure or compare. `run` is somebody wanting to see the game, or a script wanting to
    # play it, so it plays the console the game names first, and says so.
    def console_to_play(game)
      console = options[:console]&.to_sym || game.consoles.first
      say_console_chosen(game, console) unless options[:console]
      console
    end

    def say_console_chosen(game, console)
      others = game.consoles - [console]
      return if others.empty?

      ways = if others.size == 1
               "as #{console_in_sentence(others.first)}, add --console #{others.first}"
             else
               "as another one, add --console and one of these names: #{either_name(others)}"
             end
      say "#{game.title} is for #{consoles_named(game)}. This plays it as #{console_in_sentence(console)}. " \
          "To play it #{ways}."
    end

    # The game built as Ruby, ready to play: a game that needs something the Ruby runtime cannot do
    # yet is refused here, before a window opens.
    #
    # Writing a big game as Ruby takes a while, so it is a phase of the build, closed before the
    # window opens or the match starts.
    def live_session(game, program, network = nil)
      build_progress.step("Writing game as Ruby")
      VBlank::Live::Session.new(program, uncapped: options[:uncapped], stop_after_passes: options[:pictures], network: network,
                                         collect_garbage: options[:collect_garbage] && !match_without_window?)
    rescue VBlank::IR::Backends::Ruby::RuntimeGap => e
      raise Thor::Error, "VBlank cannot play #{game.title} in a window yet. The game needs a part of VBlank " \
                         "that does not work in Ruby yet: #{e.part}. Build a cartridge, or use vblank preview."
    ensure
      build_progress.done
    end

    # How fast +rate+ (a play of +program+) went, printed once the play stops. The game moves on one
    # frame for each picture, so the pictures a second are its speed. A game that stopped itself
    # before its first picture, or a shell stopped before the game played (nil), has none to print.
    def say_rate(game, program, rate)
      return unless rate

      if rate.passes_after_setup.positive?
        say rate.words(console_frame_seconds: program.described_console.frame_seconds)
        say rate.lateness.words if rate.lateness && !match_without_window?
      end
      say_stopped_itself(game, rate) if rate.stopped_itself?
    end

    # --shell: +game+ built as a shell (Original::Shell) and played in a window as a player gets it
    # (Live::Shell). Gives back the game's program and how fast it went, nil when the player stopped
    # before the game played.
    def play_shell_in_window(game)
      say "Building #{game.title} as a shell - Please wait."
      built = VBlank::Original::Shell.build(game, console: console_to_play(game), settings: given_settings,
                                                  progress: build_progress)
      require_relative "live"
      shell = VBlank::Live::Shell.from(built, progress: build_progress, workers: options[:unpack_workers])
      width, height = built.game.described_console.framed_screen_size
      build_progress.step("Opening window")
      window = VBlank::Live::SDL.new(title: game.title, scale: options[:scale], width: width,
                                     height: height, pixel_size: built.game.described_console.pixel_size, menu: game.menu?,
                                     settings_file: options[:settings_file] || :usual, config_dir: options[:config_dir],
                                     game_controls: VBlank::IR::ComputerControls.runtime_numbers(built.game.computer_controls),
                                     buttons: built.game.described_console.buttons,
                                     keeper: VBlank::Live::KeptGames::Keeper.new)
      build_progress.done
      warn window.settings_problems_message if window.settings_problems_message
      folder = options[:pack_folder] || window.folder_for(shell.folder) or
        raise Thor::Error, "#{game.title} cannot make the folder to keep its data pack in. Give one with --pack-folder."
      say "Playing #{game.title} as a shell. Its data pack is kept in #{folder}."
      rate = shell.play(window, folder_path: folder, choose_copy: shell.copy_chooser(window), open_settings: -> { window.open_menu },
                                refused: lambda { |words|
                                  warn words
                                  window.tell_in_box(words)
                                }, kept_pack_refused: ->(words) { warn words }, play_game: ->(playing) { play_shell_game(window, game, playing) },
                                stop_after_passes: options[:pictures])
      [built.game, rate]
    rescue ArgumentError, VBlank::BuildError, VBlank::Live::SDL::Missing, VBlank::Live::SDL::Failed, VBlank::IR::ProgramError => e
      raise build_stopped(e)
    ensure
      build_progress.done # a phase that stopped leaves its line open
      window&.close
    end

    # A person playing, with the build in another process. A helper process builds the game and writes
    # it out as one Ruby file (Live::BuildHelper), and this command becomes the window's process
    # (Live::WindowProcess), which opens the window at once, shows the build's progress, and plays the
    # written game. The build's memory is the helper's and goes when it ends, so a big game plays
    # with none of it to look after. Nothing more is said here: the window says what the build does.
    #
    # What the written game cannot do yet plays in this process instead (#build_in_helper?).
    #
    # A game written out by an earlier launch, and still current, is played again with no helper at
    # all (Live::WrittenGames).
    def play_built_in_helper(game_file, game)
      console = game.refuse_console_not_for!(console_to_play(game))
      require_relative "live"
      shell = options[:shell]
      slot = VBlank::Live::WrittenGames.new(VBlank::Live::WrittenGames.root)
                                       .slot(game_file: game_file, console: console, settings: given_settings, slices: chosen_slices, shell: shell)
      library = VBlank::Live::WrittenGames.library_key
      match = !match_launch(game_file).nil?
      # A game whose menu can start a match is written with what a match needs to know of it too.
      facts = match || !menu_match_launch(game_file, game).nil?
      first_build = !slot.built_before? # asked before a helper starts, which removes the record
      stale = slot.stale_reason(console: console, settings: given_settings, slices: chosen_slices, library: library, match: facts)
      VBlank.logger.info("written game") { stale ? "miss: #{stale}" : "hit: it plays with no build" }
      if stale
        asked = { game_file: game_file, console: console, settings: given_settings, slices: chosen_slices, slot: slot,
                  library: library, match: facts, shell: shell, yjit: options[:yjit] }
        if VBlank::Live::WindowProcess.hands_on_pipe?
          pid, pipe = VBlank::Live::BuildHelper.start(**asked)
        else
          command = VBlank::Live::BuildHelper.command_line(**asked)
        end
      end
      launch = window_launch(game_file, game, console, slot.script_path, pid).merge(first_build: first_build)
      VBlank::Live::WindowProcess.become(launch, helper_pipe: pipe, helper_command: command, zjit: zjit_on?, match: match,
                                                 shell: shell)
    rescue ArgumentError => e
      raise build_stopped(e)
    rescue SystemCallError => e
      # This process could not become the window's, so nothing else will end the helper.
      VBlank::Live::BuildWatch.new(pipe, pid: pid, title: game.title).stop_helper if pid
      raise Thor::Error, "VBlank cannot open the window for #{game.title}: #{e.message}"
    end

    # What the window's process is told (runtime/rg_window_main.rb): the window opens at the
    # console's size, and is fitted to the game once it is written. +pid+ is the helper building
    # it, nil for a game written already. A match over a network (--host, --join) adds what
    # Live::MatchPlay is told (#match_launch), and keeps no save states. A shell (--shell) opens its
    # window with none, and offers them once its game plays.
    def window_launch(game_file, game, console, written, pid)
      described = VBlank::Console.described(console)
      width, height = described.framed_screen_size
      match = match_launch(game_file)
      { title: game.title, width: width, height: height, pixel_size: described.pixel_size, menu: game.menu?,
        buttons: described.buttons, state_folder: state_folder_name(game, match), written_path: written,
        helper_pid: pid, yjit: options[:yjit], match: match, shell: options[:shell], menu_match: menu_match_launch(game_file, game),
        options: { scale: options[:scale], pictures: options[:pictures], uncapped: options[:uncapped],
                   "collect-garbage": options[:collect_garbage], "settings-file": options[:settings_file],
                   "config-dir": options[:config_dir], "record-sound": options[:record_sound],
                   "pack-folder": options[:pack_folder], "unpack-workers": options[:unpack_workers] }.compact }
    end

    # Whether the play goes through a helper process (#play_built_in_helper): a person playing in a
    # window, on a Ruby that can become the window's process (Live::WindowProcess.available?).
    def build_in_helper?
      require_relative "live"
      VBlank::Live::WindowProcess.available?
    end

    # What the window's process is told of a match: Live::MatchPlay's options (#match_options, but
    # for how it speaks), whether it has a window, and the keys it holds with none; nil when this is
    # no match.
    def match_launch(game_file)
      return nil unless options[:host] || options[:join]

      { game_file: game_file, host: options[:host], join: options[:join], relay: options[:relay], players: options[:players],
        input_delay: options[:input_delay], window: options[:window] != false, keys: options[:keys] || [],
        console_titles: VBlank::Console.kits.to_h { |kit| [kit.name.to_s, kit.title] } }
    end

    # What the window's process is told so its menu can start a match (WindowMenu::MATCH_HEADING): the
    # network's files, which it loads only when a match is chosen (Live::WindowProcess.match_part_paths),
    # the game's file for the line the others join with, and the consoles' names; nil where the menu
    # offers none: a match given by flags, a shell, no window, or a game with no menu. Whether the game
    # is for several players is known once it is built, and the window asks that itself.
    def menu_match_launch(game_file, game)
      return nil if options[:host] || options[:join] || options[:shell] || options[:window] == false || !game.menu?

      { game_file: game_file, parts: VBlank::Live::WindowProcess.match_part_paths,
        console_titles: VBlank::Console.kits.to_h { |kit| [kit.name.to_s, kit.title] } }
    end

    # The game of a shell, played in its window with save states: only the game offers them, once the
    # menu and the unpacking are done (Original::Shell::Part#keeps_states?).
    def play_shell_game(window, game, playing)
      window.offer_states(state_folder_name(game, nil))
      live_shell_session(playing).play(window)
    ensure
      window.withdraw_states
    end

    # The game a shell plays once it has its pack, as #live_session plays a game.
    def live_shell_session(game)
      VBlank::Live::Session.new(game: game, uncapped: options[:uncapped], stop_after_passes: options[:pictures],
                                collect_garbage: options[:collect_garbage])
    end

    # A shell is played by a person, in a window, as Ruby.
    def refuse_mismatched_shell_options!
      if !options[:shell] && options[:pack_folder]
        raise Thor::Error, "--pack-folder is where a shell keeps its data pack. Add --shell, or take it out."
      end
      if !options[:shell] && options[:unpack_workers]
        raise Thor::Error, "--unpack-workers is how many cores a shell makes its data pack on. Add --shell, or take it out."
      end
      return unless options[:shell]

      word = { browser: "--browser", tape: "--tape", script: "--script", host: "--host", join: "--join",
               on: "--on" }.find { |name, _word| options[name] }&.last or return
      raise Thor::Error, "--shell plays the game in a window, for a person, as Ruby. #{word} does not go with it. " \
                         "Take one of them out."
    end

    # The options only a window has, by the words a person typed.
    WINDOW_OPTIONS = { scale: "--scale", pictures: "--pictures", settings_file: "--settings-file", config_dir: "--config-dir",
                       record_sound: "--record-sound", uncapped: "--uncapped" }.freeze

    def refuse_mismatched_play_options!
      if options[:browser]
        word = WINDOW_OPTIONS.find { |name, _word| options[name] }&.last
        raise Thor::Error, "#{word} is for the window, so it does nothing with --browser. Take one of them out." if word

        word = %i[tape script on].find { |name| options[name] } || nobody_flags_given.first
        raise Thor::Error, "--#{word.to_s.tr('_', '-')} does nothing with --browser. Take one of them out." if word
      else
        word = { port: "--port", template: "--template" }.find { |name, _word| options[name] }&.last
        raise Thor::Error, "#{word} is for a page in a browser. Add --browser, or take it out." if word
      end
      unattended? ? refuse_person_options! : refuse_nobody_options!
    end

    # What only a person at the controls has: a count of pictures to stop at, a game not held to
    # the console's speed, the sound written to a file.
    PERSON_OPTIONS = { pictures: "--pictures", uncapped: "--uncapped", record_sound: "--record-sound" }.freeze

    def refuse_person_options!
      word = PERSON_OPTIONS.find { |name, _word| options[name] }&.last or return

      raise Thor::Error, "#{word} is for a person at the controls. With --tape or --script, nobody is at the " \
                         "controls. Remove #{word}, or remove --tape and --script."
    end

    # A person plays in a window, as Ruby: what a tape or a script is told means nothing then.
    def refuse_nobody_options!
      if nobody_flags_given.any?
        word = "--#{nobody_flags_given.first.to_s.tr('_', '-')}"
        raise Thor::Error, "#{word} goes with --tape or --script, which hold the buttons. With neither, a person " \
                           "plays. Add --tape or --script, or remove #{word}."
      end
      if options[:window] == false && !(options[:host] || options[:join])
        raise Thor::Error, "With no --tape and no --script, a person plays the game, and a person needs a window. " \
                           "Remove --no-window, or give --tape or --script."
      end
      refuse_person_way!
    end

    def refuse_person_way!
      case options[:on]
      when nil, "ruby" then nil
      when "js"
        raise Thor::Error, "A person plays the game in a window as Ruby. To play the game as JavaScript, use " \
                           "--browser in place of --on js."
      when "native"
        raise Thor::Error, "A person plays the game in a window as Ruby. To play the game as C, build it with " \
                           "vblank build GAME_FILE --format=native, and run the program that it makes."
      else
        raise Thor::Error, "--on #{options[:on]} is for a play with nobody at the controls. Give --tape or --script, " \
                           "or remove --on."
      end
    end

    # Whether a tape or a script holds the buttons, so that nobody is at the controls.
    def unattended? = !!(options[:tape] || options[:script])
    def nobody_flags_given = VBlank::Playthroughs::CommandLine::PLAYING_FLAGS.select { |name| options[name] }

    # The game file is run, so a cartridge given in its place is refused with how a console is reached.
    def refuse_cartridge_file!(game_file)
      return unless self.class.cartridge_word?(game_file)

      raise Thor::Error, "#{game_file} is a cartridge.\n\n#{NO_CARTRIDGE}"
    end

    # The way --on names (a word of Playthroughs::CommandLine::WAYS), ruby unless it names another.
    def way_to_run
      way = options[:on] || "ruby"
      return way if VBlank::Playthroughs::CommandLine::WAYS.key?(way)
      raise Thor::Error, "--on emulator is for a cartridge.\n\n#{NO_CARTRIDGE}" if way == "emulator"

      ways = VBlank::Playthroughs::CommandLine::WAYS.keys
      raise Thor::Error, "--on #{way} is not a way to run a game. The ways are #{ways[0...-1].join(', ')} and #{ways.last}."
    end

    # --- run, with nobody at the controls ---

    # What runs the game each way, as the first line says it.
    WAY_WORDS = { "js" => "JavaScript, played by node,", "native" => "C, built by zig,",
                  "logic" => "C, with the rules of the game alone,", "interpreter" => "The interpreter" }.freeze

    def runner_words(way)
      WAY_WORDS.fetch(way) { "Ruby #{RUBY_VERSION}, with #{play_with_yjit? ? 'YJIT' : 'no JIT'}," }
    end

    # Does a script or a tape play with YJIT, in the Ruby of its own that plays the game? Only
    # --no-yjit, a Ruby built without YJIT and a Ruby started with ZJIT say not. What keeps YJIT from
    # a build (Cartridge::BuildYJIT.can_enable?) does not, as a play without it is several times
    # slower.
    def play_with_yjit? = !!(options[:yjit] && defined?(RubyVM::YJIT) && !zjit_on?)

    # Play the script or the tape on the game in +game_file+, the way +way+ names. Whether there is a
    # window is said first, before the game is built, since a big build takes a minute.
    def play_unattended(game_file, way)
      lowered = VBlank::Playthroughs::CommandLine::WAYS.fetch(way)
      refuse_unusable_program!(VBlank::Playthroughs::LoweredGame.program_needed(lowered))
      window = options[:window].nil? ? way != VBlank::Playthroughs::LoweredGame::LOGIC && $stdout.tty? : options[:window]
      say window ? "A window shows the play. #{runner_words(way).delete_suffix(',')} runs the game." : no_window_line(way)
      refuse_export_for_other_console!
      command = VBlank::Playthroughs::CommandLine.new(options, out: $stdout, build: nil)
      game = nil
      export = -> { game.build_rom(settings: given_settings, console: EXPORTED_CONSOLE) }
      command.play(on: way, window: window, export_cartridge: export, progress: build_progress) do
        game = load_game(game_file)
        refuse_export_for_other_console!(game)
        # The build is kept for the names' table, which a script that reads a name asks for.
        built = nil
        keep = ->(evaluated) { built = evaluated }
        program = exporting? ? program_to_run(game, console: EXPORTED_CONSOLE, for_computer: false, on_read: keep) : program_to_run(game, on_read: keep)
        names = -> { built.named_state_table }
        VBlank::Playthroughs::UnbuiltGame.new(program, title: game.title, yjit: play_with_yjit?, named_state: names,
                                                       source: [File.binread(game_file), given_settings, *(chosen_slices unless chosen_slices.empty?), program.console])
      end
    rescue VBlank::Playthroughs::CommandLine::Refused => e
      raise build_stopped(e)
    rescue VBlank::IR::Backends::Ruby::RuntimeGap => e
      raise Thor::Error, "VBlank cannot play #{game&.title || game_file} as Ruby yet. The game needs a part of VBlank " \
                         "that does not work in Ruby yet: #{e.part}. Give another way with --on, such as --on native."
    end

    # Stops the command where +program+ (a Messages::OutsideProgram, or nil for none) cannot be
    # used, before the game is read.
    def refuse_unusable_program!(program)
      program&.find!
    rescue VBlank::Messages::OutsideProgram::Unusable => e
      raise Thor::Error, e.message
    end

    # The console whose cartridge a tape is written out for: mGBA's script and BizHawk's movie are
    # lists of frames for one Game Boy Advance cartridge.
    EXPORTED_CONSOLE = :gba

    def exporting? = !!(options[:write_mgba_script] || options[:write_bk2])

    # A tape is written out for the Advance's cartridge, and the run has to be that console's game, so
    # anything else is refused before the build and the play: from the options alone, and then,
    # with +game+ loaded, a game that is not for the Advance or names another console first.
    def refuse_export_for_other_console!(game = nil)
      return unless exporting?

      said = "--write-mgba-script and --write-bk2 write the tape for a Game Boy Advance cartridge, so the game " \
             "must play as the Game Boy Advance."
      asked = options[:console]
      raise Thor::Error, "#{said} To fix this, use --console gba in place of --console #{asked}." if asked && asked != "gba"
      return if game.nil?
      unless game.consoles.include?(EXPORTED_CONSOLE)
        raise Thor::Error, "#{said} #{game.title} is not for the Game Boy Advance. To fix this, add :gba to its consoles:."
      end
      return if asked || game.consoles.first == EXPORTED_CONSOLE

      raise Thor::Error, "#{said} #{game.title} plays first as another console. To fix this, add --console gba."
    end

    # "No window: the output is not a terminal. Ruby 3.4.1, with YJIT, runs the game as fast as this
    # computer can. To show it in a window, add --window."
    def no_window_line(way)
      why = if way == VBlank::Playthroughs::LoweredGame::LOGIC then "--on logic has no picture"
            elsif options[:window] == false then "--no-window asks for none"
            else "the output is not a terminal"
            end
      how = way == VBlank::Playthroughs::LoweredGame::LOGIC ? "To watch it, use --on ruby and --window." : "To show it in a window, add --window."
      "No window: #{why}. #{runner_words(way)} runs the game as fast as this computer can. #{how}"
    end

    # The game as a page on this computer, built again on every reload, until Ctrl-C.
    def serve_in_browser(game_file)
      raise Thor::Error, "I cannot find the game file #{game_file}." unless File.file?(game_file)

      port = options[:port] || 8000
      server =VBlank::IR::Backends::JS::Preview.new(game_file, settings: options[:set], template: options[:template],
                                                                 console: options[:console], port: port,
                                                                 slices: chosen_slices)
      server.serve
    rescue Errno::EADDRINUSE
      raise Thor::Error, "Port #{port} is in use already. Give another with --port."
    end

    # The folder a window keeps a game's save states in, or nil in a match with other players, which has none.
    def state_folder_name(game, network)
      return nil if network

      VBlank::Live::StateSlots.folder_name(title: game.title, code: game.identifying_code)
    end

    # +session+ played in a window until the player stops it, or --pictures are shown; the window
    # is closed however the play ends. Something the game does that its rules refuse (a push onto a
    # full list) is said in words.
    def play_in_window(game, program, session, network = nil)
      return play_match_without_window(session, network) if network && options[:window] == false

      console = program.described_console
      width, height = console.framed_screen_size
      build_progress.step("Opening window")
      window = VBlank::Live::SDL.new(title: game.title, scale: options[:scale], width: width,
                                     height: height, pixel_size: console.pixel_size, menu: game.menu?,
                                     settings_file: options[:settings_file] || :usual,
                                     config_dir: options[:config_dir], state_folder_name: state_folder_name(game, network),
                                     game_controls: VBlank::IR::ComputerControls.runtime_numbers(program.computer_controls),
                                     buttons: console.buttons, keeper: VBlank::Live::KeptGames::Keeper.new)
      build_progress.done
      warn window.settings_problems_message if window.settings_problems_message
      say "Playing #{game.title} for the #{console.title} in Ruby #{RUBY_VERSION} with #{jit_in_use}. " \
          "#{'Press F1 or ` for the menu. ' if game.menu?}Press P to pause. Hold Tab to play fast. Press Escape to stop."
      recording = VBlank::Live::Recording.new(window, frame_seconds: console.frame_seconds) if options[:record_sound]
      session.play(recording || window).tap { say_match_summary(network) if network }
    rescue VBlank::Live::SDL::Missing, VBlank::Live::SDL::Failed, VBlank::IR::ProgramError,
           VBlank::Live::SaveFile::OtherGamesSave => e
      window&.tell_why_play_ended(e)
      raise Thor::Error, e.message
    rescue *match_failures => e
      raise Thor::Error, match_failure_message(e)
    ensure
      build_progress.done # a window that would not open leaves its phase open
      window&.close
      write_recorded_sound(recording) if recording # a play that went wrong is the one most worth hearing
    end

    # What stops a match, each already in plain words (Live::MatchPlay::FAILURES).
    def match_failures
      require_relative "live"
      VBlank::Live::MatchPlay::FAILURES
    end

    # The words for what stopped a match (Live::MatchPlay.failure_message).
    def match_failure_message(error) = VBlank::Live::MatchPlay.failure_message(error)

    # The match this command is to play (--host or --join), begun: the host has opened its port and
    # said where it can be found, or the joining computer has connected, and everybody is in. Nil
    # when it is not a match. The window's own process does the same from the facts a helper wrote
    # (runtime/rg_window_main.rb); this is the one-process path, which a bot takes.
    def network_to_play(game_file, game, program)
      return nil unless options[:host] || options[:join]

      require_relative "live"
      match = VBlank::Live::MatchPlay.new(VBlank::Live::MatchPlay.facts_of(program, title: game.title), **match_options(game_file))
      lockstep = match.open
      say match.waiting_line if match.waiting_line
      lockstep.begin_match
      say "The match has begun. You are player #{lockstep.player}."
      lockstep
    rescue ArgumentError, VBlank::Live::MatchPlay::Refused, *match_failures => e
      raise Thor::Error, e.message
    rescue Interrupt
      raise Thor::Error, "You stopped the wait, so no match was played."
    end

    # What Live::MatchPlay is told of this command's options.
    def match_options(game_file)
      { game_file: game_file, host: options[:host], join: options[:join], relay: options[:relay], players: options[:players],
        input_delay: options[:input_delay], say: ->(line) { say line } }
    end

    def refuse_mismatched_match_options!
      hosting_or_joining = options[:host] || options[:join]
      if options[:relay] && !hosting_or_joining
        raise Thor::Error, "--relay is for a match through a relay. Add --host to make a room, or --join CODE to join one."
      end
      raise Thor::Error, "--host and --join do not go together. A computer hosts a match or joins one. Take one out." if options[:host] && options[:join]
      unless options[:host]
        word = { players: "--players", input_delay: "--input-delay" }.find { |name, _word| options[name] }&.last
        raise Thor::Error, "#{word} is for the computer that hosts. Add --host, or take #{word} out." if word
      end
      unless hosting_or_joining
        raise Thor::Error, "--keys is for a match with no window. Add --host or --join, or take --keys out." if options[:keys]&.any?

        return
      end
      word = %i[tape script on].find { |name| options[name] }
      raise Thor::Error, "--#{word} does nothing in a match: a person plays. Take --#{word} out." if word
      refuse_unusable_match_address!
      return unless options[:window] == false && !options[:pictures]

      raise Thor::Error, "--no-window in a match needs --pictures, how many pictures to play. Add --pictures N."
    end

    # A port to host on, or an address to join, that cannot be used, said before the game is built.
    def refuse_unusable_match_address!
      if !options[:relay] && options[:host] && (!options[:host].match?(/\A\d+\z/) || options[:host].to_i > 65_535)
        raise Thor::Error, "#{options[:host].inspect} is not a port. A port is a number from 0 to 65535, for example --host 7777."
      end
      VBlank::Network::DirectPlay::Address.parse(options[:join]) if options[:join] && !options[:relay]
    rescue ArgumentError => e
      raise Thor::Error, e.message
    end

    # The match played with no window: this computer's player holds what --keys names, and every notice
    # about the match is said as it comes.
    # A match played with no window plays on a clock that moves only as the play does
    # (Live::Headless), so no frame of it can be late, and the session collects no garbage there.
    def match_without_window? = !!(options[:host] || options[:join]) && options[:window] == false

    def play_match_without_window(session, network)
      keys = options[:keys].map(&:to_sym)
      # No save memory is kept, as a window keeps none in a match (#state_folder_name).
      device = VBlank::Live::Headless.new(frames: options[:pictures], buttons: keys, on_notice: ->(words) { say words },
                                          keeps_save: false)
      session.play(device).tap { say_match_summary(network, events_said: true) }
    rescue *match_failures => e
      raise Thor::Error, match_failure_message(e)
    end

    # +events_said+ is true where the events were said as they came, and need no telling again.
    def say_match_summary(network, events_said: false)
      VBlank::Live::MatchPlay.summary_lines(network, events_said: events_said).each { |line| say line }
    end

    # A bot plays in a match, so it needs a way into one.
    def refuse_bot_without_match!
      return if options[:host] || options[:join]

      raise Thor::Error, "A bot plays in a match, and this command makes none. Add --join ADDRESS to join one, " \
                         "or --host to host one."
    end

    # The one bot BOT_FILE declares. A file that declares none, or more than one, is a friendly error.
    def load_bot(bot_file)
      path = File.expand_path(bot_file)
      raise Thor::Error, "I cannot find the bot file #{bot_file}." unless File.file?(path)
      return tape_bot(path) if self.class.ends_in?(path, ".tape")

      bots = VBlank::Messages::SourceError.naming_syntax_errors do
        VBlank::Bots::Bot.collecting { load path }
      end
      return bots.first if bots.one?

      raise Thor::Error, "#{bot_file} says #{bots.size} bots, and a bot file says one. To fix this, " \
                         "write one `VBlank.bot \"name\", plays: \"game.rb\" do |game| ... end` in it."
    rescue VBlank::BuildError, VBlank::Messages::SourceError => e
      raise Thor::Error, e.message
    end

    # A bot that presses one player's buttons from a tape of passes.
    def tape_bot(path)
      tape = VBlank::Playthroughs::Tape.read(path)
      VBlank::Bots::TapeBot.new(tape, player: options[:tape_player] || 1)
    rescue ArgumentError => e
      raise Thor::Error, e.message
    end

    # The game file a bot plays: --game, else the bot's `plays:` found beside the bot's own file.
    def game_file_of_bot(bot, bot_file)
      return options[:game] if options[:game]
      return File.expand_path(bot.plays, File.dirname(File.expand_path(bot_file))) if bot.plays
      raise Thor::Error, "A tape does not say which game it is for. To fix this, give the game with --game FILE." if bot.is_a?(VBlank::Bots::TapeBot)

      raise Thor::Error, "The bot #{bot.name.inspect} does not say which game it plays. To fix this, add " \
                         "`plays: \"game.rb\"` to `VBlank.bot`, or give the game with --game FILE."
    end

    def write_recorded_sound(recording)
      sound = recording.sound
      return say("The game made no sound, so VBlank wrote no #{options[:record_sound]}.") unless sound

      sound.write_wav(options[:record_sound])
      say "The sound the game made is in #{options[:record_sound]}."
    end

    # A game that halted, or came to its end, kept its last picture up until the window was closed.
    def say_stopped_itself(game, rate)
      frames = rate.passes == 1 ? "1 frame" : "#{rate.passes} frames"
      say "#{game.title} stopped itself after #{frames}. Its last picture stayed in the window."
    end

    def yjit_on? = defined?(RubyVM::YJIT) && RubyVM::YJIT.enabled?
    def zjit_on? = defined?(RubyVM::ZJIT) && RubyVM::ZJIT.enabled?

    # Which of Ruby's two compilers is turning the game's Ruby into machine code as it plays: YJIT,
    # which vblank run turns on, or ZJIT, the newer one, which a Ruby built with it turns on when
    # it is started with --zjit (tools/ruby_speed.rb compares the three).
    def jit_in_use
      return "YJIT" if yjit_on?
      return "ZJIT" if zjit_on?

      "no JIT"
    end

    # --unpack-workers on a build is the web page's: a shell's page is the build that unpacks.
    def refuse_unpack_workers_out_of_place!
      return unless options[:unpack_workers]

      refuse_unless_whole_and_positive!("--unpack-workers", options[:unpack_workers])
      return if options[:shell] && options[:format] == "web"

      raise Thor::Error, "--unpack-workers is how many cores a shell's web page makes its data pack on. It needs --shell " \
                         "and --format web. To play a shell with more cores, use vblank run --shell --unpack-workers N."
    end

    def refuse_unless_whole_and_positive!(switch, value)
      return if value.is_a?(Integer) && value.positive?

      raise Thor::Error, "#{switch} must be a whole number of 1 or more. For example: #{switch} 3."
    end

    # --- build and profile ---

    # Runs the block, a build of the game in +game_file+, noting all it reads (Live::BuildInputs),
    # so that a later build of the game unchanged reads it once (RubyCompiler::KnownSeed). Must load
    # the game inside the block.
    def recording_build_inputs(game_file, &)
      require_relative "live"
      return yield unless Ractor.current.equal?(Ractor.main) # only the main Ractor records

      VBlank::Live::BuildInputs.recording(game_folder: File.dirname(File.expand_path(game_file)), &)
    end

    # The "game" format (--format=game, the default): a cartridge for each console the game names,
    # or for the one --console names.
    #
    # Each is built whatever happens to the other. A game for both consoles that the Color cannot
    # play still gets its Advance cartridge, and the command then ends saying why the Color's was
    # not made and how to stop asking for it — which may be all the game needs, since not every game
    # is for the Color. It still ends as a failure: a console the game names was not built. A
    # profile asked for comes after every cartridge is written, so refusing one costs no cartridge.
    def build_cartridges(game_file)
      game = load_game(game_file)
      consoles = options[:console] ? [options[:console].to_sym] : game.consoles
      refuse_one_output_for_two_consoles!(game) if options[:output] && consoles.size > 1
      VBlank::Cartridge::BuildFolder.refuse_unusable!(File.dirname(game_file), instead: "--output") unless options[:output]
      if options[:variant] && consoles.size > 1
        raise Thor::Error, "--variant names the chip for one console. " \
                           "#{consoles_choice_message(game, 'build', game.consoles)}"
      end
      refuse_dump_arm_without_advance!(consoles)
      built = {}
      failed = {}
      stops = []
      if build_consoles_at_once?(consoles)
        VBlank::Cartridge::ForkedBuilds.run(consoles) { |console| write_cartridge_for(game, game_file, console) && true }.each do |result|
          $stdout.print result.out
          $stderr.print result.err
          if result.error.is_a?(VBlank::BuildError)
            failed[result.console] = result.error.message
            stops << result.error
          elsif result.error
            raise result.error
          else
            built[result.console] = result.value
          end
        end
      else
        consoles.each do |console|
          built[console] = write_cartridge_for(game, game_file, console)
        rescue VBlank::BuildError => e
          # A build the guardrails stopped (their reasons are printed already), or something the
          # checks let through that the console's lowering cannot make.
          failed[console] = e.message
          stops << e
        end
      end
      built.each_value { |rom| profile_rom(rom) } if options[:profile] || options[:scene] || options[:keys].any?
      return if failed.empty?

      # One headline for the command, over every console's reason, naming the consoles that did
      # not build when others did.
      stop = stops.find { |error| !error.is_a?(VBlank::StoppedByChecks) } || stops.first
      unbuilt = failed.keys.map { |console| VBlank::Console.described(console) } unless built.empty?
      raise build_stopped(stop, message: not_built_message(game, failed, built.keys), consoles: unbuilt)
    end

    # Are the cartridges for +consoles+ built side by side? They are where there is more than one, the machine can
    # run builds at once (VBLANK_PARALLEL=0 says no), and nothing asks for a cartridge back to measure, which a child
    # process cannot hand over.
    def build_consoles_at_once?(consoles)
      consoles.size > 1 && VBlank::Cartridge::ForkedBuilds.enabled? && VBlank::Cartridge::ForkedBuilds.available? &&
        !(options[:profile] || options[:scene] || options[:keys].any?)
    end

    # One console's cartridge, written in the build folder or to --output, and handed back. What
    # its build did is left in the build folder.
    def write_cartridge_for(game, game_file, console)
      recording_stats(game_file, console, made_by: "vblank build") { build_and_write_cartridge(game, game_file, console) }
    end

    # Runs the block as a build recorded in the game's build folder (VBlank::Messages::BuildStats),
    # in the file of +name+. A build told --output writes elsewhere, and the IR's dump writes no
    # file of its own: neither makes a build folder, so each leaves no record where there is none.
    def recording_stats(game_file, name, made_by:, console: name, &)
      folder = File.dirname(game_file)
      # Must be unrecorded: whether the folder is there is no input, and a folder asked about is
      # kept with its names, which the record's own files change.
      elsewhere = (options[:output] || name == "ir") &&
                  !VBlank::Original::FilesRead.unrecorded_by_either_record { File.directory?(VBlank::Cartridge::BuildFolder.path(folder)) }
      path = VBlank::Messages::BuildStats.path_in(folder, name) unless elsewhere
      VBlank::Messages::BuildStats.recording(path, console: console, made_by: made_by, &)
    end

    def build_and_write_cartridge(game, game_file, console)
      # Somebody is sitting there waiting for this, so it says what it is doing.
      variant = options[:variant] || game.variant_for(console)
      rom = game.build_rom(progress: build_progress, settings: given_settings, console: console,
                           variant: variant)
      path = options[:output] || path_in_build_folder(game_file, game.default_filename(console: console))
      rom.write(path)
      # The Advance's cartridge keeps no names of its routines, so the build leaves them beside it for `profile`.
      VBlank::Diagnostics::RoutineMap.write(rom, path) if VBlank::Console.for(console).routine_map_beside_cartridge?
      # A PlayStation game that reads a disc as it runs is written as the disc, its cue sheet the file to open.
      played = VBlank::Console.for(console).played_path(rom, path)
      say "Built #{shown_path(played)} (#{rom.size} bytes#{' of program, on a disc' unless played == path})"
      # A sound chip with a memory of its own that the game fills: how full it is.
      say rom.sound_memory.line if rom.respond_to?(:sound_memory) && rom.sound_memory
      # What asset packing and the quick memory did is said for a console whose build does them:
      # the Color's packs nothing and has no quick memory to choose for.
      if options[:stats] && VBlank::Console.for(console).measured_builds?
        say rom.compression.summary_line if rom.compression&.any?
        say placement_line(rom) if rom.placement&.funcs&.any?
      end
      dump_arm_of(rom) if options[:dump_arm] && VBlank::Console.for(console).arm_listing?
      rom
    end

    # A build that makes something other than a console's cartridge.
    def build_program(game_file)
      format = options[:format]
      recording_stats(game_file, format, console: options[:console], made_by: "vblank build --format=#{format}") do
        case format
        when "ir" then build_ir(game_file)
        when "native" then build_native(game_file)
        when "web" then build_web(game_file)
        else build_ruby(game_file)
        end
      end
    end

    def refuse_dump_arm_without_advance!(consoles)
      return if options[:dump_arm].nil? || consoles.any? { |console| VBlank::Console.for(console).arm_listing? }

      raise Thor::Error, "--dump-arm lists the code of the Game Boy Advance's cartridge. " \
                         "This build makes none. Add --console gba."
    end

    # The machine code of every routine of +rom+, or of the one --dump-arm names, as the listing
    # a game's `dump_func` prints.
    def dump_arm_of(rom)
      routines = rom.built.func_spans
      names = options[:dump_arm].empty? ? routines.keys : [options[:dump_arm].to_sym]
      VBlank::Diagnostics::FuncDumper.new(rom, routines, tables: rom.built.number_tables, spans: rom.built.statement_spans,
                                                         out: $stdout, err: $stderr)
                                     .dump(names)
    end

    # Why the consoles in +failed+ (console => reason) were not built, and the ways to stop
    # asking for each. A reason every console gave alike is the game's own fault, so it is said
    # once and with no advice about leaving a console out. +built+ are the consoles that were.
    def not_built_message(game, failed, built)
      reasons = failed.values.uniq
      return reasons.first if reasons.size == 1 && (failed.size > 1 || game.consoles.size == 1)

      failed.map do |console, reason|
        title = VBlank::Console.described(console).title
        advice = "#{game.title} was not built for the #{title}. If the game is not for the #{title}, " \
                 "take :#{console} out of consoles: where the game is named."
        if built.size == 1
          advice += " To build the #{VBlank::Console.described(built.first).title} cartridge alone, " \
                    "use --console #{built.first}."
        end
        "#{reason}\n\n#{advice}"
      end.join("\n\n")
    end

    def refuse_one_output_for_two_consoles!(game)
      raise Thor::Error, "--output writes one file, but #{game.title} builds for #{game.consoles.size} consoles " \
                         "(#{game.consoles.join(', ')}). Add --console to pick one."
    end

    # The console a command that runs one cartridge runs +game+ on: the one --console names, or the
    # game's only one. A game for two with neither named is asked which, since nothing is taken to
    # be for the Advance. +doing+ is what the command does with it ("profile", "play"), and
    # +offered+ the consoles it can do that on, which `compare` holds to those it lines up side by
    # side; only the game's own of those are offered.
    def console_to_run(game, doing, offered: game.consoles)
      return options[:console].to_sym if options[:console]
      return game.consoles.first if game.consoles.size == 1

      raise Thor::Error, consoles_choice_message(game, doing, offered & game.consoles)
    end

    # "PONG is for the Game Boy Advance and the Game Boy Color. Say which cartridge to play: add
    # --console gba or --console gbc."
    def consoles_choice_message(game, doing, offered)
      is_for = "#{game.title} is for #{consoles_named(game)}."
      return "#{is_for} This command cannot #{doing} a cartridge for those consoles." if offered.empty?

      which = if offered.size > 2
                "add --console and one of these names: #{either_name(offered)}"
              else
                "add --console #{offered.join(' or --console ')}"
              end
      "#{is_for} Say which cartridge to #{doing}: #{which}."
    end

    # The consoles +game+ is for, as a sentence lists them.
    def consoles_named(game)
      VBlank::Console::Description.listed(game.consoles.map { |name| VBlank::Console.described(name) })
    end

    # The console +name+ as a sentence says it: "the Super Nintendo", "DOS".
    def console_in_sentence(name) = VBlank::Console.described(name).sentence_name

    # The names --console takes, any one of +names+: "gbc, snes or dos".
    def either_name(names) = "#{names[0...-1].join(', ')} or #{names.last}"

    # The file a build that is not a cartridge writes: the cartridge's name for +console+ with
    # +ending+ in place of the cartridge's ending, in the build folder.
    def program_path(game, game_file, console, ending)
      cartridge = game.default_filename(console: console)
      path_in_build_folder(game_file, cartridge.delete_suffix(VBlank::Console.described(console).extension) + ending)
    end

    # The file +name+ in the build folder beside +game_file+, the folder made.
    def path_in_build_folder(game_file, name)
      VBlank::Cartridge::BuildFolder.make_path(File.dirname(game_file), name, instead: "--output")
    end

    # +path+ as the person in this folder types it, which is as it stands where --output gave it.
    def shown_path(path) = options[:output] ? path : VBlank::Messages::ShownPath.typed_from(path, Dir.pwd)

    # The "ir" format (--format=ir): the game's IR as a standalone Ruby class, instead
    # of a cartridge. Built through the same full pipeline as --format=game (so a
    # guardrail error stops this exactly the way it stops a real build), then the
    # finished ROM's own source tree (rom.source_program) is what gets dumped — the
    # ROM bytes themselves are simply not written anywhere. The class it writes lowers the
    # program as the Advance's cartridge (IR::Dump.class_source), so it is the Advance's build.
    def build_ir(game_file)
      game = load_game(game_file)
      refuse_ir_for_other_console!(game)
      rom = game.build_rom(settings: given_settings, console: :gba)
      source = VBlank::IR::Dump.class_source(rom.source_program, class_name: "#{CLI.constantize(game.title)}IR",
                                            **rom.build_options)
      if options[:output]
        File.binwrite(options[:output], source)
        say "Wrote #{options[:output]}"
      else
        Pager.new.page(source)
      end
    end

    # The IR a dump writes is a class that builds the Advance's cartridge (IR::Dump), so it is made
    # for the Advance alone: another console asked for, or a game that is not for the Advance, is
    # refused rather than quietly dumped as the Advance's.
    def refuse_ir_for_other_console!(game)
      asked = options[:console]&.to_sym
      if asked && !VBlank::Console.for(asked).dumps_ir?
        raise Thor::Error, "--format ir writes the game for the Game Boy Advance only. To write the IR, " \
                           "remove --console #{asked}."
      end
      return if game.consoles.any? { |console| VBlank::Console.for(console).dumps_ir? }

      raise Thor::Error, "#{game.title} is not for the Game Boy Advance, and --format ir writes the game for " \
                         "the Game Boy Advance only. To write the IR, add :gba to the game's consoles:."
    end

    # The "native" format: the game as a program for this computer, with a window. Written in the
    # build folder, named like the cartridge, with .exe where the program is for Windows and no
    # ending elsewhere.
    def build_native(game_file)
      target = options[:target]&.tr("-", "_")&.to_sym
      if target && !VBlank::IR::Backends::Native::TARGETS.key?(target)
        names = VBlank::IR::Backends::Native::TARGETS.keys.map { |name| name.to_s.tr("_", "-") }
        raise Thor::Error, "There is no build for #{options[:target]}. A game can be built for " \
                           "#{names.join(', ')}. To build for this computer, leave out --target."
      end
      refuse_unusable_program!(VBlank::Messages::OutsideProgram::ZIG)
      game = load_game(game_file)
      console = console_to_play(game)
      path = options[:output] || native_program_path(game, game_file, console, target)
      if options[:shell]
        say "Building #{File.basename(path)} as a shell for #{target ? options[:target] : 'this computer'} - Please wait."
        VBlank::IR::Backends::Native.new.build_desktop_shell(game, path, console: console, settings: given_settings, target: target,
                                                                         strip: options[:strip],
                                                                         progress: build_progress)
        program = File.basename(path) + VBlank::IR::Backends::Native.program_ending(target)
        say "Built #{shown_path(path)}, a folder. Run the program in it called #{program}."
        return
      end
      say "Building #{File.basename(path)} for #{target ? options[:target] : 'this computer'} - Please wait."
      VBlank::IR::Backends::Native.new.build_desktop(game, path, console: console, settings: given_settings, target: target,
                                                                 strip: options[:strip], pack_at_start: options[:pack_at_start],
                                                                 bios: options[:bios],
                                                                 progress: build_progress)
      say "Built #{shown_path(path)}"
    rescue VBlank::BuildError, VBlank::IR::Backends::Computer::Error => e
      raise build_stopped(e)
    end

    # Where the desktop program for +console+ goes where --output does not say. A program for
    # Windows ends in .exe, without which Windows does not start it. A program ends in "-desktop"
    # where its name is taken: by a folder in the build folder, as a game called SHOTS is beside
    # build/shots, or by the file the game has for one of its consoles. A PlayStation or DOS
    # program ends in .exe too, so each would replace the other. A shell build writes a folder,
    # so it keeps its name.
    def native_program_path(game, game_file, console, target)
      ending = [("-#{options[:target]}" if target), ("-shell" if options[:shell])].join
      path = program_path(game, game_file, console, ending)
      return path if options[:shell]

      program_ending = VBlank::IR::Backends::Native.program_ending(target)
      taken = File.directory?(path) || console_file_name?(game, File.basename(path) + program_ending)
      path = "#{path}-desktop" if taken
      path + program_ending
    end

    # Whether +name+ is that of the file +game+ has for one of its consoles, built or not, so a
    # program's name does not turn on what was built before it.
    def console_file_name?(game, name)
      game.consoles.any? { |console| game.default_filename(console: console).casecmp?(name) }
    end

    # The "ruby" format: the game as one Ruby file that plays in a window with Ruby, fiddle and SDL3
    # alone (IR::Backends::Ruby#script), written in the build folder and named like its cartridge
    # with "-ruby.rb" in place of the cartridge's ending. It is played as the console --console
    # names, or the first the game names, as vblank run plays it.
    def build_ruby(game_file)
      game = load_game(game_file)
      console = console_to_play(game)
      path = options[:output] || program_path(game, game_file, console, "-ruby.rb")
      say "Building #{File.basename(path)} - Please wait."
      VBlank::IR::Backends::Ruby.new.build_script(game, path, console: console, settings: given_settings,
                                                  pack_at_start: options[:pack_at_start], shell: options[:shell],
                                                  progress: build_progress)
      shown = shown_path(path)
      say "Built #{shown}. To play it, run: ruby #{shown.include?(' ') ? "\"#{shown}\"" : shown}"
    rescue VBlank::IR::Backends::Ruby::RuntimeGap => e
      raise Thor::Error, "VBlank cannot write #{game.title} as Ruby yet. The game needs a part of VBlank " \
                         "that does not work in Ruby yet: #{e.part}."
    end

    # An option given where it does nothing — --strip on anything but a program for a computer, an
    # option for the web build on another format or beside an output it is not for — is refused,
    # so nobody thinks it did something.
    def refuse_web_options_out_of_place!
      if options[:strip] && options[:format] != "native"
        raise Thor::Error, "--strip works only with --format=native. Add --format=native, or remove --strip."
      end

      given = { js: options[:js] != "page", data: options[:data] != "inline", template: options[:template],
                global: options[:global] }.select { |_, said| said }.keys
      if options[:format] != "web" && !given.empty?
        raise Thor::Error, "--#{given.first} works only with --format=web. Add --format=web, or remove --#{given.first}."
      end
      if options[:global] && options[:js] != "script"
        raise Thor::Error, "--global works only with --js=script. Add --js=script, or remove --global."
      end
      return unless options[:template] && options[:js] != "page"

      raise Thor::Error, "--template works only with the page (--js=page). Remove --js, or remove --template."
    end

    # --pack-at-start leaves a game's data pack out and --shell builds a game with none of the
    # original's data, which only a build for a computer can do: a cartridge holds its own data
    # (Builder::DataPacks). --shell makes a page, never a module or a script.
    def refuse_data_pack_options_on_cartridge!
      if options[:shell] && !%w[ruby web native].include?(options[:format])
        raise Thor::Error, "--shell works only with --format ruby, web or native. A cartridge holds its own data. " \
                           "Add --format ruby, --format web or --format native."
      end
      if options[:shell] && options[:format] == "web" && options[:js] != "page"
        raise Thor::Error, "--shell makes a page. Remove --js, or leave out --shell."
      end
      return unless options[:pack_at_start] && !%w[native web ruby].include?(options[:format])

      raise Thor::Error, "--pack-at-start works only with --format native, web or ruby. A cartridge holds its own " \
                         "data, so it cannot read its data pack as it starts. Remove --pack-at-start, or add --format."
    end

    # What --js names, and the ending of the file each is written to.
    WEB_OUTPUTS = { "page" => ".html", "module" => ".mjs", "script" => ".js" }.freeze

    # The "web" format: the game as one web page that plays it in a browser, or with --js the game
    # alone as JavaScript for a page of the author's own. Written in the build folder, named like
    # the cartridge with the output's ending in place of .gba.
    def build_web(game_file)
      game = load_game(game_file)
      console = console_to_play(game)
      js = options[:js]
      path = options[:output] || program_path(game, game_file, console, WEB_OUTPUTS.fetch(js))
      web = VBlank::IR::Backends::JS.new
      data = options[:data].to_sym
      progress = build_progress
      if options[:shell]
        template = options[:template] ? File.expand_path(options[:template]) : VBlank::IR::Backends::JS::Page::DEFAULT
        web.build_shell_page(game, path, console: console, settings: given_settings, template: template, progress: progress,
                                         unpack_workers: options[:unpack_workers])
        say "Built #{shown_path(path)}"
        return
      end
      case js
      when "module" then web.build_module(game, path, console: console, settings: given_settings, data: data, progress: progress,
                                                      pack_at_start: options[:pack_at_start])
      when "script" then web.build_script(game, path, name: options[:global] || File.basename(path, ".*"),
                                                      console: console, settings: given_settings, data: data, progress: progress,
                                                      pack_at_start: options[:pack_at_start])
      else
        template = options[:template] ? File.expand_path(options[:template]) : VBlank::IR::Backends::JS::Page::DEFAULT
        web.build_page(game, path, console: console, settings: given_settings, template: template, data: data, progress: progress,
                                   pack_at_start: options[:pack_at_start])
      end
      say "Built #{shown_path(path)}"
    rescue VBlank::BuildError => e
      raise build_stopped(e)
    end

    # One line on what the build kept in the console's quick memory, for --stats. The
    # full list is in the cost report; this is the size of it.
    def placement_line(rom)
      placement = rom.placement
      routines = placement.funcs.length
      format("#{VBlank::Messages::PlainWords::QUICK_MEMORY.capitalize}: %d routine%s, %.1f KB; %.1f KB of 32 KB free",
             routines, routines == 1 ? "" : "s",
             placement.code_bytes / 1024.0, placement.free_bytes / 1024.0)
    end

    # What the build made, and what it cost when it ran. An unknown scene name is a friendly
    # error, not a backtrace.
    def profile_rom(rom, format: :human)
      rom.profile(format: format, scene: options[:scene], keys: held_buttons || [])
    rescue ArgumentError => e
      raise Thor::Error, e.message
    end

    # The buttons --keys named, checked before the emulator runs. nil when none were
    # named, which leaves the profiler to hold each button the game reads, in turn.
    def held_buttons
      return nil if options[:keys].empty?

      buttons_named(options[:keys])
    end

    # The buttons in +names+, each checked.
    def buttons_named(names)
      buttons = names.map { |name| name.to_s.downcase.to_sym }
      unknown = buttons.reject { |button| VBlank::IR::Buttons.known?(button) }
      unless unknown.empty?
        raise Thor::Error, "#{unknown.first} is not a button. The buttons are: " \
                           "#{VBlank::IR::Buttons::NAMES.join(', ')}."
      end
      buttons
    end

    # A --format build does not know. A console's name is the usual one: native, web and ruby each
    # name where the game runs, so a person who wants a cartridge writes --format gba. A cartridge
    # needs no --format at all, and --console picks which, so that is the way forward given.
    def refuse_build_format!(format)
      kit = VBlank::Console::KITS[format.downcase.to_sym]
      if kit
        raise Thor::Error, "#{format} is a console, not a build format. To build a cartridge for each console " \
                           "that the game names, leave out --format. To build only the #{kit.title} cartridge, " \
                           "use --console #{kit.name}."
      end

      raise Thor::Error, "#{format.inspect} is not a build format. The formats are: game, ir, native, ruby, web. " \
                         "To build a cartridge, leave out --format."
    end

    # The settings --set named, as text: the game's own `setting` line reads each as the kind
    # of thing its default is.
    def given_settings
      options[:set].to_h do |pair|
        name, value = pair.split("=", 2)
        if value.nil? || name.empty?
          raise Thor::Error, "--set #{pair} does not say a value. Write it as NAME=VALUE, for example --set floors=1."
        end

        [name.to_sym, value]
      end.then { |given| without_slice_settings_given_again(given) }
    end

    # +given+, the --set settings, without the ones a slice gives with the same value: the setting
    # is given once, as the slice gives it. One with another value is refused, naming both.
    def without_slice_settings_given_again(given)
      from_slices = @slice_settings || {}
      given.reject do |name, value|
        next false unless from_slices.key?(name)
        next true if from_slices[name].to_s == value

        slice = chosen_slices.find { |each| @slices_of_file[each]&.settings&.key?(name) }
        raise Thor::Error, "The slice #{slice} gives the setting :#{name} as #{from_slices[name]}, and --set gives it " \
                           "as #{value}. To fix this, leave --set #{name} out. Or choose another slice."
      end
    end

    # The file only declares its game (VBlank.game records without building), so clear
    # the registry, load the file, and take what it added.
    def load_game(game_file)
      path = File.expand_path(game_file)
      raise Thor::Error, "I cannot find the game file #{game_file}." unless File.file?(path)
      if self.class.cartridge_word?(game_file)
        raise Thor::Error, "#{game_file} is a cartridge. This command reads a game file (.rb). Give the game file " \
                           "that the cartridge was built from."
      end

      @game_title = File.basename(game_file) # what a build that stops while the file loads is called
      VBlank.forget_registered_games!
      VBlank::Messages::SourceError.naming_syntax_errors { load path }
      game = VBlank.registered_games.last || raise(Thor::Error, <<~MSG.chomp)
        #{game_file} does not declare a game. Add:
          VBlank.game "NAME", consoles: %i[gba gbc] do
            # ...the game...
          end
      MSG
      @game_title = game.title
      slice_of(game, game_file)
    rescue VBlank::Messages::SourceError => e
      raise Thor::Error, e.message
    rescue VBlank::BuildError => e
      # A build that stopped while the file loaded: show the plain-language reason, not a backtrace.
      raise build_stopped(e)
    end

    # The slices --slice named, as names, in order of name.
    def chosen_slices = Array(options[:slice]).map(&:to_sym).uniq.sort

    # +game+ built as the slices --slice named, or as it is where none were named. A file that ends
    # with a smaller build of its own (VBlank::Cartridge::Game#register) is refused: the two ways of
    # naming one would disagree about what is built.
    def slice_of(game, game_file)
      names = chosen_slices
      return game if names.empty?

      if game.cut?
        raise Thor::Error, "#{game_file} ends with a smaller build of its own, so --slice cannot choose another. " \
                           "The two ways to name a smaller build disagree. To fix this, name the build in " \
                           "slices: where the game is named. Then leave the smaller build out of the file."
      end
      @slices_of_file = game.slices
      sliced = game.slice(*names)
      @slice_settings = sliced.merged_settings({})
      given_settings # refuses a --set that gives a slice's setting another value
      sliced
    rescue ArgumentError => e
      raise Thor::Error, e.message
    end

    # `vblank film GAME --recording FILE` (RecordingFilm).
    def film_recording(game_file)
      require_relative "cli/recording_film"
      RecordingFilm.refuse_other_options!(options)
      unless game_file
        raise Thor::Error, "--recording needs the game that the recording was made with. Write: " \
                           "vblank film GAME --recording FILE"
      end

      if options[:pack_folder] && !options[:shell]
        raise Thor::Error, "--pack-folder is where a shell keeps its data pack. Add --shell, or take it out."
      end

      film = RecordingFilm.new(options[:recording], out: options[:out])
      game = load_game(game_file)
      refuse_other_console!(film)
      console = options[:console]&.to_sym || (film.console if game.consoles.include?(film.console)) || console_to_play(game)
      source, pack, kept = kept_without_build(film, game) || built_to_film(film, game, console)
      say RecordingFilm::KEPT if kept
      film.make(source, data_pack: pack, kept: kept, out: $stdout)
    rescue VBlank::Live::RecordingVideo::Failed, VBlank::Live::InputRecording::Unreadable,
           VBlank::Original::CopyError => e
      raise Thor::Error, e.message
    rescue VBlank::IR::Backends::Ruby::RuntimeGap => e
      raise Thor::Error, "VBlank cannot play #{game.title} as Ruby yet, so it cannot make its video. The game needs " \
                         "a part of VBlank that does not work in Ruby yet: #{e.part}."
    end

    def refuse_other_console!(film)
      given = options[:console]&.to_sym
      return if given.nil? || given == film.console

      raise Thor::Error, "This recording was made on #{console_in_sentence(film.console)}. Leave out --console, or " \
                         "write --console #{film.console}."
    end

    # The source, data pack and whether it is kept, for a recording whose game was kept and needs
    # nothing of today's game file but its title and code, so the file does not have to build. nil
    # where a build is needed: no kept game, or a shell's recording with no --pack-folder, since
    # the folder a shell keeps its pack in is named from what a build reads.
    def kept_without_build(film, game)
      return unless film.shell? == (options[:shell] ? true : false) && (!film.shell? || options[:pack_folder])

      source = film.kept_source(game) or return
      pack = RecordingFilm.pack_in(options[:pack_folder]) if film.shell?
      film.refuse_changed_pack!(pack)
      [source, pack, true]
    end

    # The source, data pack and whether it is kept, once today's game file is built.
    def built_to_film(film, game, console)
      program, shell_facts = options[:shell] ? shell_build_to_film(game, console) : [build_to_film(film, game, console), nil]
      source, kept = film.source_for(program, game)
      unless source
        found = other_build(film, game, console)
        raise Thor::Error, other_build_message(found) if found || !film.shell? || options[:shell]

        raise Thor::Error, "This recording was made with vblank run --shell. Add --shell."
      end
      pack = RecordingFilm.kept_pack(shell_facts, options[:pack_folder]) if shell_facts
      film.refuse_changed_pack!(pack)
      [source, pack, kept]
    end

    # The game's program for the video of a recording. A recording made with --shell can be filmed
    # on a machine that cannot build the game without it, so that case names the flag.
    def build_to_film(film, game, console)
      program_to_run(game, console: console)
    rescue Thor::Error, VBlank::Original::CopyError
      shell = other_build(film, game, console)
      raise Thor::Error, "This recording was made with vblank run --shell. Add --shell." if shell

      raise
    end

    # The shell of +game+: its program and its Original::ShellFacts.
    def shell_build_to_film(game, console)
      say "Building #{game.title} as a shell - Please wait."
      built = VBlank::Original::Shell.build(game, console: console, settings: given_settings, progress: build_progress)
      build_progress.done
      [built.game, built.facts]
    rescue ArgumentError, VBlank::BuildError => e
      raise build_stopped(e)
    end

    # Whether the other build of +game+, with --shell or without it, made the recording: true,
    # false, or nil where this machine cannot make that build.
    def other_build(film, game, console)
      quiet = StringIO.new
      other = if options[:shell]
                game.checked_program(err: quiet, settings: given_settings, console: console, for_computer: true)
              else
                VBlank::Original::Shell.build(game, console: console, settings: given_settings, err: quiet).game
              end
      film.made_by?(other)
    rescue ArgumentError, VBlank::BuildError, VBlank::Original::CopyError
      nil
    end

    def other_build_message(found)
      if options[:shell]
        return "This recording was made with vblank run without --shell. Leave out --shell." if found
        return RecordingFilm::OTHER_VERSION unless found.nil?

        "#{RecordingFilm::OTHER_VERSION} It can also be a recording of vblank run without --shell, which this " \
          "computer cannot build to make sure. To try it, leave out --shell."
      else
        found ? "This recording was made with vblank run --shell. Add --shell." : RecordingFilm::OTHER_VERSION
      end
    end

    # --- a build that stopped ---

    # The progress every build of this command writes its phases to. One for the command, so a
    # build that stops can close the line it left open before the reason is printed.
    def build_progress = @build_progress ||= VBlank::Messages::PhaseLog.around(VBlank::Messages::Progress.to($stderr))

    # +error+, which stopped the command, as the error the command ends with, saying +message+.
    #
    # A build that stopped says so in its first line (Messages::BuildStopped), because its reason
    # alone does not say that nothing was made. This is the one place the command line adds that
    # line: every rescue of a build hands its error here. The error is a VBlank::BuildError, or one
    # the playthroughs made from one (its cause). A build the guardrails stopped printed the line
    # itself, above its findings, so it gets no second one. A build folder that cannot be made is
    # no fault of the game's, and its message says it all. Anything else is not a build that
    # stopped, and its message goes out as it is. +console+ names the console that did not build,
    # for a game whose other consoles did.
    def build_stopped(error, message: error.message, consoles: nil)
      stopped = [error, error.cause].find { |raised| raised.is_a?(VBlank::BuildError) }
      as_it_is = [VBlank::StoppedByChecks, VBlank::Cartridge::BuildFolder::Unusable]
      return Thor::Error.new(message) if stopped.nil? || as_it_is.any? { |kind| stopped.is_a?(kind) }

      @build_progress&.done
      Thor::Error.new(VBlank::Messages::BuildStopped.with_headline(message, @game_title || "The game", consoles: consoles))
    end
  end
end
