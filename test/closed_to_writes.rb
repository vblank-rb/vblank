# frozen_string_literal: true

# A folder or a file closed to writes by the system's own permissions, for a block, and open again
# after it. On Windows `chmod` does nothing to a folder, so there the access list denies this user
# the two rights that add to it: a file (WD) and a folder (AD).
module ClosedToWrites
  private def closed_to_writes(path)
    mode = File.stat(path).mode
    close_to_writes(path)
    skip_for_machine "this user writes where permissions close" if write_allowed?(path)
    yield
  ensure
    open_to_writes(path, mode) if mode
  end

  private def close_to_writes(path)
    return File.chmod(File.directory?(path) ? 0o555 : 0o444, path) unless Gem.win_platform?

    denied = "#{ENV.fetch('USERNAME')}:(WD,AD)"
    system("icacls", path, "/deny", denied, out: File::NULL, exception: true)
  end

  private def open_to_writes(path, mode)
    return File.chmod(mode & 0o7777, path) unless Gem.win_platform?

    system("icacls", path, "/remove:d", ENV.fetch("USERNAME"), out: File::NULL, exception: true)
  end

  # Tried rather than asked: File.writable? answers yes on Windows for what an access list closes.
  private def write_allowed?(path)
    if File.directory?(path)
      probe = File.join(path, "write-probe")
      Dir.mkdir(probe)
      Dir.rmdir(probe)
    else
      File.open(path, "a") { nil }
    end
    true
  rescue Errno::EACCES, Errno::EPERM, Errno::EROFS
    false
  end
end
