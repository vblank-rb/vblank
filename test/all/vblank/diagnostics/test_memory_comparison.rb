# frozen_string_literal: true

require "test_helper"
require "stringio"

# Two memory listings of one game compared (Diagnostics::MemoryListing::Comparison): what grew,
# shrank, is new, is gone, or moved from one memory to another, biggest change first, matched by
# the build's own name for each value.
class TestMemoryComparison < Minitest::Test
  Listing = VBlank::Diagnostics::MemoryListing

  def test_a_list_added_is_listed_as_new_with_its_bytes
    before = listing(quick: { "a" => 4 })
    after = listing(quick: { "a" => 4, "list items" => 132 })

    changes = Listing::Comparison.new(before, after).changes

    assert_equal [[:added, "list items", 132]], changes.map { |change| [change.change, change.key, change.delta] }
  end

  def test_changes_come_biggest_first_whether_they_grew_or_shrank
    before = listing(quick: { "a" => 4, "b" => 400, "c" => 40 })
    after = listing(quick: { "a" => 8, "b" => 100, "c" => 40, "d" => 20 })

    changes = Listing::Comparison.new(before, after).changes

    assert_equal [["b", :shrank, -300], ["d", :added, 20], ["a", :grew, 4]],
                 changes.map { |change| [change.key, change.change, change.delta] }
  end

  def test_a_value_found_in_another_memory_has_moved
    before = listing(quick: { "list board" => 600 })
    after = listing(roomy: { "list board" => 600 })

    change = Listing::Comparison.new(before, after).changes.fetch(0)

    assert_equal :moved, change.change
    assert_equal ["quick memory", "roomy memory"], [change.from_region, change.region]
  end

  def test_a_value_left_out_is_gone
    changes = Listing::Comparison.new(listing(quick: { "a" => 4, "b" => 4 }), listing(quick: { "a" => 4 })).changes

    assert_equal [[:removed, "b", -4]], changes.map { |change| [change.change, change.key, change.delta] }
  end

  def test_the_words_say_each_total_and_the_biggest_change_first
    out = StringIO.new
    Listing::Comparison.new(listing(quick: { "a" => 4 }), listing(quick: { "a" => 4, "list items" => 2600 })).render(out: out)

    assert_match(/Quick memory: 4 B used before, 2\.5 KB now \(\+2\.5 KB\)/, out.string)
    assert_match(/\+2\.5 KB\s+new: list items/, out.string)
  end

  def test_a_listing_saved_as_data_reads_back_the_same
    saved = listing(quick: { "a" => 4, "list items" => 132 }, roomy: { "list board" => 600 })

    again = Listing.from_h(JSON.parse(saved.to_json))

    assert_equal saved.to_h, again.to_h
  end

  def test_no_changes_say_so
    out = StringIO.new
    Listing::Comparison.new(listing(quick: { "a" => 4 }), listing(quick: { "a" => 4 })).render(out: out)

    assert_match(/Nothing changed/, out.string)
  end

  private def listing(quick: {}, roomy: {})
    regions = { "quick memory" => quick, "roomy memory" => roomy }.reject { |_name, entries| entries.empty? }.map do |name, entries|
      made = entries.map { |key, bytes| Listing::Entry.new(key: key, name: key, kind: :list, bytes: bytes, reason: "a list") }
      Listing::Region.new(name: name, total: 32_768, used: entries.values.sum, free: 1, entries: made)
    end
    Listing.new(console: "gba", regions: regions)
  end
end
