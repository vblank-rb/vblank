# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A recording started in a game that bends its rows, on the sound driver's timer. The emulator plays
# a game the same every time, so the run is held to the interpreter over the first few passes only,
# and a busy loop of a chosen length before the recording is started moves the start to the line
# where the fault is (the lengths below were found by trying each).
#
# One fault is in the last drawn line. Its bent-row interrupt asked for a wake check at the line's
# end, and the check was still running as the blank began: the blank's interrupt came inside it, and
# the game, which makes the blank's copies, got the processor only many lines later, with the first
# rows of the next frame already drawn.
#
# Starting a recording ends with a read of the interrupt flags and a write of them back with the
# timer's bit cleared. The display asks for a bent row's interrupt as it ends drawing a line, and a
# request that comes between that read and write is written over: the row's scroll is never set and
# the row is drawn with the one before's. In this game the third pass starts the recording at the
# line the display ends drawing as that read and write run.
class TestGBCRecordingStartedBesideBentRows < Minitest::Test
  Game = SoundMomentsGame

  PASSES = 8

  private def bent_game(spin)
    tune = Game.tune
    pcm = ([80] * 16 + [-80] * 16) * 40
    VBlank.game("BENT HUM", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: Game::WAKES
      enable_sound
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      sink = var(:sink, 0)
      game_loop do
        music.play 0 if count == 1
        if count == 3
          repeat(spin) { sink += 1 }
          hum.play(loop: true)
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  def test_a_recording_started_at_one_line_does_not_lose_a_rows_scroll
    VBlank::IR::Backends::GBC::CheckedRun.new.run(bent_game(46), frames: PASSES)
  end

  def test_a_recording_started_at_another_line_does_not_lose_a_rows_scroll
    VBlank::IR::Backends::GBC::CheckedRun.new.run(bent_game(69), frames: PASSES)
  end

  def test_a_wake_check_does_not_start_at_the_last_drawn_lines_end
    [129, 130].each do |spin|
      VBlank::IR::Backends::GBC::CheckedRun.new.run(bent_game(spin), frames: PASSES)
    end
  end
end
