# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"

# A DOS program measured as it runs (Diagnostics::DOSProfiler, `rom.profile`): how many frames each pass
# took, which routines took the processor's time, and how much was left over.
class TestDOSProfile < Minitest::Test
  # A routine of the game's that does most of the work there is, and fits inside a frame.
  BUSY = VBlank.game("BUSY", consoles: %i[dos]) do
    total = 0
    func(:hard_work) { repeat(3000) { total += 3 } }
    game_loop { call :hard_work }
  end

  # A routine far too long for a frame: each pass takes several.
  SLOW = VBlank.game("SLOW", consoles: %i[dos]) do
    total = 0
    func(:too_much) { repeat(300_000) { total += 3 } }
    game_loop { call :too_much }
  end

  # A routine with a loop and a test in it, which has places inside it that its jumps go to.
  BRANCHY = VBlank.game("BRANCHY", consoles: %i[dos]) do
    total = var :total, 0
    func(:hard_work) do
      repeat(300) do
        if total > 30
          total -= 7
        else
          total += 3
        end
      end
    end
    game_loop { call :hard_work }
  end

  def test_the_report_names_the_routine_the_frame_went_on_and_what_was_left
    out = StringIO.new
    result = rom(BUSY).profile(out: out, frames: 20)

    assert_equal 20, result.passes
    assert_equal({ 1 => 20 }, result.passes_by_frames)
    assert_operator result.idle_share, :>, 0.1
    assert_operator result.idle_share, :<, 1
    assert_operator result.fewest_lines_spare, :>, 10
    assert_operator result.fewest_lines_spare, :<, lines_a_frame
    assert_equal result.fewest_lines_spare, result.fewest_lines_spare_unrounded.floor, "the same frame, unrounded"
    assert_kind_of Float, result.fewest_lines_spare_unrounded
    assert_match(/hard_work/, result.game.first.routine)
    assert_operator result.game.first.share, :>, 0.05
    assert_match(/DOS: 20 passes/, out.string)
    assert_match(/lines to spare/, out.string)
  end

  # The frame rate is the card's: about 70 a second in mode 13h and about 60 in Mode X's 480-line timing
  # (Console::DOSHardware::LINES_A_FRAME).
  def test_a_game_that_keeps_up_runs_at_the_rate_the_card_draws_frames
    result = rom(BUSY).profile(out: StringIO.new, frames: 20)

    assert_in_delta card_frame_rate, result.fps, 0.01
    assert_in_delta(mode_x? ? 59.9 : 70.1, result.fps, 0.2)
  end

  # The runtime counts the frames each pass took (Runtime::Frame::STEPS), and the time read from the
  # emulator says the same: a pass of several frames leaves nothing to spare.
  def test_a_pass_too_long_for_a_frame_is_counted_as_the_frames_it_took
    out = StringIO.new
    result = rom(SLOW).profile(out: out, frames: 6)

    assert_equal [result.passes], result.passes_by_frames.values
    assert_operator result.slowest_frames, :>, 1
    assert_equal result.slowest_frames, result.passes_by_frames.keys.max
    assert_in_delta card_frame_rate / result.slowest_frames, result.fps, 0.01
    assert_match(/too_much/, result.game.first.routine)
    assert_operator result.idle_share, :<, 0.1
    assert_match(/slowest pass/i, out.string)
    assert_match(/took #{result.slowest_frames} frames/, out.string)
  end

  # A routine with a loop and a test in it has places inside it. Its time is all under the routine's name,
  # so a routine that is most of a pass is listed as most of it.
  def test_a_routine_is_listed_once_whatever_places_its_loops_and_tests_have
    result = rom(BRANCHY).profile(out: StringIO.new, frames: 20)
    routines = result.game.map(&:routine)

    assert_equal routines.uniq, routines
    assert_equal 1, routines.grep(/hard_work/).length, "listed: #{routines.inspect}"
    assert_operator result.game.first.share, :>, 0.5 * (1 - result.idle_share), "the routine is most of what the game spent"
  end

  # The wait for the card's retrace is the time the game had spare: it is the idle share, never a routine.
  def test_the_wait_for_the_retrace_is_idle_time_and_not_a_routine_of_the_runtime
    result = rom(BUSY).profile(out: StringIO.new, frames: 20)
    listed = (result.game + result.runtime).map(&:routine)

    assert_empty listed.grep(/retrace/)
    assert_operator result.idle_share, :>, 0.5
  end

  def test_json_carries_the_same
    out = StringIO.new
    rom(BUSY).profile(out: out, frames: 10, format: :json)
    data = JSON.parse(out.string)

    assert_equal 10, data.fetch("passes")
    assert_match(/hard_work/, data.fetch("game").first.fetch("routine"))
  end

  def test_a_press_at_the_start_of_the_measuring_is_refused_in_plain_words
    error = assert_raises(ArgumentError) { rom(BUSY).profile(out: StringIO.new, press: [:a]) }

    assert_match(/DOS profile cannot press a button/, error.message)
  end

  private

  def rom(game) = game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)

  # The variant the run builds games as, nil for plain mode 13h.
  def variant = VBlank::Testing::VARIANT

  def mode_x? = variant == :mode_x

  def description = VBlank::Console.for(:dos).described_as(variant)

  def card_frame_rate = description.cycles_a_second.fdiv(description.cycles_a_frame)

  def lines_a_frame = VBlank::Console::DOSHardware::LINES_A_FRAME.fetch(mode_x? ? :mode_x : :mode_13h)
end
