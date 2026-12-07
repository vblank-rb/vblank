# frozen_string_literal: true

require "test_helper"
require "stringio"

ShareableConstants.require_file(VBlank.root.join("examples/breakout").to_s)
ShareableConstants.require_file(VBlank.root.join("examples/pacman").to_s)

# What a built Advance game keeps in its quick memory and its roomy one, listed from the claims the
# build made when it handed the memory out (Diagnostics::MemoryListing), so its totals are the
# build's own used and free figures, and a value is named as the game names it.
class TestMemoryListing < Minitest::Test
  Listing = VBlank::Diagnostics::MemoryListing

  def test_the_quick_memory_totals_are_the_builds_own_figures
    rom = build(plain_game)
    placement = rom.built.placement
    quick = Listing.of(rom).region("quick memory")

    assert_equal [placement.used_bytes, placement.free_bytes, placement.total_bytes], [quick.used, quick.free, quick.total]
    assert_equal placement.used_bytes, quick.entries.sum(&:bytes), "every byte used is listed under something"
  end

  def test_each_number_the_game_keeps_is_listed_by_its_name_with_its_size_and_why
    quick = Listing.of(build(plain_game)).region("quick memory")

    counted = quick.entries.find { |entry| entry.key == "counted" }
    assert_equal [:variable, 4, "counted"], [counted.kind, counted.bytes, counted.name]
    assert_match(/whole word/, counted.reason)
  end

  def test_an_array_is_listed_with_the_word_that_says_how_many_it_holds
    quick = Listing.of(build(game_with_array(64))).region("quick memory")

    items = quick.entries.find { |entry| entry.key == "list items" }
    assert_equal :list, items.kind
    assert_equal 64 * 2 + 4, items.bytes
    assert_match(/64 slots of 2 bytes/, items.reason)
    assert_nil quick.entries.find { |entry| entry.key == "items__len" }
  end

  def test_a_sprites_numbers_are_named_for_the_sprite
    quick = Listing.of(build(sprite_game)).region("quick memory")

    names = quick.entries.select { |entry| entry.kind == :variable }.map(&:name)
    assert_includes names, "sprite :hero, its x"
    assert_includes names, "sprite :hero, its y"
  end

  def test_the_comparison_of_two_builds_names_the_array_added
    before = Listing.of(build(plain_game))
    after = Listing.of(build(game_with_array(64)))

    changes = Listing::Comparison.new(before, after).changes
    items = changes.find { |change| change.key == "list items" }

    assert_equal [:added, 64 * 2 + 4], [items.change, items.delta]
  end

  def test_no_name_the_build_made_up_reaches_the_author
    Listing.of(Pacman.build_rom(out: nil, err: nil)).regions.each do |region|
      leaked = region.entries.map(&:name).grep(/__|\A_picked/)
      assert_empty leaked, "#{region.name} names"
    end
  end

  def test_listings_of_two_consoles_are_not_compared
    advance = Listing.of(build(plain_game))
    color = Listing.new(console: "gbc", regions: advance.regions)

    error = assert_raises(ArgumentError) { Listing::Comparison.new(advance, color) }
    assert_match(/different consoles/, error.message)
  end

  def test_the_totals_of_the_comparison_are_the_differences_of_the_builds_figures
    before = build(plain_game)
    after = build(game_with_array(64))

    used = Listing::Comparison.new(Listing.of(before), Listing.of(after)).totals.fetch("quick memory")

    assert_equal [before.built.placement.used_bytes, after.built.placement.used_bytes], used
  end

  def test_a_list_kept_in_the_roomy_memory_is_listed_there_and_its_totals_are_the_builds_own
    rom = build(roomy_game)
    roomy = Listing.of(rom).region("roomy memory")

    assert_equal [rom.built.roomy_memory.used, rom.built.roomy_memory.free], [roomy.used, roomy.free]
    assert_equal roomy.used, roomy.entries.sum(&:bytes)
    assert_includes roomy.entries.map(&:key), "list cold"
    assert_nil Listing.of(rom).region("quick memory").entries.find { |entry| entry.key == "list cold" }
  end

  def test_the_listing_of_the_flagship_examples_adds_up_to_the_builds_own_figures
    { "breakout" => Breakout, "pacman" => Pacman }.each do |example, game|
      listing = Listing.of(game.build_rom(out: nil, err: nil))
      listing.regions.each do |region|
        assert_equal region.used, region.entries.sum(&:bytes), "#{example}: #{region.name}"
      end
    end
  end

  def test_each_routine_kept_in_quick_memory_is_listed_by_name_with_its_bytes
    rom = build(routine_game(0))
    placement = rom.built.placement
    listing = Listing.of(rom)
    quick = listing.region("quick memory")

    wipe = quick.entries.find { |entry| entry.key == "routine wipe" }
    assert_equal [:code, "func :wipe"], [wipe.kind, wipe.name]
    assert_equal placement.emitted_sizes.fetch(:wipe), wipe.bytes
    assert_equal placement.used_bytes, quick.entries.sum(&:bytes), "the routines and the rest add up to what was used"
  end

  def test_a_routine_that_did_not_fit_is_listed_as_run_from_the_cartridge_with_what_it_needed
    rom = build(routine_game(6400))
    listing = Listing.of(rom)
    left_out = listing.region(Listing::CARTRIDGE_ROUTINES)
    passed = rom.built.placement.passed_over.first

    entry = left_out.entries.find { |each_entry| each_entry.key == "routine #{passed.name}" }
    assert_equal rom.built.placement.emitted_sizes.fetch(passed.name), entry.bytes
    assert_match(/needed/, entry.reason)
    assert_nil listing.region("quick memory").entries.find { |each_entry| each_entry.key == entry.key }
    assert_equal left_out.used, left_out.entries.sum(&:bytes)
  end

  def test_the_comparison_names_a_routine_that_moved_out_of_quick_memory
    before = Listing.of(build(routine_game(0)))
    after = Listing.of(build(routine_game(6400)))

    moved = Listing::Comparison.new(before, after).changes.select { |change| change.change == :moved && change.key.start_with?("routine ") }

    refute_empty moved
    assert_equal ["quick memory"], moved.map(&:from_region).uniq
    assert_equal [Listing::CARTRIDGE_ROUTINES], moved.map(&:region).uniq
  end

  def test_a_build_that_does_not_measure_routines_still_lists_the_sizes_they_came_out_at
    rom = VBlank.build("MEMORY UNMEASURED", console: :gba, fast_code: false, out: StringIO.new, err: StringIO.new) do
      screen :bitmap
      func :wipe, fast: true do
        4.times { |i| fill_rect i, i, 20, 20, :red }
      end
      game_loop { call :wipe }
    end
    quick = Listing.of(rom).region("quick memory")

    wipe = quick.entries.find { |entry| entry.key == "routine wipe" }
    assert_equal rom.built.placement.emitted_sizes.fetch(:wipe), wipe.bytes
    assert_operator wipe.bytes, :>, 0
    assert_equal rom.built.placement.used_bytes, quick.entries.sum(&:bytes)
  end

  def test_the_comparison_does_not_call_the_cartridge_routines_used
    out = StringIO.new
    Listing::Comparison.new(Listing.of(build(routine_game(0))), Listing.of(build(routine_game(6400)))).render(out: out)

    assert_match(/^Routines run from the cartridge: .* of code before/, out.string)
    assert_match(/^Quick memory: .* used before/, out.string)
  end

  def test_the_listing_with_routines_survives_a_round_trip_through_json
    listing = Listing.of(build(routine_game(6400)))

    again = Listing.from_h(JSON.parse(listing.to_json))

    assert_equal listing.regions, again.regions
  end

  private def routine_game(filler_words)
    VBlank.game("MEMORY ROUTINES", consoles: %i[gba]) do
      screen :bitmap
      counted = 0
      filler = Array.new(capacity: filler_words, width: :word) if filler_words.positive?
      func :wipe do
        40.times { |i| fill_rect i, i, 20, 20, :red }
      end
      game_loop do
        counted += 1
        call :wipe
        filler.push(counted) if filler_words.positive? && counted < 5
      end
    end
  end

  private def roomy_game
    VBlank.game("MEMORY ROOMY", consoles: %i[gba]) do
      screen :bitmap
      counted = 0
      cold = Array.new(capacity: 100, width: :half, fast: false)
      game_loop do
        counted += 1
        cold.push(counted) if counted < 90
      end
    end
  end

  private def build(game) = game.build_rom(console: :gba, out: StringIO.new, err: StringIO.new, profile: false)

  private def plain_game
    VBlank.game("MEMORY PLAIN", consoles: %i[gba]) do
      screen :bitmap
      counted = 0
      mixed = 0
      game_loop do
        counted += 1
        mixed = (mixed + 3) & 255
      end
    end
  end

  private def game_with_array(capacity)
    VBlank.game("MEMORY ARRAY", consoles: %i[gba]) do
      screen :bitmap
      counted = 0
      mixed = 0
      items = Array.new(capacity: capacity, width: :half)
      game_loop do
        counted += 1
        mixed = (mixed + 3) & 255
        items.push(counted) if counted < 60
      end
    end
  end

  private def sprite_game
    VBlank.game("MEMORY SPRITE", consoles: %i[gba]) do
      screen :tiled
      image(:ship, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      hero = sprite :hero, image: :ship, at: [10, 20]
      game_loop { hero.x += 1 }
    end
  end
end
