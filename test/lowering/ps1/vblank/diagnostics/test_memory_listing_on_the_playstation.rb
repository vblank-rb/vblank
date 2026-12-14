# frozen_string_literal: true

require "test_helper"
require "stringio"
require "memory_listing_tests"

%w[pacman wanderers].each { |name| ShareableConstants.require_file(VBlank.root.join("examples/#{name}").to_s) }

# What a built PlayStation game keeps in its main memory and its quick memory (the scratchpad), from
# what the build handed out there (Diagnostics::MemoryListing): each number, list and pool by the
# game's name with the bytes it was kept in, and totals that add up to the build's own figures.
class TestMemoryListingOnThePlayStation < Minitest::Test
  include MemoryListingTests

  Listing = VBlank::Diagnostics::MemoryListing
  Hardware = VBlank::Console::PS1Hardware

  def test_both_memories_are_listed_with_totals_that_add_up
    listing = Listing.of(build(small_game(40)))

    assert_equal "ps1", listing.console
    assert_equal ["main memory", "quick memory"], listing.regions.map(&:name)
    listing.regions.each { |region| assert_equal region.used, region.entries.sum(&:bytes), region.name }
    assert_equal Hardware::SCRATCHPAD_SIZE, listing.region("quick memory").total
  end

  # The program's code and tables are loaded into main memory too, so what is free is what the
  # program and the game's values both leave, worked out here from the finished program's header.
  def test_the_room_the_program_takes_is_not_given_as_free
    rom = build(small_game(40))
    main = Listing.of(rom).region("main memory")
    load_at = rom.bytes.byteslice(VBlank::Cartridge::PS1EXE::LOAD_AT, 4).unpack1("L<")
    program = rom.built.bytes.code + rom.built.bytes.data

    assert_equal Hardware::PROGRAM_END - load_at - program, main.free
    assert_operator main.held_back, :>=, program
    assert_match(/held back for the program's code and tables, and the gap before them/, rendered(Listing.of(rom)))
    refute_match(/the program takes/, rendered(Listing.of(rom)))
  end

  def test_each_number_is_named_with_its_bytes_in_the_memory_it_is_kept_in
    quick = Listing.of(build(small_game(0))).region("quick memory")
    entry = quick.entries.find { |each| each.key == "counted" }

    assert_equal [:variable, "counted", 4], [entry&.kind, entry&.name, entry&.bytes]
    assert_match(/every number in four bytes/, entry.reason)
  end

  def test_a_pool_is_listed_as_the_one_pool
    entries = entries_of(Listing.of(build(pool_game(:ps1))))
    pool = entries.select { |entry| entry.name.start_with?("pool :") }

    assert_equal [[:pool, "pool :sparks"]], pool.map { |entry| [entry.kind, entry.name] }.uniq
  end

  def test_no_name_the_build_made_up_reaches_the_author
    [Pacman::GAME, Wanderers::GAME].each do |game|
      listing = Listing.of(game.build_rom(console: :ps1, out: nil, err: nil))

      assert_empty entries_of(listing).map(&:name).grep(/__|\brt\b/), game.to_s
      listing.regions.each do |region|
        assert_equal region.entries.size, region.entries.map(&:key).uniq.size, "two entries with one key in #{region.name}"
      end
    end
  end

  def test_every_example_is_listed_with_totals_that_add_up
    assert_every_example_listed(:ps1)
  end

  def test_the_comparison_lists_exactly_the_array_added
    before = Listing.of(build(small_game(0)))
    after = Listing.of(build(small_game(40)))

    changes = Listing::Comparison.new(before, after).changes

    assert_equal ["list items"], changes.select { |change| change.change == :added }.map(&:key)
    assert_equal [:added], changes.map(&:change).uniq
  end

  # Two lists of 249,200 words pass the build's count of the memory and, with what the runtime
  # keeps there, stop short of its end: too little is left for the program.
  def test_a_game_with_no_room_for_its_program_is_listed_with_how_far_over_it_is
    error, listing = refused(full_game(249_200))
    program = Integer(error.message[/its program takes (\d+) bytes/, 1])
    main = listing.region("main memory")

    assert_equal "ps1", listing.console
    assert_operator main.overflow, :>, 0
    assert_equal 2, entries_of(listing).count { |entry| entry.kind == :list }
    assert_includes rendered(listing), "the program takes #{Listing.bytes_in_words(program)}, " \
                                       "and only #{Listing.bytes_in_words(main.held_back)} was left for it"
  end

  # Two lists of 249,300 words still pass the build's count and both get their places, and leave
  # too little for the 4K of draw lists the runtime keeps, which is refused its place.
  def test_a_game_whose_values_do_not_fit_is_listed_with_how_far_over_it_is
    error, listing = refused(full_game(249_300))
    main = listing.region("main memory")
    needed, left = error.message.match(/needs (\d+) bytes, and (\d+) are left/).captures.map { |each| Integer(each) }

    assert_kind_of VBlank::IR::Backends::PS1::Memory::Full, error
    assert_equal needed - left, main.overflow
    assert_equal main.total - main.used, left
    refute_match(/held back/, rendered(listing), "no program was written")
  end

  private def refused(game)
    read = nil
    error = assert_raises(VBlank::BuildError) do
      game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false,
                     on_read: ->(evaluated) { read = evaluated.program })
    end
    [error, Listing.refused_by(error, read)]
  end

  private def build(game) = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)

  private def rendered(listing)
    out = StringIO.new
    listing.render(out: out)
    out.string
  end

  private def small_game(items_capacity)
    VBlank.game("MEMORY PLAYSTATION", consoles: %i[gba ps1]) do
      screen :bitmap
      counted = 0
      items = Array.new(capacity: items_capacity, width: :half) if items_capacity.positive?
      game_loop do
        counted += 1
        items.push(counted & 15) if items_capacity.positive? && counted < 30
      end
    end
  end

  private def full_game(capacity)
    VBlank.game("MEMORY FULL", consoles: %i[ps1]) do
      screen :bitmap
      first = Array.new(capacity: capacity, width: :word)
      second = Array.new(capacity: capacity, width: :word)
      game_loop do
        first.push(1) if first.size < 4
        second.push(1) if second.size < 4
      end
    end
  end
end
