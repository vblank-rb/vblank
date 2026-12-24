# frozen_string_literal: true

require "test_helper"

require "open3"
require "rbconfig"
require "tmpdir"
require "fileutils"

# `vblank build --format native` writes the program in the build folder beside the game file, named
# from the game's title, even where the game's own folder has a folder of that name, as a game split
# over several files often has.
class TestNativeBuildFolder < Minitest::Test
  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s.freeze
  # Windows starts only a file that ends so.
  ENDING = (Gem.win_platform? ? ".exe" : "").freeze

  GAME = <<~RUBY
    require "vblank"

    VBlank.game "TIDY", consoles: %i[gba] do
      screen :bitmap
      game_loop { clear_screen :blue }
    end
  RUBY

  def test_a_desktop_program_goes_in_the_build_folder_beside_a_folder_of_its_name
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "tidy.rb"), GAME)
      FileUtils.mkdir_p(File.join(dir, "tidy"))

      out, status = Open3.capture2e(RUBY, BIN, "build", "tidy.rb", "--format", "native", chdir: dir)

      assert status.success?, out
      assert_equal %w[build tidy tidy.rb], Dir.children(dir).sort, out
      assert_equal [".gitignore", "tidy#{ENDING}"], Dir.children(File.join(dir, "build")).sort
      assert File.executable?(File.join(dir, "build", "tidy#{ENDING}")), out
      assert_includes out, "Built #{File.join('build', 'tidy')}#{ENDING}\n"
    end
  end

  # A game titled SHOTS beside the folder of its pictures, build/shots: the program takes the
  # -desktop ending, since a folder has its name.
  def test_a_program_named_as_a_folder_in_the_build_folder_takes_the_desktop_ending
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "shots.rb"), GAME.sub("TIDY", "SHOTS"))
      FileUtils.mkdir_p(File.join(dir, "build", "shots"))

      out, status = Open3.capture2e(RUBY, BIN, "build", "shots.rb", "--format", "native", chdir: dir)

      assert status.success?, out
      assert File.executable?(File.join(dir, "build", "shots-desktop#{ENDING}")), out
      assert_includes out, "Built #{File.join('build', 'shots-desktop')}#{ENDING}\n"
    end
  end
end
