# frozen_string_literal: true

require "test_helper"

# The probe patch's record of the interrupts the console raises (Core#take_raises): the blank's, one a frame, and
# the line timer's, as its count reaches its target, each on the clock Core#take_arrivals counts.
class TestCoreRaises < Minitest::Test
  include HandMadeProgram

  # The second root counter's mode, 1F801114h: counts lines (bit 8), resets at its target (bit 3), raises its
  # interrupt there (bit 4) every time it gets there (bit 6), and the target, 1F801118h, in lines.
  MODE = 0x158
  TARGET_LINES = 10
  MODE_AT = 0x1114
  TARGET_AT = 0x1118

  # The processor's cycles in one frame of 263 lines, as the sound chip's samples measure it (Console::PS1's
  # cycles_a_frame).
  FRAME_CYCLES = 566_122
  LINES_A_FRAME = 263

  def self.program
    words = HandMadeProgram.ports
    # SH t1, distance(t0)
    words += HandMadeProgram.number(MODE) + [0xA509_0000 | MODE_AT]
    words += HandMadeProgram.number(TARGET_LINES) + [0xA509_0000 | TARGET_AT]
    # NOP; BEQ zero, zero, back to the NOP; NOP.
    words + [0, 0x1000_0000 | (-2 & 0xFFFF), 0]
  end

  # The program's end: a loop whose first instruction is reached every turn.
  LOOP_AT = HandMadeProgram::LOAD_AT + ((1 + (2 + 1) + (2 + 1)) * 4)

  def setup
    @dir = Dir.mktmpdir
    @core = RubyPS1Emulator::Core.new(HandMadeProgram.write(@dir, self.class.program))
    @core.take_raises # starts the log
    4.times { @core.run_frame }
    @dropped, @raises = @core.take_raises
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
  end

  def test_the_blank_rises_once_a_frame
    blanks = @raises.select { |raised| raised.kind == :blank }.drop(1) # the console starts in its first blank
    assert_equal 0, @dropped
    assert_operator blanks.size, :>=, 3
    blanks.each_cons(2) { |before, after| assert_in_delta FRAME_CYCLES, after.clock - before.clock, LINES_A_FRAME }
  end

  def test_the_line_timer_rises_every_so_many_lines_a_tick_of_its_own
    timers = @raises.select { |raised| raised.kind == :line_timer }.drop(1) # the first waits for the program to set the timer
    assert_operator timers.size, :>, 3 * LINES_A_FRAME / TARGET_LINES
    gaps = timers.each_cons(2).map { |before, after| after.clock - before.clock }
    line = FRAME_CYCLES.fdiv(LINES_A_FRAME)
    gaps.each { |gap| assert_in_delta line * TARGET_LINES, gap, 2, "a raise comes each time the count reaches its target" }
    assert(timers.all? { |raised| raised.line_tick == raised.clock }, "the line timer rises on the tick that reached its target")
  end

  def test_the_blank_says_where_the_last_line_tick_was_just_before_it
    blanks = @raises.select { |raised| raised.kind == :blank }.drop(1)
    blanks.each do |blank|
      assert_operator blank.line_tick, :<=, blank.clock
      assert_operator blank.clock - blank.line_tick, :<, FRAME_CYCLES / LINES_A_FRAME, "the tick is of the line that ended at the blank"
    end
  end

  def test_raises_are_on_the_clock_the_arrivals_use
    @core.watch_arrivals([LOOP_AT])
    @core.run_frame
    _, raises = @core.take_raises
    _, arrivals = @core.take_arrivals
    assert_operator raises.first.clock, :>, @raises.last.clock
    assert_operator arrivals.first[1], :>, @raises.last.clock
    assert_operator arrivals.last[1], :>=, raises.last.clock - FRAME_CYCLES
  end
end
