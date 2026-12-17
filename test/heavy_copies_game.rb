# frozen_string_literal: true

require "sound_moments_game"

# A game whose blank copies are as heavy as the build lets a pass a frame long be, beside music on
# the sound driver's timer. Every pass it:
# * gives +CELLS+ background cells the other of two tiles, which the blank writes
#   (Runtime::Picture, rt_picture_cells),
# * moves all forty sprites the console's sprite table holds (Pan Docs, "OAM": 40 entries), and
# * changes a tint, so the colours are copied.
#
# 28 cells is as heavy as the copies get here: a pass of more keeps the game from a frame a pass.
module HeavyCopiesGame
  CELLS = 28
  SPRITES = 40

  # The music: a note on every tick of four voices, the noise voice's among them.
  def self.tune
    score = VBlank::Audio::Score
    notes = ->(key) { (0...32).map { |at| score::Note.new(at: at, key: key, length: 1) } }
    score.new(tempo: 125, ticks_per_beat: 24, length: 32,
              parts: [score::Part.new(notes: notes.(:C4)), score::Part.new(notes: notes.(:E4)),
                      score::Part.new(plays: :wave, notes: notes.(:G3)), score::Part.new(plays: :noise, notes: notes.(:A5))])
  end

  def self.game(wakes: SoundMomentsGame::WAKES, cells: CELLS, sprites: SPRITES)
    tune = self.tune
    VBlank.game("HEAVY COPIES", consoles: %i[gbc]) do
      screen :tiled
      image(:dark, "#" => :blue, "." => :black) { (["##..##.."] * 8).join("\n") }
      image(:light, "#" => :yellow, "." => :red) { (["#..##..#"] * 8).join("\n") }
      image(:ball, "#" => :white) { Minitest::Test::SOLID_TILE }
      tiles :set, "a" => :dark, "b" => :light
      world = background :world, tiles: :set, map: Array.new(32) { "a" * 32 }
      balls = Array.new(sprites) { |n| sprite :ball, at: [(n % 20) * 8, (n / 20) * 8] }
      enable_sound
      sound_driver interrupts_per_second: wakes
      music = songs :music, [tune]
      music.play 0
      phase = var :phase, 0
      count = var :count, 0
      game_loop do
        cells.times { |n| world.set_tile n % 20, n / 20, phase }
        balls.each { |ball| ball.x = (count + ball.x) & 127 }
        tint :blue, (count & 7) * 10
        phase = 1 - phase
        count = count + 1
      end
    end
  end
end
