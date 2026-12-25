# frozen_string_literal: true

require "stringio"

# What one of the numbers an Array starts with costs to copy in from its table (IR::StartTables),
# for each console's own cost test. A part gives its Array back its numbers on every pass
# (start_over), so the copy is made once a frame; a long Array against a short one, the two differ
# by the numbers copied and nothing else.
module StartTableCostGames
  MORE = 1000
  FEWER = 200

  Measured = Data.define(:awake_share, :passes_a_second)

  # The game for +console+ with an Array of +numbers+ numbers, each from 0 up to +under+: under 128
  # its table has a byte for each, and under 32,768 two.
  def self.game(console, numbers, under:)
    VBlank.game("STARTS #{numbers}", consoles: [console]) do
      screen :tiled
      image(:dot, "#" => :white) { (["#" * 8] * 8).join("\n") }
      sprite(:dot_sprite, at: [0, 0], facing: { right: :dot })
      part :play
      row = Array.new(numbers) { |i| (i * 7919) % under }
      at = 0
      game_loop do
        at = row[at] % 100
        row[at] = at
        start_over :play
      end
    end
  end

  def self.measure(console, numbers, under:)
    rom = game(console, numbers, under: under).build_rom(console: console, out: StringIO.new, err: StringIO.new, profile: false)
    result = rom.profile(out: StringIO.new, settle: 10, frames: 30)
    Measured.new(awake_share: 1 - result.idle_share, passes_a_second: result.fps)
  end

  # What one number costs on +console+, in the console's +frame_cycles+ a frame, and how many
  # passes a second the longer game ran: under 59, its passes took more than a frame and the
  # cost read from them is wrong.
  def self.cycles_a_number(console, frame_cycles, under:)
    more = measure(console, MORE, under: under)
    fewer = measure(console, FEWER, under: under)
    [(more.awake_share - fewer.awake_share) * frame_cycles / (MORE - FEWER), more.passes_a_second]
  end
end
