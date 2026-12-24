# frozen_string_literal: true

require "test_helper"

# A background declared in a routine goes up when a line runs it. A game with scenes must not
# show it before that, though a scene with no background of its own puts back what the game put
# up.
class TestGBCBackgroundBeforeItsLine < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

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

  # A changed cell is held only in the console's grid, so a change made before the line runs puts
  # the background up. The change must show when the line runs.
  def test_cells_changed_before_the_line_runs_are_kept
    [20, 40].product([true, false]).each do |columns, painted|
      program = game(columns: columns, painted: painted, from: :loop, at: 6, change: 3).program(console: :gbc)
      color = GBC::HeadlessRun.new.run(program, frames: 24)
      reference = VBlank::IR::Backends::Reference.new.run(program, frames: 24)

      assert_equal reference.screen.pixel(17, 17), color.screen.pixel(17, 17), "#{columns} columns, painted #{painted}"
    end
  end

  # Once the line has run, a change shows as the interpreter shows it.
  def test_cells_changed_after_the_line_runs_match
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :loop, at: 2, change: 5) }
    pass
  end

  # A background has its maps before its line runs, so naming one shows nothing until then. A big
  # map whose cells the game changes is not held to this: it shows at the naming, as at a change.
  def test_a_map_named_before_the_line_runs_shows_nothing
    [20, 40].product([true, false]).each { |columns, painted| play(columns: columns, painted: painted, from: :loop, at: 6, shown: 3) }
    pass
  end

  # The same for a loop that writes many cells, which the Color writes its own way.
  def test_cells_changed_in_a_loop_before_the_line_runs_are_kept
    [true, false].each do |painted|
      program = game(columns: 20, painted: painted, from: :loop, at: 6, loop_change: 3).program(console: :gbc)
      color = GBC::HeadlessRun.new.run(program, frames: 24)
      reference = VBlank::IR::Backends::Reference.new.run(program, frames: 24)

      assert_equal reference.screen.pixel(17, 17), color.screen.pixel(17, 17), "painted #{painted}"
    end
  end

  # A painting game powers on painted, so the Color changes screen at the first `screen :tiled`
  # line, and the interpreter does not: what a routine put up above that line stays up. A cell
  # changed above that line is dropped, as the interpreter drops it.
  def test_a_background_put_up_above_the_first_screen_line_stays_up
    [20, 40].product([false, true]).each { |columns, change| check(early_game(columns: columns, change: change)) }
    pass
  end

  # Only the scenes name a screen, so the first scene to arrive names the game's first one.
  def test_nothing_shows_before_the_line_where_only_the_scenes_name_a_screen
    [4, 40].product([true, false]).each { |columns, painted| check(scenes_only_game(columns: columns, painted: painted)) }
    pass
  end

  private def play(**settings) = check(game(**settings))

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
  private def game(columns:, painted:, from:, at:, change: nil, shown: nil, loop_change: nil)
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
        field.set_tile 2, 2, "b" if change && tick == change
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
