# frozen_string_literal: true

require_relative "picture"
require_relative "../layout"

# The pictures of the pieces and of the marks on the squares.
module PieceArt
  SIZE = 24
  THICK = 4
  # How far a king stands above a man: it is two pieces, one on the other.
  KING_LIFT = 4

  CROWN = ["#.#.#", "#####", "#####"].freeze

  # The poses of a piece, in the order of the numbers in Piece, less one. Your pieces that can
  # move have a golden rim, in the last two.
  POSES = %i[your_man your_king their_man their_king your_man_ready your_king_ready].freeze
  READY = 4

  # The arrow over the square that the cursor is on.
  ARROW = <<~ART
    ................
    ....########....
    ....#oooooo#....
    ....#oooooo#....
    ....#oooooo#....
    .####oooooo####.
    .#oooooooooooo#.
    ..#oooooooooo#..
    ...#oooooooo#...
    ....#oooooo#....
    .....#oooo#.....
    ......#oo#......
    .......##.......
    ................
    ................
    ................
  ART
  ARROW_SIZE = 16

  # The cursor is the left and right tips of the diamond round a square, each a picture of its own
  # this many pixels each way. A whole diamond is 4 strips of 8 pixels across on a row of the
  # screen, and a Super Nintendo draws 34 strips on one row: ten pieces and two marks were 36.
  TIP = 8

  # The mark on a square that a picked piece can go to: a small diamond, 2 strips across.
  TARGET_WIDTH = 16
  TARGET_HEIGHT = 8

  # The diamond round a square, which the cursor's tips are cut from.
  MARK_WIDTH = 32
  MARK_HEIGHT = 16

  def self.declare(game, half_width)
    radius = half_width == 16 ? 12 : 11
    paints = [Palette::RED, Palette::RED, Palette::CREAM, Palette::CREAM, Palette::RED, Palette::RED]
    POSES.each_with_index do |pose, i|
      rim = i >= READY ? Palette::GOLD : paints[i].rim
      game.image pose, data: piece(radius, paints[i], rim, king: i.odd?).rows
    end
    %i[left right].each do |side|
      game.image :"cursor_bright_#{side}", data: tip(half_width, Palette::WHITE, side).rows
      game.image :"cursor_gold_#{side}", data: tip(half_width, Palette::GOLD, side).rows
    end
    game.image :target, data: target.rows
    game.image(:arrow, "." => :transparent, "#" => Palette::GOLD_DARK, "o" => Palette::WHITE) { ARROW }
  end

  # How far the top left of a piece's picture is from the middle of its square.
  def self.offset(half_width) = [-SIZE / 2, -SIZE + (half_width == 16 ? 6 : 5) + 1]

  def self.piece(radius, paint, rim, king:)
    top = SIZE - radius - THICK - 1
    picture = Picture.new(SIZE, SIZE)
    picture.disc(middle: SIZE / 2, top: top, radius: radius, thick: THICK, paint: paint, rim: rim)
    return picture unless king

    picture.disc(middle: SIZE / 2, top: top - KING_LIFT, radius: radius, thick: THICK, paint: paint, rim: rim)
    crown_y = top - KING_LIFT + (radius / 2) - 2
    picture.stamp CROWN, (SIZE / 2) - 5, crown_y - 1, 2, Palette::GOLD_DARK
    picture.stamp CROWN, (SIZE / 2) - 5, crown_y - 2, 2, Palette::GOLD
    picture
  end
  private_class_method :piece

  # The left or the right tip of the edge of a square.
  def self.tip(half_width, color, side)
    left = (MARK_WIDTH / 2) + (side == :left ? -half_width : half_width - TIP)
    whole = outline(half_width, color)
    Picture.new(TIP, TIP).paint { |x, y| whole[left + x.to_i, ((MARK_HEIGHT - TIP) / 2) + y.to_i] }
  end
  private_class_method :tip

  # The edge of a square.
  def self.outline(half_width, color)
    Picture.new(MARK_WIDTH, MARK_HEIGHT).paint do |x, y|
      far = diamond(x, y, half_width)
      color if far <= 1 && far > 0.76
    end
  end
  private_class_method :outline

  # A small golden diamond, on each square that the picked piece can go to. It is painted as the
  # middle of a square's picture, in a picture no bigger than the diamond.
  def self.target
    Picture.new(TARGET_WIDTH, TARGET_HEIGHT).paint do |x, y|
      far = diamond(x + ((MARK_WIDTH - TARGET_WIDTH) / 2), y + ((MARK_HEIGHT - TARGET_HEIGHT) / 2), 8)
      next if far > 1

      far > 0.7 ? Palette::GOLD_DARK : Palette::GOLD
    end
  end
  private_class_method :target

  def self.diamond(x, y, half_width)
    ((x - (MARK_WIDTH / 2)).abs / half_width) + ((y - (MARK_HEIGHT / 2)).abs / (half_width / 2.0))
  end
  private_class_method :diamond
end
