# frozen_string_literal: true

require "test_helper"
require "stringio"

# TABLE GROUPS ON A PC (`table_groups`, `levels.load`), in DOSBox, held to the interpreter after every pass.
# A PC keeps every table in the program's art segment whichever group is loaded, so loading a group writes
# nothing and a read of a grouped table is the read of any other table: the same instructions, with no base
# to add and no copy to wait for. What stops the game on a table whose group is not loaded is the
# interpreter's check, which the checked run plays beside the program (Reference#refuse_table_not_loaded!).
class TestDOSTableGroups < Minitest::Test
  DOS = VBlank::IR::Backends::DOS

  # DOSBox cycles in a frame of the default screen (Screen#cycles_a_frame).
  FRAME_CYCLES = 359_200

  FOREST = [11, 12, 13, 14].freeze
  CAVE = [-21, 22, -23, 24, 25, 26].freeze

  # Each pass loads the next level (0, 1, 0, ...) and reads an entry of the table that level holds, one
  # every level shares, and one no group holds.
  private def levels_game
    VBlank.game("LEVELS", consoles: %i[dos]) do
      screen :bitmap
      forest = table :forest, FOREST
      cave = table :cave, CAVE
      sky = table :sky, [31, 32]
      always = table :always, [7, 8], width: :byte
      levels = table_groups :levels, { 0 => %i[forest sky], 1 => %i[cave sky] }
      level = var :level, 0
      passes = var :passes, 0
      read = var :read, 0
      shared = var :shared, 0
      kept = var :kept, 0
      game_loop do
        levels.load level
        read.store!(forest[passes]) if level == 0
        read.store!(cave[passes]) if level == 1
        shared.store!(sky[passes])
        kept.store!(always[passes])
        passes.increase!(1)
        level.store!(1 - level)
      end
    end
  end

  def test_a_game_loading_groups_reads_the_tables_of_the_group_it_loaded
    run = DOS::CheckedRun.new.run(levels_game.program(console: :dos), frames: 6)

    assert_equal 6, run[:passes]
    assert_equal CAVE[5], run[:read], "the sixth pass loaded level 1"
    assert_equal 32, run[:shared], "the sky is in both groups"
    assert_equal 8, run[:kept]
  end

  def test_a_load_writes_no_instruction_of_its_own
    with_groups = DOS.new.build(levels_game.program(console: :dos)).bytes.bytesize
    without = DOS.new.build(levels_game_without_groups.program(console: :dos)).bytes.bytesize

    assert_operator with_groups - without, :<=, 16, "a load of a group is a few instructions at most: #{with_groups - without} bytes"
  end

  # Groups together past the segment the tables live in wait on a bigger one, and say so as a build that is
  # not made yet, never as a broken game.
  def test_groups_together_past_the_art_segment_are_refused_as_not_made_yet
    game = VBlank.game("BIGLEVELS", consoles: %i[dos]) do
      screen :bitmap
      first = table :first, Array.new(12_000) { |at| 100_000 + at }, width: :word
      second = table :second, Array.new(12_000) { |at| 200_000 + at }, width: :word
      levels = table_groups :levels, { 0 => %i[first], 1 => %i[second] }
      read = var :read, 0
      game_loop do
        levels.load 0
        read.store!(first[3])
        levels.load 1
        read.store!(second[3])
      end
    end
    error = assert_raises(DOS::Lowering::NotMadeYet) { DOS.new.build(game.program(console: :dos, variant: VBlank::Console::NO_VARIANT)) }

    assert_match(/segment/, error.message)
  end

  # The same game with the load left out and the reads as they were, which the interpreter would stop, so it
  # is only built and measured.
  private def levels_game_without_groups
    VBlank.game("PLAIN", consoles: %i[dos]) do
      screen :bitmap
      forest = table :forest, FOREST
      cave = table :cave, CAVE
      sky = table :sky, [31, 32]
      always = table :always, [7, 8], width: :byte
      level = var :level, 0
      passes = var :passes, 0
      read = var :read, 0
      shared = var :shared, 0
      kept = var :kept, 0
      game_loop do
        read.store!(forest[passes]) if level == 0
        read.store!(cave[passes]) if level == 1
        shared.store!(sky[passes])
        kept.store!(always[passes])
        passes.increase!(1)
        level.store!(1 - level)
      end
    end
  end

  # A read of a grouped table costs what the same read of a table in no group does: the reads here are the
  # same on both sides, so the difference is what grouping adds, and a budget of one cycle a read keeps out a
  # base added or a copy made. Four reads a pass.
  READS = 4
  BUDGET_CYCLES_A_READ = 1

  def test_a_read_of_a_grouped_table_costs_what_a_read_of_any_table_does
    cost = (awake_share(levels_game) - awake_share(levels_game_without_groups)) * FRAME_CYCLES / READS

    assert_operator cost, :<, BUDGET_CYCLES_A_READ, "grouping adds #{cost.round(2)} cycles a read"
  end

  private def awake_share(game)
    rom = game.build_rom(console: :dos, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end
end
