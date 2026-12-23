# frozen_string_literal: true

require "test_helper"

# A list filled from a table kept in the cartridge's banks (Runtime::Lists#emit_copy_from_bank): the
# values are the interpreter's, what a game that does not need it carries is nothing, and a copy
# from a bank costs a fixed amount more than one from view, however many entries it copies.
class TestGBCListCopyFromBanks < Minitest::Test
  # A table past this is cut into parts of this size (Runtime::Calls::TABLE_PART_BYTES).
  PART = VBlank::IR::Backends::GBC::Runtime::Calls::TABLE_PART_BYTES
  COPY_ROUTINES = /\Art_list_/
  FRAMES_MEASURED = 60
  Linker = VBlank::IR::Backends::GBC::Linker
  PLANS = 60
  PLAN_BYTES = 10 # below every step a table that is read goes to a bank at
  PAD_BYTES = 15
  OVER_BYTES = 100
  LONG_BYTES = 8000

  private def program_of(&game)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&game)
    builder.finalize_program
    builder.program
  end

  private def built(program) = VBlank::IR::Backends::GBC.new.build(program, title: "COPIES").built

  # A tiled screen with nothing to show is refused, so each game played here has one sprite.
  private def program_showing_a_dot(&game)
    program_of do
      screen :tiled
      colors :dot_colors, [:transparent, :white]
      image :dot, width: 8, height: 8, colors: :dot_colors, places: Array.new(64, 1)
      sprite :dot, at: [0, 0]
      instance_eval(&game)
    end
  end

  # Tables of 8, 16 and 32 bit entries, each past a part's size, copied across the edge of a part,
  # from part of the way in and from past the end, into lists in the half of work memory that is
  # switched in.
  private def copies_across_parts
    program_showing_a_dot do
      bytes = table :bytes, Array.new(PART + 900) { |i| (i % 201) - 100 }, width: :byte
      halves = table :halves, Array.new((PART / 2) + 500) { |i| ((i * 13) % 30_000) - 15_000 }, width: :half
      words = table :words, Array.new((PART / 4) + 300) { |i| (i * 100_003) - 1_000_000 }, width: :word
      # Longer than the half of work memory always in view has room for, so it goes in the other.
      a = list :a, capacity: 3500, width: :byte
      b = list :b, capacity: 40, width: :half
      c = list :c, capacity: 40
      d = list :d, capacity: 8, width: :byte
      step = var :step, 0
      at = var :at, 0
      game_loop do
        step += 1
        at = PART - 24 + (step * 3)
        a.copy_from bytes, at: at, count: 40
        at = (PART / 2) - 24 + (step * 3)
        b.copy_from halves, at: at, count: 40
        at = (PART / 4) - 24 + (step * 3)
        c.copy_from words, at: at, count: 40
        at = 30_000
        d.copy_from bytes, at: at, count: 8
      end
    end
  end

  def test_lists_filled_across_the_parts_of_banked_tables_hold_what_the_interpreter_holds
    game_player.run(copies_across_parts, frames: 12)
  end

  def test_those_tables_are_out_of_view_and_the_lists_in_switched_memory
    cartridge = built(copies_across_parts)

    assert cartridge.code.key?("rt_list_copy_part"), "the copy across parts"
    %w[bytes halves words].each { |name| assert cartridge.code.key?("table #{name} part 1"), name }
    assert_operator cartridge.lists.fetch(:a).first, :>=, 0xD000
  end

  # Sixty small tables of bytes, and one each of 16 and 32 bit entries, every one only copied into
  # lists by a func, two of them from part of the way in; and +filler+ tables of 15 bytes that the
  # game reads by index, which no step keeps in a bank. +long+ tables of 8000 bytes are copied by
  # the same func. Each table is one part.
  private def many_copied_tables(filler:, long: 0)
    program_showing_a_dot do
      plans = (0...PLANS).map { |n| table :"plan#{n}", Array.new(PLAN_BYTES) { |i| ((i + n) % 50) - 10 }, width: :byte, signed: true }
      halves = table :halves, Array.new(24) { |i| (i * 1000) - 9000 }, width: :half, signed: true
      words = table :words, Array.new(12) { |i| (i * 100_003) - 500_000 }, width: :word
      longs = (0...long).map do |n|
        table :"long#{n}", Array.new(LONG_BYTES) { |i| (i + n) % 100 }, width: :byte
      end
      pads = (0...filler).map { |n| table :"pad#{n}", Array.new(PAD_BYTES) { |i| (i + n) % 100 }, width: :byte }
      row = list :row, capacity: PLAN_BYTES, width: :byte
      wide = list :wide, capacity: 8, width: :half
      wider = list :wider, capacity: 8
      pass = var :pass, 0
      total = var :total, 0
      at = var :at, 0
      func :take do
        plans.each_with_index { |plan, n| row.copy_from plan, at: 0, count: PLAN_BYTES if (pass % PLANS) == n }
        at = pass % 16
        wide.copy_from halves, at: at, count: 8
        at = pass % 4
        wider.copy_from words, at: at, count: 8
        longs.each { |source| row.copy_from source, at: pass, count: PLAN_BYTES }
      end
      game_loop do
        pass += 1
        pads.each { |pad| total += pad[pass & 7] }
        call :take
      end
    end
  end

  # The bytes of the part always in view left over by +built+, a game that fits as it first tries:
  # to within the few bytes of whatever follows its last label there.
  private def free_in_view(built)
    Linker::BANK_SIZE - built.code.values.map(&:address).select { |address| address < Linker::BANK_SIZE }.max
  end

  # Filler that leaves the game over by a little, more than the estimate can be out by and less
  # than the copied tables take.
  private def filler_that_banks_the_copied_tables(long: 0)
    (free_in_view(built(many_copied_tables(filler: 0, long: long))) + OVER_BYTES).fdiv(PAD_BYTES).ceil
  end

  def test_small_tables_that_are_only_copied_go_to_banks_when_the_build_needs_the_room
    program = many_copied_tables(filler: filler_that_banks_the_copied_tables(long: 3), long: 3)
    cartridge = built(program)

    %w[plan0 halves words].each { |name| assert cartridge.code.key?("table #{name} part 0"), name }
    assert cartridge.code.key?("rt_list_copy_banked")
    refute cartridge.code.key?("rt_list_copy_part"), "no copy across parts where every table is one part"
    code_bank = cartridge.code.fetch(VBlank::IR::Backends::GBC::Lowering.routine_label(:take)).bank
    assert_operator code_bank, :>, 0
    # Three tables of 8000 bytes are more than one bank of 16384 holds, so the code copies at
    # least one of them from a bank that is not its own.
    long_banks = (0...3).map { |n| cartridge.code.fetch("table long#{n} part 0").bank }
    refute_empty long_banks - [code_bank]
    game_player.run(program, frames: PLANS + 5)
  end

  # Two tables of 1100 bytes, both past the size the first build banks at: one only copied into a
  # list, and one the game reads by index too.
  def test_the_first_build_keeps_a_table_in_view_that_is_read_by_index_as_well_as_copied
    program = program_showing_a_dot do
      only = table :only, Array.new(1100) { |i| (i % 100) - 50 }, width: :byte
      both = table :both, Array.new(1100) { |i| (i % 90) - 45 }, width: :byte
      a = list :a, capacity: 16, width: :byte
      b = list :b, capacity: 16, width: :byte
      pass = var :pass, 0
      total = var :total, 0
      game_loop do
        pass += 1
        a.copy_from only, at: pass, count: 16
        b.copy_from both, at: pass, count: 16
        total += both[pass]
      end
    end
    code = built(program).code

    assert code.key?("table only part 0")
    assert code.key?("table both")
    refute code.key?("table both part 0")
    game_player.run(program, frames: 8)
  end

  def test_a_game_that_fits_carries_nothing_of_the_copy_from_a_bank
    code = built(many_copied_tables(filler: 0)).code

    refute code.key?("rt_list_copy_banked")
    assert code.key?("table plan0"), "the table is in view"
  end

  # The cycles a frame spends in the list routines, copying +count+ bytes of a table of +length+ a
  # pass. A table of 1024 bytes or more goes to a bank (Lowering::BANKED_TABLE_BYTES).
  private def copy_cycles(length:, count:)
    program = program_of do
      screen :tiled
      source = table :source, Array.new(length) { |i| (i % 100) - 50 }, width: :byte, signed: true
      row = list :row, capacity: 64, width: :byte
      game_loop { row.copy_from source, at: 10, count: count }
    end
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      30.times { core.run_frame }
      spent = core.profile_gb(FRAMES_MEASURED)[:spent]
      fixed = cartridge.built.code.select { |_label, place| place.address < 0x4000 }
      starts = fixed.map { |label, place| [label, place.address] }.sort_by(&:last)
      spent.sum do |key, took|
        address = key & 0xFFFF
        next 0 unless address < 0x4000

        at = starts.bsearch_index { |_label, start| start > address } || starts.length
        at.positive? && starts[at - 1].first.to_s.match?(COPY_ROUTINES) ? took : 0
      end.fdiv(FRAMES_MEASURED)
    ensure
      core&.destroy
    end
  end

  # Pan Docs, "CPU Instruction Set": the copy from a bank adds a set run of instructions around the
  # loop the copy from view runs, so what it adds does not grow with the entries.
  def test_a_copy_from_a_bank_costs_a_fixed_amount_more_than_one_from_view
    extra = [4, 64].to_h do |count|
      [count, copy_cycles(length: 1100, count: count) - copy_cycles(length: 1000, count: count)]
    end

    assert_operator extra.fetch(4), :>, 0
    assert_in_delta extra.fetch(4), extra.fetch(64), 4
  end
end
