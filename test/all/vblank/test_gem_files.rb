# frozen_string_literal: true

require "test_helper"

# What a packaged gem holds that a game author reads. An installed gem is where somebody, or their
# AI, looks a verb up (`bundle show vblank`), so the pages have to be in it. A gem taken from git
# holds them already, as every file of the repository.
class TestGemFiles < Minitest::Test
  runs_on_the_main_ractor! # the gemspec lists files relative to the working folder of the process

  def test_the_gem_holds_the_reference_pages_and_the_guides
    pages = Dir.glob(".claude/dsl/*.md", base: VBlank.root.to_s)
    guides = Dir.glob("guides/*.md", base: VBlank.root.to_s)
    refute_empty pages
    refute_empty guides
    wanted = [".claude/rules/dsl-reference.md", "PLAIN_RUBY.md", *pages, *guides]

    assert_empty wanted - gemspec_files, "the gemspec leaves these out of the gem"
  end

  # The pages send a reader to worked examples, and an example loads the art and sound beside it.
  # What a build wrote beside an example is no part of the gem.
  def test_the_gem_holds_the_examples_the_pages_cite
    pages = Dir.glob(".claude/dsl/*.md", base: VBlank.root.to_s)
    cited = pages.flat_map do |page|
      File.read(VBlank.root.join(page), encoding: "UTF-8").scan(%r{(?<![\w/])examples/[\w/-]+\.rb})
    end.uniq
    files = gemspec_files

    assert_operator cited.size, :>, 30
    assert_empty cited - files, "the gemspec leaves these out of the gem"
    assert_includes files, "examples/assets/piano.wav"
    assert_empty files.grep(%r{\Aexamples/.*\.(gba|gbc|sfc|gen|exe|bin|cue|sav|srm|mp4)\z})
  end

  private def gemspec_files
    Dir.chdir(VBlank.root.to_s) { Gem::Specification.load("vblank.gemspec").files }
  end
end
