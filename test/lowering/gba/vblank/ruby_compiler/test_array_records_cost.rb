# frozen_string_literal: true

require "test_helper"
require "stringio"

# A step of an animation: how long it shows, and which picture.
CostStep = Data.define(:ticks, :picture)

# What a frozen Array of records read at a place the game works out costs on the Advance, on the plain Ruby compiler:
# the ARM the GBA lowering emits, against the same game written with a `table` for each field by hand, which is how
# the console's own games keep read-only records (a column of bytes or words for each field). A straight run of
# instructions, so its size is its cost (.claude/testing/costs.md).
class TestArrayRecordsCost < Minitest::Test
  # A place proven in the Array: one table read for each field read, as by hand.
  def test_a_field_at_a_masked_place_costs_what_a_table_by_hand_does
    records = emitted_size do
      steps = [CostStep.new(3, 1), CostStep.new(5, 2), CostStep.new(2, 7), CostStep.new(9, 4)].freeze
      n = 0
      t = 0
      game_loop do
        n += 1
        t += steps[n & 3].ticks
      end
    end
    by_hand = emitted_size do
      ticks = table :ticks, [3, 5, 2, 9]
      n = 0
      t = 0
      game_loop do
        n += 1
        t += ticks[n & 3]
      end
    end

    assert_operator records, :<=, by_hand
  end

  # A field no line reads is no table in the cartridge and no read.
  def test_a_field_never_read_costs_nothing
    one_read = emitted_size do
      steps = [CostStep.new(3, 1), CostStep.new(5, 2), CostStep.new(2, 7), CostStep.new(9, 4)].freeze
      n = 0
      t = 0
      game_loop do
        n += 1
        t += steps[n & 3].ticks
      end
    end
    by_hand = emitted_size do
      ticks = table :ticks, [3, 5, 2, 9]
      table :pictures, [1, 2, 7, 4]
      n = 0
      t = 0
      game_loop do
        n += 1
        t += ticks[n & 3]
      end
    end

    assert_operator one_read, :<=, by_hand
  end

  # Two fields of one record read at one place, worked out once: two table reads, the place kept in a variable once.
  def test_two_fields_of_one_record_cost_what_two_tables_do
    records = emitted_size do
      steps = [CostStep.new(3, 1), CostStep.new(5, 2), CostStep.new(2, 7), CostStep.new(9, 4)].freeze
      n = 0
      t = 0
      game_loop do
        n += 1
        step = steps[(n >> 2) & 3]
        t += step.ticks + step.picture
      end
    end
    by_hand = emitted_size do
      ticks = table :ticks, [3, 5, 2, 9]
      pictures = table :pictures, [1, 2, 7, 4]
      n = 0
      t = 0
      game_loop do
        n += 1
        at = (n >> 2) & 3
        t += ticks[at] + pictures[at]
      end
    end

    assert_operator records, :<=, by_hand
  end

  def test_a_cartridge_reads_what_the_interpreter_does
    rom = VBlank.build("RECORDS", console: :gba, plain_ruby: :compiled, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      steps = [CostStep.new(3, 1), CostStep.new(500, -2), CostStep.new(2, 70_000)].freeze
      s = 0
      t = 0
      total = 0
      n = 0
      game_loop do
        n += 1
        t += 1
        if t >= steps[s].ticks % 7
          total = (total * 3) + steps[s].picture
          s = (s + 1) % 3
          t = 0
        end
        total &= 0xFFFFFF
        halt if n == 20
      end
    end
    played = Reference.new.run(rom.source_program, frames: 40)
    cartridge = VBlank::Diagnostics::Verifier.new(rom, frames: 40, vars: rom.var_addresses)

    refute_equal 0, played[:total]
    assert_equal [played[:n], played[:s], played[:total]], [cartridge.var(:n), cartridge.var(:s), cartridge.var(:total)]
  end

  private

  def emitted_size(&game)
    built = VBlank.game("COST", consoles: %i[gba], plain_ruby: :compiled) do
      screen :bitmap
      instance_exec(&game)
    end
    VBlank::IR::Backends::GBA.new.lower(built.program).bytesize
  end
end
