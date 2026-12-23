#!/usr/bin/env ruby
# frozen_string_literal: true

# A tower of three floors, climbed by its stairs — on the Game Boy Advance, the Game Boy Color, the
# Super Nintendo and the Sega Genesis alike.
#
# Walk with the arrows. Each floor has a staircase somewhere; stand on it and you are on the floor
# above, back at the door. The screen fades to black on the way, the floor changes while nothing
# can be seen, and it fades back. The roof has a gate in its wall, and A opens it.
#
# Every floor is a scene, and every scene declares a background by the same name, :floor — the
# way a game writes its levels. Each one has a map of its own, tiles of its own (stone, then
# wood, then the roof's tiles with the gate among them) and walls of its own, and the hero is
# stopped by the walls of the floor it is on. A line that names :floor, like the gate opening,
# changes the floor that is up, and its walls with it. Nothing below says where any of it goes in
# the console.

require_relative "../lib/vblank"

module Tower
  SOLID = (["########"] * 8).join("\n").freeze
  HERO = <<~ART
    ..####..
    ..####..
    ...##...
    .######.
    #.####.#
    ..####..
    ..#..#..
    .##..##.
  ART
  STEPS = <<~ART
    ########
    ........
    ########
    ........
    ########
    ........
    ########
    ........
  ART

  # 20 cells across and 18 down, which every console shows whole. "#" is wall, "." floor, "^" the
  # stairs up, and on the roof "=" the gate. Every way through a wall is two cells wide.
  GROUND = <<~MAP.lines.map(&:chomp)
    ####################
    #.................^#
    #..................#
    #...######.........#
    #...#....#.........#
    #...#....#.........#
    #...#....#.........#
    #...##..##.........#
    #..................#
    #..................#
    #..........#####...#
    #..................#
    #..................#
    #..................#
    #..................#
    #..................#
    #..................#
    ####################
  MAP
  UPSTAIRS = <<~MAP.lines.map(&:chomp)
    ####################
    #................^.#
    #..................#
    #..................#
    #..................#
    ################..##
    #.................##
    #.................##
    #.....#####.......##
    #.................##
    #.................##
    ##..################
    #..................#
    #..................#
    #..................#
    #..................#
    #..................#
    ####################
  MAP
  ROOF = <<~MAP.lines.map(&:chomp)
    ####################
    #..................#
    #..................#
    #..................#
    #..................#
    #..................#
    #..................#
    #..................#
    #########==#########
    #..........#.......#
    #..........#.......#
    #..........#.......#
    #..........#.......#
    #..........#.......#
    #..........#.......#
    #..........#.......#
    #..........#.......#
    ####################
  MAP

  # Where the hero starts on every floor: just inside, at the bottom left.
  START = [16, 120]

  # The stairs of each floor, as a cell.
  STAIRS = { ground: [18, 1], upstairs: [17, 1] }

  # The two cells of the gate on the roof.
  GATE = [[9, 8], [10, 8]]

  GAME = VBlank.game("TOWER", consoles: %i[gba gbc snes genesis dos]) do
    screen :tiled
    image(:hero, "#" => :white, "." => :transparent) { HERO }
    image(:stone_wall, "#" => :gray) { SOLID }
    image(:stone, "#" => :black) { SOLID }
    image(:wood_wall, "#" => :red) { SOLID }
    image(:wood, "#" => :orange) { SOLID }
    image(:parapet, "#" => :cyan) { SOLID }
    image(:roof, "#" => :blue) { SOLID }
    image(:gate, "#" => :yellow) { SOLID }
    image(:steps, "#" => :white, "." => :gray) { STEPS }
    tiles :stone_tiles, "#" => :stone_wall, "." => :stone, "^" => :steps, solid: ["#"]
    tiles :wood_tiles, "#" => :wood_wall, "." => :wood, "^" => :steps, solid: ["#"]
    tiles :roof_tiles, "#" => :parapet, "." => :roof, "=" => :gate, solid: ["#", "="]

    hero = sprite :hero, at: START
    level = 0
    climbing = false # true while the screen fades out under a hero on the stairs

    # Each floor's stairs, a table of its column and row, kept in a group of the floor's own, the
    # way a game keeps each level's data apart. `floors.load level` brings in the group of the
    # floor the hero is on, and only that floor's stairs can be read. On these cartridges every
    # table is there the whole time, so the load costs nothing; on a console that reads a level
    # from a disc, it is what brings the level's numbers in.
    ground_stairs = table :ground_stairs, STAIRS[:ground]
    upstairs_stairs = table :upstairs_stairs, STAIRS[:upstairs]
    floors = table_groups :floors, { 0 => [:ground_stairs], 1 => [:upstairs_stairs] }

    # One floor: its own :floor, the hero walking it and stopped by its walls, and the stairs
    # up, where it has any.
    #
    # On the stairs, `fade_out` starts the screen going black and the hero stands still. It takes
    # 0.3 seconds and needs no more lines: the fade moves on by itself each frame, and
    # `fade_level` reads how far it is, up to 100. `by_channel: true` takes the red, green and
    # blue of every colour down by the same steps, so dim colours go out before bright ones. Once
    # the screen is black the floor can change unseen, and `fade_in` brings it back the same way.
    climb = lambda do |floor, stairs|
      hero.blocked_by floor
      if climbing
        next unless fade_level == 100

        level += 1
        hero.move_to(*START)
        climbing = false
        fade_in
        next
      end
      hero.move :left, by: 2 if held(:left)
      hero.move :right, by: 2 if held(:right)
      hero.move :up, by: 2 if held(:up)
      hero.move :down, by: 2 if held(:down)
      next unless stairs

      if (hero.x + 4) / 8 == stairs[0] && (hero.y + 4) / 8 == stairs[1]
        climbing = true
        fade_out :black, duration: 0.3, by_channel: true
      end
    end

    scene(:ground) { climb.call(background(:floor, tiles: :stone_tiles, map: GROUND), ground_stairs) }
    scene(:upstairs) { climb.call(background(:floor, tiles: :wood_tiles, map: UPSTAIRS), upstairs_stairs) }
    # A opens the gate: its two cells become roof, which is not a wall, so the hero can walk
    # through where the gate stood.
    scene(:roof) do
      floor = background :floor, tiles: :roof_tiles, map: ROOF
      climb.call(floor, nil)
      GATE.each { |col, row| floor.set_tile col, row, "." } if pressed(:a)
    end

    game_loop do
      floors.load level # the roof, level 2, is in no group: it has no stairs to read
      case level
      when 0 then call :ground
      when 1 then call :upstairs
      when 2 then call :roof
      end
    end
  end

  def self.program = GAME.program
  def self.build_rom(**kwargs) = GAME.build_rom(**kwargs)
end

Tower::GAME.write_if_main
