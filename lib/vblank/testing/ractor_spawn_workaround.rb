# frozen_string_literal: true

require "minitest"
require "tmpdir"

module VBlank
  module Testing
    # What a test run in Ractors needs on Windows while Ruby has a fault there. in_ractors.rb
    # loads this file for such a run alone.
    #
    # ### This file can be deleted once Ruby is fixed
    #
    # Reported as https://bugs.ruby-lang.org/issues/22850; Ruby 4.1.0 has it. The lock can go once
    # the Ruby in use no longer hangs. The run's printing stays until Ruby stops redirecting its
    # own descriptors: the patch proposed on the ticket cures only the hang. Then delete this
    # file, its test and its line in in_ractors.rb.
    #
    # ### The fault
    #
    # Windows has no fork. To start a program, Ruby turns its own process into what the child is
    # to get (standard input and output, environment, folder), starts the child and turns back.
    # Ractors have no lock in common, so two that start at once take each other's pipes, and a
    # reader waits for ever.
    #
    # ### The lock
    #
    # A Mutex belongs to one Ractor, so the lock is a folder: only one can make it, and the rest
    # try again. It is not `File#flock`, which Ruby on Windows runs on a helper thread that it
    # kills when the caller is interrupted, as a main Ractor is by the others, and that can hang
    # the process. The lock covers the start of a program, never its run.
    #
    # ### What the run prints
    #
    # While a program starts, standard output is that program's, so a dot minitest printed then
    # was read back as its output. The plugin at the foot of this file gives the reporters a
    # duplicate, which Ruby leaves alone. `$stdout` stays as it is: `capture_subprocess_io`
    # redirects it, and a child writes to its descriptor.
    #
    # ### Not covered
    #
    # `exec` takes no lock. What a test prints or warns, and Ruby's own warnings, can still land
    # in a program's output, and code that reads ENV or a relative path during a start can see the
    # program's.
    module RactorSpawnWorkaround
      # Named for the process, so no process waits on another's. A killed run can leave its
      # folder: a later process given the same number removes it here.
      LOCK_FOLDER = File.join(Dir.tmpdir, "vblank-spawn-#{Process.pid}.lock").freeze
      Dir.rmdir(LOCK_FOLDER) if Dir.exist?(LOCK_FOLDER)

      SECONDS_OF_RETRYING_REFUSAL = 5  # A refusal that lasts longer is not Windows being busy
      SECONDS_OF_SILENT_WAITING = 10   # A start that waits longer says so, once

      # Runs the block, which starts one program, with no other start in any Ractor beside it.
      # What `Thread#kill`, `Thread#raise` or a timeout sends is held off until the folder is
      # gone, and let in only while the folder is waited for.
      def self.with_lock
        Thread.handle_interrupt(Object => :never) do
          make_lock_folder
          begin
            yield
          ensure
            remove_lock_folder
          end
        end
      end

      def self.make_lock_folder
        waiting_since = seconds_now
        refused_since = nil
        reported = false
        begin
          Dir.mkdir(LOCK_FOLDER)
        rescue Errno::EEXIST, Errno::EACCES => error
          # Windows also says EACCES for a moment, while it removes the last folder of this name.
          refused_since = error.is_a?(Errno::EACCES) ? refused_since || seconds_now : nil
          if refused_since && seconds_now - refused_since > SECONDS_OF_RETRYING_REFUSAL
            raise "VBlank cannot make the folder #{LOCK_FOLDER}, which lets these tests start one " \
                  "program at a time. The temporary folder must accept new folders. #{error.message}"
          end
          if !reported && seconds_now - waiting_since > SECONDS_OF_SILENT_WAITING
            reported = true
            warn "VBlank has waited #{SECONDS_OF_SILENT_WAITING} seconds to start a program. If no " \
                 "other program is starting, delete the folder #{LOCK_FOLDER}"
          end
          Thread.handle_interrupt(Object => :immediate) { sleep 0.001 }
          retry
        end
      end

      # Windows will not remove a folder while another program has it open. One that stays so is
      # left: this start keeps its answer, and the next one reports that it waits.
      def self.remove_lock_folder
        trying_since = seconds_now
        begin
          Dir.rmdir(LOCK_FOLDER)
        rescue Errno::EACCES
          return if seconds_now - trying_since > SECONDS_OF_RETRYING_REFUSAL

          sleep 0.001
          retry
        end
      end

      def self.seconds_now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      # `Process.spawn`, and Kernel's `spawn` below.
      module LockedSpawn
        def spawn(*args, **options) = RactorSpawnWorkaround.with_lock { super(*args, **options) }
      end

      # `IO.popen`. `Open3` does not use it: it is built on `spawn`.
      module LockedPopen
        def popen(*args, **options)
          pipe = RactorSpawnWorkaround.with_lock { super(*args, **options, &nil) }
          return pipe unless block_given?

          begin
            yield pipe
          ensure
            pipe.close
          end
        end
      end

      # Kernel's ways of starting a program. Ruby's `system` and backticks would keep the lock
      # until the program ended, so both are made here from a locked start and a wait.
      module LockedStarts
        include LockedSpawn

        def system(*args, exception: false, **options)
          status = Process.wait2(Process.spawn(*args, **options)).last
          return true if status.success?
          raise "Command failed with exit #{status.exitstatus}: #{args.grep(String).first}" if exception

          false
        rescue SystemCallError
          raise if exception # else nil, Ruby's answer where nothing started
        end

        def `(command)
          pipe = IO.popen(command)
          pipe.read
        ensure
          pipe&.close
        end
      end

      # The same for calls written with no receiver, where Ruby's are private.
      PrivateLockedStarts = Module.new do
        include LockedStarts

        private :spawn, :system, :`
      end

      Process.singleton_class.prepend(LockedSpawn)
      IO.singleton_class.prepend(LockedPopen)
      Kernel.prepend(PrivateLockedStarts)
      Kernel.singleton_class.prepend(LockedStarts)
    end
  end
end

module Minitest
  # Gives the reporters a duplicate of standard output, unbuffered as that is in a test run:
  # the two built already, and through +options+ every later one.
  def self.plugin_vblank_runner_output_init(options)
    return unless options[:io].fileno == 1

    copy = options[:io].dup
    reporter.reporters.each { |built| built.io = copy }
    options[:io] = copy
  end
end

# Must be first among the extensions: a reporter an earlier one builds keeps the output of then.
Minitest.extensions.unshift("vblank_runner_output")
