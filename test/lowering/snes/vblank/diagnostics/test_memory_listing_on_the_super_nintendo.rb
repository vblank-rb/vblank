# frozen_string_literal: true

require "test_helper"
require "stringio"
require "json"
require "open3"
require "rbconfig"

%w[hero pacman tower].each { |name| ShareableConstants.require_file(VBlank.root.join("examples/#{name}").to_s) }

# What a built Super Nintendo game keeps in each of its memories, from what the build handed out
# there (Diagnostics::MemoryListing): each number and list by the game's name with the bytes it was
# kept in, and totals that add up to the build's own figures.
class TestMemoryListingOnTheSuperNintendo < Minitest::Test
  Listing = VBlank::Diagnostics::MemoryListing
  MEMORIES = ["processor's quick memory", "quick memory", "roomy memory"].freeze

  RUBY = RbConfig.ruby.freeze
  ROOT = VBlank.root.to_s.freeze

  # Builds every example that names the Super Nintendo and prints each memory's figures. It runs in
  # a Ruby of its own, since an example declares its games as it is loaded, once in a process.
  EVERY_EXAMPLE = <<~'RUBY'
    require "vblank"
    require "json"
    require "stringio"
    listed = Dir[File.join(ARGV.fetch(0), "examples/*.rb")].sort.flat_map do |path|
      next [] unless File.read(path).match?(/VBlank\.game\b/)

      VBlank.forget_registered_games!
      load path
      VBlank.registered_games.select { |game| game.consoles.include?(:snes) }.map do |game|
        rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
        regions = VBlank::Diagnostics::MemoryListing.of(rom).regions.map do |region|
          [region.name, region.total, region.used, region.free, region.entries.sum(&:bytes)]
        end
        { "example" => File.basename(path), "regions" => regions }
      end
    end
    puts JSON.generate(listed)
  RUBY

  def test_every_example_is_listed_with_totals_that_add_up
    out, err, status = Open3.capture3(RUBY, "-I", File.join(ROOT, "lib"), "-e", EVERY_EXAMPLE, ROOT)
    assert status.success?, err
    listed = JSON.parse(out.lines.last)

    named = Dir[File.join(ROOT, "examples/*.rb")].select { |path| File.read(path).match?(/consoles: %i\[[^\]]*\bsnes\b/) }
    assert_equal named.map { |path| File.basename(path) }.sort, listed.map { |each| each["example"] }.uniq.sort
    listed.each do |each|
      each["regions"].each do |name, total, used, free, entries|
        where = "#{each['example']}, #{name}"
        assert_equal used, entries, where
        assert_equal total, used + free, where
        assert_operator free, :>=, 0, where
      end
    end
  end

  def test_every_memory_is_listed_with_totals_that_add_up
    listing = Listing.of(build(small_game(40)))

    assert_equal "snes", listing.console
    assert_equal MEMORIES, listing.regions.map(&:name)
    assert_totals_add_up(listing)
  end

  def test_each_number_is_named_with_its_bytes
    entry = entries_of(Listing.of(build(small_game(0)))).find { |each| each.key == "counted" }

    assert_equal [:variable, "counted"], [entry.kind, entry.name]
    assert_match(/byte/, entry.reason)
  end

  # A sprite game, one that saves, and one of places: between them, the kinds of name a build
  # makes up for itself.
  def test_no_name_the_build_made_up_reaches_the_author
    [Pacman, Hero::GAME, Tower::GAME].each do |game|
      listing = Listing.of(game.build_rom(console: :snes, out: nil, err: nil))

      assert_totals_add_up(listing)
      assert_empty entries_of(listing).map(&:name).grep(/__|\brt\b/), game.to_s
      assert_equal entries_of(listing).size, entries_of(listing).map(&:key).uniq.size, "two entries with one key"
    end
  end

  def test_the_comparison_lists_exactly_the_array_added
    before = Listing.of(build(small_game(0)))
    after = Listing.of(build(small_game(40)))

    changes = Listing::Comparison.new(before, after).changes

    assert_equal ["list items"], changes.select { |change| change.change == :added }.map(&:key)
    assert_equal [:added], changes.map(&:change).uniq
  end

  def test_a_list_the_super_fx_chip_reaches_is_listed_in_the_chips_memory
    listing = Listing.of(build(chip_game, variant: :superfx))
    chip = listing.region("chip's memory")

    assert_totals_add_up(listing)
    assert_equal :list, chip.entries.find { |entry| entry.key == "list items" }.kind
    copy = chip.entries.find { |entry| entry.key == "chip copy added" }
    assert_equal "the chip's copy of added", copy&.name
  end

  def test_a_game_refused_for_want_of_memory_is_listed_with_how_far_over_it_is
    read = nil
    error = assert_raises(VBlank::BuildError) do
      full_game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false,
                          on_read: ->(evaluated) { read = evaluated.program })
    end

    listing = Listing.refused_by(error, read)

    assert_equal "snes", listing.console
    assert_operator listing.regions.sum(&:overflow), :>, 0
    assert_includes entries_of(listing).map(&:kind), :list, "the list that fit"
  end

  private def entries_of(listing) = listing.regions.flat_map(&:entries)

  private def assert_totals_add_up(listing)
    listing.regions.each do |region|
      assert_equal region.total, region.used + region.free, region.name
      assert_equal region.used, region.entries.sum(&:bytes), region.name
    end
  end

  private def build(game, variant: nil) = game.build_rom(console: :snes, variant: variant, out: StringIO.new, err: StringIO.new, profile: false)

  private def small_game(items_capacity)
    VBlank.game("MEMORY SNES", consoles: %i[gba snes]) do
      screen :bitmap
      counted = 0
      items = Array.new(capacity: items_capacity, width: :half) if items_capacity.positive?
      game_loop do
        counted += 1
        items.push(counted & 15) if items_capacity.positive? && counted < 30
      end
    end
  end

  private def chip_game
    VBlank.game("MEMORY CHIP", consoles: %i[snes], variants: { snes: :superfx }) do
      screen :bitmap
      items = Array.new(capacity: 16, width: :half)
      added = 0
      func(:fill_items, on_chip: true) do
        added += 1
        items.push(added) if items.size < 8
      end
      game_loop { call :fill_items }
    end
  end

  private def full_game
    VBlank.game("MEMORY FULL", consoles: %i[snes]) do
      screen :bitmap
      first = Array.new(capacity: 16_000, width: :word)
      second = Array.new(capacity: 16_000, width: :word)
      game_loop do
        first.push(1) if first.size < 4
        second.push(1) if second.size < 4
      end
    end
  end
end
