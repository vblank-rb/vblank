# frozen_string_literal: true

module VBlank
  class Builder
    #--
    # Where each `save_data` record lives in save memory, decided at power-on from the table of
    # places kept at the front of it (see IR::SaveLayout).
    #
    # A cartridge that shipped holds the player's saves, and the next build of the game has to
    # find them. Working a record's place out from the records declared before it cannot: add a
    # setting to the first record and every record after it moves, and their saves read as
    # empty with nothing given. So the place is written down in save memory instead, next to
    # the saves, and each build reads it back. A record this build did not change is found
    # where it was, whatever happened to the others.
    #
    # At power-on, before any record is looked at:
    #
    #   1. The table is read. A record that now keeps other things has a new shape, so nothing
    #      the last build saved in it can be read — its room is free. A record with fewer
    #      copies gives up the room past the ones it keeps.
    #   2. Each record finds its row, by the number worked out from its name. With no row (a
    #      record new in this build, or one whose room was just freed) it is given room and a
    #      row. With more copies than its row holds, it grows where it is when the room after it
    #      is free, and otherwise its copies are moved, byte for byte, to room big enough.
    #   3. The table is written back if anything changed.
    #
    # A chip with no good table (never written, or damaged) skips all three: every row is empty,
    # so where each record goes is known when the game is built, and those rows are written in
    # as numbers (#save_places_fresh).
    #
    # ROOM is looked for in three steps, each only when the one before found none: room nothing
    # holds; then room held by a record this build no longer declares (kept until then, so a
    # game can drop a record and bring it back in a later build); then the records are slid
    # down together to put all the free room in one piece at the end. The build has already
    # checked that every record fits at once, so the last step always finds it.
    #
    # The power going off while this runs loses nothing, with one exception. Moving a record's
    # copies writes them into room the table marks as free, and the table is written the moment
    # they are in — so until then the table still points at the old place, which nothing has
    # touched. The exception is the last resort, when save memory is nearly full and the free
    # room is in pieces: the records are slid down together, and then, for a record given more
    # copies, the ones above it are lifted to let it grow. A record slid or lifted by less than
    # its own size overwrites itself as it goes, so a cut half way through either leaves that
    # record damaged. It is also the one slow step — a few frames at power-on, once.
    #
    # All of it is ordinary program built from the three save-memory steps, like the records'
    # own routines, so the interpreter and the console cannot disagree about any of it.
    #
    # An object of its own, made once the records are laid out and handed what it needs: the
    # port it builds program through, the save memory, the records to place, and a way to
    # declare the table as a record of its own (whose routines are the records' to build). It
    # keeps nothing in common with them, so what it builds depends on those and nothing else.
    #++
    class SavePlaces
      include SaveProgram

      SCRATCH = %i[changed key half copies need room found row fits probe skip cursor pick
                   low limit from to length up extra place first table work editing].freeze  # :nodoc:

      # The queue's fields (SaveJobs::SCRATCH) that hold nothing until a job is started.
      SHARED_WITH_JOBS = %i[ask_copy ask_kind ask_src wait_copy wait_kind wait_src run_copy run_kind run_src run_phase
                            run_at run_from run_done pieces hold serial].freeze  # :nodoc:

      # +memory+ is the IR::SaveLayout::Memory the records are laid out in, +records+ their
      # SaveRecords::Layouts by name, in declaration order (as SaveJobs is given them), and +table_record+ is called with the
      # table's columns, where it sits and whether it is kept in save memory, and gives back the table's own
      # Layout. +halves+ is the SaveHalf for +memory+.
      def initialize(port, memory:, records:, table_record:, halves:)
        @port = port
        @memory = memory
        @halves = halves
        @in_save_memory = memory.battery? && port.console.save_snapshots_in_save_memory
        @records = records
        @table_record = table_record
        @save_table = nil
      end

      # Declare the table, kept the way a record is, and the routine that places every record,
      # run at power-on before any record is looked at.
      #
      # ### Where the table is kept
      #
      # Where work memory is scarce (Console::Description#save_snapshots_in_save_memory) the table has no
      # lists: its rows are read and written in save memory, in the body of a half of the table. Rows are
      # read from the newer half. The first row written copies that half's body into the older one, and
      # the rows go on being written there, so the newer half is never touched; the older half counts
      # only once the table is committed, with its checksum last, so a cut leaves the table as it was.
      def declare
        # Each column starts as a whole table of empty rows, which a good table on the chip then
        # replaces: on an empty chip the table needs no rows added one at a time.
        kept = IR::SaveLayout::TABLE_COLUMNS.map do |column|
          at_boot(Build.list_new(table_list(column), table_rows, width: :word, full_of: 0)) unless @in_save_memory
          SaveRecords::Kept.new(kind: :list, name: table_list(column), at: 0, width: :word, count: table_rows)
        end
        @save_table = @table_record.call(kept, place: @memory.table_at, in_save_memory: @in_save_memory)
        SCRATCH.each { |what| ensure_var(scratch_name(what)) }
        unless @records.empty?
          at_boot(Build.list_new(record_rows, @records.length, width: :byte, full_of: -1))
          declare_fresh_tables
        end
        declare_func(places_name(:boot)) { save_places_boot }
        declare_func(places_name(:place_record)) { save_places_place_record }
        declare_func(places_name(:find_room)) { save_places_find_room }
        declare_func(places_name(:fits)) { save_places_fits }
        declare_func(places_name(:reclaim)) { save_places_reclaim }
        declare_func(places_name(:compact)) { save_places_compact }
        declare_func(places_name(:grow)) { save_places_grow }
        declare_func(places_name(:move)) { save_places_move }
        declare_func(places_name(:clear)) { save_places_clear }
        declare_func(places_name(:edit)) { save_places_edit } if @in_save_memory
        declare_func(places_name(:commit)) { save_places_commit }
        at_boot(Build.call(places_name(:boot)))
      end

      private

      def table_rows = @memory.table_rows
      def table_list(column) = Messages::MadeNames.make(:save_table, column: column)
      def places_name(what) = Messages::MadeNames.make(:save_places, piece: what)
      def place_var(what) = sd_var(scratch_name(what))
      def set_place_var(what, value) = record(Build.set(scratch_name(what), value.is_a?(Integer) ? sd_int(value) : value))

      # The variable a scratch of the places routines is kept in. These routines run once, as the game starts,
      # and where work memory is scarce the first scratch names are the queue's own fields (SaveJobs): each of
      # those is set when a job starts and holds nothing before one, so the places routines can work in
      # them. The queue's record fields, which must read nought until a job is asked for, are left alone.
      def scratch_name(what)
        shared = SHARED_WITH_JOBS[SCRATCH.index(what)] if @in_save_memory
        shared ? Messages::MadeNames.make(:save_jobs, piece: shared) : places_name(what)
      end
      def sp_call(what) = record(Build.call(places_name(what)))

      def cell(column, row) = @in_save_memory ? sd_read(table_slot(column, row)) : Build.list_get(table_list(column), row)

      # A row of +column+ written. In save memory the first write makes the older half the one being
      # written (#save_places_edit).
      def set_cell(column, row, value)
        return record(Build.list_set(table_list(column), row, value)) unless @in_save_memory

        sp_call(:edit)
        record(Build.save_write(table_slot(column, row), value))
      end

      # Where row +row+ of +column+ is in save memory, in the half the table scratch names.
      def table_slot(column, row)
        @save_table.kept.fetch(IR::SaveLayout::TABLE_COLUMNS.index(column)).slot_at(place_var(:table), row)
      end

      def row_in_use(row) = sd_op(:!=, cell(:key, row), sd_int(0))
      def row_size(row) = sd_op(:*, half_room(cell(:half, row)), sd_op(:*, cell(:copies, row), sd_int(2)))

      # How much room a half of +half+ bytes takes, worked out as the game runs: rounded up to a
      # whole number of the memory's blocks, as IR::SaveLayout::Memory#room rounds it at build
      # time. A block is a power of two, so rounding is a mask; a block of one byte needs none.
      # A row can be a record this build no longer declares, so its half is only known from the
      # table.
      def half_room(half)
        block = @memory.block
        return half if block == 1

        sd_op(:&, sd_add(half, sd_int(block - 1)), sd_int(-block))
      end
      def row_end(row) = sd_add(cell(:at, row), row_size(row))

      # A table that reads as good is worked from (#save_places_from_table). One never written,
      # or damaged, gives every record a place the build has already worked out
      # (#save_places_fresh).
      def save_places_boot
        record(Build.set(@save_table.scratch(:copy), sd_int(0)))
        record(Build.call(@save_table.routine(:scan)))
        good = IR::SaveLayout::STATES.index(:good)
        sd_when(sd_eq(@save_table.directory_at(:state, sd_int(0)), sd_int(good))) do
          set_place_var(:table, newer_table_body) if @in_save_memory
          save_places_from_table
        end.else { save_places_fresh }
      end

      # Where the body of the newer half of the table starts, which is where its rows are read from.
      def newer_table_body = sd_add(@halves.newer_half_at(@save_table, sd_int(0)), sd_int(IR::SaveLayout::HEADER))

      # Rows are written in the older half's body: made a copy of the newer half's body where there is a
      # good table, else every row empty. Only the first write since the table was read or committed does
      # it (the editing scratch), and the rows are read from there from then on.
      def save_places_edit
        sd_when(sd_eq(place_var(:editing), sd_int(0))) do
          older = sd_add(@halves.half_to_write(@save_table, sd_int(0)), sd_int(IR::SaveLayout::HEADER))
          set_place_var(:work, older)
          good = sd_eq(@save_table.directory_at(:state, sd_int(0)), sd_int(IR::SaveLayout::STATES.index(:good)))
          sd_when(good) { save_places_copy_table_body }.else { save_places_empty_table_body }
          set_place_var(:table, place_var(:work))
          set_place_var(:editing, 1)
        end
      end

      def save_places_copy_table_body
        repeat(@save_table.body) do |k|
          record(Build.save_write(sd_add(place_var(:work), k.node), sd_read(sd_add(place_var(:table), k.node), :byte),
                                  width: :byte))
        end
      end

      # Every row empty: each column the length of a whole table, and each key nought, which is all
      # that marks a row as unused. The other columns of an unused row are never read, and each is
      # written when the row is given to a record. A word at a time, since a write to save memory costs
      # a call and the table is most of its words.
      def save_places_empty_table_body
        @save_table.kept.each { |item| record(Build.save_write(item.value_at(place_var(:work)), sd_int(table_rows))) }
        keys = @save_table.kept.first
        repeat(table_rows) { |k| record(Build.save_write(keys.slot_at(place_var(:work), k.node), sd_int(0))) }
      end

      # With no table to go by, every row is empty, and placing the records one by one as
      # #save_places_from_table does gives each the next free row and the room just past the
      # record before it, in the order they were declared. That is known before the game runs,
      # so the rows are copied in from tables the build writes (#fresh_rows) rather than found
      # by searching an empty table, which on a slow console was frames of work at the first
      # power-on. Each record's copies are then marked as never saved (#save_places_clear says
      # why), and the table written, in the order the search would have done them.
      def save_places_fresh
        return if @records.empty?

        repeat(@records.length) do |i|
          row = i.node
          IR::SaveLayout::TABLE_COLUMNS.each do |column|
            set_cell(column, row, Build.table_get(fresh_table(column), row, in_range: true))
          end
          set_place_var(:found, row)
          set_place_var(:half, cell(:half, row))
          set_place_var(:copies, cell(:copies, row))
          set_place_var(:first, 0)
          sp_call(:clear)
        end
        @records.each_value.zip(fresh_rows) { |layout, row| record(Build.set(layout.place, sd_int(row[:at]))) }
        # Written once, so not read back (SaveRecords#save_data_save).
        sp_call(:commit)
      end

      # The rows of a table placed from nothing: each record in the order declared, from the
      # start of save data, each just past the one before. Each a Hash of TABLE_COLUMNS.
      def fresh_rows
        at = @memory.data_start
        @records.each_value.map do |layout|
          row = { key: layout.key, at: at, half: layout.half, copies: layout.copies }
          at += @memory.record_room(layout.half, layout.copies)
          row
        end
      end

      # The table in the cartridge that holds +column+ of #fresh_rows.
      def fresh_table(column) = places_name(:"fresh_#{column}")

      # Declare the tables #save_places_fresh copies its rows from, one a column, each a half
      # with no sign where its numbers fit one and a word otherwise (a key always needs a word).
      def declare_fresh_tables
        rows = fresh_rows
        IR::SaveLayout::TABLE_COLUMNS.each do |column|
          values = rows.map { |row| row[column] }
          signed = values.any?(&:negative?)
          width = values.all? { |value| value.between?(0, 0xFFFF) } ? :half : :word
          at_boot(Build.table(fresh_table(column), values, width: width, signed: signed))
        end
      end

      def save_places_from_table
        unless @in_save_memory
          record(Build.call(@save_table.routine(:load)))
          # A table written with fewer rows is filled out with empty ones. One never written, or
          # damaged, is not loaded at all, so its columns are still the empty rows they started as.
          IR::SaveLayout::TABLE_COLUMNS.each do |column|
            short = sd_op(:-, sd_int(table_rows), Build.list_len(table_list(column)))
            repeat(DSL::Value.new(handle, short)) { |_| record(Build.list_push(table_list(column), sd_int(0))) }
          end
        end
        set_place_var(:changed, 0)
        repeat(table_rows) { |i| save_places_reconcile_row(i.node) }
        @records.each_value.with_index do |layout, n|
          set_place_var(:key, layout.key)
          set_place_var(:half, layout.half)
          set_place_var(:copies, layout.copies)
          set_place_var(:found, Build.list_get(record_rows, sd_int(n)))
          sp_call(:place_record)
          record(Build.set(layout.place, place_var(:place)))
          # The row a record that a later one can move is found by again.
          record(Build.list_set(record_rows, sd_int(n), place_var(:found))) if n < @records.length - 1
        end
        save_places_read_places_again
        sd_when(sd_eq(place_var(:changed), sd_int(1))) { sp_call(:commit) }
      end

      # Placing a record can slide the records down to make room (#save_places_compact), and
      # one placed before it has then left the place noted for it. So its place is read again
      # from its row once all are placed. Nothing is placed after the last record, so a game
      # with one record emits none of this.
      def save_places_read_places_again
        @records.values[0...-1].each_with_index do |layout, n|
          record(Build.set(layout.place, cell(:at, Build.list_get(record_rows, sd_int(n)))))
        end
      end

      # The list that holds each record's row, in the order declared, once
      # #save_places_reconcile_row has looked at every row: the last row with its key, or -1 for
      # none. Made at power-on full of -1, so a game holds one list for this however many
      # records it has.
      def record_rows = places_name(:record_rows)

      # One row against the records this build declares: a record that keeps other things now
      # frees its room, and one with fewer copies gives up the room past them. A row still
      # holding a record's key after that is the record's row. Its key is read once, into the
      # probe scratch (free until the records are placed), for all the records: the rows a
      # record's row is looked for in are the same rows, since placing a record never gives
      # another record's key to a row.
      def save_places_reconcile_row(row)
        set_place_var(:probe, cell(:key, row))
        @records.each_value.with_index do |layout, n|
          sd_when(sd_eq(place_var(:probe), sd_int(layout.key))) do
            sd_when(sd_op(:!=, cell(:half, row), sd_int(layout.half))) do
              set_cell(:key, row, sd_int(0))
              set_place_var(:changed, 1)
            end
            sd_when(sd_op(:>, cell(:copies, row), sd_int(layout.copies))) do
              set_cell(:copies, row, sd_int(layout.copies))
              set_place_var(:changed, 1)
            end
            sd_when(sd_eq(cell(:key, row), sd_int(layout.key))) { record(Build.list_set(record_rows, sd_int(n), row)) }
          end
        end
      end

      # Whether save memory is a file that is never made shorter. A build of the game can then
      # find rows past what its own records need, left by a build that kept more: each is read
      # and written where it is, and nothing new is put there (#save_places_fits).
      def file_never_shrinks? = @port.console.save_memory_by_need

      # Place one record, named by the key, half and copies scratch and its row in the found
      # scratch (-1 for none, #save_places_reconcile_row); leaves where it starts in the place
      # scratch.
      def save_places_place_record
        set_place_var(:need, sd_op(:*, half_room(place_var(:half)), sd_op(:*, place_var(:copies), sd_int(2))))
        sd_when(sd_eq(place_var(:found), sd_int(-1))) { save_places_new_row }
          .else do
            sd_when(sd_op(:<, cell(:copies, place_var(:found)), place_var(:copies))) { sp_call(:grow) }
          end
        set_place_var(:place, cell(:at, place_var(:found)))
      end

      # A record with no row: a free row, and room for all its copies.
      #
      # The row is kept in the found scratch, which is this record's row from here on. Not in
      # the row scratch it is found in: sliding the records together to make room moves each
      # one by naming it there, so a row left in it would be the last record slid, and the new
      # record would be written over that record's row.
      def save_places_new_row
        save_places_free_row
        sd_when(sd_eq(place_var(:row), sd_int(-1))) do
          sp_call(:reclaim)
          save_places_free_row
        end
        set_place_var(:found, place_var(:row))
        set_place_var(:skip, -1)
        sp_call(:find_room)
        sd_when(sd_eq(place_var(:room), sd_int(-1))) do
          sp_call(:reclaim)
          sp_call(:find_room)
        end
        sd_when(sd_eq(place_var(:room), sd_int(-1))) do
          sp_call(:compact)
          set_place_var(:room, place_var(:cursor))
        end
        { key: place_var(:key), at: place_var(:room), half: place_var(:half), copies: place_var(:copies) }.each do |column, value|
          set_cell(column, place_var(:found), value)
        end
        set_place_var(:first, 0)
        sp_call(:clear)
        set_place_var(:changed, 1)
      end

      def save_places_free_row
        set_place_var(:row, -1)
        repeat(table_rows) do |i|
          free = sd_and(sd_eq(cell(:key, i.node), sd_int(0)), sd_eq(place_var(:row), sd_int(-1)))
          sd_when(free) { set_place_var(:row, i.node) }
        end
      end

      # A record with more copies than its row gives keeps the ones it had. It grows where it is
      # when the room after it is free; otherwise its copies move to room big enough for all of
      # them, and the table is written once they are there. With no such room anywhere the
      # records are slid down together, and those above this one are then lifted by as much as
      # it grows.
      def save_places_grow
        found = place_var(:found)
        set_place_var(:first, cell(:copies, found))
        set_place_var(:probe, cell(:at, found))
        set_place_var(:skip, found)
        sp_call(:fits)
        sd_when(sd_eq(place_var(:fits), sd_int(0))) do
          set_place_var(:skip, -1)
          sp_call(:find_room)
          sd_when(sd_eq(place_var(:room), sd_int(-1))) do
            sp_call(:reclaim)
            sp_call(:find_room)
          end
          sd_when(sd_op(:!=, place_var(:room), sd_int(-1))) do
            set_place_var(:row, found)
            set_place_var(:to, place_var(:room))
            sp_call(:move)
          end.else do
            sp_call(:compact)
            save_places_lift_above(found)
          end
        end
        set_cell(:copies, found, place_var(:copies))
        sp_call(:clear)
        set_place_var(:changed, 1)
      end

      # Wipe what a record has just been given: the copies from the first scratch up to the
      # copies scratch, of the record in the found row. Room a record did not own a moment ago
      # can hold anything — a copy a build before this one dropped, or another record's save
      # that keeps the same things — and a half there with the right marker, shape and
      # checksum would read as a real save. So each half's marker is written over, which makes
      # it read as never saved. It runs before the table is written, into room the table on
      # the chip does not give to anything, so the power going off here costs nothing.
      def save_places_clear
        place = cell(:at, place_var(:found))
        room = half_room(place_var(:half))
        count = sd_op(:-, place_var(:copies), place_var(:first))
        repeat(DSL::Value.new(handle, count)) do |k|
          copy_at = sd_add(place, sd_op(:*, sd_add(place_var(:first), k.node), sd_op(:*, room, sd_int(2))))
          2.times do |half|
            marker = sd_add(copy_at, sd_add(sd_op(:*, room, sd_int(half)), sd_int(IR::SaveLayout::MARKER_AT)))
            record(Build.save_write(marker, sd_int(0)))
          end
        end
      end

      # Lift every record above +row+ by how much it grows, the highest first so none is
      # written over before it has moved.
      def save_places_lift_above(row)
        set_place_var(:extra, sd_op(:-, place_var(:need), row_size(row)))
        set_place_var(:limit, sd_int(@memory.size))
        repeat(table_rows) do
          set_place_var(:pick, -1)
          set_place_var(:low, cell(:at, row))
          repeat(table_rows) do |i|
            higher = sd_and(sd_and(row_in_use(i.node), sd_op(:>, cell(:at, i.node), place_var(:low))),
                            sd_op(:<, cell(:at, i.node), place_var(:limit)))
            sd_when(higher) do
              set_place_var(:pick, i.node)
              set_place_var(:low, cell(:at, i.node))
            end
          end
          sd_when(sd_op(:!=, place_var(:pick), sd_int(-1))) do
            set_place_var(:limit, cell(:at, place_var(:pick)))
            set_place_var(:row, place_var(:pick))
            set_place_var(:to, sd_add(cell(:at, place_var(:pick)), place_var(:extra)))
            sp_call(:move)
          end
        end
      end

      # Room for +need+ bytes, in the room scratch, or -1: the start of save data, or the end
      # of any record, whichever comes first with nothing in the way.
      def save_places_find_room
        set_place_var(:room, -1)
        set_place_var(:probe, @memory.data_start)
        sp_call(:fits)
        sd_when(sd_eq(place_var(:fits), sd_int(1))) { set_place_var(:room, place_var(:probe)) }
        repeat(table_rows) do |i|
          candidate = sd_and(sd_and(sd_eq(place_var(:room), sd_int(-1)), row_in_use(i.node)), sd_op(:!=, i.node, place_var(:skip)))
          sd_when(candidate) do
            set_place_var(:probe, row_end(i.node))
            sp_call(:fits)
            sd_when(sd_eq(place_var(:fits), sd_int(1))) { set_place_var(:room, place_var(:probe)) }
          end
        end
      end

      # Whether +need+ bytes from +probe+ are inside save memory and clear of every record but
      # the one in +skip+.
      def save_places_fits
        ends = sd_add(place_var(:probe), place_var(:need))
        set_place_var(:fits, sd_op(:<=, ends, sd_int(@memory.size)))
        # A row nothing uses costs one test: the overlap, with its multiplications, is worked out
        # only for a row in use. Most of the table is empty, and on a slow console the overlap
        # worked out for every row was most of the time spent placing a record.
        repeat(table_rows) do |i|
          sd_when(row_in_use(i.node)) do
            clear = sd_op(:|, sd_op(:<=, ends, cell(:at, i.node)), sd_op(:>=, place_var(:probe), row_end(i.node)))
            sd_when(sd_and(sd_op(:!=, i.node, place_var(:skip)), sd_eq(clear, sd_int(0)))) do
              set_place_var(:fits, 0)
            end
          end
        end
      end

      # Free the rows of records this build does not declare.
      def save_places_reclaim
        repeat(table_rows) do |i|
          stale = @records.each_value.reduce(row_in_use(i.node)) do |test, layout|
            sd_and(test, sd_op(:!=, cell(:key, i.node), sd_int(layout.key)))
          end
          sd_when(stale) do
            set_cell(:key, i.node, sd_int(0))
            set_place_var(:changed, 1)
          end
        end
      end

      # A place past the end of any save file, for looking through every row.
      PAST_ANY_FILE = 0x7FFF_FFFF

      # Slide the records down together, lowest first, so all the free room is one piece from
      # the cursor scratch to the end. That includes a record past what the build needs.
      def save_places_compact
        set_place_var(:cursor, @memory.data_start)
        repeat(table_rows) do
          set_place_var(:pick, -1)
          set_place_var(:low, file_never_shrinks? ? PAST_ANY_FILE : @memory.size)
          repeat(table_rows) do |i|
            lower = sd_and(sd_and(row_in_use(i.node), sd_op(:>=, cell(:at, i.node), place_var(:cursor))),
                           sd_op(:<, cell(:at, i.node), place_var(:low)))
            sd_when(lower) do
              set_place_var(:pick, i.node)
              set_place_var(:low, cell(:at, i.node))
            end
          end
          sd_when(sd_op(:!=, place_var(:pick), sd_int(-1))) do
            sd_when(sd_op(:!=, cell(:at, place_var(:pick)), place_var(:cursor))) do
              set_place_var(:row, place_var(:pick))
              set_place_var(:to, place_var(:cursor))
              sp_call(:move)
            end
            set_place_var(:cursor, row_end(place_var(:pick)))
          end
        end
      end

      # Move one record's copies — the record in the row scratch, as many as its row holds — to
      # the to scratch, then write the table, so it points at them only once they are there.
      # Moving up, the bytes go last first, so a move by less than the record's size never
      # reads a byte it has already written over.
      #
      # On flash each block it lands in is wiped as the first of its bytes arrives — the block
      # it is going into, and never one still waiting to be read, since a block of the old place
      # that the new one covers has been copied out by then whichever way it moves.
      def save_places_move
        row = place_var(:row)
        set_place_var(:from, cell(:at, row))
        set_place_var(:length, row_size(row))
        set_place_var(:up, sd_op(:>, place_var(:to), place_var(:from)))
        repeat(DSL::Value.new(handle, place_var(:length))) do |k|
          back = sd_op(:-, sd_op(:-, place_var(:length), sd_int(1)), sd_op(:*, k.node, sd_int(2)))
          j = sd_add(k.node, sd_op(:*, place_var(:up), back))
          emit_block_wipe_on_entry(sd_add(place_var(:to), j))
          record(Build.save_write(sd_add(place_var(:to), j), sd_read(sd_add(place_var(:from), j), :byte), width: :byte))
        end
        set_cell(:at, row, place_var(:to))
        sp_call(:commit)
      end

      # Wipe the block +at+ is in when +at+ is the first byte of it a move reaches: its first
      # byte going down, its last going up. Flash only; see #save_places_move.
      def emit_block_wipe_on_entry(at)
        return unless @memory.flash?

        last = @memory.block - 1
        entry = sd_op(:*, place_var(:up), sd_int(last))
        sd_when(sd_op(:==, Build.binop(:&, at, sd_int(last)), entry)) { record(Build.save_erase(at)) }
      end

      def save_places_commit
        record(Build.set(@save_table.scratch(:copy), sd_int(0)))
        return save_places_commit_in_save_memory if @in_save_memory

        record(Build.call(@save_table.routine(:save)))
        set_place_var(:changed, 0)
      end

      # The half the rows were written in opened and closed in the safe order (SaveHalf): the body is in
      # already. Rows are read from the half just written from then on, and the next write copies it.
      def save_places_commit_in_save_memory
        set_place_var(:work, sd_op(:-, place_var(:table), sd_int(IR::SaveLayout::HEADER)))
        @halves.emit_half_header(@save_table, place_var(:work), wipe: false)
        held = sd_eq(@save_table.directory_at(:state, sd_int(0)), sd_int(IR::SaveLayout::STATES.index(:good)))
        # Written once on a chip with no table, so not read back, as SaveRecords#save_data_save does.
        @halves.emit_half_commit(@save_table, place_var(:work), sd_int(0), IR::SaveLayout::SAVED, read_back: held)
        set_place_var(:editing, 0)
        set_place_var(:table, newer_table_body)
        set_place_var(:changed, 0)
      end
    end
  end
end
