# frozen_string_literal: true

require "test_helper"

# What a case in test/all/vblank/console/answers/ is: the smallest game that uses a verb, what a
# player sees of it, and the same game without it. What the case is held to is the console's answer
# (Console::Answers), and each run plays it on its own console's build:
#
# - works: the build makes the game, its picture is the interpreter's, and it shows what the case
#   names. A game that only builds proves nothing.
# - refused: the build stops and says the answer's words. And the refusal is real: with it lifted,
#   no check stops the build, and the build either stops on the same part or draws that part
#   wrong. A build that fails at something else proves nothing.
# - wrong: the game builds and draws the part wrong.
#
# A case of a part is held to what Console::Answers gives a reader for that part
# (#part_answer). Where the part has nothing against it of its own and needs a part the console
# refuses, the case's game is held to that part's refusal, so the "no" is proved by this game,
# and it fails when the need is made and the table is not changed. Each other refused need must
# stop the build too, so a need that is not one fails.
#
# Whatever the answer, the interpreter must show what the case names, as this run's console, at
# least one colour of it must not be the empty screen's, and the game `without:` the verb or the
# part must not show it. So an answer changed in the table fails its case, whichever way it was
# changed.
#
# A case whose verb does nothing without another verb names that one with `needs:`, a pair written
# in Console::Answers::VERB_NEEDS. Where this run's console refuses the needed verb and would take
# the verb itself, the case is held to that refusal in place of the verb's answer: the interpreter
# shows the case past it, and the build stops the case's game, and the same game without the verb,
# in the needed verb's words. That the refusal is real is for the needed verb's own case to prove.
# A console that has the needed verb plays the case as any other. `needs:` fails where the table
# does not give the pair, where it names no verb, or a verb no console refuses. A case of a part of
# such a verb names it too, since the part does nothing without the needed verb either.
#
# A verb that changes what is heard and nothing on the screen has `hears: true` and no `shows:`.
# The interpreter must hear the game unlike the game without it. A console where it works is held
# to the interpreter's sound, entry for entry and wake for wake, by the run's checked player; a
# console where it is refused, with the refusal lifted, stops on it or is heard at its speakers as
# the game without it.
#
# A case whose game is also written with a verb that a console refuses whole, and that has a case
# of its own, names it with `beside:`. That refusal is lifted for the case, so the case is held to
# its own part. A build that makes none of that verb can still stop on it once lifted (the
# PlayStation's makes no tiles that take turns, for one): there `says:` and `stops:` name that
# stop, and the game `without:` the part leaves the verb out.
#
# A case of a part on a console that refuses the whole verb is held to the verb's refusal, and
# that the refusal is real is for the verb's own case to prove.
#
# A computer's build (as C, JavaScript or Ruby) is not the console's: there a refused case is
# held only to the console's refusal, and a wrong one only to building.
#
# A case is one call in a test method, and test_every_answer_has_a_case.rb reads the calls, so
# the verb and the part are written out as symbols, the method calls the verb, and the case is
# not under a condition:
#
#   plain = proc { ...the same game, without mirror... }
#   assert_answer :mirror, shows: { [41, 44] => :yellow }, without: plain do
#     ...a game...
#   end
module AnswerCases
  include VBlank::Testing::Pictures

  # A build that stops says so with one of these.
  BUILD_STOPS = [VBlank::BuildError, ArgumentError].freeze

  # How a check of a picture against the interpreter's names a difference.
  PICTURE_DIFFERS = "the picture differs"

  # The fewest words a phrase of a build's message has, so that it says which part is at fault.
  LEAST_PHRASE_WORDS = 3

  # A case's game: its program for this run's console, and the console's build of it.
  CaseGame = Data.define(:program, :build)

  # The frames a lifted build and the game without the part are heard for, each as the
  # cartridge's speakers put it out.
  HEARD_FRAMES = 90

  # +shows+ is the colour wanted at each [x, y] after +frames+ passes of the game. +without+ is the
  # same game without the verb (or without +limit+'s part), in the form the game is in: a proc for
  # a block, or for +program+ a lambda that returns a program. +limit+ names the part of the verb
  # the case is of (Console::Answers::PARTS). The game is the block, or +program+ for one made of a
  # test's fixtures. +needs+ is the verb the whole of +verb+ needs.
  #
  # +says+ is a phrase of the build's own refusal, for a part another of the build's checks
  # refuses; the answer's words must have the phrase too. +stops+ is a phrase of what the build
  # says where it stops with the refusal lifted, where that is not +says+. Each is one phrase, or
  # one for each console by name where their builds say different things. Where the part is
  # refused for a part it needs, they are phrases of that part's refusal. +hears+ holds the case
  # to what is heard, in place of +shows+.
  private def assert_answer(verb, beside: nil, **case_of, &game)
    return assert_case(verb, **case_of, &game) unless beside && console_answers.answer(beside).refused?

    VBlank::Console::Answers.lifting_refusals([[beside, nil]]) { assert_case(verb, **case_of, &game) }
  end

  # #assert_answer's case, with what it is written beside lifted.
  private def assert_case(verb, without:, shows: nil, hears: false, limit: nil, needs: nil, frames: 6, says: nil,
                            stops: nil, program: nil, &game)
    flunk "give one of `shows:` and `hears:`." unless shows.nil? == hears
    answers = console_answers
    answers.answer(verb) or flunk "the #{game_console} table has no answer for `#{verb}`. Add a row to it."
    if (needed = refused_need(answers, verb, needs, limit))
      made = case_game(program, game)
      plain = program ? case_game(without, nil) : case_game(nil, without)
      return assert_held_to_need(made, plain, shows, frames, verb: verb, needs: needs, words: needed, says: says)
    end
    refused_verb, refused_part = refusing_part(answers, verb, limit)
    answer = answers.answer(refused_verb)
    shortfall = refused_part && answer.limit(refused_part)
    ruling = shortfall || answer
    what = part_name(verb, limit)
    what = "#{what}, which needs #{part_name(refused_verb, refused_part)}," unless [verb, limit] == [refused_verb, refused_part]
    made = case_game(program, game)
    plain = program ? case_game(without, nil) : case_game(nil, without)
    # A needed verb that this console refuses too is lifted with the case's own.
    needed_verb = needs
    needs = every_need(answers, verb, limit)
    lifted = [[verb, limit], *needs, *([[needed_verb, nil]] if needed_verb)]
    words = shortfall ? ruling.words : answers.words_of(refused_verb)
    says = phrase_of(says, words: (words if ruling.verdict == :refused))
    stops = phrase_of(stops) || says
    # The answer key has the refusal too where it answers as the console, so it is asked past it.
    VBlank::Console::Answers.lifting_refusals(ruling.verdict == :refused ? lifted : []) do
      next assert_interpreter_hears(made, plain, frames, what: what) if hears

      assert_interpreter_shows(made, shows, frames)
      assert_interpreter_does_not_show(plain, shows, frames, what: what)
    end
    case ruling.verdict
    when :works
      next_step = hears ? -> { assert_console_sounds(made, frames, what: what) } : -> { assert_console_shows(made, shows, frames, what: what) }
      next_step.call
      assert_console_hears_apart(made, plain, what: what) if hears
    when :refused
      prove = !(limit && !shortfall)
      assert_console_refuses(made, plain, frames, lifted: lifted, says: says || words[0, 60], names: (verb unless limit),
                                                  stops: stops, because: ruling.because, what: what, hears: hears, prove: prove)
      assert_console_refuses_each_need(made, answers, needs - [[refused_verb, refused_part]], lifted: lifted, what: what)
    when :wrong then assert_console_comes_out_wrong(made, plain, frames, what: what)
    end
  end

  # The words this run's console refuses +needs+ in, the verb the whole of +verb+ needs, where it
  # does and would take +verb+ itself. Nil where the case is played as any other.
  private def refused_need(answers, verb, needs, limit)
    return unless needs

    if limit && verb_needs[verb] != needs
      flunk "`needs:` is for what VERB_NEEDS gives a verb. A part names what else it needs in PART_NEEDS."
    end
    unless verb_needs[verb] == needs
      flunk "VERB_NEEDS does not give `#{verb}` the need `#{needs}`. Add the pair there, or take `needs:` out."
    end
    needed = answers.answer(needs)
    flunk "`needs: :#{needs}` names no verb of the #{game_console} table. Name the verb `#{verb}` needs." unless needed
    if every_console_answers.none? { |table| table.answer(needs)&.refused? }
      flunk "no console refuses `#{needs}`, so `needs:` on the case of `#{verb}` does nothing. Take it out."
    end
    answers.words_of(needs) if needed.refused? && answers.answer(verb).works?
  end

  # A console that refuses +needs+ stops +game+, which uses +verb+, and +plain+, which does not,
  # in the words it refuses +needs+ in. The interpreter shows the case past that refusal.
  private def assert_held_to_need(game, plain, shows, frames, verb:, needs:, words:, says:)
    phrase = phrase_of(says, words: words) || words[0, 60]
    VBlank::Console::Answers.lifting_refusals([[needs, nil]]) do
      assert_interpreter_shows(game, shows, frames)
      assert_interpreter_does_not_show(plain, shows, frames, what: part_name(verb, nil))
    end
    [game, plain].each do |built|
      error = stop_of_build(built, *BUILD_STOPS)
      flunk "`#{needs}` is answered refused, and the #{game_console} build makes it. Change the answer to works." unless error
      assert_includes squish(error.message), squish(phrase)
      assert_includes error.message, "`#{needs}"
    end
  end

  # The [verb, part] whose refusal is what a reader sees for +limit+ of +verb+: itself, or the
  # part it needs.
  private def refusing_part(answers, verb, limit)
    needed = limit && answers.part_answer(verb, limit).needs
    needed ? refusing_part(answers, needed.verb, needed.key) : [verb, limit]
  end

  # Every [verb, part] that +limit+ of +verb+ needs, and that those need.
  private def every_need(answers, verb, limit)
    answers.part_needs(verb, limit).flat_map { |need| [need, *every_need(answers, *need)] }
  end

  private def part_name(verb, limit) = "`#{verb}`#{" (#{limit})" if limit}"

  # Each of +needs+ the console refuses stops the case's game in its own words where every other
  # refusal of the case is lifted.
  private def assert_console_refuses_each_need(game, answers, needs, lifted:, what:)
    return if VBlank::Testing.computer_run?

    needs.each do |need|
      part = answers.part_answer(*need)
      next if part.shown == :yes

      fault = "#{what} needs #{part_name(*need)}, and the build does not refuse the case's game for that. " \
              "Take the need out of PART_NEEDS, or make the case use the part."
      VBlank::Console::Answers.lifting_refusals(lifted - [need]) do
        error = stop_of_build(game, *BUILD_STOPS)
        flunk fault unless error
        assert_includes squish(error.message), squish(part.words[0, 60]), fault
      end
    end
  end

  # The table this run's console answers from. A test of this helper gives a made-up one.
  private def console_answers = VBlank::Console.for(game_console).answers

  # Every console's table.
  private def every_console_answers = VBlank::Console.kits.map(&:answers)

  # The pairs a case can name in `needs:`.
  private def verb_needs = VBlank::Console::Answers::VERB_NEEDS

  # The phrase of +given+ for this run's console, or nil where none was given: long enough to say
  # which part is at fault and, where +words+ is what the answer says, one that says it too.
  private def phrase_of(given, words: nil)
    phrase = given.is_a?(Hash) ? given[game_console] : given
    return unless phrase

    assert_operator phrase.split.length, :>=, LEAST_PHRASE_WORDS, "#{phrase.inspect} is too loose. Give three words or more."
    assert_includes squish(words), squish(phrase), "the answer's words must say this too, so change them or the phrase" if words
    phrase
  end

  private def squish(text) = text.gsub(/\s+/, " ")

  # A block's game is built as VBlank.build builds it, so a refusal only that makes (a listing,
  # `dump_func`) is asked too. A program's is checked and lowered, since it has no block.
  private def case_game(program, block)
    made = program || -> { VBlank.game("ANSWER", consoles: [game_console], &block).program(console: game_console) }
    for_console = -> { case_program(made) }
    build = program ? -> { cartridge_of(for_console.call) } : -> { cartridge_of_block(block) }
    CaseGame.new(program: for_console, build: build)
  end

  # The program of a case, as a program for this run's console.
  private def case_program(program)
    made = program.call
    return made if made.console

    made.copy.tap { |copy| copy.console = game_console }
  end

  # The interpreter's picture of +program+, as this run's console, after +frames+ passes.
  private def interpreter_picture(program, frames)
    VBlank::IR::Backends::Reference.new.run(program, frames: frames).screen.shown
  end

  # The answer key: the interpreter, as this run's console, shows what the case names, and not
  # only what an empty screen shows.
  private def assert_interpreter_shows(game, shows, frames)
    program = game.program.call
    picture = interpreter_picture(program, frames)
    wanted = shows.transform_values { |color| shown(color) }

    assert_equal wanted, shows.keys.to_h { |at| [at, pixel_at(picture, *at)] }, "the interpreter does not show what the case names"
    assert wanted.values.any? { |color| color != empty_screen_color(program) },
           "the case names only the colour of the empty screen, which shows without the verb. Name a point the verb draws."
  end

  # The interpreter's log of what +game+ plays: each sound, on which frame and by which wake of
  # the sound driver.
  private def interpreter_sound(game, frames)
    VBlank::IR::Backends::Reference.new.run(game.program.call, frames: frames).timed_audio
  end

  private def assert_interpreter_hears(game, plain, frames, what:)
    refute_equal interpreter_sound(plain, frames), interpreter_sound(game, frames),
                 "the interpreter hears the game without #{what} the same, so the case proves nothing about it"
  end

  # The console's build, held to the interpreter's sound by the run's checked player. The Advance's
  # own run reads its cartridge in the emulator and compares no sound, so no case of a verb that
  # works there can be held to it yet.
  private def assert_console_sounds(game, frames, what:)
    flunk "#{what} is answered works, and this run compares no sound. Hold it on the console's run." unless VBlank::Testing.checked?

    game_player.run(game.program.call, frames: frames)
  rescue Minitest::Skip => e
    # A computer build can lack what the console's own build has. The console's own cannot.
    raise if VBlank::Testing.computer_run?

    flunk "#{what} is answered works, and the #{game_console} build does not make it. Change the answer to refused: #{e.message}"
  rescue *BUILD_STOPS => e
    flunk "#{what} is answered works, and the #{game_console} build stops. Change the answer to refused. It said: #{e.message}"
  rescue Minitest::Assertion => e
    flunk "#{what} is answered works, and it does not sound as the interpreter does. Change the answer to wrong " \
          "or refused. #{e.message}"
  end

  # The console's build of +game+ is heard at its speakers unlike its build of the game without
  # the part, so a build that did not make it would not pass. A computer's run has no such build.
  private def assert_console_hears_apart(game, plain, what:)
    return if VBlank::Testing.computer_run?
    return unless heard_alike(plain, game).alike?

    flunk "the console is heard the same with and without #{what}, so the case cannot fail there. " \
          "Give the game a sound that #{what} changes."
  end

  # The two builds, +plain+'s and +game+'s, played with nothing pressed and compared by ear.
  private def heard_alike(plain, game)
    tape = VBlank.playthrough("answer case: heard") { wait frames: HEARD_FRAMES }
    VBlank::Playthroughs::HeardComparison.play(tape, plain.build.call, game.build.call)
  end

  # With its refusal lifted the build of +game+ is heard at its speakers as the game without the
  # part is, so the build does not make it.
  private def assert_build_does_not_hear(game, plain, what:)
    compared = heard_alike(plain, game)
    assert compared.alike?, (compared.alike? ? nil : "with #{what} lifted, the build is heard unlike the game without it, " \
                                                    "so it makes something of it. Change the answer. " \
                                                    "#{VBlank::Testing::HeardAlike.difference_message(compared)}")
  end

  # What the case names is what only the verb or the part draws.
  private def assert_interpreter_does_not_show(plain, shows, frames, what:)
    picture = interpreter_picture(plain.program.call, frames)
    return if shows.any? { |at, color| pixel_at(picture, *at) != shown(color) }

    flunk "the game without #{what} shows the same, so the case names nothing that #{what} changes. " \
          "Name a point that it draws."
  end

  # The colour of the screen where nothing is drawn: the backdrop the game's `screen` names, or
  # black.
  private def empty_screen_color(program)
    shown(program.walk.find { |node| node.kind == :screen }&.backdrop || 0)
  end

  private def assert_console_shows(game, shows, frames, what:)
    pixel = console_pixels(game.program.call, frames)
    wanted = shows.transform_values { |color| shown(color) }

    assert_equal wanted, shows.keys.to_h { |at| [at, pixel.call(*at)] }
  rescue Minitest::Skip => e
    # A computer build can lack what the console's own build has. The console's own cannot.
    raise if VBlank::Testing.computer_run?

    flunk "#{what} is answered works, and the #{game_console} build does not make it. Change the answer to refused: #{e.message}"
  rescue *BUILD_STOPS => e
    flunk "#{what} is answered works, and the #{game_console} build stops. Change the answer to refused. It said: #{e.message}"
  rescue Minitest::Assertion => e
    flunk "#{what} is answered works, and the picture is not what the case names. Change the answer to wrong " \
          "or refused. #{e.message}"
  end

  # What the console's build of +program+ shows, as a lambda from x and y: the cartridge read in
  # the emulator, or the lowered build's picture on a run that plays one. Either way every frame
  # up to +frames+ is compared with the interpreter's, so a build a frame late does not pass.
  private def console_pixels(program, frames)
    if VBlank::Testing.checked?
      screen = game_player.run(program, frames: frames).screen
      return ->(x, y) { screen.pixel(x, y) }
    end

    VBlank::Testing::BuildChecks.refuse_unbuildable!(program, cartridge: true)
    picture = nil
    (1..frames).each do |frame|
      oracle, picture, = backend_pictures(program, frames: frame)
      assert_equal [], mismatched_pixels(oracle, picture).first(5), "#{PICTURE_DIFFERS} from the interpreter's at frame #{frame}"
    end
    ->(x, y) { pixel_at(picture, x, y) }
  end

  # The interpreter's picture and the console's build's, every pixel of each, after +frames+ passes,
  # with no comparison of its own. For the Advance's run, the cartridge in the emulator.
  private def build_pictures(program, frames)
    unless VBlank::Testing.checked?
      interpreted, built, = backend_pictures(program, frames: frames)
      return [interpreted, built]
    end

    played = VBlank::Testing.player_class.program_played(program)
    built = console_kit(played).lowering::HeadlessRun.new.run(played, frames: frames).screen.shown
    [interpreter_picture(played, frames), built]
  end

  # +lifted+ is the case's own refusal first, then the others its game asks for. +names+ is the
  # verb the refusal must name, or nil for a part of one.
  private def assert_console_refuses(game, plain, frames, lifted:, says:, names:, stops:, because:, what:, hears:, prove:)
    error = stop_of_build(game, *BUILD_STOPS)
    flunk "#{what} is answered refused, and the #{game_console} build makes it. Change the answer to works." unless error
    assert_includes squish(error.message), squish(says)
    assert_includes error.message, "`#{names}" if names
    # A computer run plays the computer's build, so it has no console build to try.
    return if VBlank::Testing.computer_run? || !prove

    VBlank::Console::Answers.lifting_refusals(lifted) do
      assert_build_cannot_make(game, plain, frames, what: what, stops: stops, because: because, hears: hears)
    end
  end

  # With the refusal of +what+ lifted, the console's build of +game+ cannot make it: the build
  # stops on the part the case names, or what it makes is wrong only where the part shows. A
  # check that still stops it proves nothing. Either way the game without the part comes out
  # right, so what goes wrong is the part's and not another wall's.
  private def assert_build_cannot_make(game, plain, frames, what:, stops:, because:, hears:)
    case (stopped = stop_of_build(game, VBlank::BuildError))
    in VBlank::IR::Guardrails::ValidationError | VBlank::StoppedByChecks
      flunk "the refusal of #{what} was not lifted, so nothing proves it: #{stopped.message}"
    in VBlank::BuildError
      unless stops
        flunk "with the refusal of #{what} lifted, the build stops. Give `stops:` a phrase of what it says, so the " \
              "case shows that #{what} is what stops it. It said: #{stopped.message}"
      end
      assert_includes squish(stopped.message), squish(stops), "with #{what} lifted, the build stops on something else"
      if stopped.is_a?(VBlank::IR::Backends::NotMadeYet)
        assert_equal :not_made, because, "the build does not make #{what} yet, so its answer must give because: :not_made"
      end
      assert_console_right_without(plain, frames, what: what)
    in nil
      next_step = hears ? -> { assert_build_does_not_hear(game, plain, what: what) } : -> { assert_wrong_only_where_it_shows(game, plain, frames, what: what) }
      next_step.call
    end
  end

  # What stops the build of +game+, of the +kinds+, or nil when it builds.
  private def stop_of_build(game, *kinds)
    build_for_console(game)
    nil
  rescue *kinds => e
    e
  end

  private def assert_console_comes_out_wrong(game, plain, frames, what:)
    build_for_console(game)
    return if VBlank::Testing.computer_run?

    assert_wrong_only_where_it_shows(game, plain, frames, what: what)
  end

  # The console's build draws the part wrong: the game without it comes out right, and every pixel
  # the build gets wrong is one that the part changes.
  private def assert_wrong_only_where_it_shows(game, plain, frames, what:)
    assert_console_right_without(plain, frames, what: what)
    program = game.program.call
    interpreted, built = build_pictures(program, frames)
    wrong = mismatched_pixels(interpreted, built).map { |x, y, *| [x, y] }
    flunk "#{what} comes out right on this console. Change the answer to works." if wrong.empty?

    where = mismatched_pixels(interpreted, interpreter_picture(plain.program.call, frames)).map { |x, y, *| [x, y] }
    assert_empty (wrong - where).first(5),
                 "the build goes wrong outside the place where #{what} shows, so something else is wrong too"
  end

  private def assert_console_right_without(plain, frames, what:)
    console_pixels(plain.program.call, frames)
  rescue Minitest::Skip => e
    flunk "the game without #{what} does not come out right either: #{e.message}"
  rescue *BUILD_STOPS => e
    flunk "the game without #{what} does not build either, so #{what} is not what stops it: #{e.message}"
  rescue Minitest::Assertion => e
    flunk "the game without #{what} does not come out right either: #{e.message}"
  end

  # Builds +game+ for this run's console, raising whatever stops it.
  private def build_for_console(game) = game.build.call

  private def cartridge_of(program)
    VBlank::Testing::BuildChecks.refuse_unbuildable!(program, cartridge: true)
    console_kit(program).builder.cartridge_for(program, title: "ANSWER")
  end

  # A build that its checks stop prints what they found and raises a count of them, so both
  # are what stopped it.
  private def cartridge_of_block(block)
    printed = StringIO.new
    VBlank.build("ANSWER", consoles: [game_console], console: game_console, variant: VBlank::Testing.variant,
                           out: StringIO.new, err: printed, &block)
  rescue VBlank::StoppedByChecks => e
    raise e, "#{printed.string}\n#{e.message}"
  end
end
