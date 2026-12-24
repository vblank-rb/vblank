# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "held_keys_profile_tests"

# A DOS program measured as it runs (Diagnostics::DOSProfiler, `rom.profile`): how many frames each pass
# took, which routines took the processor's time, and how much was left over.
class TestDOSProfile < Minitest::Test
  include HeldKeysProfileTests

  private def held_keys_console = :dos
  private def lacked_button = :x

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
    assert_operator result.fewest_lines_spare, :>, 0.8 * lines_a_frame, "a routine of an eighth of a frame leaves most of it"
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

  # Where each routine's code begins and ends is in the build's labels: the report says how many bytes each
  # takes, and the sizes add up to the code the game's routines are, none of the runtime's.
  def test_the_report_gives_each_routines_size
    program = rom(BRANCHY)
    sizes = program.routine_sizes

    assert_includes sizes.map(&:routine), "routine hard_work"
    assert_includes sizes.map(&:routine), "main"
    assert_equal sizes.map(&:bytes).sort.reverse, sizes.map(&:bytes), "biggest first"
    assert_operator sizes.sum(&:bytes), :<, program.built.code, "the runtime's code is not the game's"
    assert_operator sizes.find { |size| size.routine == "routine hard_work" }.bytes, :>, 20
    human = StringIO.new
    program.profile(out: human, frames: 10)
    assert_match(/Your routines by size:.*\d+ bytes  routine hard_work/m, human.string)
  end

  def test_json_carries_the_same
    out = StringIO.new
    rom(BUSY).profile(out: out, frames: 10, format: :json)
    data = JSON.parse(out.string)

    assert_equal 10, data.fetch("passes")
    assert_match(/hard_work/, data.fetch("game").first.fetch("routine"))
    assert_equal "routine hard_work", data.fetch("routine_sizes").map { |size| size.fetch("routine") }.grep(/hard_work/).first
  end

  def test_a_press_at_the_start_of_the_measuring_is_refused_with_advice_dos_can_follow
    error = assert_raises(ArgumentError) { rom(BUSY).profile(out: StringIO.new, press: [:a]) }

    assert_match(/DOS profile cannot press a button/, error.message)
    assert_match(/leave out --press\. To press a button on a given frame, give a tape of presses \(--tape\)/, error.message)
  end

  EMPTY_TAPE = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: SLOW 0x00000000
    starts from: power-on
  TAPE

  # The slowest pass's frames, read one by one: the profile gives them (slowest_pass_frames), the tape
  # reads exactly those, the pass ends in the last of them, and the routine that took them is named.
  def test_the_frames_of_the_slowest_pass_read_by_a_tape_name_the_heavy_routine
    slow = rom(SLOW)
    result = slow.profile(out: StringIO.new, frames: 4)
    taped = slow.profile(out: StringIO.new, tape: EMPTY_TAPE, frames: result.slowest_pass_frames)

    assert_equal result.slowest_pass_frames.to_a, taped.readings.map(&:frame)
    assert_equal 1, taped.readings.sum(&:passes_ended), "one pass ends over the frames of one pass"
    assert_equal 1, taped.readings.last.passes_ended, "and it ends in the last of them"
    assert_match(/too_much/, taped.busiest.game.first.routine.to_s)
    assert_operator taped.readings.first.awake_share, :>, 0.9
  end

  def test_a_press_on_a_tape_reaches_the_game
    game = VBlank.game("PRESSED", consoles: %i[dos]) do
      total = 0
      func(:walk) { repeat(3000) { total += 3 } }
      game_loop { call :walk if held(:b) }
    end
    tape = VBlank::Playthroughs::Tape.parse("vblank tape 1\nrecorded on: PRESSED 0x00000000\nstarts from: power-on\n\n60 -\n40 b\n")
    taped = rom(game).profile(out: StringIO.new, tape: tape, frames: 40..100)

    assert_operator taped.frame(100).awake_share, :>, taped.frame(50).awake_share + 0.05
    assert_match(/walk/, taped.frame(100).game.first.routine.to_s)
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
