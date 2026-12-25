# frozen_string_literal: true

require "compiled_program"

# A piece on a board of tiles, drawn as one of four pictures, and in front by how far down the
# board it stands: its +nearness+, the top of its picture, changes as it moves.
BoardPiece = Struct.new(:x, :y, :nearness, :look, :number) do
  drawn_as facing: { left: :red_piece, right: :green_piece, up: :blue_piece, down: :yellow_piece }
end

# A board game, the way checkers draws one: pieces in one Array, put in order by how far down the
# board each stands, with sprites that are in no order around them (marks under and over the
# pieces, and a pointer). Each piece is 24 pixels square on a square of 16, so it covers part of
# its neighbours, and pieces in one row are level.
#
# By the pass count: the walker slides along its row beside the piece after it (level with it, so
# the order they had holds), steps up a row (now behind that piece), goes down to the row below (in
# front of it), and then is taken off the board. The pointer moves along a row all the while.
#
# The full board is checkers' twenty-four pieces, and the small one only those the checks look
# at, for a console that leaves pieces of sprites out of a crowded line or a full sprite table. The
# checks are the same for both, and a class including this names the one it plays in +spots+.
module DrawOrderBoardTests
  include CompiledProgram
  include SharedConstants

  SQUARE = 16
  LEFT = 16 # where the board's first square starts
  TOP = 8

  # A piece is named by its row on the board and its place along it: the row's number four times
  # over, plus the place. The walker is the second piece of the third row from the top, and the
  # piece it walks past the third.
  WALKER = 9
  PASSED = 10

  FULL_BOARD = Ractor.make_shareable([0, 1, 2, 5, 6, 7].product([0, 1, 2, 3]))
  SMALL_BOARD = Ractor.make_shareable([[1, 1], [2, 1], [2, 2]])

  # Places on the screen: where the walker (yellow) and the piece it passes (red) overlap when
  # they are on one row, and when the walker stands a row down or a row up, and places where a
  # mark and a piece overlap.
  BESIDE = [96, 44].freeze
  BELOW = [96, 52].freeze
  ABOVE = [96, 36].freeze
  UNDER_A_PIECE = [60, 28].freeze # the first mark is under a piece here
  OVER_A_PIECE = [48, 23].freeze # the third mark is over a piece here

  RED = VBlank::Graphics::Color.resolve(:red)
  YELLOW = VBlank::Graphics::Color.resolve(:yellow)
  WHITE = VBlank::Graphics::Color.resolve(:white)
  MAGENTA = VBlank::Graphics::Color.resolve(:magenta)

  # A piece added after another level with it comes in behind it.
  def test_pieces_on_one_row_keep_the_order_they_had
    assert_equal YELLOW, looks[6][0], "level: the walker was added first, so it is over the piece after it"
  end

  def test_a_piece_moving_up_a_row_goes_behind_and_in_front_again_as_it_moves_down
    seen = looks

    assert_equal RED, seen[10][2], "the walker stands a row up, so it is behind"
    assert_equal YELLOW, seen[14][1], "the walker stands a row down, so it is in front"
  end

  def test_a_taken_piece_leaves_what_was_under_it
    assert_equal RED, looks[20][1], "the piece the walker covered shows once the walker is taken"
  end

  def test_the_sprites_in_no_order_stay_where_they_were_declared
    looks.each_with_index do |frame, at|
      next if at < 4

      assert_equal MAGENTA, frame[4], "the mark declared after the pieces is over them on frame #{at}"
      refute_equal WHITE, frame[3], "the mark declared before the pieces is under them on frame #{at}"
    end
  end

  private

  # The colours at those places on each frame, up to +frames+.
  def looks(frames: 22)
    seen = []
    player = game_player
    player.each_vblank do
      seen << [BESIDE, BELOW, ABOVE, UNDER_A_PIECE, OVER_A_PIECE].map { |point| player.screen.pixel(*point) }
    end
    player.run(board_program, frames: frames)
    seen
  end

  # The pieces take their order from their nearness.
  def board_program
    board = spots
    compiled_program do
      screen :tiled
      { red_piece: :red, green_piece: :green, blue_piece: :blue, yellow_piece: :yellow }.each do |name, color|
        image(name, "#" => color, "." => :transparent) { "#{"." * 24}\n#{".#{"#" * 22}.\n" * 22}#{"." * 24}\n" }
      end
      image(:under_mark, "#" => :white) { ("#" * 8 + "\n") * 8 }
      image(:over_mark, "#" => :magenta) { ("#" * 8 + "\n") * 8 }
      image(:pointer, "#" => :cyan) { ("#" * 8 + "\n") * 8 }
      image(:light_square, "#" => :gray) { ("#" * 8 + "\n") * 8 }
      image(:dark_square, "#" => :black) { ("#" * 8 + "\n") * 8 }
      tiles :squares, "." => :light_square, "#" => :dark_square
      rows = Array.new(20) do |row|
        Array.new(30) do |column|
          on_board = column.between?(2, 17) && row.between?(1, 16)
          square = on_board ? ((column - 2) / 2) + ((row - 1) / 2) : 0
          square.odd? ? "#" : "."
        end.join
      end
      background :board, tiles: :squares, map: rows

      sprite :under_mark, at: [58, 24]
      under_two = sprite :under_mark, at: [78, 40]
      pieces = Array.new(capacity: 24)
      sprite :over_mark, at: [44, 22]
      over_two = sprite :over_mark, at: [92, 104]
      pointer = sprite :pointer, at: [20, 76]
      draw_in_order(pieces, &:nearness)

      passes = 0
      made = false
      game_loop do
        passes += 1
        unless made
          made = true
          board.each do |row, place|
            column = (place * 2) + ((row + 1) % 2)
            x = DrawOrderBoardTests::LEFT + (column * DrawOrderBoardTests::SQUARE) - 4
            y = DrawOrderBoardTests::TOP + (row * DrawOrderBoardTests::SQUARE) - 8
            pieces << BoardPiece.new(x, y, y, (place + row) % 4, (row * 4) + place)
          end
          pieces.each do |piece|
            piece.face :left if piece.look == 0
            piece.face :right if piece.look == 1
            piece.face :up if piece.look == 2
            piece.face :down if piece.look == 3
          end
        end
        pieces.each do |piece|
          if piece.number == DrawOrderBoardTests::WALKER
            piece.x += 16 if passes == 4
            if passes == 8
              piece.y -= 16
              piece.nearness = piece.y
            end
            if passes == 12
              piece.y += 32
              piece.nearness = piece.y
            end
          end
        end
        pieces.delete_if { |piece| piece.number == DrawOrderBoardTests::WALKER && passes >= 16 }
        pointer.x += 4
        over_two.hide if passes == 6
        over_two.show if passes == 14
        under_two.hide if passes == 10
      end
    end
  end
end
