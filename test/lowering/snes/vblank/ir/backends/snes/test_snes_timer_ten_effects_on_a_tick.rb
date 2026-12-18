# frozen_string_literal: true

require "test_helper"

# A game whose sound driver keys its effects on the tick of the song's tempo, with the ticks stopped
# by silent music, and whose ten recorded effects can all be asked in one pass, plays from the sound
# program (SNES::Runtime::SoundProgram) with the effects capped at once, as a game that starts its
# effects at once is (Console::SNESKit#effects_at_once_that_fit). A wake must end before the
# next tick of the sound unit's timer (fullsnes, "SNES APU SPC700 I/O Ports", timer 0), so
# the dearest wake of ten effects asked together is the bound.
class TestSNESTimerTenEffectsOnATick < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  WAKES = Rational(8000, 96)

  private def song(joined: false, lanes: 1)
    chords = [%i[C4 E4 G4 C5], %i[E4 G4 C5 E5], %i[G3 B3 D4 G4], %i[C3 C3 G3 G3]].first(lanes)
    Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: false, priority: 5,
              parts: chords.map do |keys|
                notes = keys.each_with_index.map { |key, i| Score::Note.new(at: i * 24, key: key, length: joined ? 24 : 20) }
                Score::Part.new(plays: :pluck, notes: notes)
              end)
  end

  private def effect_named(number)
    keys = %i[C4 D4 E4 F4 G4 A4 B4 C5 D5 E5]
    Score.new(tempo: 150, ticks_per_beat: 24, length: 12, plays_once: true, cuts_own_notes: true,
              parts: [Score::Part.new(plays: :click, notes: [Score::Note.new(at: 0, key: keys[number], length: 4),
                                                             Score::Note.new(at: 6, key: keys[(number + 3) % 10], length: 4)])])
  end

  private def game(chip: false, count: 10, joined: false, lanes: 1, **habits)
    tune = song(joined: joined, lanes: lanes)
    effects = (0...count).to_h { |number| [:"e#{number}", effect_named(number)] }
    VBlank.game("TEN EFFECTS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES, **habits)
      shape = chip ? VBlank::Audio::SNESEnvelope.new(adsr1: 0xCF, adsr2: 0xAD, gain: 0xB4) : nil
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4, envelope: shape
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4, envelope: shape
      fx = sound_effects :sfx, effects
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 2
        music_volume 60 if count == 30
        effects.each_key { |name| fx.play name } if count == 100 || count == 400
        count = count + 1
        wait_vblank
      end
    end.program(console: :snes)
  end

  private def habits = { effects_tempo: :song, effects_start: :on_next_tick, silent_music_stops_ticks: true, tick_count_at_song_start: 0 }

  def test_ten_effects_keyed_on_a_tick_play_from_the_sound_program
    program = game(**habits)

    assert SNES::Lowering::Sound.sound_program?(program), "the sound program plays it"
    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"
  end

  def test_the_cartridge_agrees_with_the_interpreter_with_ten_effects_asked_together
    run = SNES::CheckedRun.new.run(game(**habits), frames: 700)

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 4
  end

  # Four recorded lanes with the chip's own envelope bytes, a chord changing as the last one ends.
  # The run is played over the wake bound so that the registers are read.
  def test_chip_envelope_notes_agree_with_the_interpreter
    run = SNES::EffectWakeCost.passing_over do
      SNES::CheckedRun.new.run(game(chip: true, count: 2, joined: true, lanes: 4, **habits), frames: 700)
    end

    assert_operator run.audio.count { |entry| entry.first == :sound_effect }, :>=, 4
  end
end
