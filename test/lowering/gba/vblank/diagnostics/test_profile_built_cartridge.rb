# frozen_string_literal: true

require "test_helper"

require "open3"
require "rbconfig"
require "tmpdir"

# `vblank profile CARTRIDGE.gba --tape T --frames A..B` measures a cartridge that is already built,
# so a long game is measured in seconds and not after its whole build. The names of its routines
# come from the file `vblank build` writes beside the cartridge. The game's own file is deleted
# before each profile here, which is what shows nothing is built again.
class TestProfileBuiltCartridge < Minitest::Test
  include EmulatorSupport

  RUBY = RbConfig.ruby.freeze
  BIN = VBlank.root.join("bin/vblank").to_s

  # A game whose pass is slow only while A is down.
  GAME = <<~RUBY
    VBlank.game("SPINNER", consoles: %i[gba]) do
      screen :bitmap
      total = 0
      func(:spin) { repeat(3000) { total += 3 } }
      game_loop { call :spin if pressed(:a) }
    end
  RUBY

  # A down on frame 30 alone.
  PRESSES = <<~TAPE
    vblank tape 1
    recorded on: SPINNER 0x00000000
    starts from: power-on

    29 -
    1 a
    10 -
  TAPE

  def setup
    require_emulator!
  end

  private def cli(*args, dir:) = Open3.capture2e(RUBY, BIN, *args, chdir: dir)

  # A directory with the game built and its file taken away again, so only the cartridge is left.
  private def built_directory
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "spinner.rb"), GAME)
      File.write(File.join(dir, "a.tape"), PRESSES)
      out, status = cli("build", "spinner.rb", dir: dir)
      assert status.success?, out
      File.delete(File.join(dir, "spinner.rb"))
      yield dir
    end
  end

  def test_build_writes_the_routine_names_beside_the_cartridge
    built_directory do |dir|
      assert File.file?(File.join(dir, "build", "spinner.gba"))
      assert_match(/spin/, File.read(File.join(dir, "build", "spinner.routines")))
    end
  end

  def test_profile_of_a_cartridge_names_where_the_frames_of_a_tape_went
    built_directory do |dir|
      out, status = cli("profile", "build/spinner.gba", "--tape", "a.tape", "--frames", "29..32", dir: dir)

      assert status.success?, out
      assert_match(/Frame 30 \(holding A\)/, out)
      assert_match(/The busiest frame was 3\d/, out)
      assert_match(/\d+(\.\d)?% .*spin/, out, "the routine the frames went to is named")
    end
  end

  def test_profile_of_a_cartridge_without_its_routine_names_says_so
    built_directory do |dir|
      File.delete(File.join(dir, "build", "spinner.routines"))
      out, status = cli("profile", "build/spinner.gba", "--tape", "a.tape", "--frames", "29..32", dir: dir)

      assert status.success?, out
      assert_match(/Frame 30 \(holding A\)/, out)
      assert_match(/spinner\.routines/, out, "the report names the file it looked for")
    end
  end

  def test_profile_of_a_cartridge_needs_a_tape
    built_directory do |dir|
      out, status = cli("profile", "build/spinner.gba", dir: dir)

      refute status.success?, out
      assert_match(/--tape/, out)
    end
  end
end
