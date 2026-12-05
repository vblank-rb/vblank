# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "running_child"

# A program started while Beetle PSX holds a disc open does not get a share of the disc's files.
#
# Windows hands a new process every file handle its parent marked as one to pass on, and the core
# opens files so marked. A file the child holds cannot be removed until the child ends, even after
# the console that opened it has been shut.
class TestPS1EmulatorOpenFiles < Minitest::Test
  include RunningChild

  def setup
    skip_on_this_machine "only Windows refuses to remove a file another process holds" unless RUBY_PLATFORM.match?(/mingw|mswin/)
    VBlank::Diagnostics::Emulator.load_ps1!
  end

  def test_a_disc_can_be_removed_while_a_program_started_meanwhile_still_runs
    Dir.mktmpdir("open-disc") do |folder|
      cue = File.join(folder, "game.cue")
      image = File.join(folder, "game.bin")
      write_disc(cue)
      core = VBlank::Diagnostics::Emulator.open_ps1(cue, save_dir: folder)
      core.run_frame
      with_running_child do
        core.destroy
        [cue, image].each { |path| File.delete(path) }
        [cue, image].each { |path| refute_path_exists path, "deleted, yet still there while the child holds it" }
      end
    end
  end

  private def write_disc(cue)
    rom = VBlank.build("DISC", console: :ps1, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      game_loop {}
    end
    VBlank::Cartridge::PS1Disc.new(program: rom.bytes, data: "x" * 4096, title: "DISC", stack: 0x801F_FFF0).write(cue)
  end
end
