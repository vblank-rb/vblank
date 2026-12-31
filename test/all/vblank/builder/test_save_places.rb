# frozen_string_literal: true

require "test_helper"
require "first_pass_presses"

# Where each `save_data` RECORD GOES AT POWER-ON, asked one rule at a time.
#
# Each test starts a game from a table of places it wrote itself — the save memory an
# earlier build of the game would have left — powers it on, and reads back where every
# record ended up. The rules are the ones the console runs (see Builder::SavePlaces), run
# here on the interpreter; nothing else says them, so nothing here can drift from them.
class TestSavePlaces < Minitest::Test
  include FirstPassPresses

  Layout = VBlank::IR::SaveLayout
  Table = Layout::Table
  START = Layout::PACKED.data_start
  ROOM = Layout::SIZE - Layout::PACKED.data_start

  # A record that keeps one variable takes this much for one half of a copy.
  SMALL = Layout.half_bytes(4)

  # The game: each record keeps one variable, or, given +bytes+, a list that many bytes long.
  private def game(records, save_memory: nil)
    built(save_memory: save_memory) do
      screen :tiled, backdrop: :black
      records.each do |name, spec|
        # `var`: a variable for each record, under a name made from the record's.
        kept = spec[:bytes] ? list(:"#{name}_list", capacity: spec[:bytes], width: :byte) : var(:"#{name}_var", 0)
        save_data(name, copies: spec.fetch(:copies, 1)) { keep kept }
      end
      game_loop {}
    end
  end

  # The program the block declares, built with a Builder of its own rather than the way a game
  # is built, which refuses flash: the console cannot write it yet, and the interpreter can.
  private def built(save_memory:, &block)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(save_memory: save_memory))
    builder.instance_eval(&block)
    builder.finalize_program
    builder.program
  end

  # How big one half of +spec+'s record is.
  private def half(spec) = spec[:bytes] ? Layout.half_bytes(4 + spec[:bytes]) : SMALL

  private def row(name, at, half: SMALL, copies: 1)
    Table::Row.new(key: Layout.record_key(name), at: at, half: half, copies: copies)
  end

  # Power the game declaring +records+ on, with save memory holding +rows+ (and +bytes+), and
  # say where each record now is: name => [at, copies]. +names+ are the records to recognise
  # in the table, which includes ones the game no longer declares.
  # +save_memory+ is the cartridge's, in kilobytes; nil lets the records pick.
  private def placed(records, rows, bytes: {}, names: records.keys, save_memory: nil)
    store = SaveImage.new(kilobytes: save_memory || Layout::MEMORIES.first, bytes: bytes).write_table(rows)
    game_player(save: store).run(game(records, save_memory: save_memory), frames: 1)
    @store = store
    by_key = names.to_h { |name| [Layout.record_key(name), name] }
    store.table.to_h { |one| [by_key.fetch(one.key), [one.at, one.copies]] }
  end

  # --- room nothing holds ---

  def test_a_new_record_goes_at_the_start_of_save_data
    assert_equal({ file: [START, 1] }, placed({ file: {} }, []))
  end

  def test_a_new_record_goes_after_the_records_in_the_way
    assert_equal({ file: [START, 1], extra: [START + (2 * SMALL), 1] },
                 placed({ file: {}, extra: {} }, [row(:file, START)]))
  end

  def test_a_new_record_fills_a_gap_it_fits
    rows = [row(:file, START), row(:last, START + (4 * SMALL))]
    assert_equal({ file: [START, 1], extra: [START + (2 * SMALL), 1], last: [START + (4 * SMALL), 1] },
                 placed({ file: {}, extra: {}, last: {} }, rows))
  end

  def test_a_gap_too_small_is_passed_over
    rows = [row(:file, START), row(:last, START + (3 * SMALL))]
    assert_equal({ file: [START, 1], extra: [START + (5 * SMALL), 1], last: [START + (3 * SMALL), 1] },
                 placed({ file: {}, extra: {}, last: {} }, rows))
  end

  # --- no table at all ---
  #
  # A chip never written, or with a damaged table, has no table to go by. Each record goes where
  # it would go from an empty table, and the table is written for the next power-on.

  RECORDS = { file: { copies: 2 }, scores: { bytes: 61 }, extra: {} }.freeze

  private def placed_with_no_table(records, bytes: {})
    store = SaveImage.new(kilobytes: Layout::MEMORIES.first, bytes: bytes)
    game_player(save: store).run(game(records), frames: 1)
    @store = store
    by_key = records.keys.to_h { |name| [Layout.record_key(name), name] }
    store.table.to_h { |one| [by_key.fetch(one.key), [one.at, one.copies]] }
  end

  def test_with_no_table_each_record_goes_where_an_empty_table_puts_it
    from_empty_table = placed(RECORDS, [])

    assert_equal from_empty_table, placed_with_no_table(RECORDS)
    assert_equal [START, 2], from_empty_table[:file]
  end

  # Room a record did not own a moment ago can hold an old save that would pass for good, so
  # each half's marker is written over.
  def test_with_no_table_each_half_is_marked_as_never_saved
    old = (START...(START + 1024)).to_h { |at| [at, 0xFF] }
    where = placed_with_no_table(RECORDS, bytes: old)

    halves = RECORDS.flat_map do |name, spec|
      at, copies = where.fetch(name)
      room = half(spec)
      (0...(copies * 2)).map { |n| at + (n * room) }
    end
    halves.each { |at| assert_equal [0, 0, 0, 0], @store.read_bytes(at + Layout::MARKER_AT, 4), "the half at #{at}" }
  end

  # --- a record the game no longer declares ---

  def test_a_dropped_record_keeps_its_room_while_there_is_other_room
    assert_equal({ old: [START, 1], extra: [START + (2 * SMALL), 1] },
                 placed({ extra: {} }, [row(:old, START)], names: %i[old extra]))
  end

  def test_room_a_dropped_record_held_is_taken_back_when_nothing_else_fits
    everything = row(:old, START, half: ROOM / 2)
    assert_equal({ extra: [START, 1] }, placed({ extra: {} }, [everything], names: %i[old extra]))
  end

  # --- a record this build changed ---

  def test_a_record_that_keeps_other_things_is_given_new_room
    changed = row(:file, START + (6 * SMALL), half: SMALL + 4)
    assert_equal({ file: [START, 1] }, placed({ file: {} }, [changed]))
  end

  def test_a_record_with_fewer_copies_gives_back_the_room_after_them
    assert_equal({ file: [START, 1], extra: [START + (2 * SMALL), 1] },
                 placed({ file: {}, extra: {} }, [row(:file, START, copies: 3)]))
  end

  def test_a_record_with_more_copies_grows_where_it_is_when_the_room_after_is_free
    assert_equal({ file: [START, 2] }, placed({ file: { copies: 2 } }, [row(:file, START)]))
  end

  # Its copies move, byte for byte, to room big enough for all of them.
  def test_a_record_with_more_copies_moves_when_the_room_after_is_taken
    rows = [row(:file, START), row(:next, START + (2 * SMALL))]
    saved = (0...(2 * SMALL)).to_h { |i| [START + i, (i * 7) & 0xFF] }
    where = placed({ file: { copies: 2 }, next: {} }, rows, bytes: saved)

    assert_equal({ file: [START + (4 * SMALL), 2], next: [START + (2 * SMALL), 1] }, where)
    moved = @store.read_bytes(START + (4 * SMALL), 2 * SMALL)
    assert_equal saved.values, moved, "the copy it had came with it"
  end

  # --- the last resort, when the free room is in pieces ---
  #
  # Records are then slid down, or lifted to let one grow, and that moves records that were
  # placed already. Each test below moves :second while it is neither the first record declared
  # nor the last, saves it, and looks for the save at the next power-on.

  # A half of a record that keeps a list of a thousand bytes.
  PAGE_HALF = Layout.half_bytes(4 + 1000)

  # The fewest copies of such a record that are more than half of save data.
  OVER_HALF_COPIES = (ROOM / 2 / (2 * PAGE_HALF)) + 1

  # :first and :second keep a number each, and :album, declared after them, keeps a list of a
  # thousand bytes in +album_copies+ copies. A saves 7 into :second.
  private def album_game(album_copies)
    VBlank.game("ALBUM", consoles: [game_console]) do
      screen :tiled, backdrop: :black
      mine = 0
      theirs = 0
      pages = list :pages, capacity: 1000, width: :byte
      save_data(:first) { keep mine }
      second = save_data(:second) { keep theirs }
      save_data(:album, copies: album_copies) { keep pages }
      shown = -1
      game_loop do
        if pressed(:a)
          theirs = 7
          second[0].save
        end
        shown = second[0].peek(theirs)
      end
    end.program(console: game_console)
  end

  # Power the album game on with the table +rows+ an earlier build left, press A, and power it on
  # again: what :second then shows, and where every record is.
  private def save_second_then_power_on(rows, album_copies:)
    program = album_game(album_copies)
    store = SaveImage.new(kilobytes: Layout::MEMORIES.first).write_table(rows)
    game_player(save: store).input_each_frame(&presses_from_first_pass({ 2 => :a })).run(program, frames: 30)
    shown = game_player(save: store).run(program, frames: 30)[:shown]
    by_key = %i[first second album].to_h { |name| [Layout.record_key(name), name] }
    [shown, store.table.to_h { |one| [by_key.fetch(one.key), one.at] }]
  end

  # The room on each side of :second is too little for :album, so both records are slid down.
  def test_a_record_slid_to_make_room_for_a_later_one_keeps_its_save
    rows = [row(:first, START), row(:second, START + (ROOM / 2))]
    shown, where = save_second_then_power_on(rows, album_copies: OVER_HALF_COPIES)

    assert_equal({ first: START, second: START + (2 * SMALL), album: START + (4 * SMALL) }, where)
    assert_equal 7, shown
  end

  # :album has one copy just below :second and now wants as many as save data holds. The records
  # are packed already, so sliding moves nothing and :second is lifted to the far end.
  def test_a_record_lifted_to_let_a_later_one_grow_keeps_its_save
    copies = (ROOM - (4 * SMALL)) / (2 * PAGE_HALF)
    rows = [row(:first, START), row(:album, START + (2 * SMALL), half: PAGE_HALF),
            row(:second, START + (2 * SMALL) + (2 * PAGE_HALF))]
    shown, where = save_second_then_power_on(rows, album_copies: copies)

    assert_equal({ first: START, album: START + (2 * SMALL), second: START + (2 * SMALL) + (copies * 2 * PAGE_HALF) },
                 where)
    assert_equal 7, shown
  end

  # :second has no row, and goes after :first, which is after a record this build dropped. :album
  # then takes the dropped room back and slides :second down.
  def test_a_new_record_slid_to_make_room_for_a_later_one_keeps_its_save
    rows = [row(:dropped, START, half: ROOM / 4), row(:first, START + (ROOM / 2))]
    shown, where = save_second_then_power_on(rows, album_copies: OVER_HALF_COPIES)

    assert_equal({ first: START, second: START + (2 * SMALL), album: START + (4 * SMALL) }, where)
    assert_equal 7, shown
  end

  # --- flash, which is wiped 4K at a time ---
  #
  # Where records go on flash is the same program on both backends, so the interpreter runs
  # it here. Flash keeps two 4K blocks for the two halves of the table, so save
  # data starts at 8K, and every half of a record takes whole blocks of its own.

  FLASH_START = 0x2000
  BLOCK = 0x1000

  # One record more — two blocks, however small — is past what 64K holds, and the build says
  # so rather than placing it over the end. Records this small fit the packed 32K, where a
  # half takes only its own bytes, so that is the size the build says they need.
  def test_on_flash_one_record_more_than_fits_is_refused
    records = { a: { copies: 2 }, b: { copies: 2 }, c: { copies: 2 }, d: {}, e: {} }
    message = assert_raises(ArgumentError) { game(records, save_memory: 64) }.message

    assert_match(/save_memory: 64/, message)
    assert_match(/need 32K/, message)
  end

  # A 64K game keeping one number in two copies: A saves one more heart than last time (7 the
  # first time) into the second copy, B erases it, and power-on loads it.
  private def flash_game
    built(save_memory: 64) do
      screen :tiled
      hearts = 0
      files = save_data(:file, copies: 2) { keep hearts }
      files[1].load
      game_loop do
        if pressed(:a)
          hearts = 6 if hearts == 0
          hearts += 1
          files[1].save
        end
        files[1].erase if pressed(:b)
      end
    end
  end
end
