# frozen_string_literal: true

require "test_helper"

# A game too big for a Super Nintendo cartridge is refused in words about the game: which of its
# parts is too big, how big it is, and what to do about it.
class TestSNESLinker < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Linker = SNES::Linker
  Section = VBlank::IR::Backends::Sections::Section
  Holding = VBlank::IR::Backends::Sections::Holding

  PICTURES = Holding.new(what: "the game's pictures", fix: "use fewer pictures")

  private def section(name, bytes)
    Section.new(name: name, bytes: "\0".b * bytes, labels: { name.tr(" ", "_") => 0 }, fixups: [], home: :banked,
                holds: PICTURES)
  end

  def test_a_game_part_bigger_than_a_bank_is_told_its_size_in_words
    error = assert_raises(Linker::TooBig) { Linker.new([section("tiles", 40_000)]).link }

    assert_match(/A bank of the cartridge holds 32 KB, and part of the game's pictures needs 39\.1 KB in one bank/,
                 error.message)
  end

  def test_a_game_with_more_than_the_banks_hold_is_told_the_sizes_in_words
    pictures = [section("pictures 0", 30_000), section("pictures 1", 30_000), section("pictures 2", 30_000)]
    error = assert_raises(Linker::TooBig) { Linker.new(pictures, most_banks: 2).link }

    assert_match(/A cartridge holds 2 banks of 32 KB\. Of what goes in them, the game's pictures take 87\.9 KB\./,
                 error.message)
  end
end
