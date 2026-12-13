# frozen_string_literal: true

require "test_helper"
require "digest"
require "tmpdir"
require "made_up_original_layouts"

# What setup pays for each `set_cell` it calls on a background from the data pack
# (RubyCompiler::Places#read_field). The cell's code is the library's, walked as the game's code,
# and it reads fields of the background's handle. A handle is no part of the game, so no search for
# a path to it through the game's objects can answer anything the game plays: such a search went
# over every object of the game once for each cell.
class TestLibraryFieldReadsCost < Minitest::Test
  # A game object that setup holds, which a search for a path goes through.
  class Part
    def initialize(at) = @at = at
  end

  runs_on_the_main_ractor! # counts calls of library methods on this thread, in a game made for the test

  CELLS = 4

  # The scans of the builder's own fields for parts, and the objects a search for a path goes
  # through, for 10 and 100 cells, with no part held and with 500 held: none. A search went over the
  # 500 parts for each of 10 cells (5,020 objects) and 100 cells (50,200).
  def test_a_cell_asks_nothing_of_the_game_s_objects
    assert_equal({ [0, 10] => [0, 0], [0, 100] => [0, 0], [500, 10] => [0, 0], [500, 100] => [0, 0] }, work_by_game)
  end

  # The same games with the shortcut off, which search for a path at each read: the counts the test
  # above is held to, so a counter that no longer sees the search (a method renamed) fails here and
  # not there.
  def test_the_search_the_shortcut_leaves_out_goes_over_every_part
    assert_equal({ [0, 10] => [10, 20], [0, 100] => [100, 200], [500, 10] => [10, 5020], [500, 100] => [100, 50_200] },
                 work_by_game(plain: "library_fields_unsearched"))
  end

  private

  # The check that also searches (VBLANK_CHECK_SHORTCUTS) is off: it makes the searches this counts.
  def work_by_game(plain: nil)
    checking = ENV.delete("VBLANK_CHECK_SHORTCUTS")
    was_plain = ENV.fetch("VBLANK_PLAIN", nil)
    ENV["VBLANK_PLAIN"] = plain if plain
    [[0, 10], [0, 100], [500, 10], [500, 100]].to_h { |parts, cells| [[parts, cells], work_for(parts, cells)] }
  ensure
    ENV["VBLANK_CHECK_SHORTCUTS"] = checking if checking
    plain && (was_plain ? ENV["VBLANK_PLAIN"] = was_plain : ENV.delete("VBLANK_PLAIN"))
  end

  # [scans of the builder's fields for parts, objects a search went through], for the build of a game.
  def work_for(parts, cells)
    Dir.mktmpdir("library-field-reads") do |folder|
      game = game_for(folder, parts, cells)
      scans = 0
      searches = 0
      trace = TracePoint.new(:call) do |point|
        scans += 1 if point.method_id == :builder_parts
        searches += 1 if point.method_id == :queue_parts_of && point.defined_class == VBlank::RubyCompiler::PathSearch
      end
      trace.enable(target_thread: Thread.current) { game.program }
      [scans, searches]
    end
  end

  def game_for(folder, parts, cells)
    from = original(folder)
    told = ADVANCE_CELL.(0)..ADVANCE_CELL.(7)
    VBlank.game("LIBREADS", consoles: %i[gba], plain_ruby: :compiled) do
      screen :tiled
      pack = data_pack from: from, version: "1" do |slots|
        slots.tiles :video, at: 0x100, count: 8, colors: 16
        slots.numbers :map, at: 0x20, count: 8, width: :half, signed: false
        slots.colors :palette, at: 0x40, count: 32
      end
      world = background :world, tiles: pack[:video], map: pack[:map], colors: pack[:palette], across: 4, set_cells: told
      @parts = Array.new(parts) { |at| Part.new(at) }
      cells.times { |at| world.set_cell(at % CELLS, (at / CELLS) % 2, at % 8) }
      game_loop { wait_vblank }
    end
  end

  ADVANCE_CELL = ->(tile) { tile }

  # A made-up Advance original: eight tiles of one picture, and a map of eight cells.
  def original(folder)
    tile = (0...64).map { |at| (at % 4) + 1 }.each_slice(2).map { |left, right| left | (right << 4) }.pack("C*")
    copy = "\0".b * (0x100 + (8 * tile.bytesize))
    copy[0x40, 64] = MadeUpOriginalLayouts::PALETTE.flatten.first(32).pack("v*")
    copy[0x20, 16] = Array.new(8, 0).pack("v*")
    copy[0x100, 8 * tile.bytesize] = tile * 8
    path = File.join(folder, "made_up.bin")
    File.binwrite(path, copy)
    VBlank::Original::Game.new(title: "Made Up", setting: "MADE_UP_ROM", env: { "MADE_UP_ROM" => path }, platform: :gba,
                               settings_file: File.join(folder, "made_up.yml"),
                               releases: { "Test" => { "sha1" => Digest::SHA1.hexdigest(copy), "size" => copy.bytesize } })
  end
end
