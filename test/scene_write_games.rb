# frozen_string_literal: true

require "differential"
require "stringio"

# The maps and tiles of the games that write one scene's background while another scene is up, and
# how they are built and held to the interpreter. The tests every console plays are
# test/all/vblank/dsl/test_background_writes_across_scenes.rb, and the ones for a console that
# shows two layers are LayeredSceneWriteTests (test/layered_scene_write_tests.rb).
module SceneWriteGames
  include Differential
  include SharedConstants

  # A frame in each stretch of a game that changes its scene on passes 4, 8 and 12.
  FRAMES = [3, 6, 10, 13].freeze

  # A map wider than any console's own grid, so each brings it into view a strip at a time, and
  # small enough for the copy the Color keeps of one the game changes.
  BIG_COLUMNS = 68
  BIG_ROWS = 26

  # A map +columns+ by +rows+ of +keys+ in diagonal stripes, so a changed cell or a scroll shows.
  def self.striped(columns, rows, keys)
    Array.new(rows) do |row|
      Array.new(columns) { |column| keys[((column + row) / 3) % keys.length] }.join
    end
  end

  # Called from a game's own block.
  def tileset(builder)
    builder.instance_eval do
      { "g" => :green, "r" => :red, "b" => :blue, "w" => :white }.each do |key, color|
        image(:"#{key}_tile", "#" => color) { SOLID_TILE }
      end
      tiles :ground, "g" => :g_tile, "r" => :r_tile, "b" => :b_tile, "w" => :w_tile
    end
  end

  private

  def stripes(keys, columns: 32, rows: 30) = SceneWriteGames.striped(columns, rows, keys)

  # Two maps of +columns+ by +rows+ that differ in their colors.
  def two_maps(columns, rows)
    { a: stripes(%w[g r], columns: columns, rows: rows), b: stripes(%w[r w], columns: columns, rows: rows) }
  end

  def program(frame_sync: :auto, &block)
    VBlank.game("ACROSS SCENES", consoles: [game_console], frame_sync: frame_sync, &block)
          .program(console: game_console, variant: VBlank::Testing.variant)
  end

  def assert_agrees(prog, name, frames: FRAMES)
    frames.each { |count| assert_backends_agree(prog, frames: count, name: name) }
  end
end

# What a cell costs a console when its line can run while its scene is down, beside what it costs
# when it cannot. Both games change the same cells of scene one's background from the game loop.
# The guarded one has a second scene, so the video memory can hold another's and the change tests
# which scene is up (IR::DownSceneChanges). The plain one has the first scene alone and tests
# nothing. A cell costs each game's frame share with the cells, less the same without them.
module SceneWriteCostGames
  CELLS = 40
  MEASURED_FRAMES = 30

  private

  # What the test adds to one cell, as a share of a frame. +writes+ is :lines for a cell a line,
  # or :block for one block of them.
  def share_a_guarded_cell_adds(console, writes)
    guarded = %i[none].push(writes).map { |kind| frame_share(console, guarded_cells_game(console, kind)) }
    plain = %i[none].push(writes).map { |kind| frame_share(console, plain_cells_game(console, kind)) }
    ((guarded.last - guarded.first) - (plain.last - plain.first)) / CELLS
  end

  def frame_share(console, game)
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, frames: MEASURED_FRAMES).idle_share
  end

  def guarded_cells_game(console, writes)
    VBlank.game("GUARDED CELLS", consoles: [console]) do
      screen :tiled
      image(:g_tile, "#" => :green) { "########\n" * 8 }
      image(:w_tile, "#" => :white) { "########\n" * 8 }
      tiles :ground, "g" => :g_tile, "w" => :w_tile
      mode = 0
      first = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: ["g" * 32] * 30 }
      scene(:two) { background :two_ground, tiles: :ground, map: ["g" * 32] * 30 }
      game_loop do
        case mode
        when 0 then call :one
        when 1 then call :two
        end
        40.times { |i| first.set_tile i % 20, i / 20, "w" } if writes == :lines
        first.fill_tiles 0, 0, 20, 2, "w" if writes == :block
      end
    end
  end

  def plain_cells_game(console, writes)
    VBlank.game("PLAIN CELLS", consoles: [console]) do
      screen :tiled
      image(:g_tile, "#" => :green) { "########\n" * 8 }
      image(:w_tile, "#" => :white) { "########\n" * 8 }
      tiles :ground, "g" => :g_tile, "w" => :w_tile
      mode = 0
      first = nil
      scene(:one) { first = background :one_ground, tiles: :ground, map: ["g" * 32] * 30 }
      game_loop do
        case mode
        when 0 then call :one
        end
        40.times { |i| first.set_tile i % 20, i / 20, "w" } if writes == :lines
        first.fill_tiles 0, 0, 20, 2, "w" if writes == :block
      end
    end
  end
end
