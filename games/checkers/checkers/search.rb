# frozen_string_literal: true

require_relative "position"

# How the computer picks its move: it plays every move that it can, then every answer that you
# have, and so on, and keeps the move that leaves it best off when you answer well.
#
# A console cannot do that between two pictures, so the search does a few steps on each frame.
# What is left to do waits in `@plies`, one for each move that is played on the board.
class Search
  # One move deep in the search: the moves tried so far, and the best that came of them.
  # `floor` is the score that the computer is sure of already, and `ceiling` is yours.
  Ply = Struct.new(:try, :jumping, :depth, :best, :floor, :ceiling, :moves) do
    def initialize(try: 0, jumping: false, depth: 0, best: 0, floor: 0, ceiling: 0, moves: 0) = super
  end

  # More than any board is worth.
  WON = 10_000

  # Every way from every square.
  TRIES = 128

  # The move that it chose: a square, and a way from it.
  attr_reader :square, :way, :steps

  def initialize
    @position = Position.new
    @plies = Array.new(Position::DEEPEST) { Ply.new }
    @level = 0
    @first = 0
    @square = 0
    @way = 0
    @steps = 0
    @done = true
  end

  def done? = @done

  # Think about this position, `depth` turns ahead. `first` is the try to begin with. Of two
  # moves that are as good, the first one wins, so another `first` gives another game.
  def start(position, depth, first)
    @position.copy position
    @first = first
    @level = 0
    @steps = 0
    @done = false
    open_ply depth, -WON, WON, @position.must_jump?
  end

  # Do one step: play the next move, or finish with the moves of this ply.
  def step
    return if @done

    @steps += 1
    ply = @plies[@level]
    try = next_try(ply)
    if try == TRIES
      finish ply
    else
      go_deeper ply, try
    end
  end

  private

  def open_ply(depth, floor, ceiling, jumping)
    ply = @plies[@level]
    ply.try = 0
    ply.jumping = jumping
    ply.depth = depth
    # A player who has no move loses, and losing later is better than losing now.
    ply.best = @position.yours? ? WON - @level : @level - WON
    ply.floor = floor
    ply.ceiling = ceiling
    ply.moves = 0
  end

  # The next move that the rules allow, or TRIES when there are no more.
  def next_try(ply)
    while ply.try < TRIES
      try = (ply.try + @first) % TRIES
      square = try / 4
      if @position.turn_of?(square)
        ply.try += 1
        return try if @position.allowed?(square, try % 4, ply.jumping)
      else
        ply.try += 4 - (try % 4)
      end
    end
    TRIES
  end

  def go_deeper(ply, try)
    # The first move is the choice until another one is better, in case every move loses.
    choose try if @level == 0 && ply.moves == 0
    ply.moves += 1
    yours = @position.yours?
    @position.play try / 4, try % 4, ply.jumping
    # A piece that jumps on is in the same turn still.
    depth = @position.yours? == yours ? ply.depth : ply.depth - 1

    # Stop at the last turn, but never in the middle of an exchange of pieces.
    jumping = @position.must_jump?
    if @level == Position::DEEPEST - 1 || (depth <= 0 && !jumping)
      score = @position.score
      @position.take_back
      weigh ply, score, try
    else
      @level += 1
      open_ply depth, ply.floor, ply.ceiling, jumping
    end
  end

  def finish(ply)
    if @level == 0
      @done = true
    else
      score = ply.best
      @level -= 1
      @position.take_back
      above = @plies[@level]
      weigh above, score, (above.try - 1 + @first) % TRIES
    end
  end

  # A move came to this score. Keep it if it is the best for the player who made it.
  def weigh(ply, score, try)
    better = @position.yours? ? score < ply.best : score > ply.best
    if better
      ply.best = score
      choose try if @level == 0
      if @position.yours?
        ply.ceiling = score if score < ply.ceiling
      elsif score > ply.floor
        ply.floor = score
      end
    end
    # The other player has a better move already, and will not let the game come here.
    ply.try = TRIES if ply.floor >= ply.ceiling
  end

  def choose(try)
    @square = try / 4
    @way = try % 4
  end
end
