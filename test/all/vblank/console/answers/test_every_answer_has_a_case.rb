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
  MOST_VERBS_WITHOUT_CASE = 127

  # The files whose methods the cases' games are made by, beside the cases' own.
  GAME_FILES = %w[pack_cells_in_front_tests pack_first_color_solid_tests pack_pose_bank_color_games].freeze

  # Every case of this folder, read from the source, so a case cannot be listed and not played.
  CASES = Ractor.make_shareable(
    Dir.glob(VBlank.root.join("test/all/vblank/console/answers/test_*.rb").to_s).sort.flat_map do |path|
      helpers = GAME_FILES.map { |name| VBlank.root.join("test/#{name}.rb").read(encoding: "UTF-8") }
      AnswerCaseReader.cases(File.read(path, encoding: "UTF-8"), helpers: helpers)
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

  # A verb on the list can have cases of its parts before it has one of its own.
  def test_every_limit_of_a_verb_with_a_case_has_a_case
    proved = (VERBS - Answers::VERBS_WITHOUT_CASE) | CASES.map(&:verb)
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
    assert_empty Answers::VERBS_WITHOUT_CASE & CASES.reject(&:limit).map(&:verb), "these have a case, so take them off the list"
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

  def test_a_row_of_a_verb_with_a_limit_says_partly_and_which
    row = Answers.rows.find { |one| one.console == :gbc && one.verb == :colors }

    assert_equal %i[partly], [row.shown]
    assert_nil row.because
    assert_equal [["A list of more than four places", :refused, :hardware]],
                 row.limits.map { |limit| [limit.part, limit.verdict, limit.because] }
  end

  # A matrix drawn from the rows: each verb has the same parts, in the same order, on every console.
  def test_every_console_gives_the_same_parts_of_a_verb_in_the_same_order
    by_verb = Answers.rows.group_by(&:verb).transform_values { |rows| rows.map { |row| row.parts.map(&:key) }.uniq }

    assert_empty by_verb.reject { |_, orders| orders.length == 1 }.keys
    assert_equal %i[turning in_front pose_lists followed_lists painted_draw_with], by_verb.fetch(:sprite).first
  end

  def test_a_part_whose_need_is_refused_says_no_and_names_the_need
    followed = part_of(:gba, :sprite, :followed_lists)
    painted = part_of(:genesis, :sprite, :painted_draw_with)

    assert_equal [:no, Answers::Need.new(verb: :sprite, key: :pose_lists, part: Answers::PARTS.fetch(:pose_lists))],
                 [followed.shown, followed.needs]
    assert_equal [:no, %i[image painted_array]], [painted.shown, [painted.needs.verb, painted.needs.key]]
    assert_equal part_of(:genesis, :image, :painted_array).words, painted.words
    assert_equal :not_made, painted.because
  end

  # A limit of the part's own is what the console says of it, whatever it needs.
  def test_a_part_with_a_limit_of_its_own_gives_its_own_words
    painted = part_of(:snes, :sprite, :painted_draw_with)

    assert_equal [:no, nil], [painted.shown, painted.needs]
    assert_includes painted.words, "painted from a list"
  end

  def test_a_part_blocked_by_a_need_is_no_limit_of_its_verb
    row = Answers.rows.find { |one| one.console == :gba && one.verb == :sprite }

    assert_equal [:partly, ["Poses drawn from different lists of colors"]], [row.shown, row.limits.map(&:part)]
  end

  # A need that no console refuses without a limit of the part's own shows nowhere, so no case can
  # prove it is one.
  def test_every_need_names_parts_and_blocks_some_console
    faults = Answers::PART_NEEDS.flat_map do |(verb, key), needs|
      needs.filter_map do |need_verb, need_key|
        next "#{need_verb} (#{need_key}) is no part" unless VERBS.include?(need_verb) && limit_keys(need_verb).include?(need_key)

        blocked = VBlank::Console.kits.any? do |kit|
          !kit.answers.answer(verb).limit(key) && kit.answers.part_answer(need_verb, need_key).shown == :no
        end
        "#{verb} (#{key}) is nowhere blocked by #{need_verb} (#{need_key})" unless blocked
      end
    end

    assert_empty faults
  end

  private def part_of(console, verb, key)
    Answers.rows.find { |row| row.console == console && row.verb == verb }.parts.find { |part| part.key == key }
  end

  # The names of the limits any console's table gives +verb+, and of its parts that need others.
  private def limit_keys(verb)
    needing = Answers::PART_NEEDS.keys.filter_map { |of, key| key if of == verb }
    VBlank::Console.kits.flat_map { |kit| kit.answers.answer(verb).limits.map(&:key) } | needing
  end
end
