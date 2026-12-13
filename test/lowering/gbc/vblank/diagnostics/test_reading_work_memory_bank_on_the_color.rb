# frozen_string_literal: true

require "test_helper"

# A Color game keeps its numbers and lists in work memory bank 1, in the half of work memory whose
# bank the console switches at 0xD000 to 0xDFFF (Pan Docs, "CGB Registers: FF70 SVBK"). Its runtime
# switches in bank 6 for a few instructions to store a background cell in the map's shadow, so a
# frame the emulator ends in those instructions ends with bank 6 in view. A reader that read
# through whatever bank was in view then read the shadow's bytes where a list's header should be,
# and divided by a capacity of nought; a write went into bank 6 and corrupted the shadow.
class TestReadingWorkMemoryBankOnTheColor < Minitest::Test
  SVBK = 0xFF70
  BANK_BITS = 0x07
  GAME_BANK = 1
  FRAMES = 240
  # This game keeps a shadow of its map in bank 6 (Lowering::Picture#shadow_map?) and copies marked
  # half rows of it in the blank, so a frame the emulator ends in that copy ends with bank 6 in
  # view. Measured: at least 16 of its first 240 frames end in another bank. A floor of half that
  # leaves room for a change in what a pass costs and still fails if the game stops reaching it.
  FEWEST_OTHER_BANK_FRAMES = 8
  ITEMS = [1, 2, 3].freeze
  WRITTEN = [9, 8, 7].freeze

  # Two lists that fill the always-there half of work memory, so the first (`high`) lands in the
  # banked half. Each pass changes thousands of cells, far more than both lists of cells hold, so
  # the pass spends most of its time queuing cells and a frame often ends partway through a push.
  private def rom
    VBlank.build("FARREAD", console: :gbc, out: nil, err: nil) do
      screen :tiled
      image(:red_art, "#" => :red) { "########\n" * 8 }
      image(:blue_art, "#" => :blue) { "########\n" * 8 }
      tiles :set, "#" => :red_art, "." => :blue_art
      field = background :field, tiles: :set, map: Array.new(32) { "#" * 32 }
      high = list :high, capacity: 1400, width: :byte
      list :filler, capacity: 1400, width: :byte
      list :low, capacity: 1500, width: :byte
      ITEMS.each { |item| high.push item }
      passes = var :passes, 0
      game_loop do
        passes += 1
        6000.times { |i| field.set_tile i % 32, (i / 32) % 32, (passes.odd? ? "." : "#") }
      end
    end
  end

  private def reader_for(built)
    reader = VBlank::Diagnostics::Verifier.new(built, frames: 1, vars: built.var_addresses)
    assert_operator built.built.lists.fetch(:high).first, :>=, 0xD000, "the list under test must sit in the banked half"
    reader
  end

  private def bank_in_view(reader) = reader.mem8(SVBK) & BANK_BITS

  def test_a_list_in_the_banked_half_reads_the_same_on_every_frame
    reader = reader_for(rom)

    in_another_bank = (1..FRAMES).count do
      reader.step(1)
      bank = bank_in_view(reader)
      assert_equal ITEMS, reader.list(:high), "frame #{reader.frames_played}, bank #{bank} in view"
      bank != GAME_BANK
    end

    assert_operator in_another_bank, :>=, FEWEST_OTHER_BANK_FRAMES, "too few frames ended in another bank to prove anything"
  end

  def test_a_write_to_the_banked_half_on_another_banks_frame_lands_in_bank_1
    built = rom
    reader = reader_for(built)
    slots = built.built.lists.fetch(:high).first + VBlank::IR::Backends::GBC::Runtime::Lists::HEADER

    reader.step(1) until bank_in_view(reader) != GAME_BANK
    reader.write32(slots, WRITTEN.each_with_index.sum { |item, i| item << (8 * i) })
    reader.step(1) until bank_in_view(reader) == GAME_BANK

    assert_equal WRITTEN, reader.list(:high), "a write made while another bank was in view went to that bank"
  end
end
