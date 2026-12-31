# frozen_string_literal: true

require "test_helper"

# A DOS game saves in a file, so its save memory is as big as what its records need: 32K, and more
# where they do not fit that, with no chip's sizes to step through. These play each game twice on
# the same save, as a PC switched off and on again with the file on its disk.
class TestSavesPast32kOnDOS < Minitest::Test
  include VBlank::Testing

  # Each copy of the record keeps two halves of 10,020 bytes, so copy 3 starts just below the 64K
  # line and its first half runs across it, and copy 7 is past 128K.
  ITEMS = 10_000

  private def big_saves(copies:, saved_copy:, **options)
    VBlank.game("BIGSAVE", consoles: %i[dos], **options) do
      screen :bitmap
      flags = list :flags, capacity: ITEMS, width: :byte
      repeat(ITEMS) { |at| flags.push(at % 100) }
      pass = 0
      loaded = 0
      first = 0
      last = 0
      files = save_data(:file, copies: copies) { keep flags }
      game_loop do
        pass += 1
        if pass == 2
          if files[saved_copy].good?
            files[saved_copy].load
            loaded = 1
          else
            flags[0] = 55
            flags[ITEMS - 1] = 77
            files[saved_copy].save
          end
        end
        first = flags[0]
        last = flags[ITEMS - 1]
      end
    end.program(console: :dos, variant: :none)
  end

  private def played(program, store, frames: 150) = game_player(save: store).run(program, frames: frames)

  private def assert_loaded(run)
    assert_equal [1, 55, 77], [run[:loaded], run[:first], run[:last]]
  end

  def test_a_record_that_runs_across_the_64k_line_is_loaded_again
    program = big_saves(copies: 4, saved_copy: 3)
    store = VBlank::IR::SaveImage.new
    played(program, store)

    assert_operator store.read_bytes(65_520, 32).uniq.size, :>, 2, "the record lies on both sides of 64K"
    assert_loaded played(program, store)
  end

  def test_records_past_128k_are_loaded_again
    program = big_saves(copies: 8, saved_copy: 7)
    store = VBlank::IR::SaveImage.new
    played(program, store)

    assert_operator store.memory.size, :>, 128 * 1024
    assert_loaded played(program, store)
  end

  def test_a_save_memory_the_game_names_is_a_file_of_that_size
    program = big_saves(copies: 1, saved_copy: 0, save_memory: 64)
    store = VBlank::IR::SaveImage.new
    played(program, store)

    assert_equal 64 * 1024, store.memory.size
    assert_loaded played(program, store)
  end

  # The first build of a game keeps a little; a later one keeps more than 32K beside it.
  private def growing_game(grown:)
    VBlank.game("GROWS", consoles: %i[dos]) do
      screen :bitmap
      best = save_var :best, 5
      name = list :name, capacity: 8, width: :byte
      8.times { name.push 1 }
      pass = 0
      loaded = 0
      first = 0
      files = save_data(:file, copies: 1) { keep name }
      if grown
        flags = list :flags, capacity: ITEMS, width: :byte
        repeat(ITEMS) { |at| flags.push(at % 100) }
        big = save_data(:big, copies: 4) { keep flags }
      end
      game_loop do
        pass += 1
        if pass == 2
          if files[0].good?
            files[0].load
            loaded = 1
          else
            best = 42
            name[0] = 9
            files[0].save
          end
          big[3].save if grown
        end
        first = name[0]
      end
    end.program(console: :dos, variant: :none)
  end

  def test_a_32k_save_loads_in_a_game_that_has_since_grown_past_32k
    store = VBlank::IR::SaveImage.new
    played(growing_game(grown: false), store, frames: 40)
    assert_equal 32 * 1024, store.memory.size

    run = played(growing_game(grown: true), store)
    assert_equal [1, 42, 9], [run[:loaded], run[:best], run[:first]]
    assert_operator store.memory.size, :>, 64 * 1024

    run = played(growing_game(grown: true), store)
    assert_equal [1, 42, 9], [run[:loaded], run[:best], run[:first]]
  end
end
