# frozen_string_literal: true

# A painted title, then tiles. A routine the game loop calls fills a box, through another routine,
# and draws a dot with +blit+, and a routine the setting up calls after `screen :tiled` fills
# another box. With `paints: false` the same game draws none of the three.
module PaintingAfterATitleGame
  private def painting_routine_game(paints: true)
    console = game_console
    VBlank.game("PAINTROUTINE", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["a" * 4] * 2
      func(:box) { fill_rect 40, 40, 16, 16, :blue if paints }
      func(:paint) do
        call :box
        blit :a, 60, 60 if paints
      end
      func(:once) { fill_rect 80, 80, 8, 8, :green if paints }
      call :once
      game_loop { call :paint }
    end
  end
end

# The picture of that game on a console that paints over tiles. Each run's player holds its build to
# the interpreter on every pass. A Game Boy Advance and a Game Boy Color paint nothing there.
module PaintingAfterATitleTests
  include PaintingAfterATitleGame

  def test_routines_paint_over_the_tiles_after_a_painted_title
    screen = game_player.run(painting_routine_game.program(console: game_console), frames: 10).screen

    { [44, 44] => :blue, [62, 62] => :red, [82, 82] => :green }.each do |(x, y), name|
      assert_equal VBlank::Graphics::Color.resolve(name), screen.pixel(x, y), "#{name} at #{x}, #{y}"
    end
  end
end
