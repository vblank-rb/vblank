# frozen_string_literal: true

require "test_helper"
require "all/vblank/test_plain_ruby_guide"

# The pages under .claude/dsl/ that tell what plain Ruby builds show it with plain Ruby: each worked
# example is the body of a game block that builds and plays as written, as PLAIN_RUBY.md's are.
class TestDslPageExamples < Minitest::Test
  include WrittenExamples

  # An example that makes a Struct sets a constant of Object, which only the main Ractor may.
  runs_on_the_main_ractor!

  PAGES = %w[lists.md pools.md].freeze

  # Worked examples the compiler still refuses as "not built yet", by a pattern of their code. The
  # test fails when one builds, so its entry has to go.
  NOT_BUILT_YET = {
    /\.fill\b/ => "fill on an Array the game changes",
    /copy_from/ => "copy_from on an Array",
  }.freeze

  # These two are VBlank's own verbs of an Array the game keeps. The compiler refuses them
  # saying what to write.
  private def words_of_work_not_built = "cannot run on the console."

  private def not_built_yet(example) = NOT_BUILT_YET.find { |pattern, _| example.code.match?(pattern) }&.last

  def test_every_worked_example_builds_and_plays
    problems = PAGES.flat_map do |page|
      example_problems(VBlank.root.join(".claude/dsl", page).read, page)
    end

    assert_empty problems, problems.join("\n")
  end

  def test_examples_write_no_list_or_pool_line
    PAGES.each do |page|
      examples = game_examples(VBlank.root.join(".claude/dsl", page).read)

      refute_empty examples, "#{page} has no worked example"
      examples.each do |example|
        refute_match(/^\s*(list|pool)[ (]/, example.code, "#{page}:#{example.line} writes a `list` or `pool` line")
      end
    end
  end
end
