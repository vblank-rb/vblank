# frozen_string_literal: true

module VBlank
  class Builder
    # Collisions
    #
    # Two things collide when their rectangles overlap. A sprite knows its own rectangle, so
    # `hero.overlaps?(coin)` needs no more. For a thing that is not a sprite, `box` makes a
    # rectangle to test.
    #--
    # The overlap test itself lives on the shape (`box_a.overlaps?(box_b)`, from Bounds). A concern
    # of Builder, mixed in flat.
    #++
    module Collision
      # Makes a rectangle from a top-left corner and a size, to test for collisions.
      #
      # Each of the four numbers can be fixed, a variable or a calculation, so a box can follow a
      # moving thing, such as a ball at its live position, or pin a fixed one, such as a wall. A
      # box draws nothing. It is only a shape to test, so make one wherever it reads best and
      # reuse it. Test two with Bounds#overlaps?.
      #
      # ```ruby
      # ball   = box(ball_x, ball_y, 4, 4)   # follows the ball's variables
      # paddle = box(8, paddle_y, 4, 24)
      # ball_dx = ball_dx.abs if ball.overlaps?(paddle)   # bounce on contact
      # ```
      #
      # * `x` and `y` - the top-left corner, in pixels from the top left of the screen.
      # * `w` and `h` - the width and height in pixels.
      def box(x, y, w, h)
        DSL::Box.new(self, *[x, y, w, h].map { |operand| DSL::Value.whole(operand) })
      end

      # Tile collision: the routine that asks a background's grid whether a box is clear of
      # its solid tiles, built once for each background-and-box-size that needs one. An
      # internal hook a {HardwareSprite} calls when it is `blocked_by` a background — never
      # written by an author, who writes `blocked_by` and nothing else.
      #
      # This is tile collision and nothing else. Two things collide in this framework and
      # they share no machinery: a mover against the scenery's solid tiles, which is this,
      # and one thing against another (`overlaps?`, a {Box}, a sprite's own pixels), which
      # is {Bounds}. They used to meet here — the scenery's solid cells were turned into
      # Boxes so the general overlap test could be pointed at them — and that is what made
      # this cost what the room was made of.
      #
      # It is a routine rather than code at each place that moves, and that is the whole
      # point of it. A mover moves on two axes, so eight movers wrote this out sixteen
      # times; emitted once, eight movers cost eight calls.
      #
      # Which cells it looks at. A box covers a bounded number of cells whatever the room
      # is made of — a 16x16 box on 8x8 tiles touches at most three columns and three rows
      # — so the samples are its own edges plus every tile boundary in between, worked out
      # here while the program is built. That is why the cost does not grow with the room:
      # a bordered room and a maze of pillars are the same nine reads.
      #
      # Returns the names the caller needs: where to put the position it is asking about,
      # what to call, and where the answer lands.
      # Hook a HardwareSprite told `blocked_by` calls for the shared routine that consults the background's grid of solid cells; documented on `blocked_by`.
      def tile_collision_routine(cells, hit_x, hit_y, hit_w, hit_h)  # :nodoc:
        @tile_collisions ||= {}
        # By the table the walls are in, not the background's name: two scenes can each declare
        # a background by one name, with walls of their own (see Background#walls_table_name).
        key = [cells.table.name, hit_x, hit_y, hit_w, hit_h]
        @tile_collisions[key] ||=
          build_tile_collision(cells, hit_x, hit_y, hit_w, hit_h, @tile_collisions.size)
      end

      # A background's walls kept where the game can change them, for one whose cells the game
      # changes with set_tile (see Background#record_wall_change): +list+ holds one wall byte a
      # cell of the map showing, and +fresh+ marks whether it holds that map's walls yet. 0 means
      # not yet, and is what the variable holds wherever the background goes up as declared —
      # the variables a background is put back to its first map with are put back to 0 then
      # (IR::SceneHandover), and this is one of them — and after another map is shown. The walls
      # are copied in from the map's walls as declared the first time they are asked after that.
      # +background+ is the name of the background they are the walls of.
      KeptWalls = Data.define(:list, :fresh, :cells, :background)  # :nodoc:

      # The kept walls of the background whose walls are +cells+ (a Background::SolidCells),
      # made the first time a cell of it is changed. +declaration+ is the background's node.
      # Hook behind `set_tile` changing a cell's wall, which a Background asks of the build; documented on `set_tile` and `solid:` of `tiles`.
      def keep_walls_changeable(cells, declaration)  # :nodoc:
        @kept_walls ||= {}
        @kept_walls[cells.table.name] ||= begin
          tag = cells.table.name.to_s.delete_prefix("__solid_")
          list = :"__walls_#{tag}"
          at_boot(Build.list_new(list, cells.cells_per_map, width: :byte))
          fresh = :"__walls_#{tag}_fresh"
          ensure_var(fresh)
          at_boot(Build.set(fresh, Build.int(0)))
          declaration.choice = declaration.choice + [fresh]
          KeptWalls.new(list: DSL::List.new(self, list), fresh: fresh, cells: cells, background: cells.name)
        end
      end

      # The kept walls of +cells+, or nil for walls nobody changes.
      # Hook behind `set_tile` changing a cell's wall, which a Background asks of the build; documented on `set_tile` and `solid:` of `tiles`.
      def kept_walls_of(cells) = @kept_walls&.[](cells.table.name)  # :nodoc:

      # Every background's kept walls (see KeptWalls).
      # Hook behind `set_tile` changing a cell's wall, which a Background asks of the build; documented on `set_tile` and `solid:` of `tiles`.
      def every_kept_walls = (@kept_walls || {}).values  # :nodoc:

      # Change the wall of the cell at +col+, +row+ in +kept+ to +wall+, as set_tile changes the
      # cell: a cell off the map changes nothing.
      # Hook behind `set_tile` changing a cell's wall, which a Background asks of the build; documented on `set_tile` and `solid:` of `tiles`.
      def record_wall_change(kept, col, row, wall:)  # :nodoc:
        cells = kept.cells
        [WALL_COL, WALL_ROW].each { |var| ensure_var(var) }
        write_value(WALL_COL, DSL::Value.node_for(DSL::Value.whole(col)))
        write_value(WALL_ROW, DSL::Value.node_for(DSL::Value.whole(row)))
        record_walls_brought_up(kept)
        at = ->(var) { DSL::Value.new(self, Build.var_ref(var), name: var) }
        inside = at.call(WALL_COL) >= 0 && at.call(WALL_COL) < cells.cols &&
                 at.call(WALL_ROW) >= 0 && at.call(WALL_ROW) < cells.rows
        kept.list[(at.call(WALL_ROW) * cells.cols) + at.call(WALL_COL)] = wall ? 1 : 0 if inside
      end

      # Copy the walls of the map showing into +kept+, if they are not there yet.
      # Hook behind `set_tile` changing a cell's wall, which a Background asks of the build; documented on `set_tile` and `solid:` of `tiles`.
      def record_walls_brought_up(kept)  # :nodoc:
        fresh = DSL::Value.new(self, Build.var_ref(kept.fresh), name: kept.fresh)
        if fresh == 0
          base = map_base_for(kept.cells)
          kept.list.copy_from(kept.cells.table, at: base.nil? ? 0 : base, count: kept.cells.cells_per_map)
          fresh.write_value 1
        end
      end

      private

      # The cell a wall change is about, held while the change is worked out.
      WALL_COL = :__wall_change_col  # :nodoc:
      WALL_ROW = :__wall_change_row  # :nodoc:

      # The shared scratch a tile-collision check reads its question from and writes its
      # answer to. One set for the whole program: a check runs to its end before anything
      # else asks, so nothing can be part-way through another question.
      TILE_COLLISION_X = :__tile_collision_x  # :nodoc:
      TILE_COLLISION_Y = :__tile_collision_y  # :nodoc:
      TILE_COLLISION_CLEAR = :__tile_collision_clear  # :nodoc:

      # The shared routine of a tile check: its +name+ to call, where to put the position asked about
      # (+x+, +y+) and where the answer lands (+clear+).
      TileCollision = Data.define(:name, :x, :y, :clear)  # :nodoc:

      def build_tile_collision(cells, hit_x, hit_y, hit_w, hit_h, index)
        name = :"__tile_collision_#{index}"
        [TILE_COLLISION_X, TILE_COLLISION_Y, TILE_COLLISION_CLEAR].each { |v| ensure_var(v) }

        across = tile_collision_offsets(hit_w, cells.tile_w)
        down = tile_collision_offsets(hit_h, cells.tile_h)
        width = cells.cols * cells.tile_w
        height = cells.rows * cells.tile_h

        # Built after every routine the game wrote, so it knows whether any line changes a cell
        # of the background, wherever that line is (see #keep_walls_changeable).
        build_last(name)
        func(name) do
          clear = DSL::Value.new(self, IR::Build.var_ref(TILE_COLLISION_CLEAR), name: TILE_COLLISION_CLEAR)
          left = DSL::Value.new(self, IR::Build.var_ref(TILE_COLLISION_X), name: TILE_COLLISION_X) + hit_x
          top = DSL::Value.new(self, IR::Build.var_ref(TILE_COLLISION_Y), name: TILE_COLLISION_Y) + hit_y
          # Walls the game changes are read where they are kept, which holds the map showing
          # alone; every other background's from its walls as declared.
          kept = kept_walls_of(cells)
          record_walls_brought_up(kept) if kept
          # Which room's walls, worked out once for the whole check rather than once per
          # cell: every sample a mover takes is in the map it is standing in, so the offset
          # to that map's grid is the same for all nine. That is what keeps a background
          # with two hundred rooms the same nine reads as a background with one.
          base = kept ? nil : map_base_for(cells)
          clear.write_value 1
          down.each do |dy|
            py = top + dy
            across.each do |dx|
              px = left + dx
              # Outside the map is not solid, so a mover may walk off the edge exactly as it
              # could when the scenery's solid cells were rectangles. Held on the PIXEL
              # rather than the cell, because dividing truncates toward zero and would fold
              # a pixel just left of the map onto column 0.
              inside = px >= 0 && px < width && py >= 0 && py < height
              cell = ((py / cells.tile_h) * cells.cols) + (px / cells.tile_w)
              solid = kept ? kept.list[cell] : cells.table[base.nil? ? cell : base + cell]
              clear.write_value 0 if inside && solid == 1
            end
          end
        end

        TileCollision.new(name: name, x: TILE_COLLISION_X, y: TILE_COLLISION_Y, clear: TILE_COLLISION_CLEAR)
      end

      # Where the showing map's walls start in the table, as a {Value} — nil for a
      # background with one map, whose grid starts at 0 and needs no arithmetic at all.
      # Nothing holds the number to the range here because nothing has to: the variable is
      # written by the frame-boundary copy, which only ever puts a real map there, and a
      # table read makes an out-of-range index safe on its own.
      def map_base_for(cells)
        return nil if cells.map_var.nil?

        DSL::Value.new(self, IR::Build.var_ref(cells.map_var), name: cells.map_var) * cells.cells_per_map
      end

      # Where along a box to ask, for a box +size+ pixels across on +tile+-pixel cells:
      # its leading edge, every tile boundary it spans, and its far edge. Two samples for
      # a box exactly one tile across, because it can still straddle two cells.
      def tile_collision_offsets(size, tile)
        offsets = (0...size).step(tile).to_a
        offsets << size - 1 unless offsets.last == size - 1
        offsets
      end
    end
  end
end
