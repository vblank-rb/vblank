#!/usr/bin/env ruby
# frozen_string_literal: true

# Sheet — bring your art in from PNG files instead of typing it out.
#
# Small pictures are lovely to draw right in the code (see maze.rb's ASCII tiles),
# but real games keep their art in image files drawn in a proper tool. You import
# right where you use the art, with no in-between step:
#
#   tiles :dungeon, from: "tiles.png", tile: 8, "#" => 0, "." => 1   # the map-character IS the tile
#   sprite :hero, at: [x, y], frames_from: "hero.png", tile: 16, rate: 8, transparent: true
#
# `tiles from:` cuts the tile sheet into 8x8 tiles and lets each map character point
# at one (a cell number, counting left-to-right). `sprite frames_from:` cuts the
# sprite sheet into 16x16 frames and cycles them as a walk animation — nothing to
# name or number. Image paths are found next to this script (the two PNGs live in
# assets/, drawn by tools/make_example_assets.rb). Nothing here mentions palettes,
# VRAM, or how the console stores color — importing handles all of that.
#
# The one file plays on the Game Boy Advance, the Super Nintendo, the Sega Genesis, the
# PlayStation, DOS and the Game Boy Color. The room is the size of the Advance's screen, so a
# bigger screen shows it in the middle.
#
# Run it to build the game for each of those consoles, in examples/build/:
#   ruby examples/sheet.rb

require_relative "../lib/vblank"

module Sheet
  SPEED = 2
  ROOM_WIDTH = 240 # the room's 30 tiles of 8 pixels
  ROOM_HEIGHT = 160 # and its 20

  # The art files, imported at build time — found next to this script.
  TILES = "assets/tiles.png" # a 2-cell tile sheet (brick, then floor)
  HERO  = "assets/hero.png"  # a 4-frame walk-cycle sprite sheet

  # A 30x20-tile room (the whole 240x160 screen): a wall border around open floor
  # with a few pillars. "#" is a wall, "." is floor.
  ROOM = [
    "##############################",
    "#............................#",
    "#............................#",
    "#......####........####......#",
    "#......####........####......#",
    "#............................#",
    "#............................#",
    "#............................#",
    "#............####............#",
    "#............####............#",
    "#............####............#",
    "#............................#",
    "#............................#",
    "#......####........####......#",
    "#......####........####......#",
    "#............................#",
    "#............................#",
    "#............................#",
    "#............................#",
    "##############################",
  ]

  GAME = VBlank.game("SHEET", consoles: %i[gba snes genesis ps1 dos gbc]) do
    screen :tiled # tile mode: a background room + a hardware sprite over it

    # Import the tile sheet straight into the tileset: "#" is its first tile (the
    # brick), "." its second (the floor). solid: makes the brick a wall.
    tiles :dungeon, from: TILES, tile: 8, "#" => 0, "." => 1, solid: ["#"]
    room = background :room, tiles: :dungeon, map: ROOM

    # Import the sprite sheet's four 16x16 frames and cycle them into a walk animation
    # (one every 8 frames). transparent: true honors the cut-out background so only
    # the figure draws, not a box; blocked_by keeps the hero out of the walls.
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

Sheet::GAME.write_if_main
