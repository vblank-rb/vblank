# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"

# Where a game plays a recording, the sound driver's wakes come from the display's interrupt, so
# masking the timer does not hold them off while a pass publishes its requests. A wake takes
# requests off the list, which moves the ones the publish is walking, so no wake may start from
# the walk over the list to its end.
class TestGBCSoundDriverPublishBesideARecording < Minitest::Test
  # A chime asked for many times a pass, so the walk over the list takes lines, after +turns+ of
  # work, so it falls on a different line each time.
  private def long_list_game(turns)
    tune = SoundMomentsGame.tune
    chime = SoundMomentsGame.chime
    pcm = ([80] * 16 + [-80] * 16) * 40
    console = VBlank::Console.described(:gbc)
    rate = Rational(console.cycles_a_second, console.cycles_a_frame) * Rational(30, 7)
    VBlank.game("LONG LIST", consoles: %i[gbc]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      effects = sound_effects :sfx, { chime: chime }
      music = songs :music, [tune]
      hum = sample :hum, pcm: pcm
      count = var(:count, 0)
      busy = var(:busy, 0)
      game_loop do
        music.play 0 if count == 1
        hum.play(loop: true) if count == 2
        if count > 4
          repeat(turns) { busy += 1 }
          repeat(24) { effects.play :chime }
        end
        count += 1
        wait_vblank
      end
    end.program(console: :gbc)
  end

  # How many times a wake started between a publish's first step and its end.
  private def wakes_inside_the_publish(program)
    rom = VBlank::IR::Backends::GBC::CheckedRun.new.build(program)
    from, wake, to = %w[rt_timer_publish_each rt_timer_wake rt_timer_publish_done].map { |name| rom.built.code.fetch(name).address }
    inside = false
    started = 0
    VBlank::Diagnostics::Emulator.with_cartridge(rom, file_name: "game.gbc") do |core|
      core.record_arrivals([from, wake, to])
      60.times do
        core.run_frame
        core.take_arrivals.each do |pc, *|
          case pc
          when from then inside = true
          when to then inside = false
          when wake then started += 1 if inside
          end
        end
      end
    end
    started
  end

  def test_no_wake_starts_while_a_pass_publishes_beside_a_recording
    0.step(600, 50) do |turns|
      assert_equal 0, wakes_inside_the_publish(long_list_game(turns)), "after #{turns} turns"
    end
  end
end
