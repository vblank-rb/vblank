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

  # The verbs were written for the Advance first, and it does every one of them.
  def test_the_advance_refuses_no_verb
    refused = VBlank::Console::Answers::Advance::ANSWERS.select { |_, answer| answer.refused? }
    assert_empty refused.keys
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
