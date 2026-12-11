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
        kind = text.strip.delete_prefix("```")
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
  private def build_and_play(example, folder)
    path = File.join(folder, "guide_#{example.line}.rb")
    File.write(path, "proc do\n#{example.code}end\n")
    block = RubyVM::InstructionSequence.compile_file(path).eval
    build_and_play_compiled(block)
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

  # What the compiler still has to build for +example+, as the page's list names it, or nil. A page
  # that has such work lists it by a pattern of the example's code (NOT_BUILT_YET).
  private def not_built_yet(_example) = nil

  # What is wrong with +example+, or nil.
  private def example_problem(example, folder)
    before = Object.constants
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
      return if error.message.include?(NOT_BUILT_WORDS)

      return "is refused saying #{error.message.inspect}: it is built now, or the page quotes that"
    end

    "is refused saying #{error.message.inspect}, not #{example.quoted.inspect}" unless error.message.include?(example.quoted.to_s)
  end

  # Takes away the constants an example set on Object, so the next that names the same Struct makes
  # its own. Reaching around Object's privacy is the point: a Struct an example names is the
  # example's, and no one else's to keep.
  private def forget_constants_since(before)
    (Object.constants - before).each do |name|
      Object.send(:remove_const, name) # rubocop:disable VBlank/ReachAround -- see above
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
    /nonzero\?/ => "nonzero? read as a number",
    /alive = hp$/ => "a place that holds true or false, then a number",
    /answers\[0\] = hp == 1/ => "an Array of numbers given true or false",
    /label = "LOW"/ => "a String that the game changes",
    /fdiv/ => "fdiv on a number the game works out",
    /\.gcd/ => "gcd on a number the game works out",
    /call :"level/ => "a Symbol made with a game number in it",
    /^\s*for m in marks/ => "for over an Array",
    /0\.step\(10, by\)/ => "a step the game works out",
    /\(0\.\.\.n\)\.map/ => "map of a range that ends at a game number",
    /steps\.next/ => "next on an Enumerator in a loop the game runs",
    /break 5/ => "break with a value out of a loop the game runs",
    /marks\.unshift/ => "unshift",
    /marks\.sort\[0\]/ => "sort of an Array the game changes",
    /\[a, b\]\.sort\.last/ => "sort of numbers the game works out",
    /\.uniq/ => "uniq of numbers the game works out",
    /h\[:b\] = 2/ => "a key added to a Hash of game variables",
    /h\.delete\(:b\)/ => "delete on a Hash of game variables",
    /h\.dup/ => "dup of a Hash of game variables",
    /h\[at\] \+= 1/ => "a Hash of game variables at a key the game works out",
    /sparks\.min\(2\)/ => "min(2) of an Array of Structs",
    /sparks\.sort!\n/ => "sort! of Structs with no order of their own",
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

  def test_every_example_builds_and_every_refusal_says_what_the_guide_quotes
    problems = example_problems(GUIDE, "PLAIN_RUBY.md")

    assert_empty problems, problems.join("\n")
    assert_operator game_examples(GUIDE).length, :>, 20
  end
end
