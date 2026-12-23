# frozen_string_literal: true

require "test_helper"
require "lowering/gba/vblank/playthroughs/test_command_line_film_files"

# What goes wrong with `vblank film` and its film files, and what the command does then: where it
# looks for film_settings.rb, a mistake in a film or settings file told with its file and line in
# place of a backtrace, and a missing program told before any of a project's code runs.
class TestCommandLineFilmMistakes < Minitest::Test
  include FilmProjects

  # A settings file that stops the command if it is run at all.
  STOPS = "raise \"THE SETTINGS RAN\"\n"

  GAME = <<~RUBY
    require "vblank"

    VBlank.game "PONG", consoles: %i[gba] do
      screen :bitmap
      game_loop { clear_screen :blue }
    end
  RUBY

  # +words+ refused with +said+ at +place+ (a file and line), and no backtrace.
  private def assert_mistake(dir, words, place, *said)
    out = refute_film(dir, *words)

    assert_includes out, place, out
    said.each { |text| assert_includes out, text, out }
    refute_match(/^\s+from /, out)
    refute_includes out, "lib/vblank/"
    out
  end

  # A game file is filmed without any settings file being read, however far above it one is.
  def test_a_game_file_is_filmed_without_reading_a_settings_file_above_it
    film_project do |dir|
      write(dir, "film_settings.rb", STOPS)
      write(dir, "game/pong.rb", GAME)

      out = assert_film(File.join(dir, "game"), "pong.rb", "--frames", "5")

      refute_includes out, "THE SETTINGS RAN"
    end
  end

  def test_the_settings_are_looked_for_no_higher_than_the_top_of_the_repository
    film_project do |dir|
      write(dir, "film_settings.rb", STOPS)
      write(dir, "repo/.git/HEAD", "ref: refs/heads/main\n")
      write_dot_cartridge(File.join(dir, "repo"))
      write(dir, "repo/films/walk.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\n")

      listed = assert_film(File.join(dir, "repo"))
      assert_film(File.join(dir, "repo"), "walk")
      assert_film(File.join(dir, "repo"), "films/walk.rb")

      assert_includes listed, "  walk\n"
    end
  end

  # The project is the one the film file is in, so relative paths in it and in its settings are
  # read from there, and its video is kept there.
  def test_a_film_file_given_by_path_is_made_from_anywhere
    film_project do |dir|
      %w[with without elsewhere].each { |name| FileUtils.mkdir_p(File.join(dir, name)) }
      write_dot_cartridge(File.join(dir, "with"))
      write(dir, "with/film_settings.rb", "side \"ours\", \"dot.gba\"\n")
      write(dir, "with/films/walk.rb", "parts 1..2\n")
      write_dot_cartridge(File.join(dir, "without"))
      write(dir, "without/films/walk.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\n")

      assert_film(File.join(dir, "elsewhere"), "../with/films/walk.rb")
      assert_film(File.join(dir, "elsewhere"), File.join(dir, "without/films/walk.rb"))

      assert_path_exists File.join(dir, "with/.cache/films/walk.mp4")
      assert_path_exists File.join(dir, "without/.cache/films/walk.mp4")
      refute_path_exists File.join(dir, "elsewhere/.cache")
    end
  end

  def test_a_film_file_in_no_folder_of_films_is_told_so
    film_project do |dir|
      write(dir, "walk.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\n")

      out = refute_film(dir, "walk.rb")

      assert_includes out, "walk.rb says which frames to show, so it is a film file."
      assert_includes out, "films/"
    end
  end

  def test_a_word_that_no_film_file_has_is_told_with_its_line
    film_project do |dir|
      write(dir, "films/typo.rb", "# a film\nprats 1..3\n")

      assert_mistake(dir, ["typo"], "films/typo.rb line 2", "`prats`", "Did you mean `parts`?")
    end
  end

  def test_a_word_that_film_settings_do_not_have_is_told_with_its_line
    film_project do |dir|
      write(dir, "film_settings.rb", "folders \"films\"\n")

      assert_mistake(dir, [], "film_settings.rb line 1", "`folders`", "Did you mean `folder`?")
    end
  end

  def test_a_file_the_settings_require_and_cannot_find_is_told_with_its_line
    film_project do |dir|
      write(dir, "film_settings.rb", "folder \"films\"\nrequires \"no_such_lib\"\n")
      write(dir, "films/walk.rb", "parts 1..2\n")

      assert_mistake(dir, ["walk"], "film_settings.rb line 2", "no_such_lib")
    end
  end

  def test_a_block_in_braces_after_a_label_is_told_to_put_the_label_in_parentheses
    film_project do |dir|
      write(dir, "films/brace.rb", "parts 1..3\nside \"ours\" { \"dot.gba\" }\n")

      assert_mistake(dir, ["brace"], "films/brace.rb line 2", "side(\"ours\") { ... }")
    end
  end

  def test_an_error_in_a_sides_block_is_told_with_its_line
    film_project do |dir|
      write(dir, "film_settings.rb", "# sides\nside(\"b\") { MyGmae.build }\n")
      write(dir, "films/boom.rb", "parts 1..3\nside(\"b\") { raise \"boom\" }\n")
      write(dir, "films/typo.rb", "parts 1..3\n")

      assert_mistake(dir, ["boom"], "films/boom.rb line 2", "boom")
      assert_mistake(dir, ["typo"], "film_settings.rb line 2", "MyGmae")
    end
  end

  def test_a_word_given_a_wrong_value_is_told_with_its_line
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "films/parts.rb", "parts 5..3\nside \"ours\", \"dot.gba\"\n")
      write(dir, "films/sound.rb", "parts 1..2\nsound \"outs\"\nside \"ours\", \"dot.gba\"\n")
      write(dir, "films/scale.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\nscale 0\n")

      assert_mistake(dir, ["parts"], "films/parts.rb line 1", "`parts:`")
      assert_mistake(dir, ["sound"], "films/sound.rb line 2", "outs")
      assert_mistake(dir, ["scale"], "films/scale.rb line 3", "`scale:`")
    end
  end

  def test_a_console_the_settings_name_and_nobody_has_is_told_with_its_line
    film_project do |dir|
      write(dir, "film_settings.rb", "\nconsole :xbox\n")

      assert_mistake(dir, [], "film_settings.rb line 2", "xbox")
    end
  end

  def test_a_missing_program_is_named_before_any_of_a_projects_code_runs
    film_project do |dir|
      write(dir, "film_settings.rb", STOPS)
      write(dir, "films/walk.rb", "raise \"THE FILM RAN\"\n")

      [["walk"], ["films/walk.rb"]].each do |words|
        out, status = film(dir, *words, env: { "PATH" => File.join(dir, "empty") })

        refute status.success?, out
        assert_includes out, "brew install ffmpeg", words.join(" ")
        refute_includes out, "RAN", words.join(" ")
      end
    end
  end

  # Both folders write to the one kept folder, so each video has its folder's name in front.
  def test_two_folders_with_a_film_of_one_name_keep_both_videos
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", "folder \"a/films\"\nfolder \"b/films\"\nside \"ours\", \"dot.gba\"\n")
      write(dir, "a/films/start.rb", "parts 1..2\n")
      write(dir, "b/films/start.rb", "parts 1..2\nscale 3\n")

      assert_film(dir, "a/films/start.rb")
      assert_film(dir, "b/films/start.rb")

      made = File.join(dir, ".cache/films")
      assert_equal [2 * 240, (2 * 160) + STRIP], video_size(File.join(made, "a-films-start.mp4"))
      assert_equal [3 * 240, (3 * 160) + STRIP], video_size(File.join(made, "b-films-start.mp4"))
    end
  end

  def test_a_film_named_with_a_dot_is_made_by_the_name_the_list_gives
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "films/walk.v2.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\n")

      listed = assert_film(dir)
      assert_includes listed, "vblank film walk.v2"
      assert_film(dir, "walk.v2")

      assert_path_exists File.join(dir, ".cache/films/walk.v2.mp4")
    end
  end

  # A shell does not expand the ~ of --out=~/film.mp4, so the command does.
  def test_an_out_under_the_home_folder_is_written_there
    film_project do |dir|
      write(dir, "pong.rb", GAME)

      assert_film(dir, "pong.rb", "--frames", "5", "--out=~/x.mp4", env: { "HOME" => dir })

      assert_path_exists File.join(dir, "x.mp4")
    end
  end

  def test_two_words_are_refused_in_plain_words
    film_project do |dir|
      out = refute_film(dir, "walk", "door")

      assert_includes out, "vblank film takes one GAME or FILM. Write it as: vblank film [GAME or FILM]"
    end
  end

  # An option that takes more than one line in the help starts each line in one column.
  def test_the_help_lines_up_the_words_of_slice
    out, status = cli("help", "film", dir: VBlank.root.to_s)
    assert status.success?, out
    lines = out.lines
    at = lines.index { |line| line.include?("--slice NAME ...") }

    assert_equal lines[at].index("Build only"), lines[at + 1].index(/\S/), lines[at, 2].join
  end
end
