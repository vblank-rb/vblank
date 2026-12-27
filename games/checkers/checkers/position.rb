# frozen_string_literal: true

require_relative "piece"
require_relative "squares"

# The board, whose turn it is, and the rules of American checkers:
#
# - A man goes forward only, to slide or to jump. A king goes all four ways.
# - A player who can jump must jump.
# - The piece that jumped goes on while it can jump again.
# - A man that reaches the far row becomes a king, and its turn ends there.
# - A player who cannot move has lost.
class Position
  # What a move changed, so that the search can take the move back.
  Played = Struct.new(:from, :over, :to, :piece, :taken, :yours, :jumper, :score) do
    def initialize(from: 0, over: 0, to: 0, piece: 0, taken: 0, yours: true, jumper: Squares::OFF_BOARD, score: 0) = super
  end

  # The most moves that can be taken back.
  DEEPEST = 24

  MAN_WORTH = 20
  KING_WORTH = 32

  # What a man is worth more on each row that it has gone forward. The last row before the
  # crown is worth most, and a man that stays home keeps the other side from a king.
  FORWARD = [3, 0, 1, 2, 3, 5, 7, 0].freeze
  # A king is worth more away from the edges.
  MIDDLE = [0, 1, 2, 3, 3, 2, 1, 0].freeze

  # The places of a piece's scores in WORTH are a power of two apart, which a console works out
  # without a multiplication.
  WORTH_STRIDE = 64

  # How much each piece adds to the score on each square, by (piece * WORTH_STRIDE) + square. The
  # score is the computer's: its pieces add to it, and yours take away.
  WORTH = (Piece::EMPTY..Piece::WALL).flat_map do |piece|
    (0...WORTH_STRIDE).map do |square|
      row = Squares.row(square)
      next 0 if square >= Squares::OFF_BOARD

      king = KING_WORTH + MIDDLE.fetch(row) + MIDDLE.fetch(Squares.column(square))
      case piece
      when Piece::YOUR_MAN then -(MAN_WORTH + FORWARD.fetch(7 - row))
      when Piece::YOUR_KING then -king
      when Piece::THEIR_MAN then MAN_WORTH + FORWARD.fetch(row)
      when Piece::THEIR_KING then king
      else 0
      end
    end
  end.freeze

  # The ways that each piece can go, first and last. The first two ways are forward for you.
  FIRST_WAY = [0, 0, 0, 2, 0, 0].freeze
  LAST_WAY = [-1, 1, 3, 3, 3, -1].freeze

  attr_reader :score

  def initialize
    @cells = Array.new(Squares::OFF_BOARD + 1, Piece::EMPTY)
    @cells[Squares::OFF_BOARD] = Piece::WALL
    @mine = Piece::YOUR_MAN
    @others = Piece::THEIR_MAN
    @jumper = Squares::OFF_BOARD
    @score = 0
    @played = Array.new(DEEPEST) { Played.new }
    @moves = 0
    set_up
  end

  def set_up
    32.times do |square|
      piece = Piece::EMPTY
      piece = Piece::THEIR_MAN if square < 12
      piece = Piece::YOUR_MAN if square > 19
      put piece, square
    end
    start_turn yours: true
  end

  # Take a board from somewhere else, such as the one on the screen.
  def copy(other)
    32.times { |square| put other.piece_at(square), square }
    start_turn yours: other.yours?
    @jumper = other.jumper
  end

  def put(piece, square)
    @cells[square] = piece
  end

  def start_turn(yours:)
    give_turn yours
    @jumper = Squares::OFF_BOARD
    @moves = 0
    @score = 0
    32.times { |square| @score += WORTH[(@cells[square] * WORTH_STRIDE) + square] }
  end

  def piece_at(square) = @cells[square]
  def yours? = @mine == Piece::YOUR_MAN

  # The square of the piece that has jumped and must go on, or OFF_BOARD.
  def jumper = @jumper
  def jumping_on? = @jumper != Squares::OFF_BOARD

  # Is the piece on this square one of the player whose turn it is? A king is one more than a man.
  def turn_of?(square)
    piece = @cells[square]
    piece == @mine || piece == @mine + 1
  end

  def goes?(square, way)
    piece = @cells[square]
    way >= FIRST_WAY[piece] && way <= LAST_WAY[piece]
  end

  def slide?(square, way)
    turn_of?(square) && goes?(square, way) && @cells[Squares::NEXT[(square * 4) + way]] == Piece::EMPTY
  end

  def jump?(square, way) = turn_of?(square) && goes?(square, way) && takes?(square, way)

  # The search asks this about every square of every board that it looks at, and nearly all of
  # its time goes here. So it reads the piece once, and tries only the ways that the piece goes.
  def jump_from?(square)
    piece = @cells[square]
    return false unless piece == @mine || piece == @mine + 1

    way = FIRST_WAY[piece]
    last = LAST_WAY[piece]
    while way <= last
      return true if takes?(square, way)

      way += 1
    end
    false
  end

  def slide_from?(square) = 4.times.any? { |way| slide?(square, way) }

  def must_jump?
    return true if jumping_on?

    square = 0
    while square < Squares::COUNT
      return true if jump_from?(square)

      square += 1
    end
    false
  end

  # Can this move be played now? Ask must_jump? once, and hand the answer to each question.
  def allowed?(square, way, jumping)
    return false if jumping_on? && @jumper != square

    jumping ? jump?(square, way) : slide?(square, way)
  end

  def movable?(square, jumping)
    return false if jumping_on? && @jumper != square

    jumping ? jump_from?(square) : slide_from?(square)
  end

  def stuck?
    jumping = must_jump?
    32.times.none? { |square| movable?(square, jumping) }
  end

  # Where a move ends.
  def landing(square, way, jumping)
    near = Squares::NEXT[(square * 4) + way]
    jumping ? Squares::NEXT[(near * 4) + way] : near
  end

  # Play one step: one slide, or one jump. The turn passes unless the piece must jump again.
  def play(square, way, jumping)
    near = Squares::NEXT[(square * 4) + way]
    to = landing(square, way, jumping)
    piece = @cells[square]
    remember square, near, to, piece

    if jumping
      @score -= WORTH[(@cells[near] * WORTH_STRIDE) + near]
      @cells[near] = Piece::EMPTY
    end
    crowned = crowned_by(piece, to)
    @cells[square] = Piece::EMPTY
    @cells[to] = crowned
    @score += WORTH[(crowned * WORTH_STRIDE) + to] - WORTH[(piece * WORTH_STRIDE) + square]

    if jumping && crowned == piece && jump_from?(to)
      @jumper = to
    else
      @jumper = Squares::OFF_BOARD
      give_turn !yours?
    end
  end

  def take_back
    @moves -= 1
    last = @played[@moves]
    @cells[last.to] = Piece::EMPTY
    @cells[last.over] = last.taken
    @cells[last.from] = last.piece
    give_turn last.yours
    @jumper = last.jumper
    @score = last.score
  end

  # The moves so far are played for good, so there is room to remember more.
  def keep_moves
    @moves = 0
  end

  # A board drawn as text, eight rows of eight. r and R are your man and king, w and W the
  # computer's. For the tests.
  def self.drawn(text, yours: true)
    rows = text.lines.map { |line| line.delete(" \n") }
    rows.each_with_index do |line, row|
      line.each_char.with_index do |letter, column|
        next if letter == "." || (row + column).odd?

        raise ArgumentError, "row #{row}, column #{column} is a light square, and no piece stands there"
      end
    end
    position = new
    32.times do |square|
      letter = rows.fetch(Squares.row(square))[Squares.column(square)]
      position.put Piece::LETTERS.key(letter), square
    end
    position.start_turn yours: yours
    position
  end

  def to_s
    rows = Array.new(8) { "." * 8 }
    32.times { |square| rows[Squares.row(square)][Squares.column(square)] = Piece::LETTERS.fetch(@cells[square]) }
    "#{rows.join("\n")}\n"
  end

  private

  def give_turn(yours)
    @mine = yours ? Piece::YOUR_MAN : Piece::THEIR_MAN
    @others = yours ? Piece::THEIR_MAN : Piece::YOUR_MAN
  end

  # Is there a piece to take this way, and an empty square behind it?
  def takes?(square, way)
    over = Squares::NEXT[(square * 4) + way]
    piece = @cells[over]
    (piece == @others || piece == @others + 1) && @cells[Squares::NEXT[(over * 4) + way]] == Piece::EMPTY
  end

  def crowned_by(piece, to)
    return Piece::YOUR_KING if piece == Piece::YOUR_MAN && to < 4
    return Piece::THEIR_KING if piece == Piece::THEIR_MAN && to > 27

    piece
  end

  def remember(square, near, to, piece)
    move = @played[@moves]
    move.from = square
    move.over = near
    move.to = to
    move.piece = piece
    move.taken = @cells[near]
    move.yours = yours?
    move.jumper = @jumper
    move.score = @score
    @moves += 1
  end
end
