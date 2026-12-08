# frozen_string_literal: true

require "test_helper"

# A PC always has a clock (Console::Description#clock_always_present), so the interpreter told no
# time still reads one as DOS, and still reads none as the Advance.
class TestReferenceClockAlwaysPresent < Minitest::Test
  private def present_on(console)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: console))
    builder.instance_eval do
      now = clock
      present = var :present, 0
      game_loop { present = 1 if now.present? }
    end
    builder.finalize_program
    Reference.new.run(builder.program, frames: 2)[:present]
  end

  def test_the_interpreter_told_no_time_reads_a_clock_as_dos
    assert_equal 1, present_on(:dos)
  end

  def test_the_interpreter_told_no_time_reads_no_clock_as_the_advance
    assert_equal 0, present_on(:gba)
  end
end
