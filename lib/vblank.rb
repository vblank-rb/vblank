# frozen_string_literal: true

require_relative "vblank/version"
require_relative "vblank/root"
require_relative "vblank/logger"
require_relative "vblank/ruby_before_4_1" # RUBY_BEFORE_4_1, the one switch for every Ruby 4.0 workaround

module VBlank
  # A build that stopped, whichever console or format it was for and whatever stopped it: the
  # checks found a mistake, a lowering cannot make what the game asks for, the cartridge came out
  # wrong. Each says what happened and what to do in its message, so a caller that turns a failed
  # build into words for a person rescues this one class.
  #
  # Defined here, before the modules, because each lowering's own error is one of these and is
  # defined while its module loads.
  class BuildError < StandardError; end

  # A build the checks stopped, or a cartridge that came out wrong.
  class ROMError < BuildError; end

  # A build the guardrails stopped. The build has printed the findings already, under the line
  # that says it stopped (Messages::BuildStopped), so a caller that prints this error's message
  # prints it as it is, with no second headline.
  class StoppedByChecks < ROMError; end

  # Mixed into the error of a build that stopped because the game keeps more than the console's work
  # memory holds.
  module WorkMemoryFull; end

  # A build that the check of the console's work memory stopped, and no other check.
  class StoppedByFullWorkMemory < StoppedByChecks
    include WorkMemoryFull
  end
end

# The whole library, a line for each module, and this is the only place that says so. Each one loads a
# module through a front door of its own (or, for version and pager, a single file); what is
# inside a module is that module's business and is listed in its own front door.
#
# The order is not alphabetical and cannot be. It is what each piece needs to have been defined
# before its own class bodies run, and every step of it is a dependency worth knowing about:
#
#   ir needs BUILDERROR (above, before every module), because each lowering's error, the
#     guardrails' and the colour table's are kinds of it.
#   cartridge, audio, builder, diagnostics and ir all need console first, the table of the
#     hardware's addresses and flags. It needs nothing itself, so it goes at the top.
#   ir needs audio, because a backend sizes its music player from what a tune is.
#   dsl needs IR, because a handle a game holds is a way of building a node.
#   effects needs builder, because an effect pack adds verbs to it.
#   ruby_compiler needs builder and dsl, because it compiles per-frame code into a builder's verbs,
#     called with the handles the DSL hands a game.
#   playthroughs needs console and graphics, because a comparison takes the size of the screen
#     and the colour it marks a difference in while its classes are being defined.
#
# Everything else is free to move. Adding a require here means a new module, not a new file —
# a file goes in its own module's front door.
require_relative "vblank/console"       # Hardware addresses and flags
require_relative "vblank/messages"      # What a build tells the person running it
require_relative "vblank/cartridge"     # The bytes on the card, and the card itself
require_relative "vblank/graphics"      # What a picture is made of
require_relative "vblank/audio"         # Beeps, notes and tunes
require_relative "vblank/ir"            # The op-tree a program becomes, and the backends that consume it
require_relative "vblank/dsl"           # The handles a game holds: Value, Sprite, List, Pool
require_relative "vblank/builder"       # The verbs that hand those handles back
require_relative "vblank/effects"       # The effect-pack registry, and the packs that ship by default
require_relative "vblank/ruby_compiler" # The compiler from plain Ruby to the IR, which a game opts in to
require_relative "vblank/diagnostics"   # Reading a built or running cartridge back
require_relative "vblank/playthroughs"  # Playing a cartridge with nobody at the controls
require_relative "vblank/network"       # Machines playing one match together
require_relative "vblank/bots"          # Players with no window and no person
require_relative "vblank/original"      # The player's own copy of a retail game a port is made from
require_relative "vblank/pager"         # A long report shown a screen at a time

# Must run after the last require above and before any Ractor starts: see RUBY_BEFORE_4_1's file.
VBlank.share_frozen_constants_before_4_1

module VBlank
  # A saved profile that cannot be read, or that no longer matches the game it decides for.
  class ProfileError < StandardError; end
  # Build a GBA ROM using the DSL.
  #
  # @param title [String] Game title (up to 12 chars)
  # @param code [String, nil] the 4 characters an emulator tells one cartridge from another
  #   by. Leave it out: the framework works a free one out from the title, and a code a real
  #   cartridge already carries is refused (see {GameCode}).
  # @param maker [String, nil] the 2 characters that name a publisher. Leave it out and the
  #   cartridge says it has none, which is true — "01" is Nintendo's.
  # @param validate [Boolean] run the ROM-image validation after build (default: true); only the
  #   Advance's cartridge has one, and another console's build reads this as nothing
  # @param fast_cartridge [Boolean, nil] ask the console for quick cartridge timing at boot
  #   (on unless said). Pass false to leave the cautious power-on timing alone — the
  #   escape hatch for a cartridge that can't keep up. The Game Boy Advance's alone.
  # @param fast_code [Boolean, nil] let the build work out which routines are worth keeping
  #   in the console's quick memory, where code runs about two and a half times faster
  #   (on unless said). `rom.profile` says what it chose. Pass false to stop it choosing —
  #   a routine you mark `func :name, fast: true` yourself still goes there. The Game Boy
  #   Advance's alone.
  # @param progress [VBlank::Messages::Progress] what the build says it is doing while it does it.
  #   The default says nothing; `Progress.to($stderr)` names each phase and how far it has
  #   got. See {VBlank::Messages::Progress}.
  # @param profile [true, false, String, VBlank::Diagnostics::RoutineProfile] where this game's frames
  #   really go, which decides which routines are kept in the console's quick memory.
  #
  #   True measures it: the build builds the game once, runs it, and builds it again knowing
  #   what its frames were really spent on — see {.build_measured}. Nothing has to be run or
  #   saved by hand, and nothing is guessed. It is what {Game#build_rom} asks for, so a
  #   cartridge somebody is going to play gets it.
  #
  #   False, the default here, skips the measuring and chooses from the shape of the program
  #   instead: the frame's own body first, then out along what it calls. It is the default on
  #   this method because this is the primitive — the suite builds thousands of cartridges
  #   through it to check pixels and guardrails and emitted code, and not one of them cares
  #   where a routine ended up. Measuring them all would double the suite for nothing. It is
  #   also what a reproducible build wants, since it depends on nothing but the source.
  #
  #   A path or a {RoutineProfile} uses a measurement taken earlier, for the case the automatic
  #   one cannot reach: a game measures each of its scenes, so a moment within one — a boss with
  #   half its health gone, a floor with sixty guards — has to be measured by hand and saved.
  # @return [VBlank::Cartridge::ROM] finalized ROM ready to write
  # +out+/+err+ are where the build prints — the disassembly dump_func was asked for, and the
  # warnings the guardrails found. Each takes an open stream (a StringIO, to capture them in a
  # test), the name of a file (opened and closed for you), or nil for a build that prints
  # nothing at all; they default to the process streams. See {Messages::BuildOutput}.
  # +code+ and +maker+ are the four characters an emulator tells one cartridge from another
  # by, and the two that name a publisher. Leave them out: the framework works a free code
  # out from the title (see {GameCode}), and a code a released cartridge already carries is
  # refused rather than quietly shipped.
  # +settings+ are what this one build is told, read by the game with `setting` (see
  # {Builder::Settings}) — so a variant is a value handed to one build, not something changed
  # for every build in the process.
  # +save_memory+ is how much save memory the cartridge has, in kilobytes: 8, 32, 64 or 128. Leave
  # it out and the build picks the smallest of 32, 64 and 128 that holds the game's save_data
  # records; 8, the EEPROM, a game has to ask for.
  # +stack_room+ is how many bytes of the console's quick memory the game's stack is given. Leave it
  # out and the build gives it 1024, or more for a game whose calls nest deeply; every byte held
  # for the stack is one the game's variables, lists and code cannot have.
  # +console+ is the console the cartridge is for (:gba, :gbc; see {Console::Kit}), and every build
  # names it: nothing is taken to be for the Advance.
  # +code+, +maker+, +fast_cartridge+, +fast_code+, +stack_room+ and a saved +profile+ are the Game
  # Boy Advance's alone (Cartridge::AdvanceBuild::SETTINGS): a build for another console that sets
  # one is refused.
  # +variant+ names the hardware this copy of +console+ has beyond the plain console (:superfx, a
  # Super FX 2 chip on a Super Nintendo cartridge; see {Console::Variant}), or is nil.
  # +sprite_piece_size+ is the size a console draws a sprite's pieces at, by console
  # (`{ gbc: [8, 16] }`); see {Cartridge::Options}.
  # +cartridge+ false stops once the program is checked and hands back the program, not a cartridge:
  # for a game played as Ruby (`vblank run`), which has no use for one. Every guardrail runs, and
  # what only making the cartridge finds (a game too big for it) is not asked.
  # +for_computer+ is what the game's `built_for_computer?` answers; see {Cartridge::Options}. With
  # +cartridge+ false it also gives the game the screen size it asks for (`screen :bitmap, size:`).
  # +players+ is how many players the game takes (`4`, `2..4`, or by console); see {Cartridge::Players}.
  # +consoles+ is every console the game is for, which `built_for?` may ask about; left out, it is
  # +console+ alone. A Game hands its `consoles:` here.
  # +pack_at_start+ leaves the game's data pack out of a build for a computer; see {Cartridge::Options}.
  # +on_read+, when given, is called once as the build ends, with the game that was built or
  # refused, as it was read (a Cartridge::EvaluatedGame): for a caller that needs more of what the
  # game declared than the program, such as a shell's data pack, without reading a big game a second
  # time. +features+ and +features_built+ are the game's features and the ones this build has; see
  # {Cartridge::Features}. +starts+ are what this build starts variables and lists at in place of
  # what the game declares (Cartridge::Game#starting_with). +left_out+ are the parts this build
  # leaves out altogether (Cartridge::Options). +sound+ is how all of the game's sound is played
  # (Cartridge::SoundSettings).
  def self.build(title, code: nil, maker: nil, validate: true, frame_sync: :auto, fast_cartridge: nil,
                 fast_code: nil, out: $stdout, err: $stderr, progress: Messages::Progress.silent,
                 profile: false, settings: {}, save_memory: nil, stack_room: nil, console: nil, variant: nil,
                 sprite_piece_size: {}, cartridge: true, for_computer: false, players: nil, consoles: nil,
                 pack_at_start: false, features: {}, features_built: nil, starts: {}, left_out: [], on_read: nil,
                 plain_ruby: nil, division: nil, rooms: nil, evaluated: nil, sound: nil, &block)
    refuse_plain_ruby_setting!(plain_ruby)
    # Where VBLANK_BUILD_STATS names a file and no command has opened a record, this build's own.
    # Must open before the phases are wrapped, which is done for an open record.
    stats = Messages::BuildStats.start(nil, console: console, made_by: "VBlank.build")
    progress = Messages::PhaseLog.around(progress) # each phase and its time, at VBLANK_LOG=info
    block = game_block(block, division: division, rooms: rooms) if block
    # The settings that say how the game is built travel as one value from here on (see
    # {Cartridge::Options}), checked now so a setting that cannot be right stops the build first.
    options = Cartridge::Options.new(frame_sync: frame_sync, fast_cartridge: fast_cartridge,
                                     fast_code: fast_code, save_memory: save_memory, stack_room: stack_room,
                                     console: console, variant: variant, sprite_piece_size: sprite_piece_size,
                                     for_computer: for_computer, players: players, consoles: consoles,
                                     pack_at_start: pack_at_start, features: features, features_built: features_built,
                                     starts: starts, left_out: left_out, sound: sound)
    refuse_unnamed_console!(title) if options.console.nil?
    # A measurement taken earlier is a console setting; true and false only say whether to measure.
    said = Console.console_settings_said(code: code, maker: maker, **options.to_h,
                                         profile: ([true, false].include?(profile) ? nil : profile))
    Console.refuse_unusable_console_settings!(said, consoles: [options.console], title: title, named_in: "console:")
    # Settle where this build prints before anything is read or checked, so a caller
    # that named somewhere the build cannot write is told on every build rather than on
    # the one build that finally has a warning to give (see {Messages::BuildOutput}).
    output = Messages::BuildOutput.new(out: out, err: err)
    out = output.out
    err = output.err

    # Measuring chooses what goes in a quick memory, which only some consoles have.
    kit = Console.for(options.console)
    # Before anything names the console's build: a Ractor that cannot load it is told so here
    # (IR::Backends.console_build).
    kit.load_lowering
    profile = false unless kit.measured_builds? && cartridge
    # ...and only a build that chooses. With `fast_code: false` nothing is chosen, so building the
    # game once and playing each scene would measure for a choice nobody makes, at the cost of a
    # whole second build. A measurement handed over already is left to the build to read.
    profile = false if profile == true && options.fast_code == false
    if profile == true
      return build_measured(title, code: code, maker: maker, validate: validate, out: out, err: err,
                            progress: progress, settings: settings, **options.to_h, &block)
    end

    # An +evaluated+ game handed in is one an earlier build of this game read, with the same options:
    # reading it again would give the same tree (see #build_measured).
    unless evaluated
      progress.step(Messages::PhaseLog::READING_PHASE)
      # A computer's build that makes no cartridge gives the game the screen size it asks for. One
      # that makes a cartridge (a desktop program playing the console's start-up reads the start of
      # one) is laid out on the console's screen, since the cartridge is the console's.
      evaluated = Cartridge::EvaluatedGame.new(block, options: options, progress: progress, settings: settings,
                                                      screen_as_asked: for_computer && !cartridge)
    end
    program = evaluated.program

    # The checks every build and every test player runs, in one place (IR::ProgramChecks, which
    # says what each half is for): the tree proved well-formed, then the guardrails.
    #
    # The guardrails collect every finding — its
    # plain-language explanation and the suggested fix. A warning is advisory (a
    # game loop with no frame sync, say): the build goes on. A fatal problem
    # (drawing on a tiled screen, which would leave the screen black) stops the
    # build so the mistake can't ship silently. Nothing is auto-corrected — the fix
    # is suggested, never applied (an opt-in `--auto-fix` is future work). Skipped
    # for a debug_halt build, whose tree is deliberately truncated.
    #
    # Nothing is printed here, and that is the point: the findings are held and
    # written at the end (see the ensure below). A build is a sequence of phases
    # saying how far they have got, and a paragraph of prose landing in the middle
    # of it breaks the sequence in half — the reader loses the shape of the build,
    # and on a terminal the warning lands on the line the phase is still rewriting.
    # A finding is worth reading either way; where it is worth reading is after the
    # build has finished saying what it did.
    #
    # The default checks — the always-on builtins plus anything registered (an
    # effect pack's own guardrails) — walk the IR. The rest are appended per build
    # because they report from what the run learned rather than from the tree:
    # leftover Conditions (a native-`if` slip leaves no trace there), covered
    # `wait_vblank` calls, and the software sprites, whose layer lives on the handle.
    # All are just checks in the list, so the Validator treats them alike.
    waiting = [] # the checks left for after the console's build (IR::ProgramChecks.findings_before_build!)
    if evaluated.debug_halted?
      IR::ProgramChecks.refuse_malformed!(program, progress: progress, cut_short: true)
    else
      checks = evaluated.checks(cartridge: cartridge)
      if cartridge
        before = IR::ProgramChecks.findings_before_build!(program, checks: checks, progress: progress)
        findings = before.report
        waiting = before.waiting
      else
        findings = IR::ProgramChecks.findings_for!(program, checks: checks, progress: progress)
      end
      if findings.errors.any?
        stopped_by_checks = true
        full = findings.errors.all? { |finding| finding.check == IR::Guardrails::Checks::IwramBudget::NAME }
        raise (full ? StoppedByFullWorkMemory : StoppedByChecks), Messages::BuildStopped.fix_findings_line(findings.errors.size)
      end
    end

    return program unless cartridge

    # The cartridge is made by the build the console's kit names, from the same checked tree. The
    # findings travel with the request, so what that build adds to them is printed below however
    # it ends.
    request = Cartridge::BuildRequest.new(program: program, evaluated: evaluated, findings: findings, title: title,
                                          code: code, maker: maker, validate: validate, options: options,
                                          profile: profile, progress: progress, out: out, err: err)
    # The checks left for after the build: what they find joins the rest, and a problem stops the
    # build as one found before it does. A build that stops on its way is told what they find too,
    # which would have stopped it before it got so far.
    checked = findings&.findings&.size
    add_waiting = lambda do
      next if waiting.empty?

      request.findings = IR::ProgramChecks.with_waiting_findings(request.findings, waiting, program, at: checked)
      next if request.findings.errors.empty?

      stopped_by_checks = true
      raise StoppedByChecks, Messages::BuildStopped.fix_findings_line(request.findings.errors.size)
    end
    rom = begin
      kit.builder.build(request)
    rescue BuildError
      add_waiting.call
      raise
    end
    add_waiting.call
    rom.tap do
      rom.hidden_variables = evaluated.hidden_variable_notes if rom.respond_to?(:hidden_variables=)
      rom.instance_variable_numbers = evaluated.instance_variable_numbers if rom.respond_to?(:instance_variable_numbers=)
    end
  rescue StandardError => e
    # What stops a game that plays nil tests of its sprites may have come with them, so the game is
    # built again without (Cartridge::EvaluatedGame#without_handle_tests), and what that build gives
    # or refuses stands.
    if (without_tests = evaluated&.without_handle_tests)
      Messages::BuildStats.report_outcome(:built_without_handle_tests) { "#{title} is built with its nil tests of sprites answered. With them it was refused: #{e.message.lines.first&.chomp}" }
      evaluated = findings = request = nil
      stopped_by_checks = false
      return build(title, code: code, maker: maker, validate: validate, out: out, err: err, progress: progress, profile: profile,
                          settings: settings, cartridge: cartridge, evaluated: without_tests, on_read: on_read, **options.to_h, &block)
    end
    raise unless e.is_a?(WorkMemoryFull)

    # A game that just fits its console may be stopped here for what the build itself keeps in work
    # memory (Cartridge::EvaluatedGame#with_less_in_work_memory). It is built once more without the
    # first of that, and so on until it fits or nothing is left to give up. Where the last stops
    # too, for this reason or another, what is told is why the first build stopped.
    held = StringIO.new
    rom = begin
      smaller = evaluated.with_less_in_work_memory or raise e
      build(title, code: code, maker: maker, validate: validate, out: out, err: held, progress: progress, profile: profile,
                   settings: settings, cartridge: cartridge, evaluated: smaller, **options.to_h, &block)
    rescue StandardError => stopped
      VBlank.logger.info("build") { "#{title} does not build with #{smaller.smaller_by}: #{stopped.message}" } if smaller
      raise e
    end

    why = findings&.errors&.first&.message || e.message
    Messages::BuildStats.report_outcome(:built_smaller) { "#{title} is built with #{smaller.smaller_by}. Without that it was refused: #{why}" }
    err&.write(held.string)
    evaluated = smaller
    findings = request = nil
    stopped_by_checks = false
    rom
  ensure
    on_read&.call(evaluated) if evaluated
    # However the build ended: close the line, then say what the guardrails found — with what the
    # console's build added to them, once it was handed them.
    #
    # In that order, and both here rather than where they happen. A live progress line is held
    # open and rewritten in place, so anything printed while one is open lands in the middle of
    # it — and a build that stops half way through a phase (a guardrail error, a routine that
    # will not fit) has a message to print. Putting the findings here too is what keeps them
    # after the whole run of phases instead of splitting it: they are read once the build has
    # finished telling you what it did. On the way out of an error this still runs first, so a
    # reader sees the explanation and then the line saying the build stopped.
    progress.done
    findings = request.findings if request
    # A build the findings stopped says so first, so its reader knows before the first word of
    # them that nothing was made. A game built for several consoles names this one, as the others
    # can still build.
    if stopped_by_checks
      stopped_on = [Console.described(options.console)] if cartridge && options.game_consoles.size > 1
      err.puts Messages::BuildStopped.headline(title, consoles: stopped_on)
      err.puts
    end
    findings&.print_findings(to: err)
    # A build cut short by `debug_halt` says so where it says the rest, so a test that captures
    # the build's words has these too and the terminal is spared them.
    if evaluated&.debug_halted?
      err&.puts "debug_halt stops the build here. The code after debug_halt is not in the ROM. Remove " \
                "debug_halt when you are done."
    end
    # Last of all, because the lines above are the last thing anybody prints: hand back any
    # file this build opened for itself. A stream the caller opened is left alone.
    output&.close
    stats&.finish
  end

  # What a game runs for its +block+: the plain Ruby compiler's game block (RubyCompiler), with the
  # constants it may use named in +allow+, its whole numbers divided as +division+ says
  # (RubyCompiler::Settings) and the +rooms+ its classes' objects live in. A block the compiler
  # made already is left as it is. VBlank.game and VBlank.build both choose here.
  def self.game_block(block, allow: [], division: nil, rooms: nil)
    return block if block.is_a?(RubyCompiler::GameBlock)

    RubyCompiler.game_block(block, RubyCompiler::Settings.new(allow: allow, division: division || :floor, rooms: rooms || {}))
  end

  # `plain_ruby:` once chose how plain Ruby was read. Only the compiler is
  # left, so a game that still names it is told to take it out.
  def self.refuse_plain_ruby_setting!(setting)
    return if setting.nil?

    raise ArgumentError, "VBlank.game does not take `plain_ruby:` now. The compiler builds all plain Ruby " \
                         "game code. To fix this, remove `plain_ruby:`."
  end

  def self.refuse_unnamed_console!(title)
    raise ArgumentError, "#{title} names no console to build for. Add `console:` to VBlank.build. Use " \
                         "`console: :gba` for the Game Boy Advance, or `console: :gbc` for the Game Boy Color."
  end
  private_class_method :refuse_unnamed_console!

  # Build it, run it, build it again — which is how the build knows what a game spends its
  # frames on instead of guessing.
  #
  # The one decision a build cannot measure its way to on its own is which routines to keep in
  # the console's quick memory, where code runs about two and a third times faster. The choice
  # is an input to the lowering, so it has to be made before the game it would run exists. So
  # the game is built once, with every routine left in the cartridge, since all that cartridge is
  # for is to be run and measured; and then it is built again, this time knowing, and the game is
  # read once for both.
  #
  # Nobody has to play it. A game keeps which screen it is on in a variable and the build knows
  # where that variable lives, so each scene is entered by writing it — see
  # {Profiler.survey_scenes}. Without that the measuring would only ever see a title screen,
  # which is the wrong thing to make a game fast for.
  #
  # The first build's findings are held back, and only its findings. They are about a cartridge
  # nobody gets, and they can differ from the real ones in exactly the way that matters: a
  # warning is priced with what the build decided, so the throwaway one can say a frame goes
  # over budget where the measured cartridge comfortably fits. Printing both would be printing
  # a warning that is not true of the game. For the same reason the scenes' own warnings (a slow
  # scene, a full collection) come from playing the real cartridge once more, not the first one.
  #
  # But a build that stops has to say why. A guardrail error stops the first build, and its
  # explanation is the whole point of stopping — so what was held back is let out on the way
  # past. Anything else swallows the one message an author needs.
  #
  # With no emulator there is nothing to run, and a build still has to work, so it falls back
  # to choosing from the shape of the program. `rom.profile` says which of the two happened.
  #
  # What it says while it works is one list of phases, the real build's: the first build is one
  # line of it and playing the scenes another, and what the playing found is said after the
  # real build has finished, with its findings, never in the middle of a phase.
  def self.build_measured(title, code:, maker:, out:, err:, progress:, **options, &block)
    # code/maker are passed through as they arrived, nil included — the cartridge header
    # is where a missing one is settled (see {GameCode}), and both builds below have to
    # settle it the same way or the second would measure a different cartridge.
    built = ->(**how) { build(title, code: code, maker: maker, **{ out: out, err: err, **options }.merge(how), &block) }
    return built.call(profile: false, progress: progress) unless Diagnostics::Emulator.available?

    read = nil
    first = build_once_to_measure(built, err, progress, on_read: ->(evaluated) { read = evaluated })
    survey = play_each_scene(first, progress)
    found = StringIO.new
    begin
      # The game is read once: the second build lowers the tree the first one read, since reading
      # a big game takes minutes and gives the same tree both times.
      rom = built.call(profile: Diagnostics::RoutineProfile.from_survey(survey, game: title), progress: progress,
                       evaluated: read)
      # What the playing found is said of the cartridge the author gets, played again: the first
      # one keeps every routine in the cartridge, so its frames are slower than the real ones.
      played = Diagnostics::Profiler.survey_scenes(rom, progress: Messages::Progress.silent)
      # A rate counts passes that end waiting for the screen. A game that never waits (it
      # paints a picture and halts) has none, so it has no rate to be slow by.
      waits = rom.source_program.walk.any? { |node| node.kind == :wait_vblank }
      warn_of_slow_scenes(played, found) if waits
      warn_of_collections_that_fill(played, found)
      warn_of_late_hand_overs(played, found)
      rom
    ensure
      err.write(found.string)
    end
  rescue LoadError
    # An emulator that is there and will not run. Choose from the shape of the program instead.
    progress.done
    built.call(profile: false, progress: progress)
  end

  # The first build, said as one line of the real one: its own phases are only ever that line's
  # detail, since two lists of the same phases read as a build that ran twice by mistake. What it
  # finds and what it would print is about a cartridge nobody gets, so both are held back — and
  # let out if it stops, since then its explanation is the whole point.
  def self.build_once_to_measure(built, err, progress, on_read:)
    held = StringIO.new
    # Built to be played and nothing more: what it measures is instructions, which are the same
    # wherever a routine is kept, so it does not choose what goes in the quick memory (see
    # IR::Backends::GBA::Placement::SURVEY).
    first = built.call(profile: false, out: StringIO.new, err: held, on_read: on_read,
                       fast_code: IR::Backends::GBA::Placement::SURVEY,
                       progress: progress.as_one_line("Building once to measure"))
    progress.show_detail(nil) # finished: its line says how long it took and nothing about its last phase
    first
  rescue StandardError
    progress.done
    err.write(held.string)
    raise
  end

  # Play each scene of the first build in the emulator, saying which, and close the line if that
  # fails, so what is printed next is not printed into it.
  def self.play_each_scene(first, progress)
    progress.step("Measuring each scene")
    Diagnostics::Profiler.survey_scenes(first, progress: progress)
  rescue StandardError, LoadError
    progress.done
    raise
  end

  # A game that does not keep up is said so at build time, from what the build just measured.
  #
  # This is what the framework used to guess at: a frame priced in scanlines against a budget,
  # with a warning when the total came out over. That was a second statement of what the
  # hardware costs and every mispricing was a bug. The build now runs the game to decide what
  # goes in the quick memory, so the frame rate is already in its hands and costs nothing to
  # report — and it is a fact rather than an arithmetic.
  #
  # What it looks like matters, and it is not choppiness. A game moves what it moves once per
  # pass of its loop, so fewer passes a second is less movement a second: the whole game runs
  # in slow motion, smoothly. Saying "choppy" sends a reader looking for the wrong thing.
  def self.warn_of_slow_scenes(survey, err)
    slow = survey.slow_scenes
    return if slow.empty?

    slow.each do |scene, reading|
      where = scene ? "The #{scene.inspect} scene runs" : "This game runs"
      err.puts <<~MSG

        #{where} at about #{reading.fps.round} frames a second, not 60. It does more work each
        frame than one frame has room for. Everything moves once a frame, so the whole game
        moves that much more slowly — smoothly, not choppily. To see where the frames go, call
        `rom.profile` on the built ROM.
      MSG
    end
  end

  # A game that keeps up until its collections fill is said so at build time too, and the
  # number in it is measured like the one above: the build ran the scene again with every list
  # and pool held at its capacity (see Profiler.growth_in). That is the bug a collection sized
  # for the worst moment of a game and walked item by item every frame causes — fine for the
  # whole of development, and too slow in the one session that fills it.
  #
  # It says what that run used most and no more than that: a count of uses is not a price, so the
  # names are where to start looking, not a verdict.
  def self.warn_of_collections_that_fill(survey, err)
    survey.growths.each do |growth|
      where = growth.scene ? "The #{growth.scene.inspect} scene keeps" : "This game keeps"
      named = growth.collections.map { |c| "#{c.label}, which can hold #{c.capacity}" }
      arrays = named.any? && growth.collections.all? { |c| c.label.start_with?("the ") }
      err.puts <<~MSG

        #{where} up at 60 frames a second now. If all of its #{arrays ? 'Arrays' : 'lists and pools'}
        fill, it runs at about #{growth.reading.fps.round} frames a second, and the whole game moves more slowly.
        #{collections_used_most_line(named)}To fix this, give #{collections_to_shrink_words(named)} a smaller capacity, or
        do less work for each item.
      MSG
    end
  end

  # The line naming what a full run used most, or nothing where it named none.
  def self.collections_used_most_line(named)
    return "" if named.empty?

    "#{named.one? ? 'The one that it uses most is' : 'The ones that it uses most are'}\n#{named.join(', and ')}.\n"
  end

  def self.collections_to_shrink_words(named)
    return "the lists and pools" if named.empty?

    named.one? ? "it" : "them"
  end

  # A scene that runs late on the frame the game hands over to it is said at build time too,
  # measured like the two above (see Diagnostics::HandOvers): the build handed over to each
  # scene once and read whether that frame finished. It is the one late frame no frame rate
  # shows, since every frame after it fits.
  def self.warn_of_late_hand_overs(survey, err)
    survey.late_hand_overs.each { |late| err.puts("\n#{Diagnostics::HandOvers.message(late)}") }
  end
end
