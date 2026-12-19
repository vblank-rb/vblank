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
      tasks = VBlank::Diagnostics::FilmTasks.new { |t| t.films = "films" }

      assert_equal File.join(@repository, ".cache", "vblank", "films"), tasks.out
      assert_path_exists File.join(tasks.out, VBlank::Cartridge::KeptFolder::MARKER)
    end
  end

  def test_an_out_the_rakefile_names_is_the_persons_own_and_is_never_made_a_cache
    Dir.chdir(@repository) do
      tasks = VBlank::Diagnostics::FilmTasks.new { |t| t.films = "films"; t.out = "mine" }

      assert_equal "mine", tasks.out
      refute_path_exists File.join(@repository, ".cache")
    end
  end

  def test_defining_the_task_makes_no_folder
    Dir.chdir(@repository) do
      VBlank::Diagnostics::FilmTasks.new { |t| t.films = "films" }

      refute_path_exists File.join(@repository, ".cache")
    end
  end
end
