# frozen_string_literal: true

require "test_helper"
require "differential"
require "status_bar_games"

# What a status bar does on the Advance, which the Color refuses (Checks::StatusBarCannotShare): a game
# with a painted screen too, and a sprite stacked behind the field.
class TestStatusBarOnTheAdvance < Minitest::Test
  include Differential
  include SpriteBehindFieldOverBarTests

  # A painted screen, then a tiled one with a bar moved to the top.
  def test_a_bar_beside_a_painted_screen
    prog = compiled_program("BARPAINT") do
      image(:red_art, "#" => :red) { SOLID_TILE }
      image(:green_art, "#" => :green) { SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      state = 0
      tick = 0
      scene(:paint) do
        screen :bitmap
        fill_rect 0, 40, 40, 8, :blue
      end
      scene(:play) do
        screen :tiled
        background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
        bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
        bar.move_to 0
      end
      game_loop do
        tick += 1
        state = 1 if tick == 6
        state = 0 if tick == 12
        case state
        when 0 then call :paint
        when 1 then call :play
        end
      end
    end

    assert_equal GREEN, picture(prog, 10).pixel(8, 4), "the bar, at the top"
    assert_backends_agree(prog, frames: 10, console_frames: 12, name: "BARPAINT")
  end

  # The two below hold a bar declared before its field is put up again on every pass by a routine,
  # and moved in the first pass. The Color's build shows the bar at its declared row on frame 1
  # where the interpreter shows it moved, so they are played by the Advance alone.

  # A bar moved in the pass its field first goes up shows at the row it was moved to on that frame:
  # nothing has put it up from its corner.
  def test_a_bar_moved_in_the_pass_its_field_first_goes_up_shows_moved
    prog = compiled_program("BARMOVED") do
      screen :tiled
      image(:red_art, "#" => :red) { SOLID_TILE }
      image(:green_art, "#" => :green) { SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      step = 0
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
      func(:put_up_field) do
        background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
        bar.move_to screen_height - 40
      end
      game_loop do
        call :put_up_field
        step += 1
      end
    end

    assert_equal GREEN, picture(prog, 2).pixel(8, screen_height - 30), "the bar's moved top"
    assert_backends_agree(prog, frames: [1, 2, 6], name: "BARMOVED")
  end

  # ...and one placed in an earlier pass stays there while its field goes up again on every pass.
  def test_a_bar_placed_in_an_earlier_pass_stays_placed_as_its_field_goes_up_again
    prog = compiled_program("BARPLACEDEARLIER") do
      StatusBarGames.draw_movable_bar_art(self)
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - BAR_HEIGHT
      step = 0
      func(:put_up_field) { background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 } }
      game_loop do
        call :put_up_field
        bar.move_to screen_height - 40 if step == 0
        step += 1
      end
    end

    assert_equal GREEN, picture(prog, 4).pixel(8, screen_height - 30), "the bar's placed top"
    assert_backends_agree(prog, frames: [1, 2, 4, 8], name: "BARPLACEDEARLIER")
  end
end
