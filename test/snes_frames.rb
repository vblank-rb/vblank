# frozen_string_literal: true

require "stringio"

# Every frame a Super Nintendo cartridge shows, held to the pictures the interpreter shows. A change
# too long for one blank may reach the screen late, with the old picture up until then, so a frame
# is right when it is one of the game's pictures, whole, and how many passes late it is, is counted.
# Never new cells on the old view, and never a picture that lost a copy because the blank ended
# under it.
module SNESFrames
  # The frames a game is given to reach the passes asked for.
  MOST_FRAMES = 400

  # Every frame the console shows while it makes +passes+ passes of +game+ is the picture of the
  # pass last counted or of the one before, which is the console's own lag, and no more than
  # +late_frames+ frames are of the one before: a change that takes longer to arrive shows the old
  # picture for more of them.
  private def assert_every_frame_whole(game, passes:, late_frames:)
    program = game.program(console: :snes)
    pictures = (1..passes).map { |pass| VBlank::IR::Backends::Reference.new.run(program, frames: pass).screen.shown }
    VBlank::Diagnostics::Emulator.load_snes!
    rom = game.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, count_passes: true)
    late = Hash.new(0)
    torn = []
    MOST_FRAMES.times do |frame|
      reader.step(1)
      counted = reader.passes
      break if counted >= passes
      next if counted < 2

      shown = reader.frame_gba
      behind = [0, 1].find { |passes_late| pictures[counted - 1 - passes_late] == shown }
      behind ? late[behind] += 1 : torn << "frame #{frame}, pass #{counted}"
    end
    assert_operator reader.passes, :>=, passes, "the console fell behind"
    assert_empty torn, "frames that show none of the game's pictures"
    assert_operator late[1], :<=, late_frames, "frames a pass late"
  end

  # A background whose cells scatter between two colors, +columns+ by +rows+; with +holes+ two in
  # three are empty, for the layer behind to show through.
  def self.scattered(columns, rows, seed:, holes: false)
    random = Random.new(seed)
    Array.new(rows) do
      Array.new(columns) { holes && random.rand(3).positive? ? " " : %w[r g].sample(random: random) }.join
    end
  end

  def self.tileset(builder)
    builder.instance_eval do
      %i[red green blue white].each do |color|
        image(:"#{color}_tile", "#" => color) { (["#" * 8] * 8).join("\n") }
      end
      tiles :ground, "r" => :red_tile, "g" => :green_tile, "b" => :blue_tile, "w" => :white_tile
    end
  end
end
