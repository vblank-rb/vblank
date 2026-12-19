# frozen_string_literal: true

require "test_helper"

# A run of VBlank's own tests never writes the DOS drive cache into the user's own cache folder
# (RubyDOSEmulator::DriveCache): test_helper.rb points it at a folder of the run's own.
class TestDOSCacheLocation < Minitest::Test
  def setup
    VBlank::Diagnostics::Emulator.load_dos!
  end

  def test_the_drive_cache_is_not_the_users
    cache = RubyDOSEmulator::DriveCache
    users = File.join(cache.user_cache_folder, "ruby-dos-emulator", "drives")

    refute_equal users, cache.directory
    assert File.directory?(cache.directory) || !File.exist?(cache.directory)
    assert cache.directory.start_with?(Dir.tmpdir) || cache.directory.start_with?(File.realpath(Dir.tmpdir))
  end

  def test_a_machine_played_here_leaves_the_users_cache_alone
    users = File.join(RubyDOSEmulator::DriveCache.user_cache_folder, "ruby-dos-emulator", "drives")
    before = File.directory?(users) ? Dir.children(users).sort : []
    Dir.mktmpdir("dos-cache-location") do |dir|
      File.binwrite(File.join(dir, "TEST.COM"), "\xEB\xFE".b)
      core = VBlank::Diagnostics::Emulator.open_dos(File.join(dir, "TEST.COM"))
      core.run_frame
      core.destroy
    end

    assert_equal before, (File.directory?(users) ? Dir.children(users).sort : [])
  end
end
