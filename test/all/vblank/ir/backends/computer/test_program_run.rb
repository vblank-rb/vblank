# frozen_string_literal: true

require "test_helper"

# The program a computer build made is run held to a time and a size, on every system it is
# run on.
class TestProgramRun < Minitest::Test
  RUBY = RbConfig.ruby

  private def ruby_program(code, **how)
    VBlank::IR::Backends::Computer::ProgramRun.run(RUBY, args: ["--disable-gems", "-e", code], **how)
  end

  def test_a_program_is_fed_its_input_and_what_it_prints_comes_back
    assert_equal "heard: a press\n", ruby_program("puts 'heard: ' + $stdin.read", input: "a press")
  end

  # A game stuck in a loop that prints on every pass would otherwise fill the disk for as long
  # as it is given. The pause in its loop keeps what it can print in that time small.
  #
  # Where the system holds the program to the size, the system's own stop is what ends it. Where
  # it does not, the run looks at the size as it goes and says why it stopped the program. The
  # time asked for is far longer than that takes, so only a run that waits it out passes half
  # of it, however busy the machine is.
  def test_a_program_that_prints_past_the_limit_is_stopped
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    error = assert_raises(VBlank::IR::Backends::Computer::Error) do
      ruby_program("loop { $stdout.write('x' * 4096); sleep 0.001 }", most_printed_bytes: 100_000, seconds: 60)
    end

    took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
    assert_operator took, :<, 30, "stopped for its size, not its time"
    return if VBlank::IR::Backends::Computer::ProgramRun::SYSTEM_HOLDS_FILE_SIZE

    assert_match(/printed more than 100000 bytes/, error.message)
  end
end
