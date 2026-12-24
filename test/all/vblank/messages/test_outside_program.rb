# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# Programs that stand in for zig, node and the rest, for the tests of what is asked of them.
module StandInPrograms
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

# A program VBlank runs and does not carry (Messages::OutsideProgram).
class TestOutsideProgram < Minitest::Test
  include StandInPrograms

  OutsideProgram = VBlank::Messages::OutsideProgram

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
