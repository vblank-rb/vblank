# frozen_string_literal: true

require "test_helper"

# What a change from a painted screen back to tiles puts up on DOS, held to the interpreter: a
# status bar whose line has not run stays down, until a background goes up and brings it.
class TestDOSBackgroundBeforeItsLine < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  def test_a_status_bar_alone_is_not_put_up_after_a_painted_menu_before_its_line
    [14, 1000].each { |line_at| checked(bar_game(field: false, line_at: line_at)) }
    pass
  end

  def test_a_status_bar_a_background_brought_up_stays_up_after_a_painted_menu
    checked(bar_game(field: true, line_at: 1000))
    pass
  end

  def test_a_status_bar_a_scenes_background_brought_up_stays_up_after_a_painted_menu
    checked(scene_bar_game)
    pass
  end

  def test_a_background_put_up_over_a_painted_menu_brings_the_status_bar
    checked(painted_line_bar_game)
    pass
  end

  # The interpreter shows a sprite declared after the change on the title too, in a game with a
  # sprite over its picture.
  def test_a_sprite_declared_after_a_title_with_a_sprite_over_its_picture_shows_as_it_does_there
    checked(over_picture_game)
    pass
  end

  # Counted on the build's own picture: the interpreter keeps the sprite's first place painted
  # here, which a console's sprites never do.
  def test_a_sprite_shown_again_after_the_change_leaves_nothing_behind_as_it_moves
    run = DOS::HeadlessRun.new.run(moving_after_game.program(console: :dos), frames: 6)

    assert_equal 64, run.screen.shown.count(VBlank::Graphics::Color.resolve(:red))
  end

  private def checked(game) = DOS::CheckedRun.new.run(game.program(console: :dos), frames: 24)

  private def over_picture_game
    VBlank.game("DOSOVERPIC", consoles: %i[dos]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      fill_rect 0, 0, screen_width, screen_height, :green
      sprite :a, at: [60, 100], over_picture: true
      3.times { wait_vblank }
      screen :tiled
      background :field, tiles: :t, map: ["a" * 16] * 8
      sprite :b, at: [20, 100]
      draw_text "HI", 100, 120, :white
      game_loop {}
    end
  end

  private def moving_after_game
    VBlank.game("DOSMOVEAFTER", consoles: %i[dos]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "b" => :b
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["b" * 4] * 2
      s = sprite :a, at: [80, 40]
      game_loop { s.y += 16 }
    end
  end

  # A painted menu until pass 8, then a room of tiles. A routine declares the status bar, and the
  # game loop calls it at pass +line_at+. With +field+, the game block declares a background too.
  private def bar_game(field:, line_at:)
    VBlank.game("DOSBARLINE", consoles: %i[dos]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      background :field, tiles: :t, map: ["aaaa"] * 3 if field
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 32], top: screen_height - 16 }
      state = 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 0 if tick == 8
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_bar if tick == line_at
      end
    end
  end

  # The first scene's own background brings the bar up, the menu takes the display from pass 8, and
  # the room from pass 16 has no background of its own.
  private def scene_bar_game
    VBlank.game("DOSBARSCENE", consoles: %i[dos]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 32], top: screen_height - 16 }
      state = 0
      tick = 0
      scene(:first) do
        screen :tiled
        background :sky, tiles: :t, map: ["aaaa"] * 3
      end
      scene(:menu) { screen :bitmap }
      scene(:room) { screen :tiled }
      game_loop do
        tick += 1
        state = 1 if tick == 8
        state = 2 if tick == 16
        call({ 0 => :first, 1 => :menu, 2 => :room }, number: state)
        call :raise_bar if tick == 1000
      end
    end
  end

  # A painted menu until pass 8, then a room of tiles. The routine that declares the field runs
  # at pass 4, over the menu, and the one that declares the status bar never does.
  private def painted_line_bar_game
    VBlank.game("DOSBARFIELD", consoles: %i[dos]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 8 }
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 32], top: screen_height - 16 }
      state = 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 0 if tick == 8
        call :raise_field if tick == 4
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_bar if tick == 1000
      end
    end
  end
end
