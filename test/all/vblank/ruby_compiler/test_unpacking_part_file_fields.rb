# frozen_string_literal: true

require "test_helper"
require "ruby_answers"
require "folder_original"

module PartFileFields
  # A part that keeps the files of a folder copy in fields, and counts what it copies in another.
  class Reading
    def initialize(builder, copy, pack, release)
      @b = builder
      @pack = pack
      @index = copy.file("INDEX.#{release}")
      @data = copy.file("DATA.#{release}")
      @pieces = 0
    end

    def fill
      copy_piece(:palette, 0)
      copy_piece(:walls, 1)
      copy_piece(:heights, 2)
    end

    private

    def copy_piece(slot, piece)
      @data.copy_bytes at: @index.word(6 + (4 * piece)), count: @pack[slot].byte_size, into: @pack[slot]
      @pieces += 1
    end
  end

  # A part that opens its files in `fill` and not in `initialize`, then reads them from methods
  # that `fill` calls.
  class OpeningInFill
    def initialize(builder, copy, pack, release)
      @b = builder
      @copy = copy
      @pack = pack
      @release = release
    end

    def fill
      @index = @copy.file("INDEX.#{@release}")
      @data = @copy.file("DATA.#{@release}")
      @first = @index.word(6)
      copy_piece(:palette, 0)
      copy_piece(:walls, 1)
      copy_piece(:heights, 2)
    end

    private

    def copy_piece(slot, piece)
      at = @index.word(6 + (4 * piece))
      @data.copy_bytes at: at, count: @pack[slot].byte_size, into: @pack[slot]
    end
  end
end

# A part holding `copy.file(...)` handles in fields, in a copy that is a folder of files: its pack
# is the one the folder's files give.
class TestUnpackingPartFileFields < Minitest::Test
  include RubyAnswers
  include FolderOriginal

  def test_files_kept_in_fields_build_a_pack_of_the_files_bytes
    from = folder_original
    packs = %i[compiled].to_h do |front_end|
      game = proc do
        data_pack(from: from, version: "1") do |slots|
          slots.colors :palette, count: 16, layout: :gba
          slots.tiles :walls, count: 2, layout: :gba, colors: 16
          slots.numbers :heights, count: FolderOriginal::HEIGHTS.length, width: :byte, signed: false
          slots.fill_from_copy do |copy, given, release|
            PartFileFields::Reading.new(self, copy, given, release).fill
          end
        end
        game_loop { wait_vblank }
      end
      [front_end, VBlank::Cartridge::EvaluatedGame.new(game_block_for(front_end, game)).made_data_pack_file]
    end

    pack = VBlank::Original::Pack.from_bytes(packs.fetch(:compiled))

    assert_equal FolderOriginal::HEIGHTS.pack("C*"), pack.bytes_of(:heights)
  end

  def test_files_opened_in_fill_build_a_pack_of_the_files_bytes
    from = folder_original
    game = proc do
      data_pack(from: from, version: "1") do |slots|
        slots.colors :palette, count: 16, layout: :gba
        slots.tiles :walls, count: 2, layout: :gba, colors: 16
        slots.numbers :heights, count: FolderOriginal::HEIGHTS.length, width: :byte, signed: false
        slots.fill_from_copy do |copy, given, release|
          PartFileFields::OpeningInFill.new(self, copy, given, release).fill
        end
      end
      game_loop { wait_vblank }
    end
    made = VBlank::Cartridge::EvaluatedGame.new(game_block_for(:compiled, game)).made_data_pack_file

    pack = VBlank::Original::Pack.from_bytes(made)

    assert_equal FolderOriginal::HEIGHTS.pack("C*"), pack.bytes_of(:heights)
  end
end
