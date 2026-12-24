# frozen_string_literal: true

require "test_helper"
require "closed_to_writes"

require "open3"
require "rbconfig"
require "tmpdir"
require "fileutils"

# What a build makes goes in one folder called build beside the game file, so the game's own folder
# keeps only what a person wrote. These play `vblank build` and `ruby game.rb` as a person does, and
# look at what files are where after. A desktop program is in the native run's tests.
class TestBuildFolder < Minitest::Test
  include ClosedToWrites

  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s.freeze
  LIB = VBlank.root.join("lib").to_s.freeze

  GAME = <<~RUBY
    require "vblank"

    Tidy = VBlank.game "TIDY", consoles: %i[gba gbc] do
      screen :bitmap
      game_loop { clear_screen :blue }
    end

    Tidy.write_if_main
  RUBY

  CARTRIDGES = %w[.gitignore tidy.gba tidy.gbc tidy.routines].freeze

  # A play with one moment, for the pictures of a run with nobody at the controls.
  LOOK = <<~RUBY
    VBlank.playthrough "look" do
      wait frames: 2
      moment :start
    end
  RUBY

  private def in_game_folder
    Dir.mktmpdir do |dir|
      folder = File.realpath(dir)
      File.write(File.join(folder, "tidy.rb"), GAME)
      yield folder
    end
  end

  private def vblank(*args, dir:) = Open3.capture2e(RUBY, BIN, *args, chdir: dir)

  private def built!(*args, dir:)
    out, status = vblank("build", *args, dir: dir)
    assert status.success?, out
    out
  end

  private def ruby_game(dir:) = Open3.capture2e(RUBY, "-I", LIB, "tidy.rb", chdir: dir)

  private def listed(folder) = Dir.children(folder).sort

  private def link!(target, link)
    File.symlink(target, link)
  rescue NotImplementedError, Errno::EACCES, Errno::EPERM
    skip_for_machine "this machine does not let a test make a link"
  end

  def test_a_build_leaves_only_the_build_folder_beside_the_game
    in_game_folder do |dir|
      out = built!("tidy.rb", dir: dir)

      assert_equal %w[build tidy.rb], listed(dir), out
      assert_equal CARTRIDGES, listed(File.join(dir, "build"))
      assert_includes out, "Built #{File.join('build', 'tidy.gba')} ("
      assert_includes out, "Built #{File.join('build', 'tidy.gbc')} ("
    end
  end

  def test_running_the_game_file_writes_into_the_build_folder
    in_game_folder do |dir|
      out, status = ruby_game(dir: dir)

      assert status.success?, out
      assert_equal %w[build tidy.rb], listed(dir), out
      assert_equal CARTRIDGES - %w[tidy.routines], listed(File.join(dir, "build"))
      assert_includes out, "Built #{File.join('build', 'tidy.gba')} ("
    end
  end

  def test_a_page_and_a_ruby_file_go_in_the_build_folder
    in_game_folder do |dir|
      page = built!("tidy.rb", "--format", "web", dir: dir)
      ruby = built!("tidy.rb", "--format", "ruby", dir: dir)

      assert_equal %w[build tidy.rb], listed(dir), page + ruby
      assert_equal %w[.gitignore tidy-ruby.rb tidy.html], listed(File.join(dir, "build"))
      assert_includes page, "Built #{File.join('build', 'tidy.html')}"
      assert_includes ruby, "To play it, run: ruby #{File.join('build', 'tidy-ruby.rb')}"
    end
  end

  def test_the_built_line_gives_the_path_from_the_folder_the_person_is_in
    in_game_folder do |dir|
      root = File.join(dir, "root")
      FileUtils.mkdir_p(File.join(root, "games", "tidy"))
      FileUtils.cp(File.join(dir, "tidy.rb"), File.join(root, "games", "tidy"))

      out = built!(File.join("games", "tidy", "tidy.rb"), "--console", "gba", dir: root)

      assert_includes out, "Built #{File.join('games', 'tidy', 'build', 'tidy.gba')} ("
      assert_path_exists File.join(root, "games", "tidy", "build", "tidy.gba")
      assert_equal %w[games], listed(root)
    end
  end

  # A lone game file in a repository with no .gitignore of its own: git sees the game and nothing
  # a build made.
  def test_git_sees_nothing_a_build_made
    in_game_folder do |dir|
      assert system("git", "init", "-q", dir)
      built!("tidy.rb", dir: dir)
      out, status = Open3.capture2("git", "status", "--porcelain", "--untracked-files=all", chdir: dir)

      assert status.success?
      assert_equal "?? tidy.rb\n", out
    end
  end

  # An emulator a person opens a cartridge in keeps its save beside it, so nothing in the folder is
  # ever removed, and a .gitignore somebody wrote there is left as it is.
  def test_nothing_in_the_build_folder_is_removed_or_rewritten
    in_game_folder do |dir|
      folder = File.join(dir, "build")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, ".gitignore"), "*.gba\n")
      File.write(File.join(folder, "tidy.sav"), "saved")
      File.write(File.join(folder, "notes.txt"), "keep")

      built!("tidy.rb", dir: dir)

      assert_equal "*.gba\n", File.read(File.join(folder, ".gitignore"))
      assert_equal "saved", File.read(File.join(folder, "tidy.sav"))
      assert_equal "keep", File.read(File.join(folder, "notes.txt"))
    end
  end

  def test_output_writes_where_it_says_and_makes_no_build_folder
    in_game_folder do |dir|
      FileUtils.mkdir_p(File.join(dir, "roms"))
      out = built!("tidy.rb", "--console", "gba", "--output", "roms/mine.gba", dir: dir)

      assert_path_exists File.join(dir, "roms", "mine.gba")
      assert_includes out, "Built roms/mine.gba ("
      refute_path_exists File.join(dir, "build")

      whole = File.join(dir, "roms", "whole.gba")
      out = built!("tidy.rb", "--console", "gba", "--output", whole, dir: dir)

      assert_includes out, "Built #{whole} (", "a whole path is printed as it was typed"
    end
  end

  # A folder called build that holds files already is a person's own. The build writes into it and
  # leaves what git sees of it as it was: here another game's source, one file of it tracked.
  def test_a_build_folder_with_files_in_it_gets_no_gitignore
    in_game_folder do |dir|
      folder = File.join(dir, "build")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "other.rb"), "# another game\n")
      assert system("git", "init", "-q", dir)
      assert system("git", "-C", dir, "add", "build/other.rb")

      built!("tidy.rb", dir: dir)

      assert_equal %w[other.rb tidy.gba tidy.gbc tidy.routines], listed(folder)
    end
  end

  def test_a_gitignore_a_person_deleted_is_not_written_again
    in_game_folder do |dir|
      built!("tidy.rb", dir: dir)
      File.delete(File.join(dir, "build", ".gitignore"))

      built!("tidy.rb", dir: dir)

      assert_equal CARTRIDGES - %w[.gitignore], listed(File.join(dir, "build"))
    end
  end

  def test_an_empty_build_folder_gets_the_gitignore
    in_game_folder do |dir|
      FileUtils.mkdir_p(File.join(dir, "build"))

      built!("tidy.rb", dir: dir)

      assert_equal CARTRIDGES, listed(File.join(dir, "build"))
    end
  end

  # A link called build leads to a folder a person chose, which is theirs, empty or not.
  def test_a_build_folder_that_is_a_link_gets_no_gitignore
    in_game_folder do |dir|
      FileUtils.mkdir_p(File.join(dir, "roms"))
      link!("roms", File.join(dir, "build"))

      built!("tidy.rb", dir: dir)

      assert_equal CARTRIDGES - %w[.gitignore], listed(File.join(dir, "roms"))
    end
  end

  def test_a_link_that_leads_nowhere_is_called_that
    in_game_folder do |dir|
      link!("gone", File.join(dir, "build"))

      out, status = vblank("build", "tidy.rb", dir: dir)

      refute status.success?, out
      assert_match(/cannot make the folder build, because it is a link that leads nowhere/, out)
      refute_path_exists File.join(dir, "gone")
    end
  end

  def test_pictures_written_first_leave_the_build_folder_out_of_git
    in_game_folder do |dir|
      File.write(File.join(dir, "look.rb"), LOOK)

      out, status = vblank("run", "tidy.rb", "--console", "gba", "--script", "look.rb", "--no-window",
                           "--pictures-in", File.join("build", "shots"), dir: dir)

      assert status.success?, out
      assert_equal %w[.gitignore shots], listed(File.join(dir, "build"))

      built!("tidy.rb", dir: dir)

      assert_equal (CARTRIDGES + %w[shots]).sort, listed(File.join(dir, "build"))
    end
  end

  # The consoles of one game can be built by commands run side by side.
  def test_two_builds_at_once_leave_the_build_folder_out_of_git
    in_game_folder do |dir|
      builds = %w[gba gbc].map { |console| Thread.new { vblank("build", "tidy.rb", "--console", console, dir: dir) } }
      builds.map(&:value).each { |out, status| assert status.success?, out }

      assert_equal CARTRIDGES, listed(File.join(dir, "build"))
    end
  end

  # A file of that name is in the way. The build says so before it builds anything, and leaves the
  # file as it was.
  def test_a_file_called_build_is_refused_in_plain_words
    in_game_folder do |dir|
      File.write(File.join(dir, "build"), "mine")

      [%w[tidy.rb], %w[tidy.rb --format web], %w[tidy.rb --format ruby]].each do |args|
        out, status = vblank("build", *args, dir: dir)

        refute status.success?, out
        assert_match(/cannot make the folder build, because there is a file with that name/, out, args.join(" "))
        assert_match(/--output/, out)
        refute_match(/\.rb:\d+:in /, out, "no backtrace")
        refute_match(/TIDY has a problem/, out, "the folder is at fault, not the game")
      end

      out, status = ruby_game(dir: dir)

      refute status.success?, out
      assert_match(/there is a file with that name/, out)
      refute_match(/\.rb:\d+:in /, out, "no backtrace")
      assert_equal "mine", File.read(File.join(dir, "build"))
      assert_equal %w[build tidy.rb], listed(dir)
    end
  end

  def test_a_folder_a_person_cannot_write_to_is_refused_in_plain_words
    in_game_folder do |dir|
      closed_to_writes(dir) do
        out, status = vblank("build", "tidy.rb", dir: dir)

        refute status.success?, out
        assert_match(/cannot make the folder build, because you do not have permission to write/, out)
        assert_match(/--output/, out)
        refute_match(/\.rb:\d+:in /, out, "no backtrace")
        refute_match(/Checking/, out, "refused before the build")

        out, status = ruby_game(dir: dir)

        refute status.success?, out
        assert_match(/you do not have permission to write/, out)
        refute_match(/\.rb:\d+:in /, out, "no backtrace")
        refute_match(/Checking/, out, "refused before the build")
      end
      assert_equal %w[tidy.rb], listed(dir)
    end
  end

  def test_a_build_folder_a_person_cannot_write_in_is_refused_in_plain_words
    in_game_folder do |dir|
      build = File.join(dir, "build")
      Dir.mkdir(build)

      closed_to_writes(build) do
        [%w[tidy.rb], %w[tidy.rb --format web]].each do |args|
          out, status = vblank("build", *args, dir: dir)

          refute status.success?, out
          assert_match(/cannot write in the folder build, because you do not have permission/, out)
          assert_match(/--output/, out)
          refute_match(/\.rb:\d+:in /, out, "no backtrace")
          refute_match(/Checking/, out, "refused before the build")
        end

        out, status = ruby_game(dir: dir)

        refute status.success?, out
        assert_match(/cannot write in the folder build/, out)
        refute_match(/\.rb:\d+:in /, out, "no backtrace")
        refute_match(/Checking/, out, "refused before the build")
      end
      assert_empty Dir.children(build)
    end
  end

  # Asking whether a folder can be written takes a library on Windows that a build needs for
  # nothing else, so a build goes on without the answer where it does not load.
  def test_a_build_goes_on_where_the_library_that_asks_windows_does_not_load
    in_game_folder do |dir|
      Dir.mktmpdir do |stand_in|
        File.write(File.join(stand_in, "fiddle.rb"), "raise LoadError, 'no fiddle here'\n")
        out, status = Open3.capture2e(RUBY, "-I", stand_in, BIN, "build", "tidy.rb", chdir: dir)

        assert status.success?, out
        assert_equal CARTRIDGES, listed(File.join(dir, "build"))
      end
    end
  end

  # A game whose own folder is called build gets a build folder in it, as any game does, and no
  # .gitignore is written into the folder that holds the game.
  def test_a_game_in_a_folder_called_build_keeps_its_source_in_sight
    Dir.mktmpdir do |dir|
      folder = File.join(File.realpath(dir), "build")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "tidy.rb"), GAME)

      out = built!("tidy.rb", dir: folder)

      assert_equal %w[build tidy.rb], listed(folder), out
      assert_equal CARTRIDGES, listed(File.join(folder, "build"))
    end
  end
end
