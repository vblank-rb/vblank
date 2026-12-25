# frozen_string_literal: true

require "test_helper"
require "stringio"
require "tmpdir"

# A row bent with `scroll_each_row` shows cells past the screen's own columns. A map bigger than
# the Color's grid of cells has in the grid only what the build put there, so a background that
# bends keeps one column more on each side (Runtime::BigMaps), which covers 8 pixels each way.
class TestGBCBentBigMaps < Minitest::Test
  GBC = VBlank::IR::Backends::GBC

  FRAMES_PLAYED = 40

  # Frames the passes of #down_game take, one each. Its view moves only down a map no wider than
  # the screen: the columns beside the screen are off such a map, and a row brought in must not
  # pay for them. As [pixels down a pass, with a song] => frames.
  FRAMES_GOING_DOWN = { [2, true] => 199, [8, false] => 199 }.freeze
  DOWN_PASSES = 200

  # Views of a 20×40 map that move sideways as well, as [x, y, across, down]: to and fro over
  # its first column, and round past its last.
  SIDEWAYS_VIEWS = [[-20, 0, 1, 2], [20, 30, -1, 2], [236, 60, 1, -1], [4, 90, -2, -2]].freeze

  # Views of a 40×24 map, as [x, y, pixels across a pass, pixels down a pass]: from before its
  # first column, past its last, from its top and bottom rows, and moving each way inside it.
  VIEWS = [[-6, 24, 1, 0], [150, 24, 1, 0], [6, 24, -1, 0], [100, 24, -2, 0], [40, 24, 2, 0],
           [80, -6, 0, 1], [80, 48, 0, -2], [20, 10, 2, 2], [140, 40, -2, -1], [96, 20, 0, 0]].freeze

  # What a row's offset is worked out from, for a bend whose answer only its low byte is shown of:
  # carries past a byte, numbers below nought, a choice by row, a table read by row.
  OFFSETS = %i[wave past_a_byte negated chosen listed product].freeze

  # Passes the wave's cost is counted over.
  COST_PASSES = 80

  # A scene that bends a map.
  class Waves < VBlank::Scene
    def initialize(map)
      @ground = background :ground, tiles: :t, map: map
      @ground.scroll_each_row { |row| ((row & 1) * 16) - 8 }
      @at = 0
    end

    def update
      @at += 3
      @ground.scroll_to(@at, 0)
    end
  end

  # A scene that bends a map far past a column each way, its view moving only down it.
  class Deep < VBlank::Scene
    def initialize(map)
      @well = background :well, tiles: :t, map: map
      @well.scroll_each_row { |row| row < 72 ? -40 : 40 }
      @at = 0
    end

    def update
      @at += 2
      @well.scroll_to(0, @at)
    end
  end

  # A scene that scrolls a map with no bend, from before its first column.
  class Plain < VBlank::Scene
    def initialize(map)
      @far = background :far, tiles: :t, map: map
      @at = -100
    end

    def update
      @at += 5
      @far.scroll_to(@at, 0)
    end
  end

  VBlank::Testing::InRactors.share_constants(self)

  def test_a_wave_of_8_pixels_shows_the_right_cells_wherever_the_view_is
    VIEWS.each do |view|
      GBC::CheckedRun.new.run(wave_game(columns: 40, rows: 24, view: view), frames: FRAMES_PLAYED)
    end
    pass
  end

  def test_a_wave_shows_the_right_cells_of_a_tall_map_no_wider_than_the_grid
    [[0, 100, 0, 2], [90, 370, 1, -1], [-4, 200, 1, 0]].each do |view|
      GBC::CheckedRun.new.run(wave_game(columns: 32, rows: 64, view: view), frames: FRAMES_PLAYED)
    end
    pass
  end

  # The interpreter's offsets are whole numbers and the Color keeps their low byte, which is all the
  # picture shows: the same pixels on every pass, past a byte and below nought.
  def test_an_offset_worked_out_a_byte_wide_shows_the_same_rows
    OFFSETS.each { |offset| GBC::CheckedRun.new.run(offset_game(offset), frames: FRAMES_PLAYED) }
    pass
  end

  # The console's way to wave a screen is a table of a sine made once, each line's offset read from
  # it into a buffer for the frame to come, which the line's interrupt feeds to SCX (the gbdev
  # guide DeadCScroll, "X Sine"; Pan Docs, "Scrolling", on SCX changed between lines). That is a
  # frame a pass, so a game's own expression worked out for each of the 144 rows has to fit that
  # frame too, with the view moving over a map bigger than the grid and a song playing.
  def test_a_wave_or_two_bands_take_a_frame_a_pass
    [[:wave, 32, 32, [0, 0, 0, 0], false], [:wave, 40, 24, [0, 0, 1, 1], true],
     [:bands, 40, 24, [0, 0, 1, 1], true]].each do |bend, columns, rows, view, song|
      game = cost_game(bend: bend, columns: columns, rows: rows, view: view, song: song)
      run = GBC::HeadlessRun.new.run(game, frames: COST_PASSES)
      took = (1...COST_PASSES).sum { |pass| run.frames_took(pass) }
      assert_operator took, :<=, COST_PASSES - 1, "#{bend} on #{columns}x#{rows}"
    end
  end

  # The rows reach 8 pixels to the left, which is the whole of the column kept there, while the
  # view moves left across it.
  def test_rows_bent_8_to_the_left_keep_their_cells_as_the_view_moves_left
    GBC::CheckedRun.new.run(left_game, frames: FRAMES_PLAYED)
    pass
  end

  def test_a_cell_changed_beside_the_screen_shows_where_a_row_reaches_it
    GBC::CheckedRun.new.run(changed_cell_game, frames: FRAMES_PLAYED)
    pass
  end

  def test_another_map_handed_to_a_bent_background_keeps_the_column_beside_the_screen
    GBC::CheckedRun.new.run(handed_over_game, frames: FRAMES_PLAYED)
    pass
  end

  def test_a_bent_and_an_unbent_big_map_in_two_scenes
    GBC::CheckedRun.new.run(two_map_game, frames: FRAMES_PLAYED)
    pass
  end

  def test_a_narrow_bent_map_that_moves_sideways_keeps_its_cells
    SIDEWAYS_VIEWS.each do |view|
      GBC::CheckedRun.new.run(wave_game(columns: 20, rows: 40, view: view), frames: FRAMES_PLAYED)
    end
    pass
  end

  # A map no wider than the screen shows nothing off its sides, however far a row bends while the
  # view stays at its first column. The grid must hold none of a wider map that was up before.
  def test_a_narrow_map_put_up_after_a_wide_one_shows_nothing_off_its_sides
    GBC::CheckedRun.new.run(wide_then_narrow_game, frames: 120)
    pass
  end

  def test_a_narrow_map_going_down_costs_no_frame
    FRAMES_GOING_DOWN.each do |(down, song), most|
      run = GBC::HeadlessRun.new.run(down_game(down: down, song: song), frames: DOWN_PASSES)
      assert_operator (1...DOWN_PASSES).sum { |pass| run.frames_took(pass) }, :<=, most, "#{down} down a pass"
    end
  end

  # The column beside the screen on each side, read in the console's grid: a background that bends
  # has the map's cells there, and one that does not has nothing put there.
  def test_only_a_background_that_bends_keeps_the_columns_beside_the_screen
    assert_equal [true, true], columns_beside_the_screen(->(row) { row & 2 })
    assert_equal [false, false], columns_beside_the_screen(nil)
  end

  # A row bent 0 or 1 pixel stays in the screen's own columns, so such a bend adds none, and costs
  # nothing.
  def test_a_bend_that_stays_in_the_screen_s_columns_keeps_no_more
    assert_equal [false, false], columns_beside_the_screen(->(row) { row & 1 })
  end

  # A bend the build cannot prove stays there keeps them.
  def test_a_bend_the_build_cannot_work_out_keeps_the_columns_beside_the_screen
    assert_equal [true, true], columns_beside_the_screen(->(row) { (row * 0.25).to_i })
  end

  private def columns_beside_the_screen(bend)
    map = map_rows(64, 24)
    program = VBlank.game("BESIDE", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      ground = background :ground, tiles: :t, map: map
      ground.scroll_each_row(&bend) if bend
      game_loop {}
    end
    rom = program.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    VBlank::Diagnostics::Emulator.load!
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      rom.write(path)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      30.times { core.run_frame }
      # The view is at the map's corner, so the column left of the screen is the grid's 32nd, and
      # the column right of the screen its 22nd.
      [31, 21].map { |column| (0...18).any? { |row| core.bus_read8(0x9800 + (row * 32) + column).positive? } }
    end
  end

  # Rows with no short repeat along them, so a cell from the wrong column shows.
  private def map_rows(columns, rows, shift: 0)
    Array.new(rows) { |r| Array.new(columns) { |c| ((((c + shift) * (c + shift)) + (r * 3) + c) % 7) < 3 ? "a" : "b" }.join }
  end

  private def wave_game(columns:, rows:, view:)
    map = map_rows(columns, rows)
    x, y, across, down = view
    VBlank.game("BENTWAVE", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      ground = background :ground, tiles: :t, map: map
      phase = 0
      ground.scroll_each_row { |row| (((row + phase) & 31) - 16).abs - 8 }
      pass = 0
      game_loop do
        pass += 1
        phase += 1
        ground.scroll_to(x + (pass * across), y + (pass * down))
      end
    end.program(console: :gbc)
  end

  private def offset_game(offset)
    map = map_rows(32, 32)
    VBlank.game("BENTBYTES", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      ground = background :ground, tiles: :t, map: map
      phase = -300
      lean = Array.new(144) { |i| ((i * 5) % 17) - 8 }
      case offset
      when :wave then ground.scroll_each_row { |row| (((row + phase) & 31) - 16).abs - 8 }
      when :past_a_byte then ground.scroll_each_row { |row| (row * 2) + phase + 250 }
      when :negated then ground.scroll_each_row { |row| -((row - phase).abs % 29) }
      when :chosen then ground.scroll_each_row { |row| row < 72 ? phase : 0 - phase }
      when :listed then ground.scroll_each_row { |row| (lean[row] - (row >> 3)) ^ (phase & 7) }
      when :product then ground.scroll_each_row { |row| (row * (phase & 3)) - ((row + phase) >> 2) }
      end
      pass = 0
      game_loop do
        pass += 1
        phase += 37
        ground.scroll_to(pass, 0)
      end
    end.program(console: :gbc)
  end

  private def cost_game(bend:, columns:, rows:, view:, song:)
    map = map_rows(columns, rows)
    x, y, across, down = view
    VBlank.game("BENTCOST", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      ground = background :ground, tiles: :t, map: map
      phase = 0
      case bend
      when :wave then ground.scroll_each_row { |row| (((row + phase) & 31) - 16).abs - 8 }
      when :bands then ground.scroll_each_row { |row| row < 72 ? -8 : 8 }
      end
      song(:tune) { tempo 150; 8.times { note :C4, :eighth; note :G4, :eighth } } if song
      pass = 0
      game_loop do
        pass += 1
        phase += 1
        play_song :tune if song && pass == 3
        ground.scroll_to(x + (pass * across), y + (pass * down))
      end
    end.program(console: :gbc)
  end

  private def left_game
    map = map_rows(40, 18)
    VBlank.game("BENTLEFT", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      ground = background :ground, tiles: :t, map: map
      ground.scroll_each_row { |row| 0 - (row / 16) }
      pass = 0
      game_loop do
        pass += 1
        ground.scroll_to(100 - pass, 0)
      end
    end.program(console: :gbc)
  end

  private def changed_cell_game
    map = map_rows(40, 18)
    VBlank.game("BENTSET", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      image :c, "#" => :green do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b, "c" => :c
      ground = background :ground, tiles: :t, map: map
      ground.scroll_each_row { |row| ((row & 1) * 16) - 8 }
      pass = 0
      game_loop do
        pass += 1
        ground.scroll_to(100, 0)
        # The columns beside the screen's own, at a view on the 12th cell.
        ground.set_tile(11, 3, "c") if pass == 4
        ground.set_tile(33, 5, "c") if pass == 6
      end
    end.program(console: :gbc)
  end

  private def handed_over_game
    first = map_rows(40, 18)
    second = map_rows(40, 18, shift: 3)
    VBlank.game("BENTSHOW", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      ground = background :ground, tiles: :t, map: { first: first, second: second }
      ground.scroll_each_row { |row| ((row & 1) * 16) - 8 }
      pass = 0
      game_loop do
        pass += 1
        ground.scroll_to(100, 0)
        ground.show_map(:second) if pass == 8
      end
    end.program(console: :gbc)
  end

  private def two_map_game
    bent = map_rows(40, 18)
    wide = map_rows(80, 18)
    VBlank.game("TWOMAPS", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      waves = scene Waves, bent
      plain = scene Plain, wide
      current = waves
      pass = 0
      game_loop do
        pass += 1
        current = plain if pass == 10
        current = waves if pass == 22
        current.update
      end
    end.program(console: :gbc)
  end

  private def wide_then_narrow_game
    wide = map_rows(64, 24)
    narrow = map_rows(20, 40, shift: 2)
    VBlank.game("WIDENARROW", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      deep = scene Deep, narrow
      plain = scene Plain, wide
      current = plain
      pass = 0
      game_loop do
        pass += 1
        current = deep if pass == 60
        current.update
      end
    end.program(console: :gbc)
  end

  # A 20×40 map bent in two bands, its view moved only down it.
  private def down_game(down:, song:)
    map = map_rows(20, 40)
    VBlank.game("BENTDOWN", consoles: %i[gbc]) do
      screen :tiled
      image :a, "#" => :red do
        (["#" * 8] * 8).join("\n")
      end
      image :b, "#" => :blue do
        (["#" * 8] * 8).join("\n")
      end
      tiles :t, "a" => :a, "b" => :b
      ground = background :ground, tiles: :t, map: map
      ground.scroll_each_row { |row| row < 72 ? -8 : 8 }
      if song
        song(:tune) { tempo 150; 8.times { note :C4, :eighth; note :G4, :eighth } }
      end
      pass = 0
      game_loop do
        pass += 1
        play_song :tune if song && pass == 3
        ground.scroll_to(0, pass * down)
      end
    end.program(console: :gbc)
  end
end
