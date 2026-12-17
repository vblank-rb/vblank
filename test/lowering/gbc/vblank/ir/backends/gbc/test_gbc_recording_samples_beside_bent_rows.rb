# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A recording that loops, a tune and a chime in a game that bends its rows, on the sound driver's
# timer. The recording's samples come from the timer, a little more than once a line, and each is
# one interrupt: a sample whose interrupt waits longer than the one after it is lost, and the
# recording then comes round to its start later than the interpreter's does, which the sound log
# shows.
#
# The fault was in a line's interrupt. With a wake due, each line's interrupt asked for the wake
# check, and the check left again at once because a sample was running, which had shut the timer's
# interrupt out and let the display's alone in. But saving the registers and taking what waited cost
# most of a line, every line, and left the sample too little of the processor to finish: it took
# three lines, and the samples that came meanwhile were lost.
class TestGBCRecordingSamplesBesideBentRows < Minitest::Test
  Game = SoundMomentsGame

  PASSES = 60

  # The tune, chime and recording over a background, bent a row at a time or not.
  private def game(bent:)
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("BENT TUNE HUM", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: Game::WAKES
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      water.scroll_each_row { |row| row & 7 } if bent
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if count == 3
        effects.play :chime if count == 5
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # How many samples of the recording were taken in each frame after the first ten, from the
  # emulator: each is one arrival at the routine the timer's interrupt runs.
  private def samples_each_frame(program)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program)
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      core.record_arrivals([cartridge.built.code.fetch("rt_clip_tick").address])
      counts = Array.new(PASSES) do
        core.run_frame
        core.take_arrivals.size
      end
      core.destroy
      counts.drop(10)
    end
  end

  def test_no_sample_of_a_looping_recording_is_lost_beside_bent_rows
    plain = samples_each_frame(game(bent: false))
    bent = samples_each_frame(game(bent: true))
    assert_equal [plain.min], bent.uniq, "every frame takes as many samples as the game with no bent rows"
  end
end
