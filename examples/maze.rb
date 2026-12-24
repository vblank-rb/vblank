#!/usr/bin/env ruby
# frozen_string_literal: true

# Maze — walk a hero through corridors it can't walk out of.
#
# A tiled room is just scenery until the walls actually stop you. Mark which tiles
# are walls when you define the tileset — `solid: ["#"]` — and tell the hero it's
# `blocked_by` the background, and that's it: the framework checks every step for you.
# Walk into a wall and you simply stop; slide along it and you keep going. No
# collision math, no bounding-box code of your own.
#
# You keep full control when you want it. `hero.can_move?(:left)` asks before moving,
# so you can do something else when you're blocked (turn around, play a bump, open a
# door), and the raw position ops (`move_to`, `x`/`y`) are never checked — an escape
# hatch for teleports.
#
# What you never touch: the collision test, the wall rectangles, the bounding boxes.
# You say which tiles are solid; the hero stops at them.
#
# The one file plays on the Game Boy Advance, the Super Nintendo, the Sega Genesis, the
# PlayStation, DOS and the Game Boy Color. The room is the size of the Advance's screen, so a
# bigger screen shows it in the middle.
#
# Run it to build the game for each of those consoles, in examples/build/:
#   ruby examples/maze.rb

require_relative "../lib/vblank"

module Maze
  SPEED = 2
  ROOM_WIDTH = 240 # the room's 30 tiles of 8 pixels
  ROOM_HEIGHT = 160 # and its 20

  # A 30x20-tile room (240x160, the whole screen): a wall border with a grid of thick
  # pillars, leaving wide corridors between them. "#" is a wall, "." is floor.
  ROOM = [
    "##############################",
    "#............................#",
    "#...####....####....####.....#",
    "#...####....####....####.....#",
    "#............................#",
    "#............................#",
    "#...####....####....####.....#",
    "#...####....####....####.....#",
    "#............................#",
    "#............................#",
    "#...####....####....####.....#",
    "#...####....####....####.....#",
    "#............................#",
    "#............................#",
    "#...####....####....####.....#",
    "#...####....####....####.....#",
    "#............................#",
    "#............................#",
    "#............................#",
    "##############################",
  ]

  GAME = VBlank.game("MAZE", consoles: %i[gba snes genesis ps1 dos gbc]) do
    screen :tiled # tile mode: a background room + a hardware sprite over it

    # Two 8x8 tiles: a brick wall and a dark floor. A little texture in each so a run
    # of them doesn't look flat.
    image :brick, "#" => rgb(20, 10, 8), "." => rgb(26, 14, 11) do
      <<~ART
        ########
        #.#.#.#.
        ########
        .#.#.#.#
        ########
        #.#.#.#.
        ########
        .#.#.#.#
      ART
    end
    image :floor, "." => rgb(2, 2, 5), "o" => rgb(4, 4, 8) do
      <<~ART
        ........
        ..o.....
        ........
        .....o..
        ........
        ...o....
        ........
        ......o.
      ART
    end

    # The wall tiles are solid: a hero blocked_by this room can't move through them.
    tiles :dungeon, "#" => :brick, "." => :floor, solid: ["#"]
    room = background :room, tiles: :dungeon, map: ROOM

    # The hero: a small bright disc, easy to see against the dark floor.
    image :guy, "." => :transparent, "#" => rgb(31, 31, 4), "o" => rgb(31, 20, 0) do
      <<~ART
        ..####..
        .#oooo#.
        #oooooo#
        #oooooo#
        #oooooo#
        #oooooo#
        .#oooo#.
        ..####..
      ART
    end

    hero = sprite :guy, at: [8, 16] # start in the corridor along the left wall
    hero.blocked_by room            # <- walls now stop it, automatically

    # On a screen bigger than the room, the camera starts left of it and above it, where there is
    # nothing, so the room shows in the middle.
    left = [(screen_width - ROOM_WIDTH) / 2, 0].max
    top = [(screen_height - ROOM_HEIGHT) / 2, 0].max
    camera(-left, -top)

    game_loop do
      # Hold a direction to walk. Each `move` is checked against the walls for you, so
      # the hero stops at bricks and slides along them instead of passing through.
      hero.move :left,  by: SPEED if held(:left)
      hero.move :right, by: SPEED if held(:right)
      hero.move :up,    by: SPEED if held(:up)
      hero.move :down,  by: SPEED if held(:down)
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Maze::GAME.write_if_main
