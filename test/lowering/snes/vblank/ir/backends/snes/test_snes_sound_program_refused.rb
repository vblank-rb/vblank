# frozen_string_literal: true

require "test_helper"

# A Super Nintendo game that names a sound driver on a timer, and whose sound the sound program cannot play
# (Lowering::Sound.sound_program?), is refused when the cartridge is built. The console's own player cannot
# follow a timer, so building the game on it would play other beats than the interpreter does.
class TestSNESSoundProgramRefused < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  private def chime(tempo: 125, length: 2)
    Score.new(tempo: tempo, length: length, plays_once: true, parts: [Score::Part.new(notes: [Score::Note.new(at: 0, key: :A5)])])
  end

  # A game on a driver at +rate+ wakes a second that plays one effect, and where +recorded+ a song of a recorded part.
  private def game(rate: 100, recorded: false, effects: { chime: chime })
    VBlank.game("REFUSED", consoles: %i[gba snes]) do
      enable_sound
      sound_driver interrupts_per_second: rate if rate
      fx = sound_effects :sfx, effects
      if recorded
        instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
        song(:tune) do
          tempo 450
          voice(:bells, plays: :pluck) { note :C4, :half }
        end
      end
      game_loop do
        play_song :tune if recorded
        fx.play :chime
        wait_vblank
      end
    end.program(console: :snes)
  end

  def test_a_recorded_song_on_a_timer_driver_is_not_refused_for_being_recorded
    runtime = SNES.new.build(game(recorded: true)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end

  # Late is all a dear wake is (test_snes_slow_sound_wakes.rb): a warning, not a refusal.
  def test_a_wake_too_dear_for_its_tick_builds_with_a_warning
    backend = SNES.new
    runtime = backend.build(game(rate: Rational(8000, 8))).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
    assert_equal [:snes_slow_sound_wake], backend.findings.map(&:check)
  end

  # With no driver the game is not refused: the sound program plays its recorded song on the blank's beat.
  def test_a_game_that_names_no_driver_is_not_refused
    runtime = SNES.new.build(game(rate: nil, recorded: true)).built.runtime

    assert runtime.key?(SNES::Runtime::SoundProgram::MARKS)
  end
end
