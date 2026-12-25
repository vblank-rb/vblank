# frozen_string_literal: true

require "test_helper"

# A list declared `width: :unsigned_half` is kept in two bytes a slot on the Advance and read back
# with no sign: 65535 and 40000 come back as themselves, 65536 as 0, and the answers are the
# interpreter's.
class TestUnsignedHalfList < Minitest::Test
  private def rom
    VBlank.build("UHALF", console: :gba, out: nil, err: nil) do
      screen :bitmap
      places = list :places, capacity: 5, width: :unsigned_half, full_of: 0
      read = list :read, capacity: 6, width: :word, full_of: 0
      done = 0
      game_loop do
        if done.zero?
          [65_535, 40_000, 65_536, 32_768, 7].each_with_index { |number, at| places[at] = number }
          5.times { |at| read[at] = places[at] }
          read[5] = -1
          done = 1
        end
      end
    end
  end

  def test_the_list_is_two_bytes_a_slot
    place = rom.built.lists.fetch(:places)

    assert_equal 2, place.bytes
    assert_equal 4, rom.built.lists.fetch(:read).bytes
  end

  # A raw instruction can write any variable, so no list is proven to hold only numbers with no
  # sign in a game that has one. Here it writes -1 into +x+, which every statement sets to 40000
  # or nought, and the list keeps what it is given. The interpreter cannot run raw instructions, so
  # the answer is the number the instructions wrote.
  def test_a_list_keeps_a_number_that_a_raw_instruction_wrote
    address = lowered(raw_store_of_minus_one(0)).var_addresses.fetch(:x)
    gba = lowered(raw_store_of_minus_one(address))
    assert_equal address, gba.var_addresses.fetch(:x), "the raw instruction writes the variable"

    cartridge = VBlank::Cartridge::ROM.assemble(gba.code, title: "RAWLIST", code: "RAWL", maker: "98")
    seen = VBlank::Diagnostics::Verifier.new(cartridge, frames: 6, vars: gba.var_addresses)

    assert_equal(-1, seen.var(:got))
  end

  private def lowered(store)
    build = VBlank::IR::Build
    program = build.program(
      build.set(:x, build.int(40_000)),
      build.list_new(:read, 2, width: :word, full_of: 0),
      store,
      build.list_set(:read, build.int(0), build.var_ref(:x)),
      build.set(:got, build.list_get(:read, build.int(0))),
      build.loop_(build.wait_vblank)
    )
    GBA.new.tap { |gba| gba.lower(program) }
  end

  # ARM that stores -1 at +address+: load the address from the word after the branch, make -1,
  # store it, and jump over the word.
  private def raw_store_of_minus_one(address)
    VBlank::IR::Build.raw([0xE59F0008, 0xE3E01000, 0xE5801000, 0xEA000000, address].pack("V*"))
  end

  def test_the_numbers_read_back_with_no_sign_as_the_interpreter_reads_them
    built = rom
    got = VBlank::Diagnostics::Verifier.new(built, frames: 6, vars: built.var_addresses)
    want = VBlank::IR::Backends::Reference.new.run(built.source_program, frames: 6)

    assert_equal [65_535, 40_000, 0, 32_768, 7, -1], want.list(:read)
    assert_equal want.list(:read), got.list(:read), "read through the two-byte slots"
    assert_equal want.list(:places), got.list(:places)
  end
end
