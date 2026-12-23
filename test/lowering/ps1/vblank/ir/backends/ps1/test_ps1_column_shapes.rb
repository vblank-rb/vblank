# frozen_string_literal: true

require "test_helper"

# The shapes a stretched column is drawn as (PS1::ColumnShapes), filled by the chip's rules
# (PS1::PolygonFill) and held to the interpreter's rule for where a column stands: every pixel of it
# and no other, the same picture row right across it. And the checked run, which fills them on the
# interpreter's side, fails a column a row or a slice out.
class TestPS1ColumnShapes < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1
  Shapes = PS1::ColumnShapes
  SCREEN = [0, 0, 320, 240].freeze
  HEIGHTS = [1, 2, 3, 13, 64, 160, 239, 240, 241, 511, 512, 700, 1200, 5000, 100_000, 3_000_000, 2_147_483_647].freeze
  PICTURES = [1, 2, 4, 13, 64, 255, 256, 400].freeze
  # Screen rows that may show another picture row as a tall column of a picture a few rows high
  # grows by one: the most the chip's twelve-bit step moves a boundary by as it steps down by one.
  # A picture of more rows moves further at some heights.
  MOST_ROWS_CHANGED = 24

  # The picture row the chip shows at each [x, y] of one column's shapes.
  private def filled(picture, x:, top:, height:, width:, area: SCREEN)
    rows = {}
    Shapes.quads(picture_height: picture, slice: 0, x: x, top: top, height: height, width: width, area: area).each do |quad|
      band_rows = [Shapes.band_rows(picture), picture - quad.band].min
      corners = quad.corners
      drawing_area = [quad.left, area[1], quad.right - 1, area[3] - 1]
      [corners[0, 3], corners[1, 3]].each do |triangle|
        PS1::PolygonFill.new.fill(triangle, drawing_area) do |px, py, _u, v, _c|
          assert_operator v, :<=, band_rows, "a texel past the band's texture: #{quad}"
          refute rows.key?([px, py]), "[#{px}, #{py}] filled twice: #{quad}"
          rows[[px, py]] = Shapes.source_row(v, band: quad.band, rows: band_rows, picture_height: picture)
        end
      end
    end
    rows
  end

  # The same, as the interpreter has it (Reference#exec_draw_column_at).
  private def interpreted(picture, x:, top:, height:, width:, area: SCREEN)
    step = (picture << 16) / height
    shown = [area[1] - top, 0].max...[height, area[3] - top].min
    shown.each_with_object({}) do |row, rows|
      ([x, area[0]].max...[x + width, area[2]].min).each { |px| rows[[px, top + row]] = [(row * step) >> 16, picture - 1].min }
    end
  end

  def test_the_shapes_cover_the_column_and_nothing_else_with_one_picture_row_across
    random = Random.new(7)
    600.times do
      picture = PICTURES.sample(random: random)
      height = random.rand < 0.5 ? HEIGHTS.sample(random: random) : random.rand(1..1500)
      top = [0, random.rand(-300..260), -random.rand(0..height), 120 - (height / 2)].sample(random: random)
      place = { x: random.rand(-3..321), top: top, height: height, width: random.rand(1..5),
                area: random.rand < 0.8 ? SCREEN : [20, 30, 200, 180] }
      rows = filled(picture, **place)

      assert_equal interpreted(picture, **place).keys.sort, rows.keys.sort, "picture #{picture}, #{place}"
      across = rows.group_by { |(_x, y), _| y }.values.map { |pixels| pixels.map(&:last).uniq.size }
      assert_equal [1], across.uniq, "picture #{picture}, #{place}" unless rows.empty?
    end
  end

  # Over pictures of one band and of several, drawn small and tall.
  def test_no_screen_row_is_more_than_a_picture_row_from_the_interpreters
    random = Random.new(11)
    heights = (1..120).to_a + Array.new(120) { random.rand(121..1500) } + Array.new(20) { random.rand(1500..100_000) }
    [2, 4, 13, 64, 256, 300, 400, 512].product(heights).each do |picture, height|
      place = { x: 10, top: [0, 120 - (height / 2), -(height / 3)].sample(random: random), height: height, width: 1 }
      rows = filled(picture, **place)
      far = interpreted(picture, **place).filter_map { |at, row| [at.last, row, rows[at]] if (rows.fetch(at) - row).abs > 1 }

      assert_empty far.first(3), "picture #{picture}, #{place}: [screen row, interpreter's picture row, the shapes']"
    end
  end

  # Where one shape gives way to the picture rows on the screen, and those to a shape a row.
  def test_a_tall_column_grows_without_jumping_however_it_is_drawn
    [[4, 480..1100], [8, 480..2100]].each do |picture, heights|
      heights.each do |height|
        top = 120 - (height / 2)
        rows = filled(picture, x: 10, top: top, height: height, width: 1)
        grown = filled(picture, x: 10, top: top, height: height + 1, width: 1)
        changed = rows.count { |at, row| grown.fetch(at, row) != row }

        assert_operator changed, :<=, MOST_ROWS_CHANGED, "picture #{picture}, from #{height} rows to #{height + 1}"
      end
    end
  end

  # As tall as the picture or twice as tall, the interpreter's rows exactly.
  def test_a_column_its_pictures_height_or_twice_it_shows_the_interpreters_rows
    [1, 4, 13, 64, 120, 256].product([1, 2]).each do |picture, times|
      place = { x: 10, top: 0, height: picture * times, width: 3 }

      assert_equal interpreted(picture, **place), filled(picture, **place), "picture #{picture}, #{times} times"
    end
  end

  # Fifty-eight columns side by side, none over another, of every kind of height and top: the
  # runtime works its shapes out as the game runs, and the checked run holds the picture to the
  # shapes worked out here. Every third is inside a rectangle, and every other one is of a picture
  # of three bands and two pieces across.
  private def scattered_columns(seed)
    random = Random.new(seed)
    cases = Array.new(58) do |i|
      height = [random.rand(1..80), random.rand(200..520), random.rand(500..4000), random.rand(1..2_000_000)].sample(random: random)
      top = [random.rand(-20..230), -random.rand(0..height), 120 - (height / 2), 239 - random.rand(0..3)].sample(random: random)
      [i, (i * 5) + 20, top, height, random.rand(-3..140)]
    end
    VBlank.game("SCATTER", consoles: %i[ps1]) do
      screen :bitmap, tear_free: true
      image :short, width: 3, height: 16, data: Array.new(48) { |at| %i[red green blue white yellow cyan magenta][(at + (at / 3)) % 7] }
      image :long, width: 140, height: 300, data: Array.new(42_000) { |at| %i[red green blue white yellow][((at % 140) + (at / 140)) % 5] }
      height = var :height, 0
      top = var :top, 0
      game_loop do
        clear_screen :gray
        cases.each do |i, x, from, tall, slice|
          top = from
          height = tall
          picture = i.even? ? :short : :long
          if (i % 3).zero?
            inside(x, 30, 4, 150) { draw_column_at picture, slice: slice, x: x, top: top, height: height, width: 4 }
          else
            draw_column_at picture, slice: slice, x: x, top: top, height: height, width: 4
          end
        end
      end
    end.program(console: :ps1)
  end

  def test_the_runtime_draws_the_shapes_worked_out_here
    6.times { |seed| PS1::CheckedRun.new.run(scattered_columns(seed), frames: 4) }
  end

  # Columns past the 256th of a wide picture: a corner of a shape names a texture column in eight
  # bits, so each is drawn from the piece of the picture it is in.
  WIDE_GAME = VBlank.game("WIDE COLUMN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    image :wide, width: 260, height: 4, data: Array.new(1040) { |at| at % 260 < 256 ? :red : :green }
    game_loop do
      clear_screen :blue
      draw_column_at :wide, slice: 255, x: 10, top: 20, height: 8
      draw_column_at :wide, slice: 256, x: 12, top: 20, height: 8
      draw_column_at :wide, slice: 259, x: 14, top: 20, height: 8
    end
  end

  # The column 256 further left, which is the one eight bits alone would name.
  SliceWrapped = Module.new do
    def self.quads(**) = Shapes.quads(**).map { |quad| quad.with(slice: quad.slice % 256) }
  end

  def test_a_column_past_the_256th_of_a_picture_is_checked_as_itself
    PS1::CheckedRun.new.run(WIDE_GAME.program(console: :ps1), frames: 4)
  end

  def test_the_check_fails_the_column_256_to_its_left
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      PS1::CheckedRun.new.use_column_shapes(SliceWrapped).run(WIDE_GAME.program(console: :ps1), frames: 4)
    end
    assert_match(/picture differs/, error.message)
  end

  # A shape of the column moved a screen row down, or a picture row on.
  RowLow = Module.new do
    def self.quads(**) = Shapes.quads(**).map { |quad| quad.with(top: quad.top + 1, bottom: quad.bottom + 1) }
  end

  PictureRowOn = Module.new do
    def self.quads(**) = Shapes.quads(**).map { |quad| quad.with(top_v: quad.top_v + 1, bottom_v: quad.bottom_v + 1) }
  end

  SliceOver = Module.new do
    def self.quads(**) = Shapes.quads(**).map { |quad| quad.with(slice: quad.slice + 1) }
  end

  # Four columns of eight rows, every texel unlike those beside it.
  COLUMN_GAME = VBlank.game("WRONG COLUMN", consoles: %i[ps1]) do
    screen :bitmap, tear_free: true
    image :panes, width: 4, height: 8,
                  data: Array.new(32) { |at| %i[red green blue white yellow cyan magenta orange][((at % 4) + (at / 4)) % 8] }
    game_loop do
      clear_screen :gray
      draw_column_at :panes, slice: 1, x: 100, top: 50, height: 32, width: 2
    end
  end

  private def assert_the_check_fails_with(shapes)
    error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      PS1::CheckedRun.new.use_column_shapes(shapes).run(COLUMN_GAME.program(console: :ps1), frames: 4)
    end
    assert_match(/picture differs/, error.message)
  end

  def test_the_check_fails_a_column_one_screen_row_out = assert_the_check_fails_with(RowLow)

  def test_the_check_fails_a_column_one_picture_row_out = assert_the_check_fails_with(PictureRowOn)

  def test_the_check_fails_a_column_one_slice_out = assert_the_check_fails_with(SliceOver)
end
