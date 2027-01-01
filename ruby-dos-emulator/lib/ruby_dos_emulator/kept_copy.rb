# frozen_string_literal: true

require "fileutils"
require "tmpdir"

module RubyDOSEmulator
  # A copy of the core kept on disk to be opened again. Each machine needs a library of its own (see
  # Core), and the system takes about a second over the first time it loads a file, which a later
  # load of that same file does not cost, from any process. So copies are kept in a folder named for
  # the build they came from, and handed out one machine at a time.
  #
  # A copy in use is locked, by a lock the system lets go of however its process ends, so machines
  # in one process and in several each find one nobody has. Nothing sweeps the folder: it is in the
  # system's temporary folder, and a new build of the core gets a folder of its own.
  #
  # A copy must be given back only after its machine is shut and its library closed. The next
  # machine loads the same file, and a library still loaded would hand it the last machine's
  # globals. The library is unloaded when it is closed because it exports nothing but libretro's
  # functions and the probe's, which the probe patch sees to (CoreBuild says why).
  class KeptCopy
    attr_reader :path

    # A copy nobody is using, locked, made if there is none.
    def self.take(library = CoreLibrary.path, folder: folder_for(library))
      FileUtils.mkdir_p(folder)
      (0..).each do |number|
        path = File.join(folder, "core-#{number}.so")
        lock = File.open("#{path}.lock", File::RDWR | File::CREAT)
        if lock.flock(File::LOCK_EX | File::LOCK_NB)
          make(library, path)
          return new(path, lock)
        end
        lock.close
      end
    end

    # The copies of one build go together: its size and the moment it was built tell it apart.
    def self.folder_for(library)
      stat = File.stat(library)
      File.join(Dir.tmpdir, "ruby-dos-emulator-#{stat.size}-#{stat.mtime.to_i}")
    end

    # Made under another name and moved into place, so a process ended half way leaves no part of
    # one.
    def self.make(library, path)
      return if File.file?(path)

      FileUtils.cp(library, "#{path}.new")
      File.rename("#{path}.new", path)
    end
    private_class_method :make

    def initialize(path, lock)
      @path = path
      @lock = lock
    end

    def give_back = @lock.close
  end
end
