# frozen_string_literal: true

module VBlank
  module Testing
    # Which lowering a run of a suite tests, named in one setting, and which test files that run
    # loads. Both the rake tasks (RakeTasks) and the tests themselves (Testing.lowering) read it
    # from here, so the two cannot answer differently.
    #
    # A game is played four ways, and once more for each cartridge console it is for besides the
    # Advance (see Run#console). The GBA lowering's run plays it on the interpreter
    # (Backends::Reference), which is what the cartridge is checked against; the native
    # lowering's run builds it as C and plays that, the JavaScript lowering's run builds it as
    # JavaScript and plays that under node, the Ruby lowering's builds it as Ruby and plays that
    # in a Ruby of its own, and the Game Boy Color lowering's builds it as a
    # Game Boy Color cartridge and plays that in the emulator, each checked against the
    # interpreter on every frame. A test written once plays on whichever the run is for.
    #
    # Each lowering's run is one record (runs), and everything in the testing kit that differs from
    # one run to the next reads it from there: the rake tasks, the player a test is handed, the
    # skips, what a run is started with. A lowering joins the kit as a record here.
    module Lowering
      # What the testing kit knows of one lowering's run:
      #
      #   name     what VBLANK_LOWERING and `rake test:lowering:<name>` call it
      #   title    what a sentence calls it: "the GBA lowering", "this JavaScript run"
      #   console  the console the run plays a game as (see Console::DESCRIPTIONS). The native,
      #            JavaScript and Ruby builds can be built as any console, and their runs play the
      #            suite once for each console the game is for (Lowering.consoles_for); this is
      #            the one they play as when told nothing else
      #   checked  whether the run plays the game itself, built for another machine and checked
      #            against the interpreter, rather than the interpreter alone. Such a run has no
      #            Advance cartridge to check
      #   ractors  whether the run plays its tests in Ractors through minitest-ractor when the
      #            suite asks for them (RactorSettings), so a test that reaches state the whole
      #            process shares is reported. A run that does not spreads its tests over
      #            processes instead (Processes), and never checks for shared state. A test in a
      #            Ractor can start a program, so that is no reason to stay in processes; a run
      #            moves once its tests pass in Ractors and it is measured no slower there
      #   does     what `rake -T` says the run does
      #   needs    the program it needs besides Ruby, or nil
      #   player   the class `game_player` makes one of on the run, by its name inside VBlank:
      #            the classes are loaded with the whole library, and a Rakefile reads these
      #            records without it. Nil for a run that plays its console's own cartridge,
      #            whose player is made from the console's kit (CartridgeCheckedPlayer.for)
      #   yjit   whether YJIT, Ruby's compiler of hot methods to machine code, makes the run
      #            faster, as measured: it does for the native and JavaScript runs and makes the
      #            Game Boy Color's slower. A run in Ractors is played without it whatever this
      #            holds (TestTask#yjit?)
      #   roomy_heap  whether a run in Ractors is given RactorSettings' roomy heap (TestTask), where
      #            measured to pay: every Ractor shares one heap, and Ruby's default collects so
      #            often under many of them that it made the Super Nintendo run much slower than
      #            in processes. A setting already in the environment wins
      Run = Data.define(:name, :title, :console, :checked, :ractors, :does, :needs, :player, :yjit, :roomy_heap) do
        alias_method :checked?, :checked
        alias_method :ractors?, :ractors
        alias_method :yjit?, :yjit
        alias_method :roomy_heap?, :roomy_heap

        # The class `game_player` makes one of on this run.
        def player_class = player ? VBlank.const_get(player) : Testing::CartridgeCheckedPlayer.for(console)

        # Whether the run can play a game as any console: one built for a runtime (C, JavaScript,
        # Ruby), which is told the console when the game is built. The interpreter's run and a
        # cartridge's play their own console alone. +console+ above is then the one it plays as
        # when nothing asks otherwise.
        def plays_any_console? = checked && !player.nil?

        # Whether the run plays a game as +played+: any console, for a run that plays any; its own and no
        # other for the rest.
        def plays?(played) = plays_any_console? || played == console
      end

      # In the order `rake test` plays them.
      RUNS = Ractor.make_shareable([
                                     Run.new(name: :gba, title: "GBA", console: :gba, checked: false, ractors: true,
                                             does: "the game on the interpreter", needs: nil,
                                             player: "Testing::InterpreterPlayer", yjit: true, roomy_heap: false),
                                     Run.new(name: :native, title: "native", console: :gba, checked: true, ractors: false,
                                             does: "the game built as C, checked against the interpreter",
                                             needs: "zig", player: "Testing::CheckedPlayer", yjit: true, roomy_heap: false),
                                     Run.new(name: :js, title: "JavaScript", console: :gba, checked: true, ractors: false,
                                             does: "the game built as JavaScript, checked against the interpreter",
                                             needs: "node", player: "Testing::JSCheckedPlayer", yjit: true, roomy_heap: false),
                                     Run.new(name: :ruby, title: "Ruby", console: :gba, checked: true, ractors: false,
                                             does: "the game built as Ruby, checked against the interpreter",
                                             needs: nil, player: "Testing::RubyCheckedPlayer", yjit: true, roomy_heap: false),
                                     Run.new(name: :gbc, title: "Game Boy Color", console: :gbc, checked: true, ractors: false,
                                             does: "the game built as a Game Boy Color cartridge, played in the " \
                                                   "emulator and checked against the interpreter",
                                             needs: nil, player: nil, yjit: false, roomy_heap: false),
                                     Run.new(name: :snes, title: "Super Nintendo", console: :snes, checked: true, ractors: true,
                                             does: "the game built as a Super Nintendo cartridge, played in bsnes " \
                                                   "and checked against the interpreter",
                                             needs: nil, player: nil, yjit: true, roomy_heap: true),
                                     Run.new(name: :genesis, title: "Sega Genesis", console: :genesis, checked: true, ractors: false,
                                             does: "the game built as a Sega Genesis cartridge, played in Genesis " \
                                                   "Plus GX and checked against the interpreter",
                                             needs: nil, player: nil, yjit: true, roomy_heap: false),
                                     Run.new(name: :ps1, title: "PlayStation", console: :ps1, checked: true, ractors: false,
                                             does: "the game built as a PlayStation program, played in Beetle PSX " \
                                                   "and checked against the interpreter",
                                             needs: nil, player: nil, yjit: true, roomy_heap: false),
                                     Run.new(name: :dos, title: "DOS", console: :dos, checked: true, ractors: false,
                                             does: "the game built as a DOS program, played in DOSBox " \
                                                   "and checked against the interpreter",
                                             needs: nil, player: nil, yjit: true, roomy_heap: false)
                                   ])

      # The setting a run's lowering is read from: each run but the GBA lowering's sets it to its
      # name ("native", "js", "gbc"); left alone it is the GBA lowering's run.
      SETTING = "VBLANK_LOWERING"
      # Set to anything, a run stops at its first failing test and no later run starts (Testing::FailFast).
      FAIL_FAST_SETTING = "FAIL_FAST"
      # What a run's test processes are told of it, by TestTask: FAIL_FAST is the person's choice and
      # is not handed on, as console is not, or a test that starts a rake of its own would stop early.
      STOPS_AT_FAILURE_SETTING = "VBLANK_STOPS_AT_FAILURE"
      # Set to anything, `rake test:all` picks up where FAIL_FAST stopped it (RunProgress).
      RESUME_SETTING = "RESUME"
      # The file a run's test process adds its results to and reads what passed from, by TestTask.
      RECORD_SETTING = "VBLANK_RUN_RECORD"
      NAMES = Ractor.make_shareable(RUNS.map(&:name))

      module_function

      # The test files the list at +path+ names: a file a line, blank lines and # comments left out.
      def golden_files(path) = File.readlines(path, chomp: true).map(&:strip).reject { |line| line.empty? || line.start_with?("#") }

      # The record of the lowering named +name+, refusing a name no lowering has.
      def run_named(name) = RUNS.find { |run| run.name == name } || refuse_unknown_lowering!(name)

      # The lowerings whose runs play a game for +consoles+ (Symbols), in the order `rake test`
      # plays them.
      def lowerings_for(consoles)
        RUNS.select { |run| consoles.any? { |played| run.plays?(played) } }.map(&:name)
      end

      # The consoles +run+ plays a game for +consoles+ as, one run of the suite each: every one of
      # them on a runtime's run, and the run's own console on the rest.
      def consoles_for(run, consoles) = consoles.select { |played| run.plays?(played) }

      # The lowering +env+ names, refusing one there is not.
      def from(env)
        lowering = env.fetch(SETTING, "gba").to_sym
        return lowering if NAMES.include?(lowering)

        raise ArgumentError, "#{SETTING} is #{lowering}. A run can test #{in_words(NAMES)}."
      end

      # The setting that plays a run's games as another console. Only a run whose game is built for
      # a runtime (C, JavaScript, Ruby) can take it, since the runtime is told the console when the
      # game is built; a cartridge's run plays its own console's cartridge and nothing else.
      CONSOLE_SETTING = "CONSOLE"

      # The console a run's test processes play as, which TestTask hands them. Console is the
      # person's choice of which runs to play, so it is not handed on: a test that starts a rake
      # of its own would have that rake leave out every run but one.
      PLAYED_AS_SETTING = "VBLANK_CONSOLE"

      # The console console names in +env+, as its Symbol, or nil when it is unset or empty. A name
      # no console has is refused.
      def named_console(env)
        named = env[CONSOLE_SETTING]
        Console.named(named) unless named.nil? || named.empty?
      end

      # The console +run+ plays a game as, given +env+: the run's own, or the one VBLANK_CONSOLE
      # names, or console for a test file played without the rake tasks.
      def console_from(env, run)
        played_as = env[PLAYED_AS_SETTING]
        console = played_as.nil? || played_as.empty? ? named_console(env) : Console.named(played_as)
        return run.console if console.nil?
        return console if run.plays?(console)

        others = RUNS.select { |other| other.plays_any_console? && other.plays?(console) }.map(&:name)
        raise ArgumentError, "#{CONSOLE_SETTING} is #{console}, but the #{run.title} run does not play a game as the " \
                             "#{Console.for(console).title}. Leave #{CONSOLE_SETTING} out, or pick the " \
                             "#{in_words(others)} run."
      end

      # The settings of a run of `rake test:consoles` (ConsolesTask), which checks each `play` on
      # one console's build: that console, and the file its counts are written to.
      CHECKED_CONSOLE_SETTING = "VBLANK_PLAY_CONSOLE"
      CONSOLE_REPORT_SETTING = "VBLANK_CONSOLE_REPORT"

      # THE SETTING THAT PLAYS A RUN'S GAMES AS A VARIANT OF ITS CONSOLE (Console::Variant): `VARIANT=mode_x
      # rake test:lowering:dos` builds every game of the run as DOS's :mode_x, the screen of another size,
      # so a variant's build is held to everything the plain console's is without a second copy of the
      # tests. A game that names a variant itself (`variants:`) keeps its own. It works as CONSOLE does:
      # with any task, and a run whose console has no variant of that name plays nothing and says so.
      VARIANT_SETTING = "VARIANT"

      # The variant a run's test processes build as, which TestTask hands them. VARIANT is the person's
      # choice of which runs to play, so it is not handed on, as CONSOLE is not (PLAYED_AS_SETTING).
      BUILT_AS_SETTING = "VBLANK_VARIANT"

      # The variant VARIANT names in +env+, as a Symbol, or nil when it is unset or empty.
      def named_variant(env)
        named = env[VARIANT_SETTING]
        named.to_sym unless named.nil? || named.empty?
      end

      # Whether +console+ (its name) has the variant named +variant+.
      def variant_of?(console, variant) = Console.for(console).variants.key?(variant)

      # The variant a run playing games as +console+ builds them as, given +env+: the one VBLANK_VARIANT
      # names, or VARIANT for a test file played without the rake tasks, or nil for the plain console. A
      # name VARIANT gives that the console has no variant by is refused (Console::Kit#variant). One handed
      # down is another console's when a test starts a suite of its own as that console, which is then
      # played plain.
      def variant_from(env, console)
        built_as = env[BUILT_AS_SETTING]
        return Console.for(console).variant(named_variant(env))&.name if built_as.nil? || built_as.empty?

        built_as.to_sym if variant_of?(console, built_as.to_sym)
      end

      def refuse_unknown_lowering!(name)
        raise ArgumentError, "There is no lowering named #{name.inspect}. Name " \
                             "#{in_words(NAMES.map(&:inspect))}."
      end

      # A list said the way a sentence says one: "gba, native or js".
      def in_words(names)
        *most, last = names.map(&:to_s)
        most.empty? ? last : "#{most.join(', ')} or #{last}"
      end

      # The files +lowering+'s run loads, playing games as +console+ (the run's own unless told):
      # every one of +files+ but those in a folder another lowering or another console owns.
      #
      # +folders+ names a lowering's own, `{ gba: [...], native: [...], js: [...] }`: a test there
      # is about that lowering's output — the ARM a cartridge is made of, the C the game is built
      # as — and no other lowering's run loads it. +console_folders+ names a console's own,
      # `{ gba: [...], gbc: [...] }`: a test there asks what only that console's hardware can do,
      # and every run playing games as that console loads it, whichever lowering it is, while a
      # run playing them as another console never does. Every test outside them all is about the
      # game, and every run loads it.
      def files_for(lowering, console: run_named(lowering).console, files:, folders: {}, console_folders: {})
        own = folders.fetch(lowering, []) + console_folders.fetch(console, [])
        others = [*folders.values, *console_folders.values].flatten - own
        files.reject { |path| others.any? { |dir| path.start_with?("#{dir}/") } }
      end
    end
  end
end
