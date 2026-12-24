# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "closed_to_writes"

# Whether this user can write at a place (Cartridge::WriteAccess), where File.writable? does not
# give the answer on Windows.
class TestWriteAccess < Minitest::Test
  # Windows is asked for the right through Fiddle, which only the main Ractor can call.
  runs_on_the_main_ractor!

  include ClosedToWrites

  WriteAccess = VBlank::Cartridge::WriteAccess

  # Windows lets a file be made in a folder marked read-only, which File.writable? says no to.
  def test_a_folder_windows_marks_read_only_takes_files_and_folders
    skip_for_machine "only Windows marks a folder read-only and still writes in it" unless Gem.win_platform?

    Dir.mktmpdir do |dir|
      marked = File.join(dir, "marked")
      Dir.mkdir(marked)
      system("attrib", "+R", marked, exception: true)

      assert WriteAccess.new_file_in?(marked)
      assert WriteAccess.new_folder_in?(marked)
      File.write(File.join(marked, "made"), "x")
    ensure
      system("attrib", "-R", marked, exception: true)
    end
  end

  # A path read from a command line or a file can come marked as binary, whatever it holds.
  def test_a_path_marked_as_binary_with_letters_outside_english_is_answered
    Dir.mktmpdir do |dir|
      file = File.join(dir, "h\u00e9ros.txt")
      File.write(file, "x")

      assert WriteAccess.file?(file.b)
      closed_to_writes(file) { refute WriteAccess.file?(file.b) }
    end
  end
end
