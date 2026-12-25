# frozen_string_literal: true

require "test_helper"
require "painting_after_a_title_tests"

# A background that a routine declares is on the screen once that line has run, and not before.
# A change from a painted screen back to tiles puts up again what every screen shows, so it is
# where a background whose line has not run could go up.
class TestBackgroundBeforeItsLine < Minitest::Test
  include VBlank::Testing::Pictures
  include PaintingAfterATitleGame
  VBlank::Testing::InRactors.share_constants(self)

  NEVER = 1000

  # The room shows from the start, the menu from pass 8 to pass 20.
  def test_a_painted_menu_does_not_put_up_a_background_before_its_line
    built = menu_game(painted: true, line_at: 26)

    assert_nothing_shows built, frames: 24
    assert_background_shows built, frames: 32
  end

  def test_a_painted_menu_does_not_put_up_a_background_whose_line_never_runs
    assert_nothing_shows menu_game(painted: true, line_at: NEVER), frames: 32
  end

  def test_a_tiled_menu_with_no_background_does_not_put_one_up_before_its_line
    built = menu_game(painted: false, line_at: 26)

    assert_nothing_shows built, frames: 24
    assert_background_shows built, frames: 32
    assert_nothing_shows menu_game(painted: false, line_at: NEVER), frames: 32
  end

  def test_a_background_put_up_before_a_painted_menu_is_there_after_it
    built = menu_game(painted: true, line_at: 4)

    assert_background_shows built, frames: 7
    assert_background_shows built, frames: 24
  end

  def test_a_background_put_up_before_a_tiled_menu_is_there_after_it
    assert_background_shows menu_game(painted: false, line_at: 4), frames: 24
  end

  def test_a_background_put_up_during_a_painted_menu_is_there_after_it
    assert_background_shows menu_game(painted: true, line_at: 14), frames: 24
  end

  # A game whose own lines name no screen draws its first scene on a painted one. The room that
  # comes after it takes the screen over: what was painted is gone, and what was put up is there.
  def test_a_room_takes_the_screen_over_from_a_painted_scene_that_names_none
    [0, 6].each do |line_at|
      screen = game_player.run(unnamed_game(line_at: line_at).program(console: game_console), frames: 20).screen

      assert_equal color(:red), screen.pixel(40, 40), "the background put up at pass #{line_at} is there"
      assert_equal color(:black), screen.pixel(40, 104), "the painted picture is gone"
    end
  end

  # A line of the game block after waits for the screen runs after screens have been shown, so the
  # change from the painted screen to tiles puts up nothing for it.
  def test_a_line_of_the_game_block_after_a_wait_shows_nothing_before_it_runs
    [1, 10].each do |waits|
      built = late_block_game(waits: waits)

      assert_nothing_shows built, frames: 2 if waits > 1
      assert_background_shows built, frames: waits + 11
    end
  end

  # A `screen` line of the setting up changes the screen where it is written: what was painted
  # is gone, and a background line after it is on the screen of tiles.
  def test_a_background_after_a_painted_title_in_the_setting_up_shows
    [0, 1].each do |waits|
      assert_console_shows title_game(waits: waits), frame: 12
    end
  end

  def test_the_painted_title_is_gone_while_the_setting_up_waits_on_tiles
    assert_console_shows title_game(waits: 10), frame: 8
    assert_console_shows late_block_game(waits: 10), frame: 8
  end

  # What the game changes before the line of a background is run is there when the line runs.
  def test_a_map_named_or_a_cell_set_before_the_line_is_there_when_it_runs
    %i[map cell].each do |change|
      assert_console_shows changed_early_game(change: change, lines_at: [6]), frame: 20
    end
  end

  # ...of a map too big for a layer to hold whole too.
  def test_a_change_to_a_big_map_before_its_line_is_there_when_it_runs
    %i[map cell].each do |change|
      assert_console_shows changed_early_game(change: change, lines_at: [6], across: 80), frame: 20
    end
  end

  def test_a_change_after_a_painted_menu_and_before_the_line_is_there_when_it_runs
    %i[map cell].each do |change|
      assert_console_shows changed_early_game(change: change, lines_at: [14], menu_until: 8, change_at: 10), frame: 20
    end
  end

  def test_a_line_that_runs_again_keeps_what_the_game_changed
    %i[map cell].each do |change|
      assert_console_shows changed_early_game(change: change, lines_at: [2, 6, 7]), frame: 20
    end
  end

  # A sprite declared on a painted screen is painted into it, so the screen of tiles that a `screen`
  # line changes to does not show it, as in a game with scenes, and nothing of it goes into the
  # tiles.
  def test_a_sprite_of_a_painted_title_is_not_painted_on_the_tiles_after_it
    built = title_sprite_game

    assert_console_shows built, frame: 2
    assert_console_shows built, frame: 12
    title = game_player.run(built.program(console: game_console), frames: 2).screen
    assert_equal color(:red), title.pixel(20, 4), "the title shows the sprite"
    field = game_player.run(built.program(console: game_console), frames: 12).screen
    assert_equal color(:blue), field.pixel(20, 4), "the field is whole"
  end

  def test_a_sprite_and_words_declared_after_the_screen_changes_show_from_the_first_pass
    assert_console_shows declared_after_game, frame: 8
  end

  # It moves for the first passes and then holds still.
  def test_a_sprite_declared_after_the_change_leaves_nothing_behind_as_it_moves
    assert_console_shows moved_after_game, frame: 10
  end

  # The sprite is not on the tiles until a background is put up there.
  def test_a_sprite_stays_off_the_tiles_until_a_background_goes_up
    assert_console_shows declared_after_game(waits_on_tiles: 3), frame: 10
  end

  def test_a_setting_up_that_goes_painted_then_tiles_then_painted_ends_on_the_painted_screen
    assert_console_shows back_to_painted_game, frame: 10
  end

  def test_a_routine_the_loop_calls_after_a_painted_title_puts_up_its_background
    assert_console_shows routine_background_game, frame: 12
  end

  # The picture is each console's own: test/painting_after_a_title_tests.rb holds it where the
  # console paints over tiles, and a Color's and an Advance's own tests hold theirs.
  def test_routines_that_paint_after_a_painted_title_build
    assert painting_routine_game.program(console: game_console) # the build's checks, which refused this game
  end

  def test_a_routine_the_loop_calls_paints_the_screen_the_setting_up_ends_on
    assert_console_shows tiles_then_painted_game, frame: 10
  end

  # A title of one painted screen, then tiles and a background of a whole screen of them or more.
  def test_a_whole_screen_of_tiles_goes_up_after_a_painted_title
    [[20, 18], [32, 32]].each do |across, down|
      assert_console_shows full_map_game(across, down, on: :tiles), frame: 10
    end
  end

  # The same background painted into the title's own picture.
  def test_a_whole_screen_of_tiles_is_painted_on_a_painted_screen
    [[20, 18], [32, 32]].each do |across, down|
      assert_console_shows full_map_game(across, down, on: :painted), frame: 10
    end
  end

  # More cells than one table holds: thirty tiles of three colours each over the whole screen.
  def test_a_painted_screen_of_many_different_tiles
    assert_console_shows many_tiles_game, frame: 10
  end

  # The last `screen` line above the background names tiles, and one in a loop after it paints.
  def test_a_background_after_a_loop_that_paints_again_is_painted
    assert_console_shows painted_again_game, frame: 10
  end

  private def painted_again_game
    console = game_console
    VBlank.game("AGAIN", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      screen :tiled
      wait_vblank
      repeat(1) { screen :bitmap }
      background :field, tiles: :t, map: ["a a ", " a a"]
      game_loop {}
    end
  end

  private def many_tiles_game
    keys = ("A".."Z").to_a + ("0".."3").to_a
    rows = Array.new(18) { |row| Array.new(20) { |col| keys[((row * 20) + col) % keys.length] }.join }
    console = game_console
    VBlank.game("MANY", consoles: [console]) do
      names = keys.each_with_index.map do |key, n|
        name = :"tile#{n}"
        image(name, "#" => :red, "o" => :green, "x" => :blue, "." => :transparent) do
          Array.new(8) { |y| Array.new(8) { |x| "#ox."[(((x + n) * (y + (n / 4) + 1)) + (x * (n % 5)) + y) % 7 % 4] }.join }
               .join("\n")
        end
        [key, name]
      end
      tiles :t, names.to_h
      screen :bitmap
      background :field, tiles: :t, map: rows
      game_loop {}
    end
  end

  # A map of +across+ by +down+ tiles, mixed, with cells left empty. One tile starts some way
  # in from its left edge, and each has two colours and see-through pixels.
  private def full_map_game(across, down, on:)
    console = game_console
    rows = Array.new(down) { |row| Array.new(across) { |col| "ab ba"[(row * 2 + col) % 5] }.join }
    VBlank.game("FULLMAP", consoles: [console]) do
      image(:a, "#" => :red, "o" => :green, "." => :transparent) do
        ["#o......", ".#o.....", "..#o....", "...#o...", "....#o..", ".....#o.", "......#o", "o......#"].join("\n")
      end
      image(:b, "#" => :green, "o" => :red, "." => :transparent) do
        ["...#####", "...#ooo.", "...#o...", "...#....", "........", "........", "........", "........"].join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      screen :bitmap
      if on == :painted
        background :field, tiles: :t, map: rows
      else
        fill_rect 0, 0, 40, 40, :green
        wait_vblank
        wait_vblank
        screen :tiled
        background :field, tiles: :t, map: rows
      end
      game_loop {}
    end
  end

  private def color(name) = VBlank::Graphics::Color.resolve(name)

  private def tiles_then_painted_game
    console = game_console
    VBlank.game("TILESPAINT", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :tiled
      background :field, tiles: :t, map: ["a" * 4] * 2
      wait_vblank
      screen :bitmap
      func(:paint) { fill_rect 40, 40, 16, 16, :green }
      game_loop { call :paint }
    end
  end

  private def declared_after_game(waits_on_tiles: 0)
    console = game_console
    VBlank.game("DECLAREDAFTER", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      wait_vblank
      screen :tiled
      waits_on_tiles.times { wait_vblank }
      background :field, tiles: :t, map: ["a" * 4] * 2
      sprite :a, at: [80, 40]
      draw_text "HI", 40, 80, :white
      game_loop {}
    end
  end

  private def moved_after_game
    console = game_console
    VBlank.game("MOVEDAFTER", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "b" => :b
      screen :bitmap
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["bb"] * 2
      hero = sprite :a, at: [80, 40]
      tick = 0
      game_loop do
        tick += 1
        hero.y += 16 if tick < 4
      end
    end
  end

  private def back_to_painted_game
    console = game_console
    VBlank.game("BACKTOPAINT", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      wait_vblank
      screen :tiled
      background :field, tiles: :t, map: ["a" * 4] * 2
      wait_vblank
      screen :bitmap
      game_loop { fill_rect 40, 40, 16, 16, :green }
    end
  end

  private def routine_background_game
    console = game_console
    VBlank.game("ROUTINEBG", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      wait_vblank
      screen :tiled
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 4] * 8 }
      tick = 0
      game_loop do
        tick += 1
        call :raise_field if tick == 4
      end
    end
  end

  # A sprite on a painted title, then a field of blue tiles under where it was. The game loop
  # moves the sprite.
  private def title_sprite_game
    console = game_console
    VBlank.game("TITLESPRITE", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :t, "b" => :b
      screen :bitmap
      hero = sprite(:a, at: [16, 0])
      3.times { wait_vblank }
      screen :tiled
      background :field, tiles: :t, map: ["b" * 12] * 8
      game_loop { hero.x += 1 }
    end
  end

  # A room of tiles, after a painted menu up to pass +menu_until+ where that is given. The game
  # hands the field its other map, or sets a cell of it, at pass +change_at+, and calls the
  # routine that declares it at each pass of +lines_at+.
  private def changed_early_game(change:, lines_at:, menu_until: nil, change_at: 3, across: 20)
    console = game_console
    rows = { x: ["ab" * (across / 2)] * 6, y: ["ba" * (across / 2)] * 6 }
    VBlank.game("EARLYCHANGE", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      image(:b, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      image(:c, "#" => :yellow) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a, "b" => :b, "c" => :c
      screen :tiled
      field = nil
      func(:raise_field) { field = background :field, tiles: :t, map: rows }
      if change == :map
        func(:change_field) { field.show_map :y }
      else
        func(:change_field) { field.set_tile 0, 0, "c" }
      end
      state = menu_until ? 1 : 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 0 if menu_until && tick == menu_until
        lines_at.each { |at| call :raise_field if tick == at }
        call({ 0 => :room, 1 => :menu }, number: state)
        call :change_field if tick == change_at
      end
    end
  end

  # The picture at frame +frame+ is the interpreter's: the cartridge's on the Advance's run, and
  # the lowered game's on a checked run, on every pass up to it. The games asked about hold still
  # around the frame asked for, so it does not matter on which frame a pass ends.
  private def assert_console_shows(built, frame:)
    program = built.program(console: game_console)
    return assert_backends_agree(program, frames: frame) if VBlank::Testing.checked?

    console, = console_picture(program, frame, "BGPICTURE", [])
    oracle = VBlank::IR::Backends::Reference.new.run(program, frames: frame).screen.shown

    assert_empty mismatched_pixels(oracle, console).first(3), "the pictures differ at frame #{frame}"
  end

  # A painted square for a frame, then tiles, then +waits+ waits and the line of the background.
  private def title_game(waits:)
    console = game_console
    VBlank.game("TITLE", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      screen :tiled
      waits.times { wait_vblank }
      background :field, tiles: :t, map: ["a" * 10] * 8
      tick = 0
      game_loop { tick += 1 }
    end
  end

  # A painted screen for a frame, then tiles, then +waits+ waits and the line of the background in
  # the game block. A room of tiles and a painted menu take turns after it.
  private def late_block_game(waits:)
    console = game_console
    VBlank.game("LATEBLOCK", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      screen :bitmap
      fill_rect 0, 0, 40, 40, :green
      wait_vblank
      screen :tiled
      waits.times { wait_vblank }
      background :field, tiles: :t, map: ["a" * 10] * 8
      state = 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) { screen :bitmap }
      game_loop do
        tick += 1
        state = 1 if tick == 4
        state = 0 if tick == 7
        call({ 0 => :room, 1 => :menu }, number: state)
      end
    end
  end

  private def assert_nothing_shows(built, frames:)
    screen = game_player.run(built.program(console: game_console), frames: frames).screen

    assert_equal color(:black), screen.pixel(40, 40), "nothing is up after #{frames} frames"
  end

  private def assert_background_shows(built, frames:)
    screen = game_player.run(built.program(console: game_console), frames: frames).screen

    assert_equal color(:red), screen.pixel(40, 40), "the background is up after #{frames} frames"
  end

  # A room of tiles, and from pass 8 to pass 20 a menu: a painted one, or with +painted+ false a
  # scene of tiles with no background. The game loop calls the routine that declares the field at
  # pass +line_at+, before the scene of that pass. The line must run before the menu paints: a Color
  # shows nothing of a background put up over a painted screen, and the build warns of it.
  private def menu_game(painted:, line_at:)
    console = game_console
    VBlank.game("LATEBG", consoles: [console]) do
      screen :tiled
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 8 }
      state = 0
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) do
        screen(painted ? :bitmap : :tiled)
        fill_rect 0, 0, 160, 144, :green if painted
      end
      game_loop do
        tick += 1
        state = 1 if tick == 8
        state = 0 if tick == 20
        call :raise_field if tick == line_at
        call({ 0 => :room, 1 => :menu }, number: state)
      end
    end
  end

  # A painted scene that names no screen, then a room of tiles from pass 12. The routine that
  # declares the field runs as the game sets up (+line_at+ 0) or at pass +line_at+.
  private def unnamed_game(line_at:)
    console = game_console
    VBlank.game("NONAMEBG", consoles: [console]) do
      image(:a, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :t, "a" => :a
      func(:raise_field) { background :field, tiles: :t, map: ["a" * 20] * 8 }
      call :raise_field if line_at.zero?
      state = 1
      tick = 0
      scene(:room) { screen :tiled }
      scene(:menu) { fill_rect 0, 72, 160, 72, :green }
      game_loop do
        tick += 1
        state = 0 if tick == 12
        call({ 0 => :room, 1 => :menu }, number: state)
        call :raise_field if tick == line_at
      end
    end
  end
end
