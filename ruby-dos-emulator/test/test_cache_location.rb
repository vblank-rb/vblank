# frozen_string_literal: true

require "test_helper"

# A run of this gem's tests never writes into the user's own cache: the helper points the cache at a folder
# of the run's own, and a process the tests start inherits that.
class TestCacheLocation < Minitest::Test
  def test_the_cache_is_a_folder_of_the_runs_own_and_not_the_users
    users = File.join(RubyDOSEmulator::DriveCache.user_cache_folder, "ruby-dos-emulator", "drives")

    refute_equal users, RubyDOSEmulator::DriveCache.directory
    assert RubyDOSEmulator::DriveCache.directory.start_with?(File.realpath(Dir.tmpdir)) ||
           RubyDOSEmulator::DriveCache.directory.start_with?(Dir.tmpdir)
  end

  def test_a_process_the_tests_start_has_the_same_cache
    other = IO.popen([RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-r", "ruby_dos_emulator", "-e",
                      "print RubyDOSEmulator::DriveCache.directory"], &:read)

    assert_equal RubyDOSEmulator::DriveCache.directory, other
  end
end
