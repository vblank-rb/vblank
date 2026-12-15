# frozen_string_literal: true

module VBlank
  module Cartridge
    # A game the DSL block defines but has not built yet.
    #
    # `VBlank.game "NAME", consoles: %i[gba] do ...dsl... end` records the title, the consoles, the cartridge codes if
    # the game bothered to write any, and the DSL block, and hands back this handle — WITHOUT building
    # or writing anything. That separation is the point: a game file only declares the
    # game, so the tool that drives the build (the `vblank` command) owns the output
    # path and how much it prints. The same handle also carries the two methods tests
    # build against — #program (the op-tree the reference interpreter runs) and
    # #build_rom (the finished cartridge) — so an example is one `VBlank.game` call
    # instead of a module of wiring.
    class Game
      # Every build of a run unmeasured, set once for a game's test run (Testing.build_unmeasured):
      # #build_rom then builds without measuring unless a caller passes +profile+, and with a +cache+
      # (a Testing::CartridgeCache) reads and keeps what it builds there. A game's tests mostly do not
      # care where a routine lands, and a measured build is a whole build and a play of every scene
      # more; `vblank build` and a film run in processes of their own, which never set it.
      UnmeasuredBuilds = Data.define(:cache)

      @unmeasured_builds = nil

      class << self
        # The run's UnmeasuredBuilds, or nil when builds measure as usual.
        attr_reader :unmeasured_builds

        # Must be set on the main Ractor before any other starts: it is held shareable, so a test in a
        # Ractor of its own can read it, and only the main Ractor may set it.
        def unmeasured_builds=(setting)
          @unmeasured_builds = Ractor.make_shareable(setting)
        end

        # Whether #build_rom measures where its caller does not say.
        def measured_by_default? = unmeasured_builds.nil?
      end

      # The most builds (#evaluated) each Ractor keeps cached, over every game it builds: one build
      # is one game with one console, variant and set of settings.
      MOST_CACHED_BUILDS_PER_RACTOR = 8

      # +options+ is how the game is built (see {Options}), as the game set it.
      attr_reader :title, :code, :maker, :options

      # The consoles the game is for, by name (see Console::DESCRIPTIONS), in the order the game
      # wrote them. A game built for one it is not for is refused.
      attr_reader :consoles

      # The four characters that tell this game from another of the same title: the code it wrote, or
      # the one the framework works out from its title. Stable across rebuilds, so a place named from it
      # (where a window keeps save states) is still the game's after the code changes.
      def identifying_code = code || GameCode.for(title)

      # Whether the game's window, played on a computer, has a menu: it does unless the game asks for none.
      def menu? = @menu

      # +options+ is part of what the cartridge is — how much save memory it has, how quickly
      # it reads — so like +code+ it is set where the game is named. +menu+ false is a game whose
      # window, played on a computer, opens no menu over the picture.
      #
      # +settings+ are what every build of this handle is told (#with_settings), by name in order of
      # name, a copy of their own so the handle can cross to another core.
      def initialize(title, consoles:, code: nil, maker: nil, block:, options: Options.new, menu: true, variants: {},
                     settings: {})
        @title = title
        @code = code
        @maker = maker
        @options = options
        @settings = Ractor.make_shareable(settings.to_h { |name, value| [name.to_sym, value] }.sort.to_h, copy: true)
        @menu = menu
        @consoles = Console.refuse_unknown_consoles!(consoles, setting: "consoles:")
        @variants = refuse_unusable_variants!(variants)
        refuse_piece_size_not_for_consoles!
        refuse_players_not_for_consoles!
        Console.refuse_unusable_console_settings!(console_settings_said, consoles: @consoles, title: title,
                                                                         named_in: "consoles:")
        @block = shareable_if_possible(block)
        freeze
      end

      # A game can be built on any core, so long as its block reaches for nothing around it.
      #
      # The handle keeps the author's block so the game can be built later, and a block
      # normally carries the scope it was written in — which is the one thing two cores may
      # never share. A block that captures nothing can be cut loose from that scope, and one
      # written inside `module Pong` is exactly that: it names constants and methods, never a
      # variable from outside.
      #
      # A game declared at the top level of a file cannot be, because a block written there
      # belongs to Ruby's own main object and that is not shareable either. Such a game still
      # builds perfectly well — on the core that declared it, which is where it was going to
      # be built anyway. So this tries, and keeps what it was given when it cannot.
      #
      # A game built on the compiler is a block of its own (RubyCompiler::GameBlock) holding the author's block, which
      # is cut loose first. It then has no Binding to ask for the locals around it, so the compiler reads none there.
      private def shareable_if_possible(block)
        return block if reads_outer_local?(block)

        if block.is_a?(RubyCompiler::GameBlock)
          materialize_block_parameters(block.setup)
          Ractor.make_shareable(block.setup)
        end
        materialize_block_parameters(block)
        Ractor.make_shareable(block)
      rescue Ractor::IsolationError
        block
      end

      # Does +block+, or the author's block it holds, name a local of the method around it? Cut
      # loose it would still run, with the local's value copied, but the compiler could no longer
      # find the local in the block's Binding. Such a game is built on the Ractor that declared it,
      # as one whose block cannot be cut loose is.
      private def reads_outer_local?(block)
        written = block.is_a?(RubyCompiler::GameBlock) ? block.setup : block
        RubyCompiler::Source.reads_outer_local?(written)
      rescue StandardError
        false
      end

      # A block parameter is the one local Ruby does not check, so it is read here first.
      #
      # A method written `def declare(&subject)` is not handed a Proc for +subject+ until
      # something asks for one: until then the variable is an empty place and the block waits
      # beside it. Cutting a block loose copies the places it reads, so a game's block that
      # reads +subject+ was given the empty place — nothing to refuse, since nothing is as
      # shareable as it gets — and the game read nil where its method's block was, with no
      # error anywhere.
      #
      # Reading every local the block can see asks for that Proc. After that the place holds
      # one, which cannot be shared, so the block is refused like any other that reaches for
      # something around it and the game is built on the core that declared it.
      #
      # A block made from a method or a symbol has no surroundings to read, and none to lose.
      private def materialize_block_parameters(block)
        scope = block.binding
        scope.local_variables.each { |name| scope.local_variable_get(name) }
      rescue ArgumentError
        nil
      end

      # The op-tree the DSL block builds — what the headless interpreter runs in tests.
      # Built with the same frame timing #build_rom uses, so the tree a test runs is
      # the tree that ships.
      #
      # Run once and remembered, because asking a game what it is should not be an event: a
      # game's block is the slowest thing in a build, since it is where the art and the levels
      # are read off disk, and a test or a tool asks more than once. Every consumer in the
      # library treats the tree as read-only and the one that rewrites one (see
      # {Analyzer#boot_into}) already answers a copy, so everybody who asks shares one tree.
      #
      # That lasts while the build is cached: each Ractor keeps its latest
      # MOST_CACHED_BUILDS_PER_RACTOR, over every game. A build asked for again after that runs
      # the block again and gives a new tree.
      #
      # The game's own progress reporting is OFF here, deliberately: this path is a test or
      # a tool asking what the game is, and nobody is watching a tree being built. A person
      # waiting on a build gets it through {#build_rom}, which takes a +progress+.
      #
      # +settings+ are what this build is told, read by the game with `setting` — which floors,
      # which screen it boots on. A test builds a variant by passing a value here, and nothing
      # anybody else is building changes. Remembered per set of settings. They are added to the
      # handle's own (#with_settings), and a name given in both is refused.
      #
      # +console+ is the console it is built for, the first the game names unless set: the game
      # reads that console's screen as its block runs (`screen_width`), so the tree is that
      # console's.
      #
      # +variant+ is the console's variant it is built for (Console::Variant): the one the game
      # names for +console+ in `variants:` unless set, and nil for the plain console.
      #
      # +for_computer+ builds the tree a computer's build plays (as C, a web page or Ruby): the game's
      # `built_for_computer?` answers true, and the game is given the screen size it asks for
      # (`screen :bitmap, size:`). False, the default, is the tree the console's cartridge is made
      # from, which a test plays to check the cartridge against.
      def program(settings: {}, console: @consoles.first, variant: variant_for(console), for_computer: false)
        evaluated(merged_settings(settings), refuse_console_not_for!(console), variant, for_computer: for_computer).program
      end

      # The kept numbers that differed from what they were copied from, as the game plays on the
      # interpreter for +frames+: a list of IR::Backends::Reference::CopyWatch::Difference, each
      # naming the line that kept a local's number, the local, the game variables it was worked
      # out from, the number kept and the one they read when the local was read, and the frame.
      #
      # A plain Ruby local keeps the number of its line, as Ruby's does (`kept = @x`, then a call
      # that moves @x: `kept` is still the old number). A game written while such a local followed
      # its variable may lean on the live read, and this finds the line. Where Ruby's local would
      # also have kept the old number, the game's line is what to change: read the variable again
      # after the call. The cartridge is not touched, and nor is any other run.
      #
      # The block, if given, is handed the interpreter before it plays, to hold buttons
      # (`input_each_frame`). +settings+, +console+ and +variant+ are as for #program.
      def copies_that_differed(frames:, settings: {}, console: @consoles.first, variant: variant_for(console))
        evaluated = evaluated(merged_settings(settings), refuse_console_not_for!(console), variant)
        watch = IR::Backends::Reference::CopyWatch
        copies = evaluated.hidden_variable_notes.select { |note| note.why == :copy }
                          .to_h { |note| [note.name, watch::CopyLine.new(source: note.source, local: note.local)] }
        interpreter = IR::Backends::Reference.new.extend(watch).watch_copies(copies)
        yield interpreter if block_given?
        interpreter.run(evaluated.program, frames: frames)
        interpreter.copy_differences
      end

      # The program a game played as Ruby runs: checked as a build checks it, every guardrail on and
      # their warnings printed to +err+, without making the cartridge (VBlank.build's +cartridge+).
      # +progress+, +settings+ and +console+ are as for #build_rom. +for_computer+ is what the game's
      # `built_for_computer?` answers: true, unless the run is to stand for the cartridge's game.
      # +pack_at_start+ leaves the game's data pack out (Cartridge::Options). +on_read+ is as for
      # VBlank.build.
      def checked_program(err: $stderr, progress: Messages::Progress.silent, settings: {}, console: @consoles.first,
                          for_computer: true, pack_at_start: false, on_read: nil)
        build_rom(out: nil, err: err, progress: progress, profile: false, settings: settings, console: console,
                  cartridge: false, for_computer: for_computer, pack_at_start: pack_at_start, on_read: on_read)
      end

      # What a shell is built from: the game's +program+ with its pack left out, its +data_pack+
      # (DSL::DataPack, or nil for a game with none), and what it gave for the shell's first screen
      # (+first_screen+, a Builder::ShellScreens::DeclaredShellScreen, or nil).
      ShellParts = Data.define(:program, :data_pack, :first_screen)

      # What a shell is built from (Original::Shell.build), a ShellParts: the program
      # #checked_program makes with the pack left out, and the game's data pack and first screen,
      # taken from the same reading of the game (+on_read+): a big game takes seconds to read.
      def shell_parts(err: $stderr, progress: Messages::Progress.silent, settings: {}, console: @consoles.first)
        read = nil
        program = checked_program(err: err, progress: progress, settings: settings, console: console, pack_at_start: true,
                                  on_read: ->(evaluated) { read = evaluated })
        ShellParts.new(program: program, data_pack: read.declared_data_pack, first_screen: read.declared_shell_screen)
      end

      # What a shell is held to (Live::ShellCheck): the all-in-one build's +program+, as
      # #checked_program makes it, and its +data_pack_file+, as #data_pack_file makes it.
      AllInOneParts = Data.define(:program, :data_pack_file)

      # The all-in-one build a shell is held to, an AllInOneParts, its program and its pack taken
      # from one reading of the game (+on_read+), as #shell_parts takes the shell's: a big game
      # takes as long to read as to check. The pack file is nil for a game with no data_pack.
      def all_in_one_parts(err: $stderr, settings: {}, console: @consoles.first)
        read = nil
        program = checked_program(err: err, settings: settings, console: console, on_read: ->(evaluated) { read = evaluated })
        AllInOneParts.new(program: program, data_pack_file: read.made_data_pack_file)
      end

      # The data pack file the all-in-one build makes from the copy of the original the game reads,
      # its bytes: the file a build for a computer that leaves its pack out is handed as it starts,
      # and the one a shell makes on the player's machine. Nil for a game with no data_pack.
      def data_pack_file(settings: {}, console: @consoles.first)
        options = @options.with(console: console, variant: variant_for(console), consoles: @consoles, for_computer: true)
        EvaluatedGame.new(@block, options: options, settings: merged_settings(settings)).made_data_pack_file
      end

      # The same game built with the features +names+ ALONE, and what each brings (see
      # Cartridge::Features): a new handle, this one unchanged. A name the game does not declare is
      # refused here. Everything that builds the handle — #program, #build_rom, a CartridgeCache —
      # builds the smaller game, and a cache keeps it apart from the whole one.
      #
      #   SMALL = Cave.game.with_features(:hero)
      #   game_player.run(SMALL.program, frames: 60)
      def with_features(*names) = with_options(@options.with(features_built: names.flatten.map(&:to_sym)))

      # The same game started in a chosen state: each variable and list named in +starts+ starts at
      # the value given in place of the one its `var` or `list` declares, on top of any this handle
      # starts already. A new handle, this one unchanged. A variable that holds names starts at a
      # name (`mode: :playing`), so this picks the scene too; a list starts holding the items given.
      #
      #   game_player.run(Cave.game.starting_with(mode: :playing, lives: 1, trail: [5, 6]).program, frames: 10)
      #
      # A variable a scene or routine declares takes a start too, since a `var` line's start is set
      # once at power-on wherever it is written; a list one declares is refused, since its body makes
      # it again each time it runs. A name no `var` or `list` of the build declares is refused when
      # it is built, and so is a start of the wrong kind: a list for a variable, a fraction for a
      # whole number, more items than the list holds. See Builder::ChosenStarts for why this is the program built with other
      # starts rather than a state set in a running game.
      def starting_with(**starts) = with_options(@options.with(starts: @options.starts.merge(starts)))

      # The same game told +settings+, read by `setting` in the block as a call's `settings:` is, on top
      # of any this handle has already, a later value for a name taking its place. A new handle, this
      # one unchanged. Everything that builds the handle — #program, #build_rom, a CartridgeCache, a
      # film — is told them, so a test hands one handle around and never a hash beside it, and a cache
      # keeps a build of other settings apart.
      #
      #   ROOM = Cave.game.with_features(:hero).with_settings(room: 2).starting_with(hero_x: 40)
      #
      # A call's `settings:` adds to these. A name given in both is refused, since one of the two
      # values would be dropped without a word.
      def with_settings(**settings) = with_options(@options, settings: @settings.merge(settings))

      # The settings a build of this handle is told: its own (#with_settings) with +given+, a call's
      # `settings:`, added. Public for Testing::CartridgeCache, which keys a cartridge by them.
      def merged_settings(given)
        given = given.to_h { |name, value| [name.to_sym, value] }
        name = (given.keys & @settings.keys).first
        return @settings.merge(given) unless name

        raise ArgumentError, "This build gives the setting :#{name} two times: in with_settings and in settings:. " \
                             "To fix this, give :#{name} in one of them only."
      end

      # The variant the game names for +console+ in `variants:`, or nil.
      def variant_for(console) = @variants[console.to_sym]

      # The finished ROM. Where the build prints is injectable, so a test (or the CLI) captures
      # it: out:/err: each take an open stream, the name of a file, or nil for a build that
      # prints nothing (see {Messages::BuildOutput}).
      # This one measures the game, which {VBlank.build} does not do by default.
      #
      # The split is by who is asking. This is the method that makes a cartridge somebody is
      # going to play — it is what `ruby game.rb` and the `vblank` command call — so it is
      # worth building twice to get the placement right: build, run, measure, build again
      # knowing (see {VBlank.build_measured}). VBlank.build is the primitive the suite calls
      # thousands of times to check pixels and guardrails, where none of that matters.
      #
      # Pass `profile: false` to skip it — a quicker build, and one that depends on nothing but
      # the source. Pass a path or a {RoutineProfile} to use a measurement taken by hand, for a
      # moment the automatic one cannot reach.
      #
      # +settings+ are what this build is told, as for #program, added to the handle's (#with_settings).
      #
      # +console+ is the console the cartridge is for, the first the game names unless set: a
      # Game Boy Advance cartridge (Cartridge::ROM) or a Game Boy Color one (Cartridge::GBCROM).
      #
      # A console setting the game sets that +console+ does not have is for another of the game's
      # consoles, and this cartridge is built without it. A saved +profile+ handed here is this
      # build's own, so on a console that cannot use one it is refused.
      #
      # +variant+ is as for #program; the command line's `--variant` hands one here.
      #
      # +for_computer+ is for a build that goes on to play on a computer, which the game can ask
      # about (`built_for_computer?`). +pack_at_start+ leaves the game's data pack out, for a build
      # for a computer that makes no cartridge (+cartridge+ false); see Cartridge::Options. +on_read+
      # is as for VBlank.build.
      #
      # A test run that set Game.unmeasured_builds builds unmeasured unless +profile+ is passed, and
      # with its cache reads a plain cartridge build from there, printing nothing. +from_cache+ false
      # builds it all the same: that is how the cache itself builds one.
      def build_rom(out: $stdout, err: $stderr, validate: true, progress: Messages::Progress.silent,
                    profile: Game.measured_by_default?, settings: {}, console: @consoles.first, variant: variant_for(console),
                    cartridge: true, for_computer: false, pack_at_start: false, on_read: nil, from_cache: true)
        console = refuse_console_not_for!(console)
        told = merged_settings(settings)
        cache = from_cache && profile == false && Game.unmeasured_builds&.cache
        if cache && validate && cartridge && !for_computer && !pack_at_start && on_read.nil?
          # The call's own settings: the cache builds this handle, which adds its settings again.
          return cache.cartridge(self, console: console, variant: variant, settings: settings)
        end

        options = { code: @code, maker: @maker,
                    **@options.with(console: console, variant: variant, for_computer: for_computer, consoles: @consoles,
                                    pack_at_start: pack_at_start).to_h }
        options = options.except(*(Console.console_settings - Console.for(console).console_settings))
        # @block was read as the game's front end says when the game was declared (#game), so
        # VBlank.build leaves it as it is.
        VBlank.build(@title, validate: validate, out: out, err: err, progress: progress, profile: profile,
                              settings: told, cartridge: cartridge, on_read: on_read,
                              plain_ruby: :rewritten, **options, &@block)
      end

      # A friendly output filename from the title, ending as the console's cartridges do:
      # "BIRD" -> "bird.gba", and for a Game Boy Color "bird.gbc".
      def default_filename(console: @consoles.first)
        base = @title.to_s.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "")
        "#{base.empty? ? 'game' : base}#{Console.described(console).extension}"
      end

      # Build this game and write a cartridge for each console it names beside the file that
      # calls this, as `vblank build` does — but only when that file is the script Ruby was
      # run with (`ruby game.rb`). Put it as the last line of a game file so a plain run
      # produces its cartridges, while requiring the file (a test) or loading it (the
      # `vblank` command) stays silent and writes nothing. Returns self. Unlike the command, it
      # stops at the first console whose build fails, with Ruby's own report of the error; the
      # cartridges built before it are written.
      #
      # +settings+ are what this build is told. This line is the command line's edge, so it is
      # the one place a game reads the environment if it wants to:
      # `write_if_main(settings: { floors: ENV.fetch("FLOORS", "60") })`.
      #
      # A file loaded rather than run registers this handle (#register), so the `vblank` command
      # builds the game `ruby game.rb` does: `GAME.with_features(:hero).write_if_main` builds the
      # hero alone under both. The handle is registered without +settings+: those are this line's
      # edge, read from the environment, and the command has its own (`--set`), which would
      # otherwise be refused as given twice. A handle that is the last registered game already,
      # the game the file declared, is not registered again.
      def write_if_main(settings: {})
        caller_path = caller_locations(1, 1)&.first&.path
        unless caller_path && main_script?(caller_path)
          register unless VBlank.registered_games.last.equal?(self)
          return self
        end

        # Say what it is doing, because this path is by definition somebody who ran a build by
        # hand and is now waiting for it. A build reached any other way — a test, a tool, a
        # library call — stays silent, which is what the default does.
        @consoles.each do |console|
          rom = build_rom(progress: Messages::Progress.to($stderr), settings: settings, console: console)
          path = File.join(File.dirname(File.expand_path(caller_path)), default_filename(console: console))
          rom.write(path)
          $stdout.puts "Built #{File.basename(path)} (#{rom.size} bytes)"
        end
        self
      end

      # Make this handle the game a file names for the commands that load it (`vblank build`,
      # `vblank run`, `vblank preview`, a port's shell check), which build the last game registered
      # (VBlank.registered_games). Returns self. A file whose game is a cut of the whole one ends
      # with the cut:
      #
      #   GAME.with_features(:hero).with_settings(rooms: 3).register
      #
      # A file that registers no handle has its declared game built whole, every feature on and no
      # settings. The registry is per Ractor, as VBlank.game's is.
      def register
        Ractor.current[:vblank_registered_games] = VBlank.registered_games + [self]
        self
      end

      # The script Ruby was told to run, read when this file loads. It never changes while a
      # process runs, and a worker Ractor may not read a global at all.
      MAIN_SCRIPT = $PROGRAM_NAME

      # +console+, when the game is for it; a plain refusal when it is not. Public for vblank run,
      # which asks before it opens a window for a game a helper process builds.
      def refuse_console_not_for!(console)
        console = console.to_sym
        return console if @consoles.include?(console)

        described = Console.described(console)
        raise ArgumentError, "#{@title} is written for the #{@consoles.map { |name| Console.described(name).title }.join(' and ')}, " \
                             "not the #{described.title}. A #{described.title} has a #{described.screen_width}×" \
                             "#{described.screen_height} screen. To build it for one, lay the game out from " \
                             "`screen_width` and `screen_height` rather than numbers for one screen, and say " \
                             "`consoles: %i[#{(@consoles + [console]).join(' ')}]` where the game is named." \
                             "#{border_fix_words(console)}"
      end

      private

      # Is +path+ the very script Ruby was told to run? Compared as full paths so a
      # relative "examples/bird.rb" and an absolute run path still match.
      def main_script?(path)
        program = MAIN_SCRIPT
        !program.nil? && File.expand_path(path) == File.expand_path(program)
      end

      # This game with +options+ and +settings+ in place of its own: a handle of its own, not
      # registered as a game declared (VBlank.registered_games), since it is a build of one. A game
      # file that wants the commands to build it registers it itself (#register, #write_if_main).
      def with_options(options, settings: @settings)
        self.class.new(@title, consoles: @consoles, code: @code, maker: @maker, block: @block, options: options,
                               menu: @menu, variants: @variants, settings: settings)
      end

      # The console settings this game sets, by name, to their values.
      def console_settings_said = Console.console_settings_said(code: @code, maker: @maker, **@options.to_h)

      # This game's block, run — the tree and what the run learned besides.
      #
      # Remembered per core rather than on the handle, because the handle is frozen so that
      # it can cross to another core at all. Each core that asks runs the block once and
      # keeps the answer; running a block is cheap next to lowering it, and a core that
      # never asks pays nothing. The latest MOST_CACHED_BUILDS_PER_RACTOR answers are kept: each
      # holds its whole build, and a test run makes a game for every test.
      def evaluated(settings, console, variant, for_computer: false)
        seen = (Ractor.current[:vblank_evaluated_games] ||= {})
        key = [self, settings, console, variant, for_computer]
        # Taken out and put back, so a Hash, which keeps the order entries went in, has the one
        # asked for longest ago first.
        kept = seen.delete(key) || begin
          EvaluatedGame.new(@block, options: @options.with(console: console, variant: variant, consoles: @consoles,
                                                           for_computer: for_computer),
                                    settings: settings, screen_as_asked: for_computer)
        rescue StandardError => e
          # A game that fails to build fails the same way each time it is asked: the error is kept
          # under the key a good build is kept under, so a game's tests do not each build the whole
          # game again to meet it.
          FailedBuild.new(e)
        end
        seen[key] = kept
        seen.shift while seen.size > MOST_CACHED_BUILDS_PER_RACTOR
        raise kept.error if kept.is_a?(FailedBuild)

        kept
      end

      # The error a build of a game raised, kept in place of its EvaluatedGame (#evaluated).
      FailedBuild = Data.define(:error) # :nodoc:

      # A game names its chip where it names its consoles: `consoles: %i[gba snes], variants: {
      # snes: :superfx }`. A chip is part of what the cartridge is, as much as which console it goes
      # in, so it is named in the same line and not left to whoever builds it; `vblank build
      # --variant` still overrides it for one build. +variants+ is keyed by console, since one game
      # can be for several consoles and only some of them have variants. Each must be one of the
      # game's consoles and one of that console's variants (Console::Kit#variants).
      def refuse_unusable_variants!(variants)
        unless variants.is_a?(Hash)
          raise ArgumentError, "#{@title} says variants: #{variants.inspect}. variants: names a console and its " \
                               "variant, like `variants: { snes: :superfx }`."
        end

        variants.to_h do |console, name|
          console = Console.named(console)
          unless @consoles.include?(console)
            raise ArgumentError, "#{@title} names a variant for the #{Console.described(console).title}, and the " \
                                 "game is not for it. To fix this, add :#{console} to consoles:, or remove it from " \
                                 "variants:."
          end
          [console, Console.for(console).variant(name)&.name]
        end.compact.freeze
      end

      # A size of sprite piece named for a console the game is not for is refused, as a variant is:
      # the author asked for something no cartridge of the game's would have.
      def refuse_piece_size_not_for_consoles!
        console = @options.sprite_piece_size.each_key.find { |name| !@consoles.include?(name) } or return

        raise ArgumentError, "#{@title} names a sprite_piece_size: for the #{Console.described(console).title}, and " \
                             "the game is not for it. To fix this, add :#{console} to consoles:, or remove it from " \
                             "sprite_piece_size:."
      end

      # A number of players named for a console the game is not for is refused the same way.
      def refuse_players_not_for_consoles!
        key = @options.players.each_key.find { |name| !Players::KEYS.include?(name) && !@consoles.include?(name) } or return

        raise ArgumentError, "#{@title} names players: for the #{Console.described(key).title}, and the game is not " \
                             "for it. To fix this, add :#{key} to consoles:, or remove it from players:."
      end

      # The second fix for a game asked for a console whose screen is bigger than its own: a variant
      # of that console that shows a screen of the game's size in a border (Console::AdvanceKit::
      # COLOR_SCREEN), named in the words a game writes. Empty where the console has none.
      def border_fix_words(console)
        Console.for(console).variants.each_value do |variant|
          next unless variant.changes[:whole_screen_size]

          screen = variant.changes.values_at(:screen_width, :screen_height)
          home = @consoles.find { |name| Console.described(name).screen_size == screen } or next
          return " Or, to keep the #{Console.described(home).title}'s #{screen.join('×')} screen and show it in a " \
                 "border on the #{Console.described(console).title}, say `consoles: %i[#{(@consoles + [console]).join(' ')}], " \
                 "variants: { #{console}: :#{variant.name} }`."
        end
        ""
      end
    end
  end

  class << self
    # Every game declared here, in declaration order (usually one per file), with each handle a
    # game file registered (Cartridge::Game#register). The `vblank` command loads a game file and
    # builds the last of them: the handle the file names, or else the game it declared.
    #
    # Kept per Ractor rather than for the whole process. A declared game holds the author's
    # own block so it can be built later, and a block carries the surroundings it was
    # written in — the one thing Ruby will not let two cores share. Kept on the module this
    # could be neither written nor read from a worker, and a worker builds games.
    #
    # Nothing is lost by it being per core: whoever declares a game is whoever wants it
    # back. The command-line tool declares and reads on the main one.
    def registered_games = Ractor.current[:vblank_registered_games] || EMPTY

    # Forget every game declared so far. The `vblank` command does this before loading a
    # game file, so that whatever the file adds is the game it asked for.
    def forget_registered_games!
      Ractor.current[:vblank_registered_games] = nil
      self
    end

    EMPTY = [].freeze

    # Declare a game: record its DSL block for later building and return a Game
    # handle. Building and writing are left to the caller — see Game — except for the
    # `ruby game.rb` convenience above.
    #
    # +frame_sync+, +fast_cartridge+, +fast_code+, +save_memory+ and +stack_room+ set how it is
    # built, the same five {VBlank.build} takes; see {Cartridge::Options}.
    #
    # +consoles+ are the consoles the game is for (see Console::DESCRIPTIONS), and every game names
    # them: `consoles: %i[gba]` for the Game Boy Advance alone, `consoles: %i[gba gbc]` for the
    # Game Boy Color too. Nothing is taken to be for the Advance, because the command line builds
    # a cartridge for each console a game names, and a game that named none would be built for
    # whichever console the framework happened to start with.
    #
    # A console setting, one only some consoles have (+code+, +maker+, +fast_cartridge+,
    # +fast_code+, +stack_room+; see Cartridge::AdvanceBuild::SETTINGS), is for the consoles of the
    # game's that have it, and a game none of whose consoles has it is refused here.
    #
    # +menu+ false leaves out the menu a window played on a computer opens over the picture.
    #
    # +variants+ names a chip on a console's cartridge, by console: `variants: { snes: :superfx }`
    # for a Super Nintendo cartridge with a Super FX 2 (see Console::Variant).
    #
    # +sprite_piece_size+ is the size each of its consoles draws a sprite's pieces at, by console:
    # `sprite_piece_size: { gbc: [8, 16] }` for the Color's tall pieces (see Cartridge::Options).
    #
    # +players+ is how many players the game takes: `players: 4`, `players: 2..4`, or by console,
    # `players: { snes: 1..2, computer: 1..8, else: 1 }` (see Cartridge::Players).
    #
    # +features+ names the parts of the game a build can leave out, each to the features it brings:
    # `features: { hero: %i[lamp], lamp: [], bat: [] }`. The block asks `feature?(:bat)`, and
    # `game.with_features(:hero)` is the game built with those alone (see Cartridge::Features).
    #
    # The block is written in normal Ruby (see DSL::PlainRuby). +allow+ names libraries it may use,
    # on the author's word that they are safe here.
    #
    # +plain_ruby+ is how that Ruby is read: `:compiled`, the default, the compiler from plain Ruby to
    # the IR (RubyCompiler), which runs setup as Ruby and compiles per-frame code from its tree, or
    # `:rewritten`, the old source rewrite. Left out, it is VBlank.plain_ruby_front_end. +division+,
    # on the compiler alone, is how `/` and `%` round a whole number: `:floor`, Ruby's and the
    # default, or `:toward_zero`. +rooms+, on the
    # compiler alone, is how many objects of each class made as the game plays it may keep at
    # once, `rooms: { Ball => 16 }` (RubyCompiler::ObjectRoom).
    def game(title, code: nil, maker: nil, frame_sync: :auto, fast_cartridge: nil, fast_code: nil,
             save_memory: nil, stack_room: nil, consoles: nil, menu: true, variants: {}, sprite_piece_size: {},
             players: nil, features: {}, allow: [], plain_ruby: VBlank.plain_ruby_front_end, division: nil, rooms: nil, &block)
      unless block
        raise ArgumentError, %(VBlank.game needs a block: VBlank.game("NAME", consoles: %i[gba]) { ... })
      end
      refuse_unsaid_consoles!(title) if consoles.nil?
      unless [true, false].include?(menu)
        raise ArgumentError, "#{title} says menu: #{menu.inspect}. menu: must be true or false. Write menu: false " \
                             "to leave out the menu."
      end

      options = Cartridge::Options.new(frame_sync: frame_sync, fast_cartridge: fast_cartridge,
                                       fast_code: fast_code, save_memory: save_memory, stack_room: stack_room,
                                       sprite_piece_size: sprite_piece_size, players: players, features: features)
      block = VBlank.game_block(block, plain_ruby: plain_ruby, allow: allow, division: division, rooms: rooms)
      handle = Cartridge::Game.new(title, code: code, maker: maker, block: block, options: options, consoles: consoles,
                                          menu: menu, variants: variants)
      handle.register
    end

    # How a game that names no `plain_ruby:` is read: `:compiled`, or what VBLANK_PLAIN_RUBY
    # names, so that a game can be tried on the compiler as it stands
    # (`VBLANK_PLAIN_RUBY=compiled vblank build game.rb`).
    def plain_ruby_front_end
      named = ENV.fetch("VBLANK_PLAIN_RUBY", "")
      named.empty? ? :compiled : named.to_sym
    end

    # `require_relative` for a file of a game written in normal Ruby (see DSL::PlainRuby): a part
    # the game splits out, which the block given to #game does not reach. Returns false for a
    # file already brought in, as `require` does. Compiled on its own, the file's locals are its
    # own too, and its constants and methods reach every other file. Saying no real path keeps
    # its blocks from being rewritten a second time (DSL::PlainRuby.rewritable?).
    #
    # A file of VBlank's own library has its rewritten text kept on disk (Cartridge::GameFileCache),
    # since the rewrite is most of what loading it costs. A game's file is checked as well as
    # rewritten, and that depends on the game, so it is always rewritten.
    #
    # Where a game is read by the compiler (#game_file_compiled?), its file is Ruby's own `require`,
    # since the compiler reads the file as it was written.
    #
    # +plain_ruby+ names the front end for the files the calling file brings in, where no `VBlank.game`
    # of theirs names one: `:rewritten`, for a test of the old source rewrite, since a game that
    # names no front end is the compiler's.
    def require_game_file(name, plain_ruby: nil)
      from = caller_locations(1, 1).first.path
      unless [nil, :compiled, :rewritten].include?(plain_ruby)
        raise ArgumentError, "plain_ruby: is #{plain_ruby.inspect}. It must be :compiled or :rewritten."
      end
      (Ractor.current[FILES_NAMING_REWRITTEN] ||= []) << from if plain_ruby == :rewritten
      path = File.expand_path("#{name}.rb", File.dirname(from))
      if !DSL::PlainRuby.library_file?(path) && game_file_compiled?(from)
        RubyCompiler.record_compiled_game_file(path)
        return require(path)
      end

      # Every file running now brought this one in: a game's writer names are those of the files
      # its own file brought in (DSL::PlainRuby::InstanceVariables.changing_attributes_loaded_by).
      loaders = caller_locations.filter_map { |at| at.absolute_path }.uniq
      DSL::GameFileLoaders.record(path, loaders)
      return false if $LOADED_FEATURES.include?(path)

      RubyVM::InstructionSequence.compile(rewritten_game_file(path, File.dirname(from)), path, nil, 1).eval
      $LOADED_FEATURES << path
      true
    end

    # Is a game's file +from+ the compiler's to read? Not where a `VBlank.game` in a file running now (+from+ itself,
    # and each file that brought it in) names `plain_ruby: :rewritten`, whatever else names :compiled; else it is
    # where one names `plain_ruby: :compiled`; and where none names a front end, where VBLANK_PLAIN_RUBY does. A
    # game's file usually brings in its other files above the `VBlank.game` that names the front end, so the game
    # cannot have said it yet when they load. Public for Module#game_variables, which asks the same of the file it is
    # written in.
    #
    # Where no file running now names one, the files they bring in with `require_relative` are asked, and the files
    # those bring in: a game's front door often brings in its parts first and the file that declares the game after
    # them, so the game is declared in a file that has not loaded yet.
    def game_file_compiled?(from)
      loaders = [from, *caller_locations.filter_map(&:absolute_path)].uniq.select { |file| game_file?(file) }
      named = loaders.flat_map { |file| game_file_reading(file).front_ends }
      named = (files_brought_in(loaders) - loaders).flat_map { |file| game_file_reading(file).front_ends } if named.empty?
      return false if named.include?(:rewritten) || loaders.intersect?(Ractor.current[FILES_NAMING_REWRITTEN] || [])
      return true if named.include?(:compiled)

      plain_ruby_front_end == :compiled
    end

    private

    # Where a Ractor keeps the files that brought in game files with `plain_ruby: :rewritten`
    # (#require_game_file).
    FILES_NAMING_REWRITTEN = :vblank_files_naming_rewritten

    # What #game_file_compiled? reads of a game's file: the front ends its `game` calls name, and the files it brings
    # in with `require_relative` of a String written out, as full paths.
    GameFileReading = Data.define(:front_ends, :relatives)

    # Where a Ractor keeps the GameFileReading of each file it has read, by path and the time the file last changed.
    GAME_FILE_READINGS = :vblank_game_file_readings

    # Is +file+ a file of a game's own, which #game_file_compiled? reads: there, and not VBlank's library?
    def game_file?(file) = File.file?(file) && !DSL::PlainRuby.library_file?(file)

    # The GameFileReading of +file+, a game's file, read once a Ractor while the file is unchanged.
    def game_file_reading(file)
      readings = (Ractor.current[GAME_FILE_READINGS] ||= {})
      readings.fetch([file, File.mtime(file)]) do |key|
        tree = Prism.parse_file(file).value
        readings[key] = GameFileReading.new(front_ends: front_ends_named(tree),
                                            relatives: relatives_named(tree, File.dirname(file)))
      end
    end

    # Every game file +files+ bring in with `require_relative`, and every file those bring in, +files+ among them.
    def files_brought_in(files)
      found = []
      waiting = files.dup
      until waiting.empty?
        file = waiting.shift
        next if found.include?(file)

        found << file
        waiting.concat(game_file_reading(file).relatives)
      end
      found
    end

    # The game files the `require_relative` calls in +node+ bring in, read from +dir+: each a String written out,
    # since a path worked out cannot be read from the source.
    def relatives_named(node, dir)
      found = []
      if node.is_a?(Prism::CallNode) && node.name == :require_relative && node.receiver.nil? &&
         node.arguments&.arguments&.size == 1 && node.arguments.arguments.first.is_a?(Prism::StringNode)
        path = File.expand_path("#{node.arguments.arguments.first.unescaped.delete_suffix('.rb')}.rb", dir)
        found << path if game_file?(path)
      end
      found + node.compact_child_nodes.flat_map { |child| relatives_named(child, dir) }
    end

    # The front ends the `game` calls in +node+ name with `plain_ruby:` (:compiled, :rewritten). A setting that is not
    # a Symbol written out (`plain_ruby: mode`) cannot be read from the source, so it names none.
    def front_ends_named(node)
      found = []
      if node.is_a?(Prism::CallNode) && node.name == :game && node.arguments
        named = node.arguments.arguments.grep(Prism::KeywordHashNode).flat_map(&:elements).grep(Prism::AssocNode)
        setting = named.find { |each| each.key.is_a?(Prism::SymbolNode) && each.key.unescaped == "plain_ruby" && each.value.is_a?(Prism::SymbolNode) }
        found << setting.value.unescaped.to_sym if setting && %w[compiled rewritten].include?(setting.value.unescaped)
      end
      found + node.compact_child_nodes.flat_map { |child| front_ends_named(child) }
    end

    def rewritten_game_file(path, loaded_from)
      cache = game_file_cache if DSL::PlainRuby.library_file?(path)
      return DSL::PlainRuby.rewritten_file(path, loaded_from: loaded_from) unless cache

      cache.rewritten(path) { DSL::PlainRuby.rewritten_file(path, loaded_from: loaded_from) }
    end

    # Nil in a Ractor other than the main one, which cannot share the cache, and when it is off.
    def game_file_cache
      return nil unless Ractor.current == Ractor.main

      @game_file_cache = Cartridge::GameFileCache.for_this_process unless defined?(@game_file_cache)
      @game_file_cache
    end

    def refuse_unsaid_consoles!(title)
      raise ArgumentError, "#{title} does not say which consoles it is for. Add consoles: where the game is " \
                           "named, `VBlank.game #{title.to_s.inspect}, ...`: #{Console.how_to_name_consoles(written: 'consoles: ')}"
    end
  end
end
