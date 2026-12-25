# frozen_string_literal: true

require "test_helper"

# A stretched column as the PlayStation's graphics chip draws it (Backends::PS1::ColumnShapes): the
# column stands where the game put it, and which picture row each screen row shows is the chip's,
# which samples from half a step past a corner. The checked run holds the whole picture to that
# rule.
class TestDrawColumnAtOnThePlayStation < Minitest::Test
  ROWS = %i[red green blue white].freeze

  private def game(&block)
    VBlank.game("COLUMNS", consoles: [game_console]) do
      screen :bitmap, tear_free: true
      image :rows, width: 1, height: 4, data: ROWS
      game_loop do
        clear_screen :gray
        instance_exec(&block)
      end
    end.program(console: game_console)
  end

  private def colors_down(run, x, rows) = rows.map { |y| run.screen.pixel(x, y) }

  private def shown(*names) = names.map { |name| VBlank::Testing.shown(name) }

  # Four picture rows over sixteen screen rows: a picture row starts half a row before the
  # interpreter's does, two screen rows here, except where it starts exactly half a row in.
  def test_each_picture_row_starts_up_to_half_a_row_early
    run = game_player.run(game { draw_column_at :rows, slice: 0, x: 10, top: 0, height: 16 }, frames: 4)

    assert_equal shown(*[:red] * 3, *[:green] * 4, *[:blue] * 4, *[:white] * 5), colors_down(run, 10, 0...16)
    assert_equal shown(:gray), colors_down(run, 10, [16])
  end

  # So tall that its few picture rows on the screen are each a shape of one row of the texture,
  # which start half a row early as one shape would: the third of four rows over 4096 screen
  # rows starts 1537 rows down, and the interpreter starts it 2048 down.
  def test_a_column_too_tall_for_one_shape_starts_each_picture_row_half_a_row_early
    program = game { draw_column_at :rows, slice: 0, x: 10, top: -1436, height: 4096 }
    run = game_player.run(program, frames: 4)

    assert_equal shown(:green, :green, :blue, :blue), colors_down(run, 10, [0, 100, 101, 239])
  end

  def test_the_largest_height_there_is_ends_where_it_ends
    program = game do
      # `var`: this block runs inside the loop, where a plain number is worked out at build; this
      # test is about a height the game keeps.
      height = var :height, 2_147_483_647
      draw_column_at :rows, slice: 0, x: 10, top: 100 - height, height: height
    end
    run = game_player.run(program, frames: 4)

    assert_equal shown(:red, :red, :gray), colors_down(run, 10, [0, 99, 100])
  end

  # A picture of more rows than a shape's corner can name is kept in two bands, each a shape.
  def test_a_picture_of_more_than_255_rows_has_no_gap_between_its_bands
    program = VBlank.game("BANDS", consoles: [game_console]) do
      screen :bitmap, tear_free: true
      image :tall, width: 1, height: 300, data: Array.new(300) { |row| row < 128 ? :red : :green }
      game_loop do
        clear_screen :gray
        draw_column_at :tall, slice: 0, x: 10, top: 0, height: 210
        draw_column_at :tall, slice: 0, x: 12, top: -100, height: 700
      end
    end.program(console: game_console)
    run = game_player.run(program, frames: 4)

    refute_includes colors_down(run, 10, 0...210), VBlank::Testing.shown(:gray)
    refute_includes colors_down(run, 12, 0...240), VBlank::Testing.shown(:gray)
    assert_equal shown(:red, :green), colors_down(run, 10, [0, 209])
  end

  # Where a shape reaches past the screen, or past `inside`, the chip's drawing area holds it in;
  # the pictures and words kept beside the screen's pages are not drawn over, so they still blit
  # whole.
  def test_shapes_past_the_edges_leave_what_is_beside_the_screen_alone
    program = VBlank.game("EDGES", consoles: [game_console]) do
      screen :bitmap, tear_free: true
      image :rows, width: 1, height: 4, data: ROWS
      image :mark, width: 4, height: 4, data: [:yellow] * 16
      game_loop do
        clear_screen :gray
        draw_column_at :rows, slice: 0, x: -30, top: -300, height: 500, width: 700
        inside 20, 100, 40, 10 do
          draw_column_at :rows, slice: 0, x: 0, top: -7, height: 250, width: 320
        end
        blit :mark, 100, 100
      end
    end.program(console: game_console)
    run = game_player.run(program, frames: 4)

    assert_equal shown(:yellow), colors_down(run, 101, [101])
  end
end
