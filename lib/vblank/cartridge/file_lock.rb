# frozen_string_literal: true

module VBlank
  module Cartridge
    # Changes the lock a process holds on an open file, shared to exclusive or back.
    #
    # It lets go first and then takes the lock the new way. File#flock on Windows does not change a
    # lock that is held: it adds a second one, so an exclusive lock asked for over a shared one
    # waits for the first, its own, for ever (and with LOCK_NB is refused), and a shared one taken
    # over an exclusive one leaves both. macOS and Linux do change the lock, but not in one step
    # either. So on every machine another process can take the lock in between, and a caller reads
    # again whatever it read under the lock it had.
    module FileLock
      # What File#flock gives back for +mode+: false where +mode+ has LOCK_NB and another holds the
      # file, and then +file+ holds no lock at all.
      def self.unlock_then_lock(file, mode)
        file.flock(File::LOCK_UN)
        file.flock(mode)
      end
    end
  end
end
