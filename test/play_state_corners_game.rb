# frozen_string_literal: true

require "vblank"

# Games whose names are easy to read wrong (VBlank::Playthroughs::KeptReader): each shape here once
# gave another value than Ruby holds, or stopped the build.
module PlayStateCornersGame
  # A square of a map, linked to its neighbours, which the game never changes.
  class Cell
    attr_accessor :left, :right, :visits

    def initialize = @visits = 0
  end

  # An object with a method that works a value out, and fields named as methods of every object.
  class Box
    attr_reader :w, :hash, :inspect

    def initialize
      @w = 3
      @h = 4
      @hash = 7
      @inspect = 9
    end

    def area = @w * @h

    def h = @h

    def grow
      @w += 1
      @h += 1
      @hash += 1
      @inspect += 1
    end
  end

  # An object the game makes as it plays.
  class Foe
    attr_accessor :pts

    def initialize(pts) = @pts = pts
  end

  # A path kept as an Array of a size the game never changes.
  class Walker
    attr_accessor :path

    def initialize = @path = [0, 0]
  end

  # A pen of one colour, which never changes, and its uses.
  class Pen
    attr_reader :color
    attr_accessor :uses

    def initialize(color)
      @color = color
      @uses = 0
    end
  end

  # What holds one pen for good.
  class Holder
    attr_reader :pen

    def initialize(pen) = @pen = pen
  end

  # A door with a test of its own field, and methods that work values out.
  class Door
    attr_reader :tries

    def initialize
      @open = false
      @tries = 0
    end

    def open? = @open

    def shut? = !@open

    def at(step) = @tries + step

    def knock
      @tries += 1
      @open = @tries > 1
    end
  end

  # A nest whose egg its own method lays, by `||=`, the first time it is asked.
  class Nest
    attr_reader :egg

    def lay
      @egg ||= Pen.new(:white)
      @egg.uses += 1
    end
  end

  # A count of the builds of a game, which the game's setup adds to. It is kept in the Ractor's own
  # storage, which a build does not put back.
  def self.count_build = Ractor.current[:play_state_builds] = Ractor.current[:play_state_builds].to_i + 1

  # A game whose setup is not the same each time it runs: it meets its two Symbols in one order in
  # one build and in the other order in the next.
  REBUILT = VBlank.game("REBUILT", consoles: %i[gba]) do
    turn = PlayStateCornersGame.count_build % 4
    moods = %i[glad calm sad angry].rotate(turn)
    mood = moods[0]
    other = moods[1]
    game_loop do
      if pressed(:a)
        mood = other
        turn += 4
      end
      draw_number turn, 8, 8, :white
    end
  end

  # A local of each of two blocks of setup, one of which never changes.
  TWICE = VBlank.game("TWICE", consoles: %i[gba]) do
    sum = 0
    [1].each do
      tick = 0
      func(:count) { tick += 1 }
    end
    [1].each do
      tick = 50
      func(:add) { sum += tick }
    end
    game_loop do
      if pressed(:a)
        call :count
        call :add
      end
      draw_number sum, 8, 8, :white
    end
  end

  # Two pens that differ only in a field that never changes.
  PENS = VBlank.game("PENS", consoles: %i[gba]) do
    left = Holder.new(Pen.new(:red))
    right = Holder.new(Pen.new(:blue))
    total = 0
    game_loop do
      if pressed(:a)
        left.pen.uses += 1
        right.pen.uses += 1
      end
      total += 1 if left.pen.color == :red
      draw_number total + left.pen.uses + right.pen.uses, 8, 8, :white
    end
  end

  # Values `||=` makes in the third pass, which Ruby holds nil for until then. The pen that takes
  # the pass's number is one the game makes as it plays; the others it can make while it builds.
  MADE = VBlank.game("MADE", consoles: %i[gba]) do
    nest = Nest.new
    seen = {}
    n = 0
    game_loop do
      n += 1
      if n > 2
        @pen ||= Pen.new(:blue)
        @pen.uses += 1
        @xs ||= [0, 0]
        @xs[0] += 1
        seen[:a] ||= [0, 0]
        seen[:a][0] += 1
        nest.lay
        @late ||= Pen.new(n)
        @late.uses += 1
      end
      draw_number n, 8, 8, :white
    end
  end

  DOORS = VBlank.game("DOORS", consoles: %i[gba]) do
    door = Door.new
    game_loop do
      door.knock if pressed(:a)
      draw_number door.at(0), 8, 8, :white
      draw_number 1, 40, 8, :white if door.shut?
    end
  end

  # A map of squares in a ring, each linked to both its neighbours, and one that is its own.
  RING = VBlank.game("RING", consoles: %i[gba]) do
    cells = Array.new(600) { Cell.new }
    cells.each_with_index do |cell, at|
      cell.left = cells[at - 1]
      cell.right = cells[(at + 1) % cells.size]
    end
    start = cells[0]
    count = 0
    game_loop do
      if pressed(:a)
        count += 1
        start.right.visits += 1
      end
      draw_number count, 8, 8, :white
    end
  end

  # Arrays all of one size, given to a place in turn.
  SIZES = VBlank.game("SIZES", consoles: %i[gba]) do
    n = 0
    last = [0, 0]
    xs = [1, 2, 3]
    parts = [0.5, 1.5]
    walker = Walker.new
    game_loop do
      if pressed(:a)
        n += 1
        last = [n, n + 1]
        xs = [4, 5, n]
        parts = [n * 0.5, 2.5]
        walker.path = [n, n + 2]
      end
      draw_number last[0] + xs[2] + parts[0].to_i + walker.path[1], 8, 8, :white
    end
  end

  # An object setup made, held by a name the game never changes and by one it does.
  GONE = VBlank.game("GONE", consoles: %i[gba], rooms: { Foe => 2 }) do
    first = Foe.new(100)
    foe = first
    n = 0
    game_loop do
      if pressed(:a)
        n += 1
        foe = Foe.new(n)
      end
      foe.pts += 10 if pressed(:b)
      draw_number foe.pts, 8, 8, :white
    end
  end

  # Names that two things have: a local and an `@` name, and a local of each of two parts.
  NAMES = VBlank.game("NAMES", consoles: %i[gba]) do
    @hp = 1
    hp = 50
    @only = 2
    shown = 0
    part :first do
      mp = 3
      func(:first) { mp += 1 }
    end
    part :second do
      mp = 100
      func(:second) { shown += mp }
    end
    game_loop do
      if pressed(:a)
        @hp += 1
        @only += 1
        call :first
        call :second
      end
      here = @hp + hp + @only
      draw_number here + shown, 8, 8, :white
    end
  end

  # Hashes with a key no name is written for: the game changes what is beside it.
  KEYS = VBlank.game("KEYS", consoles: %i[gba]) do
    pen = Pen.new(:red)
    mixed = { nil => 1, a: 2 }
    owned = { pen => 1, c: 2 }
    game_loop do
      mixed[:a] += 1
      owned[:c] += 1
      draw_number mixed[:a] + owned[:c], 8, 8, :white
    end
  end

  # Methods, fields named as methods of every object, and objects told apart.
  OBJECTS = VBlank.game("OBJECTS", consoles: %i[gba]) do
    box = Box.new
    foes = Array.new(capacity: 4)
    foes << Foe.new(1) << Foe.new(1)
    n = 1
    game_loop do
      if pressed(:a)
        n += 1
        box.grow
        foes.shift
        foes << Foe.new(n)
      end
      total = box.area + box.h + box.w
      foes.each { |foe| total += foe.pts }
      draw_number total, 8, 8, :white
    end
  end
end
