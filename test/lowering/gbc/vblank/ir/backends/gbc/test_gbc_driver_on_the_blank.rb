# frozen_string_literal: true

require "test_helper"

# A sound driver that wakes once a frame is woken by the blank (IR::SoundTimeline#driver_on_blank?),
# so its cartridge holds no timer's routines, and the checked run holds it to the interpreter.
class TestGBCDriverOnTheBlank < Minitest::Test
  GBC = VBlank::IR::Backends::GBC
  Score = VBlank::Audio::Score

  CONSOLE = VBlank::Console.described(:gbc)
  RATE = Rational(CONSOLE.cycles_a_second, CONSOLE.cycles_a_frame)

  # The routines that arm a timer, count to a wake's place and stamp a pass again.
  TIMER_ROUTINES = %w[rt_timer_start_unless_on rt_timer_alarm rt_timer_arm rt_timer_next rt_timer_restamp
                      rt_timer_run_waiting rt_timer_run_held_for_blank].freeze

  private def score(notes, **settings) = Score.new(tempo: RATE, ticks_per_beat: 60, parts: [Score::Part.new(notes: notes)], **settings)

  private def tune = score(%i[C4 E4 G4 C5].each_with_index.map { |key, at| Score::Note.new(at: at * 4, key: key, length: 3) }, length: 16)

  private def chime = score([Score::Note.new(at: 0, key: :A5, length: 5)], plays_once: true)

  # A song, a chime, a pass of several frames and a row the display's interrupt bends, so the
  # blank's wake runs both in the wait and in the middle of a pass, with a bent row due while it
  # does.
  private def game
    music = [tune]
    hit = chime
    VBlank.game("ON THE BLANK", consoles: %i[gbc]) do
      screen :tiled
      image :bar, "." => :black, "#" => :red do
        (["##......"] * 8).join("\n")
      end
      tiles :stripes, "#" => :bar
      water = background :water, tiles: :stripes, map: Array.new(20) { "#" * 30 }
      sound_driver interrupts_per_second: RATE
      enable_sound
      tunes = songs :music, music
      effects = sound_effects :sfx, { chime: hit }
      passes = var :passes, 0
      busy = var :busy, 0
      water.scroll_each_row { |row| row & 7 }
      game_loop do
        tunes.play 0 if passes == 2
        effects.play :chime if passes == 9
        effects.play :chime if passes == 21
        repeat(3000) { busy = busy + 1 } if passes == 20
        stop_music if passes == 34
        passes = passes + 1
      end
    end.program(console: :gbc)
  end

  def test_the_cartridge_holds_no_timer_and_keeps_to_the_interpreter
    rom = GBC::CheckedRun.new.build(game)

    assert_empty TIMER_ROUTINES.select { |name| rom.built.code.key?(name) }
    assert rom.built.code.key?("rt_timer_wake"), "the driver's own wake"

    run = GBC::CheckedRun.new
    run.run(game, frames: 60) # raises where the cartridge and the interpreter part
    assert_includes run.sound_arrivals.map(&:kind), :wake
  end
end
