# frozen_string_literal: true

require "test_helper"

# The probe patch's clock: where the processor reached a watched instruction and when each write to the sound
# chip was made, both on one count that runs on across frames (Core#watch_arrivals, #take_arrivals,
# #take_spu_writes).
class TestCoreArrivals < Minitest::Test
  include HandMadeProgram

  # Where the number the loop shows is kept, and what it is.
  KEPT_AT = 0x8002_0000
  KEPT = 0x1234_5678

  # SPU main volume left, 1F801D80h: 180h from the chip's first register.
  VOLUME_REGISTER = 0x180
  VOLUME = 0x7FFF

  # The processor's cycles in one frame, as the sound chip's samples measure it (Console::PS1's
  # cycles_a_frame).
  FRAME_CYCLES = 566_122

  # Keeps KEPT, then loops for ever: a NOP, a halfword to the sound chip's main volume, and back to the NOP.
  # Each turn is one arrival at LOOP_HEAD and one write after it.
  LOOP_HEAD = LOAD_AT + (HandMadeProgram.store_at(KEPT_AT, KEPT).size + 2 + 1) * 4

  def self.program
    words = HandMadeProgram.ports + HandMadeProgram.store_at(KEPT_AT, KEPT) + HandMadeProgram.number(VOLUME)
    # NOP; SH t1, 1D80h(t0); BEQ zero, zero, back to the NOP; NOP.
    words + [0, 0xA509_0000 | (0x1C00 + VOLUME_REGISTER) & 0xFFFF, 0x1000_0000 | (-3 & 0xFFFF), 0]
  end

  def setup
    @dir = Dir.mktmpdir
    @core = RubyPS1Emulator::Core.new(HandMadeProgram.write(@dir, self.class.program))
    @core.take_spu_writes # starts the log
    @core.watch_arrivals({ LOOP_HEAD => [KEPT_AT, 0] })
    3.times { @core.run_frame }
    @dropped, @arrivals = @core.take_arrivals
    _, @writes = @core.take_spu_writes(timed: true)
  end

  def teardown
    @core&.destroy
    FileUtils.rm_rf(@dir)
  end

  def test_every_turn_of_the_loop_is_an_arrival_at_its_first_instruction
    assert_equal 0, @dropped
    assert_operator @arrivals.size, :>, 1000
    assert_equal [LOOP_HEAD], @arrivals.map(&:first).uniq
  end

  def test_the_clock_runs_on_across_frames
    clocks = @arrivals.map { |arrival| arrival[1] }
    assert_equal clocks.sort.uniq, clocks
    assert_operator clocks.last - clocks.first, :>, FRAME_CYCLES
  end

  def test_an_arrival_keeps_the_words_named_for_it_as_they_stood
    assert_equal [[KEPT, 0]], @arrivals.map { |arrival| arrival.last(2) }.uniq
  end

  def test_each_sound_write_is_stamped_between_the_arrivals_of_its_own_turn
    assert_equal @arrivals.size, @writes.size
    @writes.zip(@arrivals, @arrivals.drop(1)).each_with_index do |((register, value, clock), (_, turn_begins), (_, next_turn)), turn|
      assert_equal [VOLUME_REGISTER, VOLUME], [register, value]
      assert_operator clock, :>, turn_begins, "write #{turn}"
      assert_operator clock, :<, next_turn, "write #{turn}" if next_turn
    end
  end

  def test_an_address_not_watched_is_not_an_arrival
    core = RubyPS1Emulator::Core.new(HandMadeProgram.write(@dir, self.class.program))
    core.watch_arrivals([LOOP_HEAD + 4])
    core.run_frame
    assert_equal [LOOP_HEAD + 4], core.take_arrivals.last.map(&:first).uniq
    core.destroy
  end

  def test_more_than_two_words_are_refused
    assert_raises(ArgumentError) { @core.watch_arrivals({ LOOP_HEAD => [KEPT_AT, KEPT_AT, KEPT_AT] }) }
  end
end
