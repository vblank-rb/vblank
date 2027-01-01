# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        class Lowering
          # A background whose map is bigger than a plane, or whose maps differ in size
          # (IR::TileMap.streams?), brought into view as the view moves (Runtime::BigMaps, which
          # says how). Its plane is a ring the screen's width of cells round the view.
          #
          # Each of its maps is a table in the program, two bytes a cell naming the cell's tile
          # (Runtime::BigMaps.cell_code), and a record of its size and where its cells are. A
          # background whose cells the game changes (`set_tile`) has a copy of the map showing in
          # main memory, which holds the biggest of its maps.
          module BigMaps
            include BigMapRules

            # Where a background's copy of its map is in main memory, and the word saying which of
            # its maps the copy holds (Runtime::BigMaps::HOLDS).
            MapCopy = Data.define(:cells_at, :holds_at)

            private

            def prepare_big_maps
              @set_tiles_by_name = @program.walk.select { |node| node.kind == :set_tile }.group_by(&:name)
              @shown_maps = {}
              @big_records = {}.compare_by_identity # a background -> the label of its maps' records
              @map_copies = {}.compare_by_identity # a background the game changes -> its MapCopy
              @big_planes = []
            end

            # The planes that hold a big map, once each background has a plane.
            def find_big_planes(count)
              @big_planes = (0...count).select { |plane| backgrounds_on(plane).any? { |bg| big_map?(bg) } }
              Runtime::BigMaps.reserve(@memory) unless @big_planes.empty?
            end

            def emit_first_map_shown(name) = emit_store_number(name, 0)

            # A big map's plane put up as a ring of RING_COLUMNS by RING_ROWS cells, keeping what
            # it holds, and then map +which+ shown on it; nil to keep the one showing.
            def emit_big_put_up(bg, which, reset_view:)
              plane = plane_of(bg)
              runtime_call("rt_plane_put_up", [Build.int(plane), Build.int(0), Build.int(reset_view),
                                               Build.int(Runtime::BigMaps::RING_COLUMNS.bit_length - 1),
                                               Build.int(Runtime::BigMaps::RING_ROWS), Build.int(plane_table_word(bg)),
                                               Build.int(background_level(bg))])
              emit_plane_mix(bg)
              runtime_call("rt_big_show", [Build.int(plane), big_records_address(bg), which]) if which
              emit_writes_on_put_up(bg) unless reset_view.zero?
            end

            # A plane that held a big map given a map of its own, which no cell of the big one may
            # be written onto from now.
            def emit_big_map_off_plane(plane)
              return unless @big_planes.include?(plane)

              state = runtime_place(Runtime::BigMaps::STATE) + (plane * Runtime::BigMaps::BYTES)
              emit_store_word(:zero, state + Runtime::BigMaps::CELLS)
            end

            # Reference#exec_show_map for a big map: a number naming no map leaves the map showing.
            def emit_show_big_map(bg, node)
              done = fresh_label("map_shown")
              emit_value(node.which)
              @asm.sltiu(:t0, :v0, bg.every_map.size)
              @asm.beq(:t0, :zero, done)
              emit_store(shown_map_variable(bg))
              emit_big_put_up(bg, Build.var_ref(shown_map_variable(bg)), reset_view: 0)
              @asm.label(done)
            end

            # A cell of a big map changed (Reference#change_cell): rt_big_cell, which checks it
            # against the map showing.
            def emit_set_big_tile(bg, node)
              if node.picked?
                codes = node.picks.map { |tile| tile && tile < bg.tiles.length ? big_cell_code(bg, tile) : Picture::NO_PICK }
                return if codes.all?(Picture::NO_PICK)

                emit_picked_from(codes, node) { |picked| emit_big_cell(bg, node, picked) }
              else
                return if node.tile && node.tile >= bg.tiles.length

                emit_big_cell(bg, node, Build.int(big_cell_code(bg, node.tile)))
              end
            end

            def emit_big_cell(bg, node, code)
              runtime_call("rt_big_cell", [Build.int(plane_of(bg)), big_records_address(bg), Build.var_ref(shown_map_variable(bg)),
                                           node.col, node.row, code])
            end

            # The two bytes a cell of +bg+'s maps showing +tile+ holds: an empty tile for none.
            def big_cell_code(bg, tile)
              place = cell_place(bg, tile)
              Runtime::BigMaps.cell_code(place == Picture::NO_TILE ? tile_place(@blank_slot) : place)
            end

            # Where +bg+'s maps' records are, its copy made the first time they are asked for.
            def big_records_address(bg)
              keep_map_copy(bg) if map_changed_by_game?(bg)
              LabelAddress.new(@big_records[bg] ||= "tiles big maps #{@big_records.size}")
            end

            # Main memory for the copy of the map showing: the biggest of +bg+'s maps, in whole
            # turns of the copy (Runtime::BigMaps::CELLS_A_TURN).
            def keep_map_copy(bg)
              @map_copies[bg] ||= begin
                bytes = most_copied_cells(bg) * 2
                name = "the changed cells of background #{bg.name.inspect} (#{@map_copies.size + 1})"
                at = @memory.reserve(name, bytes + 4)
                MapCopy.new(cells_at: at, holds_at: at + bytes)
              end
            end

            def most_copied_cells(bg)
              turn = Runtime::BigMaps::CELLS_A_TURN
              cells = bg.every_map.map { |map| TileMap.size_of(map).reduce(:*) }.max
              [(cells + turn - 1) / turn, 1].max * turn # the copy makes one turn whatever the map's size
            end

            # Each big map's records and cells, added to +asm+.
            def add_big_map_tables(tables)
              @big_records.each.with_index do |(bg, label), number|
                asm = tables.asm_for(label)
                copy = @map_copies[bg]
                asm.align
                asm.label(label)
                bg.every_map.each_with_index do |map, which|
                  asm.data_halves(TileMap.size_of(map))
                  asm.data_words("tiles big cells #{number} #{which}", copy&.cells_at.to_i, copy&.holds_at.to_i)
                end
                bg.every_map.each_with_index { |map, which| add_big_cells(asm, "tiles big cells #{number} #{which}", bg, map) }
              end
            end

            def add_big_cells(asm, label, bg, map)
              columns, rows = TileMap.size_of(map)
              codes = {}
              asm.align
              asm.label(label)
              rows.times do |row|
                tiles = Array(map[row])
                asm.data_halves(Array.new(columns) { |column| codes[tiles[column]] ||= big_cell_code(bg, tiles[column]) })
              end
            end

            # The maps of every big background, and the copies of those the game changes, refused
            # where they are more than the console's memory, before a table of them is made.
            def refuse_maps_past_memory!
              bytes = @backgrounds.select { |bg| big_map?(bg) }.sum do |bg|
                maps = bg.every_map.sum { |map| TileMap.size_of(map).reduce(:*) * 2 }
                maps + (map_changed_by_game?(bg) ? most_copied_cells(bg) * 2 : 0)
              end
              return if bytes <= Memory::LAST - Memory::FIRST

              raise LoweringError, "The maps of this game's backgrounds take #{bytes / 1024} KB, more than the " \
                                   "#{CONSOLE.title} has of memory for them. To fix this, use smaller maps."
            end
          end
        end
      end
    end
  end
end
