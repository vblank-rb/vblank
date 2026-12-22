# frozen_string_literal: true

require "test_helper"

# Where the Genesis linker puts each section, and the holes it fills.
class TestGenesisLinker < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  M68000 = Genesis::M68000
  Linker = Genesis::Linker

  private def section(name, holds: nil)
    asm = M68000.new(name, holds: holds)
    yield asm
    asm.section
  end

  BANK = 0x8000

  # A section of +size+ bytes of one value; +home+ is :within_bank for a song or an effect.
  private def bytes_section(name, size, home: :any, fill: 0x11)
    asm = M68000.new(name, home: home)
    asm.data_bytes([fill] * size)
    asm.section
  end

  # A section that fills the first bank from the end of the header, except for +left+ bytes.
  private def filler_leaving(left) = bytes_section("filler", BANK - 0x200 - left, fill: 0x22)

  private def address_of_section(linked, name) = linked.sections.fetch(name).address

  def test_a_section_that_must_stay_in_a_bank_is_moved_to_the_next_one_when_it_would_cross
    linked = Linker.new([filler_leaving(100), bytes_section("song", 200, home: :within_bank)]).link

    assert_equal BANK, address_of_section(linked, "song")
  end

  def test_a_section_that_ends_exactly_on_the_boundary_is_not_moved
    linked = Linker.new([filler_leaving(100), bytes_section("song", 100, home: :within_bank)]).link

    assert_equal BANK - 100, address_of_section(linked, "song")
  end

  def test_a_section_two_bytes_over_the_boundary_is_moved
    linked = Linker.new([filler_leaving(100), bytes_section("song", 102, home: :within_bank)]).link

    assert_equal BANK, address_of_section(linked, "song"), "sections are whole words, so 102 is the next size up from 100"
  end

  def test_a_section_as_long_as_a_bank_that_starts_on_a_boundary_stays_there
    linked = Linker.new([filler_leaving(0), bytes_section("song", BANK, home: :within_bank)]).link

    assert_equal BANK, address_of_section(linked, "song")
    assert_equal (2 * BANK) - 0x200, linked.image.bytesize, "the cartridge ends where the song ends"
  end

  def test_a_section_longer_than_a_bank_is_refused_and_says_what_to_do
    error = assert_raises(Linker::TooBig) { Linker.new([bytes_section("song :tune", BANK + 2, home: :within_bank)]).link }

    assert_match(/song :tune/, error.message)
    assert_match(/split it in two/, error.message)
    assert_match(/fewer notes or parts/, error.message)
  end

  def test_the_hole_a_moved_section_leaves_is_filled_by_later_sections
    sections = [filler_leaving(100), bytes_section("song", 200, home: :within_bank), bytes_section("small", 60, fill: 0x33),
                bytes_section("song two", 30, home: :within_bank, fill: 0x44)]
    linked = Linker.new(sections).link

    assert_equal BANK, address_of_section(linked, "song")
    assert_equal BANK - 100, address_of_section(linked, "small"), "a plain section goes into the hole"
    assert_equal BANK - 40, address_of_section(linked, "song two"), "so does one that must stay in a bank, where it fits"
    assert_equal [0x33] * 60, linked.image.bytes[BANK - 100 - 0x200, 60]
    assert_equal [0x44] * 30, linked.image.bytes[BANK - 40 - 0x200, 30]
    assert_equal BANK + 200 - 0x200, linked.image.bytesize
  end

  def test_a_hole_too_small_for_a_section_is_left_for_a_later_one_that_fits
    sections = [filler_leaving(40), bytes_section("song", 200, home: :within_bank), bytes_section("big", 60), bytes_section("small", 30)]
    linked = Linker.new(sections).link

    assert_equal BANK + 200, address_of_section(linked, "big"), "60 bytes do not fit in 40"
    assert_equal BANK - 40, address_of_section(linked, "small")
  end

  def test_no_section_that_must_stay_in_a_bank_crosses_a_boundary_whatever_the_order_and_sizes
    sizes = [1000, 30_000, 4, 17_000, 17_000, 500, 32_768, 12_000, 20_000, 6]
    sizes.permutation.first(120).each_with_index do |order, run|
      sections = order.each_with_index.map { |size, at| bytes_section("s#{at}", size, home: at.even? ? :within_bank : :any, fill: at + 1) }
      linked = Linker.new(sections).link
      sections.each do |section|
        placed = linked.sections.fetch(section.name)
        if section.home == :within_bank
          assert_equal placed.address / BANK, (placed.address + section.size - 1) / BANK, "run #{run}: #{section.name} of #{section.size} at #{placed.address}"
        end
        assert_equal [section.bytes.getbyte(0)] * section.size, linked.image.bytes[placed.address - 0x200, section.size], "run #{run}: #{section.name} was overwritten"
      end
    end
  end

  # --- the window place and the bank of a label ---

  # A section of +size+ bytes with each label of +labels+ (a name and the byte it is at) in it.
  private def labelled(name, size, labels, home: :within_bank)
    asm = M68000.new(name, home: home)
    labels.sort_by(&:last).each do |label, at|
      asm.data_bytes([0] * (at - asm.here))
      asm.label(label)
    end
    asm.data_bytes([0] * (size - asm.here))
    asm.section
  end

  # What the sound processor reads: each label's window place (two bytes, low first), then its bank.
  private def pointer_section(*labels)
    asm = M68000.new("pointers")
    asm.label("pointers")
    asm.data_window_places(*labels)
    asm.data_banks(*labels)
    asm.section
  end

  private def pointers_read(linked, count)
    start = linked.address_of("pointers") - 0x200
    places = Array.new(count) { |one| linked.image.byteslice(start + (2 * one), 2).unpack1("v") }
    banks = Array.new(count) { |one| linked.image.getbyte(start + (2 * count) + one) }
    [places, banks]
  end

  def test_the_window_place_and_bank_are_right_at_the_first_and_last_bytes_of_a_bank
    sections = [labelled("zero", BANK - 0x200, { "last_of_zero" => BANK - 0x201 }, home: :any),
                labelled("one", BANK, { "first_of_one" => 0, "last_of_one" => BANK - 1 }),
                labelled("two", BANK, { "first_of_two" => 0 }),
                pointer_section("last_of_zero", "first_of_one", "last_of_one", "first_of_two")]
    linked = Linker.new(sections).link

    assert_equal BANK - 1, linked.address_of("last_of_zero")
    assert_equal BANK, linked.address_of("first_of_one")
    assert_equal [[0xFFFF, 0x8000, 0xFFFF, 0x8000], [0, 1, 1, 2]], pointers_read(linked, 4)
  end

  def test_a_window_place_is_the_low_fifteen_bits_with_the_top_bit_set
    linked = Linker.new([filler_leaving(0), labelled("tune", 100, { "tune" => 7 }), pointer_section("tune")]).link

    assert_equal BANK + 7, linked.address_of("tune")
    assert_equal [[0x8007], [1]], pointers_read(linked, 1)
  end

  def test_a_window_place_of_a_label_no_section_defines_is_refused
    assert_raises(Linker::Error) { Linker.new([pointer_section("nowhere")]).link }
  end

  def test_sections_go_one_after_another_from_the_end_of_the_header
    first = section("first") { |asm| asm.label("first"); asm.nop; asm.nop }
    second = section("second") { |asm| asm.label("second"); asm.rts }
    linked = Linker.new([first, second]).link

    assert_equal 0x200, linked.address_of("first")
    assert_equal 0x204, linked.address_of("second")
    assert_equal "4e714e714e75", linked.image.unpack1("H*")
  end

  def test_a_call_to_a_label_in_another_section_is_its_whole_address
    caller = section("caller") { |asm| asm.jsr(asm.abs_l("far")) }
    target = section("target") { |asm| asm.label("far"); asm.rts }
    image = Linker.new([caller, target]).link.image

    assert_equal "4eb900000206" "4e75", image.unpack1("H*")
  end

  def test_a_branch_is_a_distance_from_the_word_it_is_in
    code = section("code") do |asm|
      asm.label("top")
      asm.nop
      asm.bra("top")
    end
    image = Linker.new([code]).link.image

    assert_equal "4e71" "6000" "fffc", image.unpack1("H*"), "the hole is at 4, the target at 0"
  end

  def test_a_near_branch_is_one_word_with_the_distance_from_the_word_after_it_in_its_low_byte
    code = section("code") do |asm|
      asm.label("top")
      asm.nop
      asm.branch_near(:ne, "top")
      asm.branch_near(:eq, "on")
      asm.nop
      asm.label("on")
      asm.rts
    end
    image = Linker.new([code]).link.image

    assert_equal "4e71" "66fc" "6702" "4e71" "4e75", image.unpack1("H*")
  end

  def test_a_near_branch_to_the_next_instruction_or_too_far_is_refused
    to_next = section("code") { |asm| asm.branch_near(:ne, "next"); asm.label("next"); asm.rts }
    too_far = section("code") do |asm|
      asm.branch_near(:ne, "far")
      65.times { asm.nop }
      asm.label("far")
      asm.rts
    end

    assert_match(/near branch/, assert_raises(Linker::Error) { Linker.new([to_next]).link }.message)
    assert_match(/near branch/, assert_raises(Linker::Error) { Linker.new([too_far]).link }.message)
  end

  def test_a_table_of_addresses_names_labels
    code = section("code") do |asm|
      asm.label("here")
      asm.rts
      asm.label("table")
      asm.data_longs("here", "table")
    end

    assert_equal "4e75" "00000200" "00000202", Linker.new([code]).link.image.unpack1("H*")
  end

  def test_a_label_no_section_defines_is_refused
    code = section("code") { |asm| asm.jsr(asm.abs_l("nowhere")) }

    assert_raises(Linker::Error) { Linker.new([code]).link }
  end

  def test_a_label_defined_twice_is_refused
    one = section("one") { |asm| asm.label("same") }
    two = section("two") { |asm| asm.label("same") }

    assert_raises(Linker::Error) { Linker.new([one, two]).link }
  end

  def test_a_game_bigger_than_the_cartridge_says_which_of_its_parts_is_big
    holding = M68000::Holding.new(what: "the game's tables", fix: "make its tables shorter")
    big = section("tables", holds: holding) { |asm| asm.data_bytes([0] * 0x400000) }

    error = assert_raises(Linker::TooBig) { Linker.new([big]).link }

    assert_match(/does not fit in a Genesis cartridge/, error.message)
    assert_match(/make its tables shorter/, error.message)
  end
end
