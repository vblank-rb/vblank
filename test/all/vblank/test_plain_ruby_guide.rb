# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# The worked examples of a page written for game authors, each the body of a game block, built in
# a file of its own as a game is and played. PLAIN_RUBY.md's are held here, and the pages under
# .claude/dsl/ that tell what plain Ruby builds by test_dsl_page_examples.rb.
module WrittenExamples
  # One ```ruby block of a page: its code, the line of text before it, and the next plain block
  # after it, which quotes what VBlank says.
  Example = Data.define(:code, :line, :lead, :quoted)

  # Examples that show a part of a game or a file of one, not a game block's body.
  SHOWN_ONLY = [/^class /, /require_game_file/].freeze

  # Every example in +text+ that is a game block's body.
  private def game_examples(text) = ruby_examples(text).reject { |example| SHOWN_ONLY.any? { |shown| example.code.match?(shown) } }

  private def ruby_examples(page_text)
    lines = page_text.lines
    found = []
    lead = nil
    index = 0
    while index < lines.length
      text = lines[index]
      if text.start_with?("```")
        # The first word is the language; the rest is for the website (`picture=loop`).
        kind = text.strip.delete_prefix("```").split.first
        start = index
        index += 1
        body = []
        while index < lines.length && !lines[index].start_with?("```")
          body << lines[index]
          index += 1
        end
        if kind == "ruby"
          found << Example.new(code: body.join, line: start + 2, lead: lead, quoted: nil)
        elsif found.last && found.last.quoted.nil? && found.last.lead == "Refused:"
          found[-1] = found.last.with(quoted: body.join.strip)
        end
      elsif !text.strip.empty?
        lead = text.strip
      end
      index += 1
    end
    found
  end

  # Builds +example+ as a game block written in a file of its own, as a game is, and plays it.
  # An example that is a whole game file, naming its game with `VBlank.game`, is loaded as one.
  private def build_and_play(example, folder)
    path = File.join(folder, "guide_#{example.line}.rb")
    if whole_file?(example)
      File.write(path, example.code)
      return game_player.run(whole_game(path).program, frames: 2)
    end

    File.write(path, "proc do\n#{example.code}end\n")
    block = RubyVM::InstructionSequence.compile_file(path).eval
    build_and_play_compiled(block)
  end

  private def whole_file?(example) = example.code.include?("VBlank.game ")

  # The game a whole file at +path+ names with a constant of its own.
  private def whole_game(path)
    space = Module.new
    load path, space
    space.constants.map { |name| space.const_get(name) }.grep(VBlank::Cartridge::Game).fetch(0)
  end

  private def build_and_play_compiled(block)
    game = VBlank::RubyCompiler.game_block(block, VBlank::RubyCompiler::Settings.new)
    evaluated = VBlank::Cartridge::EvaluatedGame.new(game)
    errors = VBlank::IR::ProgramChecks.findings_for!(evaluated.program, checks: evaluated.checks).errors
    raise VBlank::BuildError, errors.map(&:message).join("\n") unless errors.empty?

    game_player.run(evaluated.program, frames: 2)
  end

  # The Ruby the compiler builds only part of says so in these words.
  NOT_BUILT_WORDS = "cannot run on the console yet"

  # The words a refusal of work still to build says. A page whose examples are refused with a
  # fix to write instead names its own.
  private def words_of_work_not_built = NOT_BUILT_WORDS

  # What the compiler still has to build for +example+, as the page's list names it, or nil. A page
  # that has such work lists it by a pattern of the example's code (NOT_BUILT_YET).
  private def not_built_yet(_example) = nil

  # What is wrong with +example+, or nil.
  private def example_problem(example, folder)
    before = constants_of_object
    work = not_built_yet(example)
    build_and_play(example, folder)
    return "builds, and the page says it is refused" if example.lead == "Refused:" && work.nil?

    "builds now: take #{work.inspect} out of NOT_BUILT_YET and show it working" if work
  rescue StandardError => e
    return "does not build: #{e.class}: #{e.message}" unless example.lead == "Refused:" || work

    problem_with_refusal(example, e, work)
  ensure
    forget_constants_since(before)
  end

  # What is wrong with the way +error+ refused +example+, or nil. Work still to build is refused
  # in the compiler's own "not built yet" words and nothing else; anything else is refused in the
  # words the page quotes.
  private def problem_with_refusal(example, error, work)
    if work
      return if error.message.include?(words_of_work_not_built)

      return "is refused saying #{error.message.inspect}: it is built now, or the page quotes that"
    end

    "is refused saying #{error.message.inspect}, not #{example.quoted.inspect}" unless error.message.include?(example.quoted.to_s)
  end

  # Every constant of Object with its value, as a snapshot to put back (see
  # #forget_constants_since).
  private def constants_of_object
    Object.constants.each_with_object({}) do |name, found|
      found[name] = Object.const_get(name) unless Object.autoload?(name)
    end
  end

  # Puts Object's constants back as +before+ had them. An example that makes a Struct sets a
  # constant on Object: the next that names the same Struct makes its own, and one that names a
  # Struct another file made gets that file's back afterwards. Reaching around Object's privacy is
  # the point: a constant an example sets is the example's, and no one else's to keep.
  private def forget_constants_since(before)
    (Object.constants - before.keys).each do |name|
      Object.send(:remove_const, name) # rubocop:disable VBlank/ReachAround -- see above
    end
    before.each do |name, value|
      next if Object.autoload?(name) || (Object.const_defined?(name) && Object.const_get(name).equal?(value))

      Object.send(:remove_const, name) if Object.const_defined?(name) # rubocop:disable VBlank/ReachAround -- see above
      Object.const_set(name, value)
    end
  end

  # Each problem of the examples in +text+, as "+page+:line what is wrong".
  private def example_problems(text, page)
    Dir.mktmpdir do |folder|
      game_examples(text).filter_map do |example|
        problem = example_problem(example, folder)
        "#{page}:#{example.line} #{problem}" if problem
      end
    end
  end
end

# PLAIN_RUBY.md, the published account of plain Ruby in a game, holds to what VBlank does: each of
# its Ruby examples is the body of a game block that builds and plays, and each one shown after
# "Refused:" is refused with the words quoted after "VBlank says:". A wrong rule in the guide is
# a failing test here.
class TestPlainRubyGuide < Minitest::Test
  include WrittenExamples

  # An example that makes a Struct sets a constant of Object, which only the main Ractor may.
  runs_on_the_main_ractor!

  GUIDE = VBlank.root.join("PLAIN_RUBY.md").read

  # Examples the compiler still refuses as "not built yet", by a pattern of their code, and what has
  # to be built. Each is one piece of open work and nothing here hides it: the test fails when the
  # example builds, and when the refusal is in other words, so its entry has to go.
  NOT_BUILT_YET = {
  }.freeze

  private def not_built_yet(example)
    return unless example.lead == "Refused:"

    NOT_BUILT_YET.find { |pattern, _| example.code.match?(pattern) }&.last
  end

  def test_no_work_listed_as_not_built_is_missing_from_the_guide
    codes = game_examples(GUIDE).select { |example| example.lead == "Refused:" }.map(&:code)

    NOT_BUILT_YET.each_key do |pattern|
      assert_equal 1, codes.count { |code| code.match?(pattern) }, "#{pattern.inspect} must match one Refused example"
    end
  end

  # A constant an example sets again, as another file's Struct has the same name, has the file's
  # value back once the example is done, so a test run after it still finds its own.
  def test_a_constant_an_example_sets_again_has_its_value_back
    example = Example.new(code: "GUIDE_RESTORE_PROBE = :set_by_example\ngame_loop { }\n", line: 1, lead: nil, quoted: nil)
    Object.const_set(:GUIDE_RESTORE_PROBE, :original)
    Dir.mktmpdir { |folder| example_problem(example, folder) }

    assert_equal :original, Object.const_get(:GUIDE_RESTORE_PROBE)
  ensure
    Object.send(:remove_const, :GUIDE_RESTORE_PROBE) if Object.const_defined?(:GUIDE_RESTORE_PROBE) # rubocop:disable VBlank/ReachAround -- the probe is this test's own
  end

  # The first worked example that has +words+ in it, played for +frames+ with +keys+ held.
  private def play_example(words, frames:, keys: [])
    example = game_examples(GUIDE).find { |found| found.code.include?(words) }
    Dir.mktmpdir do |folder|
      path = File.join(folder, "played.rb")
      File.write(path, whole_file?(example) ? example.code : "Played = VBlank.game(\"PLAYED\", consoles: %i[gba]) do\n#{example.code}end\n")
      player = keys.reduce(game_player) { |held, key| held.hold(key) }
      player.run(whole_game(path).program, frames: frames)
    end
  end

  # The top left corner of the +color+ square on +played+'s screen.
  private def square_at(played, color)
    wanted = VBlank::Graphics::Color.resolve(color)
    (0...160).each do |y|
      x = (0...240).find { |across| played.screen.pixel(across, y) == wanted }
      return [x, y] if x
    end
    nil
  end

  def test_the_basket_catches_the_apple_it_is_under_and_misses_the_one_it_left
    assert_equal 1, play_example("Catch =", frames: 90)[:score]

    away = play_example("Catch =", frames: 90, keys: [:left])

    assert_equal 0, away[:score]
    assert_equal 0, away[:basket]
  end

  def test_the_wave_slides_along
    refute_equal square_at(play_example("Math.sin", frames: 4), :cyan),
                 square_at(play_example("Math.sin", frames: 10), :cyan)
  end

  def test_six_balls_move_and_stay_on_the_screen
    early = square_at(play_example("Ball = Struct", frames: 10), :red)
    later = square_at(play_example("Ball = Struct", frames: 20), :red)

    assert_equal [20, 10], [later[0] - early[0], later[1] - early[1]]

    long_after = play_example("Ball = Struct", frames: 400)
    %i[red yellow green cyan magenta white].each { |color| refute_nil square_at(long_after, color), "#{color} left" }
  end

  def test_every_example_builds_and_every_refusal_says_what_the_guide_quotes
    problems = example_problems(GUIDE, "PLAIN_RUBY.md")

    assert_empty problems, problems.join("\n")
    assert_operator game_examples(GUIDE).length, :>, 20
  end
end
