# frozen_string_literal: true

require "test_helper"
require "stringio"

# What cells written `now: true` into a status bar cost a pass on the Color, and that they show as the
# interpreter shows them.
#
# A cell the game asks to see on the frame being drawn is written straight into video memory in a
# moment the display leaves it open: the blank at the end of each of its lines (Pan Docs, "STAT": mode 0,
# 87 to 204 dots of the 456 a line). Each cell is two writes, its tile and its colours, with the bank
# switched between.
#
# A cell written that way is not also noted for the blank after the pass, unless the pass has already
# noted cells or put up a grid. Noted as well, each cell cost a second write and a note. With cells
# noted, an older change of the same cell waiting there would put its tile back in the blank, and a
# grid put up while the display is on is copied in the blank over what was written, so a cell written
# after either still goes where the blank reaches it.
class TestGBCWindowCellsCost < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  ROWS = 2
  ACROSS = 20
  RUNS = 3
  RED = 0x001F
  BLUE = 0x7C00
  BAR_ROW = 140 # a row through the status bar of #menu_bar_game, on the Color's 144

  # The most of a frame three runs of two rows may keep the game awake. A cell that waits out a whole
  # line is a line of the display's 154 for each, so these 120 cells would be most of a frame; two or three
  # to a line is about a third of one. Half a frame is the bound that a cell a line would break and the
  # rest of a pass fits under, and a pass longer than a frame shows as fps below FULL_SPEED.
  MOST_AWAKE_SHARE = 0.5
  FULL_SPEED = 59.0

  # A bar of two rows over a field. Every pass gives each run's cells a tile named by the run and the
  # cell's place, written `now: true` or not.
  private def bar_game(runs, now: true)
    VBlank.game("BAR NOW #{runs}", consoles: %i[gbc]) do
      screen :tiled
      image(:field_art, "#" => :red, "." => :blue) { (["#.#.#.#."] * 8).join("\n") }
      tiles :field_tiles, "#" => :field_art
      names = %w[a b c d]
      looks = names.each_with_index.map do |name, n|
        image(:"look_#{name}", "#" => :white, "." => :black) { (n.even? ? ["#.#.#.#."] : ["##..##.."]).cycle.first(8).join("\n") }
        :"look_#{name}"
      end
      tiles :bar_tiles, names.zip(looks).to_h
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :bar, tiles: :bar_tiles, map: [names.first * 32] * ROWS, top: screen_height - 16
      game_loop do
        runs.times do |run|
          ROWS.times { |row| ACROSS.times { |col| bar.set_tile col, row, names[(run + row + col) & 3], now: now } }
        end
      end
    end
  end

  private def profile_of(game, frames: 30)
    rom = game.build_rom(console: :gbc, out: StringIO.new, err: StringIO.new, profile: false)
    rom.profile(out: StringIO.new, frames: frames)
  end

  def test_three_runs_of_two_rows_cost_little_of_a_frame_and_keep_full_speed
    profile = profile_of(bar_game(RUNS))

    assert_operator profile.fps, :>=, FULL_SPEED, "three runs of two rows ran at #{profile.fps.round(1)} frames a second"
    assert_operator 1 - profile.idle_share, :<=, MOST_AWAKE_SHARE,
                    "three runs of two rows kept the game awake #{((1 - profile.idle_share) * 100).round(1)}% of a frame"
  end

  # A cell written without `now` and again with it in one pass ends with the last tile, and the other way
  # round. The checked run holds back a cell shown now until its pass is over, so this holds the queue's
  # order; the tests on the real frame below hold the cell that goes straight in.
  private def ordered_game(first_now:, second_now:)
    VBlank.game("BAR ORDER #{first_now} #{second_now}", consoles: %i[gbc]) do
      screen :tiled
      image(:field_art, "#" => :red, "." => :blue) { (["#.#.#.#."] * 8).join("\n") }
      tiles :field_tiles, "#" => :field_art
      image(:look_a, "#" => :white, "." => :black) { (["#.#.#.#."] * 8).join("\n") }
      image(:look_b, "#" => :white, "." => :black) { (["##..##.."] * 8).join("\n") }
      tiles :bar_tiles, "a" => :look_a, "b" => :look_b
      background :field, tiles: :field_tiles, map: Array.new(32) { "#" * 32 }
      bar = status_bar :bar, tiles: :bar_tiles, map: ["a" * 32] * 2, top: screen_height - 16
      game_loop do
        bar.set_tile 2, 0, "a", now: first_now
        bar.set_tile 3, 0, "a", now: first_now
        bar.set_tile 2, 0, "b", now: second_now
      end
    end
  end

  def test_a_cell_written_now_after_one_written_to_the_blank_ends_with_the_later_tile
    [[false, true], [true, false], [true, true], [false, false]].each do |first, second|
      GBC::CheckedRun.new.run(ordered_game(first_now: first, second_now: second).program(console: :gbc), frames: 8)
    end
  end

  # A red bar of two maps, red and blue, in which a press of Down does what +on_press+ says, then reads
  # the bar's pixels on the frames after: the colour at cell 1 and at cell 5 of the bar's row.
  private def menu_bar_game(&on_press)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_tile, "#" => :red) { "########\n" * 8 }
      image(:blue_tile, "#" => :blue) { "########\n" * 8 }
      tiles :set, "r" => :red_tile, "b" => :blue_tile
      bar = status_bar :menu, tiles: :set, map: { plain: ["r" * 20], blue: ["b" * 20] }, top: screen_height - 8
      game_loop { instance_exec(bar, &on_press) if pressed(:down) }
    end
    b.finalize_program
    b.program
  end

  PRESS = 40
  FRAMES_AFTER = 8

  # The colours at cell 1 and at cell 5 of the bar on each of the frames from the press on.
  private def bar_colours_after_a_press(program)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "WINDOW")
    down = VBlank::Console::Hardware::KEY_DOWN
    v = VBlank::Diagnostics::Verifier.new(rom, frames: 0, keys: ->(played) { played + 1 == PRESS ? down : 0 })
    (PRESS + FRAMES_AFTER).times.map do
      v.step
      [v.pixel_gba(12, BAR_ROW), v.pixel_gba(44, BAR_ROW)]
    end.last(FRAMES_AFTER)
  end

  # A grid put up while the display is on is copied in the blank, over a cell already in video memory,
  # so a cell written now after it in the pass is noted too and ends as the game wrote it.
  def test_a_cell_written_now_after_a_map_is_put_up_in_the_pass_ends_as_written
    colours = bar_colours_after_a_press(menu_bar_game do |bar|
      bar.show_map :blue
      bar.set_tile 1, 0, "r", now: true
    end)

    assert_equal [RED, BLUE], colours.last, "cell 1 written red after the blue map went up, cell 5 on the blue map"
    assert_equal [RED, BLUE], colours.first(4).last, "the cell was red a few frames after the press too"
  end

  # With nothing noted and no grid being put up the cell goes only into video memory, and stays there
  # past the blanks after the pass.
  def test_a_cell_written_now_alone_stays_after_the_blanks
    colours = bar_colours_after_a_press(menu_bar_game { |bar| bar.set_tile 1, 0, "b", now: true })

    assert_equal [BLUE, RED], colours.last, "cell 1 blue, cell 5 as the bar was declared"
    assert_equal [BLUE, RED], colours.first, "cell 1 blue from the frames after the press"
  end
  # A pass of +runs+ runs of two rows of 20 cells, written when Down is pressed, each run giving every
  # cell a tile of its own, so the bar shows the last run only once the whole pass is written. Every
  # cell of the bar's first row is the red tile before the press and the last run's tile after it.
  private def runs_on_press_game(runs, now:)
    b = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    b.instance_eval do
      screen :tiled
      image(:red_tile, "#" => :red) { "########\n" * 8 }
      image(:blue_tile, "#" => :blue) { "########\n" * 8 }
      tiles :set, "r" => :red_tile, "b" => :blue_tile
      bar = status_bar :menu, tiles: :set, map: ["r" * 20] * 2, top: screen_height - 16
      game_loop do
        if pressed(:down)
          runs.times do |run|
            tile = run == runs - 1 ? "b" : "r"
            2.times { |row| 20.times { |col| bar.set_tile col, row, tile, now: now } }
          end
        end
      end
    end
    b.finalize_program
    b.program
  end

  # The frames from the press on, as the colour at the bar's last cell of its first row (cell 19, the
  # last one written of a run's row).
  private def last_cell_colours_after_a_press(program)
    rom = VBlank::Console.for(:gbc).builder.cartridge_for(program, title: "RUNS")
    down = VBlank::Console::Hardware::KEY_DOWN
    v = VBlank::Diagnostics::Verifier.new(rom, frames: 0, keys: ->(played) { played + 1 == PRESS ? down : 0 })
    (PRESS + FRAMES_AFTER).times.map do
      v.step
      v.pixel_gba(156, BAR_ROW - 8)
    end.last(FRAMES_AFTER + 1)
  end

  # Retail copies a run into the gaps between lines as the display draws, a few bytes a line, so a pass
  # of 120 cells is on the screen on the frame it is written (Pan Docs, "STAT": mode 0). A pass of cells
  # written now matches that: the last cell is blue on the first frame the first one is.
  def test_three_runs_of_two_rows_written_now_all_show_on_the_frame_they_are_written
    colours = last_cell_colours_after_a_press(runs_on_press_game(3, now: true))
    changed = colours.index(BLUE)

    refute_nil changed, "the last cell never turned blue: #{colours.inspect}"
    plain = last_cell_colours_after_a_press(runs_on_press_game(3, now: false)).index(BLUE)
    assert_operator changed, :<, plain, "written now it showed #{plain - changed} frames earlier than written plain"
  end
end
