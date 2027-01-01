# frozen_string_literal: true

require "rbconfig"
require "tmpdir"

# A program running beside the test, for a test of what such a program shares with it: the
# emulators' tests that a file can be removed while a program started meanwhile still runs, and
# the tests of code that can wait for ever, which only another process can give up on.
module RunningChild
  RUBY_EXECUTABLE = RbConfig.ruby.freeze
  LIBRARY_FOLDER = VBlank.root.join("lib").to_s.freeze

  # A child opens the file it prints to by itself, from its first argument. A spawn asked to
  # redirect does it on Windows in this process while it starts the child, where the spawns of
  # several Ractors take each other's. Its code is loaded from the file named second, once the
  # output is open, so that code Ruby cannot read says why there.
  RUN_CODE_FILE = "$stdout.reopen(ARGV.shift, 'w'); $stderr.reopen($stdout); $stdout.sync = true; load ARGV.shift"

  # Runs the Ruby +code+ in a process of its own, with this checkout's library, and hands back what
  # it printed. One still running after +seconds+ is stopped and the test fails: a lock that is
  # never got blocks its own process where a time limit inside it cannot reach. It does not take
  # over how this run plays its tests: MT_CPU=1, set where the tests go over processes, refuses
  # --ractor.
  private def ruby_within(seconds, code, *args, env: {})
    Dir.mktmpdir do |dir|
      printed = File.join(dir, "printed")
      File.write(printed, "")
      script = File.join(dir, "child.rb")
      File.write(script, code)
      child = Process.spawn({ "MT_CPU" => nil, "MT_RACTOR" => nil, **env }, RUBY_EXECUTABLE, "-I", LIBRARY_FOLDER, "-e", RUN_CODE_FILE, printed, script, *args)
      status = status_within(child, seconds)
      flunk "still running after #{seconds} seconds:\n#{File.read(printed)}" unless status

      assert status.success?, File.read(printed)
      File.read(printed)
    end
  end

  # How +child+ ended, or nil where it was still running after +seconds+ and is now stopped.
  private def status_within(child, seconds)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
    until (ended = Process.wait2(child, Process::WNOHANG))
      next sleep(0.02) if Process.clock_gettime(Process::CLOCK_MONOTONIC) <= deadline

      Process.kill(:KILL, child)
      Process.wait(child)
      return nil
    end
    ended.last
  end

  # A child that lives until its input closes, so it is certainly still running throughout the block.
  private def with_running_child
    reader, writer = IO.pipe
    child = Process.spawn(RUBY_EXECUTABLE, "--disable-gems", "-e", "STDIN.read", in: reader)
    reader.close
    yield
  ensure
    writer&.close
    Process.wait(child) if child
  end
end
