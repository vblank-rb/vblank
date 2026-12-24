# frozen_string_literal: true

require "test_helper"
require "running_child"
require "tmpdir"

# A lock on a file is taken one way and then the other by the folders VBlank keeps between builds.
# File#flock changes such a lock on macOS and Linux and adds a second one on Windows, so the
# change is made in one place (Cartridge::FileLock). So this catches a lock changed in place only
# on Windows: elsewhere it holds what FileLock gives to the same answers.
class TestFileLock < Minitest::Test
  include RunningChild

  # Far longer than the child takes. It only catches a lock that is never got.
  SECONDS_TO_LOCK = 60

  # A second handle on the same file stands for another process: a lock is held by the handle that
  # took it.
  CHANGES = <<~RUBY
    require "vblank/cartridge/file_lock"

    lock = File.open(ARGV[0], File::RDWR | File::CREAT)
    other = File.open(ARGV[0], File::RDWR)
    change = ->(mode) { VBlank::Cartridge::FileLock.unlock_then_lock(lock, mode) }
    other_gets = lambda do |mode|
      got = other.flock(mode | File::LOCK_NB)
      other.flock(File::LOCK_UN) if got
      got ? "got" : "refused"
    end

    change.(File::LOCK_SH)
    change.(File::LOCK_EX)
    puts "shared then exclusive, another shared: \#{other_gets.(File::LOCK_SH)}"
    change.(File::LOCK_SH)
    puts "then shared, another shared: \#{other_gets.(File::LOCK_SH)}"
    lock.flock(File::LOCK_UN)
    puts "let go once, another exclusive: \#{other_gets.(File::LOCK_EX)}"
    other.flock(File::LOCK_SH)
    puts "exclusive without waiting beside a shared one: \#{change.(File::LOCK_EX | File::LOCK_NB) ? 'got' : 'refused'}"
  RUBY

  def test_a_lock_is_changed_from_shared_to_exclusive_and_back
    Dir.mktmpdir do |dir|
      printed = ruby_within(SECONDS_TO_LOCK, CHANGES, File.join(dir, "a.lock"))

      assert_equal <<~LINES, printed
        shared then exclusive, another shared: refused
        then shared, another shared: got
        let go once, another exclusive: got
        exclusive without waiting beside a shared one: refused
      LINES
    end
  end
end
