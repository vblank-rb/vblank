# frozen_string_literal: true

require "test_helper"
require "stringio"

# A big map on the Sega Genesis (Runtime::BigMaps) puts its new view and the scroll on the screen
# together. So every frame the console shows is one of the game's pictures, whole: never new cells
# on the old view, and never rows of the old view under rows of the new. Two maps are told apart
# here by a front one with two cells in three empty, so the one behind shows through it.
#
# A big sprite changing picture has its new one copied into video memory in the same gap between
# frames (Lowering::PoseRooms). The gap cannot take that and two new views, so a jump with such a
# sprite is shown a frame late.
class TestGenesisBigMapFrames < Minitest::Test
  # The frames a game is given to reach the passes asked for.
  MOST_FRAMES = 240
  PASSES_WATCHED = 20

  # A recording of a square wave, looping, so a game has one playing.
  WAVE = (([100] * 15) + ([-100] * 15)).freeze

  # A background whose cells scatter between two colors, +columns+ by +rows+; with +holes+ two in
  # three are empty, for the layer behind to show through.
  def self.scattered(columns, rows, seed:, holes: false)
    random = Random.new(seed)
    Array.new(rows) do
      Array.new(columns) { holes && random.rand(3).positive? ? " " : %w[r g].sample(random: random) }.join
    end
  end

  # A 64x64 picture of dots scattered between yellow and white, a different one for each +seed+.
  def self.dotted(seed)
    random = Random.new(seed)
    (["#" * 64] * 64).map { |row| row.each_char.map { random.rand(2).zero? ? "#" : "." }.join }.join("\n")
  end

  # A game jumping between two places 800 pixels apart every +every+ passes, +layers+ big maps
  # deep, with +sprites+ moving sprites, +sounding+ a looping recording. +heroes+ 64x64 sprites
  # show a new one of 30 pictures every +rate+ passes, too many pictures for video memory, so each
  # is copied in as it is shown.
  def self.jumping(every:, layers:, sounding:, sprites: 0, heroes: 0, rate: 1)
    back = scattered(200, 90, seed: 5)
    front = scattered(200, 90, seed: 9, holes: true)
    walk = Array.new(heroes.zero? ? 0 : 30) { |i| [:"walk#{i}", dotted(100 + i)] }
    VBlank.game("BIG JUMPS", consoles: %i[genesis]) do
      screen :tiled
      %i[red green blue].each { |color| image(:"#{color}_tile", "#" => color) { (["#" * 8] * 8).join("\n") } }
      image(:hero_art, "#" => :yellow) { (["#" * 8] * 8).join("\n") }
      walk.each { |name, art| image(name, "#" => :yellow, "." => :white) { art } }
      tiles :ground, "r" => :red_tile, "g" => :green_tile
      sky = background :sky, tiles: :ground, map: back
      hills = background :hills, tiles: :ground, map: front if layers == 2
      crowd = Array.new(sprites) { |i| sprite :"hero#{i}", image: :hero_art, at: [(i % 10) * 30, (i / 10) * 24] }
      heroes.times { |i| sprite :"walker#{i}", frames: walk.map(&:first), rate: rate, at: [20 + (i * 96), 8] }
      sample(:clip, pcm: WAVE, rate: 13_000).play(loop: true) if sounding
      pass = 0
      x = 0
      y = 0
      game_loop do
        pass += 1
        if pass % every == 0
          x = x == 0 ? 800 : 0
          y = y == 0 ? 300 : 0
        end
        crowd.each_with_index { |one, i| one.move_to (i % 10) * 30 + (pass % 16), (i / 10) * 24 }
        sky.scroll_to x, y
        hills.scroll_to x, y if layers == 2
      end
    end
  end

  # Each frame the console shows while it makes +passes+ passes of +game+, held to the pictures the
  # interpreter shows: the pass it last counted, or the one before. A view that goes on a frame
  # behind its sprites, or a pass behind its count, shows neither. The console must make the passes
  # in +most_frames+ frames, so a picture held back for a frame is held back no more often than the
  # game needs.
  private def assert_every_frame_whole(game, passes: PASSES_WATCHED, most_frames: MOST_FRAMES)
    program = game.program(console: :genesis)
    pictures = (1..passes).map { |pass| VBlank::IR::Backends::Reference.new.run(program, frames: pass).screen.shown }
    rom = game.build_rom(console: :genesis, out: StringIO.new, err: StringIO.new, profile: false)
    reader = VBlank::Diagnostics::Verifier.new(rom, frames: 1, count_passes: true)
    torn = []
    frames = 0
    MOST_FRAMES.times do |frame|
      reader.step(1)
      frames = frame + 1
      counted = reader.passes
      break if counted >= passes
      next if counted < 3

      shown = reader.frame_gba
      torn << "frame #{frame}, pass #{counted}" unless pictures[(counted - 2)...counted].include?(shown)
    end

    assert_operator reader.passes, :>=, passes, "the console fell behind"
    assert_empty torn, "frames that show none of the game's pictures"
    assert_operator frames, :<=, most_frames, "the passes took too many frames"
  end

  def test_two_maps_jumping_together_under_a_recording_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 2, sounding: true), most_frames: PASSES_WATCHED + 6)
  end

  def test_two_maps_jumping_together_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 2, sounding: false), most_frames: PASSES_WATCHED + 6)
  end

  def test_two_maps_jumping_every_pass_under_a_recording_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 1, layers: 2, sounding: true))
  end

  def test_two_maps_jumping_every_pass_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 1, layers: 2, sounding: false), most_frames: PASSES_WATCHED + 6)
  end

  def test_a_crowd_over_two_jumping_maps_under_a_recording_stays_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 2, sounding: true, sprites: 30))
  end

  def test_a_crowd_over_a_jumping_map_stays_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 1, sounding: false, sprites: 60))
  end

  def test_two_maps_jumping_under_a_hero_changing_picture_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 2, sounding: false, heroes: 1), most_frames: PASSES_WATCHED + 8)
  end

  def test_two_maps_jumping_under_three_heroes_changing_picture_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 2, sounding: false, heroes: 3), most_frames: PASSES_WATCHED + 8)
  end

  def test_a_map_jumping_under_three_heroes_changing_picture_stays_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 1, sounding: false, heroes: 3), most_frames: PASSES_WATCHED + 8)
  end

  # Two heroes, not three: three changing picture beside a recording are more than a gap moves
  # with or without a big map.
  def test_two_maps_jumping_under_two_heroes_and_a_recording_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 2, sounding: true, heroes: 2), most_frames: PASSES_WATCHED + 9)
  end

  # The pictures stay the same for some passes after a jump, with nothing to copy.
  def test_two_maps_jumping_under_three_heroes_changing_picture_at_times_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 2, sounding: false, heroes: 3, rate: 3), most_frames: PASSES_WATCHED + 8)
  end

  # Jumps one straight after another, each late.
  def test_two_maps_jumping_every_pass_under_three_heroes_stay_whole
    assert_every_frame_whole(self.class.jumping(every: 1, layers: 2, sounding: false, heroes: 3), most_frames: (PASSES_WATCHED * 3) + 4)
  end

  # One map's view and one hero's picture go in one gap, so no jump is late.
  def test_a_map_jumping_under_one_hero_changing_picture_is_not_late
    assert_every_frame_whole(self.class.jumping(every: 6, layers: 1, sounding: false, heroes: 1), most_frames: PASSES_WATCHED + 3)
  end
end
