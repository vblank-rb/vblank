# frozen_string_literal: true

require "test_helper"

# A drawing verb written above `game_loop` records a statement that runs as the game starts. Where
# an earlier played statement of setup (a `repeat`) has already changed a number the verb is given,
# the statement reads the game's number as it stands there, as the old front end did. A number
# that nothing played has changed reads as setup left it.
class TestVerbArgumentAfterPlayedChange < Minitest::Test
  private def screen_after_start(&game)
    program = VBlank.game("AFTERREPEAT", consoles: %i[gba], plain_ruby: :compiled, &game).program(console: :gba)
    Reference.new.run(program, frames: 3).screen
  end

  private def row(screen, y, width) = Array.new(width) { |x| screen.pixel(x, y) }

  def test_a_rect_width_changed_by_a_repeat_above_it_is_the_changed_width
    played = screen_after_start do
      screen :bitmap
      total = 0
      repeat(8) { total += 1 }
      draw_rect_at 0, 10, total, 4, :green
      game_loop { halt }
    end
    written = screen_after_start do
      screen :bitmap
      draw_rect_at 0, 10, 8, 4, :green
      game_loop { halt }
    end

    assert_equal row(written, 11, 12), row(played, 11, 12)
    refute_equal row(written, 11, 12).first, row(written, 11, 12).last, "the rect leaves a gap to see"
  end

  def test_a_pixel_placed_by_a_number_a_repeat_above_it_changed_is_placed_there
    played = screen_after_start do
      screen :bitmap
      across = 0
      repeat(8) { across += 1 }
      pixel across, 5, :green
      game_loop { halt }
    end
    written = screen_after_start do
      screen :bitmap
      pixel 8, 5, :green
      game_loop { halt }
    end

    assert_equal row(written, 5, 12), row(played, 5, 12)
  end

  def test_a_number_only_the_loop_changes_is_read_as_setup_left_it
    changed_later = VBlank.game("LATE", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      width = 5
      draw_rect_at 0, 10, width, 4, :green
      game_loop { width += 1 }
    end
    written = VBlank.game("LATE", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      width = 5
      draw_rect_at 0, 10, 5, 4, :green
      game_loop { width += 1 }
    end

    assert_equal GBA.new.lower(written.program(console: :gba)).bytesize,
                 GBA.new.lower(changed_later.program(console: :gba)).bytesize
  end
end
