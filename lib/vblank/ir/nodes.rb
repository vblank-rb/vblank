# frozen_string_literal: true

module VBlank
  module IR
    # One class per kind of Node. Each declares what it is and what operands it carries, and
    # gets a real reader for each of them — so asking a pixel for its width is a
    # NoMethodError at the line that asked, not a nil that travels.
    #
    # +operands+ declares the names AND what each one must hold. A tag of :value marks a
    # wrapped operand, which may be a number known while authoring or one the game works
    # out as it runs; every other tag names an author-time literal of a stated type. The
    # names give accessors and the tags are what {Verifier} checks, so the two cannot
    # drift — they are the same declaration.
    #
    # The behaviour every node shares (children, parent, walking, categories) is mixed in
    # from {Node} and names no kind, so nothing here is known to it.
    module Nodes
      class Abs
        include Node
        kind :abs
        category :var
        operands var: :name
        accesses reads: :var, writes: :var
      end

      class Add
        include Node
        kind :add
        category :var
        operands var: :name, operand: :value
        accesses reads: :var, writes: :var
      end

      class After
        include Node
        kind :after
        category :control
        operands counter: :name, frames: :int
        accesses reads: :counter, writes: :counter, framework_reads: :frame_step

        def frame_step = IR::Frames::STEP
      end

      # A grid of tiles. +map+ is the grid showing when the program starts. +maps+ is every
      # grid this background can be handed (the first of them being +map+), for a background
      # declared with several — a room per map, a floor per map — and empty for one declared
      # with a single map, which can never change. See ShowMap.
      #
      # +scene+ is the game state this belongs to, where it was declared inside one, and
      # nil for scenery every screen shows. It carries the same fact an Object's +scene+
      # does and for the same reason: a target with a finite number of places to put a
      # layer needs to know which layers are wanted at the same time, and two scenes that
      # take turns never are. See IR::Stacking#screenfuls.
      #
      # +palettes+ is every list of colours this background's tiles were drawn from, each once,
      # and +recolors+ the other ways they can be drawn, in the order BackgroundColors counts
      # them: each one a list for every entry of +palettes+, at the same place, which that
      # list's tiles are then drawn from instead. Both are empty for a background only ever
      # drawn in its own colours. A tile keeps its own places whichever list it reads, the
      # way Object's operand of the same name works for one picture. +palette_names+ is the
      # name each of +palettes+ was declared under, at the same place, nil where its tiles were
      # given the colours themselves: two lists named apart are two lists even when they hold
      # the same colours, so a tile finds its own by #drawn_lists.
      #
      # +choice+ names the variables that hold which of +maps+ is showing, empty where there is
      # only one. A background that belongs to a scene is put up as declared each time that
      # scene takes over, so every one of them goes back to 0, the first map, at that moment:
      # left alone they would name the map chosen on the last visit while the cells hold the
      # first, and choosing that map again would be taken as already done.
      #
      # +sets+, on a background whose maps draw from more than one SET of tiles, names each
      # set; +set_starts+ is where each one's tiles begin in +tiles+, and +map_sets+ gives which
      # set each of +maps+ draws from. A map's cells only ever name tiles of its own set. A
      # target that has room for only one set at a time brings a map's set in with the map;
      # one that draws every tile by name needs none of this. All three are absent on a
      # background drawn from one set.
      class Background
        include Node
        kind :background
        category :draw
        # +bar_top+ makes it a status bar: fixed to the screen from that row down to the bottom,
        # in front of every other background and behind every sprite, never scrolled (see
        # PlaceBar for how it moves). Absent on every other background.
        #
        # +above_row+ shows it only on the rows of the screen above that row. Below it the background
        # is not drawn at all and what is behind shows. Absent on every other background.
        #
        # +alone+, on a background with +above_row+, shows it alone above that row: no other
        # background is drawn there, so its see-through pixels show the backdrop, and the sprites
        # are drawn there as the stack puts them. Absent on every other background.
        #
        # +hides_sprites+, on a background with +alone+, keeps the sprites out above that row too:
        # there the picture is that background over the backdrop and nothing else. Absent on every
        # other background.
        #
        # +boxed+, on a background the game holds to a box (BoxBackground), names the variable that
        # holds whether it is held to one now. It goes back to 0, shown everywhere, as the scene the
        # background belongs to takes over, as +choice+ does. Absent on every other background.
        #
        # +written_size+, on a background whose maps were given empty cells to cover a wider
        # screen, is the columns and rows they were written with: no cell past them ever holds a
        # tile. A console can keep its copy of the map that small, so long as it comes round where
        # the padded map does. Absent on every other background.
        #
        # +follows+, on a background drawn with a list of colours the game changes (ColorList),
        # names that list. Its +recolors+ are then the sets the list can hold, counted as the list
        # counts them, and its colours are what the list holds: a target whose backgrounds and
        # sprites read one table of colours can draw it from the list's own place in that table.
        # Absent on every other background.
        #
        # +follows_each+, on a background drawn with several lists the game changes, names for each
        # of +palettes+, at the same place, the ColorList its tiles show the colours of, nil where
        # they stay as drawn. Such a background has no +recolors+ and no number of its own: a tile
        # drawn from a followed list shows what that list holds now, each list counted by its own
        # number, and changes when the list is told what to hold (ColorListHolds), as a sprite
        # drawn with it does. Sets of every pair of lists would multiply with each list added, so
        # none are kept. Absent on every other background.
        operands name: :name, tiles: :list, map: :list, maps: :list, choice: :list, tile_w: :int,
                 tile_h: :int, layer: :name, scene: :name, affine: :flag, recolors: :list, palettes: :list,
                 palette_names: :list, sets: :list, set_starts: :list, map_sets: :list, bar_top: :int,
                 above_row: :int, alone: :flag, hides_sprites: :flag, boxed: :name, follows: :name, follows_each: :list, from_file: :file_backgrounds,
                 in_front: :list, first_color_solid: :flag, shares_colors_with: :name, bar_moved: :flag,
                 keeps_place_at_wait: :flag, written_size: :list,
                 of_scene_class: :flag
        accesses framework_reads: :places_of_scenery

        # +in_front+, on a background some of whose cells are drawn in front of the sprites (a
        # background from the data pack told `cells_in_front: true`), lists the numbers of its
        # +tiles+ drawn so: a cell showing one of them hides every sprite under its drawn pixels,
        # and the other cells of every background too, as a console that keeps a priority bit in
        # each cell of its map draws it (the Genesis, the Super Nintendo). Being in front is the
        # tile's, not the cell's, so writing a cell (`set_tile`, `set_cell`) brings its tile's place
        # with it. Read from the start file (+from_file+), the cells' own tiles are known only as
        # it is read, and the reader adds those in front. Absent on every other background, which
        # draws all its cells behind the sprites; present and empty on one that asked and has none.
        #
        # +first_color_solid+ is true on a background from the data pack told `first_color_solid: true`:
        # each bank's first colour is its own colour 0, shown wherever a tile's place 0 is, as a Game
        # Boy Color's background palette does, so its tiles' pictures carry the same flag
        # (Nodes::Bitmap). A console whose colour 0 is see-through refuses it
        # (Console::Questions). Absent on every other background.

        # +bar_moved+ is true on a status bar the game moves (`move_to`) or has cover the sprites,
        # which goes up at the row the game keeps for it rather than the one it was declared with
        # (IR::SceneHandover#writes_on_put_up). Absent on every other background.

        # +of_scene_class+ is true on a background a scene class declares, whose name the game holds
        # before the scene first runs (DownSceneChanges). Absent on every other background.
        #
        # +keeps_place_at_wait+ is true on a background the game moves that can go up once the game
        # loop runs (IR::SceneHandover#names_put_up_after_setup), on a console whose picture shows
        # the pass before: the place it had at the last wait is kept (.scroll_at_wait_vars,
        # .bar_top_at_wait_var), and it goes up there. Absent on every other background.

        # +shares_colors_with+, on a background told `shares_colors_with:`, names the background it
        # takes the number of: its steps are that one's, kept for the lists its own tiles are drawn
        # from, and the two change together. Absent on every other background.

        # How alone it is shown above its row, as the number a runtime keeps it by: with the other
        # backgrounds, alone with the sprites (+alone+), or alone without them (+hides_sprites+).
        SHOWN_WITH_OTHERS = 0
        SHOWN_ALONE = 1
        SHOWN_WITHOUT_SPRITES = 2

        def shown_above_row
          return SHOWN_WITHOUT_SPRITES if hides_sprites

          alone ? SHOWN_ALONE : SHOWN_WITH_OTHERS
        end

        # Whether it asked for cells in front of the sprites (see +in_front+), whether it has any yet or not.
        def cells_in_front? = !in_front.nil?

        # Whether it follows several lists the game changes (see +follows_each+).
        def follows_several? = !follows_each.nil? && !follows_each.empty?

        # The lists it follows where it follows several, each once.
        def lists_followed = follows_several? ? follows_each.compact : []

        # The list a tile drawn from +drawn+ (its name and colours) follows, where the background
        # follows several, or nil for a tile that stays as drawn.
        def list_followed_by(drawn)
          return nil unless follows_several?

          at = drawn_lists.index(recolored_list_of(drawn))
          at && follows_each[at]
        end

        # +from_file+ is where in the file the program is handed as it starts (StartFile) this
        # background's map, tiles and colours are, or absent for one the program holds: a
        # StartFile::Background for each of its +sets+, in their order, or one for a background of
        # one set. Its +tiles+ are then a tile for each bank of colours of each set, its maps name
        # the set's first in every cell, and each of its +palettes+ holds a marker for each colour
        # of a bank (StartFile, "MARKERS"): the size and the lists' names are true, and nothing
        # else of them is.

        # What a build for a computer keeps for the maps read from the file: the slot's tiles as
        # places and a table of colours for each bank, for the records drawn from the same art
        # together (StartFile.cell_tile_pools), in the order of their first sets.
        def cell_tile_pools = StartFile.cell_tile_pools(from_file)

        # How many of the background's tiles hold the tables of colours of the maps read from the
        # file, all the sets together. They follow the tiles the program holds, and are written
        # again for each set of colours, as every tile of the background is.
        def tiles_drawn_from_file = cell_tile_pools.sum(&:tables)

        # How many tiles of places the maps read from the file keep, all the sets together: each
        # tile of each pool's slot once, whatever colours it is drawn in.
        def places_from_file = cell_tile_pools.sum(&:places)

        # Where each pool of #cell_tile_pools has its first table among the background's tiles:
        # after the tiles the program holds, and after every earlier pool's.
        def first_tiles_of_pools = running_starts(tiles.length, cell_tile_pools.map(&:tables))

        # Where each pool's first tile of places is among the tiles of places (#places_from_file).
        def first_places_of_pools = running_starts(0, cell_tile_pools.map(&:places))

        # Where the tables each record of +from_file+ draws from start among the background's tiles:
        # its pool's first (#first_tiles_of_pools).
        def first_tiles_from_file
          firsts = first_tiles_of_pools
          pools = cell_tile_pools
          from_file.each_index.map { |set| firsts.fetch(pools.index { |pool| pool.sets.include?(set) }) }
        end

        # The start of each of +sizes+ laid one after another from +first+.
        private def running_starts(first, sizes)
          sizes.each_with_object([]) do |size, starts|
            starts << first
            first += size
          end
        end

        # Each of +palettes+ as a tile drawn from it gives which list it was drawn from
        # (Bitmap#list_drawn_from): its name and its colours.
        def drawn_lists = palettes.each_with_index.map { |colors, at| [palette_names&.at(at), colors] }

        # Which of #drawn_lists is drawn with the list it +follows+: the only one, or, beside other
        # lists, the one of that name (every other stays as drawn). nil on a background that follows none.
        def followed_list_index
          return nil unless follows

          palettes.one? ? 0 : palette_names.index(follows)
        end

        # Which of #drawn_lists a tile drawn from +drawn+ (its name and colours) takes its other
        # colours from: its own, or — for a tile given the colours themselves, beside tiles given
        # the list by name — the list of the layer that holds them.
        def recolored_list_of(drawn) = drawn_lists.include?(drawn) ? drawn : drawn_lists.find { |_, colors| colors == drawn.last }

        # Each list a tile can be drawn from to the list it is drawn with at step +step+ of
        # +recolors+, a tile given the colours themselves included (#recolored_list_of).
        def list_swaps(step) = swaps_drawing_with(recolors.fetch(step))

        # The same for a background that follows several lists (+follows_each+): each list a tile
        # can be drawn from to what the list it follows holds now, +held+ giving that by the
        # followed list's name, and to its own colours where it follows none.
        def followed_list_swaps(held)
          swaps_drawing_with(follows_each.each_with_index.map { |list, at| list ? held.fetch(list) : palettes.fetch(at) })
        end

        # Each list a tile can be drawn from to the one of +lists+ at its place in #drawn_lists.
        def swaps_drawing_with(lists)
          swaps = drawn_lists.zip(lists).to_h
          drawn_lists.each { |_, colors| swaps[[nil, colors]] ||= swaps[recolored_list_of([nil, colors])] }
          swaps
        end

        # The variable that holds which of a background's sets is in place now, one a target
        # with room for a single set keeps. Named here so every part of the program that resets
        # it as a scene takes over names the same one.
        def self.set_var(name) = :"__bg_#{name}_set"

        # The variable that holds which of a background's maps is really in its cells, written as the gap
        # between frames hands a map over: the second of +choice+, after the one the game sets.
        def self.map_in_cells_var(name) = :"__bg_#{name}_live"

        # The variable that holds which list of colours a background told `draw_with` is really
        # drawn with now, written in the gap between frames (BackgroundColors).
        def self.live_colors_var(name) = :"__bg_#{name}_live_colors"

        # Where the list in force is kept by a lowering that writes it there for itself.
        def self.colors_at_var(name) = :"__bg_#{name}_colors_at"

        # For a background brought into view a strip at a time (see #streams?): which map the
        # cells around the view are copied from, and whether they hold it yet — 0 until they
        # are, which asks a target that copies strips for the whole view again. Only such a
        # target reads them.
        def self.stream_vars(name) = [:"__bg_#{name}_streamed", :"__bg_#{name}_filled"]

        # The two variables a background's scroll position is kept in, x then y, in pixels.
        def self.scroll_vars(name) = [:"__bg_#{name}_sx", :"__bg_#{name}_sy"]

        def several_sets? = !sets.nil? && !sets.empty?

        # Which tiles of +tiles+ belong to set number +set+.
        def set_tiles(set) = (set_starts[set]...(set_starts[set + 1] || tiles.length))

        # Every map this background can show: +maps+, or +map+ alone where there is one.
        def every_map = maps.nil? || maps.empty? ? [map] : maps

        # Whether its maps are brought into view a strip at a time (see IR::TileMap.streams?).
        def streams? = TileMap.streams?(every_map)

        # Whether it is a status bar (see +bar_top+).
        def bar? = !bar_top.nil?

        # Whether it is shown on some rows of the screen and not the rest: a status bar, or a
        # background kept above a row (+above_row+).
        def held_to_rows? = bar? || !above_row.nil?

        # The variable a status bar's top row is kept in, which the gap between frames shows.
        def self.bar_top_var(name) = :"__bar_#{name}_top"
        def self.bar_covers_var(name) = :"__bar_#{name}_covers"

        # The variables a background's scroll, x then y, and a status bar's top row are copied into
        # as a wait ends (+keeps_place_at_wait+).
        def self.scroll_at_wait_vars(name) = [:"__bg_#{name}_wait_x", :"__bg_#{name}_wait_y"]
        def self.bar_top_at_wait_var(name) = :"__bar_#{name}_wait_top"

        # Every variable the place of the background +name+ is read from as it goes up.
        def self.place_vars(name)
          [*scroll_vars(name), bar_top_var(name), *scroll_at_wait_vars(name), bar_top_at_wait_var(name), NOT_WAITED_VAR]
        end

        # The variables of this background that go back as its scene takes the screen: which map
        # it shows, and whether it is held to a box.
        def numbers_of_its_own = [*choice, boxed].compact

        # Holds 1 from power on until the first wait ends, and nought from then on: whether those
        # copies still hold nothing.
        NOT_WAITED_VAR = :__not_waited

        # Is +var+ one of those copies, or the number that says whether they hold anything?
        def self.at_wait_var?(var) = var == NOT_WAITED_VAR || var.to_s.match?(/\A__(bg|bar)_.+_wait_(x|y|top)\z/)

        # The variables a box a background is held to is kept in: its left, top, width and height
        # in pixels, then whether it is held to the box at all (0 shows it everywhere).
        def self.box_vars(name) = %i[x y w h held].map { |part| :"__bg_#{name}_box_#{part}" }
      end

      # A background shown only inside a BOX on the screen, +x+ and +y+ its top-left corner and
      # +width+ and +height+ its size, in pixels; each may be worked out as the program runs.
      # Outside the box the background is not drawn at all, and what is behind it shows. Sprites
      # are not held to it. A box past the screen's edges is the part of it on the screen, and a
      # width or height of 0 or less shows the background nowhere. +held+ of 0 shows it everywhere
      # again, the box set aside.
      #
      # Written in the gap between frames, as a scroll is, so the picture shows it from the frame
      # after. Telling a background that is not up changes nothing.
      #
      # +whole+ marks a background whose box is only ever all or nothing (`hide` and `show`): held,
      # it is a box with nothing in it, so the background shows nowhere; not held, everywhere. A
      # target whose display switches a whole layer off can do that in place of a box. Absent on
      # a background the game also holds to a box of some size (`show_only_inside`).
      class BoxBackground
        include Node
        kind :box_background
        category :draw
        operands name: :name, x: :value, y: :value, width: :value, height: :value, held: :value, whole: :flag
        accesses_nothing

        # Whether it can hold the background to a box of some size: not whole, and not a line
        # that only ever shows it everywhere (+held+ 0, written in the program).
        def in_part? = !whole && !shows_everywhere?

        # Whether it can hide the whole background (see +whole+).
        def hides_whole? = whole && !shows_everywhere?

        def shows_everywhere? = held.kind == :int && held.value.zero?
      end

      # Where a status bar's top is, in screen rows: the bar covers the screen from there to the
      # bottom. A row past the bottom puts the whole bar out of view, and one above the top is
      # the top. Written in the gap between frames, as a scroll is, so the picture shows it from
      # the frame after; until a bar is first placed after it is put up, it shows at the row it
      # was declared with. Placing a background that is not a status bar changes nothing.
      #
      # +covers+, in a game that asks for it, is whether the bar hides the sprites from its top down
      # (nought shows them), written in the same gap; nil is a bar nobody told, which shows them.
      class PlaceBar
        include Node
        kind :place_bar
        category :draw
        operands name: :name, top: :value, covers: :maybe_value
        accesses_nothing
      end

      # A background's tiles all draw from a different list of colours — the whole layer at
      # once, where an Object's +recolor+ does it for one picture. +which+ counts from 0
      # through the lists the background was given, and may be worked out as the program
      # runs; a number naming none of them is the background's own colours.
      #
      # Every pixel keeps the place it was drawn at and only the colour that place shows
      # changes, which is what lets one set of tiles be a dozen times of day.
      class BackgroundColors
        include Node
        kind :background_colors
        category :draw
        # +beside+, on the write for a background that shares another's colours
        # (Background#shares_colors_with), is that background's name: its own write comes right
        # before this one, of the same number, under one test.
        operands name: :name, which: :value, beside: :name
        accesses_nothing
      end

      # A background's cells all become one of its other maps — a whole room at once, where
      # SetTile changes one cell. +which+ counts from 0 through the maps the background was
      # declared with, and may be worked out as the program runs. The cells become the map
      # exactly as it was declared, so anything SetTile had changed in them is gone.
      #
      # A copy the builder puts at a frame boundary carries +asked_from+, the routines of the lines
      # that asked for it (nil among them for the game's own lines), so a lowering can tell whether
      # it can run while the background's scene is down (SceneHandover#change_can_run_while_down?).
      class ShowMap
        include Node
        kind :show_map
        category :draw
        operands name: :name, which: :value, asked_from: :list
        accesses_nothing
      end

      # Every cell change held since the last one of these, shown now, together and in the order
      # they were made (see SetTile's +held+). The builder puts one at each frame boundary of a
      # game with a background declared `held: true`, among the boundary's other writes, so a
      # pass's changes all appear on one frame.
      #
      # The changes wait in one queue for the whole program, of at most +cells+ changes. A change
      # made with the queue full shows every change waiting first, there and then, and then waits
      # itself: so past +cells+ changes in a pass, the first +cells+ show on the frame being drawn.
      # A background put up (as declared, by its scene or at power-on) forgets the changes still
      # waiting for it, since the cells they were made to are gone; the changes waiting for every
      # other background are kept, in order.
      class ShowHeldTiles
        include Node
        kind :show_held_tiles
        category :draw
        operands cells: :int
        accesses_nothing

        # How many changes the queue holds: a whole 32 by 32 map's worth, a cell each. A pass
        # that changes more than that is changing a whole map, which is what show_map is for.
        MOST_CELLS = 1024
      end

      # A run of tiles whose pixels come from a list the game owns, rather than from a
      # picture fixed while the program is built. +tiles+ names them in order — a background's
      # map names them like any other tile — and +list+ is where their pixels are kept: tile k
      # is the 32 bytes from k × 32, each byte two pixels, the left one in the low four bits,
      # each of those a place in +colors+ (place 0 is see-through). The tiles start
      # see-through and show what the list holds only after a CopyTiles.
      #
      # A run can instead be one picture a sprite shows: +picture+ names it, +width+ and
      # +height+ are its size in pixels, and its tiles are the list's 32-byte runs taken left
      # to right and then top to bottom — the order a sprite's tiles are kept in. +tiles+ is
      # empty for one of those, and +picture+ nil for a run a background shows.
      class TileRun
        include Node
        kind :tile_run
        declaration!
        category :data
        operands name: :name, list: :name, tiles: :list, colors: :list, picture: :name, width: :int,
                 height: :int, colors_name: :name, console_format: :flag, held_in: :name, tile_side: :int,
                 first_color_solid: :flag
        accesses_nothing

        # +first_color_solid+ is true for a run whose tiles a background told
        # `first_color_solid: true` draws: place 0 shows the first colour of the run's list, not
        # what is behind the tile. Absent on every other run.

        # A run of `tile_pictures` names the table its list only ever copies from, in +held_in+. A
        # console that can read that table with its copying engine is free to take the bytes from
        # there rather than through the list (see GBA::BackgroundDrawing#emit_copy_painted_run).

        # How many 8×8 squares its list keeps for one tile: one, or four for a tile of +tile_side+
        # 16, left to right and then down.
        def squares_per_tile = (tile_side / 8)**2

        # The list of colours its tiles are drawn from, as a background's recolouring keeps them
        # apart (Assets::Image#list_drawn_from).
        def list_drawn_from = [colors_name, colors]
      end

      # Show a TileRun's list on its tiles: every tile of the run takes the pixels its bytes
      # of the list hold now. Where a program is paced by frames this sits in the gap between
      # them, so a picture is never seen half copied.
      class CopyTiles
        include Node
        kind :copy_tiles
        category :draw
        operands name: :name
        accesses reads_lists: :list_of_run

        # Whether it copies a background's tiles, and not a sprite's picture.
        def copies_background_tiles?
          root.asked_of_program([:copies_background_tiles, name]) do
            root.walk.any? { |node| node.kind == :tile_run && !node.picture && node.name == name }
          end
        end

        def list_of_run
          root.asked_of_program([:list_of_run, name]) do
            root.walk.select { |node| node.kind == :tile_run && node.name == name }.map(&:list)
          end
        end
      end

      # Copy every run in +runs+ whose list the game marked moved, as one step. Which runs those
      # are is kept as bits of the variables in +masks+: run number +i+ is bit
      # +i % RUNS_PER_MASK+ of +masks[i / RUNS_PER_MASK]+. Thirty to a variable, so a mask
      # never reaches the sign bit. The bits are only read here; clearing them is the program's.
      class CopyOwedTiles
        include Node
        kind :copy_owed_tiles
        category :draw
        operands runs: :list, masks: :list
        accesses reads: :masks, reads_lists: :lists_of_runs

        # Whether a run it copies is a background's tiles, and not a sprite's picture.
        def copies_background_tiles?
          root.asked_of_program([:copies_background_tiles, runs]) do
            root.walk.any? { |node| node.kind == :tile_run && !node.picture && runs.include?(node.name) }
          end
        end

        def lists_of_runs
          root.asked_of_program([:lists_of_runs, runs]) do
            root.walk.select { |node| node.kind == :tile_run && runs.include?(node.name) }.map(&:list)
          end
        end

        RUNS_PER_MASK = 30
      end

      # A set of sprite tiles the game rewrites as it runs: +count+ tiles of 8×8, drawn from
      # +colors+ by place (place 0 see-through), each see-through until the game first loads it.
      # No sprite shows the set itself. Its poses (TilePose) each draw some of its tiles, so a
      # tile loaded again changes every pose that draws it, and a pose costs no tiles of its own.
      class SpriteTiles
        include Node
        kind :sprite_tiles
        declaration!
        category :data
        operands name: :name, count: :int, colors: :list, colors_name: :name
        accesses_nothing

        # The list of colours its tiles are drawn from, as a sprite's recolouring keeps them
        # apart (Assets::Image#list_drawn_from).
        def list_drawn_from = [colors_name, colors]
      end

      # A picture a sprite shows, made of tiles of a SpriteTiles SET: +pieces+ are each
      # [dx, dy, tile], the set's tile +tile+ with its top left at (dx, dy) in the picture, on
      # the picture's 8-pixel grid. Places no piece covers are see-through. The picture is
      # +width+ by +height+, as far as its pieces reach. It shows what the set's tiles hold
      # now, so it has no pixels of its own.
      #
      # +from_file+ is where in the file the program is handed as it starts (StartFile) the frame
      # is whose pieces these are (a StartFile::TilePose), for a pose of one of the original's
      # frames built with its pack left out; +pieces+ are stand-ins until then. Absent on every
      # other pose.
      class TilePose
        include Node
        kind :tile_pose
        declaration!
        category :data
        operands name: :name, tiles: :name, pieces: :list, width: :int, height: :int, from_file: :file_tile_pose
        accesses_nothing
      end

      # Load +count+ tiles of a SpriteTiles set from the cartridge: tiles +to+ onwards of the set
      # +name+ take the pixels of tiles +at+ onwards of the table +table+, whose bytes keep a
      # tile as painted tiles do (32 bytes: eight rows of four, two places a byte, the left one in
      # the low four bits). The tiles change where the load is written, so they are in the
      # picture of the pass that wrote it, as a painted run's `changed now: true` is: a console
      # whose picture memory cannot be written while it draws copies them in the gap after the
      # pass, before that picture is shown. A load that reaches past the end of the set or of the
      # table changes nothing.
      class LoadSpriteTiles
        include Node
        kind :load_sprite_tiles
        category :draw
        operands name: :name, table: :name, at: :value, to: :value, count: :int
        accesses_nothing

        # Bytes a tile of the table takes.
        TILE_BYTES = 32

        # The most loads one pass can make, on every build. A console whose picture memory cannot be
        # written while it draws copies a pass's loads in the short gap after it, which holds this
        # many; a pass that loads more stops the game, saying so (IR::Faults.too_many_sprite_tile_loads).
        MOST_IN_A_PASS = 8
      end

      # The per-frame write that turns and resizes an affine background as a whole (see
      # ScrollBackground, its sibling for plain panning). +angle+ is degrees clockwise,
      # +scale+ is in Build::SCALE_ONE-ths (1.0 = drawn size) — the same units a hardware
      # sprite's rotation/scale carry, so both go through the shared {IR::Affine} rules.
      #
      # +around_x+/+around_y+ are the point the picture turns around, in screen pixels —
      # the one place that stays still while the rest swings or grows about it, and the
      # place the same point of the picture keeps landing on. The middle of the screen
      # unless the program sets another. They are settled while the program is written
      # rather than worked out as it runs, so they are plain numbers on the statement.
      #
      # +map_x+/+map_y+ are the point of the background's own map, in its pixels from its top
      # left, that sits at that point of the screen at every size and angle. They are the same
      # two numbers as +around_x+/+around_y+ unless the program names a point of the map: the
      # map then hangs from the screen's corner, and upright at its drawn size it lies as a
      # background that does not turn lies.
      class AffineBackground
        include Node
        kind :affine_background
        category :draw
        operands name: :name, angle: :value, scale: :value,
                 around_x: :int, around_y: :int, map_x: :int, map_y: :int
        accesses_nothing

        # How far the map is moved from the screen's corner, in pixels each way: nothing, unless
        # the program named the point of the map at the pivot.
        def map_shift = [map_x - around_x, map_y - around_y]
      end

      # One cell of a declared background becomes a different tile, while the game runs —
      # a door opening, a pot breaking, a wall a bomb took out. +col+ and +row+ are cell
      # coordinates and may be worked out as the game runs; +tile+ is which of the
      # background's own tiles goes there, settled while the program is written. +now+ asks for
      # the change on the frame being drawn, on the rows still to come, and changes nothing about
      # what the program means: a console showing every pass whole shows the cell the same.
      # +held+ keeps the change for the next ShowHeldTiles instead, for a background declared
      # `held: true`: its cell shows on the frame every other change of the pass shows on.
      #
      # A tile picked as the program runs is +picked_by+, a number it works out, and +picks+, the
      # tiles that number can stand for: entry 0 is the tile for the number +picks_from+, entry 1
      # for the one after, and so on, each one of the background's own tiles as +tile+ is. A
      # number before the first entry or past the last, or one whose entry is nil, stands for no
      # tile, and the cell is left alone. Such a node has no +tile+. This is how a game writes
      # text from numbers it reads: which tiles there are is settled while the program is
      # written, so a backend can keep the list as a table and index it.
      #
      # Must be a number a backend can read more than once: a backend with no table of its own
      # tests +picked_by+ against each entry (PickedTile.tests), so the builder hands it a variable,
      # or a number that reads the same each time (Background#read_again_alike?).
      class SetTile
        include Node
        kind :set_tile
        category :draw
        operands name: :name, col: :value, row: :value, tile: :int, now: :flag, held: :flag,
                 picked_by: :maybe_value, picks_from: :int, picks: :list
        accesses_nothing

        # Whether the tile is picked as the program runs (+picked_by+), not written in it (+tile+).
        def picked? = !picked_by.nil?

        # Every tile this step can put in its cell. A tile of nil is the empty cell.
        def tiles_named = picked? ? picks.compact.uniq : [tile]
      end

      # A block of cells of a declared background changed at once: +across+ by +down+ cells from
      # +col+ and +row+ each take the one tile SetTile's +tile+ or +picked_by+ names, or with
      # +restore+ go back to the tile the background's map was declared with there. A speech box
      # opening is a few of these, and closing it one. Each operand is a variable, read once.
      #
      # Its children are the same change written a cell at a time: two counted loops of SetTile,
      # the place's cells in rows, any cell off the map left alone as SetTile leaves it, and the
      # loops' own variables set back to nought at the end. A map given empty cells to cover a wider
      # screen is still the size it was written (Background#written_size): a cell past that is off
      # the map too. That is what the block means, and what a backend with no way of its own plays.
      # A console whose games write a block of cells into
      # video memory with one command in the blank does that instead, so a block costs the pass a
      # few words noted, not a test and a note for every cell (Genesis::Lowering::Picture#emit_set_tile_block).
      #
      # A block put back on a background read from the start file has no children, since the build
      # does not hold that map: only the builds that read such a file meet one, and each puts the
      # cells back from the map it read (Reference#exec_set_tile_block, which puts back every block
      # that way, and Computer::Picture#lower_set_tile_block).
      class SetTileBlock
        include Node
        kind :set_tile_block
        category :draw
        operands name: :name, col: :value, row: :value, across: :value, down: :value, tile: :int,
                 picked_by: :maybe_value, picks_from: :int, picks: :list, restore: :flag
        accesses_nothing

        # Whether the tile is picked as the program runs, as SetTile#picked? says.
        def picked? = !picked_by.nil?
      end

      class BackingBuffer
        include Node
        kind :backing_buffer
        declaration!
        category :data
        operands name: :name, width: :int, height: :int, restored_only_after_save: :flag
        accesses_nothing
      end

      class Beep
        include Node
        kind :beep
        category :sound
        operands tone: :tone, duty: :option, decay: :option, volume: :int
        accesses_nothing
      end

      class Binop
        include Node
        kind :binop
        category :value
        # +reads_inside+ is set only by the plain Ruby compiler, on an `and` or `or` it joined, and
        # says it found every list item read below to lie inside its list. A console may then leave
        # the right side unread when the left side decides the test
        # (Unchanging.right_side_skippable?).
        operands op: :option, lhs: :value, rhs: :value, reads_inside: :flag
        accesses_nothing
      end

      # Every bit of a number turned the other way — a 1 where there was a 0 and a 0
      # where there was a 1. Its own kind rather than an operator because it takes one
      # operand, exactly as +neg+ does.
      class BitNot
        include Node
        kind :bit_not
        category :value
        operands operand: :value
        accesses_nothing
      end

      # How far a number is from nought: the number, or the number the other way round when
      # it is below nought. A new number — the +abs+ statement changes a variable instead.
      class Absolute
        include Node
        kind :absolute
        category :value
        operands operand: :value
        accesses_nothing
      end

      # A number held inside a range: +min+ when it is below it, +max+ when it is above it,
      # and itself in between. A new number — the +clamp+ statement changes a variable instead.
      class Clamped
        include Node
        kind :clamped
        category :value
        operands operand: :value, min: :value, max: :value
        accesses_nothing
      end

      class Bitmap
        include Node
        kind :bitmap
        declaration!
        category :data
        operands name: :name, width: :int, height: :int, pixels: :text, transparent: :int,
                 colors: :list, places: :text, colors_name: :name, pieces: :list, piece_groups: :list,
                 shading: :name, shading_places: :text, from_file: :file_picture, places_from_pack: :flag,
                 bank_places: :int, first_color_solid: :flag, declared_first_color_solid: :flag, shares: :list,
                 see_through_lines: :list
        accesses_nothing

        # +bank_places+ is, for a pose of the pieces of several banks of colours (Builder::PackPoses,
        # `banks:`), how many places one bank's list is: +colors+ is each bank's list after the
        # other, and each piece's places count into its own bank's part. Absent on every other picture.

        # +piece_groups+ is, for a picture of pieces made from bigger pieces, how many of +pieces+
        # each bigger piece was cut into, in their order (Assets::Image#piece_groups). Absent on
        # every other picture.

        # +places_from_pack+ is true for a picture whose places are a data pack slot's tiles, kept as the
        # original keeps them (Assets::Image#places_from_pack).
        #
        # +first_color_solid+ is true for a picture whose place 0 is a colour like any other, its list's
        # first, where a console draws place 0 see-through (Assets::Image#first_color_solid). Absent on
        # every other picture. +declared_first_color_solid+ is true where the game's own `image` was
        # told so (`first_color_solid: true`), not a background reading it from its pack.
        #
        # +shares+ is, for the picture of one pixel a see-through face of a place shows, the parts
        # in sixteenths [of the picture, of what is behind it] a face showing it is mixed by
        # (IR::SeeThrough). Absent on every other picture.
        # +see_through_lines+ is, for such a picture, the lines of the game whose faces ask for it
        # ("game.rb:12"), one each, which a console that cannot mix its amounts names.
        #
        # +from_file+ is where in the file the program is handed as it starts (StartFile) this
        # picture's colours and places are (a StartFile::Picture), or the frame of the original's
        # that is its pieces (a StartFile::Pose), for a picture read from there; it holds zeros
        # until then. Absent on every other picture.

        # The list of colours it was drawn from, as a background's recolouring keeps them apart
        # (Assets::Image#list_drawn_from).
        def list_drawn_from = [colors_name, colors]

        # A picture given as numbers into a shading's colours (Builder#image with +shading+) keeps
        # each pixel's number, two bytes a pixel, in +shading_places+: two numbers of one colour
        # that darken apart are told apart by it. A face lit by +shading+ darkens each pixel by
        # its own number's levels; nothing else reads them, and every other drawing draws +pixels+.
        #
        # The numbers, one a pixel, when +shading_name+ is the shading they count into; else nil.
        def places_in_shading(shading_name)
          shading_places&.unpack("v*") if shading && shading == shading_name
        end
      end

      # A picture drawn at a place. +written_as+ is the verb the author wrote where it was another
      # (`sprite`, `draw_text` in a font of pictures), so a message names that verb, as
      # DrawRectAt's does. No backend reads it.
      class Blit
        include Node
        kind :blit
        category :draw
        operands name: :name, x: :value, y: :value, written_as: :option
        accesses_nothing
      end

      class BlitPose
        include Node
        kind :blit_pose
        category :draw
        operands poses: :list, index: :value, x: :value, y: :value, written_as: :option
        accesses_nothing
      end

      class Call
        include Node
        kind :call
        category :control
        operands target: :name
        accesses_nothing

        def callees = [target]
      end

      # Call ONE of +targets+, picked by +which+ — a number counting from 0 through the list,
      # which may be worked out as the program runs. A number naming no routine in the list,
      # below 0 or past its end, calls nothing.
      #
      # Case's sibling, and the difference is what each costs. A case asks its values one at a
      # time, so a long one is a long run of questions; this goes straight to the routine the
      # number names, however many there are. That is what stepping a script wants: one of a
      # hundred and more handlers, picked by an instruction's number, several times a frame.
      class CallOneOf
        include Node
        kind :call_one_of
        category :control
        operands targets: :list, which: :value
        accesses_nothing

        def callees = targets
      end

      class Camera
        include Node
        kind :camera
        category :draw
        operands x: :value, y: :value
        accesses_nothing
      end

      class Case
        include Node
        kind :case
        category :control
        operands var: :name, clauses: :list
        accesses reads: :var, reads_lists: :lists_painted_from, framework_reads: %i[places_of_scenery amounts_of_see_through],
                 framework_writes: %i[numbers_put_back scene_number_noted]

        def callees = clauses.map(&:last)

        # Where a scene dispatch notes the number it read, for the frame's sprites to be placed
        # with (IR::Frames.note_name_at_dispatch).
        def scene_number_noted
          noted = root.asked_of_program(:numbers_noted_at_dispatch) do
            root.walk.select { |node| node.kind == :loop }.flat_map { |node| IR::Frames.numbers_noted_at_dispatch(node.children) }
          end
          IR::Frames.scene_dispatch?(self) && noted.include?(var) ? [IR::Frames.scene_read_name(var)] : []
        end

        # The scenes this dispatch has an arm for and its variable never holds the name of, or nil.
        # A lowering reads it to tell which scenes can be up together. No part of what the program
        # does, so it is not an operand.
        attr_accessor :unreached_scenes

        def copy = super.tap { |made| made.unreached_scenes = unreached_scenes }
      end

      class Chance
        include Node
        kind :chance
        category :value
        operands draw: :value, percent: :int
        accesses_nothing
      end

      class Clamp
        include Node
        kind :clamp
        category :var
        operands var: :name, min: :value, max: :value
        accesses reads: :var, writes: :var
      end

      # One reading of the date and time: +reading+ is one of IR::Clock::READINGS.
      class Clock
        include Node
        kind :clock
        category :value
        operands reading: :option
        accesses framework_reads: :clock_offsets

        def clock_offsets = IR::Clock::OFFSETS
      end

      # Set the clock to a date and time, each a value worked out as the game runs and already
      # held to the range IR::Clock::SET_RANGES gives it: kept as how far it is from the clock's
      # own (see IR::Clock::OFFSET_DAYS). With no clock it does nothing.
      class SetClock
        include Node
        kind :set_clock
        category :var
        operands year: :value, month: :value, day: :value, hour: :value, minute: :value, second: :value
        accesses framework_writes: :clock_offsets

        def clock_offsets = IR::Clock::OFFSETS
      end

      class ClearScreen
        include Node
        kind :clear_screen
        category :draw
        operands color: :color
        accesses_nothing
      end

      # A named list of colours that can be told to hold other colours as the program runs.
      # An Object names one in its +recolors+ where a plain list of colours would go, and is
      # then drawn in whatever the list holds at that moment — so one list dresses many
      # different things in turn.
      #
      # +colors+ is what it holds when the program starts, the see-through place first.
      # +recolors+ is every other set of colours it can be told to hold, in the order
      # ColorListHolds counts them. A list of colours nothing ever changes has no node at
      # all: an Object carries its colours outright.
      #
      # +backdrop_place+ means the colour shown wherever nothing is drawn follows this list: it is
      # the colour at that place of whatever set the list holds, changing as the list does
      # (ColorListHolds). Nil for a list the backdrop does not follow. The game's `screen` sets
      # the colour at that place of the declared set, which is what the backdrop is until the list
      # is told anything, and a scene arriving leaves the backdrop as the list has it
      # (SceneHandover#backdrop_follows_list?).
      class ColorList
        include Node
        kind :color_list
        declaration!
        category :data
        operands name: :name, colors: :list, recolors: :list, backdrop_place: :int
        accesses_nothing

        # A variable for a target that keeps the colours somewhere of its own and has to
        # put them back there — after it has rewritten that place for some other reason —
        # to record which set is in force. Nought is "nothing has been set yet"; what goes
        # there otherwise is that target's business alone. Named here so the program and
        # the target name the same one.
        def self.source_var(name) = :"__colors_#{name}_at"

        SHARED_PREFIX = "__shared_colors_"

        # The name of a list that lists a game declares are never in use together take turns in.
        # Several such lists are drawn through one of these, so they need one place between
        # them where each would have needed its own. +family+ counts the lists placed
        # together (one scene's, or the lists every scene draws with), and +number+ counts
        # within it.
        def self.shared_name(family, number) = :"#{SHARED_PREFIX}#{family}_#{number}"

        # Is +name+ one of those?
        def self.shared?(name) = name.to_s.start_with?(SHARED_PREFIX)

        # Which family the shared list +name+ belongs to.
        def self.shared_family(name) = name.to_s.delete_prefix(SHARED_PREFIX).split("_").first.to_i

        # For one of those: the set of lists, in the author's words, that needs the most of its
        # family at once — what to point at when they do not fit. Not part of what the program
        # does, so not an operand.
        attr_accessor :busiest_set
      end

      # A ColorList holds another set of colours from now on, and everything drawn with it
      # shows them. +which+ counts from 0 through the list's +recolors+ and may be worked out
      # as the program runs; a number naming none of them is the colours it was declared
      # with.
      class ColorListHolds
        include Node
        kind :color_list_holds
        category :draw
        operands name: :name, which: :value
        accesses_nothing
      end

      # A scene's sprite pictures in groups, only some of which are up at a time — a room's
      # things, where a scene is many rooms. +groups+ is each group's picture names, by its
      # number (nil for a number naming none); +together+ is each set of group numbers that can
      # be up at once, a group always being able to be up alone. A picture in no group is up the
      # whole time. +scene+ is the game state they belong to, nil for every screen's. A target
      # that keeps every picture in reach whatever is up needs none of this to draw.
      class PictureGroups
        include Node
        kind :picture_groups
        declaration!
        category :data
        operands name: :name, groups: :list, together: :list, scene: :name
        accesses_nothing

        # No group: what a slot of ShowPictureGroup holds before the game names one, and when it
        # names no group.
        NONE = -1

        # How many groups can be up at once: the biggest set +together+ names, or one.
        def slots = [*together.map(&:length), 1].max

        # The numbers of the groups holding +picture+.
        def groups_holding(picture) = groups.each_index.select { |number| groups[number]&.include?(picture) }

        # Does +number+ name a group?
        def names_group?(number) = number.between?(0, groups.length - 1) && !groups[number].nil?

        # Can the groups +numbers+ be up at once?
        def together?(numbers) = numbers.length < 2 || together.any? { |set| (numbers - set).empty? }
      end

      # One of a PictureGroups' slots holds group +which+ from now on, a number worked out as the
      # program runs; a number naming no group leaves nothing up in that slot. The groups up are
      # the ones the slots hold.
      class ShowPictureGroup
        include Node
        kind :show_picture_group
        category :draw
        operands name: :name, slot: :int, which: :value
        accesses_nothing
      end

      # Tables in groups, one group of which is loaded at a time — a level's data, where a game's data
      # is more than the console holds at once. +groups+ is each group's table names, by its number
      # (nil for a number naming none). A table in no group is there the whole time. A table may be
      # in more than one group of a set, and in one set only. A target that keeps every table in
      # reach whatever is loaded needs none of this to read them.
      class TableGroups
        include Node
        kind :table_groups
        declaration!
        category :data
        operands name: :name, groups: :list
        accesses_nothing

        # The numbers of the groups holding +table+.
        def groups_holding(table) = groups.each_index.select { |number| groups[number]&.include?(table) }

        # Does +number+ name a group?
        def names_group?(number) = number.between?(0, groups.length - 1) && !groups[number].nil?

        # Every table some group holds.
        def tables = groups.compact.flatten.uniq
      end

      # Group +which+ of the TableGroups +name+ is loaded from now on, in place of the one that was,
      # a number worked out as the program runs; a number naming no group leaves none loaded.
      class LoadTableGroup
        include Node
        kind :load_table_group
        category :data
        operands name: :name, which: :value
        accesses_nothing
      end

      class Copy
        include Node
        kind :copy
        category :var
        operands dest: :name, src: :name
        accesses reads: :src, writes: :dest
      end

      class Data
        include Node
        kind :data
        declaration!
        category :data
        operands name: :name, bytes: :text
        accesses_nothing
      end

      class DataByte
        include Node
        kind :data_byte
        category :value
        operands name: :name, index: :int
        accesses_nothing
      end

      class DefineSound
        include Node
        kind :define_sound
        declaration!
        category :sound
        operands name: :name, frequency: :int, duty: :option, decay: :option, volume: :int
        accesses_nothing

        # The sound this declares, as every backend plays it.
        def effect = VBlank::Audio::Sound::Effect.new(frequency: frequency, duty: duty, decay: decay, volume: volume)
      end

      class DivFix
        include Node
        kind :div_fix
        category :value
        operands lhs: :value, rhs: :value, fraction_bits: :int
        accesses_nothing
      end

      class DrawDigit
        include Node
        kind :draw_digit
        category :draw
        operands value: :value, x: :int, y: :int, color: :color, font: :name
        accesses_nothing
      end

      # A rectangle whose place and size are read as the program runs. +written_as+ is the verb the
      # author wrote where it was another (`fill_rect` given a number the game works out is drawn
      # as this), so a message names that verb (Messages::PlainWords.verb_written); nil for a
      # `draw_rect_at`. No backend reads it. It is an option, not a name: nothing in the program is
      # called this, so the walks that gather a program's variable and list names must not see it.
      class DrawRectAt
        include Node
        kind :draw_rect_at
        category :draw
        operands x: :value, y: :value, w: :value, h: :value, color: :color, written_as: :option
        accesses_nothing
      end

      # One column of a picture, stretched to a height the program works out. The whole of a
      # first-person view is this, done once per strip across the screen.
      #
      # +width+ is how many pixels across the strip is. A view whose strips are wider than a
      # pixel shows the same picture column at the same height in each of them, so the width
      # belongs here rather than in a loop the caller writes: one walk down the screen fills
      # the whole strip. It is a number settled while building, because a strip's width is a
      # property of the view rather than something a game works out per frame.
      class DrawColumnAt
        include Node
        kind :draw_column_at
        category :draw
        operands name: :name, slice: :value, x: :value, top: :value, height: :value, width: :int
        accesses_nothing
      end

      # A place made of flat faces, drawn as a viewer sees it. The place is data the program
      # declared (its points and faces, kept as tables) and the viewer is variables the game
      # changes, so drawing it is one statement here, and the work of drawing it is the
      # statements under it: they hand the viewer and the edges of the view to a routine the
      # program holds for the place, which turns each point to the viewer, finds where it lands
      # on the screen and fills each face with its picture (see IR::PlaceDrawing).
      #
      # A target that draws by working those sums out itself runs the children and nothing
      # else. A target whose hardware turns points and fills faces itself reads +place+ and
      # +viewer+ instead and leaves the children alone — that is why this is a kind of its own
      # and not a bare call.
      #
      # ## Drawing it another way
      #
      # The node holds everything those statements were worked out from, so a target that turns a
      # place's corners its own way can leave them out and draw from the operands. The place's
      # tables and lists are named from +place+ (PlaceDrawing.name_of), and the viewer's variables
      # from +viewer+.
      #
      #   +area+          the part of the screen the view covers, [left, top, width, height]
      #   +perspective+   how a picture is laid across a face that leans away; :none stretches it
      #                   straight between the corners
      #   +near+          how near a point may be, a fraction with sixteen bits; a face reaching
      #                   nearer is cut there
      #   +view_angle+    how wide the view is, in degrees across
      #   +both_sides+    whether a face is drawn from behind as well as from in front
      #   +lit+           whether this drawing's faces are lit by +shading+
      #   +fog+           [from, to, color], the fog the faces fade into (IR::Fog), or nil for none
      #   +faces+         a list of the faces to draw, in order, or nil for all of them in the
      #                   order the place declares them
      #   +window+        four values, the left, top, right and bottom the view is held to as the
      #                   game runs, or nil for the area drawing is held to
      #   +at+            three values, where the shape's middle stands, or nil for a shape drawn
      #                   where it was declared
      #   +facing+        the shape's own arrows, right, up and ahead, three values each, or nil
      #                   for arrows as declared
      #   +pictures+      the pictures the place's faces can show, in order
      #   +shading+       the shading the place's lit drawings fill with, or nil
      #   +point_lights+  the list of light the game adds to each point as it runs, or nil
      #   +faces_used+    for a place read from a data pack, the table whose one entry is how many
      #                   faces it has, or nil
      #   +in_run+        true where the shape's faces are kept to be drawn with other shapes',
      #                   farthest first (IR::PlaceRun), rather than filled by the line
      #   +slots+         the list of picture slots to read in place of the place's own, or nil
      #   +from_run+      true for a run drawing a shape it kept: the viewer is read from the
      #                   place's own variables, already moved into the shape's arrows
      #   +keeps+         true for a run keeping such a shape's faces to sort with others'
      #                   (IR::PlaceRun), rather than filling them
      #   +depth_points+  for +keeps+, the table of the four points each face takes its depth
      #                   from, or nil where each takes its own four
      #   +one_pixel_slots_from+
      #                   the number of the first slot from which every slot shows only pictures
      #                   of one pixel, and only those are written at a slot worked out as the
      #                   game runs (a copy whose shapes are lit as they turn,
      #                   DSL::RelitPlace); nil where no slot is so
      class DrawPlace
        include Node
        kind :draw_place
        category :draw
        operands place: :name, viewer: :name, area: :list, perspective: :option, near: :int, view_angle: :int,
                 both_sides: :flag, lit: :flag, faces: :name, window: :list, at: :list, facing: :list,
                 pictures: :list, shading: :name, point_lights: :name, faces_used: :name, in_run: :flag,
                 slots: :name, from_run: :flag, keeps: :flag, depth_points: :name, one_pixel_slots_from: :int,
                 fog: :list
        accesses_nothing

        # The view the place is drawn into (PlaceDrawing::View).
        def view
          PlaceDrawing::View.over(*area, degrees: view_angle, near: near, both_sides: both_sides,
                                         perspective: perspective, lit: lit)
        end

        # The stance's values are written twice: in +at+ and +facing+, and in the statements under
        # the node, which hand them to the place's routines. A walk of a node that still has its
        # statements reads each once, there, so no pass that weighs what a program reads counts one
        # twice. A node whose statements were taken off has them in the operands alone, and the walk
        # reads them there.
        private def walk_tree_afresh(&block)
          return super if children.empty?

          yield self
          children.each { |child| child.walk(&block) }
          (node_fields - %i[at facing]).each { |name| walk_attr(operand_named(name), &block) }
        end
      end

      # One face already on the screen, filled with a picture. Its corners are the first +count+
      # fours of list +corners+ (3 to 8 of them, in order round the face): where each lands on the
      # screen (x, y, in sixteenths of a pixel) and where it falls on the picture (u across, v
      # down, in picture pixels with sixteen fraction bits). The picture is number +picture+ of
      # +pictures+, held to the ends of that list, and repeats past its edges like wallpaper.
      # Nothing outside +left+, +top+, +right+ and +bottom+ (whole pixels, the right and bottom
      # ones not drawn) is touched. Every number but the list of pictures can be worked out as the
      # game runs.
      #
      # How the corners become pixels is written down once, in Reference#exec_fill_face, and
      # every target lands every pixel where that puts it.
      #
      # With +fog+, [from, to, color], each pixel also fades into the fog's color by how far ahead
      # it is, which the corners' one over their distance gives (IR::Fog, which says what is exact
      # and what a console may round).
      class FillFace
        include Node
        kind :fill_face
        category :draw
        operands pictures: :list, picture: :value, corners: :name, count: :value,
                 left: :value, top: :value, right: :value, bottom: :value, perspective: :value, shading: :name,
                 fog: :list
        accesses reads_lists: :corners

        # The most corners a face can have: four, each cut by the near limit into two.
        MOST_CORNERS = 8

        # How many numbers a corner is in the list: x, y, u, v, one over its distance (w, with
        # 26 bits of fraction), which only a picture in perspective or a fill with +fog+ reads, and
        # its light (0 for dark to LIGHTEST, with sixteen bits of fraction), which only a fill with
        # +shading+ reads.
        CORNER_NUMBERS = 6

        # The most light a corner can have: a hair under one whole, so the brightest level of a
        # shading is the last one.
        LIGHTEST = 0xFFFF

        # +perspective+ is how many pixels apart the place on the picture is worked out exactly
        # across a row: PERSPECTIVE_NONE for never (the picture is stretched straight between the
        # row's ends), 16, 8 or 1. Between, it steps straight. A stretch longer than SPLIT_PIXELS
        # is cut in two where the distance changes fast across it (Reference#stretch_ends).
        PERSPECTIVE_NONE = 0
        PERSPECTIVE_SPANS = Ractor.make_shareable({ none: PERSPECTIVE_NONE, every_16_pixels: 16, every_8_pixels: 8,
                                                    every_pixel: 1 })
        SPLIT_PIXELS = 8
        DEFAULT_PERSPECTIVE = :every_16_pixels # What `draw_place` draws with unless told

        # The edges nothing outside is drawn, [left, top, right, bottom].
        def edges = [left, top, right, bottom]
      end

      # A game's shading: what each colour becomes at each level of light, from the darkest level
      # to the brightest, as the game's own tables give. +colors+ are the game's colours (15-bit,
      # its palette), and each of +levels+ gives, for each of those colours by its place, the place
      # of the colour it becomes at that level. A colour not among +colors+ stays as it is.
      #
      # A face filled with a shading (FillFace's +shading+) is lit from its corners: each corner's
      # light, times how many levels there are, is stepped across the face like its place on the
      # picture, and each pixel's colour is looked up at the level its light has reached.
      class Shading
        include Node
        kind :shading
        declaration!
        category :data
        operands name: :name, colors: :list, levels: :list, from_file: :file_shading
        accesses_nothing

        # +from_file+ is where its colours and levels are in the file the program is handed as it
        # starts (StartFile::Shading), for a shading read from there; its +colors+ and +levels+ are
        # then zeros of their number. Absent on every other shading.

        # The level a light (0 to FillFace::LIGHTEST) times the levels has reached: its whole part.
        def self.level_of(shade) = shade >> 16

        # Where each colour stands in +colors+, as a Hash of colour to place: a colour listed twice
        # is at its first place, which every lowering and the palette agree on.
        def places
          places = {}
          colors.each_with_index { |color, place| places[color] ||= place }
          places
        end
      end

      # Words at a fixed place. +picked+ is a second colour and +showing+ the test that picks
      # it — the words are drawn in +picked+ while the test holds and in +color+ when it does
      # not. The words are one set however many colours they can be, so a backend paints them
      # once with the colour worked out first. Without +picked+, +showing+ is never read.
      # +written_as+ is the verb the author wrote where the words are another verb's (a `menu`'s
      # rows), as DrawRectAt's is.
      class DrawText
        include Node
        kind :draw_text
        category :draw
        operands text: :text, x: :int, y: :int, color: :color, font: :name, picked: :color, showing: :value,
                 written_as: :option
        accesses_nothing

        def drawn_colors = [color, picked].compact
      end

      class Else
        include Node
        kind :else
        part!
        category :control
        accesses_nothing
      end

      class EnableSound
        include Node
        kind :enable_sound
        category :sound
        accesses_nothing
      end

      class Every
        include Node
        kind :every
        category :control
        operands counter: :name, period: :int
        accesses reads: :counter, writes: :counter, framework_reads: :frame_step

        def frame_step = IR::Frames::STEP
      end

      # A fade toward black or white. +under+ places it in the stack; +reaches+ keeps it to one
      # part of the screen instead — :inside the rectangle +area+ holds, or :outside it — with
      # +area+ as [left, top, right, bottom] in screen pixels, already clipped to the screen,
      # the right and bottom one past the last column and row.
      #
      # +channel_direction+ makes +amount+ a number of the 31 steps a channel has, in place of a
      # percentage, and is which way they are counted: :by moves each of red, green and blue that
      # many toward +toward+, and :back_by
      # brings each that many back from +toward+ toward its own colour (`fade ..., by:`).
      class Fade
        include Node
        kind :fade
        category :draw
        operands toward: :option, amount: :value, under: :name, fraction_bits: :int, reaches: :option, area: :list,
                 channel_direction: :option
        # A fade that lifts hands the display back its see-through amounts.
        accesses framework_reads: :amounts_of_see_through
      end

      # No sprite is drawn on the next frame drawn after this pass, and on the frame after that
      # every one is drawn again as it would have been. Nothing about any sprite changes.
      class HideSprites
        include Node
        kind :hide_sprites
        category :draw
        accesses_nothing
      end

      # The player's hands shaken: a motor run for +frames+ frames, on or off on each by +pattern+'s
      # eight bits from the top, round again after the eighth. A rumble asked for while one runs takes its
      # place, and nought frames stops it. Felt only on a console whose cartridge has a motor
      # (Console::Description#rumbles).
      class Rumble
        include Node
        kind :rumble
        category :sound
        operands frames: :value, pattern: :value
        accesses_nothing
      end

      class FillRect
        include Node
        kind :fill_rect
        category :draw
        operands x: :int, y: :int, w: :int, h: :int, color: :color
        accesses_nothing
      end

      # A routine. +measure_holding+ is how a build that measures the game plays this routine's
      # scene while it measures it: a list of frames, each the buttons down on it, played round
      # and round. nil for a scene measured with nothing pressed, and for every routine that is
      # not a scene. Nothing the routine does depends on it, so no lowering reads it.
      #
      # +glyph_rows+ marks a routine whose body draws one letter of a font held in a table, in a
      # plain loop over rows and columns that any lowering can run. It lists, in this order, what a
      # lowering needs to draw the letter some quicker way and write that in place of the body:
      #
      # * the names of the variables holding the letter's code, its width, and the left and top
      #   of where it goes;
      # * the name of the table holding a row of bits for each row of each letter, letter after
      #   letter, a row's leftmost pixel the highest of its width's bits;
      # * how many rows a letter has, the colour it is drawn in, and how many entries the table has.
      #
      # The body still says what the routine does, and a lowering with no quicker way lowers it as
      # it is.
      class Func
        include Node
        kind :func
        declaration!
        category :control
        operands name: :name, fast: :flag, loads_first: :flag, on_chip: :flag, measure_holding: :list,
                 glyph_rows: :list, reentrant: :flag
        accesses_nothing
      end

      # A part of the picture that everything inside this stays within. Whatever the children
      # draw is cut off at these edges, exactly as it is cut off at the edges of the picture —
      # so the pixels outside are not merely covered up afterwards, they are never worked out.
      #
      # A program that shows one part of the picture over another — a strip of the world with a
      # panel of numbers under it — needs this to mark which part is which. Without it the world
      # is drawn over the whole picture and the panel painted on top, and everything under the
      # panel was worked out for nothing.
      #
      # The edges are settled while building. Where the parts of a picture are is a fact about
      # how a program is laid out, not something it works out as it goes.
      class Inside
        include Node
        kind :inside
        category :control
        operands x: :int, y: :int, w: :int, h: :int
        accesses_nothing
      end

      class Halt
        include Node
        kind :halt
        category :control
        # It places the frame's sprites first on a console that does so before the wait, running
        # the lines the game loop's own pass would (IR::Frames.loop_in_console_order): a drawn
        # order sorted into its lists, and each scene's number put back for those writes.
        accesses reads: IR::ANY, reads_lists: IR::ANY, writes_lists: :lists_sorted_to_place,
                 framework_writes: :scene_numbers_put_back

        def lists_sorted_to_place
          root.asked_of_program(:lists_sorted_to_place) do
            sorts = root.walk.select do |node|
              node.kind == :func && IR::Frames::BOUNDARY_ROUTINES.include?(Messages::MadeNames.read(node.name)&.first)
            end
            IR::Accesses.names(*sorts.flat_map { |sort| sort.walk.map(&:own_lists_written) })
          end
        end

        def scene_numbers_put_back
          root.asked_of_program(:scene_numbers_put_back) do
            numbers = root.walk.select { |node| node.kind == :case && IR::Frames.scene_dispatch?(node) }.map(&:var).uniq
            numbers.flat_map { |number| [number, IR::Frames.scene_read_name(number), IR::Frames.scene_held_name(number)] }
          end
        end
      end

      # The game stops here with +message+: an error raised as a line of the game runs, Ruby's own
      # or the game's `raise`, which ends the game on the pass that line runs. The build keeps the
      # text, and a cartridge keeps only the number #numbers gives it, which its reader turns back
      # into the text (#words), so the words read back are the words written on every lowering.
      class Stop
        include Node
        kind :stop
        category :control
        # +checked+ where it is a check of a number the game works out (a place in an Array), which most
        # lines of the kind never fail: a build does not warn of each.
        operands message: :text, checked: :flag, values: :numbers
        accesses_nothing

        # Where a number the game works out goes in a message, filled in as the game stops. The
        # interpreter fills each place with the number the line held (#filled). A cartridge keeps
        # only the message's number, so its reader reads the numbers from the variables the stop's
        # +values+ name (#words), and writes "(a number)" where it cannot (#without_numbers).
        PLACE = "\u0001"
        UNKNOWN_NUMBER = "(a number)"

        # The message of +node+ with each place filled by the next of +numbers+.
        def self.filled(message, numbers)
          pending = numbers.dup
          message.gsub(PLACE) { pending.shift.to_s }
        end

        # +message+ for a reader that has no numbers to put in it.
        def self.without_numbers(message) = message.gsub(PLACE, UNKNOWN_NUMBER)

        # The number each message a stop in +program+ gives is known by, in the order the program
        # first gives them: what a cartridge keeps for its reader to find the words by.
        def self.numbers(program)
          program.walk.select { |node| node.kind == :stop }.map(&:message).uniq.each_with_index.to_h
        end

        # The message numbered +number+ in +program+. +variables+ are the game's variables as a
        # stopped cartridge holds them, by name: a stop whose numbers are variables reads each from
        # there, and any other number reads "(a number)".
        def self.words(program, number, variables = {})
          message = numbers(program).key(number)
          return "the game stopped (#{number})" unless message

          names = number_variables(program, message)
          return without_numbers(message) unless names && names.all? { |name| variables.key?(name) }

          filled(message, names.map { |name| variables.fetch(name) })
        end

        # The names of the variables the first stop in +program+ with +message+ reads its numbers
        # from, or nil where one of them is not a variable.
        def self.number_variables(program, message)
          stop = program.walk.find { |node| node.kind == :stop && node.message == message }
          values = stop.values || []
          values.map(&:name) if values.all? { |value| value.kind == :var_ref }
        end
      end

      # How many players are connected now, at least 1: a player counts from the first time one of
      # their buttons is down (IR::Buttons.masks). A console that reads one controller answers 1.
      class PlayersConnected
        include Node
        kind :players_connected
        category :value
        accesses_nothing
      end

      # Which player this machine's person is, from 1: the one number that is different on each machine
      # of a match by design. The build lets it reach nothing but what is drawn
      # (Builder#drawing_for_local_player), so it can never make two machines play different games.
      # A machine that plays alone, and every console, answers 1.
      class LocalPlayer
        include Node
        kind :local_player
        category :value
        accesses_nothing
      end

      class Held
        include Node
        kind :held
        category :value
        operands button: :option, player: :player
        accesses_nothing
      end

      # How far a button is pulled, in percent (IR::Buttons::FULL_PULL all the way). A button that is
      # only up or down answers 0 or FULL_PULL, which is every button of every console's own pad: a
      # cartridge answers it as `held` times FULL_PULL (Build.pulled_as_held). Only a build for a
      # computer reads a gamepad's triggers part pulled.
      class Pulled
        include Node
        kind :pulled
        category :value
        operands button: :option, player: :player
        accesses_nothing
      end

      class If
        include Node
        kind :if
        category :control
        operands cond: :value, else: :branch
        accesses_nothing

        # :rub_out or :draw where this is one statement of the repaint of every sprite painted into
        # the picture, at a frame boundary (Builder::Sprites#finalize_sprite_repaints), and nil
        # otherwise. A backend that keeps watch on its picture can leave that repaint out where it
        # would give the picture that is there already: the whole screen is painted, nothing has
        # painted, kept or put back a patch since the last repaint of the whole screen, and each
        # sprite is where it was, showing the same picture.
        attr_accessor :sprite_repaint

        def copy = super.tap { |made| made.sprite_repaint = sprite_repaint }
      end

      class Int
        include Node
        kind :int
        category :value
        operands value: :int
        accesses_nothing
      end

      # The stack of layers a picture is built from, backmost first — and which of them
      # you can see through (+see_through+, a list of SeeThroughLayer). A screen shows at
      # most one of those at a time, so a game has one for each screen that wants one.
      # +shared+ lists runs of neighbouring names that share one level of depth, each back
      # to front (see IR::Stacking#depths).
      class Layers
        include Node
        kind :layers
        declaration!
        category :data
        operands names: :list, see_through: :list, shared: :list
        accesses_nothing
      end

      # One layer you can see through, and by how much: +shows+ is how much of the layer
      # itself shows and +behind+ how much of what is behind it, each 0 to 100. They need
      # not add to 100 — past it the mix is brighter than either side and stops at full
      # brightness, which is how a glow or a shaft of light looks.
      #
      # +split+ marks the one-number form, where the author gave how much of what is
      # behind shows and the layer takes the rest. The two forms round differently, so
      # it is carried rather than inferred: the rest is what is LEFT of a whole once the
      # far side is counted, where two amounts are each taken to the nearest step.
      #
      # The amounts are values rather than numbers, because a picture can go on changing
      # them — fog that thickens, water that gets murkier the deeper you swim. A number
      # settled while authoring is written once and never again; one the program works out
      # is read again every frame (see SeeThrough).
      #
      # +subtract+ marks a layer that takes what is behind it away from itself instead of adding
      # it: each channel is +shows+ of the layer less +behind+ of what is behind, and stops at
      # nothing, which is how a light the game draws darkens what it does not cover.
      class SeeThroughLayer
        include Node
        kind :see_through_layer
        declaration!
        category :data
        operands name: :name, shows: :value, behind: :value, split: :flag, subtract: :flag
        accesses_nothing
      end

      # How see-through +layer+ is, RIGHT NOW.
      #
      # The framework puts one at each frame boundary for a layer whose amounts are worked
      # out as the game runs, so the display is told again before the frame is drawn — and
      # for every see-through layer in a game with more than one, since which of them is
      # on screen changes as the screens take turns. The amounts are on the layer's own
      # SeeThroughLayer. +added+ marks a layer that shows the whole of itself, written as a number,
      # with only how much of what is behind it worked out: all a display that can only add can do.
      class SeeThrough
        include Node
        kind :see_through
        category :draw
        operands layer: :name, added: :flag
        accesses framework_reads: :amounts_of_its_layer

        # What the layer's amounts are worked out from, as the program declares the layer.
        def amounts_of_its_layer
          root.asked_of_program([:amounts_of_its_layer, layer]) do
            declared = root.walk.select do |node|
              %i[see_through_layer see_through_split].include?(node.kind) && node.name == layer
            end
            IR::Accesses.names(*declared.map(&:variables_read))
          end
        end
      end

      class ListDrop
        include Node
        kind :list_drop
        category :list
        operands name: :name, from: :option
        accesses reads_lists: :name, writes_lists: :name, resizes: :name
      end

      class ListGet
        include Node
        kind :list_get
        category :value
        operands name: :name, index: :value
        accesses reads_lists: :name
      end

      class ListLen
        include Node
        kind :list_len
        category :value
        operands name: :name
        accesses reads_lists: :name
      end

      class ListNew
        include Node
        kind :list_new
        category :list
        # +fast+ is what the author asked for about where this should live, on a machine with
        # more than one work memory: false for "I know this is cold — give it room", true
        # to insist on the quick one, absent to let the framework decide. It is the same
        # word a routine takes for the same question, and it changes nothing a program
        # does — only how long a read takes.
        #
        # +full_of+, when given, is what the list holds from power-on and each time this runs:
        # +capacity+ items, every one that number. Absent, it starts empty.
        #
        # +empties+ where the statement takes every item out of a list made elsewhere, as a game's line
        # asked (`trail.clear`), rather than declaring one.
        operands name: :name, capacity: :int, declared: :int, width: :option, fast: :flag, full_of: :int, empties: :flag
        accesses writes_lists: :name, resizes: :name
      end

      class ListPush
        include Node
        kind :list_push
        category :list
        operands name: :name, value: :value
        accesses reads_lists: :name, writes_lists: :name, resizes: :name
      end

      class ListSet
        include Node
        kind :list_set
        category :list
        operands name: :name, index: :value, value: :value
        accesses reads_lists: :name, writes_lists: :name
      end

      # Every item from +from+ for +count+ items set to +value+, as that many list_sets would
      # — a count of 0 or less sets none. One statement, so a backend can write a long run a
      # word at a time rather than an item at a time.
      class ListFill
        include Node
        kind :list_fill
        category :list
        operands name: :name, from: :value, count: :value, value: :value
        accesses reads_lists: :name, writes_lists: :name
      end

      # The list made to hold exactly +count+ entries of +table+, from entry +at+ on. +at+ is
      # worked out as the game runs and is held inside the table, so the run never reads past
      # either end of it. One statement, so a backend can copy the run as a block rather than
      # an entry at a time.
      class ListCopy
        include Node
        kind :list_copy
        category :list
        operands name: :name, table: :name, at: :value, count: :int
        accesses writes_lists: :name, resizes: :name
      end

      # Every item of a list written into a list of bytes, lowest byte first: item i's bytes go
      # in +into+ from slot +at+ + i × the item's size on, as a list_set of each byte would write
      # them (+into+ keeps the low bits of each, Reference::ListValue#wrap_to_width). +width+ is
      # the list's own slot width, which says how many bytes an item is. A slot of +into+ the run
      # does not reach keeps what it held, and a run reaching outside +into+ is the same error a
      # list_set there is.
      #
      # One statement, so a backend whose lists keep their items in memory lowest byte first in
      # slots side by side copies the run as one block. +index+ names a variable the builder
      # declared for a backend that writes the step out as the loops it stands for
      # (IR::ListPacking.loops_for); every backend leaves it at nought, as the loops do.
      class ListPack
        include Node
        kind :list_pack
        category :list
        operands name: :name, into: :name, at: :value, width: :option, index: :name
        accesses writes: :index, reads_lists: %i[name into], writes_lists: :into
      end

      # Every item the list holds put in order by a number another list keeps for it: each item
      # is a place in +by+, and the number there is what it is ordered by, the smallest first
      # (the biggest first when +descending+). Items whose numbers are equal keep the order they
      # were in, so sorting again a list already in order moves nothing — a stable sort, and so
      # its answer is the one answer every backend must give, whatever way it sorts.
      #
      # Every item must be a place in +by+. The interpreter stops the game at one that is not, as
      # reading +by+ there would; a lowering need not look, since the framework only sorts lists
      # of places it made. One statement, so a backend sorts in a routine of its own machine's
      # code, where the same sort written as list reads and writes takes a call for each of them.
      #
      # +shown+, where it is given, is a value for each place of +by+, read before anything moves:
      # an item whose value is not 1 is not showing, and goes behind every item that is, keeping
      # the order the items not showing stood in; the items showing are put in order behind them as
      # above. So an item that shows again comes in at the back, behind the items level with it, as
      # if it were newly added, and a backend may leave the items not showing out of its sort and of
      # whatever walks the list after it.
      #
      # With no +by+ the items are their own numbers: the list of numbers put in order, smallest first
      # (biggest first with +descending+), level items alike. Such a sort has the insertion sort that means
      # it as its children, as a SetTileBlock has its cells: a backend with no sort of its own for it runs
      # those, and the Advance writes the sort in its own code instead.
      class ListSort
        include Node
        kind :list_sort
        category :list
        operands name: :name, by: :name, descending: :flag, shown: :list
        accesses reads_lists: %i[name by], writes_lists: :name
      end

      class Loop
        include Node
        kind :loop
        category :control
        accesses_nothing
      end

      class MulFix
        include Node
        kind :mul_fix
        category :value
        operands lhs: :value, rhs: :value, fraction_bits: :int
        accesses_nothing
      end

      class Neg
        include Node
        kind :neg
        category :value
        operands operand: :value
        accesses_nothing
      end

      class Negate
        include Node
        kind :negate
        category :var
        operands var: :name
        accesses reads: :var, writes: :var
      end

      class NegateAbs
        include Node
        kind :negate_abs
        category :var
        operands var: :name
        accesses reads: :var, writes: :var
      end

      class Noise
        include Node
        kind :noise
        category :sound
        operands preset: :option, pitch: :option, decay: :option, volume: :int, metallic: :flag
        accesses_nothing
      end

      class Object
        include Node
        kind :object
        declaration!
        category :draw
        # +scene+ is the game state this thing belongs to, where it was declared inside
        # one. It is on screen only while that state is active, which the +active+
        # operand already carries — what the NAME adds is that a target with somewhere
        # finite to keep pictures knows which of them are needed at the same time.
        #
        # +recolors+ is every other list of colours it can be drawn with, and +recolor+ holds
        # which of them it is drawn with now, counting from 0; any other number draws it in
        # its own. A pixel keeps its place in the picture's own list, so drawn with another
        # list it shows whatever colour that list holds at the same place. Each entry is the
        # colours themselves, or the name of a ColorList, whose colours can change as the
        # program runs.
        # +name+ is this thing's own identity, handed out as the program is built, and
        # +declared+ is what the author called it. They differ because one author's name can
        # stand for many of these — every slot of a pool is one — and because some are drawn
        # for things the author named no sprite for at all, a letter of text among them, which
        # have no +declared+ to give. Keeping it is what lets a target report on what it drew
        # in the author's own words rather than in numbers it made up.
        #
        # +layers+ is every other layer it can be put in while the program runs, and
        # +layer_pick+ names the variable saying which of them it is in now, counting from 0;
        # both are absent on a thing that never changes layer. Any other number
        # leaves it in +layer+, the one it was declared in. That is how one thing walks
        # behind scenery on one floor of a room and in front of it on the next.
        #
        # +over_picture+ means it is shown over a screen the program paints, rather than over
        # scenery drawn from tiles. It is drawn over the painted picture and never into it,
        # so painting the picture again does not touch it, and it is in front of everything
        # the program paints there.
        #
        # +follows+ names a ColorList it is drawn with for good, from power-on, its pictures drawn
        # in that list's own colours: its own colours are then the list's, and a target whose sprites
        # and backgrounds share one table of colours needs no place in it for them. Absent otherwise.
        #
        # +follows_each+, on a thing whose poses are drawn from several lists, names the ColorLists
        # among them that it follows for good, from power-on: a pose drawn from one of those is shown
        # in what that list holds now, and a pose drawn from any other list in the colours it was
        # drawn in. Such a thing has no +recolors+: which colours it shows is settled by the pose
        # showing and what each list holds, with no number of its own. Absent otherwise.
        #
        # +follows_unchanging+ names the lists such a thing was told to follow that the program never
        # changes. A pose drawn from one shows the colours it was drawn in, as any pose not followed
        # does, so it changes nothing that is shown. A target whose palettes keep a list's colours in
        # the list's order cuts the pose in that order, so it shares the list's palette with anything
        # else drawn from the list. Absent otherwise.
        #
        # +in_front+ means it is drawn in front of a background's cells marked in front of the
        # sprites (Background#in_front) as well as everything else, as a console that keeps a
        # priority bit in each sprite draws one with it set. The frame's draw list puts such a
        # thing after every thing not marked, so it is also in front of every other sprite, which
        # is how that console tells which sprite's pixel to show before it asks the priority.
        # Absent otherwise.
        #
        # +glyph+ marks a sprite of words or of a number on a tiled screen, on a console that
        # draws words in wider sprites (Console::Description#text_sprite_width). Its place is
        # fixed, and the check of a row's sprites counts it whatever picture it shows
        # (Guardrails::Checks::ConsoleAnswers). Absent otherwise.
        #
        # +words+ is set on a glyph that is a part of a line of words drawn in wide sprites
        # (IR::TextLines). Its first item is the number of the line. The line's first sprite holds
        # a second item: each letter of the line as [its column, its pictures, one for each
        # colour]. Absent on a sprite of one letter or one digit.
        #
        # +unreached_poses+ is set on a glyph that is a live number's place, where the number can
        # be too short to reach it: the pictures it shows until then, none where it is hidden.
        # A row's check counts the place with these pictures too. Absent otherwise.
        #
        # +drawn_with_from_start+ means it never shows in its own colours: +recolor+ starts at one of
        # its +recolors+ from power-on, and it is never told its own colours or a list picked by a
        # number. A target that keeps sets of colours by scene keeps none for a picture's own colours
        # where every thing showing the picture is drawn so. Absent otherwise.
        operands name: :name, declared: :name,
                 poses: :list, pose: :value, x: :value,
                 y: :value, active: :value, angle: :value,
                 scale: :value, layer: :name, scene: :name,
                 recolor: :value, recolors: :list,
                 layers: :list, layer_pick: :name, over_picture: :flag, follows: :name, follows_each: :list,
                 follows_unchanging: :list, in_front: :flag, drawn_with_from_start: :flag,
                 glyph: :flag, words: :list, unreached_poses: :list
        accesses_nothing

        # The ColorList a pose drawn from the list named +colors_name+ follows (see +follows_each+),
        # or nil for a pose that is shown as it was drawn.
        def list_followed_by_pose(colors_name)
          colors_name if colors_name && follows_each&.include?(colors_name)
        end
      end

      class OnTimer
        include Node
        kind :on_timer
        category :control
        operands timer: :name
        accesses_nothing

        # The handler each timer answers its ticks with, timer name -> node. A handler is its
        # timer's from power-on wherever it is written — inside a routine nothing calls too —
        # and a second one for the same timer replaces the first. Every backend asks here, so
        # none of them can settle that differently.
        def self.of(program)
          program.walk.select { |node| node.kind == :on_timer }.to_h { |node| [node.timer, node] }
        end
      end

      class Pixel
        include Node
        kind :pixel
        category :draw
        operands x: :value, y: :value, color: :color
        accesses_nothing
      end

      class Pixelate
        include Node
        kind :pixelate
        category :draw
        operands size: :value, under: :name, keeps_sprites: :flag, bar_in_blocks: :flag
        accesses_nothing
      end

      class PixelsOverlap
        include Node
        kind :pixels_overlap
        category :value
        operands a_poses: :list,
                 a_pose: :value, a_x: :value, a_y: :value,
                 b_poses: :list, b_pose: :value, b_x: :value,
                 b_y: :value
        accesses_nothing
      end

      class PlaySample
        include Node
        kind :play_sample
        category :sound
        operands name: :name, loop: :flag, volume: :option, pitch: :option
        accesses_nothing
      end

      # The tune playing now is +name+. With +at_call+ it is on its first frame where this
      # is reached, rather than from the next frame on.
      class PlaySong
        include Node
        kind :play_song
        category :sound
        operands name: :name, at_call: :flag, sent_after_rows: :quantity
        accesses framework_reads: :music_level

        def music_level = IR::Tunes::LEVEL
      end

      class PresentObjects
        include Node
        kind :present_objects
        category :draw
        operands names: :list, orders: :list
        # Each sprite's place, pose and colours are numbers of the game's, in lists where the
        # sprites are a pool's.
        accesses reads: IR::ANY, reads_lists: IR::ANY
      end

      class Pressed
        include Node
        kind :pressed
        category :value
        operands button: :option, player: :player
        accesses_nothing
      end

      # The whole program. +console+ names the console it was built for (see Console::Kit), whose
      # screen the game was laid out on and checked against. Every build names one.
      #
      # An unbound program names none: a tree a test makes by hand, or with a Builder that was not
      # told a console. It is a test's, and each test run plays it as the console that run is for
      # (Testing#program_played). Until then it is laid out and checked on the Advance's screen,
      # the one the hand-built trees were written against.
      #
      # +variant+ names the hardware the console's copy has beyond the plain console (a chip on a
      # Super Nintendo cartridge, Console::Variant), or is nil for the plain console.
      #
      # +sprite_piece_sizes+ is the size of piece each console the game named one for draws its
      # sprites in, as [console, [width, height]] pairs (Cartridge::Options#sprite_piece_size). It
      # is kept by console, not for the console the program is built for, so a test's unbound
      # program carries it to whichever console a run plays it as. What a sprite shows is the same
      # at every size; only how a console's build cuts it up differs.
      #
      # +kept_widths+ is each variable the game declared narrow, as [name, :byte or :half] pairs. Every
      # write to one is followed by the wrap to that width (IR::KeptWidths), so what it holds
      # needs nothing more from any backend; a console may keep it in fewer bytes.
      #
      # +fraction_vars+ and +fraction_lists+ are each variable and each list (a pool's field among them)
      # the game keeps fractions in, as [name, bits] pairs: the number is kept multiplied by two to
      # the power of +bits+ (DSL::Fraction). No backend needs them to run the game; they are how
      # anything reading a running game gives the game's number back (Reference::ReadingBack).
      #
      # +sprite_readings+ is where each sprite the game can read by name keeps its place, an
      # IR::SpriteReading each, with an IR::SharedName for a name several sprites share,
      # for the same readers; like the two above, no backend needs it to run. +background_readings+
      # is the same for each background, an IR::BackgroundReading each.
      #
      # +players+ is [fewest, most]: how many players the game takes on this build
      # (Cartridge::Players), or nil where it gave nothing. +for_computer+ is true for a build that
      # plays on a computer, whose controllers and sound voices are not the console's
      # (#described_build).
      #
      # +for_unpacking+ is true for a port's unpacking routine (Builder::DataPacks#unpacking_program):
      # a program that fills a data pack from the player's copy of the original and only ever runs
      # on a computer, in a shell or as a build makes its pack. It is not the same as +for_computer+:
      # a game built for a computer is still checked against its console's limits, since the same
      # game is that console's cartridge too, while no build checks an unpacking against them
      # (Testing::BuildChecks reads this). Absent for every game; no backend reads it to run one.
      #
      # +border+ is the picture the game gave for the border round its screen, two bytes a pixel as
      # a picture keeps them, and +border_size+ its [width, height] (Builder::Images#border). Both
      # are nil where the game gave none, or where the console shows the game's screen whole and no
      # border is drawn (Console::Description#bordered?). A border is a picture of the whole screen
      # around the game's, not something the game does, so it is not a statement and every backend
      # that draws no border has nothing to do with it.
      #
      # +pixel_size+ is how many of the console's pixels across and down one of the game's is shown
      # as (`screen :bitmap, pixel_size: 2`), or nil for one. It is the whole game's, so it is the
      # program's: the game is laid out and played on a screen that many times smaller
      # (#described_console), and each console's build shows that picture bigger.
      #
      # +shown_rows+ is [first, past] of the rows of the screen the picture shows
      # (`screen :bitmap, shown_rows: 32...192`), or nil for every row. The rows outside are given
      # up: they show black on every backend, and a console that copies to its video memory only
      # while it is not drawing has them for its copy as well as the blank. It is the whole game's,
      # so it is the program's (#described_console).
      #
      # +screen_size+ is [width, height] of a screen of the game's own (`screen :bitmap, size: [320,
      # 200]`), set only where the build gives it: a computer's build that makes no cartridge
      # (Builder::Drawing#apply_screen_size!). Absent on a console's build, whose screen is fixed,
      # and for a game that asks none. The game is laid out and played on it (#described_console).
      #
      # +crowded_rows_allowed+ is set where the game's author has seen a row with more sprites than
      # a console draws and accepts it (`screen :tiled, allow_crowded_rows: true`): no build or run
      # says anything of such a row. No backend reads it to draw the game.
      #
      # +verbs_written+ is the names of the verbs the game wrote that are written in other verbs
      # and leave no step of their own: a `pulse` is a sprite's size walked every frame, an iris a
      # light's. The steps say what the program does, which is all a backend needs, but not which
      # verb the author wrote. A console that cannot do one says so in that verb's words
      # (Console::Questions.verb_questions), where the steps alone would have it answer for the verb
      # underneath. Absent for a game that wrote none; no backend reads it to run the game.
      class Program
        include Node
        kind :program
        category :root
        operands console: :name, variant: :name, sprite_piece_sizes: :list, kept_widths: :list,
                 fraction_vars: :list, fraction_lists: :list, sprite_readings: :list, background_readings: :list,
                 players: :list, verbs_written: :list,
                 for_computer: :flag, for_unpacking: :flag, border: :text, border_size: :list, pixel_size: :int,
                 shown_rows: :list, screen_size: :list, crowded_rows_allowed: :flag, start_file: :start_file, mix_rate: :int, main_volume: :int, computer_controls: :list,
                 pools: :pool_shapes
        accesses_nothing

        # The folder of the game file the program was built from, or nil for one built from no
        # file. A lowering that writes where each line was written shows it from there
        # (Messages::ShownPath). No part of what the program does, so it is not an operand.
        attr_accessor :game_folder

        # Each list or pool a plain Ruby Array made, by name, with the words for it
        # (Builder#collections_from_arrays), for the messages of what reads a build back
        # (Messages::MadeNames#collection_words). No part of what the program does, so it is not
        # an operand.
        attr_writer :array_names

        def array_names = @array_names || {}

        # Whether the game named no rate for its sound driver, so the framework chose it, and a
        # message about it quotes none. No part of what the program does, so it is not an operand.
        attr_writer :sound_rate_by_default

        def sound_rate_by_default? = @sound_rate_by_default == true

        # Whether the sound effects were laid out a tick on each wake of the sound driver, so
        # they follow its rate. No part of what the program does, so it is not an operand.
        attr_writer :effects_laid_on_wakes

        def effects_laid_on_wakes? = @effects_laid_on_wakes == true

        # The line the game declared a list or a pool on, by [:list or :pool, its name], where the
        # statement that makes it is stamped with another line (Builder#note_collection_line). No
        # part of what the program does, so it is not an operand.
        attr_writer :collection_lines

        def collection_lines = @collection_lines || {}

        # What a list is part of: +words+, the Array the game wrote, and +struct+, the name of the
        # class where the list is one of the room its objects are in.
        ArrayPart = ::Data.define(:words, :struct, :several)

        # The ArrayPart of each list kept beside an Array's items, or in place of them
        # (Builder#note_array_part).
        attr_writer :array_parts

        def array_parts = @array_parts || {}

        # The lists of items the game can give no narrower width, for the kind of what they hold
        # (Builder#note_fixed_width).
        attr_writer :fixed_width_lists

        def fixed_width_lists = @fixed_width_lists || []

        # What kind of value each given setting's text is read as, by name (Builder::Settings), for
        # a failed play's report: empty for a game given none.
        attr_writer :given_setting_kinds

        def given_setting_kinds = @given_setting_kinds || {}

        # One place the game wrote a verb of +verbs_written+: the +line+, and the +routine+ that
        # holds it, nil where the line runs whatever the game calls (outside every routine, or in a
        # timer's handler or a bend).
        VerbSite = ::Data.define(:routine, :line)

        # The VerbSites of each of +verbs_written+ and of `spotlight`, by verb, in the order they
        # were written. It says where to look, for a check and its message, and is no part of what
        # the program does, so it is not an operand: a program's dump and fingerprint are the same
        # from any folder.
        attr_writer :verb_sites

        def verb_sites = @verb_sites || {}

        def copy
          super.tap do |made|
            made.game_folder = game_folder
            made.array_names = array_names
            made.sound_rate_by_default = sound_rate_by_default?
            made.effects_laid_on_wakes = effects_laid_on_wakes?
            made.collection_lines = collection_lines
            made.array_parts = array_parts
            made.fixed_width_lists = fixed_width_lists
            made.given_setting_kinds = given_setting_kinds
            made.verb_sites = verb_sites
          end
        end

        # +pools+ is each pool the game declared, as a lowering that keeps a pool its own way reads
        # it (IR::PoolShape), or absent for a program with none.

        # +computer_controls+ is the keys and gamepad buttons the game adds to VBlank's layout on a
        # computer, as [button, :key or :pad, name] triples (IR::ComputerControls), or absent for a
        # game that adds none. A console's cartridge never reads it.
        #
        # +start_file+ is the file the program is handed as it starts, which some of its tables and
        # pictures are read from (a StartFile), or absent for a program that reads none.
        #
        # +mix_rate+ is the rate the game asked its recordings to be mixed at, in samples a second
        # (`sound: { mix_rate: 13379 }`), or absent where the mix runs at the rate most of its
        # recordings were made at (IR::Mixing.requested_rate).
        #
        # +main_volume+ is how loud the sound chip plays everything, in 127ths of its loudest
        # (`sound: { main_volume: 96 }`, or a share), or absent where it plays at its loudest. It
        # scales the chip's whole mix: the interpreter logs it as the sound is switched on
        # ([:enabled, 96], Reference#exec_enable_sound), a console whose build sets it writes it
        # then, taken to its chip's own steps, a computer's build scales its whole mix by it, and a
        # console with no main volume refuses a game that names it (Console::Questions).

        # The most players the game takes on this build, or nil where it gave nothing.
        def max_players = players&.last

        # Whether the game takes more than one player, which is what a match of several machines
        # needs. A build carries what a match needs (its seed routine, the runtime that plays one) only then.
        def several_players? = max_players.to_i > 1

        # What the console this program was built for can do, as the build reads it. A computer's
        # build differs in three things, whichever console the game is for. Its controllers are as
        # many players as any build reads (IR::Buttons::MOST_PLAYERS), since a computer has no
        # ports to count. Its beep plays on the voice of a song's second square part, since the
        # computer's sound runtimes have no voice kept for it. And its square voices go no lower
        # than 64 Hz: a note's wave is SQUARE_LONGEST_WAVE ticks at most, whether the build works
        # it out (Audio::Sound.square_wave_ticks) or the runtime does (rg_square_ticks).
        def described_build
          console = described_console
          return console unless for_computer

          console.with(controllers: IR::Buttons::MOST_PLAYERS, beep_has_own_voice: false,
                       lowest_square_hz: VBlank::Audio::Sound::SQUARE_LOWEST_HZ)
        end

        # The width variable +name+ is kept at, or nil for the whole number.
        def kept_width_of(name) = (kept_widths || []).to_h[name]

        # What variable +name+ holds, given the number +stored+ for it, in the game's units; and the
        # same for the items of list +name+. A fraction is kept multiplied by two to the power of its
        # bits, and comes back a Rational: a whole number over a power of two is always exactly one,
        # so two readings compare exactly, and it equals the Float the game wrote (25/2 == 12.5). A
        # whole number comes back as it is. Every reader of a running game asks these, so all of
        # them answer alike (Reference::ReadingBack, Bots::GameView).
        def var_in_game_units(name, stored) = in_game_units(stored, (fraction_vars || []).to_h[name])

        def list_in_game_units(name, items)
          bits = (fraction_lists || []).to_h[name] or return items
          items.map { |item| in_game_units(item, bits) }
        end

        private def in_game_units(stored, bits) = bits ? Rational(stored, 1 << bits) : stored

        # Each save_data record the game declared, as [name, half bytes, copies, kept] (SaveMemory),
        # without the record the framework keeps the save_vars in on flash. Read by a test writing a
        # copy into save memory (Reference::SaveWriting) and by the reading of what the saves keep
        # (Reference::ReadingBack#saved_state).
        def save_data_records
          node = walk.find { |one| one.kind == :save_memory }
          (node&.records || []).reject { |one| one.first == SaveLayout::SAVE_VAR_RECORD }
        end

        # Sprite +name+ as it stands (an IR::SpriteState), read from +reader+'s stored numbers; every
        # reader of a running game asks this (IR::ReadingByName#sprite).
        def sprite_state(name, reader) = sprite_reading(name).state_from(reader)

        # Background +name+ as it stands (an IR::BackgroundState), read the same way.
        def background_state(name, reader) = background_reading(name).state_from(reader)

        # Where background +name+ keeps its state (an IR::BackgroundReading), refusing in plain
        # words a name no background has.
        def background_reading(name)
          readings = background_readings || []
          readings.find { |reading| reading.name == name } or
            raise ArgumentError, "This game has no background :#{name}. #{names_there_are('backgrounds', readings)}"
        end

        # The music's loudness, read from +reader+'s stored numbers, as the game's own `music_volume`
        # reads it: 0 to 100, whole and rounded down from the sixteenths it is kept in (IR::Tunes),
        # and full for a game that never sets it.
        def music_volume_from(reader)
          return Tunes::FULL_PERCENT unless Reach.variables(self).include?(Tunes::LEVEL)

          Tunes.percent_of(reader.raw_var(Tunes::LEVEL))
        end

        # The names in +readings+, said for a refusal ("Its sprites are :a, :b.").
        private def names_there_are(kind, readings)
          return "It has none." if readings.empty?

          "Its #{kind} are #{readings.map { |reading| ":#{reading.name}" }.join(', ')}."
        end

        # Where sprite +name+ keeps its state (an IR::SpriteReading), refusing in plain words a
        # name no sprite has, and a name several sprites share.
        def sprite_reading(name)
          readings = sprite_readings || []
          found = readings.find { |reading| reading.name == name }
          return found if found.is_a?(SpriteReading)
          raise ArgumentError, found.message if found

          raise ArgumentError, "This game has no sprite :#{name}. #{names_there_are('sprites', readings)}"
        end

        # What the console this program was built for can do: its screen, buttons, sprites — the
        # screen as the game sees it: the size of its own where a computer's build gave one
        # (#screen_size), and with the game's pixel size (#pixel_size) that many times smaller.
        def described_console = described_console_at(screen_size)

        # The same, with a screen of +size+ ([width, height], or nil for the console's): what a scene
        # of a size of its own is laid out on (`screen :bitmap, size:` on its screen line).
        def described_console_at(size)
          console_description.with_screen_size(size).with_pixel_size(pixel_size).with_shown_rows(shown_rows)
        end

        # The screen shown now, in a game whose scenes have sizes of their own: a variable the framework
        # keeps, set by every screen line of a computer's build of a game that asks a size, to the
        # size that line shows (Builder::Drawing#record_shown_screen), as the width times 65536 plus
        # the height, in the game's pixels. A variable, so every build keeps it in a saved state and
        # the checked runs hold it to the interpreter's on every frame like any other.
        SHOWN_SCREEN_VARIABLE = :__screen_shown

        # The number SHOWN_SCREEN_VARIABLE keeps for a screen of +width+ by +height+.
        def self.shown_screen_number(width, height) = (width << 16) | height

        # The size of the screen shown now, [width, height] in the game's pixels, read from +reader+'s
        # stored numbers (IR::ReadingByName#shown_screen_size): the scene's own where the game gave it
        # one, and the game's screen everywhere else, a console's included.
        def shown_screen_size_from(reader)
          whole = described_console.screen_size
          return whole unless Reach.variables(self).include?(SHOWN_SCREEN_VARIABLE)

          number = reader.raw_var(SHOWN_SCREEN_VARIABLE)
          number.zero? ? whole : [number >> 16, number & 0xFFFF]
        end

        # The console this program was built for, with its variant, as it is whatever the game's
        # pixel size. A program that names none cannot be laid out, and no console is assumed for
        # it. A game names its consoles and a build its console; a test's program plays as its
        # run's, and the test kit sets how it is laid out (Testing::LaidOutForTheAdvance).
        def console_description
          return Console.described(console, variant: variant) if console

          raise VBlank::BuildError, "This program names no console, so it cannot be laid out. To fix this, name " \
                                    "one: `VBlank.game \"NAME\", consoles: %i[gba]`, or `console: :gba` on the build."
        end

        # The size of piece the game named for +console+'s sprites, or nil where it named none.
        def sprite_piece_size_on(console) = (sprite_piece_sizes || []).to_h[console]

        # The sprite pieces +console+'S build made of each picture (Backends::SpriteLines.pieces_built),
        # worked out by the block the first time it is asked and kept, or as the build recorded them
        # (#record_sprite_pieces_built). Asked again while the block runs (the build it starts asks
        # too), the answer is nil. A frozen program keeps nothing and works it out each time.
        def sprite_pieces_built_on(console)
          return yield if frozen?

          @sprite_pieces_built ||= {}
          return @sprite_pieces_built[console] if @sprite_pieces_built.key?(console)

          @sprite_pieces_built[console] = nil
          @sprite_pieces_built[console] = yield
        end

        # +pieces+ are the sprite pieces +console+'s build made of each picture, which a build that
        # has just made them records so nothing builds the game again to find them.
        # +whole_blank_sides+ names the pictures that kept a square with a see-through side whole,
        # for want of rows in the console's sprite table (#pictures_with_whole_blank_sides).
        def record_sprite_pieces_built(console, pieces, whole_blank_sides: [])
          return if frozen?

          (@sprite_pieces_built ||= {})[console] = pieces
          (@whole_blank_sides ||= {})[console] = whole_blank_sides
        end

        # The pictures +console+'s build recorded as keeping a see-through side in a square.
        def pictures_with_whole_blank_sides(console) = (@whole_blank_sides || {})[console] || []
      end

      # A font the program declared, the same way a declared picture is a node: it draws
      # nothing itself, it is there to be named by something that draws. `font :heavy do
      # ... end` puts one of these in the tree and `draw_text ..., font: :heavy` names it.
      #
      # It belongs to the program for the reason a picture does — it is part of the game.
      # Kept in one table shared by the whole process instead, the second game built in a
      # session could draw with the first one's font, a name declared twice replaced
      # quietly, and a game building on another core could not declare one at all. The two
      # fonts the framework ships are not in here; those are everybody's, and live in
      # Graphics::Fonts.
      class Font
        include Node
        kind :font
        declaration!
        category :data
        operands name: :name, font: :font
        accesses_nothing
      end

      class Raw
        include Node
        kind :raw
        tier :hardware_only
        category :control
        operands bytes: :text
        accesses reads: IR::ANY, writes: IR::ANY, reads_lists: IR::ANY, writes_lists: IR::ANY, resizes: IR::ANY
      end

      class ReadScanline
        include Node
        kind :read_scanline
        tier :hardware_only
        category :value
        accesses_nothing
      end

      # +stop_when+ is a value checked before each pass: when it is true the loop ends early,
      # which is what a search wants — a ray that has met a wall has its answer and every step
      # after it is spent proving nothing.
      class Repeat
        include Node
        kind :repeat
        category :control
        operands count: :value, index: :name, stop_when: :value, pool_walk: :walk_shape
        accesses writes: :index

        # +pool_walk+ is what the loop is when it is a walk of a pool (IR::WalkShape), or absent. A
        # lowering that keeps the pool as lists, and the interpreter, never read it.
      end

      # Ruby's `break` and `next` in a loop: the innermost `repeat` around the statement ends now,
      # or goes on to its next turn now, the rest of this turn left out. Neither names its loop: it
      # is the nearest `repeat` above it, reached through tests alone, and never a walk of a pool
      # (LoopJumps.refuse_stray_jumps!).
      class BreakRepeat
        include Node
        kind :break_repeat
        category :control
        accesses_nothing
      end

      class NextRepeat
        include Node
        kind :next_repeat
        category :control
        accesses_nothing
      end

      class RestoreRegion
        include Node
        kind :restore_region
        category :draw
        operands buffer: :name, x: :value, y: :value
        accesses_nothing
      end

      class Sample
        include Node
        kind :sample
        declaration!
        category :data
        operands name: :name, bytes: :text, rate: :int, note: :option,
                 envelope: :shape, holds_from: :int, from_file: :int, chip_envelope: :chip_shape,
                 settings_from_file: :file_recording_settings, chip_recording: :chip_recording,
                 full_samples: :text, chip_log: :chip_log, fm: :two_operator_sound
        accesses_nothing

        # +full_samples+ is a recording of sixteen bits as it was given, two bytes a sample, low byte
        # first, for a backend that plays all of them (IR::Mixing.full_depth?); +bytes+ is then the
        # eight bits a console holds, which every console's backend plays as it did before a game
        # could give sixteen. Nil for an 8-bit recording.

        # +settings_from_file+ is where its rate, the sample it holds from and its envelope are in
        # the file the program is handed as it starts (a StartFile::RecordingSettings), for those
        # it reads from there: +rate+, +holds_from+ and +envelope+ are then stand-ins. Nil otherwise.

        # +chip_envelope+ is the same shape as one console's sound chip keeps it, for a recording
        # whose settings came from a game for that console. A backend for that console may hand it
        # to the chip; +envelope+ is then the nearest shape every other backend plays, and the one
        # that says how long a note holds its voice on all of them.

        # +chip_recording+ is the recording as one console's sound chip keeps it, packed its own way,
        # for a recording that came from a game for that console. A backend for that console may
        # hand those bytes to the chip as they are; +bytes+ and +holds_from+ are then what the chip
        # decodes from them, which every other backend plays.

        # +chip_log+ is the recording as a log of writes to the AdLib's chip (an Audio::OPL2Log), for a
        # recording a game gave as that log. A backend whose console has that chip plays the log on it
        # as its ticks come; +bytes+ is then the rendering of the same log (Audio::OPL2Log#render), which
        # every other backend plays, so the answer key and the other consoles are not told of the log.

        # +fm+ is the sound of two waves the recording was made from (an Audio::TwoOperatorSound),
        # for a recording a game made with `fm:`. Every backend plays +bytes+; a backend whose
        # console has an FM chip can play these settings on it instead.
      end

      class SaveInit
        include Node
        kind :save_init
        category :var
        operands vars: :save, magic: :int
        accesses writes: :saved_names

        def saved_names = vars.map(&:name)
      end

      # The three ways into save memory that save data is built from (see Builder::SaveData):
      # read a byte, a half or a word at a place in it, write one, and total a run of bytes
      # into a checksum. A place is a count of bytes from the start of save memory, and what
      # save memory is — a chip, a file, a Ruby hash — is each backend's business.
      #
      # A read is unsigned for a byte and a half and a whole signed word for a word, so a
      # narrow list slot comes back the way the list itself reads a number too big for it.
      class SaveRead
        include Node
        kind :save_read
        category :value
        operands at: :value, width: :option
        accesses_nothing
      end

      class SaveWrite
        include Node
        kind :save_write
        category :var
        operands at: :value, value: :value, width: :option
        accesses_nothing
      end

      # The checksum of +length+ bytes from +at+: two running totals, the bytes and the totals
      # of the bytes, each kept to sixteen bits — the second is what makes it notice two bytes
      # swapped — with the second in the top half of the word. See IR::SaveLayout.checksum.
      class SaveSum
        include Node
        kind :save_sum
        category :value
        operands at: :value, length: :value
        accesses_nothing
      end

      # A whole list moved between save memory and the game in one step. A record that keeps a list
      # reads and writes every slot of it, and written as a read or a write for each item that
      # is a call apiece, with the place worked out afresh each time: on a small console the
      # calls cost far more than the bytes. One statement lets a backend move the run as a block,
      # the way a console's own games copy their saves.
      #
      # SaveLoadList: the list made to hold +count+ items (held to nought and +most+, which is no
      # more than its capacity), read from +at+ on, each a slot of the list's +width+ as a
      # save_read of that width reads it, pushed in order. What the list held before is gone.
      #
      # SaveStoreList: every item the list holds written from +at+ on, in order, each as a
      # save_write of the list's +width+ writes it. The bytes go in rising order, so a power cut
      # part way leaves what the same writes one at a time would.
      #
      # +index+ names a variable the builder declared for a backend that writes the step out as
      # the loops it stands for (IR::SaveListMoves.loops_for). It is a variable of the game's like
      # any other, so every backend leaves it the same: at nought once the step is done.
      class SaveLoadList
        include Node
        kind :save_load_list
        category :list
        operands name: :name, at: :value, count: :value, most: :int, width: :option, index: :name
        accesses writes: :index, writes_lists: :name, resizes: :name
      end

      class SaveStoreList
        include Node
        kind :save_store_list
        category :list
        operands name: :name, at: :value, width: :option, index: :name
        accesses writes: :index, reads_lists: :name
      end

      # How much save memory the program has, in kilobytes (see IR::SaveLayout::MEMORIES), and
      # so which kind: the smallest takes any byte at any time, where the bigger ones have to be
      # wiped a block at a time before a block is written again (IR::SaveLayout::Memory says
      # which). A program that names none has the smallest. +chip+ is the kind (:battery, :flash,
      # :eeprom) where it is not the Advance's chip of that size, as on a console whose cartridge
      # keeps more than 32K of battery-backed memory; nil for the Advance's.
      #
      # It also records how the size came about, for a report to read and nothing to run:
      # +asked_for+ is whether the program's author named it, and +records+ is each record laid
      # out in it as [name, half bytes, copies, kept], in the order they were declared — +kept+
      # being what it keeps as [kind, name] (see Builder::Saves#laid_out_records), which a test
      # writing a copy into save memory reads.
      class SaveMemory
        include Node
        kind :save_memory
        declaration!
        category :data
        operands kilobytes: :quantity, chip: :option, asked_for: :flag, records: :list
        accesses_nothing
      end

      # Wipe the block of save memory that holds +at+, so it takes any write again, and reads
      # as never written. Memory wiped a block at a time needs this before a block is written
      # afresh; on memory that takes any byte it does nothing, so a write order is written once
      # for both.
      #
      # A wipe takes a while. With +wait+ the program goes on once it is done. Without, the wipe
      # is only started, so the program can do other work meanwhile: until it is done, the
      # program must not write to save memory or start another wipe, and a read of the block
      # does not read 0xFF. So the program reads the block's first byte until it reads 0xFF.
      class SaveErase
        include Node
        kind :save_erase
        category :var
        operands at: :value, wait: :flag
        accesses_nothing
      end

      class SaveRegion
        include Node
        kind :save_region
        category :draw
        operands buffer: :name, x: :value, y: :value
        accesses_nothing
      end

      class SaveStore
        include Node
        kind :save_store
        category :var
        operands var: :name, slot: :int
        accesses reads: :var
      end

      class Screen
        include Node
        kind :screen
        category :draw
        # +late+: the rows above which a page finished too late for its break is shown at once
        # rather than at the next break (see IR::LatePages); nil, the default, always waits.
        # +late_pace+: how many breaks a pass may take and be on time; nil is one.
        # +backdrop+: the colour shown wherever nothing is drawn, as a 15-bit colour; nil is black.
        # +backdrop_from_file+: where that colour is in the file the program is handed as it starts
        # (a StartFile::Color), for a program that holds none of it; absent on every other screen. A
        # screen has one of the two or neither, never both.
        # +pixel_size+: on the game's first screen, how many of the console's pixels across and down
        # one of the game's is shown as; nil is one. The program carries it for the whole game
        # (Program#pixel_size); here it is the line that asked, for a console that cannot.
        # +shown_rows+: on the game's first screen, [first, past] of the rows the picture shows, the
        # rest given up and black; nil is every row. The program carries it for the whole game
        # (Program#shown_rows); here it is the line that asked, for a console that cannot.
        # +shown_size+: [width, height] of the screen this line shows, in the game's pixels, on a
        # computer's build of a game that asks a size (`screen :bitmap, size:`): the scene's own where
        # its line names one, else the game's. A computer's runtime shows that much of the top left of
        # its picture, in the middle of the window (rg_screen_show_size). Absent on a console's build.
        operands mode: :mode, buffered: :flag, colors: :list, late: :int, late_pace: :int, backdrop: :int,
                 pixel_size: :int, backdrop_from_file: :file_color, shown_rows: :list, shown_size: :list
        accesses reads_lists: :lists_painted_from, framework_reads: %i[places_of_scenery amounts_of_see_through],
                 framework_writes: :numbers_put_back

        # The backdrop this screen names in either form: its colour, where in the start file its
        # colour is (a StartFile::Color), or nil for a screen that names none.
        def backdrop_or_place_in_file = backdrop_from_file || backdrop
      end

      class ScrollBackground
        include Node
        kind :scroll_background
        category :draw
        operands name: :name, x: :value, y: :value
        accesses_nothing
      end

      class ScrollRows
        include Node
        kind :scroll_rows
        category :draw
        operands name: :name, row: :name, offset: :value
        accesses writes: :row
      end

      class Set
        include Node
        kind :set
        category :var
        operands var: :name, value: :value
        accesses writes: :var
      end

      # The picture darkened everywhere outside one span of each row: a light. Standing
      # once it is declared, like a bend, and read again before every frame — the row
      # variable is set to each row of the screen in turn, and +left+ and +right+ give where
      # that row's span starts and ends (the end not included), both worked out from it.
      # +amount+ is how dark the rest of the row goes, 0 (as drawn) to 100 (black).
      #
      # A light that +shuts_out+ darkens nothing: the rest of each row is not drawn at all, so the
      # colour the screen shows wherever nothing is drawn shows there, with whatever fade or tint
      # walks the colours. Its +amount+ is then only on or off: nothing while it rounds to no
      # darkness (Backends::FadeSteps.sixteenths), the whole of it otherwise.
      class ShadeOutside
        include Node
        kind :shade_outside
        category :draw
        operands row: :name, left: :value, right: :value, amount: :value, shuts_out: :flag
        accesses writes: :row
      end

      # The light worked out again where this is reached, so the picture of this pass shows it
      # as it stands rather than as it stood when the pass began. Nothing when the game has no
      # light.
      class ShowLightNow
        include Node
        kind :show_light_now
        category :draw
        # The light's rows are worked out here, by the lines the program's light holds.
        accesses reads_lists: :lists_of_light, framework_reads: :reads_of_light,
                 framework_writes: :writes_of_light

        def lines_of_light
          root.asked_of_program(:lines_of_light) do
            root.walk.select { |node| node.kind == :shade_outside }.flat_map { |light| light.walk.to_a }
          end
        end

        def reads_of_light = IR::Accesses.names(*lines_of_light.map(&:own_variables_read))
        def writes_of_light = IR::Accesses.names(*lines_of_light.map(&:own_variables_written))
        def lists_of_light = IR::Accesses.names(*lines_of_light.map(&:own_lists_read))
      end

      class ShiftRight
        include Node
        kind :shift_right
        category :value
        operands operand: :value, bits: :int
        accesses_nothing
      end

      # A tune. At +total_frames+ it comes round again — to its first frame, or to
      # +loop_frame+ when it has one, so an introduction plays once — unless it +plays_once+,
      # and then it ends there (IR::Tunes.plays_once?). Played as a sound effect, the
      # others of its +group+ are the effects it stops (IR::Tunes.priority_of). +low_notes_intended+
      # means a note lower than its voice can play is played at the lowest it can on purpose.
      # +keeps_voices+ means a sound effect holds each voice it has taken until it ends, through a
      # rest or a note at volume 0. +timer_rate+ means a sound effect counts its ticks on a
      # timer of that rate, and its events and +total_frames+ are in those ticks (IR::Tunes.effect_clock_step).
      # +interrupt_rate+ is the interrupt that timer's tempo is counted on, where it has one (IR::Tunes.effect_tempo_step).
      # +cuts_own_notes+ means each recorded note of a part takes the voice of the part's note before it
      # (Reference::Mixer#start_music_note). +note_fade_out+ is how long, in seconds, a recorded note
      # takes to fall to silence at its end (Audio::Score#parts_without_release). +tick_count_at_song_start+ is
      # where a song's start sets its interrupt's tempo count, +on_tune_tempo+ counts it at the tempo of the song
      # playing, and +tick_rate+ is a song's ticks a second, that tempo (IR::Tunes.tune_tempo_step).
      # +starts_on_tick+ keys an effect only on a tick, and +silent_music_stops_ticks+ stands the count still
      # while the music is at volume 0 (Audio::SoundDriver). +loop_start+ and +loop_length+ are where the loop
      # starts and how long it is in exact frames, for a song that keeps the fraction of a frame its loop has
      # (IR::Tunes.exact_loop). +effects_take_voices+ means a voice a sound effect has sounded on stays silent for
      # the song until a song starts again (Audio::SoundDriver).
      class Song
        include Node
        kind :song
        declaration!
        category :sound
        operands name: :name, voices: :score, total_frames: :int, loop_frame: :int, priority: :int,
                 group: :name, low_notes_intended: :flag, plays_once: :flag, keeps_voices: :flag,
                 length_from_file: :file_song_length, timer_rate: :rate, interrupt_rate: :rate,
                 cuts_own_notes: :flag, note_fade_out: :rate, tick_count_at_song_start: :share,
                 on_tune_tempo: :flag, tick_rate: :rate, starts_on_tick: :flag, silent_music_stops_ticks: :flag,
                 loop_start: :frames, loop_length: :frames, effects_take_voices: :flag, laid_in_ticks: :flag,
                 tick_rates: :tempo_table, first_wake_at: :rate, keeps_last_request: :flag, effects_at_once: :int
        accesses_nothing

        # +length_from_file+ is where the song's length and the tick it comes round to are in the
        # file the program is handed as it starts (a StartFile::SongLength), or absent for a song
        # whose length the program holds. Until the file is read +total_frames+ is the most the
        # song can last.
      end

      # A named list of songs that each play once, over the tune playing now, when the program
      # asks for one (see PlaySoundEffect). A definition: it names what can be played and sounds
      # nothing.
      class SoundEffectList
        include Node
        kind :sound_effect_list
        declaration!
        category :sound
        operands name: :name, effects: :list
        accesses_nothing
      end

      # Effect number +which+ of a SoundEffectList starts from its first note, counting from 0 — a
      # number that may be worked out as the program runs. Asked for while it is still sounding,
      # it starts again; a number naming no effect in the list plays nothing. With +at_call+
      # it is on its first frame where this is reached, rather than from the next frame on. With
      # +sent_after_rows+ it is sent that many screen rows after the vertical blank starts, in the pass that
      # asks, and the driver picks it up on its first wake after that moment (IR::SoundTimeline#row,
      # Reference::SoundProgram).
      class PlaySoundEffect
        include Node
        kind :play_sound_effect
        category :sound
        operands name: :name, which: :value, at_call: :flag, sent_after_rows: :quantity
        accesses framework_reads: :music_level

        def music_level = IR::Tunes::LEVEL
      end

      # A named list of songs, in order — the game's music, picked by number (see
      # PlayFromList). A definition, like Song: it names what can be played and sounds nothing.
      class SongList
        include Node
        kind :song_list
        declaration!
        category :sound
        operands name: :name, songs: :list
        accesses_nothing
      end

      # The tune playing now is song number +which+ of a SongList, counting from 0 — a number
      # that may be worked out as the program runs. Like PlaySong, naming the tune already
      # playing changes nothing; a number naming no song in the list leaves the music as it is.
      # With +at_call+ it is on its first frame where this is reached.
      class PlayFromList
        include Node
        kind :play_from_list
        category :sound
        operands name: :name, which: :value, at_call: :flag, sent_after_rows: :quantity
        accesses framework_reads: :music_level

        def music_level = IR::Tunes::LEVEL
      end

      class StopMusic
        include Node
        kind :stop_music
        category :sound
        accesses_nothing
      end

      # The tune playing stays where it is (+held+ true): what it sounds rings on and nothing new
      # starts, until this is set the other way (+held+ false) or another tune, or a stop, takes over.
      class HoldMusic
        include Node
        kind :hold_music
        category :sound
        operands held: :flag
        accesses_nothing
      end

      # The sound driver's clock changes (a request, as a sound effect's is): to its timer
      # (+to_timer+ true), whose first wake comes +first_wake_after+ seconds after the request is
      # stamped (nil for one wake's length), or back to the frame's pace (+to_timer+ false), where
      # it wakes at each vertical blank.
      class SoundClock
        include Node
        kind :sound_clock
        category :sound
        operands to_timer: :flag, first_wake_after: :rate
        accesses_nothing
      end

      class StopSample
        include Node
        kind :stop_sample
        category :sound
        operands name: :name
        accesses_nothing
      end

      class StopWave
        include Node
        kind :stop_wave
        category :sound
        accesses_nothing
      end

      class Sub
        include Node
        kind :sub
        category :var
        operands var: :name, operand: :value
        accesses reads: :var, writes: :var
      end

      class Table
        include Node
        kind :table
        declaration!
        category :data
        operands name: :name, values: :list, width: :option, signed: :flag, from_file: :int, entries_in_file: :int,
                 file_number_format: :number_format, painted_from_file: :file_painted_tiles
        accesses_nothing

        # +from_file+ is where its first entry is in the file the program is handed as it starts
        # (StartFile), for a table read from there, and +entries_in_file+ how many it has: its
        # +values+ are empty, since a program is written with none of them. Both are absent on
        # every other table. +file_number_format+ is the Console::NumberFormat the entries are
        # kept in in the file, and absent on every other table.
        #
        # +painted_from_file+ is a table of bytes read from the file as painted tiles
        # (StartFile::PaintedTiles), which the program holds as zeros of their number until then.

        # How many entries the table has, wherever they are.
        def entry_count = from_file ? entries_in_file : values.length

        # Whether its entries are read from the file the program is handed as it starts.
        def read_from_file? = !(from_file.nil? && painted_from_file.nil?)
      end

      # An entry of table +name+. An index outside the table is held to it: wrapped for a table
      # whose length is a power of two, held to its ends for any other. +in_range+ is set by a
      # builder whose own sums keep the index inside the table (IR::PlaceDrawing's faces table), so
      # a lowering may read the entry without holding the index; the answer is the same.
      class TableGet
        include Node
        kind :table_get
        category :value
        operands name: :name, index: :value, in_range: :flag
        accesses_nothing
      end

      class TimerStart
        include Node
        kind :timer_start
        category :control
        operands name: :name, hz: :int
        accesses_nothing
      end

      class TimerStop
        include Node
        kind :timer_stop
        category :control
        operands name: :name
        accesses_nothing
      end

      class TimerTicks
        include Node
        kind :timer_ticks
        category :value
        operands name: :name
        accesses_nothing
      end

      class Tint
        include Node
        kind :tint
        category :draw
        operands color: :color, amount: :value, fraction_bits: :int
        # A tint in the colors takes over from a display fade, which hands the see-through amounts
        # back.
        accesses framework_reads: :amounts_of_see_through
      end

      class VarRef
        include Node
        kind :var_ref
        category :value
        operands name: :name
        accesses reads: :name
      end

      class WaitVblank
        include Node
        kind :wait_vblank
        category :control
        accesses reads: IR::ANY, reads_lists: IR::ANY,
                 framework_writes: %i[frame_counters match_random_state]

        # The frame counts, moved on as a frame ends (IR::Frames).
        def frame_counters = [IR::Frames::COUNT, IR::Frames::SEEN, IR::Frames::STEP]

        # A match's seed is added to the random numbers at the first wait of a run.
        def match_random_state = VBlank::Builder::Randomness::RNG_STATE
      end

      class Wave
        include Node
        kind :wave
        category :sound
        operands shape: :waveform, frequency: :int, volume: :option
        accesses_nothing
      end

      # Every kind, by its name. Derived from the classes above rather than kept alongside
      # them, so it cannot fall behind: a class that exists is in here.
      BY_KIND = Ractor.make_shareable(constants.map { |name| const_get(name) }
                                               .to_h { |type| [type.kind, type] })

      def self.by_kind = BY_KIND

      # Every kind playing +role+ (see Node::Declarations#role), by name — what a backend's
      # handler table has to cover.
      BY_ROLE = Ractor.make_shareable(BY_KIND.group_by { |_kind, type| type.role }
                                             .transform_values { |pairs| pairs.map(&:first) })

      def self.of_role(role) = BY_ROLE.fetch(role, [])

      # Build a node of the named kind. The one place a kind symbol becomes a class, for
      # callers that have the name rather than the type.
      def self.build(kind, children: [], source: nil, **operands)
        by_kind.fetch(kind) { raise ArgumentError, "no IR node kind #{kind.inspect}" }
               .new(children: children, source: source, **operands)
      end
    end
  end
end
