# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"

# VBLANK_PLAIN_RUBY, which names how a game that names no `plain_ruby:` is read, and the files it brings in
# with `require_game_file`. Each case is a Ruby of its own, since a file is loaded once.
class TestPlainRubyFrontEnd < Minitest::Test
  RUBY = RbConfig.ruby.freeze

  # The rewrite divides toward zero, and the compiler as Ruby does. Loaded as it was written in a game of
  # the rewrite's, the part's test is asked while building, and always holds.
  PART = <<~RUBY
    class FrontEndPart
      def initialize = @count = 0

      def step(number)
        @count = (0 - number) / 2
        @count = 99 if number > 100
        @count
      end
    end
  RUBY

  # What the game's number comes to after three passes.
  REWRITTEN = "-1"
  COMPILED = "-2"

  def test_unset_and_empty_are_the_rewrite
    assert_equal REWRITTEN, answer(nil)
    assert_equal REWRITTEN, answer("")
  end

  def test_the_compiler
    assert_equal COMPILED, answer("compiled")
  end

  def test_a_game_that_names_the_rewrite_has_its_files_rewritten
    assert_equal REWRITTEN, answer("compiled", ", plain_ruby: :rewritten")
  end

  # A file holding a game of each front end has its files rewritten, whichever game comes first in it.
  def test_a_file_with_a_game_that_names_the_rewrite_beside_a_compiled_one_has_its_files_rewritten
    compiled_first = %(VBlank.game("OTHER", consoles: %i[gba], plain_ruby: :compiled) { game_loop { } }\n)

    assert_equal REWRITTEN, answer(nil, ", plain_ruby: :rewritten", before: compiled_first)
  end

  def test_another_name_is_refused
    assert_match(/plain_ruby: is :other\. It must be :rewritten/, answer("other"))
  end

  # What the game's number comes to, or the error.
  private def answer(front_end, setting = "", before: "")
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "part.rb"), PART)
      File.write(File.join(folder, "main.rb"), game(setting, before))
      out, = Open3.capture2e({ "VBLANK_PLAIN_RUBY" => front_end }, RUBY, "-I#{VBlank.root.join('lib')}", File.join(folder, "main.rb"))
      out.lines.grep(/\A-?\d+$|plain_ruby: is/).first.to_s.strip
    end
  end

  private def game(setting, before)
    <<~RUBY
      require "vblank"
      #{before}VBlank.require_game_file "part"
      game = VBlank.game("FRONT", consoles: %i[gba]#{setting}) do
        screen :bitmap
        part = FrontEndPart.new
        n = var(:n, 0)
        m = var(:m, 0)
        game_loop do
          n += 1
          m = part.step(n)
        end
      end
      puts VBlank::IR::Backends::Reference.new.run(game.program, frames: 3)[:m]
    RUBY
  end
end
