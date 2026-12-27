# frozen_string_literal: true

require_relative "palette"

# A picture that Ruby paints while the game is built. The console gets only the finished pixels.
class Picture
  TILE = 8

  attr_reader :width, :height, :rows

  def initialize(width, height)
    @width = width
    @height = height
    @rows = Array.new(height) { Array.new(width, :transparent) }
  end

  def [](x, y)
    return :transparent unless inside?(x, y)

    @rows[y][x]
  end

  def []=(x, y, color)
    @rows[y][x] = color if inside?(x, y)
  end

  # Paint each pixel that the block gives a colour for. The block gets the middle of the pixel.
  def paint
    @height.times do |y|
      @width.times do |x|
        color = yield(x + 0.5, y + 0.5)
        @rows[y][x] = color if color
      end
    end
    self
  end

  # A round piece lying flat, seen at an angle: an oval top on a side of `thick` rows.
  def disc(middle:, top:, radius:, thick:, paint:, rim: paint.rim)
    deep = radius / 2.0
    center = top + deep
    away = ->(x, y) { Math.sqrt((((x - middle) / radius)**2) + (((y - center) / deep)**2)) }
    on_disc = ->(x, y) { (0..thick).any? { |down| away.call(x, y - down) <= 1 } }

    paint do |x, y|
      next unless on_disc.call(x, y)

      edge = [[1, 0], [-1, 0], [0, 1], [0, -1]].any? { |across, down| !on_disc.call(x + across, y + down) }
      next paint.outline if edge

      far = away.call(x, y)
      if far > 1
        next x.to_i % 3 == 0 ? paint.side_dark : paint.side
      end

      case far
      when 0.78.. then rim
      when 0.48..0.64 then paint.groove
      else paint.top
      end
    end
  end

  # Rows of # drawn `size` times as big.
  def stamp(rows, x, y, size, color)
    rows.each_with_index do |row, down|
      row.each_char.with_index do |mark, across|
        next unless mark == "#"

        size.times { |i| size.times { |j| self[x + (across * size) + i, y + (down * size) + j] = color } }
      end
    end
  end

  # Cut the picture into squares of 8x8, and keep each different one once.
  def tiles
    squares = @rows.each_slice(TILE).flat_map do |band|
      (0...(@width / TILE)).map { |across| band.map { |row| row[across * TILE, TILE] } }
    end
    different = squares.uniq
    numbers = different.each_with_index.to_h
    [different, squares.map { |square| numbers.fetch(square) }.each_slice(@width / TILE).to_a]
  end

  # Put the picture up behind everything on a screen of the game.
  def put_up(game, name)
    different, map = tiles
    keys = different.each_with_index.to_h { |square, i| [i, game.image(:"#{name}_#{i}", data: square)] }
    game.tiles :"#{name}_tiles", keys
    game.background name, tiles: :"#{name}_tiles", map: map
  end

  private

  def inside?(x, y) = x.between?(0, @width - 1) && y.between?(0, @height - 1)
end
