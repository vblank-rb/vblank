# frozen_string_literal: true

require "test_helper"
require "differential"

# `redraw_on_change` — a picture drawn when it changes and then left there.
#
# The whole point of the verb is that the game never says how many times to paint.
# A tear-free screen keeps two pictures and shows them in turn, so a change drawn
# once flickers; a plain screen keeps one, so a change drawn once is done. The same
# game code has to be right on both, which is what these tests pin.
class TestRedrawOnChange < Minitest::Test
  include Differential
  include EmulatorSupport

  # A counter shown as a bar, repainted only when it changes. `bump` says when.
  # The bar is drawn over a field that is not repainted, which is what makes a
  # missed page visible: the old bar stays there.
  private def counter_program(tear_free:, bump_on_frame: 2)
    VBlank.game("COUNTER", consoles: [game_console]) do
      if tear_free
        screen :bitmap, tear_free: true
      else
        screen :bitmap
      end
      clear_screen :black

      n = 0
      shown = 0
      bar = redraw_on_change(:bar) do
        fill_rect 0, 0, 240, 40, :black
        draw_rect_at 10, 10, 20, 20, :red
      end

      game_loop do
        n += 1
        if n == bump_on_frame
          shown += 1
          bar.changed
        end
        bar.draw
      end
    end.program(console: game_console)
  end

  # The one that matters. On a tear-free screen a change has to reach both pages,
  # so it is painted twice — and the proof is that the picture is there whichever
  # page you stop on. Stopping on an odd frame and an even frame both show it.
  def test_a_change_reaches_both_pages_of_a_tear_free_screen
    prog = counter_program(tear_free: true)
    red = Color.resolve(:red)

    [6, 7].each do |frames|
      i = game_player.run(prog, frames: frames)
      assert_equal red, i.screen.pixel(15, 15),
                   "after #{frames} frames the bar should be on whichever page is showing"
    end
  end

  # ...and the console says so too, over the whole screen, on both parities.
  def test_the_console_agrees_on_both_parities
    prog = counter_program(tear_free: true)
    assert_backends_agree(prog, frames: 6)
    assert_backends_agree(prog, frames: 7)
  end

  # Without the verb, a single paint lands on one page only: that control is the
  # Advance's (test_redraw_on_change_on_the_advance.rb), since a Color keeps one page.

  # The same game code on a plain screen: one page, so one paint, and the picture
  # is there on every frame. Nothing in the program said which screen it was on.
  def test_the_same_code_is_right_on_a_plain_screen
    prog = counter_program(tear_free: false)
    red = Color.resolve(:red)

    [6, 7].each do |frames|
      i = game_player.run(prog, frames: frames)
      assert_equal red, i.screen.pixel(15, 15)
    end
  end

  # How many paints each screen asks for, said out loud — the fact the game never
  # has to write down.
  def test_the_screen_decides_how_many_paints_a_change_takes
    todo = ->(tear_free) { game_player.run(counter_program(tear_free: tear_free), frames: 2)[:__shown_bar_todo] }

    assert_equal 1, todo.call(true), "a tear-free screen has a paint left after the first"
    assert_equal 0, todo.call(false), "a plain screen is done after one"
  end

  # A frame where nothing changed does no drawing at all. Asserted through the
  # picture rather than the tree: the field the routine paints over is left alone,
  # so something drawn on top of it after the last change survives.
  def test_a_frame_with_no_change_does_not_repaint
    prog = VBlank.game("NOREPAINT", consoles: [game_console]) do
      screen :bitmap
      clear_screen :black
      n = 0
      bar = redraw_on_change(:bar) { fill_rect 0, 0, 240, 40, :red }
      game_loop do
        n += 1
        bar.changed if n == 1
        bar.draw
        draw_rect_at 100, 10, 20, 20, :green if n == 3
      end
    end.program(console: game_console)

    i = game_player.run(prog, frames: 8)
    assert_equal Color.resolve(:green), i.screen.pixel(105, 15),
                 "the green mark drawn after the last change should still be there"
    assert_equal Color.resolve(:red), i.screen.pixel(10, 15), "...over the bar it was drawn on"
  end

  # ---- the friendly errors ----

  def test_declaring_the_same_picture_twice_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      VBlank.game("ERRORS", consoles: [game_console]) do
        screen :bitmap
        redraw_on_change(:bar) { fill_rect 0, 0, 10, 10, :red }
        redraw_on_change(:bar) { fill_rect 0, 0, 10, 10, :blue }
      end.program(console: game_console)
    end
    assert_match(/declared twice/, error.message)
  end

  def test_a_picture_with_no_block_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      VBlank.game("ERRORS", consoles: [game_console]) do
        screen :bitmap
        redraw_on_change(:bar)
      end.program(console: game_console)
    end
    assert_match(/needs a block/, error.message)
  end

  def test_a_picture_with_no_name_is_a_friendly_error
    error = assert_raises(ArgumentError) do
      VBlank.game("ERRORS", consoles: [game_console]) do
        screen :bitmap
        redraw_on_change("bar") { fill_rect 0, 0, 10, 10, :red }
      end.program(console: game_console)
    end
    assert_match(/needs a name/, error.message)
  end

  def test_a_name_that_is_a_number_the_game_works_out_is_told_as_one
    error = assert_raises(ArgumentError) do
      VBlank.game("ERRORS", consoles: [game_console]) do
        screen :bitmap
        n = 0
        game_loop do
          n += 1
          redraw_on_change(n) { fill_rect 0, 0, 10, 10, :red }
        end
      end.program(console: game_console)
    end
    assert_match(/needs a name.*You gave the variable `n`, which the game works out as it runs\./, error.message)
  end

  # The verb's old name is gone, and a game that still calls it is told the new one.
  def test_a_game_that_calls_the_old_name_is_told_the_new_one
    error = assert_raises(ArgumentError) do
      VBlank.game("ERRORS", consoles: [game_console]) do
        screen :bitmap
        keep_showing(:bar) { fill_rect 0, 0, 10, 10, :red }
      end.program(console: game_console)
    end
    assert_match(/redraw_on_change/, error.message)
  end

  # Declared and told when it changes, but never drawn — the half-written shape,
  # where the picture simply never appears.
  def test_a_picture_that_is_never_drawn_is_a_friendly_warning
    prog = VBlank.game("NEVER", consoles: [game_console]) do
      screen :bitmap
      clear_screen :black
      bar = redraw_on_change(:bar) { fill_rect 0, 0, 240, 40, :red }
      game_loop { bar.changed }
    end.program(console: game_console)

    findings = VBlank::Effects::Packs::RedrawOnChange::NeverDrawn.new.detect(prog)
    assert_equal 1, findings.length
    assert_match(/never draws that picture/, findings.first.message)
    assert_equal :warning, findings.first.severity
  end

  def test_a_picture_that_is_drawn_raises_no_warning
    prog = counter_program(tear_free: true)
    assert_empty VBlank::Effects::Packs::RedrawOnChange::NeverDrawn.new.detect(prog)
  end
end
