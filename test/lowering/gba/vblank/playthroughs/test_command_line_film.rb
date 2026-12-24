# frozen_string_literal: true

require "test_helper"
require "json"
require "tmpdir"
require "cli_playing"
require "heard_film"

# `vblank film`: a game played in its console's emulator and written as an MP4, from a script, a
# tape or no buttons at all. Each film is read back with ffprobe and ffmpeg: its size, how many
# frames it holds and, on a few of them, where the walker is.
#
# A film holds the last frame of what it shows for 48 of the film's frames, and it is at least 180
# frames long (Diagnostics::Film), so N frames of a game are N + 47 frames of film, or 180.
class TestCommandLineFilm < Minitest::Test
  include CLIPlaying
  include HeardFilm

  # The strip above a film's pictures, with each side's label.
  STRIP = 28

  # The walker on a Game Boy Color, at that console's screen size.
  COLOR_GAME = <<~RUBY
    require "vblank"

    VBlank.game "TINT", consoles: %i[gba gbc] do
      screen :bitmap
      game_loop { clear_screen :blue }
    end
  RUBY

  # A tone that does not fade, from the twentieth pass.
  BEEP_GAME = <<~RUBY
    require "vblank"

    VBlank.game "BEEP", consoles: %i[gba] do
      screen :bitmap
      enable_sound
      passes = var :passes, 0
      game_loop do
        passes += 1
        beep 440, decay: :none if passes == 20
        clear_screen :blue
      end
    end
  RUBY

  # A game that says so when it is built, for a test that nothing was.
  SHOUTING_GAME = <<~RUBY
    require "vblank"

    VBlank.game "SHOUT", consoles: %i[gba] do
      raise "THE GAME WAS BUILT"
    end
  RUBY

  def test_a_script_writes_a_film_named_for_the_game_file_that_plays_the_script
    with_game_and_scripts do |dir|
      out, status = cli("film", "walker.rb", "--script", "walk.rb", dir: dir)

      assert status.success?, out
      assert_includes out, "Wrote the film to build/walker.mp4."
      film = File.join(dir, "build", "walker.mp4")
      assert_equal [2 * 240, (2 * 160) + STRIP], video_size(film)
      assert_equal 180, frame_count(film), "the script's sixty frames, held to three seconds"
      assert_box_at film, frame: 8, x: 20
      assert_box_at film, frame: 59, x: 60
    end
  end

  def test_with_no_script_or_tape_it_films_ten_seconds_with_no_button_pressed
    with_game_and_scripts do |dir|
      out, status = cli("film", "walker.rb", dir: dir)

      assert status.success?, out
      film = File.join(dir, "build", "walker.mp4")
      assert_equal 600 + 47, frame_count(film)
      assert_box_at film, frame: 599, x: 20
    end
  end

  def test_frames_films_that_many_frames_or_a_part_of_them
    with_game_and_scripts do |dir|
      out, status = cli("film", "walker.rb", "--frames", "200", "--out", "two_hundred.mp4", dir: dir)
      assert status.success?, out
      assert_equal 200 + 47, frame_count(File.join(dir, "two_hundred.mp4"))

      out, status = cli("film", "walker.rb", "--script", "walk.rb", "--frames", "31..300", "--out", "part.mp4", dir: dir)
      assert status.success?, out
      part = File.join(dir, "part.mp4")
      assert_equal 270 + 47, frame_count(part)
      assert_box_at part, frame: 0, x: 60
    end
  end

  # The second side is a built cartridge that walks three times as far on the same presses.
  def test_beside_films_a_second_game_next_to_the_first_on_the_same_presses
    with_game_and_scripts do |dir|
      out, status = cli("build", "walker.rb", "-o", "fast.gba", "--set", "speed=6", dir: dir)
      assert status.success?, out
      out, status = cli("run", "walker.rb", "--script", "walk.rb", "--no-window", "--write-tape", "walk.tape", dir: dir)
      assert status.success?, out

      out, status = cli("film", "walker.rb", "--tape", "walk.tape", "--beside", "fast.gba", "--out", "both.mp4", dir: dir)

      assert status.success?, out
      film = File.join(dir, "both.mp4")
      assert_equal [2 * 2 * 240, (2 * 160) + STRIP], video_size(film)
      assert_equal 180, frame_count(film)
      assert_box_at film, frame: 59, x: 60
      assert_box_at film, frame: 59, x: 240 + 140
    end
  end

  # A tape that counts passes of the game loop is turned into frames on the cartridge.
  def test_a_tape_that_counts_passes_is_filmed
    with_game_and_scripts do |dir|
      out, status = cli("run", "walker.rb", "--script", "walk.rb", "--no-window", "--in-passes", "passes",
                        "--write-tape", "passes.tape", dir: dir)
      assert status.success?, out

      out, status = cli("film", "walker.rb", "--tape", "passes.tape", dir: dir)

      assert status.success?, out
      assert_box_at File.join(dir, "build", "walker.mp4"), frame: 179, x: 60
    end
  end

  # Loading a game file a second time would define its constants again, and Ruby warns of each.
  def test_one_game_file_given_twice_is_built_once
    with_game_and_scripts do |dir|
      File.write(File.join(dir, "walker.rb"), "START_AT = 20\n#{GAME}")

      out, status = cli("film", "walker.rb", "--beside", "walker.rb", "--frames", "10", dir: dir)

      assert status.success?, out
      assert_equal 1, out.scan("Building WALKER").size, out
      refute_includes out, "already initialized constant"
      assert_equal [2 * 2 * 240, (2 * 160) + STRIP], video_size(File.join(dir, "build", "walker.mp4"))
    end
  end

  # A cartridge's video goes beside it, so one in the build folder does not make a second.
  def test_a_whole_path_given_to_out_is_printed_as_typed
    with_game_and_scripts do |dir|
      film = File.join(File.realpath(dir), "whole.mp4")
      out, status = cli("film", "walker.rb", "--frames", "10", "--out", film, dir: dir)

      assert status.success?, out
      assert_includes out, "Wrote the film to #{film}."
    end
  end

  def test_a_cartridge_in_the_build_folder_is_filmed_beside_itself
    with_game_and_scripts do |dir|
      out, status = cli("build", "walker.rb", dir: dir)
      assert status.success?, out

      out, status = cli("film", "build/walker.gba", "--frames", "10", dir: dir)

      assert status.success?, out
      assert_includes out, "Wrote the film to build/walker.mp4."
      assert_path_exists File.join(dir, "build", "walker.mp4")
      refute_path_exists File.join(dir, "build", "build")
    end
  end

  def test_a_cartridge_file_alone_is_filmed
    with_game_and_scripts do |dir|
      out, status = cli("build", "walker.rb", "-o", "old.gba", dir: dir)
      assert status.success?, out

      out, status = cli("film", "old.gba", "--frames", "200", dir: dir)

      assert status.success?, out
      film = File.join(dir, "old.mp4")
      assert_equal [2 * 240, (2 * 160) + STRIP], video_size(film)
      assert_equal 200 + 47, frame_count(film)
    end
  end

  def test_console_films_the_game_as_that_console_shows_it
    with_game_and_scripts do |dir|
      File.write(File.join(dir, "tint.rb"), COLOR_GAME)

      out, status = cli("film", "tint.rb", "--console", "gbc", "--frames", "10", dir: dir)

      assert status.success?, out
      assert_equal [2 * 160, (2 * 144) + STRIP], video_size(File.join(dir, "build", "tint.mp4"))
    end
  end

  def test_sound_puts_the_games_sound_in_the_film
    with_game_and_scripts do |dir|
      File.write(File.join(dir, "beep.rb"), BEEP_GAME)

      out, status = cli("film", "beep.rb", "--frames", "60", "--sound", dir: dir)

      assert status.success?, out
      film = File.join(dir, "build", "beep.mp4")
      assert_equal [2], audio_streams(film).map { |stream| stream["channels"] }
      left, = film_sound(film)
      assert_operator onset(left), :>=, 15, "silent until the tone starts"
    end
  end

  # Two games beside each other, heard one on each speaker or each in turn, as --sound says.
  def test_sound_side_by_side_and_in_turn_are_heard_as_they_say
    with_game_and_scripts do |dir|
      File.write(File.join(dir, "beep.rb"), BEEP_GAME)
      File.write(File.join(dir, "late.rb"), BEEP_GAME.sub("== 20", "== 40"))
      both = %w[beep.rb --beside late.rb --frames 200 --sound]

      out, status = cli("film", *both, "side_by_side", dir: dir)
      assert status.success?, out
      film = File.join(dir, "build", "beep.mp4")
      assert_equal 200 + 47, frame_count(film)
      left, right = film_sound(film)
      assert_in_delta 20, onset(right) - onset(left), 2, "the second on the right"

      out, status = cli("film", *both, "in_turn", dir: dir)
      assert status.success?, out
      assert_equal 2 * (200 + 47), frame_count(film)
      left, = film_sound(film)
      first = onset(left.first(200))
      assert_in_delta first + 20, onset(left.drop(200 + 47)), 2, "the second on the second showing"
    end
  end

  def test_a_missing_program_is_named_with_how_to_install_it_before_the_game_is_built
    with_game_and_scripts do |dir|
      File.write(File.join(dir, "shout.rb"), SHOUTING_GAME)
      nothing_installed = ruby_with_search_path(File.join(dir, "empty"))

      out, status = Open3.capture2e(*nothing_installed, BIN, "film", "shout.rb", chdir: dir)

      refute status.success?, out
      assert_includes out, "A film needs ImageMagick and ffmpeg."
      assert_includes out, VBlank::Messages::OutsideProgram::FFMPEG.how_to_get
      assert_includes out, VBlank::Messages::OutsideProgram::IMAGEMAGICK.how_to_get
      refute_includes out, "THE GAME WAS BUILT"
      refute_path_exists File.join(dir, "build")
    end
  end

  # Each is refused before anything is built, so the game that says it was built never does.
  def test_what_cannot_be_filmed_is_refused_before_the_game_is_built
    with_game_and_scripts do |dir|
      File.write(File.join(dir, "shout.rb"), SHOUTING_GAME)
      out, status = cli("build", "walker.rb", "-o", "old.gba", dir: dir)
      assert status.success?, out
      File.write(File.join(dir, "walk.tape"), "vblank tape 1\nrecorded on: WALKER 0x00000000\nstarts from: power-on\n\n10 -\n")
      File.write(File.join(dir, "saved.tape"), FROM_A_SAVE_TAPE)
      File.write(File.join(dir, "match.tape"), MATCH_TAPE)

      { %w[shout.rb --beside gone.gba] => "I cannot find gone.gba",
        %w[gone.rb] => "I cannot find gone.rb",
        %w[shout.rb --script gone.rb] => "I cannot find the script file gone.rb",
        %w[shout.rb --tape walk.tape --script walk.rb] => "--tape and --script",
        %w[shout.rb --playthrough walk] => "--playthrough needs --script",
        %w[shout.rb --tape saved.tape] => "A film plays a tape from power-on",
        %w[shout.rb --tape match.tape] => "This tape is of a match of 2 players",
        %w[shout.rb --frames 0] => "--frames 0 is not a number of frames",
        %w[shout.rb --frames soon] => "--frames soon is not a number of frames",
        %w[shout.rb --out film.mov] => "does not end in .mp4",
        %w[shout.rb --out nowhere/film.mp4] => "cannot be written",
        %w[old.gba --set speed=6] => "--set changes a game file",
        %w[old.gba --slice one] => "--slice changes a game file",
        %w[old.gba --console gbc] => "old.gba is a Game Boy Advance cartridge",
        %w[shout.rb --sound side_by_side] => "--sound side_by_side puts one picture's sound on each speaker",
        %w[shout.rb --sound nobody] => "--sound nobody names no picture of this video. The pictures are shout.rb",
        %w[shout.rb --sound --on interpreter] => "--sound cannot go with --on interpreter",
      }.each do |words, said|
        out, status = cli("film", *words, dir: dir)

        refute status.success?, "vblank film #{words.join(' ')}:\n#{out}"
        assert_includes out, said, "vblank film #{words.join(' ')}"
        refute_includes out, "THE GAME WAS BUILT", "vblank film #{words.join(' ')}"
        refute_includes out, "sound:", "vblank film #{words.join(' ')}"
      end
    end
  end

  FROM_A_SAVE_TAPE = <<~TAPE
    vblank tape 1
    recorded on: WALKER 0x00000000
    starts from: a save 0x1A2B3C4D

    10 -
  TAPE

  MATCH_TAPE = <<~TAPE
    vblank tape 1
    recorded on: WALKER 0x00000000
    starts from: power-on
    counts: passes
    match: 2 players, seed 7

    10 -
  TAPE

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

  # The walker's white box, 8 by 8 at +x+ and 60 on the game's screen, is on the film's frame
  # +frame+ (counted from 0), which shows each pixel twice across and down under the strip. The
  # ground a box's width to its right is blue, so a screen that is white all over fails.
  private def assert_box_at(path, frame:, x:)
    pixels, status = Open3.capture2("ffmpeg", "-v", "error", "-i", path, "-vf", "select=eq(n\\,#{frame})", "-frames:v", "1",
                                    "-f", "rawvideo", "-pix_fmt", "rgb24", "-", binmode: true)
    assert status.success?, "ffmpeg read frame #{frame} of #{path}"
    width, = video_size(path)
    colour = ->(across, down) { pixels.byteslice(((down * width) + across) * 3, 3).bytes }
    row = STRIP + (2 * 64)

    box = colour.call(2 * (x + 4), row)
    assert box.all? { |part| part > 200 }, "the box is at #{x} on frame #{frame} of #{path}, and the film shows #{box}"
    beside = colour.call(2 * (x + 12), row)
    assert_operator beside[2], :>, 200, "the ground beside the box is blue, and the film shows #{beside}"
    assert_operator beside[0], :<, 60, "the ground beside the box is blue, and the film shows #{beside}"
  end
end
