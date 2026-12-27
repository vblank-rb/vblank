# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        class Lowering
          # A background whose map is bigger than the console's grid, or whose maps differ in size
          # (IR::TileMap.streams?), brought into view as the view moves (Runtime::BigMaps, which
          # says how).
          #
          # Each of its maps is a record: the cells' words in the cartridge, row after row, and a
          # table of where each row is. A background whose cells the game changes (`set_tile`) has a
          # copy in work RAM as well, one for all its maps, which holds the map showing; its
          # records' tables point into it. The copy is made again from the cartridge where the
          # interpreter goes back to the declared map: when the game starts, when `show_map` names a
          # map, and when a scene takes over.
          #
          # A status bar never scrolls, so one whose maps differ in size is put up whole, like any
          # other, and only its `set_tile` needs to know which map is showing.
          module BigMaps
            # One map of a background: its size in cells, the pixels a cell is across as a power of
            # two, each row's words, each column's too for a map the game changes no cell of (nil
            # for one it does), and where work RAM keeps it (nil where the game changes none).
            Record = Data.define(:columns, :rows, :shift, :row_words, :column_words, :copy)

            # The most one kept map can take: a place in work RAM stays in one 64K bank.
            MOST_KEPT_BYTES = 0x10000

            private

            # Whether +bg+'s maps are brought into view as the view moves.
            def streamed?(bg) = bg.streams? && !bg.bar?

            # Whether the game changes cells of +bg+.
            def changed_by_game?(bg) = @set_tiles_by_name.key?(bg.name)

            # What a game's big maps cannot be: wider or taller than the view is followed, or, for
            # one the game changes, more than work RAM keeps.
            def refuse_big_map_too_big!(bg)
              most = Runtime::BigMaps::MOST_CELLS_EACH_WAY
              sizes = bg.every_map.map { |map| TileMap.size_of(map) }
              if sizes.any? { |columns, rows| columns > most || rows > most }
                raise LoweringError, "Background :#{bg.name} has a map more than #{most} cells across or down. The " \
                                     "Super Nintendo build holds a map of #{most} cells each way at most. To fix " \
                                     "this, cut the map into smaller ones."
              end
              return unless changed_by_game?(bg) && sizes.any? { |columns, rows| columns * rows * 2 > MOST_KEPT_BYTES }

              raise LoweringError, "The game changes cells of background :#{bg.name} with `set_tile`, and its map has " \
                                   "more than #{MOST_KEPT_BYTES / 2} cells. A Super Nintendo has 128K of work memory, " \
                                   "and the build keeps a changed map in 64K of it, two bytes a cell. To fix this, " \
                                   "use a map of #{MOST_KEPT_BYTES / 2} cells or fewer, or change no cell of it."
            end

            # The record of +bg+'s first map, the others following in order, made the first time it
            # is asked for.
            def first_stream_record(bg)
              @stream_firsts[bg.object_id] ||= begin
                maps = bg.every_map.map { |map| stream_map_cells(bg, map) }
                copy = changed_by_game?(bg) ? keep_stream_copy(bg, maps) : nil
                first = @stream_records.length
                shift = bg.tile_w == Picture::BIG_TILE ? 4 : 3
                maps.each do |columns, rows, cells|
                  @stream_records << stream_record(columns, rows, shift, cells, copy)
                end
                first
              end
            end

            # +map+ of +bg+'s as [columns, rows, each row's words as numbers].
            def stream_map_cells(bg, map)
              columns, rows = TileMap.size_of(map)
              cells = Array.new(rows) do |row|
                tiles = Array(map[row])
                Array.new(columns) { |column| Art.cell_word(placed_cell_of(bg, tiles[column])) }
              end
              [columns, rows, cells]
            end

            def stream_record(columns, rows, shift, cells, copy)
              down = copy ? nil : cells.transpose.map { |column| column.pack("v*").freeze }.freeze
              Record.new(columns: columns, rows: rows, shift: shift, row_words: cells.map { |row| row.pack("v*").freeze }.freeze,
                         column_words: down, copy: copy)
            end

            # Where work RAM keeps the map of +bg+ showing: room for its biggest.
            def keep_stream_copy(bg, maps)
              cells = maps.map { |columns, rows, _| columns * rows }.max
              name = "the map of background :#{bg.name} the game changes (#{@stream_firsts.size + 1})"
              @memory.reserve_changed_map(name, cells * 2, background: bg.name, cells: cells)
            end

            # The record of +bg+'s map showing, as a number the game works out.
            def stream_record_shown(bg)
              first = first_stream_record(bg)
              return Build.int(first) if bg.every_map.size == 1

              Build.binop(:+, Build.int(first), Build.var_ref(shown_map_variable(bg)))
            end

            # Where the lowering keeps which of +bg+'s maps is showing, a number of its own: 0 at
            # power-on and each time a scene puts it up, and each map `show_map` names.
            def shown_map_variable(bg) = @shown_maps.fetch(bg.object_id)

            def keep_shown_maps
              backgrounds_declared.select(&:streams?).each do |bg|
                @shown_maps[bg.object_id] ||= keep_local(:"map_shown_#{@shown_maps.size}")
              end
            end

            # A scene taking over shows the first map of each of +scenery+ again.
            def emit_first_maps_shown(scenery)
              scenery.select(&:streams?).each { |bg| store_number(place_of(shown_map_variable(bg)), 0) }
            end

            def emit_stream_up(bg, record, flags)
              runtime_call("rt_stream_up", [Build.int(layer_of(bg)), record, Build.int(flags)])
            end

            # The kept copy of +bg+'s map +number+ made from the cartridge again, as declared.
            def emit_stream_copy(bg, number)
              emit_record_copy(first_stream_record(bg) + number)
            end

            def emit_record_copy(index)
              record = @stream_records.fetch(index)
              return unless record.copy

              per = stream_rows_per_part(record)
              record.row_words.each_slice(per).with_index do |rows, part|
                Runtime::BigMaps.emit_copy(@asm, stream_part_label(index, part), rows.sum(&:bytesize),
                                           record.copy + (part * per * record.columns * 2))
              end
            end

            # A cell of a big map changed: rt_stream_set_cell, which checks it against the map
            # showing and writes it in the kept copy, and on screen where the view holds it.
            def emit_stream_cell(node, bg, &word_of)
              first_stream_record(bg)
              columns, rows = bg.every_map.map { |map| TileMap.size_of(map) }.transpose.map(&:max)
              outside, column, row = emit_cell_place_kept(node, columns, rows)
              word = yield outside
              @asm.sta(@asm.direct(Memory.register(3))) unless word
              [@asm.imm(layer_of(bg)), at_place(place_of(column)), at_place(place_of(row)), word && @asm.imm(word)]
                .each_with_index do |from, i|
                  next unless from

                  @asm.lda(from)
                  @asm.sta(@asm.direct(Memory.register(i)))
                end
              emit_record_shown_into(bg, Memory.register(4))
              call_routine("rt_stream_set_cell")
              @asm.label(outside)
            end

            # #stream_record_shown's low half, into +register+, with no sum but the record of the first.
            def emit_record_shown_into(bg, register)
              first = first_stream_record(bg)
              if bg.every_map.size == 1
                @asm.lda(first)
              else
                @asm.lda(at_place(place_of(shown_map_variable(bg))))
                @asm.clc
                @asm.adc(first)
              end
              @asm.sta(@asm.direct(register))
            end

            # A status bar whose maps differ in size: its cell checked against the map showing.
            def emit_cell_noted_by_map(node, bg, &word_of)
              done = fresh("cell_of_map")
              bg.every_map.each_with_index do |map, number|
                other = fresh("cell_other_map")
                jump_unless(Build.binop(:==, Build.var_ref(shown_map_variable(bg)), Build.int(number)), other)
                columns, rows = TileMap.size_of(map)
                emit_cell_checked(node, bg, columns, rows, &word_of)
                @asm.brl(done)
                @asm.label(other)
              end
              @asm.label(done)
            end

            # The records' table and what it names, and the copies made at power-on. Nothing for a
            # game with no big map.
            def stream_sections
              return [] unless Picture.big_maps?(@program)

              table = W65816.new(Runtime::BigMaps::TABLE_LABEL, holds: Picture::ART)
              table.label(Runtime::BigMaps::TABLE_LABEL)
              sections = []
              @stream_records.each_with_index do |record, index|
                table.data_words(record.columns, record.rows)
                table.data_longs(stream_rows_label(index))
                table.data_bytes(record.shift)
                record.column_words ? table.data_longs(stream_columns_label(index)) : table.data_bytes(0, 0, 0)
                table.data_bytes(0, 0, 0, 0, 0) # a record is sixteen bytes
                sections.concat(stream_record_sections(record, index))
              end
              table.data_bytes(0) # a table of no records is still a place
              [table.section, *sections, stream_copies_section]
            end

            # A record's rows, in parts that each fit a bank, and its table of rows.
            def stream_record_sections(record, index)
              per = stream_rows_per_part(record)
              parts = record.row_words.each_slice(per).with_index.map do |rows, part|
                data = W65816.new(stream_part_label(index, part), holds: Picture::ART)
                data.label(stream_part_label(index, part))
                rows.each_with_index do |words, row|
                  data.label(stream_row_label(index, (part * per) + row))
                  data.data_bytes(words.bytes)
                end
                data.section
              end
              [*parts, stream_row_table(record, index, per), *stream_column_sections(record, index)]
            end

            # A record's columns, in parts that each fit a bank, and its table of columns; nothing
            # for a map the game changes, whose columns are read from its copy.
            def stream_column_sections(record, index)
              return [] unless record.column_words

              per = Linker::BANK_SIZE / [record.rows * 2, 1].max
              table = W65816.new(stream_columns_label(index), holds: Picture::ART)
              table.label(stream_columns_label(index))
              parts = record.column_words.each_slice(per).with_index.map do |columns, part|
                label = "stream map #{index} columns part #{part}"
                data = W65816.new(label, holds: Picture::ART)
                data.label(label)
                columns.each_with_index do |words, column|
                  at = "stream map #{index} column #{(part * per) + column}"
                  data.label(at)
                  data.data_bytes(words.bytes)
                  table.data_longs(at)
                  table.data_bytes(0)
                end
                data.section
              end
              [*parts, table.section]
            end

            def stream_row_table(record, index, per)
              table = W65816.new(stream_rows_label(index), holds: Picture::ART)
              table.label(stream_rows_label(index))
              record.rows.times do |row|
                if record.copy
                  at = record.copy + (row * record.columns * 2)
                  table.data_words(at & 0xFFFF)
                  table.data_bytes(at >> 16, [record.rows - row, 255].min)
                else
                  table.data_longs(stream_row_label(index, row))
                  table.data_bytes([per - (row % per), record.rows - row, 255].min)
                end
              end
              table.section
            end

            def stream_copies_section
              @asm = W65816.new(Runtime::BigMaps::START_LABEL, holds: ROUTINES)
              @asm.label(Runtime::BigMaps::START_LABEL)
              @stream_firsts.values.each { |first| emit_record_copy(first) }
              @asm.rtl
              @asm.section
            end

            def stream_rows_per_part(record) = Linker::BANK_SIZE / [record.columns * 2, 1].max

            def stream_rows_label(index) = "stream map #{index} rows"

            def stream_columns_label(index) = "stream map #{index} columns"

            def stream_part_label(index, part) = "stream map #{index} part #{part}"

            def stream_row_label(index, row) = "stream map #{index} row #{row}"
          end
        end
      end
    end
  end
end
