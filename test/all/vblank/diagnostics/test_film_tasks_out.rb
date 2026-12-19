# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"
require "rake"
require "vblank/diagnostics/film_tasks"

# Where a film task puts its MP4s: a kept folder of its own unless the Rakefile names one.
class TestFilmTasksOut < Minitest::Test
  runs_on_the_main_ractor! # the default folder is found from the working folder, which this changes

  def setup
    @rake_before = Rake.application
    Rake.application = Rake::Application.new
    @repository = File.realpath(Dir.mktmpdir("film-out"))
    FileUtils.mkdir_p(File.join(@repository, ".git"))
  end

  def teardown
    Rake.application = @rake_before
    FileUtils.rm_rf(@repository)
  end

  def test_with_no_out_the_films_go_in_a_kept_folder_of_the_repository
    Dir.chdir(@repository) do
      tasks = VBlank::Diagnostics::FilmTasks.new(:film, env: {}) { |t| t.films = "films" }

      assert_equal File.join(@repository, ".cache", "films"), tasks.out
      assert_path_exists File.join(tasks.out, VBlank::Cartridge::KeptFolder::MARKER)
    end
  end

  def test_an_out_the_rakefile_names_is_the_persons_own_and_is_never_made_a_cache
    Dir.chdir(@repository) do
      tasks = VBlank::Diagnostics::FilmTasks.new(:film, env: {}) do |t|
        t.films = "films"
        t.out = "mine"
      end

      assert_equal "mine", tasks.out
      refute_path_exists File.join(@repository, ".cache")
    end
  end

  def test_defining_the_task_makes_no_folder
    Dir.chdir(@repository) do
      VBlank::Diagnostics::FilmTasks.new(:film, env: {}) { |t| t.films = "films" }

      refute_path_exists File.join(@repository, ".cache")
    end
  end

  # A films folder a game already has is taken as it stands; only its old films go.
  def test_a_films_folder_a_game_already_has_is_taken_and_only_old_films_are_cleared
    Dir.chdir(@repository) do
      folder = File.join(@repository, ".cache", "films")
      FileUtils.mkdir_p(folder)
      File.write(File.join(folder, "old.mp4"), "x")
      File.write(File.join(folder, "notes.txt"), "keep")
      long_ago = Time.now - (200 * 86_400)
      File.utime(long_ago, long_ago, File.join(folder, "old.mp4"), File.join(folder, "notes.txt"))
      FileUtils.touch(File.join(folder, "new.mp4"))

      VBlank::Diagnostics::FilmTasks.new(:film, env: {}) { |t| t.films = "films" }.out

      assert_equal %w[new.mp4 notes.txt], Dir.children(folder).reject { it.start_with?(".") }.sort
    end
  end

  def test_a_persons_variable_moves_the_films
    Dir.chdir(@repository) do
      elsewhere = File.join(@repository, "elsewhere")
      env = { "VBLANK_CACHE_FILMS_PATH" => elsewhere }
      tasks = VBlank::Diagnostics::FilmTasks.new(:film, env: env) do |t|
        t.films = "films"
      end

      assert_equal elsewhere, tasks.out
    end
  end
end
