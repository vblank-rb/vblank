# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "fileutils"

# A program started while the emulator holds a cartridge open does not get a share of the files.
#
# Windows hands a new process every file handle its parent marked as one to pass on, and C opens
# files so marked unless told otherwise. A file the child holds cannot be removed until the child
# ends, even after the emulator that opened it has been shut: a suite that starts programs while
# it plays cartridges then fails to remove its temporary files.
class TestEmulatorOpenFiles < Minitest::Test
  RUBY_EXECUTABLE = RbConfig.ruby.freeze

  # A made-up BIOS of the right size: sixteen KB of ARM branch instructions, which is what a
  # file must begin with for mGBA to take it as a BIOS. No frame is played, so none of it runs.
  BIOS_BYTES = ([0xEA00_0006].pack("V") * 4096).freeze

  def setup
    skip_on_this_machine "only Windows refuses to remove a file another process holds" unless RUBY_PLATFORM.match?(/mingw|mswin/)
    require_emulator!
  end

  def test_the_cartridge_save_and_bios_can_be_removed_while_a_program_started_meanwhile_still_runs
    in_cartridge_folder do |rom, save, bios, folder|
      core = VBlank::Diagnostics::Emulator.core_class.new(rom, folder, bios)
      assert_path_exists save
      with_running_child do
        core.destroy
        [rom, save, bios].each { |path| File.delete(path) }
      end
    end
  end

  def test_a_bios_loaded_later_can_be_removed_while_a_program_started_meanwhile_still_runs
    in_cartridge_folder do |rom, _save, bios, folder|
      core = VBlank::Diagnostics::Emulator.core_class.new(rom, folder)
      assert core.load_bios(bios)
      with_running_child do
        core.destroy
        File.delete(bios)
      end
    end
  end

  # The save file is named for the cartridge and goes beside it where no save folder is given.
  def test_a_save_beside_the_cartridge_keeps_the_cartridges_name
    in_cartridge_folder do |rom, save, _bios, _folder|
      VBlank::Diagnostics::Emulator.core_class.new(rom).destroy

      assert_path_exists save
    end
  end

  def test_a_save_goes_to_the_save_folder_where_one_is_given
    in_cartridge_folder do |rom, save_beside_cartridge, _bios, folder|
      saves = File.join(folder, "saves")
      Dir.mkdir(saves)
      VBlank::Diagnostics::Emulator.core_class.new(rom, saves).destroy

      assert_path_exists File.join(saves, "score.sav")
      refute_path_exists save_beside_cartridge
    end
  end

  private def in_cartridge_folder
    Dir.mktmpdir("open-files") do |folder|
      rom = File.join(folder, "score.gba")
      bios = File.join(folder, "bios.bin")
      VBlank.build("OPEN", console: :gba, code: "TOPN", maker: "01") do
        screen :bitmap
        game_loop {}
      end.write(rom)
      File.binwrite(bios, BIOS_BYTES)
      yield rom, File.join(folder, "score.sav"), bios, folder
    end
  end

  # A child that lives until its input closes, so it is certainly still running throughout the block.
  private def with_running_child
    reader, writer = IO.pipe
    child = Process.spawn(RUBY_EXECUTABLE, "--disable-gems", "-e", "STDIN.read", in: reader)
    reader.close
    yield
  ensure
    writer&.close
    Process.wait(child) if child
  end
end
