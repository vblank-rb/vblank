# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "tmpdir"

# A method written at the top of a game's file is one Ruby looks for last: the game's block asks the
# game it is building first. Where VBlank has a method of the same name, a private one too, its
# method runs for the game's call, and the game builds and plays wrong with nothing said. So the
# build says.
#
# Each game is built by a Ruby of its own: a method at the top of a file is every object's, and in
# this process would take the calls of other tests' games.
class TestIRGuardrailHiddenGameMethod < Minitest::Test
  RUBY = RbConfig.ruby.freeze

  # What building the game +lines+ prints, +parts+ a second file of the game's that it brings in.
  private def build_printed(lines, parts: "")
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "parts.rb"), parts)
      game = File.join(dir, "game.rb")
      File.write(game, <<~RUBY)
        require "vblank"
        require "stringio"
        require_relative "parts"
        #{lines}
        VBlank.build("HIDDEN", console: :gba, out: StringIO.new, err: $stdout) do
          screen :bitmap
          tall = 0
          game_loop { tall += 1 }
        end
      RUBY
      printed, status = Open3.capture2e(RUBY, "-I", VBlank.root.join("lib").to_s, game)

      assert_predicate status, :success?, printed
      printed
    end
  end

  # `ensure_var` is a method VBlank keeps for itself and `draw_text` a verb; no method of
  # VBlank's is named `bounce_height`.
  def test_each_method_with_the_name_of_a_method_of_vblank_is_said_once_with_its_line
    printed = build_printed(<<~LINES, parts: "def draw_text(words) = words\n")
      def ensure_var(number) = number + 1
      def bounce_height(number) = number * 2
    LINES

    assert_equal 1, printed.scan(/`ensure_var` \(game\.rb:4\)/).size, printed
    assert_equal 1, printed.scan(/`draw_text` \(parts\.rb:1\)/).size, printed
    assert_match(/method of VBlank/, printed)
    assert_match(/another name/, printed)
    refute_match(/bounce_height/, printed)
  end

  def test_a_game_with_no_such_method_is_told_nothing
    printed = build_printed("def bounce_height(number) = number * 2")

    refute_match(/method of VBlank/, printed)
  end
end
