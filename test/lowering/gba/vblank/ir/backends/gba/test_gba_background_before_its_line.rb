# frozen_string_literal: true

require "test_helper"
require "differential"

# What the cartridge puts up on a change from a painted screen back to tiles, held to the
# interpreter over the whole screen: a background whose line has not run stays down, and its layer
# shows nothing of what the painted screen left in video memory.
class TestGBABackgroundBeforeItsLine < Minitest::Test
  include Differential

  VBlank::Testing::InRactors.share_constants(self)

  NEVER = 1000

  def test_a_painted_menu_does_not_put_up_a_background_before_its_line
    assert_screens_agree(field_game(line_at: NEVER), at: [6, 11, 17, 23, 30])
    assert_screens_agree(field_game(line_at: 26), at: [23, 30])
  end

  def test_a_big_map_whose_line_has_not_run_shows_nothing_after_a_painted_menu
    assert_screens_agree(field_game(line_at: NEVER, columns: 80, rows: 40), at: [6, 17, 24])
  end

  def test_a_background_beside_one_whose_line_has_not_run_shows_alone_after_a_painted_menu
    assert_screens_agree(field_game(line_at: NEVER, ground: true), at: [6, 17, 24])
  end

  def test_a_map_named_before_the_line_runs_is_the_one_painted_on_a_painted_menu
    assert_screens_agree(maps_game, at: [8, 10, 17, 24])
  end

  def test_a_status_bar_whose_line_has_not_run_stays_down_after_a_painted_menu
    assert_screens_agree(bar_game(line_at: NEVER), at: [5, 12, 20])
    assert_screens_agree(bar_game(line_at: 14), at: [12, 20])
  end

  # The build warns that nothing of this line shows over the painted menu. It shows once the
  # room is up again, as the warning says.
  def test_a_line_the_game_loop_runs_over_a_painted_menu_shows_once_tiles_are_up_again
    assert_screens_agree(field_game(line_at: 10), at: [23, 30])
  end

  def test_a_background_put_up_over_a_painted_menu_brings_the_status_bar
    assert_screens_agree(painted_line_bar_game, at: [5, 12, 20])
  end

  def test_a_status_bar_does_not_stop_a_background_put_up_over_a_painted_menu
    %i[never tiled over].each { |bar| assert_screens_agree(painted_bar_game(bar).program(console: :gba), at: [12, 14]) }
  end

  # A painted menu from pass 6 (from the start unless +bar+ is :tiled) whose scene puts the field
  # up over it at pass 8. The status bar's line never runs (:never), or runs at pass 2, on the
  # tiles (:tiled) or over the menu (:over).
  private def painted_bar_game(bar)
    VBlank.game("GBAPAINTBAR", consoles: %i[gba]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 25 }
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 20], top: screen_height - 16 }
      state = bar == :tiled ? 0 : 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen :bitmap
        call :raise_field if tick == 8
      end
      game_loop do
        tick += 1
        state = 1 if tick == 6
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_bar if tick == 2 && bar != :never
        call :raise_bar if tick == 1000
      end
    end
  end

  # The game's own screen is painted, and the line in the game loop runs with a room of tiles up.
  def test_a_line_the_game_loop_runs_over_a_tiled_room_shows_in_a_game_whose_own_screen_is_painted
    [false, true].each do |tear_free|
      assert_screens_agree(painted_own_game(lines_at: [10], tear_free: tear_free), at: [14, 20])
    end
  end

  def test_the_same_line_runs_on_the_painted_menu_and_then_over_the_tiled_room
    assert_screens_agree(painted_own_game(lines_at: [4, 10]), at: [6, 14, 20])
  end

  def test_the_same_line_over_a_tiled_room_beside_the_rooms_status_bar
    assert_screens_agree(painted_own_game(lines_at: [10], bar: true), at: [14, 20])
  end

  # A game whose own screen is painted: a menu until pass 7, then a room of tiles. The game loop
  # calls the routine that declares the field at each pass of +lines_at+. With +bar+, the room
  # declares a status bar.
  private def painted_own_game(lines_at:, tear_free: false, bar: false)
    VBlank.game("GBAOWNPAINT", consoles: [:gba]) do
      screen :bitmap, tear_free: tear_free
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 8 }
      state = 0
      tick = 0
      scene(:menu) { screen :bitmap, tear_free: tear_free }
      scene(:room) do
        screen :tiled
        status_bar :hud, tiles: :t, map: ["b" * 20], top: screen_height - 16 if bar
      end
      game_loop do
        tick += 1
        state = 1 if tick == 8
        call({ 0 => :menu, 1 => :room }, number: state)
        call :raise_field if lines_at.include?(tick)
      end
    end.program(console: :gba)
  end

  # A painted menu until pass 8, then a room of tiles. The routine that declares the field runs
  # at pass 4, over the menu, and the one that declares the status bar never does. The menu
  # paints the whole screen after that line in each pass.
  private def painted_line_bar_game
    VBlank.game("GBABARFIELD", consoles: [:gba]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 8 }
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 20], top: screen_height - 16 }
      state = 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen :bitmap
        fill_rect 0, 0, 240, 160, :green
      end
      game_loop do
        tick += 1
        state = 0 if tick == 8
        call :raise_field if tick == 4
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_bar if tick == 1000
      end
    end.program(console: :gba)
  end

  # A change to a background whose line has not run goes to a layer that is not on the screen.
  def test_a_change_to_a_background_whose_line_has_not_run_shows_nothing_after_a_painted_menu
    %i[show_map set_tile scroll].each do |change|
      assert_screens_agree(changed_game(change), at: [8, 14, 20])
    end
  end

  def test_a_background_in_a_game_whose_own_screen_is_painted_stays_down_until_its_line
    assert_screens_agree(changed_game(:none, columns: 80, rows: 40, own: :bitmap), at: [8, 14])
  end

  # The second set of tiles counts from a later place in video memory than the first, so the tile
  # that is blank for one is a picture for the other.
  def test_a_background_whose_line_has_not_run_covers_nothing_of_one_with_other_tiles
    # Sending six hundred tiles takes the console two frames before its first pass.
    [4, 22].each { |frame| assert_backends_agree(two_tile_sets_game, frames: frame, console_frames: frame + 2, name: "TWOSETS#{frame}") }
  end

  def test_a_background_hidden_before_its_line_stays_hidden_and_shows_when_shown
    assert_screens_agree(hiding_game(show_at: nil), at: [8, 14, 24])
    assert_screens_agree(hiding_game(show_at: 18), at: [14, 24])
  end

  def test_a_background_shown_before_its_line_stays_down_until_the_line
    assert_screens_agree(hiding_game(hide_at: nil, show_at: 3, line_at: 14), at: [8, 11, 20])
    assert_screens_agree(hiding_game(hide_at: 2, show_at: 3, line_at: 14), at: [8, 11, 20])
  end

  # A painted screen until pass 6, then a room of tiles. +change+ is made to the field at pass 12,
  # and nothing calls the routine that declares it. +own+ is the screen the game's own lines name.
  private def changed_game(change, columns: 4, rows: 3, own: :tiled)
    VBlank.game("GBALATECHANGE", consoles: [:gba]) do
      screen own
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      field = nil
      func(:raise_field) do
        field = background :field, tiles: :t, map: { x: ["a" * columns] * rows, y: ["b" * columns] * rows }
      end
      unless change == :none
        func(:change) do
          case change
          when :show_map then field.show_map(:y)
          when :set_tile then field.set_tile(0, 0, "b")
          when :scroll then field.scroll_by(1, 0)
          end
        end
      end
      tick = 0
      state = 1
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 0 if tick == 6
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if tick == 999
        call :change if tick == 12 && change != :none
      end
    end.program(console: :gba)
  end

  # A room with a ground of tiles the game block declares, a painted menu from pass 8 to pass 16,
  # and a field with a set of tiles of its own that nothing declares. The ground's set is large
  # enough that the field's counts from a later place.
  private def two_tile_sets_game
    VBlank.game("GBATWOSETS", consoles: [:gba]) do
      screen :tiled
      600.times do |i|
        image(:"p#{i}", "#" => :yellow, "." => :blue) do
          Array.new(8) { |row| Array.new(8) { |x| ((i >> ((row + x) % 10)) & 1).zero? ? "." : "#" }.join }.join("\n")
        end
      end
      image(:q, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :one, (0...600).to_h { |i| [i, :"p#{i}"] }
      tiles :two, 0 => :q
      background :ground, tiles: :one, map: Array.new(20) { |r| Array.new(30) { |c| r < 14 ? nil : (r * 30) + c - 420 } }
      func(:raise_field) { background :field, tiles: :two, map: [[0] * 30] * 20 }
      tick = 0
      state = 0
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 1 if tick == 8
        state = 0 if tick == 16
        call :raise_field if tick == 999
        call({ 0 => :room, 1 => :menu }, number: state)
      end
    end.program(console: :gba)
  end

  # A painted menu until pass 6, then a room of tiles. The routine that declares the field runs at
  # pass +line_at+, and the game hides it at pass +hide_at+ and shows it at pass +show_at+.
  private def hiding_game(hide_at: 2, show_at: nil, line_at: 10)
    VBlank.game("GBALATEHIDE", consoles: [:gba]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      field = nil
      func(:raise_field) { field = background :field, tiles: :t, map: ["aaaa"] * 6 }
      func(:put_away) { field.hide }
      func(:bring_back) { field.show }
      tick = 0
      state = 1
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 0 if tick == 6
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if tick == line_at
        call :put_away if tick == hide_at
        call :bring_back if tick == show_at
      end
    end.program(console: :gba)
  end

  # A game that shows two kinds of screen starts each a different number of frames in, so each
  # frame looked at is given to both as it is, away from the frames where the picture changes.
  private def assert_screens_agree(program, at:)
    at.each { |frame| assert_backends_agree(program, frames: frame, console_frames: frame, name: "LATEBG#{frame}") }
  end

  # A room of tiles, and from pass 8 to pass 20 a painted menu. The game loop calls the routine
  # that declares the field at pass +line_at+, before the menu paints. With +ground+, the game
  # block declares a background too.
  private def field_game(line_at:, columns: 20, rows: 8, ground: false)
    VBlank.game("GBALATEBG", consoles: [:gba]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      background :ground, tiles: :t, map: ([" " * 20] * 12) + (["b" * 20] * 6) if ground
      func(:raise_field) { background :field, tiles: :t, map: ["a" * columns] * rows }
      state = 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen :bitmap
        fill_rect 0, 0, 240, 160, :green
      end
      game_loop do
        tick += 1
        state = 1 if tick == 8
        state = 0 if tick == 20
        call :raise_field if tick == line_at
        call({ 0 => :room, 1 => :menu }, number: state)
      end
    end.program(console: :gba)
  end

  # A painted menu first, in a game whose own lines name no screen, then a room of tiles from pass
  # 12. The second map is named at pass 3 and the line runs at pass 6.
  private def maps_game
    VBlank.game("GBALATEMAPS", consoles: [:gba]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      field = nil
      func(:raise_field) { field = background :field, tiles: :t, map: { x: ["abab"] * 3, y: ["baba"] * 3 } }
      func(:swap) { field.show_map :y }
      state = 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 0 if tick == 12
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if tick == 6
        call :swap if tick == 3
      end
    end.program(console: :gba)
  end

  # A painted menu until pass 8, then a room of tiles. A routine declares the status bar, and the
  # game loop calls it at pass +line_at+.
  private def bar_game(line_at:)
    VBlank.game("GBALATEBAR", consoles: [:gba]) do
      screen :tiled
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "b" => :b
      func(:raise_bar) { status_bar :hud, tiles: :t, map: ["b" * 20], top: screen_height - 16 }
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
    end.program(console: :gba)
  end
end
