# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# A game with rows bent by scroll_each_row, a tune on the sound driver's timer and a chime asked for
# every few dozen passes. Each bent row is scrolled by the display's interrupt as the line before it
# ends, so whatever the sound code does between two lines must not hold that interrupt off past
# the line's start. Every pass is held to the interpreter's picture (GBC::CheckedRun).
class TestGBCSoundDriverTimerBentRows < Minitest::Test
  Game = SoundMomentsGame

  # A chime asked for each 37 passes: the pass that asks ends at a line a little different from the
  # one before it, so over a few hundred passes it ends at every part of the screen.
  private def chiming_bent_game(every: 37, recording: false)
    tune = Game.tune
    chime = Game.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    solid = Minitest::Test::SOLID_TILE
    VBlank.game("BENT CHIME", consoles: %i[gbc]) do
      screen :tiled
      image :stripe, "." => :transparent, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      image(:green_art, "#" => :green) { solid }
      tiles :stripes, "#" => :stripe
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: SoundMomentsGame::WAKES
      enable_sound
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm if recording
      water.scroll_each_row { |row| row & 7 }
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if recording && count == 3
        effects.play :chime if count % every == 5 % every
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # How many rows' interrupts were taken while rt_timer_restamp walked the list, over +frames+.
  private def rows_taken_in_restamp(program, frames: 200)
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(program)
    walk = %w[rt_timer_restamp_each rt_timer_restamp_done].map { |name| rom.built.code.fetch(name).address }
    row = VBlank::Console::GBCHardware::STAT_VECTOR
    inside = false
    taken = 0
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gbc") do |core|
      core.record_arrivals(walk + [row])
      frames.times do
        core.run_frame
        core.take_arrivals.each do |arrival|
          inside = arrival.first == walk.first unless arrival.first == row
          taken += 1 if inside && arrival.first == row
        end
      end
    end
    taken
  end

  # The blank's wait can end with the screen's first lines being drawn, and the requests are
  # stamped again then: the rows' interrupts are taken while that walk goes on. A chime asked for
  # by every pass puts a request on the list each time.
  def test_a_rows_interrupt_is_taken_while_requests_are_restamped
    assert_operator rows_taken_in_restamp(chiming_bent_game(every: 1)), :>, 0
  end

  # ...and where a recording has the timer and the wakes come on the display's interrupt too.
  def test_a_rows_interrupt_is_taken_while_requests_are_restamped_beside_a_recording
    assert_operator rows_taken_in_restamp(chiming_bent_game(every: 1, recording: true)), :>, 0
  end

  def test_every_pass_of_a_bent_game_with_a_timer_tune_and_a_chime
    VBlank::IR::Backends::GBC::CheckedRun.new.run(chiming_bent_game, frames: 300) # raises where the two part
  end
end
