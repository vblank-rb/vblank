# frozen_string_literal: true

require "fileutils"
require "securerandom"
require "tmpdir"

module RubyDOSEmulator
  # A COPY OF THE CORE FOR ONE MACHINE, never used for a second. A libretro core keeps its whole machine
  # in the library's own globals, so two machines in one process need two libraries (the system loads
  # one file once, whatever its name is not). So each machine gets a file of its own, made here and deleted
  # as soon as the library is loaded (the system keeps the loaded file alive). Windows deletes no file
  # that is loaded, so there the file goes when the machine is shut and its library closed, and the file of
  # a process that ended without shutting its machine goes when a later machine is made.
  #
  # The library is also unloaded when its machine is destroyed, and its static memory goes with it. That
  # needs the core to export nothing but libretro's functions and the probe's, which the probe patch sees
  # to (CoreBuild says why).
  #
  # Each copy's name is made up at random rather than counted: a machine may be made in any Ractor, and
  # only the main one may change a count the class keeps.
  class CoreCopy
    # A copy's file name, which gives the process that made it.
    FILE_NAME = /\Aruby-dos-emulator-core-(\d+)-\h{16}\.so\z/

    class << self
      # A new copy of +library+ in +folder+.
      def make(library = CoreLibrary.path, folder: Dir.tmpdir)
        FileUtils.mkdir_p(folder)
        delete_abandoned(folder) if ON_WINDOWS
        path = File.join(folder, "ruby-dos-emulator-core-#{Process.pid}-#{SecureRandom.hex(8)}.so")
        FileUtils.cp(library, path)
        new(path)
      end

      private

      # Deletes the copies of processes that are gone. A copy that is loaded after all is refused by the
      # system and stays.
      def delete_abandoned(folder)
        Dir.glob("ruby-dos-emulator-core-*.so", base: folder).each do |name|
          pid = name[FILE_NAME, 1]
          FileUtils.rm_f(File.join(folder, name)) if pid && !process_running?(Integer(pid))
        end
      end

      def process_running?(pid)
        Process.kill(0, pid)
        true
      rescue Errno::ESRCH
        false
      rescue Errno::EPERM
        true # someone else's process
      end
    end

    attr_reader :path

    def initialize(path)
      @path = path
    end

    # Deletes the file, where the system lets it: the library loaded from it stays loaded and working.
    def delete = FileUtils.rm_f(@path)
  end
end
