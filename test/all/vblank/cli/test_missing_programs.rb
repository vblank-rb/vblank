# frozen_string_literal: true

require "test_helper"
require "cli_playing"
require "tmpdir"

# A command that needs zig, node, ffmpeg or ImageMagick, where that program is not installed, does
# not run, or is too old: it stops before the game file is read, and names what to install. Run as
# a person runs it, with a search path that holds only stand-ins for the programs.
class TestMissingPrograms < Minitest::Test
  include CLIPlaying

  # A game file that stops whatever reads it.
  UNREADABLE_GAME = "raise 'THE GAME FILE WAS READ'\n"

  # What a version manager prints where a program is installed with no version chosen.
  SHIM_REFUSAL = "mise ERROR No version is set for shim"

  ZIG_COMMANDS = [
    %w[build game.rb --format native], %w[build game.rb --format native --shell],
    %w[run game.rb --script walk.rb --on native], %w[run game.rb --script walk.rb --on logic]
  ].freeze

  NODE_COMMANDS = [%w[run game.rb --script walk.rb --on js]].freeze

  def test_a_command_that_builds_c_stops_where_zig_is_not_installed
    each_command(ZIG_COMMANDS) do |words, out|
      assert_names_zig out, words
      assert_includes out, "zig was not found.", words
    end
  end

  def test_a_command_that_builds_c_stops_where_zig_does_not_run
    each_command(ZIG_COMMANDS, broken: %w[zig]) do |words, out|
      assert_names_zig out, words
      assert_includes out, "zig does not work: `zig version` failed.", words
      refute_includes out, SHIM_REFUSAL, words
    end
  end

  def test_a_command_that_builds_c_stops_where_zig_is_too_old
    each_command(ZIG_COMMANDS, old: { "zig" => "0.15.2" }) do |words, out|
      assert_names_zig out, words
      assert_includes out, "The zig installed is 0.15.2.", words
    end
  end

  def test_a_command_that_plays_javascript_stops_where_node_cannot_be_used
    [[{}, "node was not found."], [{ broken: %w[node] }, "node does not work"],
     [{ old: { "node" => "v12.22.9" } }, "The node installed is v12.22.9."]].each do |stand_ins, said|
      each_command(NODE_COMMANDS, **stand_ins) do |words, out|
        assert_includes out, said, words
        assert_includes out, "node 18 or later", words
        assert_includes out, "mise use node@lts", words
        refute_includes out, SHIM_REFUSAL, words
      end
    end
  end

  def test_a_film_stops_where_one_of_its_programs_does_not_run
    each_command([%w[film game.rb]], working: %w[magick], broken: %w[ffmpeg]) do |words, out|
      assert_includes out, "A film needs ffmpeg.", words
      assert_includes out, "ffmpeg does not work: `ffmpeg -version` failed.", words
      assert_includes out, "winget install Gyan.FFmpeg", words
      refute_includes out, "ImageMagick", words
      refute_includes out, SHIM_REFUSAL, words
    end
  end

  def test_a_film_of_another_way_stops_where_that_way_needs_a_program_that_is_not_there
    films = [%w[film game.rb --on native], %w[film films/walk.rb]]
    each_command(films, working: %w[magick ffmpeg]) { |words, out| assert_names_zig out, words }
    each_command([%w[film game.rb --on js]], working: %w[magick ffmpeg]) do |words, out|
      assert_includes out, "mise use node@lts", words
    end
  end

  # A side of a film given as a block answers what it likes. A screen already running needs no
  # zig, and a game it answers is asked for zig before it is built.
  def test_a_film_side_given_as_a_block_needs_zig_only_where_the_block_answers_a_game
    game = 'VBlank.game("STILL", consoles: %i[gba]) { game_loop { wait_vblank } }'
    out, status = film_of_side("side(\"ours\", lowering: \"native\") { #{game} }")

    refute status.success?, out
    assert_names_zig out, "a block answering a game"

    out, status = film_of_side(<<~RUBY)
      side("ours", lowering: "native") do
        screen = Object.new
        def screen.step(_count, keys: 0) = self
        def screen.screenshot(path) = path
        def screen.screen_picture
          VBlank::Diagnostics::Film::Picture.new(pixels: Array.new(38_400, 0), width: 240, height: 160)
        end
        screen
      end
    RUBY

    assert status.success?, out
    assert_includes out, "Wrote the film to"
  end

  # Make the film whose one side is +side+, with ImageMagick and ffmpeg on the search path and no
  # zig: what it printed, and how it ended.
  private def film_of_side(side)
    Dir.mktmpdir("programs") do |dir|
      tools = write_project(dir)
      %w[IMAGEMAGICK FFMPEG].each { |name| pass_on(tools, VBlank::Messages::OutsideProgram.const_get(name)) }
      File.write(File.join(dir, "films", "walk.rb"), "parts 1..2\n#{side}\n")
      env, *ruby = ruby_with_search_path(tools)

      Open3.capture2e(env, *ruby, BIN, "film", "films/walk.rb", chdir: dir)
    end
  end

  # A program in +folder+ that runs this computer's own +program+.
  private def pass_on(folder, program)
    found = program.find
    skip_for_machine "#{program.name} is not installed" unless found.usable?
    return File.symlink(found.path, File.join(folder, found.command)) unless Gem.win_platform?

    File.write(File.join(folder, "#{found.command}.cmd"), "@echo off\n\"#{found.path.tr('/', '\\')}\" %*\n")
  end

  private def assert_names_zig(out, words)
    assert_includes out, "zig 0.17", words
    assert_includes out, "mise use zig@0.17.0", words
    assert_includes out, "winget install zig.zig", words
  end

  # Run each of +commands+ (the words after `vblank`) in a folder whose game file cannot be read,
  # with a search path holding the stand-ins asked for, and hand the block what each printed.
  private def each_command(commands, working: [], broken: [], old: {})
    commands.each do |words|
      Dir.mktmpdir("programs") do |dir|
        tools = write_project(dir)
        working.each { |name| stand_in(tools, name) }
        broken.each { |name| stand_in(tools, name, complaint: "#{SHIM_REFUSAL}: #{name}") }
        old.each { |name, version| stand_in(tools, name, answer: version) }
        env, *ruby = ruby_with_search_path(tools)

        out, status = Open3.capture2e(env, *ruby, BIN, *words, chdir: dir)

        refute status.success?, "#{words.join(' ')}:\n#{out}"
        refute_includes out, "THE GAME FILE WAS READ", words.join(" ")
        assert_empty Dir.glob("build/**/*.{gba,exe,mp4}", base: dir), words.join(" ")
        yield words.join(" "), out
      end
    end
  end

  # The game, a script, a film of it and an empty folder of programs, whose path is handed back.
  private def write_project(dir)
    File.write(File.join(dir, "game.rb"), UNREADABLE_GAME)
    File.write(File.join(dir, "walk.rb"), WALK)
    Dir.mkdir(File.join(dir, "films"))
    File.write(File.join(dir, "films", "walk.rb"), "parts 1..3\nside \"ours\", \"game.rb\", lowering: \"native\"\n")
    File.join(dir, "tools").tap { |tools| Dir.mkdir(tools) }
  end

  # A program called +name+ in +folder+ that prints +answer+, or prints +complaint+ and fails.
  private def stand_in(folder, name, answer: "1.0", complaint: nil)
    if Gem.win_platform?
      lines = complaint ? ["echo #{complaint} 1>&2", "exit /b 1"] : ["echo #{answer}"]
      File.write(File.join(folder, "#{name}.cmd"), ["@echo off", *lines, ""].join("\n"))
    else
      lines = complaint ? ["echo '#{complaint}' >&2", "exit 1"] : ["echo '#{answer}'"]
      path = File.join(folder, name)
      File.write(path, ["#!/bin/sh", *lines, ""].join("\n"))
      File.chmod(0o755, path)
    end
  end
end
