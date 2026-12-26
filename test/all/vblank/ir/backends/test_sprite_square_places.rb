# frozen_string_literal: true

require "test_helper"

# Where a picture's squares of 16×16 go (IR::Backends::SpritePieces.big_squares), for the console
# whose sprite table can draw four squares of 8×8 as one entry. No row of 8×8 squares of the
# picture takes more of them across, blank ones counted, than on the grid of 16 from its top left,
# since a console draws only so many on a row of the screen; within that, the fewest entries, then
# the fewest blank squares, then the most on the grid.
class TestSpriteSquarePlaces < Minitest::Test
  Pieces = VBlank::IR::Backends::SpritePieces

  # A man of 20×14 drawn low in a picture of 24×24, at its rows 10 to 23: one square over rows 8 to
  # 23 and two squares of 8×8, where a square at the picture's corner lies over ten blank rows.
  def test_a_square_goes_over_a_picture_drawn_low_in_its_box
    drawn = [0, 8, 16].product([8, 16])

    assert_equal [[0, 8]], Pieces.big_squares(drawn, 24, 24, least: 2)
  end

  def test_a_square_goes_on_any_cell
    drawn = [8, 16].product([8, 16])

    assert_equal [[8, 8]], Pieces.big_squares(drawn, 32, 32, least: 2)
  end

  # A picture drawn all over keeps its squares on the grid from its corner, whose tiles it shares.
  def test_a_full_picture_keeps_its_squares_at_its_corner
    drawn = (0..24).step(8).to_a.product((0..24).step(8).to_a)

    assert_equal [[0, 0], [16, 0], [0, 16], [16, 16]], Pieces.big_squares(drawn, 32, 32, least: 2)
  end

  def test_the_order_the_drawn_squares_are_given_in_changes_nothing
    drawn = [[0, 0], [8, 0], [16, 8], [24, 8], [8, 16], [16, 16], [0, 24]]

    assert_equal Pieces.big_squares(drawn, 32, 32, least: 2), Pieces.big_squares(drawn.reverse, 32, 32, least: 2)
  end

  # A picture wider than the columns searched at once is searched in strips of that width.
  def test_a_wide_picture_has_squares_across_all_of_it
    drawn = (0...160).step(8).to_a.product([8, 16])

    assert_equal((0...160).step(16).map { |across| [across, 8] }, Pieces.big_squares(drawn, 160, 24, least: 2))
  end

  # A pole of 8×16 in a picture of 16×24 lies across two squares of the grid, one 8×8 square in
  # each, so the grid draws it one across. A square over it would be two across.
  def test_a_square_never_makes_a_row_wider_than_the_grid_does
    assert_empty Pieces.big_squares([[0, 8], [0, 16]], 16, 24, least: 2)
    assert_empty Pieces.big_squares([[8, 8], [8, 16]], 24, 32, least: 2)
  end

  # Every picture of four squares of 8×8 by three, and of three by four, against every way there
  # is to lay squares over it.
  def test_no_way_of_laying_the_squares_within_the_grids_rows_is_better
    [[4, 3], [3, 4]].each do |columns, rows|
      cells = cells_of(columns * 8, rows * 8)
      (1 << cells.length).times do |set|
        drawn = cells.select.with_index { |_, at| set[at] == 1 }
        squares = Pieces.big_squares(drawn, columns * 8, rows * 8, least: 2)

        assert_equal best_by_trying_each(drawn, columns * 8, rows * 8), cost(drawn, squares),
                     "a picture #{columns} by #{rows} with #{drawn.inspect} drawn, as #{squares.inspect}"
      end
    end
  end

  # Pictures of many sizes, wide ones too, against the grid of 16: no row of 8×8 squares across is
  # wider, and no picture takes more entries.
  def test_many_pictures_have_no_row_wider_and_no_more_entries_than_on_the_grid
    random = Random.new(16)
    3000.times do
      width = 1 + random.rand(160)
      height = 1 + random.rand(64)
      density = random.rand
      drawn = cells_of(width, height).select { random.rand < density }
      squares = Pieces.big_squares(drawn, width, height, least: 2)
      grid = grid_of_sixteen(drawn, width, height)
      said = "a picture #{width} by #{height} with #{drawn.inspect} drawn, as #{squares.inspect}"

      assert_empty wider_rows(drawn, squares, grid), said
      assert_operator cost(drawn, squares).first, :<=, cost(drawn, grid).first, said
    end
  end

  # Lit rows 10 to 22 across three columns: the left sixteen pixels end on the last lit row and
  # the right eight start on the first, so only the lit rows carry all three strips.
  def test_the_two_sides_of_a_picture_are_cut_from_the_two_ends_of_its_lit_rows
    staggered = staggered_cut(24, 24) { |_, y| y.between?(10, 22) }

    assert_equal [[0, 7]], staggered.squares
    assert_equal [[0, 7], [0, 15], [8, 7], [8, 15], [16, 10], [16, 18]], staggered.cells.keys.sort
  end

  # Lit to near its top, a picture takes three rows of pieces, and its top piece starts above it.
  def test_a_tall_picture_may_start_a_side_above_itself
    staggered = staggered_cut(24, 24) { |_, y| y.between?(2, 22) }

    assert_equal [[0, -1]], staggered.squares
    assert_equal [-1, 7, 15], staggered.cells.keys.select { |across, _| across == 0 }.map(&:last).sort
    assert_equal [2, 10, 18], staggered.cells.keys.select { |across, _| across == 16 }.map(&:last).sort
  end

  # Where the cut would take more entries, or some row of the picture holds fewer strips than
  # another so a line could get worse, or nothing changes, the grid's cut stands.
  def test_the_grid_cut_stands_where_cutting_the_sides_apart_would_not_help
    assert_nil staggered_cut(16, 16) { |_, y| y.between?(3, 11) }, "16 wide would take four entries where one does"
    assert_nil staggered_cut(8, 24) { |_, y| y.between?(3, 11) }, "one column has no two sides"
    assert_nil staggered_cut(24, 24) { |_, y| y.between?(8, 23) }, "lit rows already on the grid"
    assert_nil staggered_cut(24, 24) { |x, y| !x.between?(8, 15) || !y.between?(8, 15) }, "a ring with a blank middle"
    assert_nil staggered_cut(24, 24) { |x, y| x < 8 || y >= 17 }, "an L"
    assert_nil staggered_cut(24, 24) { |x, y| x == 0 && y == 0 }, "one pixel in a corner"
  end

  # Copies of a picture at any heights never put more strips on a line than the busiest line of
  # the same copies cut on the grid.
  def test_no_line_of_a_crowd_of_copies_holds_more_strips_than_on_the_grid
    [[24, 24], [32, 24]].each do |width, height|
      (0...height).to_a.combination(2).to_a.push(*(0...height).map { |y| [y, y] }).each do |first, last|
        lit = ->(_, y) { y.between?(first, last) }
        staggered = staggered_cut(width, height, &lit) or next
        grid = grid_cut(width, height, &lit)
        apart = strips_a_line(staggered.cells, staggered.squares)
        flat = strips_a_line(grid, Pieces.big_squares(grid.keys, width, height, least: 2))
        (0..(height + 8)).each do |spacing|
          [[1, 1], [6, 4], [4, 6]].each do |above, below|
            assert_operator busiest(apart, spacing, above, below), :<=, busiest(flat, spacing, above, below),
                            "#{width} by #{height} lit on rows #{first} to #{last}, #{above} and #{below} copies #{spacing} apart"
          end
        end
      end
    end
  end

  private def grid_cut(width, height, &lit)
    Pieces.cut(width, height) { |x, y| lit.call(x, y) ? 1 : 0 }.to_h { |x, y, places| [[x, y], places] }
  end

  private def staggered_cut(width, height, &lit)
    Pieces.staggered_cut(grid_cut(width, height, &lit), width, height) { |x, y| lit.call(x, y) ? 1 : 0 }
  end

  # The 8×8 strips each line of the picture holds, by the line, as the console counts them: every
  # piece's whole width.
  private def strips_a_line(cells, squares)
    covered = squares.flat_map { |across, down| Pieces.big_square_quarters(across, down) }
    pieces = squares.map { |_, down| [down, 16, 2] } + (cells.keys - covered).map { |_, down| [down, 8, 1] }
    pieces.each_with_object(Hash.new(0)) { |(down, tall, wide), lines| (down...(down + tall)).each { |line| lines[line] += wide } }
  end

  private def busiest(lines, spacing, above, below)
    (-16..72).map { |line| (above * lines.fetch(line, 0)) + (below * lines.fetch(line - spacing, 0)) }.max
  end

  private def cells_of(width, height)
    0.step(width - 1, 8).to_a.product(0.step(height - 1, 8).to_a)
  end

  # The squares a grid of 16 from the picture's top left has: each inside the picture, with two or
  # more of its quarters drawn.
  private def grid_of_sixteen(drawn, width, height)
    0.step(width - 16, 16).to_a.product(0.step(height - 16, 16).to_a).select do |across, down|
      (Pieces.big_square_quarters(across, down) & drawn).length >= 2
    end
  end

  # How many squares of 8×8 across each row takes, blank ones counted, by the row's top.
  private def row_widths(drawn, squares)
    covered = squares.flat_map { |across, down| Pieces.big_square_quarters(across, down) }
    (covered + (drawn - covered)).map(&:last).tally
  end

  private def wider_rows(drawn, squares, grid)
    most = row_widths(drawn, grid)
    row_widths(drawn, squares).select { |row, width| width > most.fetch(row, 0) }.keys
  end

  # [entries, blank squares of 8×8 inside squares, squares off the grid of 16] for +drawn+ with
  # +squares+ laid over it.
  private def cost(drawn, squares)
    covered = squares.flat_map { |across, down| Pieces.big_square_quarters(across, down) }
    assert_equal covered.length, covered.uniq.length, "no two squares lie over each other"
    [squares.length + (drawn - covered).length, (covered - drawn).length,
     squares.count { |across, down| (across % 16).positive? || (down % 16).positive? }]
  end

  # The least #cost of every set of squares of +drawn+, none over another, each with two or
  # more of its quarters drawn, and no row wider than on the grid of 16.
  private def best_by_trying_each(drawn, width, height)
    places = cells_of(width - 8, height - 8)
    usable = places.select { |x, y| (Pieces.big_square_quarters(x, y) & drawn).length >= 2 }
    grid = grid_of_sixteen(drawn, width, height)
    (0..usable.length).flat_map { |count| usable.combination(count).to_a }.filter_map do |squares|
      covered = squares.flat_map { |across, down| Pieces.big_square_quarters(across, down) }
      cost(drawn, squares) if covered.length == covered.uniq.length && wider_rows(drawn, squares, grid).empty?
    end.min
  end
end
