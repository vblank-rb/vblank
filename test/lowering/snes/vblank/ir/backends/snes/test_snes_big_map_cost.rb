# frozen_string_literal: true

require "test_helper"
require "stringio"

# A map bigger than the two screens of cells a layer holds, on the Super Nintendo
# (Runtime::BigMaps), costs what scrolling one costs the console's own games: the map stays in the
# cartridge, the tilemap is a ring round the view, and as the view crosses a cell the one column or
# row coming into view is written into it in the blank, the column with the video memory address
# moving on 32 words after each cell (fullsnes, "SNES PPU Video Memory", VMAIN, and "SNES PPU BG
# Map"). A column is 29 words and a row 33, 64 and 66 bytes at most. A view standing still writes
# nothing.
class TestSNESBigMapCost < Minitest::Test
  FRAMES = 60

  # The words of video memory the two layers' tilemaps are in, as bytes.
  MAPS = (0x4000 * 2)...(0x6000 * 2)

  # A map 300 cells across and 200 down of cells scattered between two colors, its view moving
  # +across+ and +down+ pixels a pass from a little inside it, or jumping to and from its far corner
  # every +jump+ passes.
  private def big_map_game(across: 0, down: 0, jump: nil)
    VBlank.game("BIG MAP COST", consoles: %i[snes]) do
      screen :tiled
      image(:green_tile, "#" => :green) { (["#" * 8] * 8).join("\n") }
      image(:red_tile, "#" => :red) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "#" => :green_tile, "r" => :red_tile
      random = Random.new(3)
      ground = background :ground, tiles: :ground,
                                   map: Array.new(200) { Array.new(300) { random.rand(2).zero? ? "#" : "r" }.join }
      x = 8
      y = 8
      passes = 0
      game_loop do
        passes += 1
        x += across
        y += down
        if jump && passes % jump == 0
          x = x < 1000 ? 1800 : 8
          y = y < 700 ? 1200 : 8
        end
        ground.scroll_to x, y
      end
    end
  end

  private def built(game) = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)

  private def profile(game) = built(game).profile(out: StringIO.new, frames: FRAMES)

  # The part of a frame the runtime's routines for big maps take, in the pass and in the blank.
  private def big_map_share(result) = result.runtime.select { |spent| spent.routine.to_s.start_with?("rt_stream") }.sum(&:share)

  # The most words of the tilemaps that changed from one frame to the next, over FRAMES frames
  # of a game settled into its walk.
  private def most_words_written_a_frame(game)
    rom = built(game)
    VBlank::Diagnostics::Emulator.load_snes!
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.sfc") do |core|
      30.times { core.run_frame }
      before = core.vram.byteslice(MAPS.begin, MAPS.size).unpack("v*")
      Array.new(FRAMES) do
        core.run_frame
        now = core.vram.byteslice(MAPS.begin, MAPS.size).unpack("v*")
        changed = now.zip(before).count { |a, b| a != b }
        before = now
        changed
      end.max
    end
  end

  # A view standing still works out the cell it is in and finds it the same: under one per cent of a
  # frame, the blank's look at what is planned in it.
  MOST_SHARE_STILL = 0.008

  # A column a pass: the cell worked out, the column copied from the cartridge to its strip by the
  # copying engine, and the strip sent in the blank.
  MOST_SHARE_A_COLUMN = 0.03

  # A column and a row a pass, the row copied from the cartridge in the blank in as many as three
  # pieces.
  MOST_SHARE_A_COLUMN_AND_A_ROW = 0.05

  def test_a_still_view_writes_nothing_and_costs_under_a_hundredth_of_a_frame
    game = big_map_game

    assert_equal 0, most_words_written_a_frame(game)
    assert_operator big_map_share(profile(game)), :<, MOST_SHARE_STILL
  end

  def test_a_column_a_pass_writes_one_column
    game = big_map_game(across: 8)
    words = most_words_written_a_frame(game)

    assert_operator words, :>, 0
    assert_operator words, :<=, 29, "a column is 29 cells of the tilemap"
    assert_operator big_map_share(profile(game)), :<, MOST_SHARE_A_COLUMN
  end

  def test_a_column_and_a_row_a_pass_write_one_of_each
    game = big_map_game(across: 8, down: 8)
    words = most_words_written_a_frame(game)

    assert_operator words, :>, 29, "a row is written too"
    assert_operator words, :<=, 29 + 33, "a column is 29 cells and a row 33"
    assert_operator big_map_share(profile(game)), :<, MOST_SHARE_A_COLUMN_AND_A_ROW
  end

  # A jump builds the view whole in work memory during the pass and sends it to the layer's other
  # map in the blank, and only then shows it: the rows the screen shows of it fit one blank with
  # the sprite table and the scroll, so no pass of the game takes more than a frame. The console's
  # own way of putting up a new screen sends the whole 4K map in a blank it has turned the screen
  # off for (fullsnes, "SNES PPU Video Memory", INIDISP's forced blank), which shows black.
  def test_a_jump_is_drawn_in_a_frame
    assert_equal 1, profile(big_map_game(jump: 20)).slowest_frames
  end

  # A view that moves further than the strips bring in is drawn whole every pass, and keeps up.
  def test_a_view_drawn_whole_every_pass_takes_a_frame_a_pass
    assert_equal 1, profile(big_map_game(jump: 1)).slowest_frames, "jumping about"
    assert_equal 1, profile(big_map_game(across: 64, down: 64)).slowest_frames, "64 pixels both ways"
  end
end
