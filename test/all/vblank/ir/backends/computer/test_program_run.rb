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
  # as it is given.
  def test_a_program_that_prints_past_the_limit_is_stopped
    assert_raises(VBlank::IR::Backends::Computer::Error) do
      ruby_program("loop { $stdout.write('x' * 4096) }", most_printed_bytes: 100_000, seconds: 30)
    end
  end
end
