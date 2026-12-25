# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # Where squares of 2×2 cells go over a picture's drawn cells, for a sprite table that draws
      # such a square as one entry (SpritePieces.big_squares). No two lie over each other.
      #
      # ### What is chosen
      #
      # No row of cells takes more cells across than the grid of two from the picture's corner
      # gives that row, a square's blank cells counted: a console draws only so many on one row of
      # the screen, so a picture that was whole there on the grid stays whole, and no picture
      # covers more cells than on the grid. Within that, the fewest entries: each square takes the
      # place of its drawn cells. Then the fewest blank cells inside squares, which cost a tile
      # each; then the most squares on the grid, whose tiles other pictures share; then the first
      # found, in an order every machine walks alike.
      #
      # ### How it is found
      #
      # A search of every layout, a row of cells at a time. All that one row hands the next is which
      # columns a square started in it still covers, so each row keeps the best layout for each such
      # set of columns and no other. The number of sets doubles with about every column and a half,
      # so a wide picture is searched in strips of MOST_COLUMNS, each on its own. The grid's own
      # layout is one of those searched, so there is always one.
      module SquareCover
        # Must be even: a strip then never cuts a square of the grid in two.
        MOST_COLUMNS = 8

        # How many bits are set in each set of columns.
        COLUMNS_IN = Array.new(1 << MOST_COLUMNS) { |set| set.digits(2).sum }.freeze

        # The squares that start in one row of cells: their left columns, the set of columns they
        # cover, the entries they take off, the blank cells inside them, and how many are off the
        # grid of two.
        Starts = Data.define(:columns, :covered, :saved, :blank, :off_grid)
        NONE_STARTED = Starts.new(columns: [].freeze, covered: 0, saved: 0, blank: 0, off_grid: 0)

        # The best layout so far that leaves one set of columns covered in the next row: its cost,
        # smaller being better, and its squares as [column, row].
        Layout = Data.define(:cost, :squares)

        # [column, row] of each square for +drawn+, one set of drawn columns for each row of cells,
        # in a picture +columns+ cells wide. A square must have +least+ of its four cells drawn.
        # +grid+ is the squares of the grid ([column, row] each), whose rows no layout is wider than.
        def self.squares(drawn, columns, least:, grid:)
          on_grid = Array.new(drawn.length, 0) # the columns the grid's squares cover in each row
          grid.each { |column, row| [row, row + 1].each { |at| on_grid[at] |= 3 << column } }
          (0...columns).step(MOST_COLUMNS).flat_map do |left|
            width = [columns - left, MOST_COLUMNS].min
            mask = (1 << width) - 1
            strip = drawn.map { |cells| (cells >> left) & mask }
            most_blank = strip.zip(on_grid).map { |cells, covered| COLUMNS_IN[(covered >> left) & mask & ~cells] }
            strip_squares(strip, width, least, most_blank).map { |column, row| [column + left, row] }
          end
        end

        def self.strip_squares(drawn, width, least, most_blank)
          return grid_squares(drawn, width) if whole?(drawn, width)

          starts = drawn.each_index.map { |row| starts_in(drawn, row, width, least) }
          return [] if starts.all? { |found| found.length == 1 }

          search(drawn, starts, most_blank).squares
        end

        # A picture drawn all over, an even number of cells each way, has one best layout: the grid.
        # Said here, since the big pictures are mostly these.
        def self.whole?(drawn, width)
          width.even? && drawn.length.even? && drawn.all? { |row| row == (1 << width) - 1 }
        end

        def self.grid_squares(drawn, width)
          (0...drawn.length).step(2).flat_map { |row| (0...width).step(2).map { |column| [column, row] } }
        end

        # Every set of squares that can start in row +row+, none first. The last row starts none.
        def self.starts_in(drawn, row, width, least)
          sets = [NONE_STARTED]
          return sets if row == drawn.length - 1

          (0...(width - 1)).each do |column|
            cells = COLUMNS_IN[(drawn[row] >> column) & 3] + COLUMNS_IN[(drawn[row + 1] >> column) & 3]
            next if cells < least

            square = 3 << column
            sets += sets.reject { |set| set.covered.anybits?(square) }.map do |set|
              Starts.new(columns: [*set.columns, column], covered: set.covered | square, saved: set.saved + cells - 1,
                         blank: set.blank + 4 - cells, off_grid: set.off_grid + (column.odd? || row.odd? ? 1 : 0))
            end
          end
          sets
        end

        # The layout of least cost with no more blank cells in any row than +most_blank+ says, so no
        # row of it is wider than the grid's. A cost is [entries taken off, negated; blank cells;
        # squares off the grid], smaller being better.
        def self.search(drawn, starts, most_blank)
          layouts = { 0 => Layout.new(cost: [0, 0, 0], squares: []) } # covered by the row above => the best
          drawn.each_with_index do |cells, row|
            below = {}
            layouts.each do |above, layout|
              starts[row].each do |chosen|
                next if above.anybits?(chosen.covered)
                next if COLUMNS_IN[(above | chosen.covered) & ~cells] > most_blank[row]

                cost = [layout.cost[0] - chosen.saved, layout.cost[1] + chosen.blank, layout.cost[2] + chosen.off_grid]
                best = below[chosen.covered]
                next if best && (best.cost <=> cost) <= 0

                below[chosen.covered] = Layout.new(cost: cost, squares: layout.squares + chosen.columns.map { |column| [column, row] })
              end
            end
            layouts = below
          end
          layouts.fetch(0)
        end
        private_class_method :strip_squares, :whole?, :grid_squares, :starts_in, :search
      end
    end
  end
end
