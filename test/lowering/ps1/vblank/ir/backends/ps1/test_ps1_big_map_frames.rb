# frozen_string_literal: true

require "test_helper"
require "stringio"

# A big map on the PlayStation (Runtime::BigMaps) copies the cells a new view needs into video
# memory before the pass's picture is drawn from them. So every frame the console shows is one of
# the game's pictures, whole: never new cells on the old view, and never rows of the old view under
# rows of the new. Two maps are told apart here by a front one with two cells in three empty, so the
# one behind shows through it.
class TestPS1BigMapFrames < Minitest::Test
  # The frames a game is given to reach the passes asked for.
  MOST_FRAMES = 120
  PASSES_WATCHED = 16

  # A background whose cells scatter between two colors, +columns+ by +rows+; with +holes+ two in
  # three are empty, for the layer behind to show through.
  def self.scattered(columns, rows, seed:, holes: false)
    random = Random.new(seed)
    Array.new(rows) do
      Array.new(columns) { holes && random.rand(3).positive? ? " " : %w[r g].sample(random: random) }.join
    end
  end

  # A game jumping between two places 800 pixels apart every +every+ passes, walking between the
  # jumps, +layers+ big maps deep, with +sprites+ moving sprites.
  def self.jumping(every:, layers: 1, sprites: 0)
    back = scattered(200, 90, seed: 5)
    front = scattered(200, 90, seed: 9, holes: true)
    VBlank.game("BIG JUMPS", consoles: %i[ps1]) do
      screen :tiled
      %i[red green].each { |color| image(:"#{color}_tile", "#" => color) { (["#" * 8] * 8).join("\n") } }
      image(:hero_art, "#" => :yellow) { (["#" * 8] * 8).join("\n") }
      tiles :ground, "r" => :red_tile, "g" => :green_tile
      sky = background :sky, tiles: :ground, map: back
      hills = background :hills, tiles: :ground, map: front if layers == 2
      heroes = Array.new(sprites) { |i| sprite :"hero#{i}", image: :hero_art, at: [(i % 10) * 30, (i / 10) * 24] }
      pass = 0
      x = 0
      y = 0
      game_loop do
        pass += 1
        x += 3
        y += 5
        if pass % every == 0
          x = x < 400 ? 800 : 0
          y = y < 150 ? 300 : 0
        end
        heroes.each_with_index { |hero, i| hero.move_to (i % 10) * 30 + (pass % 16), (i / 10) * 24 }
        sky.scroll_to x, y
        hills.scroll_to x, y if layers == 2
      end
    end
  end

  # Each frame the console shows while it makes PASSES_WATCHED passes of +game+, held to the
  # pictures the interpreter shows: the pass it last counted, or one of the two before.
  private def assert_every_frame_whole(game)
    program = game.program(console: :ps1)
    pictures = (1..PASSES_WATCHED).map { |pass| VBlank::IR::Backends::Reference.new.run(program, frames: pass).screen.shown }
    rom = game.build_rom(console: :ps1, out: StringIO.new, err: StringIO.new, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, count_passes: true)
    torn = []
    looked_at = 0
    MOST_FRAMES.times do |frame|
      reader.step(1)
      counted = reader.passes
      break if counted >= PASSES_WATCHED
      next if counted < 3

      looked_at += 1
      torn << "frame #{frame}, pass #{counted}" unless pictures[(counted - 3)...counted].include?(reader.frame_gba)
    end

    assert_operator reader.passes, :>=, PASSES_WATCHED, "the console fell behind"
    assert_operator looked_at, :>=, PASSES_WATCHED / 2, "too few frames were looked at"
    assert_empty torn, "frames that show none of the game's pictures"
  end

  def test_a_map_jumping_now_and_then_stays_whole
    assert_every_frame_whole(self.class.jumping(every: 5))
  end

  def test_a_map_jumping_every_pass_stays_whole
    assert_every_frame_whole(self.class.jumping(every: 1))
  end

  def test_two_maps_jumping_together_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 5, layers: 2))
  end

  def test_two_maps_jumping_every_pass_under_a_crowd_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 1, layers: 2, sprites: 60))
  end
end
