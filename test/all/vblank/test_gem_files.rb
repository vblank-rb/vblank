# frozen_string_literal: true

require "test_helper"

# What a packaged gem holds that a game author reads. An installed gem is where somebody, or their
# AI, looks a verb up (`bundle show vblank`), so the pages have to be in it. A gem taken from git
# holds them already, as every file of the repository.
class TestGemFiles < Minitest::Test
  runs_on_the_main_ractor! # the gemspec lists files relative to the working folder of the process

  def test_the_gem_holds_the_reference_pages_and_the_plain_ruby_guide
    pages = Dir.glob(".claude/dsl/*.md", base: VBlank.root.to_s)
    refute_empty pages
    wanted = [".claude/rules/dsl-reference.md", "PLAIN_RUBY.md", *pages]

    assert_empty wanted - gemspec_files, "the gemspec leaves these out of the gem"
  end

  private def gemspec_files
    Dir.chdir(VBlank.root.to_s) { Gem::Specification.load("vblank.gemspec").files }
  end
end
