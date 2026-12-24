# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# Programs that stand in for zig, node and the rest, for the tests of what is asked of them.
module StandInPrograms
  # A program called +name+ in +folder+ that prints +answer+, or prints +complaint+ and fails. With
  # +silent_seconds+ it says nothing for that long first.
  private def stand_in(folder, name, answer: "1.0", complaint: nil, silent_seconds: nil)
    if Gem.win_platform?
      wait = ("ping -n #{silent_seconds + 1} 127.0.0.1 >nul" if silent_seconds)
      lines = complaint ? ["echo #{complaint} 1>&2", "exit /b 1"] : ["echo #{answer}"]
      File.write(File.join(folder, "#{name}.cmd"), ["@echo off", *wait, *lines, ""].join("\n"))
    else
      wait = ("sleep #{silent_seconds}" if silent_seconds)
      lines = complaint ? ["echo '#{complaint}' >&2", "exit 1"] : ["echo '#{answer}'"]
      path = File.join(folder, name)
      File.write(path, ["#!/bin/sh", *wait, *lines, ""].join("\n"))
      File.chmod(0o755, path)
    end
  end
end

# A program VBlank runs and does not carry (Messages::OutsideProgram).
class TestOutsideProgram < Minitest::Test
  include StandInPrograms

  OutsideProgram = VBlank::Messages::OutsideProgram

  def test_the_way_to_install_is_mise_and_the_system_asked_about_alone
    mise = "To install zig with mise, run `mise use zig@0.17.0` in the project's folder. "

    assert_equal "#{mise}To install zig on a Mac, run `brew install zig`.", OutsideProgram::ZIG.how_to_get(:mac)
    assert_equal "#{mise}To install zig on Linux, get it from https://ziglang.org/download/.",
                 OutsideProgram::ZIG.how_to_get(:linux)
    assert_equal "#{mise}To install zig on Windows, run `winget install zig.zig --version 0.17.1`.",
                 OutsideProgram::ZIG.how_to_get(:windows)
    assert_equal "To install ffmpeg on Linux, run `sudo apt install ffmpeg`.", OutsideProgram::FFMPEG.how_to_get(:linux)
  end

  # A Linux package of node can be an older one than the build takes.
  def test_node_on_linux_comes_from_its_own_site
    assert_includes OutsideProgram::NODE.how_to_get(:linux), "get it from https://nodejs.org/en/download/."
    refute_includes OutsideProgram::NODE.how_to_get(:linux), "apt"
  end

  def test_a_command_that_does_not_run_gives_way_to_the_next_one
    either = OutsideProgram::IMAGEMAGICK.with(commands: %w[magick convert])
    Dir.mktmpdir do |folder|
      stand_in(folder, "magick", complaint: "no")
      stand_in(folder, "convert")

      found = either.find(folder)

      assert_predicate found, :usable?
      assert_equal "convert", found.command

      stand_in(folder, "convert", complaint: "no")
      found = either.find(folder)

      assert_equal [:broken, "magick"], [found.fault, found.command]
    end
  end

  def test_a_program_that_does_not_answer_counts_as_one_that_does_not_run
    Dir.mktmpdir do |folder|
      stand_in(folder, "zig", answer: "0.17.0", silent_seconds: 20)

      assert_equal :broken, OutsideProgram::ZIG.find(folder, seconds: 1).fault
    end
  end

  # "Run the command again" is about the command the person ran, so how to see the failure comes
  # before how to install.
  def test_how_to_see_why_comes_before_how_to_install
    Dir.mktmpdir do |folder|
      stand_in(folder, "zig", complaint: "no")

      message = assert_raises(OutsideProgram::Unusable) { OutsideProgram::ZIG.find!(folder) }.message

      assert_operator message.index("To see why it fails, run `zig version`."), :<, message.index("To install")
      assert message.end_with?("Then run the command again."), message
    end
  end
end
