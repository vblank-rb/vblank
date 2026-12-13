# frozen_string_literal: true

require "test_helper"
require "digest"
require "tmpdir"
require "made_up_original"

# A packed format of VBlank's own (`copy.unpack_rle`) is game code the compiler walks. A builder
# that is not on the compiler would run it once as Ruby, and write wrong bytes with no word said, so
# it is refused in words that say how to build it.
class TestWalkedFormatOnABareBuilder < Minitest::Test
  include MadeUpOriginal

  def test_a_packed_format_on_a_builder_not_on_the_compiler_is_refused
    Dir.mktmpdir do |folder|
      refused = assert_raises(ArgumentError) do
        Builder.new.data_pack(from: original(folder), version: "1") do |slots|
          slots.numbers :heights, count: HEIGHTS.length, width: :byte, signed: false
          slots.fill_from_copy { |copy, into| copy.unpack_rle at: RLE_AT, into: into[:heights] }
        end
      end

      assert_match "unpack_rle", refused.message
      assert_match "VBlank.game", refused.message
      assert_match "unpacking_builder", refused.message
    end
  end

  def test_a_plain_routine_on_a_builder_not_on_the_compiler_still_builds
    Dir.mktmpdir do |folder|
      builder = Builder.new
      builder.data_pack(from: original(folder), version: "1") do |slots|
        slots.numbers :heights, count: 2, width: :byte, signed: false
        slots.fill_from_copy { |copy, into| copy.copy_bytes at: SPEEDS_AT, count: 2, into: into[:heights] }
      end

      assert_equal SPEEDS.first(2).pack("C*"), VBlank::Original::Pack.from_bytes(builder.made_data_pack_file).bytes_of(:heights)
    end
  end
end
