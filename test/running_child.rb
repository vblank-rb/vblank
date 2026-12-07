# frozen_string_literal: true

# A program running beside the test, for a test of what such a program shares with it: the
# emulators' tests that a file can be removed while a program started meanwhile still runs.
module RunningChild
  RUBY_EXECUTABLE = RbConfig.ruby.freeze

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
