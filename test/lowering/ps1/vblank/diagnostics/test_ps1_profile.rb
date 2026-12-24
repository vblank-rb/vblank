# frozen_string_literal: true

require "test_helper"
require "json"
require "stringio"
require "ps1_pass_work"
require "power_on_profile_tests"
require "held_keys_profile_tests"

# A PlayStation program measured as it runs (Diagnostics::PS1Profiler, `rom.profile`): how many frames
# each pass took, which routines took the processor's time, and how long the graphics chip drew.
class TestPS1Profile < Minitest::Test
  include PowerOnProfileTests

  private def power_on_console = :ps1

  include HeldKeysProfileTests

  private def held_keys_console = :ps1
  private def lacked_button = :c

  # A routine of the game's that does most of the work there is, inside a frame.
  BUSY = VBlank.game("BUSY", consoles: %i[ps1]) do
    total = 0
    func(:hard_work) { repeat(3000) { total += 3 } }
    game_loop { call :hard_work }
  end

  # How far past the blank the passes of each game below end, in the picture's lines: how many turns
  # of its loop that takes is measured as the test runs (PS1PassWork), since the lowering makes a turn
  # quicker now and then.
  #
  # A routine too long for one frame: each pass takes two.
  SLOW_LINES = 60..200
  # Work that runs a few lines past the blank after it began: each pass then waits for the next blank,
  # and takes two frames.
  JUST_LATE_LINES = 4..14
  # Work for a little over two frames: each pass runs past its second blank into a third frame, well
  # past the blank's own lines.
  PAST_TWO_FRAMES_LINES = (PS1PassWork::FRAME_LINES + 40)..(PS1PassWork::FRAME_LINES + 100)
  # The just-late work and this many turns more, so each pass ends further past the blank.
  LATER_TURNS = 600

  private def slow = PS1PassWork.game(PS1PassWork.turns_ending_within(SLOW_LINES), routine: :too_much)

  private def just_late
    PS1PassWork.game(PS1PassWork.turns_ending_within(JUST_LATE_LINES), routine: :a_little_too_much)
  end

  private def later
    PS1PassWork.game(PS1PassWork.turns_ending_within(JUST_LATE_LINES) + LATER_TURNS, routine: :a_little_too_much)
  end

  private def past_two_frames = PS1PassWork.game(PS1PassWork.turns_ending_within(PAST_TWO_FRAMES_LINES), routine: :too_much)

  # A routine of its own that does more while B is down.
  WALKER = VBlank.game("WALKER", consoles: %i[ps1]) do
    total = 0
    func(:walk) { repeat(400) { total += 3 } }
    func(:stand) { repeat(20) { total += 3 } }
    game_loop do
      call :stand
      call :walk if held(:b)
    end
  end

  # Rectangles over the whole screen, painted every pass: the graphics chip's work.
  PAINTER = VBlank.game("PAINTER", consoles: %i[ps1]) do
    screen :bitmap
    game_loop do
      repeat(6) { fill_rect 0, 0, screen_width, screen_height, :blue }
    end
  end

  PRESSES = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: WALKER 0x00000000
    starts from: power-on

    100 -
    20 b
    20 -
  TAPE

  EMPTY = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: WALKER 0x00000000
    starts from: power-on
  TAPE

  def test_the_report_names_the_routine_the_frame_went_on_and_what_was_left
    out = StringIO.new
    result = rom(BUSY).profile(out: out, frames: 20)

    assert_equal 20, result.passes
    assert_equal({ 1 => 20 }, result.passes_by_frames)
    assert_operator result.idle_share, :>, 0.1
    assert_operator result.idle_share, :<, 1
    assert_operator result.fewest_lines_spare, :>, 10
    assert_operator result.fewest_lines_spare, :<, 263
    assert_equal result.fewest_lines_spare, result.fewest_lines_spare_unrounded.floor, "the same frame, unrounded"
    assert_kind_of Float, result.fewest_lines_spare_unrounded
    assert_match(/hard_work/, result.game.first.routine)
    assert_operator result.game.first.share, :>, 0.05
    assert_match(/PlayStation: 20 passes/, out.string)
    assert_match(/lines to spare/, out.string)
  end

  # The frames each pass took are the runtime's own count (Runtime::Frame::STEPS), and the time read
  # from the emulator says the same: a pass of two frames leaves next to nothing to spare.
  def test_a_pass_too_long_for_a_frame_is_counted_as_the_frames_it_took
    result = rom(slow).profile(out: StringIO.new, frames: 10)

    assert_equal({ 2 => 10 }, result.passes_by_frames)
    assert_in_delta 30.0, result.fps, 0.2
    assert_match(/too_much/, result.game.first.routine)
    assert_operator result.idle_share, :<, 0.5
  end

  # The lines are read from the run: where the pass went to sleep, counted by the console's own line
  # timer from the blank that began while it ran.
  def test_a_pass_that_ends_a_few_lines_past_the_blank_is_reported_late_by_those_lines
    out = StringIO.new
    result = rom(just_late).profile(out: out, frames: 10)

    assert_equal({ 2 => 10 }, result.passes_by_frames)
    assert_equal 10, result.late_passes.size
    assert(result.late_passes.all? { |lines| lines.between?(1, 20) }, "late by #{result.late_passes}")
    assert_equal({ 2 => result.late_passes }, result.lines_past_blank)
    assert_match(/10 passes ended after the break between pictures began.*Ending \d+( to \d+)? lines? sooner/, out.string)
    assert_match(/10 passes of 2 frames ran \d+( to \d+)? lines? past the last break between pictures/, out.string)
  end

  def test_more_work_past_the_blank_is_more_lines_late
    late = rom(just_late).profile(out: StringIO.new, frames: 6)
    late_more = rom(later).profile(out: StringIO.new, frames: 6)

    assert_equal [{ 2 => 6 }] * 2, [late.passes_by_frames, late_more.passes_by_frames]
    assert_operator late_more.late_passes.min, :>, late.late_passes.max
  end

  # A pass that runs well into a third frame is not a few lines late, so the Advance's line leaves it
  # out; how far past its second blank it ran is said by the frames it took.
  def test_a_pass_of_three_frames_says_how_far_past_its_second_blank_it_ran
    out = StringIO.new
    result = rom(past_two_frames).profile(out: out, frames: 6)

    assert_equal({ 3 => 6 }, result.passes_by_frames)
    assert_empty result.late_passes
    assert(result.lines_past_blank.fetch(3).all? { |lines| lines.between?(24, 120) }, result.lines_past_blank.inspect)
    assert_match(/6 passes of 3 frames ran \d+( to \d+)? lines past the last break between pictures/, out.string)
  end

  def test_a_game_that_keeps_up_has_no_late_passes
    out = StringIO.new
    result = rom(BUSY).profile(out: out, frames: 10)

    assert_empty result.late_passes
    assert_empty result.lines_past_blank
    refute_match(/break between pictures/, out.string)
  end

  def test_the_graphics_chip_drawing_is_its_share_of_the_time
    painted = rom(PAINTER).profile(out: StringIO.new, frames: 10)
    idle = rom(BUSY).profile(out: StringIO.new, frames: 10)

    assert_operator painted.gpu_share, :>, 0.2
    assert_operator painted.gpu_share, :<=, 1
    assert_operator idle.gpu_share, :<, 0.01
  end

  # The reader counts passes the way the profile does, from the runtime's own count, so a slow pass is
  # one pass however many frames it took.
  def test_the_reader_counts_the_passes_the_program_finished
    shorter = VBlank::Diagnostics::Verifier.new(rom(slow), frames: 8).passes
    longer = VBlank::Diagnostics::Verifier.new(rom(slow), frames: 18).passes

    assert_equal 5, longer - shorter
  end

  def test_json_carries_the_same
    out = StringIO.new
    rom(BUSY).profile(out: out, frames: 10, format: :json)
    data = JSON.parse(out.string)

    assert_equal 10, data.fetch("passes")
    assert_match(/hard_work/, data.fetch("game").first.fetch("routine"))
    assert data.key?("gpu_share")
    assert_equal [], data.fetch("late_passes")
  end

  def test_a_frame_made_slow_by_a_press_names_its_routine
    result = rom(WALKER).profile(out: StringIO.new, tape: PRESSES, frames: 90..115)

    assert_operator result.frame(110).lines_spare, :<, result.frame(90).lines_spare
    assert_match(/walk/, result.frame(110).game.first.routine.to_s)
    assert(result.readings.all?(&:new_picture?), "B's work fits in a frame")
  end

  def test_an_empty_tape_agrees_with_the_profile_standing_still
    still = rom(WALKER).profile(out: StringIO.new, frames: 20)
    taped = rom(WALKER).profile(out: StringIO.new, tape: EMPTY, frames: still.measured_frames)

    assert_equal still.fewest_lines_spare, taped.readings.map(&:lines_spare).min
    assert_equal still.game.first.routine, taped.readings.first.game.first.routine
  end

  # A game that does more work while player 3 holds B, and a tape that holds it.
  THIRD_WALKER = VBlank.game("THIRD", consoles: %i[ps1]) do
    total = 0
    func(:walk) { repeat(400) { total += 3 } }
    func(:stand) { repeat(20) { total += 3 } }
    game_loop do
      call :stand
      call :walk if held(:b, player: 3)
    end
  end

  THIRD_PRESSES = VBlank::Playthroughs::Tape.parse(<<~TAPE)
    vblank tape 1
    recorded on: THIRD 0x00000000
    starts from: power-on

    100 -
    20 p3_b
    20 -
  TAPE

  # The third player's presses go to the adapter that carries a third controller.
  def test_a_third_players_presses_on_a_tape_reach_the_game
    result = THIRD_WALKER.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
                         .profile(out: StringIO.new, tape: THIRD_PRESSES, frames: 90..115)

    assert_operator result.frame(110).lines_spare, :<, result.frame(90).lines_spare
    assert_match(/walk/, result.frame(110).game.first.routine.to_s)
  end

  # A tear-free screen with a camera, a fade, blocks or sprites over it is shown from a copy the
  # chip draws after the pass, which a pass's lines to spare leave out. The report says so, and by
  # how much.
  CAMERA_SHOWN = VBlank.game("CAMERA SHOWN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    game_loop do
      clear_screen :blue
      camera 1, 0
    end
  end

  FADE_SHOWN = VBlank.game("FADE SHOWN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    game_loop do
      clear_screen :blue
      fade :black, 20
    end
  end

  PIXELATE_SHOWN = VBlank.game("PIXELATE SHOWN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    game_loop do
      clear_screen :blue
      pixelate 4
    end
  end

  FADE_PIXELATE_SHOWN = VBlank.game("FADE PIXELATE SHOWN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    game_loop do
      clear_screen :blue
      fade :black, 20
      pixelate 4
    end
  end

  # A camera a pixel off the picture and the smallest blocks, which take the longest of both.
  CAMERA_PIXELATE_SHOWN = VBlank.game("CAMERA PIXELATE SHOWN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    game_loop do
      clear_screen :blue
      camera 1, 0
      pixelate 2
    end
  end

  # The same screen with nothing to copy.
  BLUE_SCREEN = VBlank.game("BLUE SCREEN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    game_loop { clear_screen :blue }
  end

  SPRITES_SHOWN = VBlank.game("SPRITES SHOWN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    image(:hero, "#" => :green) { (["########"] * 8).join("\n") }
    sprite :hero, at: [10, 10], over_picture: true
    game_loop { clear_screen :blue }
  end

  private def report_of(game)
    out = StringIO.new
    rom(game).profile(out: out, frames: 20)
    out.string
  end

  def test_the_report_says_the_camera_copy_takes_lines_to_spare
    assert_match(/copies the screen.*about 36 of those lines/m, report_of(CAMERA_SHOWN))
  end

  def test_the_report_says_the_fade_copy_takes_lines_to_spare
    assert_match(/copies the screen.*about 55 of those lines/m, report_of(FADE_SHOWN))
  end

  def test_the_report_says_the_copies_in_blocks_take_lines_to_spare
    assert_match(/block is bigger than one pixel.*copies the screen.*up to about 46 of those lines/m,
                 report_of(PIXELATE_SHOWN))
  end

  # The camera and the sprites have a screen copied where the blocks are of one pixel too.
  def test_the_report_of_a_game_with_a_camera_and_blocks_names_every_reason_for_a_copy
    assert_match(/bigger than one pixel.*camera is away from \(0, 0\).*sprites over the picture.*up to about 46/m,
                 report_of(CAMERA_PIXELATE_SHOWN))
  end

  # What the report says of the pair holds: the copy it tells of takes no more lines than it says.
  def test_the_copy_of_a_camera_and_blocks_takes_no_more_lines_than_the_report_says
    frame = VBlank::Diagnostics::PS1Profiler::FRAME_LINES
    shares = [CAMERA_PIXELATE_SHOWN, BLUE_SCREEN].map { |game| rom(game).profile(out: StringIO.new, frames: 20).gpu_share }

    assert_operator (shares[0] - shares[1]) * frame, :<, 46.5
  end

  def test_the_report_says_the_copy_for_sprites_over_the_picture_takes_lines_to_spare
    assert_match(/sprites over the picture.*copies the screen.*about 36 of those lines/m, report_of(SPRITES_SHOWN))
  end

  def test_the_report_says_a_faded_game_in_blocks_copies_twice
    assert_match(/copies the screen.*about 55 of those lines, and the blocks up to about 46 more/m,
                 report_of(FADE_PIXELATE_SHOWN))
  end

  def test_a_game_shown_from_the_pages_it_draws_says_nothing_of_a_copy
    refute_match(/copies the screen/, report_of(BUSY))
  end

  private def rom(game) = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
end
