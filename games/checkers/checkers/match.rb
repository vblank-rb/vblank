# frozen_string_literal: true

require "vblank"
require_relative "art/board_art"
require_relative "art/piece_art"
require_relative "layout"
require_relative "search"

# A game against the computer, on the board.
class Match < VBlank::Scene
  # Frames that a piece takes to go to its new square.
  TRAVEL = 16
  # How high a jumping piece is on each of those frames.
  HOP = (0..TRAVEL).map { |frame| (Math.sin(frame * Math::PI / TRAVEL) * 14).round }.freeze
  # The computer waits this long at least, so that you can see what happened.
  PAUSE = 24
  # Turns with nothing taken and no man moved, before the game is a draw. Forty for each side.
  QUIET_TURNS = 80

  FIRST_CURSOR = 21

  # How far the arrow is above the middle of its square, as it goes up and down. It comes down
  # lower where no piece is in the way, or it would seem to point at the square behind.
  ARROW_ABOVE = [30, 31, 32, 31].freeze
  LOWER_ON_EMPTY = 14

  def initialize(thinking, endings)
    @endings = endings
    @steps_each_frame = thinking.steps_each_frame
    @depths = thinking.depths
    @layout = Layout.new(screen_width, screen_height)
    @square_x = @layout.centers_x
    @square_y = @layout.centers_y
    @piece_dx, @piece_dy = PieceArt.offset(@layout.half_width)

    BoardArt.picture(@layout).put_up self, :board
    PieceArt.declare self, @layout.half_width
    @tip_reach = @layout.half_width
    @cursor_mark = sprite(:cursor, at: [0, 0], frames: %i[cursor_bright_left cursor_gold_left], rate: 16)
    @cursor_mark_right = sprite(:cursor_right, at: [0, 0], frames: %i[cursor_bright_right cursor_gold_right], rate: 16)
    @targets = Array.new(4) { |way| sprite(:"target_#{way}", image: :target, at: [0, 0], shown: false) }
    @pieces = make_pieces
    @mover = piece_sprite(:mover, 0)
    @arrow = sprite(:arrow, at: [0, 0], shown: false)
    @beat = 0

    @position = Position.new
    @search = Search.new
    # What the start of a turn finds out: the pieces that can move, and where the picked one can go.
    @movable = Array.new(Squares::COUNT, false)
    @goals = Array.new(4, Squares::OFF_BOARD)
    @state = :turn_starts
    @cursor = FIRST_CURSOR
    @picked = false
    @jumping = false
    @depth = 1
    @from = 0
    @way = 0
    @to = 0
    @moving_piece = Piece::YOUR_MAN
    @frame = 0
    @quiet_turns = 0
    @your_count = 12
    @their_count = 12
    @warned = false
    @done = false
  end

  def done? = @done

  def start(level)
    @position.set_up
    @depth = @depths.fetch(level)
    @cursor = FIRST_CURSOR
    @quiet_turns = 0
    @done = false
    @state = :turn_starts
  end

  # One state for each step of a turn, so that each step is written, and built, in one place.
  def update
    case @state
    when :turn_starts then start_turn
    when :yours then your_turn
    when :thinking then think
    when :move_starts then start_move
    when :moving then move_piece
    else finish
    end
    draw_words
  end

  private

  # A sprite for each square. Two diagonals can put 13 or 14 pieces on one row of the screen,
  # more than the Super Nintendo draws on a row. The way such a console asks for is to paint the
  # pieces that stand still into the background, and to make only the moving one a sprite. This
  # game does not do that.
  def make_pieces
    sprites = @layout.back_to_front.to_h { |square| [square, piece_sprite(:"piece_#{square}", square)] }
    Array.new(Squares::COUNT) { |square| sprites.fetch(square) }
  end

  def piece_sprite(name, square)
    at = [@square_x[square] + @piece_dx, @square_y[square] + @piece_dy]
    sprite name, at: at, facing: PieceArt::POSES.to_h { |pose| [pose, pose] }, shown: false
  end

  def start_turn
    @mover.hide
    @warned = false
    @picked = false
    @jumping = @position.must_jump?
    Squares::COUNT.times { |square| @movable[square] = @position.movable?(square, @jumping) }
    show_pieces
    if @movable.none?
      @state = @position.yours? ? :lost : :won
      @endings.play(@position.yours? ? :sad : :glad)
    elsif @quiet_turns >= QUIET_TURNS
      @state = :draw
    elsif @position.yours?
      @state = :yours
      @cursor = @position.jumper if @position.jumping_on?
      @picked = @position.jumping_on?
      find_goals
    else
      @state = :thinking
      @frame = 0
      @search.start @position, @depth, rand(0..127)
    end
  end

  # Show the piece on each square, and count the pieces.
  def show_pieces
    @your_count = 0
    @their_count = 0
    Squares::COUNT.times do |square|
      piece = @position.piece_at(square)
      if piece == Piece::EMPTY
        @pieces[square].hide
      else
        yours = piece <= Piece::YOUR_KING
        @your_count += 1 if yours
        @their_count += 1 unless yours
        ready = yours && @movable[square]
        @pieces[square].face PieceArt::POSES, showing: piece - 1 + (ready ? PieceArt::READY : 0)
        @pieces[square].show
      end
    end
  end

  def your_turn
    way = Squares::WAYS.index { |button| pressed(button) }
    move_cursor way if way
    if pressed(:a)
      choose
    elsif pressed(:b) && @picked && !@position.jumping_on?
      @picked = false
      beep :tick
    end
    show_marks
  end

  def move_cursor(way)
    square = Squares::NEXT.fetch((@cursor * 4) + way)
    return if square == Squares::OFF_BOARD

    @cursor = square
    beep :tick
  end

  # A on a square: go there with the picked piece, or pick the piece that stands there.
  def choose
    way = @goals.index(@cursor)
    if @picked && way
      @way = way
      @state = :move_starts
    elsif @movable[@cursor]
      @from = @cursor
      @picked = true
      find_goals
      beep :lift
    else
      @warned = @jumping
      beep :refuse
    end
  end

  # Where the picked piece can go, each way.
  def find_goals
    @from = @cursor
    4.times do |way|
      allowed = @position.allowed?(@from, way, @jumping)
      @goals[way] = allowed ? @position.landing(@from, way, @jumping) : Squares::OFF_BOARD
    end
  end

  def think
    @frame += 1
    @steps_each_frame.times { @search.step }
    return unless @search.done? && @frame >= PAUSE

    @from = @search.square
    @way = @search.way
    @state = :move_starts
  end

  def start_move
    @to = @position.landing(@from, @way, @jumping)
    @moving_piece = @position.piece_at(@from)
    man = @moving_piece == Piece::YOUR_MAN || @moving_piece == Piece::THEIR_MAN
    @quiet_turns = @jumping || man ? 0 : @quiet_turns + 1
    @position.play @from, @way, @jumping
    @position.keep_moves

    @pieces[@from].hide
    @mover.face PieceArt::POSES, showing: @moving_piece - 1
    @mover.move_to @square_x.fetch(@from) + @piece_dx, @square_y.fetch(@from) + @piece_dy
    @mover.show
    @cursor_mark.hide
    @cursor_mark_right.hide
    @arrow.hide
    4.times { |way| @targets[way].hide }
    @frame = 0
    @state = :moving
  end

  def move_piece
    @frame += 1
    x = @square_x.fetch(@from)
    y = @square_y.fetch(@from)
    x += (@square_x.fetch(@to) - x) * @frame / TRAVEL
    y += (@square_y.fetch(@to) - y) * @frame / TRAVEL
    y -= HOP.fetch(@frame) if @jumping
    @mover.move_to x + @piece_dx, y + @piece_dy
    return if @frame < TRAVEL

    beep(@position.piece_at(@to) != @moving_piece ? :crown : (@jumping ? :take : :land))
    @state = :turn_starts
  end

  def show_marks
    put_cursor @cursor
    @beat = (@beat + 1) % 32
    above = ARROW_ABOVE.fetch(@beat / 8)
    above -= LOWER_ON_EMPTY if @position.piece_at(@cursor) == Piece::EMPTY
    @arrow.move_to @square_x.fetch(@cursor) - (PieceArt::ARROW_SIZE / 2), @square_y.fetch(@cursor) - above
    @arrow.show
    4.times do |way|
      if @picked && @goals[way] != Squares::OFF_BOARD
        put_target @targets[way], @goals[way]
      else
        @targets[way].hide
      end
    end
  end

  # The two tips of the cursor, at the two sides of a square.
  def put_cursor(square)
    x = @square_x.fetch(square)
    y = @square_y.fetch(square) - (PieceArt::TIP / 2)
    @cursor_mark.move_to x - @tip_reach, y
    @cursor_mark_right.move_to x + @tip_reach - PieceArt::TIP, y
    @cursor_mark.show
    @cursor_mark_right.show
  end

  def put_target(mark, square)
    mark.move_to @square_x.fetch(square) - (PieceArt::TARGET_WIDTH / 2), @square_y.fetch(square) - (PieceArt::TARGET_HEIGHT / 2)
    mark.show
  end

  def finish
    @done = true if pressed(:start) || pressed(:a)
  end

  def draw_words
    draw_text "YOU TO MOVE", 4, 6, :white if @state == :yours && !@warned
    draw_text "YOU MUST JUMP", 4, 6, :yellow if @state == :yours && @warned
    draw_text "THINKING", 4, 6, :gray if @state == :thinking
    draw_text "YOU WIN!", 4, 6, :yellow if @state == :won
    draw_text "YOU LOSE", 4, 6, :white if @state == :lost
    draw_text "A DRAW", 4, 6, :white if @state == :draw
    draw_text "YOU", 4, screen_height - 22, :white
    draw_number @your_count, 4, screen_height - 12, :white, digits: 2
    draw_text "CPU", screen_width - 22, 6, :white
    draw_number @their_count, screen_width - 22, 16, :white, digits: 2
  end
end
