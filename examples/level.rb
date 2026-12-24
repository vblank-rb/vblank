#!/usr/bin/env ruby
# frozen_string_literal: true

# Level — draw a level you designed in a map editor, not typed into the code.
#
# examples/sheet.rb builds its room from an inline text grid (the ROOM array). That's
# lovely for a small room, but real levels are drawn in an editor like Tiled and
# exported — a big grid of tile numbers in a .csv file. You import that file directly:
#
#   tiles :world, from: "tiles.png", tile: 8          # import the WHOLE sheet, tiles numbered 1, 2, …
#   background :room, tiles: :world, from: "level.csv" # the editor's export IS the map
#
# `tiles from:` with no characters cuts the sheet into numbered tiles — 1, 2, 3…
# left-to-right, the exact numbering an editor writes into its CSV (a 0 there means an
# empty cell). `background from:` reads that CSV and stamps each number's tile. So the
# map lives in a file an artist can edit, and nothing here mentions palettes, VRAM, or
# how the console stores a tile map — importing handles all of that. The sheet's first
# tile (number 1) is a brick; solid: [1] makes it a wall the hero can't cross.
#
# The one file plays on the Game Boy Advance, the Super Nintendo, the Sega Genesis, the
# PlayStation, DOS and the Game Boy Color. The room is the size of the Advance's screen, so a
# bigger screen shows it in the middle.
#
# The art and the map are found next to this script, in assets/ (drawn/written by
# tools/make_example_assets.rb).
#
# Run it to build the game for each of those consoles, in examples/build/:
#   ruby examples/level.rb

require_relative "../lib/vblank"

module Level
  SPEED = 2
  ROOM_WIDTH = 240 # the map's 30 cells of 8 pixels
  ROOM_HEIGHT = 160 # and its 20

  TILES = "assets/tiles.png" # a 2-cell tile sheet (brick is tile 1, floor is tile 2)
  HERO  = "assets/hero.png"  # a 4-frame walk-cycle sprite sheet
  MAP   = "assets/level.csv" # a 30x20 tilemap exported as CSV (1 = brick, 2 = floor)

  GAME = VBlank.game("LEVEL", consoles: %i[gba snes genesis ps1 dos gbc]) do
    screen :tiled # tile mode: a background room + a hardware sprite over it

    # Import the whole tile sheet as numbered tiles, then read the CSV level straight
    # in. solid: [1] marks the brick (tile 1) as a wall.
    tiles :world, from: TILES, tile: 8, solid: [1]
    room = background :room, tiles: :world, from: MAP

    # The same imported, animated, cut-out hero as sheet.rb — kept out of the walls.
    hero = sprite :hero, at: [16, 16], frames_from: HERO, tile: 16, rate: 8, transparent: true
    hero.blocked_by room

    # On a screen bigger than the room, the camera starts left of it and above it, where there is
    # nothing, so the room shows in the middle.
    left = [(screen_width - ROOM_WIDTH) / 2, 0].max
    top = [(screen_height - ROOM_HEIGHT) / 2, 0].max
    camera(-left, -top)

    game_loop do
      hero.move :left,  by: SPEED if held(:left)
      hero.move :right, by: SPEED if held(:right)
      hero.move :up,    by: SPEED if held(:up)
      hero.move :down,  by: SPEED if held(:down)
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Level::GAME.write_if_main
