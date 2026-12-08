# frozen_string_literal: true

require "test_helper"

# Where the processor's time went, by the linear address of each instruction (Core#take_processor_time),
# the count a profiler reads.
class TestProcessorTime < Minitest::Test
  include HandMadeProgram

  JUMP_TO_ITSELF = "\xEB\xFE".b

  private def played(program)
    written(program) do |path|
      core = RubyDOSEmulator::Core.new(path)
      yield core
    ensure
      core&.destroy
    end
  end

  def test_the_first_ask_starts_the_count_and_answers_nothing
    played(HandMadeProgram.fill_screen(5)) do |core|
      core.run_frame
      assert_empty core.take_processor_time
    end
  end

  # A program that does nothing but jump to itself spends its frames at that one instruction, and the
  # cycles counted add up to the frames' length: the fixed number of cycles a millisecond, over a frame's time.
  def test_a_frame_is_counted_at_the_instruction_it_ran
    played(HandMadeProgram.fill_screen(5)) do |core|
      5.times { core.run_frame }
      core.take_processor_time
      4.times { core.run_frame }
      spent = core.take_processor_time
      loop_at = spent.max_by { |_, cycles| cycles }.first

      assert_equal JUMP_TO_ITSELF, core.peek(loop_at, 2), "the busiest address holds the program's loop"
      assert_operator spent.fetch(loop_at), :>, spent.values.sum * 0.95
      expected = 4 * RubyDOSEmulator::Core::CYCLES * 1000 / core.fps
      assert_in_delta expected, spent.values.sum, expected * 0.001
    end
  end

  # Reading the card's status port is slow: DOSBox charges the port's delay to the IN, so it spends more
  # cycles than an instruction counted as one would. A loop of an IN and a jump has the IN take well over half,
  # and the cycles still add up to the frames' length.
  READ_STATUS_PORT_FOREVER = [0xBA, 0xDA, 0x03, # MOV DX,3DAh
                              0xEC,             # IN AL,DX
                              0xEB, 0xFD].pack("C*").freeze # JMP back to the IN

  def test_a_slow_port_read_is_charged_its_delay
    played(READ_STATUS_PORT_FOREVER) do |core|
      5.times { core.run_frame }
      core.take_processor_time
      4.times { core.run_frame }
      spent = core.take_processor_time
      in_at = spent.max_by { |_, cycles| cycles }.first

      assert_equal "\xEC".b, core.peek(in_at, 1), "the busiest address is the IN"
      assert_operator spent.fetch(in_at), :>, spent.values.sum * 0.6
      expected = 4 * RubyDOSEmulator::Core::CYCLES * 1000 / core.fps
      assert_in_delta expected, spent.values.sum, expected * 0.001
    end
  end

  def test_what_was_counted_is_forgotten_once_taken
    played(HandMadeProgram.fill_screen(5)) do |core|
      3.times { core.run_frame }
      core.take_processor_time
      core.run_frame
      core.take_processor_time

      assert_operator core.take_processor_time.values.sum, :<, 1
    end
  end
end
