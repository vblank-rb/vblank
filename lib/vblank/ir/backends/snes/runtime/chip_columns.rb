# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # A picture's column stretched down the screen, on the super FX: the walls of a first-person
          # view, painted by the chip (a cartridge with that chip, a routine marked `on_chip: true`).
          #
          # The picture is paint's, in the chip's RAM (ChipPaint): tiles of eight bits a pixel, 32 to
          # a row of them, each keeping its pixels in planes. One pixel is a bit in each of eight
          # bytes, and the eight pixels of a tile's row share those same eight bytes. So a column
          # painted on its own costs eight bytes read and eight written for every pixel, while eight
          # columns side by side in one tile cost eight bytes written for every eight pixels. That is
          # what this does: the columns a run draws are held back, eight neighbours at a time, and
          # painted a row of eight pixels at a time.
          #
          # Holding back. ChipCode writes each column the game draws (its x, top and height, where
          # the picture's column starts in the cartridge, the picture's height, how many columns
          # wide the strip is and whether the picture has see-through pixels) onto a queue, and
          # calls PROCESS when the queue is full and FINISH as the run ends. PROCESS works out what
          # the console's lowering works out for a column (Lowering::Paint#emit_column_walk): the
          # step down the picture, the rows inside the area, and where the walk stands at the first
          # of them. Each column of the strip inside the area goes into a SLOT of the batch, the
          # slot of its place in its tile, and the batch is painted (PAINT) when a column with rows
          # to show comes that belongs to another tile or to a slot already taken, and as the run
          # ends. Nothing else a run on the chip does reads the screen, so painting later paints the
          # same picture.
          #
          # Painting a batch. First the tiles it covers are made ready, as Paint's rt_paint_mark
          # does (READY, below). Then each slot's column is walked down the picture into a scratch
          # column of bytes, a byte a pixel, one column of them for each slot (WALKS). Then the
          # chip's PLOT paints the batch's rows from those bytes, a row of eight at a time (PLOT):
          # plot keeps the pixels of a tile's row and writes the row's eight bytes once all eight
          # are in, or reads them first and writes back only its own when fewer are.
          #
          # Plot leaves a pixel of place 0 as it was. So the chip's own table of a picture's columns
          # (Lowering::Paint#column_sections) has place 0 for a see-through pixel, and its black
          # painted from another place of the same black (PaintedArt#place_never_nought). A ragged
          # batch, with a slot empty or a column whose top or bottom is not the others', fills its
          # scratch columns with nought first, so what no column covers is left as it was too.
          #
          # Plot's layout is not paint's, but one of its layouts can be made to land on Paint's. In
          # its "OBJ" layout PLOT takes the tile for (x, y) as y's top bit, then x's, then y's next
          # four bits, then x's next four, 64 bytes a tile from the start of the chip's RAM (fullsnes,
          # "SNES Cart GSU-n Bitmap"; bsnes, SuperFX::flushPixelCache). Paint's tile for a row r and a
          # tile column t is r / 8 * 32 + t. So the screen's (8t + p, r) is plotted at
          #
          #   x = (r & 64) * 2 | (t & 15) * 8 | p
          #   y = (r & 128) | (r & 56) * 2 | (t & 16) / 2 | (r & 7)
          #
          # which names the same tile, the same row in it and the same pixel of the row. Within a
          # tile's row of the screen x counts on by one, as PLOT moves on by itself, and y is the
          # same; a row down inside a tile is y one more.
          #
          # First, the tiles the batch covers are made ready. A tile of an older generation is the
          # clear colour throughout whatever its bytes hold, so before any of it is painted its 64
          # bytes are made the clear colour's and its generation this one. A tile the batch paints
          # every pixel of (a batch that is not ragged, with no see-through pixels, and a tile from
          # its top to its bottom) is not filled first: every byte of it is written anyway. Such a
          # tile's cell of the
          # map, in work RAM, still shows the clear tile, which the chip cannot change: the tile goes
          # on the list READIED, and the console points its cell back at it when the chip stops
          # (Lowering::Chip). Each row of tiles keeps the leftmost and rightmost tile changed since
          # the last blank (Paint's DIRTY), which the console copies in before the run and back after.
          #
          # The chip's quick memory. Code the chip runs from its 512-byte cache takes a cycle a byte,
          # and from the ROM five (fullsnes, "SNES Cart GSU-n Code-Cache"; bsnes,
          # SuperFX::readOpcode). CACHE makes the 512 bytes from where it stands the quick ones, and
          # marks them empty when they move (fullsnes: "All Code-Cache lines are marked as empty
          # when executing CACHE"), so each byte is read from the ROM once and then runs quick.
          # Nothing here fits in 512 bytes at once, so there are two stretches, each behind its own
          # CACHE: the queue's code for a column (QUEUE_CACHED: DIVIDE, then what every column runs,
          # then what runs once a batch or seldom), and the painting's (PAINT: the walks and the
          # rows for every pixel, PLOT and READY for every row of tiles, then the batch's own). The
          # queue asks for its stretch back after each batch it paints. Loops are kept as loops,
          # not written out, so that each stretch fits; the walk's alone writes out two rows a turn,
          # the time it saves being worth its bytes.
          module ChipColumns
            PROCESS = "chip columns process"
            FINISH = "chip columns finish"
            START = "chip columns start"
            PAINT = "chip columns paint"
            QUEUE_CACHED = "chip columns queue cached"
            READY = "chip columns ready"
            WALKS = "chip columns walks"
            PLOT = "chip columns plot"
            DIVIDE = "chip columns divide"

            # A column on the queue, as ChipCode writes it and #emit_column reads it. Its words, in
            # order: its x and its height (32 bits each), the picture's height, its top (32 bits),
            # where the picture's column starts in the cartridge (TEXELS, then its bank), whether
            # the picture has see-through pixels, and how many columns wide the strip is (ACROSS).
            # The numbers here are where the words named are, in bytes, and ENTRY the size of it
            # all.
            X = 0
            HEIGHT = 4
            TOP = 10
            TEXELS = 14
            ACROSS = 20
            ENTRY = 22
            QUEUE_ENTRIES = 16

            # A column of the batch, a slot of it, in the order #emit_column writes it and the walk
            # reads it: how many rows (nought in a slot not taken), its first row on the screen,
            # where the walk stands at the first (65536ths of a row of the picture, low half first)
            # and its step, and where the picture's column is in the cartridge.
            SLOT_ROWS = 0
            SLOT = 16
            SLOTS = 8

            # What +memo+ keeps: the last picture height and column height (32 bits) and the step
            # (32 bits) they came to; then, from here, the last first row shown (32 bits) that was
            # not the column's own top, and where the walk stood at it with that step (32 bits).
            MEMO_FIRST = 10
            MEMO = MEMO_FIRST + 8

            # A scratch column of bytes for each slot, as tall as the screen.
            SCRATCH_COLUMN = Paint::HEIGHT
            # PLOT's settings (POR): place 0 left as it was (bit 0 clear), in the OBJ layout (bit 4).
            PLOT_SETTINGS = 0x10

            # The 16-bit places in the chip's RAM it uses. +queue+ (QUEUE_ENTRIES of ENTRY bytes),
            # +queue_end+ where the next goes; +slots+ (SLOTS of SLOT bytes) and the +count+ of the
            # batch's slots taken, its tile +column+, its +top+ row and +bottom+ (just past),
            # whether it is +ragged+ and whether it has +holes+ (see-through pixels); +memo+, the
            # last sums worked out (MEMO_FIRST); +scratch+, the scratch columns;
            # +state+, words for the routines' own use; and what the console hands over of the
            # painted screen: the screen's +generation+, the clear colour's four words of planes
            # (+clear+), each row of tiles' leftmost and rightmost changed tile (+dirty+), the tiles
            # made ready (+readied+, after +readied_count+, the bytes of it in use), and the +area+
            # painting is held to (left, top, right, bottom, four bytes each).
            Places = Data.define(:queue, :queue_end, :slots, :count, :column, :top, :bottom, :ragged, :holes,
                                 :memo, :scratch, :state, :generation, :clear, :dirty, :readied_count,
                                 :readied, :area) do
              def area_left = area[0]
              def area_top = area[1]
              def area_right = area[2]
              def area_bottom = area[3]
              def queue_limit = queue + (QUEUE_ENTRIES * ENTRY)
            end

            # The words of +state+: where PROCESS is on the queue, the ways back of process, finish,
            # PAINT and PLOT, the row PLOT is at, the batch's PLOT x and y for its tile column, and
            # how many rows the batch has.
            STATE = %i[at process_back finish_back paint_back plot_back row x_base y_base ready_rows].freeze
            STATE_BYTES = STATE.length * 2

            # The bytes of each of Places, for ChipCode to keep them.
            BYTES = { queue: QUEUE_ENTRIES * ENTRY, queue_end: 2, slots: SLOTS * SLOT, count: 2, column: 2, top: 2,
                      bottom: 2, ragged: 2, holes: 2, memo: MEMO,
                      scratch: SLOTS * SCRATCH_COLUMN, state: STATE_BYTES }.freeze

            # The generations' place as the chip counts it, from the start of its RAM.
            GENERATIONS = ChipPaint::GENERATIONS - ChipPaint::COPY

            module_function

            # The routines into +gsu+. +multiply+ is the label of ChipSums's multiplication.
            def emit(gsu, places, multiply:)
              emit_start(gsu, places)
              emit_finish(gsu, places)
              gsu.label(PROCESS)
              gsu.sm(state(places, :process_back), 11)
              emit_call(gsu, QUEUE_CACHED)
              gsu.iwt(10, places.queue)
              emit_jump(gsu, "chip columns next entry")
              emit_queue_code(gsu, places, multiply)
              emit_paint_code(gsu, places)
            end

            # The code for a column on the queue, behind QUEUE_CACHED, which puts it in the quick
            # memory and returns. Every column runs it, and painting moves the quick memory to its
            # own code, so the queue asks for it back after each batch.
            def emit_queue_code(gsu, places, multiply)
              gsu.label(QUEUE_CACHED)
              gsu.cache
              emit_return(gsu)
              emit_divide(gsu)
              emit_entries(gsu, places, multiply)
            end

            # The code that paints a batch, behind PAINT, which puts it in the quick memory: what
            # runs for every pixel first, then every row of tiles, then the batch's own.
            def emit_paint_code(gsu, places)
              gsu.label(PAINT)
              gsu.cache
              emit_jump(gsu, "chip columns paint batch")
              emit_walks(gsu, places)
              emit_plot(gsu, places)
              emit_ready(gsu, places)
              emit_paint(gsu, places)
            end

            # The word of +places+'s state for +what+ (STATE).
            def state(places, what) = places.state + (STATE.index(what) * 2)

            def emit_call(gsu, label)
              gsu.link(4)
              gsu.iwt(15, label)
              gsu.nop
            end

            def emit_return(gsu)
              gsu.jmp(11)
              gsu.nop
            end

            # START: the queue and the batch empty, and nothing worked out yet.
            def emit_start(gsu, places)
              gsu.label(START)
              gsu.iwt(0, places.queue)
              gsu.sm(places.queue_end, 0)
              gsu.ibt(0, 0)
              [places.count, places.ragged, places.holes, places.memo, places.memo + 2, places.memo + 4].each { |at| gsu.sm(at, 0) }
              SLOTS.times { |slot| gsu.sm(places.slots + (slot * SLOT) + SLOT_ROWS, 0) }
              emit_return(gsu)
            end

            # FINISH: the queue worked through and the batch painted.
            def emit_finish(gsu, places)
              gsu.label(FINISH)
              gsu.sm(state(places, :finish_back), 11)
              emit_call(gsu, PROCESS)
              gsu.lm(0, places.count)
              gsu.moves(0, 0)
              gsu.beq("chip columns finished")
              gsu.nop
              emit_call(gsu, PAINT)
              gsu.label("chip columns finished")
              gsu.lm(11, state(places, :finish_back))
              emit_return(gsu)
            end

            # The walk: R12 rows of the picture's column at R3 (in the bank ROMB has) into the
            # scratch bytes from R8 on, the walk standing at R5:R4 and stepping R7:R6 a row.
            #
            # R14 is the walk's whole part, with the column's start added in, so that stepping it
            # starts the read of the cartridge that GETB takes, five cycles later (fullsnes, "SNES
            # Cart GSU-n Other Caches"), which the store and the next step's fraction fill. That
            # fraction's carry waits through them for the next row's ADC: none of them changes it.
            #
            # Two rows each time round, begun at the second when there is an odd number of them.
            def emit_walk(gsu)
              gsu.from(5).to(14).add(3)
              gsu.iwt(13, "chip columns walk rows")
              gsu.with(12).lsr
              gsu.bcc("chip columns walk even")
              gsu.nop
              gsu.inc(12)
              gsu.with(4).add(6)
              gsu.bra("chip columns walk row")
              gsu.nop
              gsu.label("chip columns walk even")
              gsu.with(4).add(6)
              gsu.label("chip columns walk rows")
              emit_walk_row(gsu)
              gsu.inc(8)
              gsu.label("chip columns walk row")
              emit_walk_row(gsu)
              gsu.loop
              gsu.inc(8)
            end

            def emit_walk_row(gsu)
              gsu.getb
              gsu.with(14).adc(7)
              gsu.stb(8)
              gsu.with(4).add(6)
            end

            # Rows: R12 rows of eight pixels plotted from the scratch columns, at R3 to R10, from
            # PLOT's x in R11 and y in R2.
            def emit_rows(gsu)
              gsu.iwt(13, "chip columns row")
              gsu.label("chip columns row")
              gsu.move(1, 11)
              (3..10).each do |pointer|
                gsu.ldb(pointer)
                gsu.inc(pointer)
                gsu.color
                gsu.plot
              end
              gsu.loop
              gsu.inc(2)
            end

            # The queue worked through from PROCESS's first, a column at a time (#emit_column), and
            # emptied. What most columns run comes first, so that it stays inside the quick memory;
            # what runs once a batch or seldom (+cold+, each a block of code that jumps back) comes
            # after it all.
            #
            # R10 is the column on the queue, moved on word by word as the column is read, so that
            # it is at the next one when this one is done. Painting keeps it in the state's +at+.
            def emit_entries(gsu, places, multiply)
              cold = []
              gsu.label("chip columns next entry")
              gsu.lm(0, places.queue_end)
              gsu.from(10).cmp(0)
              gsu.bne("chip columns entry")
              gsu.nop
              emit_jump(gsu, "chip columns queue done")
              gsu.label("chip columns entry")
              emit_column(gsu, places, multiply, cold)
              cold.each(&:call)
              gsu.label("chip columns queue done")
              gsu.iwt(0, places.queue)
              gsu.sm(places.queue_end, 0)
              gsu.lm(11, state(places, :process_back))
              emit_return(gsu)
            end

            # The column at R10 on the queue, as Lowering::Paint#emit_column_walk works it out, into
            # the batch. The words of the queue are in the order they are read here. A strip wider
            # than one column is its first column done, then the same words on the queue made the
            # rest of the strip and read again (#emit_rest_of_strip).
            #
            # Registers, once read, a number of two registers written high half first: R4:R3 the
            # column's height, R5 its slot, R7:R6 the step, R9:R8 its top (then R8 its first row on
            # the screen), R2 the picture's height until R2:R1 is the first row of it shown and then
            # where the walk stands there, R13:R12 the row just past the last one shown (then R12
            # how many rows are shown, and after #emit_join the screen row just past the last).
            def emit_column(gsu, places, multiply, cold)
              emit_find_slot(gsu, places, cold)
              emit_step(gsu, places, cold)
              emit_work_out_rows(gsu, places)
              emit_slot_words(gsu, [12, 8])
              emit_join(gsu, places, cold)
              emit_walk_start(gsu, places, cold, multiply: multiply)
              emit_slot_words(gsu, [1, 2, 6, 7])
              2.times do # where the picture's column is, TEXELS and BANK
                emit_words_read(gsu, [0])
                emit_slot_words(gsu, [0])
              end
              emit_words_read(gsu, [0])
              gsu.moves(0, 0)
              gsu.bne("chip columns see-through")
              gsu.nop
              gsu.label("chip columns beside")
              emit_words_read(gsu, [0])
              gsu.dec(0)
              gsu.bne("chip columns next across")
              gsu.nop
              emit_jump(gsu, "chip columns next entry")
              emit_rest_of_strip(gsu)
              gsu.label("chip columns see-through")
              gsu.sm(places.holes, 0)
              emit_jump(gsu, "chip columns beside")
            end

            # The next words of the column on the queue into +registers+.
            def emit_words_read(gsu, registers)
              registers.each do |register|
                gsu.to(register).ldw(10)
                2.times { gsu.inc(10) }
              end
            end

            # +registers+ into the next words of the slot at R5.
            def emit_slot_words(gsu, registers)
              registers.each do |register|
                gsu.from(register).stw(5)
                2.times { gsu.inc(5) }
              end
            end

            # A jump anywhere, for where a branch may not reach.
            def emit_jump(gsu, label)
              gsu.iwt(15, label)
              gsu.nop
            end

            # The strip's first column is done and R0 more are left, above nought: the column on the
            # queue made those, one column further right, and done again.
            def emit_rest_of_strip(gsu)
              gsu.label("chip columns next across")
              2.times { gsu.dec(10) }
              gsu.stw(10)
              gsu.ibt(0, ACROSS - X)
              gsu.with(10).sub(0)
              gsu.to(1).ldw(10)
              gsu.inc(1)
              gsu.from(1).stw(10)
              gsu.bne("chip columns x on")
              gsu.nop
              2.times { gsu.inc(10) }
              gsu.ldw(10)
              gsu.inc(0)
              gsu.stw(10)
              2.times { gsu.dec(10) }
              gsu.label("chip columns x on")
              emit_jump(gsu, "chip columns entry")
            end

            # The slot in R5 the column's x gives it, when it is inside the area across. The batch
            # is painted first when the column is of another tile than the batch's or of a slot
            # already taken, and then the column is begun again. A column with no row inside the
            # area is dropped instead, with no batch painted for it.
            def emit_find_slot(gsu, places, cold)
              emit_words_read(gsu, [1, 0])
              gsu.moves(0, 0)
              gsu.bne("chip columns outside")
              gsu.nop
              gsu.lm(0, places.area_left)
              gsu.from(1).cmp(0)
              gsu.bcc("chip columns outside")
              gsu.nop
              gsu.lm(0, places.area_right)
              gsu.from(1).cmp(0)
              gsu.bcc("chip columns inside")
              gsu.nop
              gsu.label("chip columns outside")
              gsu.ibt(0, ACROSS - HEIGHT)
              gsu.with(10).add(0)
              emit_jump(gsu, "chip columns beside")
              gsu.label("chip columns inside")
              # R3 the tile column.
              gsu.from(1).to(3).lsr
              2.times { gsu.with(3).lsr }
              gsu.from(1).to(5).and_(gsu.imm(7))
              4.times { gsu.with(5).add(5) }
              gsu.iwt(0, places.slots)
              gsu.with(5).add(0)
              gsu.lm(0, places.column)
              gsu.cmp(3)
              gsu.bne("chip columns another tile")
              gsu.nop
              gsu.ldw(5)
              gsu.moves(0, 0)
              gsu.beq("chip columns slot found")
              gsu.nop
              emit_jump(gsu, "chip columns painted first")
              gsu.label("chip columns another tile")
              emit_jump(gsu, "chip columns new tile")
              gsu.label("chip columns slot found")
              cold << lambda do
                gsu.label("chip columns new tile")
                gsu.lm(0, places.count)
                gsu.moves(0, 0)
                gsu.bne("chip columns painted first")
                gsu.nop
                gsu.sm(places.column, 3)
                emit_jump(gsu, "chip columns slot found")
                gsu.label("chip columns painted first")
                # Whether the column shows, asked only here, where painting would be wasted on one
                # that does not: its words read on to TEXELS, and back to X for painting.
                emit_words_read(gsu, [3, 4])
                2.times { gsu.inc(10) } # past the picture's height
                emit_compare_rows(gsu, places, shown: "chip columns shows")
                emit_drop_column(gsu)
                gsu.label("chip columns shows")
                gsu.with(10).sub(gsu.imm(TEXELS - X))
                gsu.sm(state(places, :at), 10)
                emit_call(gsu, PAINT)
                emit_call(gsu, QUEUE_CACHED)
                gsu.lm(10, state(places, :at))
                emit_jump(gsu, "chip columns entry")
              end
            end

            # R4:R3 the column's height, and the step in R7:R6, the picture's height in 65536ths
            # over it: the last one again, for the same heights.
            def emit_step(gsu, places, cold)
              memo = places.memo
              emit_words_read(gsu, [3, 4, 2])
              [[memo, 2], [memo + 2, 3], [memo + 4, 4]].each do |at, register|
                gsu.lm(0, at)
                gsu.cmp(register)
                gsu.bne("chip columns step unknown")
                gsu.nop
              end
              gsu.lm(6, memo + 6)
              gsu.lm(7, memo + 8)
              gsu.bra("chip columns stepped")
              gsu.nop
              gsu.label("chip columns step unknown")
              emit_jump(gsu, "chip columns divide anew")
              gsu.label("chip columns stepped")
              cold << lambda do
                gsu.label("chip columns divide anew")
                gsu.sm(memo, 2)
                gsu.sm(memo + 2, 3)
                gsu.sm(memo + 4, 4)
                emit_call(gsu, DIVIDE)
                gsu.sm(memo + 6, 6)
                gsu.sm(memo + 8, 7)
                # No first row is known to stand anywhere with this step.
                gsu.ibt(0, 0)
                gsu.sm(memo + MEMO_FIRST, 0)
                gsu.sm(memo + MEMO_FIRST + 2, 0)
                emit_jump(gsu, "chip columns stepped")
              end
            end

            # R2:R1 the first row of the column inside the area, R12 how many rows from there are,
            # and R8 the first one's row on the screen. A column with none is left there.
            def emit_work_out_rows(gsu, places)
              emit_compare_rows(gsu, places, shown: "chip columns some shown")
              emit_drop_column(gsu)
              gsu.label("chip columns some shown")
              gsu.with(12).sub(1)
              gsu.with(8).add(1)
            end

            # The column's TOP read, and against the area and its height R4:R3: R2:R1 the first row
            # of it inside the area, R13:R12 the row just past the last. A branch to +shown+ when
            # the first is above that.
            def emit_compare_rows(gsu, places, shown:)
              emit_words_read(gsu, [8, 9])
              # The first: the area's top less the column's, nought at least.
              gsu.lm(1, places.area_top)
              gsu.with(1).sub(8)
              gsu.ibt(0, 0)
              gsu.to(2).sbc(9)
              gsu.bpl("#{shown}, first")
              gsu.nop
              gsu.ibt(1, 0)
              gsu.ibt(2, 0)
              gsu.label("#{shown}, first")
              # The last: the area's bottom less the top, or the column's height if that is less.
              gsu.lm(12, places.area_bottom)
              gsu.with(12).sub(8)
              gsu.ibt(0, 0)
              gsu.to(13).sbc(9)
              gsu.from(3).cmp(12)
              gsu.from(4).to(0).sbc(13)
              gsu.bge("#{shown}, last")
              gsu.nop
              gsu.move(12, 3)
              gsu.move(13, 4)
              gsu.label("#{shown}, last")
              # Nothing to walk unless the first is above the last.
              gsu.from(1).cmp(12)
              gsu.from(2).to(0).sbc(13)
              gsu.blt(shown)
              gsu.nop
            end

            # On to the next column on the queue, R10 at this one's TEXELS: the whole strip left
            # out, its columns having the same rows.
            def emit_drop_column(gsu)
              gsu.with(10).add(gsu.imm(ENTRY - TEXELS))
              emit_jump(gsu, "chip columns next entry")
            end

            # Another column of the batch, R12 rows from R8: one with a top or a bottom of its own
            # makes it ragged, and the batch's top and bottom take it in. R12 is left just past its
            # last.
            def emit_join(gsu, places, cold)
              gsu.with(12).add(8)
              gsu.lm(0, places.count)
              gsu.inc(0)
              gsu.sm(places.count, 0)
              gsu.dec(0)
              gsu.beq("chip columns unlike")
              gsu.nop
              gsu.lm(0, places.top)
              gsu.cmp(8)
              gsu.bne("chip columns unlike")
              gsu.nop
              gsu.lm(0, places.bottom)
              gsu.cmp(12)
              gsu.beq("chip columns even")
              gsu.nop
              gsu.label("chip columns unlike")
              emit_jump(gsu, "chip columns first or ragged")
              gsu.label("chip columns even")
              cold << lambda do
                gsu.label("chip columns first or ragged")
                gsu.lm(0, places.count)
                gsu.dec(0)
                gsu.beq("chip columns top its own")
                gsu.nop
                # Any value but nought marks the batch ragged, and R0 is not nought here: it is how
                # many columns the batch had before this one.
                gsu.sm(places.ragged, 0)
                gsu.lm(0, places.bottom)
                gsu.cmp(12)
                gsu.bcs("chip columns bottom kept")
                gsu.nop
                gsu.sm(places.bottom, 12)
                gsu.label("chip columns bottom kept")
                gsu.lm(0, places.top)
                gsu.from(8).cmp(0)
                gsu.bcs("chip columns top kept")
                gsu.nop
                gsu.sm(places.top, 8)
                gsu.label("chip columns top kept")
                emit_jump(gsu, "chip columns even")
                gsu.label("chip columns top its own")
                gsu.sm(places.top, 8)
                gsu.sm(places.bottom, 12)
                emit_jump(gsu, "chip columns even")
              end
            end

            # R2:R1 from the first row shown to where the walk stands at it, that row times the
            # step: nought for a column whose top is shown, and the last one again for the same row
            # and step, as the columns of a strip have.
            def emit_walk_start(gsu, places, cold, multiply:)
              first = places.memo + MEMO_FIRST
              gsu.from(1).to(0).or_(2)
              gsu.beq("chip columns at known")
              gsu.nop
              emit_jump(gsu, "chip columns walked in")
              gsu.label("chip columns at known")
              cold << lambda do
                gsu.label("chip columns walked in")
                [[first, 1], [first + 2, 2]].each do |at, register|
                  gsu.lm(0, at)
                  gsu.cmp(register)
                  gsu.bne("chip columns multiply")
                  gsu.nop
                end
                gsu.lm(1, first + 4)
                gsu.lm(2, first + 6)
                emit_jump(gsu, "chip columns at known")
                gsu.label("chip columns multiply")
                gsu.sm(first, 1)
                gsu.sm(first + 2, 2)
                gsu.move(9, 5) # the slot, in a register the multiplication leaves alone
                gsu.move(ChipSums::RIGHT_LOW, 6)
                gsu.move(ChipSums::RIGHT_HIGH, 7)
                emit_call(gsu, multiply)
                gsu.move(5, 9)
                gsu.lm(6, places.memo + 6)
                gsu.lm(7, places.memo + 8)
                gsu.sm(first + 4, ChipSums::LOW)
                gsu.sm(first + 6, ChipSums::HIGH)
                emit_jump(gsu, "chip columns at known")
              end
            end

            # Divide (link): R7:R6 = the picture's height R2 in 65536ths over the column's height
            # R4:R3, which is above nought: binary long division, a bit of the number at a time from
            # the top, R9:R8 what is left over. When the column is taller than the picture, the
            # first sixteen bits of the quotient are all nought, and the division starts past them.
            def emit_divide(gsu)
              gsu.label(DIVIDE)
              gsu.ibt(6, 0)
              gsu.ibt(9, 0)
              gsu.moves(0, 4)
              gsu.bne("chip columns divide long")
              gsu.nop
              gsu.from(2).cmp(3)
              gsu.bcs("chip columns divide long")
              gsu.nop
              gsu.move(8, 2)
              gsu.ibt(7, 0)
              gsu.ibt(12, 16)
              gsu.bra("chip columns divide go")
              gsu.nop
              gsu.label("chip columns divide long")
              gsu.move(7, 2)
              gsu.ibt(8, 0)
              gsu.ibt(12, 32)
              gsu.label("chip columns divide go")
              gsu.iwt(13, "chip columns divide step")
              gsu.label("chip columns divide step")
              gsu.with(6).add(6)
              [7, 8, 9].each { |register| gsu.with(register).rol }
              gsu.from(8).to(0).sub(3)
              gsu.from(9).to(1).sbc(4)
              gsu.bcc("chip columns divide short")
              gsu.nop
              gsu.move(8, 0)
              gsu.move(9, 1)
              gsu.inc(6)
              gsu.label("chip columns divide short")
              gsu.loop
              gsu.nop
              emit_return(gsu)
            end

            # Paint (link): the batch painted, and emptied.
            def emit_paint(gsu, places)
              gsu.label("chip columns paint batch")
              gsu.sm(state(places, :paint_back), 11)
              # Where PLOT's x and y start for the batch's tile column, and how many rows it has.
              gsu.lm(1, places.column)
              gsu.from(1).to(0).and_(gsu.imm(15))
              3.times { gsu.add(0) }
              gsu.sm(state(places, :x_base), 0)
              gsu.ibt(2, 16)
              gsu.from(1).to(0).and_(2)
              gsu.lsr
              gsu.sm(state(places, :y_base), 0)
              gsu.lm(0, places.top)
              gsu.lm(1, places.bottom)
              gsu.from(1).to(1).sub(0)
              gsu.sm(state(places, :ready_rows), 1)
              # A batch with a slot empty is ragged too.
              gsu.lm(0, places.count)
              gsu.sub(gsu.imm(SLOTS))
              gsu.beq("chip columns all slots")
              gsu.nop
              # Any value but nought marks the batch ragged, and R0 is not nought here: it is how
              # far the count is short of SLOTS, below nought.
              gsu.sm(places.ragged, 0)
              gsu.label("chip columns all slots")
              emit_whole_rows(gsu, places)
              emit_make_tiles_ready(gsu, places)
              emit_fill(gsu, places)
              emit_call(gsu, WALKS)
              emit_call(gsu, PLOT)
              gsu.ibt(0, 0)
              gsu.sm(places.count, 0)
              gsu.sm(places.ragged, 0)
              gsu.sm(places.holes, 0)
              gsu.lm(11, state(places, :paint_back))
              emit_return(gsu)
            end

            # The rows of tiles READY need not fill with the clear colour: those the batch covers
            # from top to bottom, when it paints every pixel of them; none otherwise. The first of
            # them in R0, and how many in WHOLE. A batch inside one row of tiles, with neither its
            # top nor its bottom on an edge of that row, gets -1 for WHOLE: its first whole row
            # would be the next one down. READY's PAST_WHOLE is -1 for the batch's row then too,
            # which is not below WHOLE, so the tile is filled.
            def emit_whole_rows(gsu, places)
              gsu.ibt(0, 0)
              gsu.ibt(WHOLE, 0)
              gsu.lm(2, places.ragged)
              gsu.lm(3, places.holes)
              gsu.from(2).to(2).or_(3)
              gsu.bne("chip columns whole rows known")
              gsu.nop
              gsu.lm(0, places.top)
              gsu.add(gsu.imm(7))
              3.times { gsu.lsr }
              gsu.lm(WHOLE, places.bottom)
              3.times { gsu.with(WHOLE).lsr }
              gsu.with(WHOLE).sub(0)
              gsu.label("chip columns whole rows known")
            end

            # A ragged batch's scratch columns all nought, as far down as the batch goes.
            def emit_fill(gsu, places)
              gsu.lm(0, places.ragged)
              gsu.moves(0, 0)
              gsu.beq("chip columns filled")
              gsu.nop
              gsu.iwt(5, places.scratch)
              gsu.iwt(7, SCRATCH_COLUMN)
              gsu.ibt(4, SLOTS)
              gsu.label("chip columns fill column")
              gsu.lm(12, state(places, :ready_rows))
              gsu.inc(12)
              gsu.with(12).lsr
              gsu.move(6, 5)
              gsu.ibt(0, 0)
              gsu.iwt(13, "chip columns fill word")
              gsu.label("chip columns fill word")
              gsu.stw(6)
              gsu.inc(6)
              gsu.loop
              gsu.inc(6)
              gsu.with(5).add(7)
              gsu.dec(4)
              gsu.bne("chip columns fill column")
              gsu.nop
              gsu.label("chip columns filled")
            end

            # Walks (link): each taken slot's column walked into its scratch column (#emit_walk),
            # and the slot free again. A loop over the slots, not a copy of the code for each, so
            # that it is small enough to stay in the quick memory. R10 is the slot, R1 its scratch
            # column and R2 how many are left, none of which the walk changes.
            def emit_walks(gsu, places)
              gsu.label(WALKS)
              gsu.iwt(10, places.slots)
              gsu.iwt(1, places.scratch)
              gsu.ibt(2, SLOTS)
              gsu.label("chip columns slot walk")
              gsu.ldw(10)
              gsu.moves(12, 0)
              gsu.beq("chip columns slot walked")
              gsu.nop
              gsu.ibt(0, 0)
              gsu.stw(10)
              gsu.move(9, 10)
              2.times { gsu.inc(9) }
              gsu.to(8).ldw(9)
              2.times { gsu.inc(9) }
              gsu.lm(0, places.top)
              gsu.with(8).sub(0)
              gsu.with(8).add(1)
              [4, 5, 6, 7, 3].each do |register|
                gsu.to(register).ldw(9)
                2.times { gsu.inc(9) }
              end
              gsu.ldw(9)
              gsu.romb
              emit_walk(gsu)
              gsu.label("chip columns slot walked")
              gsu.ibt(0, SLOT)
              gsu.with(10).add(0)
              gsu.iwt(0, SCRATCH_COLUMN)
              gsu.with(1).add(0)
              gsu.dec(2)
              gsu.bne("chip columns slot walk")
              gsu.nop
              emit_return(gsu)
            end

            # Plot (link): the batch's rows plotted, a band of a tile's rows at a time, and PLOT's
            # last pixels written out (RPIX does that before it reads). R11 is PLOT's x for the
            # band, and R2 its y. At the end of a band R2 has reached the tile's foot, so the next
            # band's are the same x and eight more in y, until the row's 64 bit or its top bit
            # changes.
            def emit_plot(gsu, places)
              gsu.label(PLOT)
              gsu.sm(state(places, :plot_back), 11)
              gsu.ibt(0, PLOT_SETTINGS)
              gsu.cmode
              SLOTS.times { |slot| gsu.iwt(3 + slot, places.scratch + (slot * SCRATCH_COLUMN)) }
              gsu.lm(0, places.top)
              gsu.label("chip columns band")
              # PLOT's y: the row's top bit, its tile row's low three bits a place up, the tile
              # column's fifth bit, and the row in the tile.
              gsu.ibt(12, -128)
              gsu.from(0).to(2).and_(12)
              gsu.ibt(12, 0x38)
              gsu.from(0).to(1).and_(12)
              gsu.with(1).add(1)
              gsu.with(2).or_(1)
              gsu.from(0).to(1).and_(gsu.imm(7))
              gsu.with(2).or_(1)
              gsu.lm(1, state(places, :y_base))
              gsu.with(2).or_(1)
              # PLOT's x: the row's 64 bit a place up, and the tile column's low four bits.
              gsu.ibt(12, 0x40)
              gsu.from(0).to(1).and_(12)
              gsu.with(1).add(1)
              gsu.lm(12, state(places, :x_base))
              gsu.from(1).to(11).or_(12)
              gsu.label("chip columns band known")
              # The band: to the tile's foot, or the batch's bottom if that is sooner.
              gsu.from(0).to(12).and_(gsu.imm(7))
              gsu.ibt(13, 8)
              gsu.from(13).to(12).sub(12)
              gsu.lm(13, places.bottom)
              gsu.with(13).sub(0)
              gsu.from(13).cmp(12)
              gsu.bcs("chip columns band size")
              gsu.nop
              gsu.move(12, 13)
              gsu.label("chip columns band size")
              gsu.add(12)
              gsu.sm(state(places, :row), 0)
              emit_rows(gsu)
              gsu.lm(0, state(places, :row))
              gsu.lm(1, places.bottom)
              gsu.cmp(1)
              gsu.bcs("chip columns bands done")
              gsu.nop
              gsu.ibt(1, 0x3F)
              gsu.from(0).to(1).and_(1)
              gsu.bne("chip columns next band")
              gsu.nop
              emit_jump(gsu, "chip columns band")
              gsu.label("chip columns next band")
              gsu.with(2).add(gsu.imm(8))
              emit_jump(gsu, "chip columns band known")
              gsu.label("chip columns bands done")
              gsu.rpix
              gsu.lm(11, state(places, :plot_back))
              emit_return(gsu)
            end

            # Ready: the batch's tiles, in its column of tiles from its top for ready_rows rows,
            # made ready and marked changed, in registers from #emit_make_tiles_ready: the tile
            # COLUMN, the TILE and its GENERATION_AT, where DIRTY_AT keeps its row's leftmost and
            # rightmost changed tile, this GENERATION, where the next tile made ready is listed
            # (READIED_AT), how far down past the first row of tiles painted whole it is
            # (PAST_WHOLE) and how many of those there are (WHOLE), and A_ROW, from a tile to the
            # one under it. R12 counts the tiles.
            #
            # AT is the batch's top row, and then its first row of tiles and that row's place in
            # DIRTY and among the tiles, while #emit_make_tiles_ready works those out; in
            # #emit_clear_tile it is the next byte of the tile to fill. There CLEAR is where the
            # next of the clear colour's four words is, and PAIRS counts the four. PAIRS and A_ROW
            # are both register 3, which #emit_clear_tile gives back to A_ROW when it is done.
            COLUMN = 1
            AT = 2
            A_ROW = 3
            PAIRS = 3
            TILE = 4
            GENERATION_AT = 5
            DIRTY_AT = 6
            CLEAR = 7
            GENERATION = 8
            PAST_WHOLE = 9
            WHOLE = 10
            READIED_AT = 11

            # The registers READY works in loaded, with WHOLE and the first row of tiles painted
            # whole (R0) known already, and the jump to READY. The label READY comes back to is here
            # too, where the new length of the list of tiles made ready is stored.
            def emit_make_tiles_ready(gsu, places)
              gsu.lm(COLUMN, places.column)
              gsu.lm(AT, places.top)
              gsu.lm(12, state(places, :ready_rows))
              gsu.with(12).add(AT)
              gsu.dec(12)
              [AT, 12].each { |register| 3.times { gsu.with(register).lsr } }
              gsu.with(12).sub(AT)
              gsu.inc(12)
              gsu.from(AT).to(PAST_WHOLE).sub(0)
              # TILE = the row of tiles * 32 + COLUMN, by way of four bytes of DIRTY a row
              2.times { gsu.with(AT).add(AT) }
              gsu.iwt(DIRTY_AT, places.dirty)
              gsu.with(DIRTY_AT).add(AT)
              3.times { gsu.with(AT).add(AT) }
              gsu.from(AT).to(TILE).add(COLUMN)
              gsu.iwt(GENERATION_AT, GENERATIONS)
              gsu.with(GENERATION_AT).add(TILE)
              gsu.lm(GENERATION, places.generation)
              gsu.iwt(READIED_AT, places.readied)
              gsu.lm(0, places.readied_count)
              gsu.with(READIED_AT).add(0)
              gsu.ibt(A_ROW, Paint::COLUMNS)
              gsu.iwt(13, READY)
              emit_jump(gsu, READY)
              gsu.label("chip column tiles ready")
              gsu.iwt(0, places.readied)
              gsu.from(READIED_AT).to(0).sub(0)
              gsu.sm(places.readied_count, 0)
            end

            def emit_ready(gsu, places)
              gsu.label(READY)
              emit_mark_changed(gsu)
              gsu.ldb(GENERATION_AT)
              gsu.cmp(GENERATION)
              gsu.beq("chip column tile ready")
              gsu.nop
              gsu.from(GENERATION).stb(GENERATION_AT)
              # Filled with the clear colour unless the batch paints all of it.
              gsu.from(PAST_WHOLE).cmp(WHOLE)
              gsu.bcc("chip column tile whole")
              gsu.nop
              emit_clear_tile(gsu, places)
              gsu.label("chip column tile whole")
              gsu.from(TILE).stw(READIED_AT)
              2.times { gsu.inc(READIED_AT) }
              gsu.label("chip column tile ready")
              gsu.with(TILE).add(A_ROW)
              gsu.with(GENERATION_AT).add(A_ROW)
              gsu.loop
              gsu.inc(PAST_WHOLE)
              emit_jump(gsu, "chip column tiles ready")
            end

            # The row of tiles' leftmost changed tile made COLUMN if it is further right, and its
            # rightmost if it is further left, and DIRTY_AT the next row's.
            def emit_mark_changed(gsu)
              gsu.ldw(DIRTY_AT)
              gsu.from(COLUMN).cmp(0)
              gsu.bcs("chip column left kept")
              gsu.nop
              gsu.from(COLUMN).stw(DIRTY_AT)
              gsu.label("chip column left kept")
              2.times { gsu.inc(DIRTY_AT) }
              gsu.ldw(DIRTY_AT)
              gsu.cmp(COLUMN)
              gsu.bcs("chip column right kept")
              gsu.nop
              gsu.from(COLUMN).stw(DIRTY_AT)
              gsu.label("chip column right kept")
              2.times { gsu.inc(DIRTY_AT) }
            end

            # TILE's 64 bytes the clear colour: each of its eight rows the clear colour's four words.
            # It counts in A_ROW's register, and puts A_ROW back.
            def emit_clear_tile(gsu, places)
              gsu.move(AT, TILE)
              6.times { gsu.with(AT).add(AT) }
              gsu.iwt(CLEAR, places.clear)
              gsu.ibt(PAIRS, 4)
              gsu.label("chip column clear pair")
              gsu.ldw(CLEAR)
              8.times do
                gsu.stw(AT)
                gsu.inc(AT)
                gsu.inc(AT)
              end
              gsu.inc(CLEAR)
              gsu.inc(CLEAR)
              gsu.dec(PAIRS)
              gsu.bne("chip column clear pair")
              gsu.nop
              gsu.ibt(A_ROW, Paint::COLUMNS)
            end
          end
        end
      end
    end
  end
end
