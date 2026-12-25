# frozen_string_literal: true

require "test_helper"
require "stringio"

# A background declared in a routine goes up when a line runs it. A game with scenes must not
# show it before that, though a scene with no background of its own puts back what the game put
# up.
class TestGBCBackgroundBeforeItsLine < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  Listing = VBlank::Diagnostics::MemoryListing

  VBlank::Testing::InRactors.share_constants(self)

  def test_nothing_shows_before_the_line_runs_from_the_game_loop
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :loop, at: 6) }
    pass
  end

  def test_nothing_shows_before_the_line_runs_from_a_scene
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :room, at: 6) }
    pass
  end

  def test_nothing_shows_where_the_line_has_not_run_at_all
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :loop, at: 1000) }
    pass
  end

  # A change made before the line runs shows nothing, and shows when the line runs.
  def test_cells_changed_before_the_line_runs_show_nothing_and_are_kept
    [20, 40].each { |columns| play(columns: columns, painted: false, from: :loop, at: 14, change: 3) }
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :loop, at: 6, change: 3) }
    pass
  end

  # A tile picked as the game runs is changed by a way of its own.
  def test_a_picked_tile_changed_before_the_line_runs_shows_nothing_and_is_kept
    [20, 40].each { |columns| play(columns: columns, painted: false, from: :loop, at: 14, change: 3, picked: true) }
    pass
  end

  def test_a_line_that_never_runs_shows_nothing_of_the_changes
    [20, 40].each { |columns| play(columns: columns, painted: false, from: :loop, at: 1000, change: 3) }
    pass
  end

  # A map named after a change replaces it, and a change after a map is named is made to that map.
  def test_maps_named_and_cells_changed_before_the_line_runs
    [20, 40].product([2, 5]).each { |columns, shown| play(columns: columns, painted: false, from: :loop, at: 14, change: 3, shown: shown) }
    pass
  end

  # Once the line has run, a change shows as the interpreter shows it.
  def test_cells_changed_after_the_line_runs_match
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :loop, at: 2, change: 5) }
    pass
  end

  # A background has its maps before its line runs, so naming one shows nothing until then.
  def test_a_map_named_before_the_line_runs_shows_nothing
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :loop, at: 6, shown: 3) }
    pass
  end

  # The same for a loop that writes many cells, which the Color writes its own way.
  def test_cells_changed_in_a_loop_before_the_line_runs_are_kept
    play(columns: 20, painted: false, from: :loop, at: 14, loop_change: 3)
    play(columns: 20, painted: true, from: :loop, at: 6, loop_change: 3)
    pass
  end

  # A painting game powers on painted, so the Color changes screen at the first `screen :tiled`
  # line, and the interpreter does not: what a routine put up above that line stays up. A cell
  # changed above that line is dropped, as the interpreter drops it.
  def test_a_background_put_up_above_the_first_screen_line_stays_up
    [20, 40].product([false, true]).each { |columns, change| check(early_game(columns: columns, change: change)) }
    pass
  end

  # The same order in a game that builds: the routine's line is above the game's first screen
  # line, and a tiled room takes turns with a painted menu.
  def test_a_game_with_a_menu_and_a_line_above_its_first_screen_line_keeps_the_background
    [20, 40].each do |columns|
      built = early_scenes_game(columns: columns)
      assert built.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
      check(built)
    end
  end

  # A background of two maps, the second named before the line runs under a painted menu: the menu
  # paints the map that was named.
  def test_a_map_named_before_the_line_runs_is_the_one_painted_on_a_painted_menu
    check(painted_maps_game)
    pass
  end

  # Only the scenes name a screen, so the first scene to arrive names the game's first one.
  def test_nothing_shows_before_the_line_where_only_the_scenes_name_a_screen
    [4, 40].product([true, false]).each { |columns, painted| check(scenes_only_game(columns: columns, painted: painted)) }
    pass
  end

  # The next three are here and not in test/all/: each switches on a step of this lowering alone,
  # and another console's build does not match the interpreter on their games yet.

  # The change back to tiles puts the background up again, under a sprite the painted screen hid.
  def test_a_sprite_shows_as_soon_as_a_change_of_screen_puts_its_background_back
    check(put_back_game)
    pass
  end

  # A game that starts on tiles, paints a screen, and puts up a background when it is back on tiles.
  def test_a_sprite_shows_as_soon_as_a_line_puts_up_a_background_on_tiles_again
    check(line_on_tiles_again_game)
    pass
  end

  # The screen changes in a scene that a call above the line runs, not on a line of the program's
  # own, so the line must still paint.
  def test_a_background_after_a_call_that_paints_again_is_painted
    check(painted_by_call_game)
    pass
  end

  # Cells changed before a line runs are kept in work memory until it does. A line the setting up
  # runs ahead of every change needs no such place.
  def test_a_line_the_setting_up_runs_before_any_change_keeps_no_cells
    [[20, 18], [32, 32], [40, 18]].each do |columns, rows|
      built = setup_game(columns: columns, rows: rows)

      assert_equal 0, bytes_kept_before_line(built), "a #{columns}x#{rows} map"
      check(built)
    end
  end

  # The same where the game's own numbers leave no room for the cells of a 32x32 map.
  def test_a_full_game_with_a_line_the_setting_up_runs_builds
    built = setup_game(columns: 32, rows: 32, numbers: true)

    assert_equal 0, bytes_kept_before_line(built)
    check(built)
  end

  def test_a_map_named_before_a_line_the_setting_up_runs_is_the_one_put_up
    [20, 40].each do |columns|
      built = setup_game(columns: columns, rows: 18, named: true)

      assert_equal 0, bytes_kept_before_line(built)
      check(built)
    end
  end

  def test_a_change_the_setting_up_makes_before_the_line_is_kept
    [20, 40].each do |columns|
      built = setup_game(columns: columns, rows: 18, early: true)

      assert_operator bytes_kept_before_line(built), :>, 0
      check(built)
    end
  end

  def test_a_line_the_setting_up_runs_under_a_test_keeps_the_cells
    [20, 40].product(%i[line routine]).each do |columns, under|
      built = setup_game(columns: columns, rows: 18, under: under)

      assert_operator bytes_kept_before_line(built), :>, 0, "#{under} under a test"
      check(built)
    end
  end

  # A timer's ticks run between any two lines, so nothing says the line comes first.
  def test_cells_a_timer_changes_are_kept
    assert_operator bytes_kept_before_line(setup_game(columns: 20, rows: 18, timer: true)), :>, 0
  end

  private def bytes_kept_before_line(built)
    rom = built.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    Listing.of(rom).region("work memory").entries.select { |entry| entry.key.to_s.match?(/before (its )?line/) }.sum(&:bytes)
  end

  # A background in a routine the setting up calls, and a cell of it changed in the game loop.
  # +early+ changes a cell in the setting up, above the call. +under+ puts a test that fails over
  # the call, at the call itself (:line) or in a routine that makes it (:routine), and the game
  # loop then runs the line at pass 6. +named+ names the second map above the call. +timer+
  # changes a cell from a timer too. +numbers+ fills much of work memory with the game's own.
  private def setup_game(columns:, rows:, early: false, under: nil, named: false, timer: false, numbers: false)
    VBlank.game("SETUPBG", consoles: %i[gbc]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      field = nil
      maps = { x: ["a" * columns] * rows, y: ["ab" * (columns / 2)] * rows }
      func(:raise_field) { field = background :field, tiles: :t, map: maps }
      func(:change_cell) { field.set_tile 2, 2, "b" }
      func(:name_map) { field.show_map :y }
      ready = 0
      func(:raise_where_ready) { call :raise_field if ready == 1 }
      call :change_cell if early
      call :name_map if named
      case under
      when nil then call :raise_field
      when :line then call :raise_field if ready == 1
      else call :raise_where_ready
      end
      timer(:beat, per_second: 4).on_tick { call :change_cell } if timer
      state = 0
      tick = 0
      scene(:room) { field.set_tile 4, 2, "b" if tick == 3 }
      if numbers
        first = Array.new(256, 0)
        second = Array.new(500, 0)
        third = Array.new(300, 0)
      end
      game_loop do
        tick += 1
        call({ 0 => :room }, number: state)
        call :raise_field if under && tick == 6
        if numbers
          first[tick] += 100_000
          second[tick] += 100_000
          third[tick] += 100_000
        end
      end
    end
  end

  private def play(**settings) = check(game(**settings))

  private def put_back_game
    VBlank.game("PUTBACK", consoles: %i[gbc]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "b" => :b
      screen :tiled
      background :field, tiles: :t, map: ["bb"] * 2
      sprite :a, at: [80, 40]
      wait_vblank
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      screen :tiled
      wait_vblank
      game_loop {}
    end
  end

  private def line_on_tiles_again_game
    VBlank.game("LINEAGAIN", consoles: %i[gbc]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "b" => :b
      screen :tiled
      sprite :a, at: [80, 40]
      wait_vblank
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["bb"] * 2
      wait_vblank
      game_loop {}
    end
  end

  private def painted_by_call_game
    VBlank.game("CALLAGAIN", consoles: %i[gbc]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      scene(:swap) { screen :bitmap }
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      screen :tiled
      wait_vblank
      mode = var(:mode, :swap)
      call mode
      background :field, tiles: :t, map: ["a a ", " a a"]
      game_loop {}
    end
  end

  private def check(built) = GBC::CheckedRun.new.run(built.program(console: :gbc), frames: 32)

  private def early_game(columns:, change:)
    VBlank.game("EARLYBG", consoles: %i[gbc]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      field = nil
      func(:raise_field) { field = background :field, tiles: :t, map: ["a" * columns] * 18 }
      func(:change_cell) { field.set_tile 2, 2, "b" }
      func(:paint) do
        screen :bitmap
        fill_rect 0, 0, 160, 144, :green
      end
      call :raise_field
      call :change_cell if change
      screen :tiled
      tick = 0
      game_loop do
        tick += 1
        call :paint if tick == 100
      end
    end
  end

  private def early_scenes_game(columns:)
    VBlank.game("EARLYSC", consoles: %i[gbc]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["a" * columns] * 18 }
      call :raise_field
      screen :tiled
      state = 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen :bitmap
        fill_rect 0, 0, 160, 144, :green
      end
      game_loop do
        tick += 1
        state = 1 if tick == 10
        state = 0 if tick == 20
        call({ 0 => :room, 1 => :menu }, number: state)
      end
    end
  end

  # A painted menu first, then a room of tiles from pass 12. The second map is named at pass 3 and
  # the line runs at pass 6.
  private def painted_maps_game
    VBlank.game("MAPSMENU", consoles: %i[gbc]) do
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
    end
  end

  # A room of tiles, then a menu from pass 20, and the line in the game loop at pass 6.
  private def scenes_only_game(columns:, painted:)
    VBlank.game("SCENEBG", consoles: %i[gbc]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["a" * columns] * 3 }
      state = 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen(painted ? :bitmap : :tiled)
        fill_rect 0, 0, 160, 144, :green if painted
      end
      game_loop do
        tick += 1
        state = 1 if tick == 20
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if tick == 6
      end
    end
  end

  # A room of tiles, then another scene from pass 10 to pass 16: a painted menu, or with
  # +painted+ false a tiled scene with no background. The line that runs the routine is in +from+
  # (the game loop or the room), at pass +at+.
  private def game(columns:, painted:, from:, at:, change: nil, shown: nil, loop_change: nil, picked: false)
    VBlank.game("LATEBG", consoles: %i[gbc]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b
      field = nil
      maps = { plain: ["a" * columns] * 18, dotted: ["ab" * (columns / 2)] * 18 }
      func(:raise_field) { field = background :field, tiles: :t, map: maps }
      state = 0
      tick = 0
      scene(:room) do
        screen :tiled
        call :raise_field if from == :room && tick == at
        field.set_tile 2, 2, picked ? (tick % 2) : "b" if change && tick == change
        field.show_map :dotted if shown && tick == shown
        360.times { |i| field.set_tile i % 20, i / 20, "b" } if loop_change && tick == loop_change
      end
      scene(:other) do
        screen(painted ? :bitmap : :tiled)
        fill_rect 0, 0, 160, 144, :green if painted
      end
      game_loop do
        tick += 1
        state = 1 if tick == 10
        state = 0 if tick == 16
        call({ 0 => :room, 1 => :other }, number: state)
        call :raise_field if from == :loop && tick == at
      end
    end
  end
end
