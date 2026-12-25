# frozen_string_literal: true

require "test_helper"

# Where the screen was through a run, on the console's clock: blanks a frame apart until the
# display is switched off and on, which starts its frame again (Pan Docs, "LCD Control").
class TestGBCScreenClock < Minitest::Test
  ScreenClock = VBlank::IR::Backends::GBC::ScreenClock

  # Lines of 100 cycles, so a frame is 15_400 and a blank's 10 lines 1_000. The display is switched
  # off 300 cycles into the blank at 30_800, and on at 33_000: line 144 of that frame, the next
  # blank, is 14_400 later, at 47_400.
  private def restarted
    ScreenClock.new(15_400, line_cycles: 100, requests: [15_400, 30_800, 47_400, 62_800],
                            switches: [[1_000, true], [31_100, false], [33_000, true]])
  end

  private def even = ScreenClock.new(15_400, line_cycles: 100)

  # The display switched on at 1_000, so it asks for blanks 131_328 clocks on and a frame apart
  # after that, and their interrupts were taken 60, 40 and 75 clocks late. A blank's interrupt is
  # taken 20 clocks after its line starts at the soonest (Pan Docs, "Interrupt Handling"), so the
  # least late of them puts the start of each blank's line 20 clocks after the request.
  def test_a_runs_screen_takes_the_least_late_blank_for_where_its_lines_start
    requests = [132_328, 272_776, 413_224]
    blanks = requests.zip([60, 40, 75]).map(&:sum)
    screen = VBlank::IR::Backends::GBC::CheckedRun.screen_clock(blanks, [[1_000, true]])
    third_line = blanks[1] - 140_448 - 20 + (3 * 912)

    assert_equal 132_368, screen.place(0)
    assert_equal 154 + 3, VBlank::IR::Backends::GBC::CheckedRun.screen_line(screen, third_line)
    assert_equal 154 + 2, VBlank::IR::Backends::GBC::CheckedRun.screen_line(screen, third_line - 1)
  end

  def test_with_no_switch_the_blanks_are_a_frame_apart
    assert_equal 30_800, even.last_blank_by(46_199)
    assert_equal 46_200, even.blank_after(30_801)
    assert_equal 30_800, even.blank_after(30_800)
    assert_equal 31_000, even.line_start(30_901)
    assert_equal 38_500, even.cycle_at(Rational(5, 2))
    assert_equal (2 * 154) + 9, even.line_at(31_750)
    assert_equal (0 * 154) + 153, even.line_at(15_300)
  end

  def test_blanks_are_where_the_display_asked_for_them
    assert_equal 30_800, restarted.last_blank_by(47_399)
    assert_equal 47_400, restarted.blank_after(30_801)
    assert_equal 62_800, restarted.blank_after(47_401)
    assert_equal 2, restarted.index_by(47_400)
  end

  def test_the_lines_after_a_restart_are_the_new_frames
    # 33_000 is the first drawn line, 10 lines from the blank; the display was off before it.
    assert_equal 33_000, restarted.line_start(31_150)
    assert_equal 33_100, restarted.line_start(33_001)
    assert_equal (2 * 154) + 10, restarted.line_at(33_000)
    assert_equal (2 * 154) + 11, restarted.line_at(33_100)
    assert_equal (2 * 154) + 10, restarted.line_at(32_000), "the line register reads nought while the display is off"
    assert_equal (2 * 154) + 153, restarted.line_at(47_300)
  end

  def test_a_count_of_frames_is_put_on_the_line_the_screen_drew
    assert_equal 30_800, restarted.cycle_at(2)
    assert_equal 31_000, restarted.cycle_at(2 + Rational(2, 154)), "a line run before the display went off"
    assert_equal 33_000, restarted.cycle_at(2 + Rational(5, 154)), "a line the display skipped"
    assert_equal 33_000, restarted.cycle_at(2 + Rational(10, 154))
    assert_equal 40_000, restarted.cycle_at(2 + Rational(80, 154))
    assert_equal 47_400, restarted.cycle_at(3)
  end
end
