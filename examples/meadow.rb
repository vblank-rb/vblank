#!/usr/bin/env ruby
# frozen_string_literal: true

# Meadow — walk out of a cabin into a room far bigger than the screen.
#
# A room in a real game is often many screens across: an overworld field, a town, a
# forest. The console holds a background grid of at most 64x64 cells, which is four
# screens, and the meadow here is 120x100 cells — 960x800 pixels, four screens across and
# five down. You write it at that size and scroll over it like any other background.
#
# What the framework does underneath is what retail games do for their big rooms: it
# keeps the whole meadow in the cartridge and, in the gap before each frame, copies the
# column or row of cells that is coming into view. Nothing in this file says so.
#
# The cabin and the meadow are TWO ROOMS OF DIFFERENT SIZES on one background. The cabin
# is one screen; the meadow is twenty. Each is kept at its own size, so the cabin does
# not cost the meadow's room. Walk down through the cabin door and `show_map` hands the
# background the meadow, filled around wherever the view lands on that same frame; walk
# up into the cabin's door in the meadow to go back in.
#
# One thing changes at the edge of a room this big: past it there is nothing, so the
# view would show the backdrop rather than the meadow coming round again. The view here
# stops at the edges, which is what a room wants anyway.
#
# Going through the door is not a cut. Handing a background another map happens on one
# frame, and one frame of a whole screen changing reads as a glitch, so the door hides
# it: the picture breaks up into bigger and bigger blocks (`pixelate_out`), the room is
# swapped while the blocks are at their biggest and nobody can read the screen, and the
# picture comes back together on the new room (`pixelate_in`). The last frame of the old
# room and the first frame of the new one are both in the biggest blocks. The console
# does all of it as it draws, so nothing here repaints anything and the meadow costs what
# it did.
#
#     pixelate_out frames: DOOR_FRAMES, under: :words     # walking into the door
#     if in_door && pixelate_size == BIGGEST_BLOCK
#       ...swap the room...
#       pixelate_in
#     end
#
# `pixelate_size` is how big a block is on screen right now, and waiting for it to read
# the biggest is how the swap waits for the walk — the way `fade_level == 100` is for a
# scene that fades out and back.
#
# `under: :words` is the room's name in the corner. It is in a layer of its own, in front
# of everything, and the blocks are placed under that layer, so the name stays sharp while
# the room and the hero break up behind it — and it is the one thing on screen that shows
# the frame the room was swapped. Keeping it sharp costs nothing: whether a thing is drawn
# in blocks is a switch the console keeps on each background and each sprite, and the
# name's is simply left off.
#
# Each room has its own company, a cat in the cabin and a butterfly out in the meadow, and
# `picture_groups` says which picture belongs to which room. The console keeps the pictures of
# sprites in a small memory of its own, and a game of many rooms needs far more of them than fit.
# Pictures in a group are only kept there while `show` says the group's room is up, so it is one
# room's pictures that have to fit and not the whole game's.
#
# The hero walks over everything; walls are left out to keep this short (see
# examples/hero.rb for a hero that trees stop).
#
# Run it to build examples/build/meadow.gba:
#   ruby examples/meadow.rb

require_relative "../lib/vblank"

module Meadow
  SPEED = 2
  HERO = 16 # the hero is 16 pixels each way

  # How long the picture takes to break up in a doorway, and to come back together.
  DOOR_FRAMES = 12
  BIGGEST_BLOCK = 16 # the size `pixelate_out` walks to

  # THE CABIN: one screen, 30x20 cells. Walls round the edge, a rug in the middle, and the
  # door in the bottom wall at columns 14 and 15.
  CABIN = (0...20).map do |r|
    (0...30).map do |c|
      if r == 19 && [14, 15].include?(c) then "D"
      elsif r.zero? || r == 19 || c.zero? || c == 29 then "#"
      elsif (8..11).cover?(r) && (11..18).cover?(c) then "r"
      else "."
      end
    end.join
  end

  # THE MEADOW: 120x100 cells. A ring of trees round the edge, trees and flowers scattered
  # through the grass, a pond in the north-east, a path crossing it, and the cabin seen
  # from outside — a roof, a front wall and its door at columns 53 and 54 of row 45.
  COLS = 120
  ROWS = 100
  CABIN_COLS = (50..57)
  CABIN_ROWS = (40..45)
  DOOR_COLS = [53, 54].freeze

  def self.meadow_cell(r, c)
    if CABIN_ROWS.cover?(r) && CABIN_COLS.cover?(c)
      if r < 45 then "^"
      elsif DOOR_COLS.include?(c) then "D"
      else "#"
      end
    elsif r < 2 || r >= ROWS - 2 || c < 2 || c >= COLS - 2 then "T"
    elsif (((c - 92)**2) * 36) + (((r - 22)**2) * 100) <= 3600 then "~" # an oval pond
    elsif (r > 45 && DOOR_COLS.include?(c)) || r == 70 then "=" # the path
    elsif ((r * 7) + (c * 13)) % 23 == 0 then "T"
    elsif ((r * 5) + (c * 3)) % 17 == 0 then "*"
    else "."
    end
  end

  MEADOW = (0...ROWS).map { |r| (0...COLS).map { |c| meadow_cell(r, c) }.join }

  # Where the hero stands on walking through each door, in the room's own pixels.
  INSIDE_DOOR = [(14 * 8), (19 * 8) - HERO - 12].freeze
  OUTSIDE_DOOR = [(53 * 8), (46 * 8) + 4].freeze

  # Where the cat sits on the cabin's rug, and how far from the hero the butterfly keeps.
  CAT_AT = [136, 76].freeze
  BUTTERFLY_OFF_X = 22
  BUTTERFLY_OFF_Y = -14

  GAME = VBlank.game("MEADOW", consoles: %i[gba]) do
    screen :tiled

    # The picture, back to front. Naming the layers is what lets the door say where its
    # blocks stop: everything behind :words breaks up, and :words does not.
    layers :ground, :actors, :words

    image :grass, "." => rgb(3, 18, 5), "'" => rgb(5, 24, 7) do
      <<~ART
        ........
        ..'.....
        ........
        .....'..
        ........
        ...'....
        ........
        ......'.
      ART
    end
    image :flower, "." => rgb(3, 18, 5), "o" => :yellow, "x" => :red do
      <<~ART
        ........
        ..o.....
        .oxo....
        ..o.....
        .....o..
        ....oxo.
        .....o..
        ........
      ART
    end
    image :tree, "^" => rgb(0, 22, 0), "|" => rgb(12, 7, 2), "." => rgb(3, 18, 5) do
      <<~ART
        ...^^...
        ..^^^^..
        .^^^^^^.
        ^^^^^^^^
        ..^^^^..
        ...||...
        ...||...
        ..|||...
      ART
    end
    image :water, "~" => :blue, "=" => rgb(12, 12, 31) do
      <<~ART
        ~~~~~~~~
        ~~==~~~~
        ~~~~~~~~
        ~~~~~~==
        ==~~~~~~
        ~~~~~~~~
        ~~~==~~~
        ~~~~~~~~
      ART
    end
    image :path, "." => rgb(20, 15, 8), "o" => rgb(16, 11, 5) do
      <<~ART
        ........
        ...o....
        ........
        ......o.
        .o......
        ........
        ....o...
        ........
      ART
    end
    image :wall, "#" => rgb(16, 9, 4), "." => rgb(10, 5, 2) do
      <<~ART
        ########
        ########
        ........
        ########
        ########
        ........
        ########
        ########
      ART
    end
    image :roof, "#" => rgb(20, 4, 4), "." => rgb(14, 2, 2) do
      <<~ART
        ########
        .#######
        ########
        ###.####
        ########
        #######.
        ########
        ####.###
      ART
    end
    image :door, "#" => rgb(8, 4, 1), "o" => :yellow do
      <<~ART
        ########
        ########
        ########
        ######o#
        ########
        ########
        ########
        ########
      ART
    end
    image :boards, "." => rgb(18, 12, 6), "|" => rgb(13, 8, 3) do
      <<~ART
        ...|....
        ...|....
        ...|....
        ||||||||
        .......|
        .......|
        .......|
        ||||||||
      ART
    end
    image :rug, "." => rgb(6, 6, 20), "o" => rgb(20, 20, 4) do
      <<~ART
        ........
        .o....o.
        ........
        ...oo...
        ...oo...
        ........
        .o....o.
        ........
      ART
    end

    tiles :land, "." => :grass, "*" => :flower, "T" => :tree, "~" => :water, "=" => :path,
                 "#" => :wall, "^" => :roof, "D" => :door, "r" => :rug, "b" => :boards
    # The cabin's floor is boards rather than grass: the same tileset, another key.
    cabin = CABIN.map { |row| row.tr(".", "b") }
    world = layer(:ground) { background :world, tiles: :land, map: { cabin: cabin, meadow: MEADOW } }

    image :hero_art, "." => :transparent, "o" => rgb(31, 24, 18), "#" => :blue, "h" => rgb(12, 6, 2) do
      <<~ART
        ......hhhh......
        .....hhhhhh.....
        .....oooooo.....
        .....o.oo.o.....
        .....oooooo.....
        ......oooo......
        ....########....
        ...##########...
        ...o########o...
        ...o########o...
        ....########....
        ....###..###....
        ....###..###....
        ....hhh..hhh....
        ...hhhh..hhhh...
        ................
      ART
    end
    hero = layer(:actors) { sprite :hero_art, at: [112, 72] }

    image :cat_art, "." => :transparent, "#" => rgb(24, 14, 4), "o" => :black do
      <<~ART
        #..#....
        ####....
        #o#o....
        ####...#
        .######.
        .######.
        .##..##.
        .#....#.
      ART
    end
    image :butterfly_art, "." => :transparent, "#" => :magenta, "o" => :yellow do
      <<~ART
        ........
        ##....##
        ###oo###
        ###oo###
        .##oo##.
        ..#oo#..
        ........
        ........
      ART
    end

    # Which picture is kept for which room, numbered as `room` is below. The hero is in no
    # group, so the hero is kept whatever room is up.
    company = picture_groups :company, { 0 => [:cat_art], 1 => [:butterfly_art] }
    cat = layer(:actors) { sprite :cat_art, at: CAT_AT }
    butterfly = layer(:actors) { sprite :butterfly_art, at: [0, 0], shown: false }

    room = 0 # 0 is the cabin, 1 the meadow — the map number show_map takes
    in_door = false # true from the hero stepping into a door until the room is swapped
    company.show room # the sprites are drawn before the first pass, so say it here as well

    # The room's name, in the corner. Each room's scene holds its words, which show while that room is up.
    scene :cabin do
      layer(:words) { draw_text "CABIN", 8, 8, :white }
    end
    scene :meadow do
      layer(:words) { draw_text "MEADOW", 8, 8, :white }
    end

    hero_x = 112 # where the hero stands in the room, in the room's own pixels
    hero_y = 72
    widest = 240 - HERO # how far the hero can walk in this room, each way
    deepest = 160 - HERO
    view_x = 0 # the top-left of the view, in the room's pixels
    view_y = 0

    game_loop do
      # The hero walks, and can step into a door, only while he is not already in one.
      unless in_door
        hero_x -= SPEED if held(:left)
        hero_x += SPEED if held(:right)
        hero_y -= SPEED if held(:up)
        hero_y += SPEED if held(:down)
        hero_x = hero_x.clamp(0, widest)
        hero_y = hero_y.clamp(0, deepest)

        # Down into the cabin door, or up into the cabin's door in the meadow: he stops
        # there and the picture starts to break up. The room is not swapped yet.
        way_out = room == 0 && hero_y >= deepest - 8 && hero_x.between?((14 * 8) - 8, 15 * 8)
        way_in = room == 1 && (hero_y <= (46 * 8) - 4) && hero_x.between?((53 * 8) - 8, 54 * 8)
        if way_out || way_in
          in_door = true
          pixelate_out frames: DOOR_FRAMES, under: :words
        end
      end

      # THE SWAP, once the blocks on screen are at their biggest: the other room, the hero
      # standing at its side of the door, and how far he can walk in it. Then the picture
      # is told to come back, which it does at the speed it went, and the hero can walk.
      #
      # `in_door` is in the test because the size reads the biggest twice, on the old
      # room's last frame and on the new room's first. Without it the second reading
      # would swap the rooms straight back.
      if in_door && pixelate_size == BIGGEST_BLOCK
        if room == 0
          room = 1
          hero_x = OUTSIDE_DOOR[0]
          hero_y = OUTSIDE_DOOR[1]
          widest = (COLS * 8) - HERO
          deepest = (ROWS * 8) - HERO
        else
          room = 0
          hero_x = INSIDE_DOOR[0]
          hero_y = INSIDE_DOOR[1]
          widest = 240 - HERO
          deepest = 160 - HERO
        end
        in_door = false
        pixelate_in
      end

      # The room's name, in the corner: the scene of the room that is up shows its own words.
      # Called after the swap, so the new room's first frame has its name.
      case room
      when 0 then call :cabin
      when 1 then call :meadow
      end

      # The view keeps the hero in the middle of the screen, and stops at the room's
      # edges: past them there is nothing to show.
      view_x = hero_x - (120 - (HERO / 2))
      view_y = hero_y - (80 - (HERO / 2))
      view_x = view_x.clamp(0, widest + HERO - 240)
      view_y = view_y.clamp(0, deepest + HERO - 160)

      world.show_map room
      world.scroll_to view_x, view_y
      hero.move_to hero_x - view_x, hero_y - view_y

      # The room's company. Each goes out of sight on the pass its room is left, since a sprite
      # drawn from a picture whose group is not up would have nothing of its own to show.
      company.show room
      if room == 0
        butterfly.hide
        cat.show
      else
        cat.hide
        butterfly.show
        butterfly.move_to hero.x + BUTTERFLY_OFF_X, hero.y + BUTTERFLY_OFF_Y
      end
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Meadow::GAME.write_if_main
