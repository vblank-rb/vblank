# frozen_string_literal: true

require "test_helper"

# A Color leaves a painted screen as it is when a `background` line runs over it, so the build
# refuses or warns about such a line in a game with both kinds of screen.
class TestGBCBackgroundOverPainted < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  VBlank::Testing::InRactors.share_constants(self)

  # The menu puts the map up and leaves for the room in the same pass, which plays right.
  def test_a_line_that_puts_the_map_up_as_the_menu_leaves_warns_and_plays_right
    said = StringIO.new
    game = menu_game(put_up_in: :menu, at: 14, leaving: true, first_screen: 1)
    game.build_rom(out: said, err: said)

    assert_includes said.string, "shows nothing of the background"
    [15, 16, 30].each do |passes| # from the first tiled pass on
      color = GBC::HeadlessRun.new.run(game.program(console: :gbc), frames: passes)
      interpreted = VBlank::IR::Backends::Reference.new.run(game.program(console: :gbc), frames: passes)
      assert_equal pixels(interpreted.screen), pixels(color.screen), "pass #{passes}"
    end
  end

  # The line is in the game loop under a test that is only true on the tiled screen. The build
  # cannot tell that, so it warns, and the game plays right.
  def test_a_line_that_can_run_on_both_screens_warns_and_plays_right
    said = StringIO.new
    game = menu_game(put_up_in: :loop, at: 6)
    game.build_rom(out: said, err: said)

    assert_includes said.string, "shows nothing of the background"
    GBC::CheckedRun.new.run(game.program(console: :gbc), frames: 30)
  end

  def test_a_line_in_a_tiled_scene_is_not_spoken_of
    said = StringIO.new
    menu_game(put_up_in: :room, at: 6).build_rom(out: said, err: said)

    refute_includes said.string, "painted screen"
  end

  private def pixels(screen) = Array.new(144) { |y| Array.new(160) { |x| screen.pixel(x, y) } }

  # A tiled room (+first_screen+ 0) or a painted menu (1) to start with, then a painted menu from
  # pass 8 to pass 20, or to pass +at+ where +leaving+. +put_up_in+ calls the routine that puts
  # the map up: :room, :menu, or the game :loop.
  private def menu_game(put_up_in:, at:, leaving: false, first_screen: 0)
    VBlank.game("HIDBG", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 18 }
      call :raise_field unless put_up_in == :menu
      state = first_screen
      tick = 0
      scene(:room) do
        screen :tiled
        call :raise_field if put_up_in == :room && tick == at
      end
      scene(:menu) do
        screen :bitmap
        fill_rect 0, 0, 160, 144, :green
        call :raise_field if put_up_in == :menu && tick == at
        state = 0 if leaving && tick == at
      end
      game_loop do
        tick += 1
        state = 1 if tick == 8
        state = 0 if tick == 20
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if put_up_in == :loop && tick == at
      end
    end
  end
end
