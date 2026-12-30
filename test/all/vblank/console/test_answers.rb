# frozen_string_literal: true

require "test_helper"
require "dsl_verbs"

# Every verb a game can write has an answer on every console — works or refused — decided and
# written down before a lowering does anything with it (Console::Answers). A verb added to the
# builder without one fails here, which is the moment to decide.
class TestAnswers < Minitest::Test
  include DslVerbs

  KITS = VBlank::Console.kits
  SETTINGS = VBlank::Console::Answers::GAME_LINE_SETTINGS

  # The lowering of each console that keeps a list of what its build does not make yet.
  LOWERINGS = Ractor.make_shareable({
    gbc: VBlank::IR::Backends::GBC::Lowering, snes: VBlank::IR::Backends::SNES::Lowering,
    genesis: VBlank::IR::Backends::Genesis::Lowering, ps1: VBlank::IR::Backends::PS1::Lowering,
    dos: VBlank::IR::Backends::DOS::Lowering
  })

  # A table with a verb of each shape a reader is told of.
  module MadeUp
    extend VBlank::Console::Answers

    PLAIN = "as on the Advance."

    ANSWERS = Ractor.make_shareable({
      sprite: works(limits: [refused_part(:turning, "no.", because: :hardware)]),
      mirror: works(limits: [VBlank::Console::Answers::Limit.new(:turning, "Turning", :works, "drawn another way.", nil)]),
      blit: wrong("it comes out another colour."),
      image: works
    })
  end

  def test_every_verb_has_an_answer_on_every_console
    KITS.each do |kit|
      undecided = (dsl_verbs + SETTINGS).reject { |verb| kit.answers::ANSWERS.key?(verb) }
      assert_empty undecided, <<~MSG
        These verbs have no #{kit.title} answer in #{kit.answers.name}:
          #{undecided.join(', ')}
        Decide what each does on a #{kit.title} (works or refused) and say so in a sentence the
        build can print.
      MSG
    end
  end

  # A setting's row is under its keyword of the game line, `sound:`.
  def test_every_setting_with_an_answer_is_a_setting_a_build_takes
    settings = VBlank::Cartridge::Options.members.map { |name| :"#{name}:" }

    assert_empty SETTINGS - settings
  end

  def test_every_answer_is_for_a_verb_a_game_can_write
    KITS.each do |kit|
      strays = kit.answers::ANSWERS.keys - dsl_verbs - SETTINGS
      assert_empty strays, "#{kit.answers.name} answers for things that are not verbs: #{strays.join(', ')}"
    end
  end

  # Nothing is shown differently on any console: a verb works there, or is refused.
  def test_every_answer_works_or_is_refused_and_says_something
    KITS.each do |kit|
      kit.answers::ANSWERS.each do |verb, answer|
        assert_includes VBlank::Console::Answers::VERDICTS, answer.verdict, "#{kit.name} #{verb}"
        refute_empty answer.words.strip, "#{kit.name} #{verb} has a verdict and nothing to say about it"
      end
    end
  end

  # What is refused has to say why in words, not leave it to the table's words for a verb that works.
  def test_a_refusal_explains_itself
    KITS.each do |kit|
      plain = kit.answers.works.words
      vague = kit.answers::ANSWERS.reject { |_, answer| answer.works? }.select { |_, answer| answer.words == plain }
      assert_empty vague.keys, kit.name
    end
  end

  # The verbs were written for the Advance first: it lacks the hardware for none of them. What it
  # refuses is what its build does not make yet, each named here.
  def test_the_advance_refuses_no_verb_for_its_hardware
    refused = VBlank::Console::Answers::Advance::ANSWERS.select { |_, answer| answer.refused? }

    assert_equal({ sound_driver_clock: :not_made }, refused.transform_values(&:because))
  end

  # A verb a console's build does not make yet is never answered yes. Its table lists each under
  # the part of the build that is missing (VERBS_NOT_MADE_YET), as the verb or as [verb, part].
  def test_every_verb_listed_as_not_made_yet_is_answered_so
    KITS.each do |kit|
      listed_not_made(kit.answers).each do |verb, part|
        answer = kit.answers.answer(verb)
        ruling = part ? answer.limit(part) : answer
        refute_nil ruling, "#{kit.title} has no limit #{part} on `#{verb}`"
        assert_equal %i[refused not_made], [ruling.verdict, ruling.because],
                     "#{kit.title} lists `#{verb}`#{" (#{part})" if part} as not made yet, so it must answer so"
      end
    end
  end

  # ...and every part a lowering leaves out has its verbs listed, so a new one cannot be missed.
  def test_every_part_a_lowering_leaves_out_lists_its_verbs
    KITS.each do |kit|
      left_out = LOWERINGS[kit.name]&.const_get(:NOT_LOWERED_YET)
      next if left_out.nil? || left_out.empty?

      assert_empty left_out.keys - kit.answers::VERBS_NOT_MADE_YET.keys,
                   "#{kit.title}: give these parts their verbs in VERBS_NOT_MADE_YET, or an empty list"
    end
  end

  # The build's check says which consoles change no sound driver clock, and their tables say the
  # same.
  def test_a_console_that_changes_no_clock_refuses_the_verb
    check = VBlank::IR::Guardrails::Checks::SoundDriverNotMadeYet
    KITS.each do |kit|
      made = kit.name == check::SUPER_NINTENDO ? check::HABITS_OF_THE_SOUND_PROGRAM : check::MADE.fetch(kit.name)
      answer = kit.answers.answer(:sound_driver_clock)

      assert_equal made.include?(check::CLOCK_CHANGES), answer.works?, kit.title
    end
  end

  # Each no is read alone on the docs page, so it gives its reason and never sends the reader to
  # another verb's words.
  def test_a_refused_row_gives_its_reason_itself
    pointing = VBlank::Console::Answers.rows.select { |row| row.shown == :no && row.words.start_with?("see ") }

    assert_empty pointing.map { |row| "#{row.console} #{row.verb}" }
  end

  private def listed_not_made(answers)
    return [] unless answers.const_defined?(:VERBS_NOT_MADE_YET, false)

    answers::VERBS_NOT_MADE_YET.values.flatten(1).map { |entry| entry.is_a?(Array) ? entry : [entry, nil] }
  end

  # A game's author, or their AI, reads these pages in the gem, so they say nothing of the files
  # and runs they are made and checked by.
  HOW_A_PAGE_IS_MADE = %r{\brake |tools/|written out \(|test fails|::\w*Answers|lowering's run}

  def test_no_consoles_reference_says_how_it_is_made_or_checked
    KITS.each do |kit|
      refute_match HOW_A_PAGE_IS_MADE, kit.answers_page, kit.title
    end
  end

  # The reference a reader looks each console's answers up in is those answers, written out.
  def test_each_consoles_reference_says_what_its_answers_say
    KITS.each do |kit|
      written = File.read(VBlank.root.join(kit.answers::PAGE))

      assert_equal kit.answers_page, written,
                   "#{kit.answers::PAGE} is out of date: run `ruby tools/console_answers.rb`"
    end
  end

  # Yes, partly and no, worked out from the verdict and the limits and never written.
  def test_a_reader_sees_partly_where_a_limit_takes_something_away
    assert_equal %i[partly yes no yes], %i[sprite mirror blit image].map { |verb| MadeUp.answer(verb).shown }

    lines = MadeUp.answer_lines.join("\n")

    assert_match(/`sprite` — \*\*partly\*\*/, lines)
    assert_match(/`mirror` — works:/, lines)
    assert_match(/`blit` — \*\*wrong\*\*/, lines)
    refute_includes lines, "drawn another way", "a limit that takes nothing away is not listed"
  end

  def test_every_consoles_page_lists_what_makes_a_partly
    KITS.each do |kit|
      page = kit.answers_page
      kit.answers::ANSWERS.each do |verb, answer|
        answer.shortfalls.each { |limit| assert_includes page, "  - #{limit.part} — ", "#{kit.title} #{verb}" }
      end
    end
  end

  def test_a_page_says_what_partly_is
    KITS.each do |kit|
      page = kit.answers_page

      refute_includes page, "one of two answers", kit.title
      assert_match(/\*\*partly\*\*[^\n]*\n?[^\n]*works/, page, kit.title) if kit.answers::ANSWERS.values.any? { |a| a.shown == :partly }
    end
  end

  # The words a game's line is refused in stand after "and a Super Nintendo cannot:", so they
  # must not go on to say it can, and they say how to fix the line.
  def test_a_refusal_at_a_games_line_says_how_to_fix_it
    KITS.each do |kit|
      words_at_a_line(kit.answers).each do |words|
        assert_includes words, "To fix this", kit.title
        refute_match(/\A(a|an|the) [^.,]*\bcan\b/i, words, kit.title)
      end
    end
  end

  def test_a_question_that_asks_for_a_part_names_it
    question = VBlank::Console::Questions::Question

    assert_raises(ArgumentError) { question.new(verb: :fade, words: "This line fades", can: false) }
    assert_raises(KeyError) { question.new(verb: :fade, words: "This line fades", can: false, part: :no_such_part) }
  end

  # What a build says of the verbs and the parts the program checks refuse at a line.
  private def words_at_a_line(answers)
    verbs = %i[sprite_tiles picture_groups].filter_map { |verb| answers.answer(verb).words if answers.answer(verb).refused? }
    parts = { sprite: %i[turning in_front], image: %i[solid_first_color] }.flat_map do |verb, keys|
      keys.filter_map { |key| answers.answer(verb).limit(key)&.words }
    end
    verbs + parts
  end
end
