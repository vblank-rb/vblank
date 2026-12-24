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

  # A PlayStation program ends in .exe as a Windows program does, so a game for that console has a
  # file of the name a Windows program would take. Neither build replaces the other, whichever was
  # built first.
  def test_the_desktop_program_and_the_playstation_program_are_two_files
    cartridges = %w[build tidy.rb]
    desktop = [*cartridges, "--format", "native"]
    program = Gem.win_platform? ? "tidy-desktop.exe" : "tidy"

    [[cartridges, desktop], [desktop, cartridges]].each do |order|
      Dir.mktmpdir do |dir|
        File.write(File.join(dir, "tidy.rb"), GAME.sub("%i[gba]", "%i[gba ps1]"))
        said = order.map { |words| succeed(*words, dir: dir) }.join
        build = File.join(dir, "build")

        assert_equal [".gitignore", "tidy.exe", "tidy.gba", "tidy.routines", program].sort, Dir.children(build).sort, said
        assert_equal "PS-X EXE", File.binread(File.join(build, "tidy.exe"), 8), said
        assert_includes said, "Built #{File.join('build', program)}\n"
      end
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

  private def succeed(*words, dir:)
    out, status = Open3.capture2e(RUBY, BIN, *words, chdir: dir)

    assert status.success?, out
    out
  end
end
