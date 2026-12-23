# frozen_string_literal: true

require "test_helper"
require "stringio"

# A tear-free screen changes the page it shows in the vertical blank, however late in its frame
# a pass ends. A screen shown from a copy (a camera away from (0, 0), a fade over a painted
# screen) has the graphics chip still to copy the page as the pass's own work ends, and a copy
# the pass did not wait for is waited for after the blank has begun, with the picture already on
# its way down the screen. Each game's pass does more work than the one before it, so the passes
# end at every part of a frame. The page changes only once the copy is drawn, too, or the
# picture is drawn into as it is shown.
class TestPS1PageChange < Minitest::Test
  LINE_CYCLES = VBlank::Diagnostics::PS1Profiler::LINE_CYCLES
  BLANK_LINES = VBlank::Diagnostics::PS1Profiler::BLANK_LINES
  FRAME_LINES = VBlank::Diagnostics::PS1Profiler::FRAME_LINES

  # The turns of work each pass adds, a few of the picture's lines, and frames enough for the
  # work to grow past a whole frame.
  TURNS_MORE_A_PASS = 600
  FRAMES_PLAYED = 190
  # Just under the picture's lines the graphics chip takes to copy the screen, so a change
  # nearer than this after the copy was asked for came before the copy was drawn. The chip's
  # time for the copy is the hardware's, whatever the lowering does.
  FEWEST_COPY_LINES = 34

  def test_a_page_copied_for_the_camera_is_changed_in_the_blank
    assert_copied_page_changes_in_the_blank("rt_paint_view_shown", camera: true, fades: false)
  end

  def test_a_page_copied_in_blocks_is_changed_in_the_blank
    assert_copied_page_changes_in_the_blank("rt_paint_view_shown", camera: false, fades: false, blocks: true)
  end

  def test_a_page_copied_in_a_fades_colours_and_made_into_blocks_is_changed_in_the_blank
    assert_copied_page_changes_in_the_blank("rt_paint_numbers_shown", camera: false, fades: true, blocks: true)
  end

  def test_a_page_copied_in_a_fades_colours_is_changed_in_the_blank
    assert_copied_page_changes_in_the_blank("rt_paint_numbers_shown", camera: false, fades: true)
  end

  def test_a_page_copied_in_a_fades_colours_for_the_camera_is_changed_in_the_blank
    assert_copied_page_changes_in_the_blank("rt_paint_numbers_shown", camera: true, fades: true)
  end

  private def swept_game(camera:, fades:, blocks:)
    VBlank.game("PAGE CHANGE", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      turns = var :turns, 0
      side = var :side, 1
      sum = var :sum, 0
      game_loop do
        clear_screen :blue
        fill_rect 100, 70, 40, 20, :red
        side = 0 - side
        fade :black, 20 if fades
        turns += TURNS_MORE_A_PASS
        repeat(turns) { sum += side }
        camera side, 0 if camera
        pixelate 2 if blocks
      end
    end
  end

  # The console's clock at each arrival at +copy+ and at each change of the page shown, and at
  # each blank.
  private def clocks_of(game, copy)
    rom = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    watched = [copy, "rt_paint_show_t0"].map { |label| rom.built.code.fetch(label) & 0x1FFF_FFFF }
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "change.exe") do |core|
      core.watch_arrivals(watched)
      core.take_raises
      FRAMES_PLAYED.times { core.run_frame }
      blanks = core.take_raises.last.select { |raised| raised.kind == :blank }.map(&:clock)
      arrivals = core.take_arrivals.last
      copies, changes = watched.map { |address| arrivals.filter_map { |at, clock,| clock if (at & 0x1FFF_FFFF) == address } }
      [copies, changes, blanks]
    end
  end

  private def lines_since(clocks, clock)
    before = clocks.rfind { |one| one <= clock }
    (clock - before).fdiv(LINE_CYCLES) if before
  end

  private def assert_copied_page_changes_in_the_blank(copy, camera:, fades:, blocks: false)
    copies, changes, blanks = clocks_of(swept_game(camera: camera, fades: fades, blocks: blocks), copy)
    longest = changes.each_cons(2).map { |one, next_one| next_one - one }.max
    after_blank = changes.filter_map { |clock| lines_since(blanks, clock) }
    after_copy = changes.filter_map { |clock| lines_since(copies, clock) }

    assert_operator after_copy.length, :>, 80, "the page was changed #{after_copy.length} times after a copy"
    assert_operator longest, :>, FRAME_LINES * LINE_CYCLES * 3 / 2,
                    "no pass grew past a frame, so not every part of a frame was tried"
    late = after_blank.select { |line| line >= BLANK_LINES }
    assert_empty late.map(&:round),
                 "the page changed #{late.length} times after the blank, in the picture being shown"
    early = after_copy.select { |line| line < FEWEST_COPY_LINES }
    assert_empty early.map(&:round),
                 "the page changed #{early.length} times before the copy of it was drawn"
  end
end
