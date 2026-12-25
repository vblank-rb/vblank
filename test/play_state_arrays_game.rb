# frozen_string_literal: true

require "vblank"

# A game whose Arrays, Structs and objects a play reads by name (VBlank::Playthroughs::KeptReader).
# The game's rules are plain Ruby classes, so a test runs the same calls in Ruby and holds what it
# reads from the game to what Ruby itself says.
module PlayStateArraysGame
  # A thing drawn as a sprite.
  Drop = Struct.new(:x, :y) do
    drawn_as :drop
  end

  # A thing drawn nowhere.
  Spot = Struct.new(:x, :y)

  # An object the game makes as it plays.
  class Ball
    attr_accessor :x, :speed

    def initialize(x)
      @x = x
      @speed = 1
    end
  end

  # A screen of the game, one of two the game holds in turn.
  class Menu
    attr_accessor :cursor

    def initialize = @cursor = 0
  end

  # The other screen.
  class Board
    attr_accessor :square

    def initialize = @square = 7
  end

  # The rules, run by the game and by the test.
  class Rules
    attr_reader :cells, :halves, :flags, :moods, :names, :mixed, :holes, :trail, :rows, :stars, :spots, :place, :screen, :menu,
                :board, :made, :maybe, :last, :book, :marked
    attr_accessor :picked

    def initialize(cells)
      @cells = cells
      @halves = [0.5, 1.25]
      @flags = [false, false]
      @moods = %i[calm calm]
      @names = %w[NO NO]
      @mixed = [0, false, 0]
      @holes = [nil, nil, nil]
      @trail = Array.new(capacity: 6)
      @rows = [[0, 0], [0, 0]]
      @stars = [Spot.new(1, 2), Spot.new(3, 4)]
      @spots = [Spot.new(0, 0), Spot.new(0, 0)]
      @menu = Menu.new
      @board = Board.new
      @screen = @menu
      @picked = nil
      @place = 0
      @made = Array.new(capacity: 4)
      @maybe = nil
      @last = nil
      @book = { count: 0, marks: [0, 0] }
      @marked = [nil, 4]
    end

    # What a test holds the game to, asked of the Ruby object: each name with what it holds.
    def to_h
      { cells: @cells, halves: @halves, flags: @flags, moods: @moods, names: @names, mixed: @mixed, holes: @holes,
        trail: @trail, rows: @rows, stars: @stars, spots: @spots, place: @place, made: @made, maybe: @maybe,
        last: @last, book: @book, marked: @marked }
    end

    def step
      at = @place % 3
      @cells[at] += 5
      @halves[at % 2] += 0.25
      @flags[at % 2] = !@flags[at % 2]
      @moods[at % 2] = :glad
      @names[at % 2] = "YES"
      @mixed[at] = (at == 1 ? true : @place + 2)
      @holes[at] = @place
      @trail.shift if @trail.size == 4
      @trail << @cells[at]
      @rows[0][at % 2] += 1
      @rows[1][1] += 2
      @stars.each { |star| star.x += 2 }
      @spots[at % 2].y += 3
      @screen = @screen == @menu ? @board : @menu
      @menu.cursor += 1
      @board.square += 2
      @made.shift if @made.size == 3
      @made << Spot.new(at, @place)
      @maybe = @maybe ? nil : @cells
      @last = at == 2 ? nil : Spot.new(@place, at)
      @book[:count] += 1
      @book[:marks][at % 2] += 3
      @book[:extra] = at if at == 1
      @marked[at % 2] = @marked[at % 2] ? nil : @place
      @place += 1
    end
  end

  GAME = VBlank.game("PLAYARRAYS", consoles: %i[gba]) do
    screen :tiled
    image :drop, "K" => :black do
      <<~ART
        KKKKKKKK
        KKKKKKKK
        KKKKKKKK
        KKKKKKKK
        KKKKKKKK
        KKKKKKKK
        KKKKKKKK
        KKKKKKKK
      ART
    end
    cells = [1, 2, 3]
    rules = Rules.new(cells)
    drops = Array.new(capacity: 4)
    drops << Drop.new(10, 0) << Drop.new(20, 8)
    balls = Array.new(capacity: 4)
    balls << Ball.new(3)
    held = balls[0]
    hand = [1, 2]
    deck = [7, 8, 9]
    made = 0
    unseen = 0
    total = 0
    draw_number total, 8, 8, :white
    game_loop do
      if pressed(:a)
        rules.step
        unseen += 10
        made += 1
        drops << Drop.new(made * 30, 16) if drops.size < 4
        drops.each { |drop| drop.y += 4 }
        balls << Ball.new(made * 7) if balls.size < 4
        balls.each { |ball| ball.x += ball.speed }
        held = balls[balls.size - 1]
        hand = [made, made + 1]
      end
      if pressed(:b)
        drops.each { |drop| rules.picked = drop if drop.x == 20 }
        drops.shift
        hand = deck
        deck[0] += 1
        balls.shift
      end
      drops.delete_if { |drop| drop.x == 20 } if pressed(:right)

      total = 0
      total += 1 if rules.names[0] == "YES"
      total += 1 if rules.names[1] == "YES"
      rules.cells.each { |each| total += each }
      rules.halves.each { |each| total += each.to_i }
      rules.flags.each { |each| total += 1 if each }
      rules.moods.each { |each| total += 1 if each == :glad }
      rules.mixed.each { |each| total += 1 if each == true }
      rules.holes.each { |each| total += 1 if each.nil? }
      rules.trail.each { |each| total += each }
      rules.rows.each { |row| total += row[0] + row[1] }
      rules.stars.each { |star| total += star.x + star.y }
      rules.spots.each { |spot| total += spot.x + spot.y }
      rules.made.each { |spot| total += spot.x + spot.y }
      total += rules.maybe[0] if rules.maybe
      total += rules.last.x + rules.last.y if rules.last
      total += rules.book[:count] + rules.book[:marks][0] + rules.book[:marks][1]
      rules.marked.each { |mark| total += mark if mark }
      total += rules.screen.cursor if rules.screen == rules.menu
      total += rules.screen.square if rules.screen == rules.board
      total += rules.picked.y if rules.picked
      total += held.x + hand[0]
    end
  end
end
