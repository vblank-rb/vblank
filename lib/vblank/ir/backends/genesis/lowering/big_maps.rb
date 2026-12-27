# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        class Lowering
          # A background whose map is bigger than a plane, or whose maps differ in size
          # (IR::TileMap.streams?), brought into view as the view moves (Runtime::BigMaps, which
          # says how).
          #
          # Each of its maps is a record in the cartridge: where its cells' words are, row after
          # row, and, for a background whose cells the game changes (`set_tile`), where work RAM
          # keeps the changes, one set for all its maps: a flag for each row holding any, and a few
          # bits a cell saying which of the words the game can write the cell now holds. The
          # changes are let go where the interpreter goes back to the declared map: when `show_map`
          # names a map, and when a scene takes over.
          module BigMaps
            include BigMapRules

            # One map of a background: its size in cells, each row's words, and the changes it
            # shares (nil for one the game writes no cell of).
            Record = Data.define(:columns, :rows, :row_words, :changes)

            # Where work RAM keeps what a game changed of one background's maps: the flags and the
            # codes, the bits a code takes, the bytes of codes a row takes and the rows kept; and
            # the words the codes stand for, under the label of their table in the cartridge,
            # +codes+ giving each written word its code.
            Changes = Data.define(:flags, :codes_at, :words_label, :codes, :bits, :stride, :rows)

            # The bits a code takes for each number of words the game can write to a map.
            BITS_FOR_WORDS = [[3, 2], [15, 4], [255, 8]].freeze

            # The layers holding a big map and the rows the planes are, for the runtime; nil for a
            # game with none.
            public def big_map_settings
              return unless @big_layers

              Runtime::BigMaps::Settings.new(layers: @big_layers, rows: plane_size.last, samples: false)
            end

            private

            def prepare_big_maps
              @set_tiles_by_name = @program.walk.select { |node| node.kind == :set_tile }.group_by(&:name)
              @shown_maps = {}
              @big_records = [] # each big map's record (Record), in the order its label numbers it
              @big_firsts = {} # a background -> the number of its first map's record
              @big_layers = nil
              note_changed_big_maps
            end

            # Told to work RAM before anything is reserved there, for its refusal.
            def note_changed_big_maps
              changed = Array(@backgrounds).select { |bg| big_map?(bg) && map_changed_by_game?(bg) }
              @memory.note_changed_maps(changed.to_h do |bg|
                columns, rows = biggest_map_size(bg)
                [bg.name, columns * rows]
              end)
            end

            def biggest_map_size(bg) = bg.every_map.map { |map| TileMap.size_of(map) }.transpose.map(&:max)

            # Work RAM for the state of the layers holding big maps and their copies of their
            # planes' maps, and the number saying which of each background's maps is showing.
            def keep_big_maps
              layers = @backgrounds.select { |bg| big_map?(bg) }.map { |bg| layer_of(bg) }.uniq.sort
              return if layers.empty?

              @big_layers = layers
              Runtime::BigMaps.reserve(@memory, layers: layers, rows: plane_size.last)
              keep_shown_map_numbers(@backgrounds)
            end

            # The number of the record of +bg+'s first map, the others following in order, made the
            # first time it is asked for.
            def first_big_record(bg)
              @big_firsts[bg.object_id] ||= begin
                changes = keep_map_changes(bg) if map_changed_by_game?(bg)
                first = @big_records.length
                bg.every_map.each { |map| @big_records << big_record(bg, map, changes) }
                first
              end
            end

            def big_record(bg, map, changes)
              columns, rows = TileMap.size_of(map)
              row_words = Array.new(rows) do |row|
                tiles = Array(map[row])
                Array.new(columns) { |column| cell_word_of(bg, tiles[column]) }
              end
              Record.new(columns: columns, rows: rows, row_words: row_words, changes: changes)
            end

            # Where work RAM keeps what the game changes of +bg+'s maps, big enough for the widest
            # and the tallest of them; nil where no `set_tile` writes a cell of them.
            def keep_map_changes(bg)
              words = map_words_written(bg)
              return if words.empty?

              bits = BITS_FOR_WORDS.find { |most, _| words.length <= most }&.last or
                raise LoweringError, too_many_words_written_message(bg)
              columns, rows = biggest_map_size(bg)
              stride = ((columns * bits) + 7) / 8
              number = @big_firsts.size + 1
              place = @memory.reserve("the record of changes to background #{bg.name.inspect} (#{number})", rows + (rows * stride))
              Changes.new(flags: place, codes_at: place + rows, words_label: "big map words #{number}",
                          codes: words.each_with_index.to_h { |word, at| [word, at + 1] }, bits: bits, stride: stride, rows: rows)
            end

            # Every word a `set_tile` can write to a cell of +bg+'s maps.
            def map_words_written(bg)
              tiles = @set_tiles_by_name.fetch(bg.name).flat_map(&:tiles_named)
              tiles.select { |tile| tile.nil? || tile < bg.tiles.length }.map { |tile| cell_word_of(bg, tile) }.uniq
            end

            def too_many_words_written_message(bg)
              "The game writes more than #{BITS_FOR_WORDS.last.first} different cells to the map of background " \
                ":#{bg.name} with `set_tile`. The Sega Genesis has 64K of work memory, and the build keeps which " \
                "one each cell of a big map holds in a byte. To fix this, write fewer different tiles to it."
            end

            def big_record_label(index) = "big map record #{index}"

            # The record of +bg+'s map showing, added to +register+, which holds its first map's.
            # D4 is used.
            def emit_add_shown_record(bg, register)
              return if bg.every_map.size == 1

              @asm.move(:l, var(shown_map_variable(bg)), @asm.d(4))
              @asm.lsl(:l, 5, @asm.d(4)) # Runtime::BigMaps::RECORD_BYTES a map
              @asm.add(:l, @asm.d(4), register)
            end

            def emit_first_map_shown(name) = store_number(name, 0)

            # +bg+'s map showing put on its plane, its view worked out as the pass ends.
            def emit_big_put_up(bg, reset_view)
              first = LabelAddress.new(big_record_label(first_big_record(bg)))
              runtime_call("rt_big_put_up", [Build.int(layer_of(bg)), first, Build.int(reset_view)]) do
                emit_add_shown_record(bg, @asm.d(1))
              end
            end

            # The cells changed on +bg+'s maps let go, so they are as declared.
            def emit_big_forget(bg)
              record = first_big_record(bg)
              return unless @big_records.fetch(record).changes

              @asm.lea(@asm.abs_l(big_record_label(record)), @asm.a(2))
              call_routine("rt_big_forget")
            end

            # Reference#exec_show_map for a big map: a number naming no map leaves the map showing.
            def emit_show_big_map(bg, node)
              which = keep_local(:map)
              value(node.which)
              store(which)
              done = fresh("map_shown")
              emit_jump_unless_below(which, bg.every_map.size, done)
              value(Build.var_ref(which))
              store(shown_map_variable(bg))
              emit_big_forget(bg)
              emit_put_up(bg, 0, reset_view: 0)
              @asm.label(done)
            end

            # A cell of a big map changed: rt_big_set_cell, which checks it against the map showing,
            # keeps its code, and writes it on the plane where the view holds it.
            def emit_set_big_tile(bg, node)
              record = first_big_record(bg)
              changes = @big_records.fetch(record).changes or return
              if node.picked?
                codes = PickedTile.words(node) { |tile| changes.codes.fetch(cell_word_of(bg, tile)) if tile < bg.tiles.length } or return
              else
                return if node.tile && node.tile >= bg.tiles.length

                codes = nil
              end

              outside = fresh("cell_outside")
              code = codes ? node.picked_by : Build.int(changes.codes.fetch(cell_word_of(bg, node.tile)))
              runtime_call("rt_big_set_cell", [node.col, node.row, code, Build.int(layer_of(bg))]) do
                emit_code_picked(codes, node.picks_from, outside) if codes
                @asm.lea(@asm.abs_l(big_record_label(record)), @asm.a(2))
                emit_add_shown_record(bg, @asm.a(2))
              end
              @asm.label(outside)
            end

            # D2, the number a tile is picked by, made its cell's code from a table of +codes+
            # (Picture#emit_set_picked_tile_of says how), or a jump to +outside+ where it stands for
            # no tile.
            def emit_code_picked(codes, picks_from, outside)
              table = @cell_tables[codes] ||= "cells #{@cell_tables.length + 1}"
              @asm.sub(:l, @asm.imm(picks_from), @asm.d(2)) unless picks_from.zero?
              @asm.cmp(:l, @asm.imm(codes.length), @asm.d(2))
              @asm.branch(:cc, outside)
              @asm.add(:l, @asm.d(2), @asm.d(2)) # two bytes a word
              @asm.lea(@asm.abs_l(table), @asm.a(0))
              @asm.move(:w, @asm.idx(0, 0, 2), @asm.d(2))
              return unless codes.include?(PickedTile::NO_CELL)

              @asm.cmp(:w, @asm.imm(PickedTile::NO_CELL), @asm.d(2))
              @asm.branch(:eq, outside)
            end

            # The records, the cells of each map, the words each background's codes stand for and a
            # row of empty cells. Nothing for a game with no big map.
            def big_map_sections
              return [] if @big_records.empty?

              table = M68000.new("art big maps", holds: Picture::ART)
              cells = @big_records.each_with_index.map do |record, index|
                emit_big_record(table, record, index)
                big_cells_section(record, index)
              end
              words = @big_records.filter_map(&:changes).uniq.map { |changes| big_words_section(changes) }
              zeros = M68000.new(Runtime::BigMaps::ZEROS, holds: Picture::ART)
              zeros.label(Runtime::BigMaps::ZEROS)
              zeros.data_words(Array.new(Runtime::BigMaps::PLANE_COLUMNS, 0))
              [table.section, *cells, *words, zeros.section]
            end

            # A map's record, laid out as Runtime::BigMaps reads it.
            def emit_big_record(table, record, index)
              table.label(big_record_label(index))
              table.data_longs("big map cells #{index}")
              table.data_words(record.columns, record.rows)
              changes = record.changes
              return table.data_longs(0, 0, 0, 0, 0, 0) unless changes # to RECORD_BYTES

              per_byte = 8 / changes.bits
              table.data_longs(changes.flags, changes.codes_at, changes.words_label)
              table.data_words(changes.stride, per_byte.bit_length - 1, per_byte - 1, (1 << changes.bits) - 1,
                               changes.rows, changes.bits)
            end

            def big_cells_section(record, index)
              label = "big map cells #{index}"
              cells = M68000.new(label, holds: Picture::ART)
              cells.label(label)
              record.row_words.each { |words| cells.data_words(words) }
              cells.section
            end

            def big_words_section(changes)
              words = M68000.new(changes.words_label, holds: Picture::ART)
              words.label(changes.words_label)
              words.data_words(0, changes.codes.keys) # code nought is the map's own
              words.section
            end
          end
        end
      end
    end
  end
end
