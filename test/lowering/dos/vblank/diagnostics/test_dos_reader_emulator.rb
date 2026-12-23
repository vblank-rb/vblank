# frozen_string_literal: true

require "test_helper"
require "open3"
require "rbconfig"
require "tmpdir"

# A DOS program is read back with DOSBox alone. libmgba is a system library that the author of a DOS
# game has no reason to have, so the reader must not load the Advance's emulator for one.
class TestDOSReaderEmulator < Minitest::Test
  SCRIPT = <<~'RUBY'
    require "vblank"
    game = VBlank.game("ALONE", consoles: %i[dos]) do
      screen :bitmap
      game_loop { clear_screen :blue }
    end
    program = VBlank::IR::Backends::DOS.new.build(game.program(console: :dos))
    reader = VBlank::Diagnostics::Verifier.new(program, frames: 5)
    puts !reader.only_color.nil?
    puts VBlank::Diagnostics::Emulator.loaded?
  RUBY

  # In a process of its own: this one may have the Advance's emulator loaded by an earlier test. The
  # script is a file, since a game is read from its file.
  def test_reading_a_dos_program_does_not_load_the_advance_emulator
    Dir.mktmpdir("dos-reader") do |dir|
      script = File.join(dir, "alone.rb")
      File.write(script, SCRIPT)
      output, status = Open3.capture2e(RbConfig.ruby, "-I", VBlank.root.join("lib").to_s, script)

      assert status.success?, "the process ended with #{status}:\n#{output.lines.last(20).join}"
      assert_equal %w[true false], output.lines.last(2).map(&:chomp), output
    end
  end
end
