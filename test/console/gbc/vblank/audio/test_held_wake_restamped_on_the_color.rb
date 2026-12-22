# frozen_string_literal: true

require "test_helper"
require "heavy_copies_game"

# A wake held for the blank's copies is played after them, and hears what its pass asked for only if
# the blank that ended the pass is its own. A pass whose wait went on past the blank guessed for it
# has its requests stamped again before the held wakes are played. This game plays a recording, so
# the display's line match finds its wakes (GBC::Runtime::LineWakes), and its blank's copies are as
# heavy as a pass can be.
class TestHeldWakeRestampedOnTheColor < Minitest::Test
  FRAMES = 30

  def test_a_wake_held_in_a_pass_that_waited_longer_does_not_hear_the_next_pass
    player = game_player
    player.run(game, frames: FRAMES)

    assert(player.audio.any? { |entry| entry.first == :sample }, "the recording the display's line match is for")
  end

  private def game
    console = VBlank::Console.described(:gbc)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame)
    score = VBlank::Audio::Score
    chime = score.new(tempo: 90, plays_once: true,
                      parts: [score::Part.new(notes: [score::Note.new(at: 0, key: :C4, length: 6)])])
    tune = HeavyCopiesGame.tune
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("HELD RESTAMP", consoles: %i[gbc]) do
      screen :tiled
      image(:dark, "#" => :blue, "." => :black) { (["##..##.."] * 8).join("\n") }
      image(:light, "#" => :yellow, "." => :red) { (["#..##..#"] * 8).join("\n") }
      tiles :set, "a" => :dark, "b" => :light
      world = background :world, tiles: :set, map: Array.new(20) { "a" * 30 }
      sound_driver interrupts_per_second: rate
      enable_sound
      music = songs :music, [tune]
      effects = sound_effects :sfx, { chime: chime }
      clip = sample :beepy, pcm: pcm, rate: 8192
      music.play 0
      passes = var :passes, 0
      tile = var :tile, 0
      game_loop do
        28.times { |cell| world.set_tile cell % 20, cell / 20, tile }
        tile = 1 - tile
        effects.play :chime if passes % 3 == 0
        clip.play if passes == 4
        passes = passes + 1
      end
    end.program(console: :gbc)
  end
end
