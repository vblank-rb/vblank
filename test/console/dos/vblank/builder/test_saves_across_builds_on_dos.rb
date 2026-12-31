# frozen_string_literal: true

require "test_helper"

# A DOS save file never shrinks. A later build of a game can keep less than the file on the
# disk holds, and a record it did not change can then lie past what that build needs. The game
# holds the whole file, so the record is still there, and stays there for the builds after it.
# These play builds of one game in turn on one save, as a PC with the file on its disk plays
# an updated game.
class TestSavesAcrossBuildsOnDOS < Minitest::Test
  include VBlank::Testing

  # A game that moves a mark on by ten each time it is played and saves it, beside a list of
  # +world+ items in a record of two copies (nil: the build keeps no such record). The list is
  # saved once, where that record holds no good copy, with numbers at both its ends.
  private def kept_game(world:, save_memory: nil)
    VBlank.game("KEPT", consoles: %i[dos], save_memory: save_memory) do
      screen :bitmap
      mark = list :mark, capacity: 8, width: :byte
      8.times { mark.push 1 }
      if world
        flags = list :flags, capacity: world, width: :byte
        repeat(world) { |at| flags.push(at % 100) }
        worlds = save_data(:world, copies: 2) { keep flags }
      end
      players = save_data(:player, copies: 1) { keep mark }
      pass = 0
      found = 0
      world_found = 0
      first = 0
      ends = 0
      game_loop do
        pass += 1
        if pass == 2
          if players[0].good?
            players[0].load
            found = 1
          end
          mark[0] = mark[0] + 10
          players[0].save
          if world
            if worlds[0].good?
              worlds[0].load
              world_found = 1
            else
              flags[0] = 55
              flags[world - 1] = 77
              worlds[0].save
            end
          end
        end
        first = mark[0]
        ends = flags[0] + flags[world - 1] if world
      end
    end.program(console: :dos, variant: VBlank::Testing.variant || :none)
  end

  private def played(program, store) = game_player(save: store).run(program, frames: 150)

  # What the run found: whether the player's record was good, and the mark it then held.
  private def player_in(run) = [run[:found], run[:first]]

  def test_a_record_past_what_a_smaller_build_needs_is_kept_through_later_builds
    store = VBlank::IR::SaveImage.new
    assert_equal [0, 11], player_in(played(kept_game(world: 10_000), store))
    longest = store.memory.size

    assert_equal [1, 21], player_in(played(kept_game(world: 9_000), store))
    assert_equal longest, store.memory.size, "the file does not shrink"

    assert_equal [1, 31], player_in(played(kept_game(world: 10_000), store))
  end

  def test_a_record_dropped_by_one_build_and_brought_back_by_the_next_is_still_there
    store = VBlank::IR::SaveImage.new
    played(kept_game(world: 10_000), store)
    assert_equal [1, 21], player_in(played(kept_game(world: nil), store))
    run = played(kept_game(world: 10_000), store)

    assert_equal [1, 31], player_in(run)
    assert_equal [1, 55 + 77], [run[:world_found], run[:ends]]
  end

  # A record whose last byte is the file's last byte. 16,036 items make the two records end at
  # exactly 36K: 4,680 bytes of table, two halves of 16,060 and two of 32.
  private def ends_at_36k
    VBlank.game("KEPT", consoles: %i[dos]) do
      screen :bitmap
      flags = list :flags, capacity: 16_036, width: :byte
      mark = list :mark, capacity: 8, width: :byte
      8.times { mark.push 1 }
      save_data(:world, copies: 1) { keep flags }
      players = save_data(:player, copies: 1) { keep mark }
      pass = 0
      game_loop do
        pass += 1
        if pass == 2
          mark[0] = 11
          players[0].save
        end
      end
    end.program(console: :dos, variant: VBlank::Testing.variant || :none)
  end

  def test_a_record_that_ends_where_the_file_ends_is_kept
    store = VBlank::IR::SaveImage.new
    played(ends_at_36k, store)
    last = store.table.max_by(&:at)

    assert_equal [36 * 1024, 36 * 1024], [store.memory.size, last.at + (last.copies * 2 * last.half)]
    assert_equal [1, 21], player_in(played(kept_game(world: nil), store))
  end

  # A build that keeps one number in :first and seven copies of a thousand bytes in :album.
  private def album_game
    VBlank.game("ALBUM", consoles: %i[dos]) do
      screen :bitmap
      mine = 0
      pages = list :pages, capacity: 1000, width: :byte
      save_data(:first) { keep mine }
      save_data(:album, copies: 7) { keep pages }
      game_loop {}
    end.program(console: :dos, variant: VBlank::Testing.variant || :none)
  end

  # :album has one copy past what this build needs, and no free room holds seven until the
  # records are slid together, that one back inside with them.
  def test_a_record_past_what_the_build_needs_can_still_be_given_more_copies
    layout = VBlank::IR::SaveLayout
    start = layout::PACKED.data_start
    number = layout.half_bytes(4)
    rows = [[:first, start + 14_000, number], [:album, 40_000, layout.half_bytes(4 + 1000)]].map do |name, at, half|
      layout::Table::Row.new(key: layout.record_key(name), at: at, half: half, copies: 1)
    end
    store = VBlank::IR::SaveImage.new(kilobytes: 44).write_table(rows)
    played(album_game, store)

    assert_equal([[start, 1], [start + (2 * number), 7]], store.table.map { |row| [row.at, row.copies] })
  end

  # A file of 64K is as long as a flash chip, which says nothing of a file.
  def test_a_save_file_of_a_chips_size_starts_a_smaller_build
    store = VBlank::IR::SaveImage.new
    played(kept_game(world: nil, save_memory: 64), store)
    read_back = VBlank::IR::SaveImage.from_sav(store.to_sav)

    assert_equal [1, 21], player_in(played(kept_game(world: nil), read_back))
    assert_equal 64 * 1024, read_back.memory.size
  end
end
