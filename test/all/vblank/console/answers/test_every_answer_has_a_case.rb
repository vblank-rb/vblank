# frozen_string_literal: true

require "test_helper"
require "all/vblank/console/answer_case_reader"

# Holds the console answers (Console::Answers) and the cases that prove them (the other files of
# this folder) to each other. Every verb and every limit has a case, but for the verbs on
# VERBS_WITHOUT_CASE, and every case is of an answer. Each case is played on each console's build,
# so an answer nothing proves is on that list or fails here.
class TestEveryAnswerHasACase < Minitest::Test
  Answers = VBlank::Console::Answers

  # How many verbs have no case. The list only shrinks: a group that gains its cases lowers this.
  MOST_VERBS_WITHOUT_CASE = 139

  # Every case of this folder, read from the source, so a case cannot be listed and not played.
  CASES = Ractor.make_shareable(
    Dir.glob(VBlank.root.join("test/all/vblank/console/answers/test_*.rb").to_s).sort.flat_map do |path|
      AnswerCaseReader.cases(File.read(path, encoding: "UTF-8"))
    end
  )

  VERBS = Ractor.make_shareable(Answers::GROUPS.values.flatten)

  def test_every_case_is_played_and_calls_its_verb
    faults = CASES.select(&:fault).map { |one| "#{one.test}: the case of `#{one.verb}` #{one.fault}" }

    assert_empty faults
  end

  def test_every_verb_is_in_one_group
    assert_equal VERBS.uniq, VERBS

    VBlank::Console.kits.each do |kit|
      assert_equal kit.answers::ANSWERS.keys.sort, VERBS.sort, "the verbs of #{kit.name}'s table"
    end
  end

  def test_each_group_is_a_reference_page_that_tells_its_verbs
    Answers::GROUPS.each do |group, verbs|
      page = VBlank.root.join(".claude/dsl/#{group}.md").read
      told = page[/^## On this page\n.*?(?=^## )/m].to_s + page[/^## What plain Ruby builds\n.*?(?=^## |\z)/m].to_s
      missing = verbs.reject { |verb| told.match?(/(?<![\w?])#{Regexp.escape(verb.to_s)}(?![\w?])/) }

      assert_empty missing, "#{group}.md does not list these verbs of its group"
    end
  end

  def test_every_verb_has_a_case
    missing = VERBS - Answers::VERBS_WITHOUT_CASE - CASES.reject(&:limit).map(&:verb)

    assert_empty missing, "these verbs have no case, and are not on VERBS_WITHOUT_CASE"
  end

  def test_every_limit_of_a_verb_with_a_case_has_a_case
    proved = VERBS - Answers::VERBS_WITHOUT_CASE
    limits = proved.flat_map { |verb| limit_keys(verb).map { |key| [verb, key] } }

    assert_empty limits - CASES.map { |one| [one.verb, one.limit] }, "these limits have no case"
  end

  def test_every_case_is_of_an_answer
    strays = CASES.reject do |one|
      VERBS.include?(one.verb) && (one.limit.nil? || limit_keys(one.verb).include?(one.limit))
    end

    assert_empty strays, "these cases are of a verb or a limit that no console's table has"
  end

  def test_the_verbs_without_a_case_only_shrink
    assert_equal MOST_VERBS_WITHOUT_CASE, Answers::VERBS_WITHOUT_CASE.length, "lower the number with the list"
    assert_empty Answers::VERBS_WITHOUT_CASE - VERBS, "not verbs"
    assert_empty Answers::VERBS_WITHOUT_CASE & CASES.map(&:verb), "these have a case, so take them off the list"
  end

  def test_rows_hold_every_answer_of_every_console_in_a_fixed_order
    wanted = VBlank::Console.kits.map(&:name).product(VERBS)

    assert_equal wanted, Answers.rows.map { |row| [row.console, row.verb] }
  end

  def test_a_row_of_a_refused_verb_says_no_and_why
    row = Answers.rows.find { |one| one.console == :snes && one.verb == :sprite_tiles }

    assert_equal ["sprites", :no, true, :not_made, []], [row.group, row.shown, row.proved, row.because, row.limits]
    assert_includes row.words, "does not make it yet"
  end

  # A game can prove that a build does not make a part, never that the hardware cannot. So each
  # answer and limit that says so names the document and section that says it.
  def test_every_refusal_for_hardware_names_its_source
    unsourced = VBlank::Console.kits.flat_map do |kit|
      kit.answers::ANSWERS.flat_map do |verb, answer|
        claims = [[verb.to_s, answer]] + answer.limits.map { |limit| ["#{verb} (#{limit.key})", limit] }
        claims.select { |_, claim| claim.because == :hardware && claim.source.to_s.strip.empty? }
              .map { |name, _| "#{kit.name}: #{name}" }
      end
    end

    assert_empty unsourced, "give these a source:, or make them because: :not_made"
  end

  # The names of the limits any console's table gives +verb+.
  private def limit_keys(verb)
    VBlank::Console.kits.flat_map { |kit| kit.answers.answer(verb).limits.map(&:key) }.uniq
  end
end
