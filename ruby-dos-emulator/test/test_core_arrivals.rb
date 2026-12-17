# frozen_string_literal: true

require "test_helper"

# What the machine says of its own time: where the processor has been (Core#take_arrivals), the moments its
# hardware raised the timer's interrupt and began the retrace (Core#take_raises), and the clock each write to
# the AdLib was made at (Core#take_opl_writes with timed: true), all on the one clock.
class TestCoreArrivals < Minitest::Test
  include HandMadeProgram

  # The linear address a program's first byte was loaded at: DOS puts a .COM at 100h of a segment of its own.
  private def loaded_at(core, program)
    found = core.peek(0, 0x10_0000).index(program)
    flunk "the program is nowhere in the machine's first megabyte" unless found
    found
  end

  private def played(program, frames)
    written(program) do |path|
      core = RubyDOSEmulator::Core.new(path)
      3.times { core.run_frame } # DOS has loaded the program by then
      yield core, frames
    ensure
      core&.destroy
    end
  end

  # Writes register B0h = 2Eh to the AdLib again and again.
  ADLIB_LOOP = [0xBA, 0x88, 0x03, 0xB0, 0xB0, 0xEE, # MOV DX,388h ; MOV AL,B0h ; OUT DX,AL
                0x42, 0xB0, 0x2E, 0xEE, # INC DX ; MOV AL,2Eh ; OUT DX,AL
                0x4A, 0xEB, 0xF3].pack("C*").freeze # DEC DX ; JMP to the start
  OUT_OF_THE_VALUE = 9

  def test_a_write_to_the_adlib_has_the_clock_of_the_instruction_that_made_it
    played(ADLIB_LOOP, 8) do |core, frames|
      base = loaded_at(core, ADLIB_LOOP)
      core.watch_arrivals({ base + OUT_OF_THE_VALUE => [] })
      core.take_opl_writes
      frames.times { core.run_frame }
      dropped, arrivals = core.take_arrivals
      writes = core.take_opl_writes(timed: true)

      assert_equal 0, dropped
      assert_operator arrivals.size, :>, 100, "the program reaches its OUT again and again"
      assert_equal arrivals.size, writes.size
      assert_equal [[0xB0, 0x2E]], writes.map { |write| write[1, 2] }.uniq
      # The port takes some cycles to answer, and the write is made as it does: after the instruction began, and before the next one.
      begun = arrivals.map { |arrival| arrival[1] }
      writes.map(&:last).each_with_index do |clock, i|
        assert_operator clock, :>=, begun[i], "write #{i} was stamped before the instruction that made it began"
        assert_operator clock, :<, begun[i + 1], "write #{i} was stamped after the next time round" if begun[i + 1]
      end
    end
  end

  def test_an_arrival_keeps_the_words_it_was_told_to_at_that_moment
    program = copy_keyboard_port
    played(program, 5) do |core, _|
      base = loaded_at(core, program)
      core.watch_arrivals({ base + 4 => [0x600, 0x400] }) # the IN, and where it will have copied the key by the next time
      core.take_arrivals
      core.press(%i[z])
      3.times { core.run_frame }
      _, arrivals = core.take_arrivals

      assert_operator arrivals.size, :>, 100, "the loop reaches its IN again and again"
      assert_equal [base + 4], arrivals.map(&:first).uniq
      assert_equal arrivals.map { |arrival| arrival[1] }.sort, arrivals.map { |arrival| arrival[1] }, "oldest first"
      assert_includes arrivals.map { |arrival| arrival[2] & 0xFF }, 0x2C, "a later arrival finds the key's scan code copied"
    end
  end

  def test_a_raise_of_the_retrace_comes_once_a_frame_a_frame_apart
    played(fill_screen(5), 4) do |core, _|
      core.take_raises
      30.times { core.run_frame }
      dropped, raises = core.take_raises
      retraces = raises.select { |raised| raised.kind == :retrace }.map(&:clock)

      assert_equal 0, dropped
      assert_operator retraces.size, :>=, 28
      gaps = retraces.each_cons(2).map { |before, after| after - before }
      assert_in_delta RubyDOSEmulator::Core::CYCLES_A_SECOND / core.fps, gaps.sum.fdiv(gaps.size), 5
    end
  end

  def test_the_timers_own_raises_come_at_the_rate_the_machine_starts_it_at
    played(fill_screen(5), 4) do |core, _|
      core.take_raises
      80.times { core.run_frame }
      _, raises = core.take_raises
      ticks = raises.select { |raised| raised.kind == :timer }.map(&:clock)

      assert_operator ticks.size, :>=, 15, "the timer starts at 18.2 a second, about once in 3.85 frames at 70 a second"
      gaps = ticks.each_cons(2).map { |before, after| after - before }
      assert_in_delta RubyDOSEmulator::Core::CYCLES_A_SECOND * 65_536 / 1_193_182.0, gaps.sum.fdiv(gaps.size), 100
    end
  end
end
