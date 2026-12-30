# frozen_string_literal: true

require_relative "../original/own_files" # A lock is opened as one of VBlank's own files

module VBlank
  module Cartridge
    # What is done with a lock file: changing the lock a process holds on it, shared to exclusive
    # or back, and deleting it.
    #
    # A change of lock lets go first and then takes the lock the new way. File#flock on Windows
    # does not change a lock that is held: it adds a second one, so an exclusive lock asked for
    # over a shared one waits for the first, its own, for ever (and with LOCK_NB is refused), and
    # a shared one taken over an exclusive one leaves both. macOS and Linux do change the lock,
    # but not in one step either. So on every machine another process can take the lock in
    # between, and a caller reads again whatever it read under the lock it had.
    module FileLock
      # What File#flock gives back for +mode+: false where +mode+ has LOCK_NB and another holds the
      # file, and then +file+ holds no lock at all.
      def self.unlock_then_lock(file, mode)
        file.flock(File::LOCK_UN)
        file.flock(mode)
      end

      # The lock file at +path+, opened to be locked, and made unless +flags+ say otherwise. It is
      # opened as one of VBlank's own files (Original::OwnFiles): a data pack would take it for an
      # input of its unpacking routine, and Windows lets nobody read a file while another holds it
      # locked.
      def self.open_unrecorded(path, flags = File::RDWR | File::CREAT)
        Original::OwnFiles.unrecorded { File.open(path, flags) }
      end

      # Deletes the lock file at +path+ unless its lock is held, so nobody waiting on it does the
      # locked work a second time. One gone already is passed over. One that cannot be opened or
      # deleted for want of permission is left too, on every system, and nothing is raised: it is
      # empty, and a later pruning comes to it again.
      #
      # Windows deletes no file that is open, as the one locked here is. There it is closed
      # first, and the delete is then refused only while somebody else has the file open.
      def self.delete_unheld(path)
        lock = open_unrecorded(path, File::RDWR)
        return unless lock.flock(File::LOCK_EX | File::LOCK_NB)

        begin
          File.delete(path)
        rescue Errno::EACCES
          lock.close
          File.delete(path)
        end
      rescue Errno::ENOENT, Errno::EACCES
        nil
      ensure
        lock&.close
      end
    end
  end
end
