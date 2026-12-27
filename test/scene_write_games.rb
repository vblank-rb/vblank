# frozen_string_literal: true

require "differential"

# The maps and tiles of the games that write one scene's background while another scene is up, and
# how they are built and held to the interpreter. The tests every console plays are
# test/all/vblank/dsl/test_background_writes_across_scenes.rb, and the ones for a console that
# shows two layers are LayeredSceneWriteTests (test/layered_scene_write_tests.rb).
module SceneWriteGames
  include Differential
  include SharedConstants

  # A frame in each stretch of a game that changes its scene on passes 4, 8 and 12.
  FRAMES = [3, 6, 10, 13].freeze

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
