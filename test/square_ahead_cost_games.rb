# frozen_string_literal: true

require "stringio"

# What one "is the square ahead of me free?" costs, for a console's own cost test: five walkers of
# a pool, each asking it once a pass, against the same game with the question left out. A place is
# kept in 256ths of a pixel, 0 to 65535; the step to the square ahead comes from two tables of
# signed bytes; and the square is a half word of a list the game changes, 32 to a row. The walkers
# have a picture so that their Array is a pool; a sprite so far across is off the screen.
#
# Three ways to keep the walkers (+form+): :pool asks inside the walk; :routine asks in a routine
# of the pool (`func`), as a game with many kinds of walker would; :room has no picture, and the
# Array can lose one.
module SquareAheadCostGames
  Enemy = Struct.new(:x, :y, :direction) { drawn_as :walker }
  Wanderer = Struct.new(:x, :y, :direction)

  # How many questions a pass the game asks.
  QUESTIONS = 5

  STEP_X = [0, 15, 0, -16].freeze
  STEP_Y = [-16, 0, 15, 0].freeze

  # Each walker's place in pixels, far enough from every edge that the square ahead is on the map.
  PLACES = [[40, 40], [120, 72], [72, 120], [100, 100], [24, 64]].freeze

  def self.game(console, asks: true, form: :pool)
    return routine_game(console, asks: asks) if form == :routine

    walkers_game(console, asks: asks, picture: form == :pool)
  end

  def self.walkers_game(console, asks:, picture:)
    walker = picture ? Enemy : Wanderer
    VBlank.game("SQUARE AHEAD #{asks}", consoles: [console]) do
      squares = list :squares, capacity: 1024, width: :half, full_of: 0
      screen :tiled
      image(:walker, "#" => :white) { (["#" * 8] * 8).join("\n") }
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      enemies = Array.new(capacity: 5)
      PLACES.each_with_index { |(x, y), i| enemies << walker.new(x * 256, y * 256, i & 3) }
      t = 0
      ahead_x = 0
      ahead_y = 0
      blocked = false
      game_loop do
        t = (t + 1) & 1023
        squares[t] = t & 0x0103
        enemies.each do |enemy|
          # Written in both games, so the build knows no place before the game runs.
          enemy.x = (enemy.x + 3) & 0xFFFF
          enemy.y = (enemy.y + 5) & 0xFFFF
          enemy.direction = (enemy.direction + 1) & 3
          if asks
            ahead_x = (enemy.x >> 8) + STEP_X[enemy.direction]
            ahead_y = (enemy.y >> 8) + STEP_Y[enemy.direction]
            blocked = (squares[((ahead_y >> 4) << 5) + (ahead_x >> 4)] & 0x00FF) != 0
          end
        end
        # No walker is ever taken out, and in a room of them any could be.
        enemies.delete_if { |enemy| enemy.x == 70_000 } unless picture
      end
    end
  end

  # The question in a routine of the pool, called for each walker.
  def self.routine_game(console, asks:)
    VBlank.game("SQUARE AHEAD ROUTINE #{asks}", consoles: [console]) do
      squares = list :squares, capacity: 1024, width: :half, full_of: 0
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      step_x = table :step_x, STEP_X, width: :byte
      step_y = table :step_y, STEP_Y, width: :byte
      enemies = pool :enemy, x: 0, y: 0, direction: 0, capacity: 5, widths: { x: :unsigned_half, y: :unsigned_half }
      PLACES.each_with_index { |(x, y), i| enemies.spawn(x: x * 256, y: y * 256, direction: i & 3) }
      t = 0
      ahead_x = 0
      ahead_y = 0
      blocked = false
      enemies.func(:test_ahead) do |enemy|
        ahead_x = (enemy.x >> 8) + step_x[enemy.direction]
        ahead_y = (enemy.y >> 8) + step_y[enemy.direction]
        blocked = (squares[((ahead_y >> 4) << 5) + (ahead_x >> 4)] & 0x00FF) != 0
      end
      game_loop do
        t = (t + 1) & 1023
        squares[t] = t & 0x0103
        enemies.each do |enemy|
          enemy.x = (enemy.x + 3) & 0xFFFF
          enemy.y = (enemy.y + 5) & 0xFFFF
          enemy.direction = (enemy.direction + 1) & 3
          call :test_ahead if asks
        end
      end
    end
  end

  # The share of a frame +console+ spends awake running +game+.
  def self.awake_share(console, game)
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end

  # What one question costs on +console+, in the console's +frame_cycles+ a frame.
  def self.cycles_a_question(console, frame_cycles, form: :pool)
    asked = awake_share(console, game(console, form: form))
    (asked - awake_share(console, game(console, asks: false, form: form))) * frame_cycles / QUESTIONS
  end
end
