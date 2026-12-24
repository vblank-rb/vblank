# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "tmpdir"
require "cli_playing"
require "heard_film"

# A film project on disk for the tests of `vblank film` and its film files: cartridges, settings and
# film files written into a folder of their own, the command run there, and the video read back.
# Including it brings in CLIPlaying and HeardFilm, and the mistakes' tests include it too.
module FilmProjects
  include CLIPlaying
  include HeardFilm

  STRIP = 28

  # A square that walks right while the right button is down, built and written where +dir+ is.
  private def write_dot_cartridge(dir, name = "dot.gba", console: :gba)
    cartridge = VBlank.build("FILMED", console: console, out: StringIO.new, err: StringIO.new) do
      screen :tiled
      image(:dot, "#" => :red) { "########\n" * 8 }
      dot = sprite :dot, at: [16, 24]
      game_loop { dot.x += 1 if held(:right) }
    end
    cartridge.write(File.join(dir, name))
    name
  end

  # A side of a settings file or a film file that is a game to build, +extra+ written inside it.
  private def built_side(label, extra = "", consoles: nil)
    build = if consoles
              "VBlank.game(\"FILMED\", consoles: %i[#{consoles}])"
            else
              "VBlank.build(\"FILMED\", console: :gba, out: nil, err: nil)"
            end
    "side(#{label.inspect}#{extra}) do\n  #{build} do\n    game_loop { clear_screen :red }\n  end\nend\n"
  end

  # A game that sounds a tone that does not fade from pass +beep_on+.
  private def beeping_side(label, beep_on)
    <<~RUBY
      side(#{label.inspect}) do
        VBlank.build("HEARD", console: :gba, out: nil, err: nil) do
          enable_sound
          passes = var :passes, 0
          game_loop do
            passes += 1
            beep 440, decay: :none if passes == #{beep_on}
            clear_screen :blue
          end
        end
      end
    RUBY
  end

  private def write(dir, path, text)
    full = File.join(dir, path)
    FileUtils.mkdir_p(File.dirname(full))
    File.write(full, text)
  end

  private def film_project
    Dir.mktmpdir("film-project") { |dir| yield File.realpath(dir) }
  end

  private def film(dir, *args, env: {})
    Open3.capture2e(env, RUBY, BIN, "film", *args, chdir: dir)
  end

  # film, run where no program is on the search path.
  private def film_with_no_programs(dir, *args)
    env, *ruby = ruby_with_search_path(File.join(dir, "empty"))
    Open3.capture2e(env, *ruby, BIN, "film", *args, chdir: dir)
  end

  private def assert_film(dir, *args, env: {})
    out, status = film(dir, *args, env: env)
    assert status.success?, "vblank film #{args.join(' ')}:\n#{out}"
    out
  end

  private def refute_film(dir, *args)
    out, status = film(dir, *args)
    refute status.success?, "vblank film #{args.join(' ')}:\n#{out}"
    out
  end

  private def ffprobe(path, *asked)
    json, status = Open3.capture2("ffprobe", "-v", "error", "-select_streams", "v:0", *asked, "-of", "json", path)
    assert status.success?, "ffprobe read #{path}"
    JSON.parse(json).fetch("streams").first
  end

  private def video_size(path)
    stream = ffprobe(path, "-show_entries", "stream=width,height")
    [stream["width"], stream["height"]]
  end

  private def frame_count(path)
    Integer(ffprobe(path, "-count_frames", "-show_entries", "stream=nb_read_frames").fetch("nb_read_frames"))
  end
end

# `vblank film NAME`: a project's film files, each a few lines naming frames and buttons, made into
# MP4s of the sides the project's film_settings.rb names. The games here are small ones of this
# repository's own, filmed beside themselves.
class TestCommandLineFilmFiles < Minitest::Test
  include FilmProjects

  # One side a game's own file and the other a block, as the settings name them: two sides, twice
  # the Advance's screen each, written under the film's name in the project's build folder.
  def test_a_film_is_made_by_name_from_the_sides_the_settings_name
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", "side(\"ours\") { \"dot.gba\" }\nside \"from its file\", \"dot.gba\"\n")
      write(dir, "films/walk.rb", "parts 1..3, 6..7\nhold :right, on: 2..6\n")

      out = assert_film(dir, "walk")

      made = File.join(dir, "build/films/walk.mp4")
      assert_includes out, "Wrote the film to build/films/walk.mp4."
      assert_equal [2 * 2 * 240, (2 * 160) + STRIP], video_size(made)
      assert_path_exists File.join(dir, "build", ".gitignore")
    end
  end

  # The settings name a folder in a build folder that is not there yet: it is made out of git, as a
  # build makes it.
  def test_a_settings_folder_in_build_leaves_it_out_of_git
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", "out \"build/videos\"\n")
      write(dir, "films/walk.rb", "parts 1..2\nside \"dot\", \"dot.gba\"\n")

      assert_film(dir, "walk")

      assert_path_exists File.join(dir, "build", "videos", "walk.mp4")
      assert_equal "*\n", File.read(File.join(dir, "build", ".gitignore"))
    end
  end

  # With no settings file the films are in films/. A Color side is filmed at its own screen's size,
  # at the scale the film asks.
  def test_a_project_with_no_settings_file_keeps_its_films_in_films
    film_project do |dir|
      write_dot_cartridge(dir, "dot.gbc", console: :gbc)
      write(dir, "films/color.rb", "parts 1..2\nscale 3\nside \"color\", \"dot.gbc\"\n")

      assert_film(dir, "color")

      assert_equal [3 * 160, (3 * 144) + STRIP], video_size(File.join(dir, "build/films/color.mp4"))
    end
  end

  # The settings are found from a folder below the project, and the folder they name for the films
  # is the person's own, so it holds the video and no build folder is made.
  def test_the_settings_are_found_from_a_folder_below_and_out_is_the_persons_own
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", "out \"mine\"\nside \"ours\", \"dot.gba\"\n")
      write(dir, "films/walk.rb", "parts 1..2\n")
      write(dir, "sub/readme", "")

      assert_film(File.join(dir, "sub"), "walk")

      assert_path_exists File.join(dir, "mine/walk.mp4")
      refute_path_exists File.join(dir, "build")
    end
  end

  # A film is made to be watched, so it stays: nothing in the build folder is cleared, however old.
  def test_an_old_film_in_the_build_folder_is_kept
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "films/walk.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\n")
      kept = File.join(dir, "build", "films")
      write(dir, "build/films/old.mp4", "x")
      long_ago = Time.now - (200 * 86_400)
      File.utime(long_ago, long_ago, File.join(kept, "old.mp4"))

      assert_film(dir, "walk")

      assert_equal %w[old.mp4 walk.mp4], Dir.children(kept).sort
    end
  end

  # Listing is cheap: what a film needs is loaded when a film is made.
  def test_with_nothing_given_the_films_are_listed_and_nothing_is_loaded
    film_project do |dir|
      write(dir, "film_settings.rb", "libs \"lib\"\nrequires \"boom\"\n")
      write(dir, "lib/boom.rb", "raise \"THE GAME WAS LOADED\"\n")
      write(dir, "films/walk.rb", "parts 1..2\n")
      write(dir, "films/door.rb", "parts 1..2\n")

      out = assert_film(dir)

      assert_includes out, "Films in films/:\n  door\n  walk\n"
      assert_includes out, "vblank film door"
      refute_path_exists File.join(dir, "build")
    end
  end

  def test_a_project_with_no_films_is_told_how_to_film_a_game
    film_project do |dir|
      out = assert_film(dir)

      assert_includes out, "There are no films in films/."
      assert_includes out, "vblank film pong.rb"
    end
  end

  def test_a_name_with_no_film_lists_them_and_offers_the_game_file_of_that_name
    film_project do |dir|
      write(dir, "films/walk.rb", "parts 1..2\n")
      write(dir, "door.rb", "")

      out = refute_film(dir, "door")

      assert_includes out, "There is no film called door."
      assert_includes out, "walk"
      assert_includes out, "vblank film door.rb"
    end
  end

  # A word with no ending is a film's name, even beside a game file of that name, and the command
  # says which it took.
  def test_a_name_that_is_a_film_and_a_game_file_makes_the_film_and_says_so
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "walk.rb", "raise \"THE GAME FILE WAS LOADED\"\n")
      write(dir, "films/walk.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\n")

      out = assert_film(dir, "walk")

      assert_includes out, "Making the film walk (films/walk.rb). To film the game file walk.rb, give walk.rb."
    end
  end

  def test_a_film_files_path_makes_that_film_and_says_so
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "films/walk.rb", "parts 1..2\nside \"ours\", \"dot.gba\"\n")

      out = assert_film(dir, "films/walk.rb")

      assert_includes out, "films/walk.rb is a film file in films/"
      assert_path_exists File.join(dir, "build/films/walk.mp4")
    end
  end

  # Each game keeps its films and its settings in a block of its own; what is said outside the
  # blocks holds for both. A game's code is loaded only for its own films.
  def test_two_games_have_a_folder_each
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", <<~RUBY)
        out "made"
        folder "games/a/films" do
          libs "games/a"
          requires "broken_game"
        end
        folder "games/b/films" do
          side "b", "dot.gba"
        end
      RUBY
      write(dir, "games/a/broken_game.rb", "raise \"A WAS LOADED\"\n")
      write(dir, "games/a/films/start.rb", "parts 1..2\n")
      write(dir, "games/b/films/start.rb", "parts 1..2\n")

      listed = assert_film(dir)
      assert_includes listed, "Films in games/a/films/:\n  start\n"
      assert_includes listed, "Films in games/b/films/:\n  start\n"

      refused = refute_film(dir, "start")
      assert_includes refused, "games/a/films and games/b/films"
      assert_includes refused, "vblank film games/a/films/start.rb"

      assert_film(dir, "games/b/films/start.rb")
      assert_path_exists File.join(dir, "made/games-b-films-start.mp4")
    end
  end

  def test_what_a_film_file_says_itself_is_refused_with_a_film
    film_project do |dir|
      write(dir, "films/walk.rb", "parts 1..2\nside(\"ours\") { raise \"opened\" }\n")

      [%w[--script walk.rb], %w[--tape walk.tape], %w[--frames 20], %w[--beside other.gba], %w[--set speed=2],
       %w[--slice one], %w[--playthrough walk]].each do |words|
        out = refute_film(dir, "walk", *words)

        assert_includes out, "#{words.first} films a game file", words.join(" ")
        refute_includes out, "opened", words.join(" ")
      end
    end
  end

  # The settings' console and lowering hold where the command line gives none, and the command
  # line's are over them. A cartridge file is one console's and is shown only in the emulator.
  def test_the_command_lines_console_and_way_are_over_the_settings
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", "console :gbc\nlowering \"ruby\"\nside \"file\", \"dot.gba\"\n")
      write(dir, "films/walk.rb", "parts 1..2\n")

      assert_includes refute_film(dir, "walk"), "console: :gbc"
      assert_includes refute_film(dir, "walk", "--console", "gba"), "only in the emulator"
      assert_film(dir, "walk", "--console", "gba", "--on", "emulator")
    end
  end

  # A side shown as the way --on names; a side the film file names with a way of its own keeps it.
  def test_on_shows_the_sides_that_way
    film_project do |dir|
      write(dir, "film_settings.rb", built_side("ours"))
      write(dir, "films/walk.rb", "parts 1..2\n#{built_side('interpreted', ', lowering: "interpreter"')}")

      assert_film(dir, "walk", "--on", "ruby")

      assert_equal [2 * 2 * 240, (2 * 160) + STRIP], video_size(File.join(dir, "build/films/walk.mp4"))
    end
  end

  def test_an_unknown_way_or_console_is_refused_before_any_side_opens
    film_project do |dir|
      write(dir, "films/walk.rb", "parts 1..2\nside(\"ours\") { raise \"opened\" }\n")

      way = refute_film(dir, "walk", "--on", "gameboy")
      console = refute_film(dir, "walk", "--console", "xbox")

      assert_includes way, "gameboy"
      assert_includes console, "xbox"
      refute_includes way + console, "opened"
    end
  end

  def test_a_missing_program_is_named_before_any_side_opens
    film_project do |dir|
      write(dir, "films/walk.rb", "parts 1..2\nside(\"ours\") { raise \"opened\" }\n")

      out, status = film_with_no_programs(dir, "walk")

      refute status.success?, out
      assert_includes out, VBlank::Messages::OutsideProgram::FFMPEG.how_to_get
      refute_includes out, "opened"
    end
  end

  def test_a_film_with_no_frames_or_an_unknown_side_heard_says_so
    film_project do |dir|
      write(dir, "films/none.rb", "hold :a, on: 2\nside \"ours\", \"x.gba\"\n")
      write(dir, "films/walk.rb", "parts 1..2\nsound \"retail\"\nside(\"ours\") { raise \"opened\" }\n")

      assert_includes refute_film(dir, "none"), "parts 1..90"
      out = refute_film(dir, "walk")
      assert_includes out, "\"retail\""
      refute_includes out, "opened"
    end
  end

  # A film file's `sound` hears that side alone, and --sound is over it: with a side's name that
  # side, and with no word every side, one on each speaker.
  def test_sound_hears_the_side_asked_for
    film_project do |dir|
      write(dir, "film_settings.rb", beeping_side("ours", 6) + beeping_side("theirs", 20))
      write(dir, "films/heard.rb", "parts 1..30\nsound \"ours\"\n")
      made = File.join(dir, "build/films/heard.mp4")

      assert_film(dir, "heard")
      left, right = film_sound(made)
      assert_in_delta 6, onset(left), 2, "the film file's side"
      assert_equal onset(left), onset(right)

      assert_film(dir, "heard", "--sound", "theirs")
      left, = film_sound(made)
      assert_in_delta 20, onset(left), 2, "the side --sound names"

      assert_film(dir, "heard", "--sound")
      left, right = film_sound(made)
      assert_in_delta 6, onset(left), 2, "the first side on the left"
      assert_in_delta 20, onset(right), 2, "the second on the right"
    end
  end

  # The settings' `sound` is heard by a film that says none of its own.
  def test_the_settings_sound_is_heard_by_a_film_that_says_none
    film_project do |dir|
      write(dir, "film_settings.rb", "sound \"theirs\"\n" + beeping_side("ours", 6) + beeping_side("theirs", 20))
      write(dir, "films/heard.rb", "parts 1..30\n")

      assert_film(dir, "heard")

      left, right = film_sound(File.join(dir, "build/films/heard.mp4"))
      assert_in_delta 20, onset(left), 2
      assert_equal onset(left), onset(right)
    end
  end

  # --sound with a side's name is over a film that asks for each side in turn: the film is shown
  # once.
  def test_sound_of_one_side_is_over_a_films_own_in_turn
    film_project do |dir|
      write(dir, "film_settings.rb", beeping_side("ours", 6) + beeping_side("theirs", 20))
      write(dir, "films/heard.rb", "parts 1..200\nsound :in_turn\n")

      assert_film(dir, "heard", "--sound", "theirs")

      made = File.join(dir, "build/films/heard.mp4")
      assert_equal 200 + 47, frame_count(made)
      left, = film_sound(made)
      assert_in_delta 20, onset(left), 2
    end
  end

  # --sound alone with three sides shows the film once for each, one heard each time.
  def test_sound_alone_with_three_sides_hears_each_in_turn
    film_project do |dir|
      write(dir, "film_settings.rb", beeping_side("a", 6) + beeping_side("b", 20) + beeping_side("c", 12))
      write(dir, "films/heard.rb", "parts 1..200\n")

      assert_film(dir, "heard", "--sound")

      made = File.join(dir, "build/films/heard.mp4")
      assert_equal 3 * (200 + 47), frame_count(made)
      left, = film_sound(made)
      [6, 20, 12].each_with_index do |beep_on, showing|
        assert_in_delta beep_on, onset(left.drop(showing * (200 + 47)).first(200)), 2, "showing #{showing + 1}"
      end
    end
  end

  # With --sound, a `sound` of the film or the settings that does not fit stops nothing.
  def test_sound_is_over_a_default_that_does_not_fit
    film_project do |dir|
      write(dir, "film_settings.rb", "sound :side_by_side\n" + beeping_side("a", 6) + beeping_side("b", 20))
      write(dir, "films/three.rb", "parts 1..30\n" + beeping_side("c", 12))

      assert_film(dir, "three", "--sound", "c")
      left, = film_sound(File.join(dir, "build/films/three.mp4"))
      assert_in_delta 12, onset(left), 2

      assert_film(dir, "three", "--sound", "in_turn")
    end
  end

  def test_a_sides_block_can_use_what_the_settings_require_from_their_libs
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", "libs \"lib\"\nrequires \"filmed_sides\"\nside(\"ours\") { FilmedSides.cartridge }\n")
      write(dir, "lib/filmed_sides.rb", "module FilmedSides\n  def self.cartridge = \"dot.gba\"\nend\n")
      write(dir, "films/walk.rb", "parts 1..2\n")

      assert_film(dir, "walk")
    end
  end

  # A side outside every block is a side of each folder's films, beside the folder's own.
  def test_a_folders_films_have_the_outside_sides_and_its_own
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "film_settings.rb", "side \"outside\", \"dot.gba\"\nfolder \"films\" do\n  side \"inside\", \"dot.gba\"\nend\n")
      write(dir, "films/walk.rb", "parts 1..2\n")

      assert_film(dir, "walk")

      assert_equal [2 * 2 * 240, (2 * 160) + STRIP], video_size(File.join(dir, "build/films/walk.mp4"))
    end
  end

  def test_a_folders_own_out_and_console_are_over_the_outside_ones
    film_project do |dir|
      write(dir, "film_settings.rb", "out \"outer\"\nconsole :gbc\nfolder \"films\" do\n  out \"inner\"\n  console :gba\nend\n" +
                                     built_side("ours", consoles: "gba gbc"))
      write(dir, "films/walk.rb", "parts 1..2\n")

      assert_film(dir, "walk")

      assert_equal [2 * 240, (2 * 160) + STRIP], video_size(File.join(dir, "inner/walk.mp4"))
      refute_path_exists File.join(dir, "outer")
    end
  end

  # A film can require what its game's tests use. vblank/testing loads minitest/autorun, which reads
  # the command line's words as the process exits, and would refuse the film's options.
  def test_a_film_that_requires_the_test_library_ends_well_with_options
    film_project do |dir|
      write_dot_cartridge(dir)
      write(dir, "films/walk.rb", "require \"vblank/testing\"\nparts 1..2\nside \"ours\", \"dot.gba\"\n")

      out = assert_film(dir, "walk", "--console", "gba", "--sound")

      refute_includes out, "invalid option"
    end
  end

  # A lowering heard beside the cartridge of the same game, one on each speaker: the lowering is
  # held back the frames the cartridge takes to start, silent meanwhile, so the two tones begin
  # together.
  def test_a_lowering_is_heard_in_step_with_its_cartridge
    film_project do |dir|
      write(dir, "films/pair.rb", <<~FILM)
        parts 1..30
        sound :side_by_side
        game = VBlank.game("FILMED", consoles: %i[gba]) do
          enable_sound
          game_loop do
            after(8) { beep 440, decay: :none }
            clear_screen :red
          end
        end
        side "cartridge", game
        side "ruby", game, lowering: "ruby"
      FILM

      assert_film(dir, "pair")

      left, right = film_sound(File.join(dir, "build/films/pair.mp4"))
      assert_in_delta onset(left), onset(right), 1
    end
  end
end
