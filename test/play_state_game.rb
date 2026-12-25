# frozen_string_literal: true

require "vblank"

# A game whose state a play reads by the names its author gave it (VBlank::Playthroughs::KeptState):
# locals, a field of the game block, and fields of objects, of every kind a place keeps.
module PlayStateGame
  # Two numbers kept by value.
  Spot = Struct.new(:x, :y)

  # The square the player points at.
  class Pointer
    attr_reader :square

    def initialize = @square = 30

    def move = @square += 8
  end

  # One round of the game.
  class Round
    attr_reader :pointer, :state, :turn, :title, :width

    def initialize
      @pointer = Pointer.new
      @state = :waiting
      @turn = nil
      @title = "READY"
      @width = 16
    end

    def start
      @state = :playing
      @turn = 1
      @title = "GO"
    end

    def stop
      @state = :waiting
      @turn = nil
    end
  end

  GAME = VBlank.game("PLAYSTATE", consoles: %i[gba]) do
    play = Round.new
    @score = 0
    speed = 0.25
    on = false
    winner = nil
    trail = [0, 0]
    at = 0
    spot = Spot.new(1, 2)
    mark = nil
    bonus = 3
    lit = nil
    paces = { walk: 2 }
    game_loop do
      if pressed(:a)
        @score += 5
        speed += 0.5
        on = true
        winner = :black
        play.start
        spot = Spot.new(3, 4)
        mark = Spot.new(7, 8)
        bonus = 1.5
        lit = false
        paces[:walk] += 1
      end
      if pressed(:b)
        on = 7
        winner = nil
        play.stop
        mark = nil
        bonus = true
      end
      play.pointer.move if pressed(:right)
      trail[at] = @score
      at = (at + 1) % 2

      clear_screen :black
      fill_rect play.pointer.square, 60, play.width, 8, :green
      fill_rect speed.to_i + trail[0], 80, 8, 8, :red
      fill_rect 10, 100, 8, 8, :white if on
      fill_rect 20, 100, 8, 8, :white if winner == :black
      fill_rect 30, 100, 8, 8, :white if play.state == :playing
      draw_number play.turn, 40, 120, :white if play.turn
      draw_text play.title, 80, 120, :white
      fill_rect spot.x + paces[:walk], spot.y, 8, 8, :white
      fill_rect mark.x, mark.y, 8, 8, :white if mark
      fill_rect 40, 100, 8, 8, :white if bonus.is_a?(Float)
      fill_rect 50, 100, 8, 8, :white if lit == false
    end
  end

  # Names a play cannot read: a sprite, and a name two places have.
  UNREADABLE = VBlank.game("UNREADABLE", consoles: %i[gba]) do
    screen :tiled
    image :dot, "W" => :white do
      "W" * 8 + "\n" + ("W" * 8 + "\n") * 7
    end
    ship = sprite :dot, at: [10, 10]
    count = 0
    part :first do
      n = 0
      func(:first) { n += 1 }
    end
    part :second do
      n = 0
      func(:second) { n += 2 }
    end
    game_loop do
      if pressed(:a)
        call :first
        call :second
        count += 1
        ship.x += 1
      end
    end
  end
end
