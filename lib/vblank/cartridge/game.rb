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
      UnmeasuredBuilds = Data.define(:cache, :whole_cache) do
        def initialize(cache: nil, whole_cache: nil) = super

        # The cache a build of +game+ is read from and kept in: +whole_cache+ for the handle a
        # whole-game test plays (Game#as_whole_game) where one is given, so slice builds never push
        # the whole game's out, else +cache+.
        def cache_for(game) = (game.marked_whole? && whole_cache) || cache
      end

      @unmeasured_builds = nil
      @shared_reads = nil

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

        # The run's SharedReads, or nil where every Ractor reads its games for itself.
        attr_reader :shared_reads

        # Must be set on the main Ractor before any other starts, as #unmeasured_builds= must.
        def shared_reads=(reads)
          @shared_reads = Ractor.make_shareable(reads)
        end
      end

      # The most builds (#evaluated) each Ractor keeps cached, over every game it builds: one build
      # is one game with one console, variant and set of settings.
      MOST_CACHED_BUILDS_PER_RACTOR = 8

      # +options+ is how the game is built (see {Options}), as the game set it.
      attr_reader :title, :code, :maker, :options

      # What every build of this handle is told (#with_settings), by name.
      attr_reader :settings

      # The slices the game declares in `slices:` (Cartridge::Slices), a Hash of Slice by name in
      # the order written: empty for a game that names none.
      attr_reader :slices

      # The consoles the game is for, by name (see Console::DESCRIPTIONS), in the order the game
      # wrote them. A game built for one it is not for is refused.
      attr_reader :consoles

      # The four characters that tell this game from another of the same title: the code it wrote,
      # or the one the framework works out from its title. Stable across rebuilds, so a place named
      # from it (where a window keeps save states) is still the game's after the code changes.
      def identifying_code = code || GameCode.for(title)

      # The file the game's block is written in. It tells the games of one file from another's
      # whoever loaded that file first: the test that plays every example asks
      # (test/all/examples/test_every_example_plays.rb).
      def declared_in
        written = @block.is_a?(RubyCompiler::GameBlock) ? @block.setup : @block
        written.source_location.first
      end

      # Whether the game's window, played on a computer, has a menu: it does unless the game asks
      # for none.
      def menu? = @menu

      # +options+ is part of what the cartridge is — how much save memory it has, how quickly
      # it reads — so like +code+ it is set where the game is named. +menu+ false is a game whose
      # window, played on a computer, opens no menu over the picture.
      #
      # +settings+ are what every build of this handle is told (#with_settings), by name in order of
      # name, a copy of their own so the handle can cross to another core.
      def initialize(title, consoles:, code: nil, maker: nil, block:, options: Options.new, menu: true, variants: {},
                     settings: {}, slices: {}, whole: false)
        @title = title
        @whole_game = whole
        @code = code
        @maker = maker
        @options = options
        @settings = Ractor.make_shareable(settings.to_h { |name, value| [name.to_sym, value] }.sort.to_h, copy: true)
        @menu = menu
        @consoles = Console.refuse_unknown_consoles!(consoles, setting: "consoles:")
        @variants = refuse_unusable_variants!(variants)
        @slices = Slices.refuse_unusable!(slices, features: options.features)
        refuse_piece_size_not_for_consoles!
        refuse_settings_for_other_consoles!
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
      # A game built on the compiler is a block of its own (RubyCompiler::GameBlock) holding the
      # author's block, which is cut loose first. It then has no Binding to ask for the locals
      # around it, so the compiler reads none there.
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
      # +for_computer+ builds the tree a computer's build plays (as C, a web page or Ruby): the
      # game's `built_for_computer?` answers true, and the game is given the screen size it asks for
      # (`screen :bitmap, size:`). False, the default, is the tree the console's cartridge is made
      # from, which a test plays to check the cartridge against.
      #
      # In a test run, the Ractors share one read (SharedReads): the first to ask runs the block,
      # and each other loads a copy of its own. The settings, console, variant, computer build,
      # ENV and the folder each have a read of their own. A constant, a file or a value kept on a
      # Ractor or thread of the test's own that the block reads is not looked at: the first Ractor
      # to ask decides it for every other, so a test passes what differs as a setting. While one of
      # the library's own settings that change a read is in force (ReadOverrides), nothing is
      # shared or kept, and the block runs.
      def program(settings: {}, console: @consoles.first, variant: variant_for(console), for_computer: false)
        told = merged_settings(settings)
        console = refuse_console_not_for!(console)
        reads = shared_reads_here
        return evaluated(told, console, variant, for_computer: for_computer).program unless reads

        cached_build([:program, self, told, console, variant, for_computer]) do
          reads.fetch(read_key(:program, told, console, variant, for_computer)) do
            read(told, console, variant, for_computer: for_computer).program
          end
        end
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
      # +progress+, +settings+ and +console+ are as for #build_rom. +for_computer+ is what the
      # game's `built_for_computer?` answers: true, unless the run is to stand for the cartridge's
      # game. +pack_at_start+ leaves the game's data pack out (Cartridge::Options). +on_read+ is as
      # for VBlank.build.
      #
      # The Ractors of a test run share one checked read as they share #program's, each with a
      # tree of its own and the same warnings in +err+. +progress+ reports only in the Ractor that
      # reads. A build handed +on_read+ runs the block. So does a second ask of one build in one
      # Ractor: it may be asked again because a file or a number the block reads has changed.
      def checked_program(err: $stderr, progress: Messages::Progress.silent, settings: {}, console: @consoles.first,
                          for_computer: true, pack_at_start: false, on_read: nil)
        checked = lambda do |words_to|
          build_rom(out: nil, err: words_to, progress: progress, profile: false, settings: settings, console: console,
                    cartridge: false, for_computer: for_computer, pack_at_start: pack_at_start, on_read: on_read)
        end
        key = first_shared_ask_key(:checked, settings, console, for_computer, pack_at_start) unless on_read
        return checked.call(err) unless key

        fetch_shared_build(key, err, &checked)
      end

      # What one build of a game gives a play of it: the +program+, +named_state+, which gives the
      # table of where that same build keeps each of its author's names (IR::NamedState),
      # +picture_fonts+, which gives its fonts made of its own pictures (name => Graphics::PictureFont),
      # +sprite_objects+, which gives each sprite it declared and the objects that draw it
      # (Builder#declared_sprite_objects), and +font_names+, which gives the fonts it wrote words
      # with (Builder#used_font_names).
      PlayedParts = Data.define(:program, :named_state, :picture_fonts, :sprite_objects,
                                :font_names)

      # What a play of this game is made from (Playthroughs::UnbuiltGame): the program
      # #checked_program makes, and the names' table of the build that made it. Another build
      # cannot tell this one's names: where setup is not the same each time it runs, it numbers
      # its Symbols in another order.
      #
      # The table is made only when first asked for, from the build, which is kept for it. Where
      # the Ractors of a test run share the build, its builder cannot cross, so there the table is
      # made with the build, and an error in making it is kept for whoever asks.
      #
      # +for_computer+ is as for #checked_program: false for a play held to the game's cartridge.
      def played_parts(err: $stderr, progress: Messages::Progress.silent, settings: {}, console: @consoles.first,
                       for_computer: true)
        built = nil
        checked = lambda do |words_to|
          checked_program(err: words_to, progress: progress, settings: settings, console: console,
                          for_computer: for_computer, on_read: ->(evaluated) { built = evaluated })
        end
        key = first_shared_ask_key(:played, settings, console, for_computer)
        unless key
          return PlayedParts.new(program: checked.call(err), named_state: -> { built.named_state_table },
                                 picture_fonts: -> { built.declared_picture_fonts },
                                 sprite_objects: -> { built.declared_sprite_objects },
                                 font_names: -> { built.used_font_names })
        end

        program, table, fonts, sprites, names = fetch_shared_build(key, err) do |words_to|
          [checked.call(words_to), table_or_error(built), built.declared_picture_fonts,
           built.declared_sprite_objects, built.used_font_names]
        end
        PlayedParts.new(program: program, named_state: -> { table.is_a?(Exception) ? raise(table) : table },
                        picture_fonts: -> { fonts }, sprite_objects: -> { sprites },
                        font_names: -> { names })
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

      # The same game built as the slices +names+ say, together (Cartridge::Slices): a new handle,
      # this one unchanged, and the very handle
      # `with_features(...).with_settings(...).starting_with(...)` makes of what the slices hold.
      # Their features are joined, and their settings and starts
      # merged; one the slices (or this handle) give two values is refused. No name is the game as
      # it is.
      #
      # `:silent` is VBlank's own slice, in every game: it leaves the sound out (#leaving_out), and
      # joins with the game's slices.
      #
      #   game_player.run(Cave.game.slice(:hero_room).program, frames: 60)
      def slice(*names)
        names = names.flatten.map(&:to_sym).uniq
        return self if names.empty?

        quiet = names.delete(Slices::SILENT)
        handle = quiet ? leaving_out(:sound) : self
        return handle if names.empty?

        chosen = Slices.join(@slices, names, held_settings: @settings, held_starts: @options.starts)
        handle = handle.with_features(*(@options.features_built.to_a | chosen.features)) unless chosen.features.empty?
        handle = handle.with_settings(**chosen.settings) unless chosen.settings.empty?
        chosen.starts.empty? ? handle : handle.starting_with(**chosen.starts)
      end

      # The same game built with the parts +parts+ left out altogether (Cartridge::LEFT_OUT_PARTS):
      # `:sound` builds every sound verb as nothing (Builder::SilentSound). A new handle, this one
      # unchanged. What is left out stays left out on a handle made from this one.
      def leaving_out(*parts) = with_options(@options.with(left_out: @options.left_out | parts.flatten.map(&:to_sym)))

      # This handle, kept as the whole game: the one a whole-game test plays
      # (Testing::SlicedTests), whose builds go to the whole game's cache (UnmeasuredBuilds). The
      # mark is the test kit's to make, not read from the handle's shape, since a game's helper may
      # build its whole game with a setting always given. A handle made from it is not marked.
      def as_whole_game = with_options(@options, whole: true)

      # The game as declared, before any smaller build was made of it (#slice and what it is made
      # of). Public for a failed play's report, which asks which slice a build is.
      def as_declared = with_options(@options.with(features_built: nil, starts: {}, left_out: []), settings: {})

      # Whether this handle was marked by #as_whole_game.
      def marked_whole? = @whole_game

      # Whether this handle builds what +other+ builds: the same features, settings, chosen starts
      # and parts left out. Public for Testing::SlicedTests, which refuses a slice that builds what
      # the helper's whole game builds.
      def builds_as?(other) = build_parts == other.build_parts

      # Whether this handle builds less than the game as declared: some features alone, settings,
      # chosen starts, or a part left out (#with_features, #with_settings, #starting_with,
      # #leaving_out, #slice). A file that registers such a handle (#register) has named a smaller
      # build of its own.
      def cut?
        !@options.features_built.nil? || !@settings.empty? || !@options.starts.empty? || !@options.left_out.empty?
      end

      # The same game started in a chosen state: each variable and list named in +starts+ starts at
      # the value given in place of the one its `var` or `list` declares, on top of any this handle
      # starts already. A new handle, this one unchanged. A variable that holds names starts at a
      # name (`mode: :playing`), so this picks the scene too; a list starts holding the items given.
      #
      #   started = Cave.game.starting_with(mode: :playing, lives: 1, trail: [5, 6])
      #   game_player.run(started.program, frames: 10)
      #
      # A variable a scene or routine declares takes a start too, since a `var` line's start is set
      # once at power-on wherever it is written; a list one declares is refused, since its body
      # makes it again each time it runs. A name no `var` or `list` of the build declares is refused
      # when it is built, and so is a start of the wrong kind: a list for a variable, a fraction for
      # a whole number, more items than the list holds. See Builder::ChosenStarts for why this is
      # the program built with other starts rather than a state set in a running game.
      def starting_with(**starts) = with_options(@options.with(starts: @options.starts.merge(starts)))

      # The same game told +settings+, read by `setting` in the block as a call's `settings:` is, on
      # top of any this handle has already, a later value for a name taking its place. A new handle,
      # this one unchanged. Everything that builds the handle — #program, #build_rom, a
      # CartridgeCache, a film — is told them, so a test hands one handle around and never a hash
      # beside it, and a cache keeps a build of other settings apart.
      #
      #   ROOM = Cave.game.with_features(:hero).with_settings(room: 2).starting_with(hero_x: 40)
      #
      # A call's `settings:` adds to these. A name given in both with the same value is given once;
      # with two values it is refused, since one of the two would be dropped without a word.
      def with_settings(**settings) = with_options(@options, settings: @settings.merge(settings))

      # The settings a build of this handle is told: its own (#with_settings) with +given+, a call's
      # `settings:`, added. Public for Testing::CartridgeCache, which keys a cartridge by them.
      def merged_settings(given)
        given = given.to_h { |name, value| [name.to_sym, value] }
        name = (given.keys & @settings.keys).find { |each| given[each] != @settings[each] }
        return @settings.merge(given) unless name

        raise ArgumentError, "This build gives the setting :#{name} two different values: #{@settings[name].inspect} in " \
                             "with_settings and #{given[name].inspect} in settings:. To fix this, give :#{name} one value."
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
      # +settings+ are what this build is told, as for #program, added to the handle's
      # (#with_settings).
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
      # for a computer that makes no cartridge (+cartridge+ false); see Cartridge::Options.
      # +on_read+ is as for VBlank.build.
      #
      # A test run that set Game.unmeasured_builds builds unmeasured unless +profile+ is passed, and
      # with its cache reads a plain cartridge build from there, printing nothing. +from_cache+
      # false builds it all the same: that is how the cache itself builds one.
      def build_rom(out: $stdout, err: $stderr, validate: true, progress: Messages::Progress.silent,
                    profile: Game.measured_by_default?, settings: {}, console: @consoles.first, variant: variant_for(console),
                    cartridge: true, for_computer: false, pack_at_start: false, on_read: nil, from_cache: true)
        console = refuse_console_not_for!(console)
        told = merged_settings(settings)
        cache = from_cache && profile == false && Game.unmeasured_builds&.cache_for(self)
        if cache && validate && cartridge && !for_computer && !pack_at_start && on_read.nil?
          # The call's own settings: the cache builds this handle, which adds its settings again.
          return cache.cartridge(self, console: console, variant: variant, settings: settings)
        end

        options = { code: @code, maker: @maker,
                    **@options.with(console: console, variant: variant, for_computer: for_computer, consoles: @consoles,
                                    pack_at_start: pack_at_start).to_h }
        options = options.except(*(Console.console_settings - Console.for(console).console_settings))
        # @block was made the compiler's game block when the game was declared (#game), so
        # VBlank.build leaves it as it is.
        VBlank.build(@title, validate: validate, out: out, err: err, progress: progress, profile: profile,
                              settings: told, cartridge: cartridge, on_read: on_read,
                              **options, &@block)
      end

      # A friendly output filename from the title, ending as the console's cartridges do:
      # "BIRD" -> "bird.gba", and for a Game Boy Color "bird.gbc". See ::filename_for.
      def default_filename(console: @consoles.first) = Game.filename_for(@title, console: console, consoles: @consoles)

      # The file +console+'s build of a game titled +title+ writes. Where +consoles+, the ones the
      # game is for, hold two whose files end alike (a PlayStation program and a DOS program are
      # both .exe), each of those names its console too, "bird-ps1.exe" and "bird-dos.exe", or
      # one would write over the other.
      def self.filename_for(title, console:, consoles:)
        base = title.to_s.downcase.gsub(/[^a-z0-9]+/, "_").gsub(/\A_+|_+\z/, "")
        ending = Console.described(console).extension
        console_part = "-#{console}" if consoles.count { |named| Console.described(named).extension == ending } > 1
        "#{base.empty? ? 'game' : base}#{console_part}#{ending}"
      end

      # Build this game and write a cartridge for each console it names, as `vblank build` does,
      # in the build folder beside the file that calls this (BuildFolder) — but only when that
      # file is the script Ruby was run with (`ruby game.rb`). Put it as the last line of a game
      # file so a plain run produces its cartridges, while requiring the file (a test) or loading
      # it (the `vblank` command) stays silent and writes nothing. Returns self. Unlike the
      # command, it stops at the first console whose build fails, with Ruby's own report of the
      # error; the cartridges built before it are written. A build folder that cannot be made is
      # no fault of the game's, and it stops with that message alone.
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
        folder = File.dirname(caller_path)
        BuildFolder.refuse_unusable!(folder)
        BuildYJIT.enable # This process is a build, as `vblank build`'s is
        @consoles.each do |console|
          Messages::BuildStats.recording_in(folder, console, made_by: "ruby #{File.basename(caller_path)}") do
            rom = build_rom(progress: Messages::Progress.to($stderr), settings: settings, console: console)
            path = BuildFolder.make_path(folder, default_filename(console: console))
            rom.write(path)
            $stdout.puts "Built #{Messages::ShownPath.typed_from(path, Dir.pwd)} (#{rom.size} bytes)"
          end
        end
        self
      rescue BuildFolder::Unusable => e
        abort e.message
      end

      # Make this handle the game a file names for the commands that load it (`vblank build`,
      # `vblank run`, `vblank preview`, a port's shell check), which build the last game registered
      # (VBlank.registered_games). Returns self.
      #
      # A smaller build of the game that a person names is a slice, in `slices:` where the game is
      # named (Cartridge::Slices), and the commands take it with `--slice`. Registering a smaller
      # build is the older way. A file that ends with one still builds it:
      #
      #   GAME.with_features(:hero).with_settings(rooms: 3).register
      #
      # but the commands refuse `--slice` on that file, since the two ways would disagree.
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
        written_for = Console::Description.listed(@consoles.map { |name| Console.described(name) })
        raise ArgumentError, "#{@title} is written for #{written_for}, " \
                             "not #{described.sentence_name}. A #{described.title} has a #{described.screen_width}×" \
                             "#{described.screen_height} screen. To build it for one, lay the game out from " \
                             "`screen_width` and `screen_height` rather than numbers for one screen, and say " \
                             "`consoles: %i[#{(@consoles + [console]).join(' ')}]` where the game is named." \
                             "#{border_fix_words(console)}"
      end

      private

      # The reads to share, in a Ractor of a test run. The main Ractor reads for itself, and so
      # does any thread while a setting that changes a read is in force.
      def shared_reads_here = (Game.shared_reads unless Ractor.main? || ReadOverrides.in_force?)

      # The key the Ractors of a test run share a build of +kind+ under, or nil where this ask is to
      # run the block itself: outside such a run, where the build cannot be written as bytes, or
      # where this Ractor has asked for the same build before.
      def first_shared_ask_key(kind, settings, console, for_computer, pack_at_start = false)
        return nil unless shared_reads_here

        console = refuse_console_not_for!(console)
        key = read_key(kind, merged_settings(settings), console, variant_for(console), for_computer, pack_at_start)
        key if key && record_checked_ask(key)
      end

      # What the block gives for +key+, run here or by another Ractor (SharedReads#fetch), with what
      # the build wrote for the person written to +err+. The block is handed where to write that.
      def fetch_shared_build(key, err)
        value, words = shared_reads_here.fetch(key) do
          heard = StringIO.new
          [yield(heard), heard.string]
        rescue StandardError
          print_build_words(heard.string, to: err)
          raise
        end
        print_build_words(words, to: err)
        value
      end

      # The table of names of the build +evaluated+, or the error that stopped the making of it,
      # which is an error of the play that asks and not of the build.
      def table_or_error(evaluated)
        evaluated.named_state_table
      rescue StandardError, SystemStackError => e
        e
      end

      # Notes that this Ractor asks for the shared build kept under +key+, and returns true where it
      # had not asked for it before.
      def record_checked_ask(key)
        !(Ractor.current[:vblank_checked_reads_asked] ||= Set.new).add?(Digest::SHA256.digest(key)).nil?
      end

      # What the read of one build is kept under: the process, the block, and all that the handle,
      # the call and the environment say of the build. Nil where that cannot be written as bytes,
      # and then nobody shares the read.
      def read_key(kind, settings, console, variant, for_computer, pack_at_start = false)
        Marshal.dump([kind, Process.pid, @block.object_id, @title, @code, @maker, @options.to_h, @consoles,
                      settings, console, variant, for_computer, pack_at_start, ENV.to_h, Dir.pwd])
      rescue TypeError
        nil
      end

      # What a build wrote for the person, written where this call's caller wants it.
      def print_build_words(words, to:)
        output = Messages::BuildOutput.new(out: nil, err: to)
        output.err.write(words) unless words.empty?
      ensure
        output&.close
      end

      # Is +path+ the very script Ruby was told to run? Compared as full paths so a
      # relative "examples/bird.rb" and an absolute run path still match.
      def main_script?(path)
        program = MAIN_SCRIPT
        !program.nil? && File.expand_path(path) == File.expand_path(program)
      end

      # This game with +options+ and +settings+ in place of its own: a handle of its own, not
      # registered as a game declared (VBlank.registered_games), since it is a build of one. A game
      # file that wants the commands to build it registers it itself (#register, #write_if_main).
      def with_options(options, settings: @settings, whole: false)
        self.class.new(@title, consoles: @consoles, code: @code, maker: @maker, block: @block, options: options,
                               menu: @menu, variants: @variants, settings: settings, slices: @slices, whole: whole)
      end

      # What decides what this handle builds, for #builds_as?: the features built (every one where
      # none were chosen), the settings, the chosen starts and the parts left out.
      protected def build_parts
        built = @options.features_built || @options.features.keys
        [built.sort, @settings, @options.starts, @options.left_out]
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
        cached_build([self, settings, console, variant, for_computer]) do
          read(settings, console, variant, for_computer: for_computer)
        end
      end

      # This game's block run now, cached nowhere.
      def read(settings, console, variant, for_computer:)
        Console.for(console).load_lowering # Before the game's code can name it (IR::Backends.console_build)
        EvaluatedGame.new(@block, options: @options.with(console: console, variant: variant, consoles: @consoles,
                                                         for_computer: for_computer),
                                  settings: settings, screen_as_asked: for_computer)
      end

      # What the block gives, cached under +key+ with the other builds of this Ractor.
      def cached_build(key)
        # Under a setting that changes a read, no earlier build answers and this one is not kept.
        return yield if ReadOverrides.result_changed?

        seen = (Ractor.current[:vblank_evaluated_games] ||= {})
        # Taken out and put back, so a Hash, which keeps the order entries went in, has the one
        # asked for longest ago first.
        kept = seen.delete(key) || begin
          yield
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

      # A number of players, or a setting of the sound, named for a console the game is not for is
      # refused the same way.
      def refuse_settings_for_other_consoles!
        named = { "players:" => ByConsole.console_outside(@options.players, @consoles),
                  "sound:" => @options.sound.console_outside(@consoles) }
        setting, key = named.find { |_setting, console| console }
        return if key.nil?

        raise ArgumentError, "#{@title} names #{setting} for the #{Console.described(key).title}, and the game is not " \
                             "for it. To fix this, add :#{key} to consoles:, or remove it from #{setting}."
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
    # +slices+ names smaller builds for working on one part of the game, each with the +features+ it
    # builds alone and the settings and starts it gives:
    # `slices: { hero_room: { features: %i[hero], settings: { room: 2 } } }`. A slice is built by
    # `game.slice(:hero_room)`, and by `vblank run game.rb --slice hero_room` (Cartridge::Slices).
    #
    # The block is written in normal Ruby, built by the compiler (RubyCompiler), which runs setup as
    # Ruby and compiles per-frame code from its tree. +allow+ names libraries it may use, on the
    # author's word that they are safe here. `plain_ruby:` was removed and is refused
    # (VBlank.refuse_plain_ruby_setting!).
    #
    # +sound+ is how all of the game's sound is played, `sound: { main_volume: 0.5 }`
    # (see Cartridge::SoundSettings). A game that plays a sound has its sound on without it.
    # The Sega Genesis has no main volume and refuses `main_volume:`; every other console takes it.
    # Either setting can be given by console, `sound: { main_volume: { gba: 0.5, snes: 0.75 } }`,
    # and a console not named plays as if the game gave none.
    #
    # +division+ is how `/` and `%` round a whole number: `:floor`, Ruby's and the default, or
    # `:toward_zero`. +rooms+ is how many objects of each class made as the game plays it may keep
    # at once, `rooms: { Ball => 16 }` (RubyCompiler::ObjectRoom).
    def game(title, code: nil, maker: nil, frame_sync: :auto, fast_cartridge: nil, fast_code: nil,
             save_memory: nil, stack_room: nil, consoles: nil, menu: true, variants: {}, sprite_piece_size: {},
             players: nil, features: {}, slices: {}, allow: [], plain_ruby: nil, division: nil, rooms: nil,
             sound: nil, &block)
      VBlank.refuse_plain_ruby_setting!(plain_ruby)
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
                                       sprite_piece_size: sprite_piece_size, players: players, features: features,
                                       sound: sound)
      block = VBlank.game_block(block, allow: allow, division: division, rooms: rooms)
      handle = Cartridge::Game.new(title, code: code, maker: maker, block: block, options: options, consoles: consoles,
                                          menu: menu, variants: variants, slices: slices)
      handle.register
    end

    private

    def refuse_unsaid_consoles!(title)
      raise ArgumentError, "#{title} does not say which consoles it is for. Add consoles: where the game is " \
                           "named, `VBlank.game #{title.to_s.inspect}, ...`: #{Console.how_to_name_consoles(written: 'consoles: ')}"
    end
  end
end
