# frozen_string_literal: true

require "test_helper"
require "differential"

# Small games with a status bar, shared by the tests of the `status_bar` verb
# (test/all/vblank/builder/test_status_bar.rb) and of its handle (test/all/vblank/dsl/test_status_bar.rb).
# Every game is laid out from the size of the console the run plays it on, so it plays on the
# Advance and on the Color alike.
module StatusBarGames
  RED = VBlank::Graphics::Color.resolve(:red)
  BLUE = VBlank::Graphics::Color.resolve(:blue)
  GREEN = VBlank::Graphics::Color.resolve(:green)
  WHITE = VBlank::Graphics::Color.resolve(:white)
  BLACK = VBlank::Graphics::Color.resolve(:black)

  # How tall a bar's picture is in these games: two rows of tiles.
  BAR_HEIGHT = 16

  private

  # A program built for this run's console, so its `screen_height` is that console's.
  def program(&block)
    b = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: game_console, variant: VBlank::Testing.variant))
    b.instance_eval(&block)
    b.finalize_program
    b.program
  end

  # A game for this run's console, built on the compiler as a game file is built: the block is read
  # as game code, where `program` plays it on a builder. A game whose bar moves is one of these,
  # since `move_to` is written as game code.
  def compiled_program(name, &block)
    VBlank.game(name, consoles: [game_console], &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  # The art and tiles of #bar_game, drawn into +game+: a red field with a blue row every fourth row,
  # and a green bar's tiles.
  def self.draw_bar_art(game)
    game.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:blue_art, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art, "o" => :blue_art
      tiles :bar_tiles, "#" => :green_art, "o" => :blue_art
    end
  end

  # The art, tiles and field of #bar_game_under_a_sprite, drawn into +game+, before its bar and its
  # sprite.
  def self.draw_bar_under_a_sprite(game)
    game.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:ball, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
    end
  end

  # The art and tiles of #movable_bar_game, drawn into +game+: a red field and a green bar.
  def self.draw_movable_bar_art(game)
    game.instance_eval do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
    end
  end

  # A field of red tiles with a blue row every fourth row, scrolled down a pixel a pass, and a
  # green bar two rows tall whose top is at the bottom of the screen less +from_bottom+. The game
  # loop's body is handed the bar and a counter of the passes.
  def bar_game(from_bottom: BAR_HEIGHT, &body)
    program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:blue_art, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art, "o" => :blue_art
      tiles :bar_tiles, "#" => :green_art, "o" => :blue_art
      field = background :field, tiles: :field_tiles,
                                 map: Array.new(32) { |r| ((r % 4).zero? ? "o" : "#") * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - from_bottom
      step = 0
      game_loop do
        field.scroll_by 0, 1
        instance_exec(bar, step, &body) if body
        step += 1
      end
    end
  end

  # The same field under a bar with two maps, all green and all blue. The game loop's body is
  # handed the bar and a counter of the passes.
  def bar_game_with_maps(&body)
    program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:blue_art, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art, "o" => :blue_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :bar_tiles, top: screen_height - BAR_HEIGHT,
                               map: { green: ["#" * 32, "#" * 32], blue: ["o" * 32, "o" * 32] }
      step = 0
      game_loop do
        instance_exec(bar, step, &body)
        step += 1
      end
    end
  end

  # A red field's tiles and a green bar's, and a routine `put_up_bar` that puts the bar up, two rows tall at
  # the bottom of the screen. +shape+ writes the rest: where the field goes up, and where the routine is
  # called.
  def routine_bar_game(&shape)
    program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      func(:put_up_bar) { status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - BAR_HEIGHT }
      instance_exec(&shape)
    end
  end

  # The same tiles, a routine `put_up_bar` that puts the bar up at the bottom of the screen, and a routine
  # `move_bar` that places its top 40 rows from the bottom. +shape+ writes the rest.
  def movable_bar_game(&shape)
    program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      bar = nil
      func(:put_up_bar) { bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - BAR_HEIGHT }
      func(:move_bar) { bar.move_to screen_height - 40 }
      instance_exec(&shape)
    end
  end

  # A white sprite sixteen rows tall that the stack puts behind a red field, standing half over the top of
  # a green bar two rows tall. The game loop's body is handed the bar and a counter of the passes.
  def sprite_behind_field_game(&body)
    program do
      screen :tiled
      layers :back, :world
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:ball, "#" => :white) { (["########"] * 16).join("\n") }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      layer(:back) { sprite :ball, at: [40, screen_height - 24] }
      layer(:world) { background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 } }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
      step = 0
      game_loop do
        instance_exec(bar, step, &body) if body
        step += 1
      end
    end
  end

  # A game of two scenes over a red field, each with a bar of its own, and a white sprite standing on
  # both bars: the first scene, from the first pass, tells its green bar to cover sprites; the second,
  # from pass 4, never tells its blue bar.
  def two_scene_bars_game
    program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:blue_art, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:ball, "#" => :white) { (["########"] * 8).join("\n") }
      tiles :field_tiles, "#" => :red_art
      tiles :menu_tiles, "#" => :green_art
      tiles :score_tiles, "#" => :blue_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      sprite :ball, at: [40, screen_height - 12]
      state = 0
      tick = 0
      scene(:menu) do
        bar = status_bar :menu_bar, tiles: :menu_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16
        bar.covers_sprites = true
      end
      scene(:play) { status_bar :score_bar, tiles: :score_tiles, map: ["#" * 32, "#" * 32], top: screen_height - 16 }
      game_loop do
        tick += 1
        state = 1 if tick == 4
        call({ 0 => :menu, 1 => :play }, number: :state)
      end
    end
  end

  # A white sprite eight rows tall standing half over the top of a bar two rows tall, on a field.
  # The game loop's body is handed the bar and a counter of the passes.
  def bar_game_under_a_sprite(&body)
    program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:ball, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["#" * 32, "#" * 32], top: screen_height - BAR_HEIGHT
      sprite :ball, at: [40, screen_height - BAR_HEIGHT - 4]
      step = 0
      game_loop do
        instance_exec(bar, step, &body)
        step += 1
      end
    end
  end

  # Letters by numbers the game works out, as text it reads from a table: each number counts
  # through the bar's tileset keys in the order they were written (green, blue, red, white), and
  # a number that names no key (below nought, or past the last) leaves its cell as it was. On the
  # third pass the bar's first row is written from LETTER_NUMBERS, and a cell of its second row at
  # a column the game works out (1) from the second number (red).
  LETTER_NUMBERS = [1, 2, 0, -1, 4, 99, 2, 1].freeze
  LETTER_COLORS = [BLUE, RED, GREEN, WHITE, WHITE, WHITE, RED, BLUE].freeze

  def letters_by_number_game(now: false)
    numbers = LETTER_NUMBERS
    program do
      screen :tiled
      image(:red_art, "#" => :red) { Minitest::Test::SOLID_TILE }
      image(:blue_art, "#" => :blue) { Minitest::Test::SOLID_TILE }
      image(:green_art, "#" => :green) { Minitest::Test::SOLID_TILE }
      image(:white_art, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :field_tiles, "#" => :red_art
      tiles :bar_tiles, "#" => :green_art, "o" => :blue_art, "r" => :red_art, "w" => :white_art
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :score, tiles: :bar_tiles, map: ["w" * 32, "w" * 32], top: screen_height - BAR_HEIGHT
      text = table :text, numbers
      step = 0
      # `var`: never written, so a plain number would pick the cell at build.
      column = var :column, 0
      game_loop do
        if step == 2
          numbers.length.times { |at| bar.set_tile at, 0, text[at], now: now }
          bar.set_tile column + 1, 1, text[1], now: now
        end
        step += 1
      end
    end
  end

  def screen_height = described_game_console.screen_height

  def screen_width = described_game_console.screen_width

  def picture(prog, frames) = game_player.run(prog, frames: frames).screen
end

# A sprite the stack puts behind the field, beside a bar, played by each console that draws the bar
# behind every sprite whatever the stack says: the Advance, the Super Nintendo and the PlayStation (the
# Color puts such a sprite behind its bar too, and refuses the game: Checks::StatusBarCannotShare).
module SpriteBehindFieldOverBarTests
  include StatusBarGames

  # The field hides the sprite above the bar's top, and the sprite shows over the bar below it: the
  # field is not drawn under the bar.
  def test_a_sprite_behind_the_field_shows_over_the_bar
    shown = picture(sprite_behind_field_game, 4)

    assert_equal RED, shown.pixel(44, screen_height - 20), "the field covers the sprite above the bar"
    assert_equal WHITE, shown.pixel(44, screen_height - 12), "the sprite shows over the bar"
    assert_equal GREEN, shown.pixel(8, screen_height - 12)
  end

  # A bar set to cover sprites hides one stacked behind the field too.
  def test_a_bar_covering_sprites_hides_a_sprite_behind_the_field
    prog = sprite_behind_field_game do |bar, step|
      bar.covers_sprites = true if step == 3
    end

    assert_equal WHITE, picture(prog, 2).pixel(44, screen_height - 12), "over the bar before it covers"
    assert_equal GREEN, picture(prog, 6).pixel(44, screen_height - 12), "hidden once it covers"
  end
end

# A bar in a game with a painted screen too, played by each console that makes a painted screen
# giving way to one of tiles and back, and holds a bar beside it: the Advance and the PC.
module BarAsPaintedScreenTakesOverTests
  include StatusBarGames
  include Differential

  # The bar's routine runs on the screen of tiles in the same pass that a painted screen takes over,
  # which wipes the display: no bar shows on the painted screen.
  def test_a_bar_put_up_in_the_pass_a_painted_screen_takes_over_does_not_show_on_it
    assert_painted_screen_has_no_bar bar_over_painted_title(bar_runs_on_title: false)
  end

  # A routine that draws the screen may put the bar up on every pass, the painted screen's too. The
  # bar's line does nothing there: it has no layer to show the bar on, and the painting stays whole.
  def test_a_bar_whose_line_runs_while_a_painted_screen_is_up_leaves_the_painting_alone
    assert_painted_screen_has_no_bar bar_over_painted_title(bar_runs_on_title: true)
  end

  # A screen of tiles for three passes, then a painted one. The bar's routine is called before the
  # scene on every pass, or with +bar_runs_on_title+ false only as far as the pass of the change.
  private def bar_over_painted_title(bar_runs_on_title:)
    last_pass_with_bar = bar_runs_on_title ? 1000 : 4
    routine_bar_game do
      state = 0
      tick = 0
      scene(:play) { screen :tiled; background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 } }
      scene(:title) { screen :bitmap; fill_rect 10, 10, 30, 30, :blue }
      game_loop do
        tick += 1
        state = 1 if tick == 4
        call :put_up_bar if tick <= last_pass_with_bar
        call({ 0 => :play, 1 => :title }, number: :state)
      end
    end
  end

  private def assert_painted_screen_has_no_bar(prog)
    shown = picture(prog, 6)

    assert_equal BLUE, shown.pixel(20, 20), "the painted screen"
    assert_equal BLACK, shown.pixel(8, screen_height - 4), "where the bar was"
    assert_backends_agree(prog, frames: 6, console_frames: 9, name: "BARPAINT")
  end
end

# A bar's cell changed with `now: true`, played by each console that can show one: however the
# console times it, the cell is the same in the pass's picture.
module BarCellShownNowTests
  include StatusBarGames

  def test_a_bar_cell_changed_now_shows_the_tile_it_was_given
    screen = picture(bar_game { |bar, step| bar.set_tile 1, 0, "o", now: true if step == 2 }, 6)
    row = screen_height - BAR_HEIGHT + 4

    assert_equal BLUE, screen.pixel(12, row)
    assert_equal GREEN, screen.pixel(28, row)
  end

  # Letters by numbers the game works out, changed now, show as they do changed after the pass.
  def test_bar_letters_by_number_changed_now_show_the_tiles_they_name
    screen = picture(letters_by_number_game(now: true), 6)
    row = screen_height - 12

    LETTER_COLORS.each_with_index { |color, at| assert_equal color, screen.pixel((at * 8) + 4, row), "letter #{at}" }
    assert_equal RED, screen.pixel(12, row + 8), "the cell at a worked-out column"
  end
end
