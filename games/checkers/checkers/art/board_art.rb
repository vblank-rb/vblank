# frozen_string_literal: true

require_relative "picture"

# The empty board in its frame, on the table.
module BoardArt
  SHADOW_DROP = 5

  def self.picture(layout)
    on_board = lambda do |x, y|
      layout.board_place(x, y).all? { |place| place.between?(-Layout::FRAME, Squares::ACROSS + Layout::FRAME) }
    end

    Picture.new(layout.width, layout.height).paint do |x, y|
      next square_color(*layout.board_place(x, y)) if on_board.call(x, y)
      next x < layout.middle ? Palette::FRAME_LEFT : Palette::FRAME_RIGHT if above?(on_board, x, y, Layout::THICK)

      Palette::SHADOW if above?(on_board, x, y, Layout::THICK + SHADOW_DROP)
    end
  end

  def self.above?(on_board, x, y, most) = (1..most).any? { |up| on_board.call(x, y - up) }
  private_class_method :above?

  def self.square_color(row, column)
    return Palette::FRAME unless [row, column].all? { |place| place.between?(0, Squares::ACROSS) }

    played_on = (row.floor + column.floor).odd?
    far_edge = [row % 1, column % 1].min < 0.08
    return far_edge ? Palette::GREEN_EDGE : Palette::GREEN if played_on

    far_edge ? Palette::BUFF_EDGE : Palette::BUFF
  end
  private_class_method :square_color
end
