# frozen_string_literal: true

require "test_helper"
require "stringio"

ShareableConstants.require_file(VBlank.root.join("examples/pacman").to_s)

# What a built Game Boy Color game keeps in its work memory, from what the build reserved there
# (Diagnostics::MemoryListing): each number by the game's name with the bytes it was kept in, and
# totals that add up to the memory.
class TestMemoryListingOnTheColor < Minitest::Test
  Listing = VBlank::Diagnostics::MemoryListing

  def test_the_totals_add_up_and_each_number_is_named_with_its_bytes
    rom = build(small_game(0))
    work = Listing.of(rom).region("work memory")

    assert_equal work.total, work.used + work.free
    assert_equal work.used, work.entries.sum(&:bytes)
    assert_equal rom.built.work_used, work.used, "the build's own figure"
    counted = work.entries.find { |entry| entry.key == "counted" }
    assert_equal [:variable, "counted"], [counted.kind, counted.name]
    assert_match(/byte/, counted.reason)
  end

  def test_the_processors_own_quick_memory_is_listed_with_totals_that_add_up
    quick = Listing.of(build(small_game(0))).region("processor's quick memory")

    assert_equal quick.total, quick.used + quick.free
    assert_equal quick.used, quick.entries.sum(&:bytes)
    assert_operator quick.used, :>, 0
  end

  def test_a_list_and_a_number_are_told_apart_by_what_was_reserved_not_by_its_label
    work = Listing.of(build(small_game(40))).region("work memory")

    assert_equal %i[list variable], work.entries.select { |entry| %w[list\ items counted].include?(entry.key) }.map(&:kind).sort
  end

  def test_no_name_the_build_made_up_reaches_the_author
    Listing.of(Pacman.build_rom(console: :gbc, out: nil, err: nil)).regions.each do |region|
      assert_empty region.entries.map(&:name).grep(/__|\brt\b/), region.name
    end
  end

  def test_the_comparison_lists_exactly_the_array_added
    before = Listing.of(build(small_game(0)))
    after = Listing.of(build(small_game(40)))

    changes = Listing::Comparison.new(before, after).changes

    assert_equal ["list items"], changes.select { |change| change.change == :added }.map(&:key)
    assert_equal [:added], changes.map(&:change).uniq
  end

  def test_a_sprites_numbers_count_as_the_games
    work = Listing.of(build(sprite_and_save_game)).region("work memory")
    x = work.entries.find { |entry| entry.name == "sprite :hero, its x" }

    assert_equal :variable, x&.kind
  end

  # A save keeps numbers of its own while it works, named after the build's own record of places.
  def test_a_saves_working_numbers_are_told_in_plain_words
    entries = Listing.of(build(sprite_and_save_game)).regions.flat_map(&:entries)

    assert_empty entries.map(&:name).grep(/__/)
    assert_includes entries.map(&:name), "a number the build keeps for a verb of the game"
  end

  private def sprite_and_save_game
    VBlank.game("MEMORY SAVES", consoles: %i[gbc]) do
      image(:ship, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      hero = sprite :hero, image: :ship, at: [10, 20]
      hearts = 3
      files = save_data(:file, copies: 3) { keep hearts }
      game_loop do
        hero.x += 1
        files[0].save if pressed(:a)
        files[0].load if pressed(:b)
      end
    end
  end

  private def build(game) = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)

  private def small_game(items_capacity)
    VBlank.game("MEMORY COLOR", consoles: %i[gba gbc]) do
      screen :bitmap
      counted = 0
      items = Array.new(capacity: items_capacity, width: :half) if items_capacity.positive?
      game_loop do
        counted += 1
        items.push(counted & 15) if items_capacity.positive? && counted < 30
      end
    end
  end
end
