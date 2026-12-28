# frozen_string_literal: true

require "stringio"

# What looking at a spot, a step of a circle, a frame of a glide and a reading of the heading or of
# the upright facing cost, for each console's cost test: a game that runs the one against the same
# game running none, as the share of a frame each spends awake. A look, a step of a circle and a
# reading run eight times a pass; a glide steps once a frame by itself, on a glide too long to end.
# The upright facing is read by a level viewer, and by one turned while tipped, which has its
# heading worked out.
module ViewerViewsCostGames
  # How many times a frame each runs.
  TIMES_A_FRAME = { look: 8, orbit: 8, glide_step: 1, heading: 8, upright: 8,
                     upright_tipped: 8 }.freeze

  def self.game(console, operation)
    VBlank.game("VIEWS #{operation}", consoles: [console]) do
      eye = viewer :eye, at: [0.0, 6.0, -7.0]
      t = 0
      x = 0.0
      eye.glide_to [0.0, 6.0, 7.0], looking_at: [0.0, 0.0, 0.0], frames: 1_000_000 if operation == :glide_step
      if operation == :upright_tipped
        eye.turn :down, by: 30
        eye.turn :right, by: 50
      end
      game_loop do
        t = (t + 1) & 31
        case operation
        when :look then repeat(8) { eye.look_at [t, 0, 0] }
        when :orbit then repeat(8) { eye.orbit :left, around: [0.0, 0.0, 0.0], by: 1 }
        when :heading then repeat(8) { x = eye.heading }
        when :upright, :upright_tipped then repeat(8) { x = eye.upright_facing[:right][0] }
        end
        x = eye.spot[0]
      end
    end
  end

  # The share of a frame +console+ spends awake running +operation+'s game.
  def self.awake_share(console, operation)
    rom = game(console, operation).build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    1 - rom.profile(out: StringIO.new, settle: 40, frames: 120).idle_share
  end

  # What one run of +operation+ costs on +console+, in the console's +frame_cycles+ a frame.
  def self.cycles_each(console, operation, frame_cycles)
    (awake_share(console, operation) - awake_share(console, :none)) * frame_cycles / TIMES_A_FRAME.fetch(operation)
  end
end
