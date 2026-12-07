# frozen_string_literal: true

require "stringio"

# What a pass of work on numbers the build proves small costs, for each console's own cost test, against
# the same pass on numbers declared with a width (`var :g, 0, width: :half`). Each pass works the
# four shapes the proof reads from plain Ruby (Backends::GuardedSteps): a count reset by the test
# after it, a step under a test, a number clamped after its step, and a place turned round at walls.
module ProvenNumberCostGames
  # The game for +console+, with the numbers plain or, with +declared+, kept in a half each by `var`.
  def self.game(console, declared: false)
    declared ? declared_game(console) : plain_game(console)
  end

  def self.plain_game(console)
    VBlank.game("PROVEN PLAIN", consoles: [console]) do
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      count = 0
      stepped = 0
      clamped = 0
      pos = 100
      speed = 3
      step = 0
      game_loop do
        step = (step + 5) & 15
        count += 1
        count = 0 if count > 200
        stepped += 1 if stepped < 50
        stepped = 0 if step == 0
        clamped += step
        clamped = clamped.clamp(0, 100)
        pos += speed
        speed = -speed if pos > 230 || pos < 10
      end
    end
  end

  def self.declared_game(console)
    VBlank.game("PROVEN DECLARED", consoles: [console]) do
      screen :tiled
      image(:floor, "#" => :blue) { (["#" * 8] * 8).join("\n") }
      tiles :set, "#" => :floor
      background :field, tiles: :set, map: Array.new(28) { "#" * 32 }
      count = var :count, 0, width: :half
      stepped = var :stepped, 0, width: :half
      clamped = var :clamped, 0, width: :half
      pos = var :pos, 100, width: :half
      speed = var :speed, 3, width: :half
      step = 0
      game_loop do
        step = (step + 5) & 15
        count += 1
        count = 0 if count > 200
        stepped += 1 if stepped < 50
        stepped = 0 if step == 0
        clamped += step
        clamped = clamped.clamp(0, 100)
        pos += speed
        speed = -speed if pos > 230 || pos < 10
      end
    end
  end

  # The share of a frame +console+ spends awake running +game+.
  def self.awake_share(console, game)
    rom = game.build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 10, frames: 30).idle_share
  end

  # What a pass of the game costs on +console+, in the console's +frame_cycles+ a frame.
  def self.cycles_a_pass(console, frame_cycles, declared:)
    awake_share(console, game(console, declared: declared)) * frame_cycles
  end
end
