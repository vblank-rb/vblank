# frozen_string_literal: true

require "test_helper"
require "stringio"

# Notes at a volume of nought on the Super Nintendo's sound program, on a sound driver's timer
# (SNES::Runtime::SoundProgram). Such a note is logged with its pitch and holds no voice, so another
# sound can take the voice; a swelling one still sounds, and climbs from there. A sound effect with
# `keeps_voices:` holds its voices through them, and through its rests (Reference::Player#sounds?,
# #play_effect_frame). The checked run holds the cartridge's sound log and the sound unit's
# registers to the interpreter after every pass.
class TestSNESSilentNotesOnTheSoundProgram < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score
  Part = Score::Part
  Note = Score::Note

  RATE = 100 # the driver's wakes a second, twice the effects' ticks at tempo 125

  private def note(at, key, **settings) = Note.new(at: at, key: key, length: 4, **settings)

  # A part of notes at nought between notes that sound, a note every eight ticks.
  private def every_other(key, volume: 12, **settings)
    Part.new(notes: (0...6).map { |n| note(n * 8, key, volume: n.odd? ? 0 : volume) }, **settings)
  end

  private def wobbling_tune(**settings)
    Score.new(tempo: 125, length: 48, **settings, parts: [
                every_other(:C4, vibrato: { depth: 8, speed: 1 }), every_other(:E4, duty: :quarter),
                Part.new(plays: :wave, notes: (0...6).map { |n| note(n * 8, :C3, volume: n.odd? ? 1 : 12) }),
                every_other(:C4, plays: :noise),
              ])
  end

  # An effect whose second and third notes are at nought, and which rests at its end.
  private def quiet_effect(plays, **settings)
    notes = [note(0, :A5), note(4, :B5, volume: 0), note(8, :C6, volume: 0)]
    Score.new(tempo: 125, length: 20, plays_once: true, priority: 1,
              parts: [Part.new(plays: plays, notes: notes)], **settings)
  end

  private def game(effects, tune: wobbling_tune, levels: false) = game_builder(effects, tune: tune, levels: levels).program(console: :snes)

  private def game_builder(effects, tune: wobbling_tune, levels: false)
    VBlank.game("SILENT NOTES", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: RATE
      music = songs :music, [tune]
      sfx = sound_effects :sfx, effects
      pass = 0
      game_loop do
        pass += 1
        music.play 0
        music_volume(pass < 60 ? 12 : 5) if levels
        effects.keys.each_with_index { |name, at| sfx.play name if pass % 30 == 5 + (at * 7) }
      end
    end
  end

  private def assert_agrees(program, frames: 120)
    run = SNES::CheckedRun.new.run(program, frames: frames) # raises where the two part
    assert_operator run.audio.size, :>, 100, "the game plays"
  end

  def test_a_song_and_effects_with_notes_at_nought_play_as_the_interpreter_does
    assert_agrees game({ square: quiet_effect(nil), hit: quiet_effect(:noise), bell: quiet_effect(:wave) })
  end

  def test_an_effect_that_keeps_its_voices_holds_them_through_its_quiet_and_its_rests
    effects = { square: quiet_effect(nil, keeps_voices: true), hit: quiet_effect(:noise, keeps_voices: true),
                bell: quiet_effect(:wave, keeps_voices: true) }

    assert_agrees game(effects)
  end

  # An effect ranked below the song takes a voice only where the song holds nothing: its rests, and
  # its notes at nought.
  def test_an_effect_below_the_song_takes_a_voice_at_the_songs_notes_at_nought
    effects = { square: quiet_effect(nil), hit: quiet_effect(:noise), bell: quiet_effect(:wave) }

    assert_agrees game(effects, tune: wobbling_tune(priority: 2))
  end

  # A note at nought is written to the noise and wave voices and holds neither, so a sound ranked
  # below it is written after it at the same wake: a rest, or a note.
  def test_a_lower_sound_on_a_noise_or_wave_voice_at_the_same_wake_as_a_note_at_nought
    over = ->(plays, keys) do
      notes = keys.each_with_index.filter_map { |key, at| note(at * 4, key, volume: 0) if key }
      Score.new(tempo: 125, length: 16, plays_once: true, priority: 3, parts: [Part.new(plays: plays, notes: notes)])
    end
    under = ->(plays, keys) do
      notes = keys.each_with_index.filter_map { |key, at| note(at * 4, key) if key }
      Score.new(tempo: 125, length: 16, plays_once: true, priority: 1, parts: [Part.new(plays: plays, notes: notes)])
    end
    program = VBlank.game("SAME WAKE", consoles: %i[gba snes]) do
      sound_driver interrupts_per_second: RATE
      sfx = sound_effects :sfx, { a: over.(:noise, [:C4, :E4]), b: under.(:noise, [:G4]), c: over.(:wave, [:C3, :E3]), d: under.(:wave, [:G3]) }
      pass = 0
      game_loop do
        pass += 1
        %i[a b c d].each { |name| sfx.play name } if pass % 30 == 5
      end
    end.program(console: :snes)

    SNES::CheckedRun.new.run(program, frames: 90) # raises where the two part
  end

  def test_a_square_note_at_nought_under_the_music_volume
    tune = Score.new(tempo: 125, length: 48, parts: [every_other(:C4), every_other(:E4, duty: :quarter)])

    assert_agrees game({ square: quiet_effect(nil) }, tune: tune, levels: true)
  end

  # The dearest wake of +built+ in the sound unit's cycles, from its first phase mark to its end
  # (SoundProgram.marking_phases), over +frames+.
  private def longest_wake(built, frames: 120)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases do
      built.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
    end
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      marks = Array.new(frames) { probe.step.sound_writes }.flatten
                   .select { |write| write.chip == :dsp && write.address == SNES::Runtime::SoundProgram::PHASE_MARK }
                   .map { |write| [write.sample, phases.fetch(write.value)] }
                   .reject { |_, phase| phase.to_s.start_with?("blank_") }
      wakes = marks.slice_after { |_, phase| phase == :wake_ended }.select { |wake| wake.last.last == :wake_ended }
      wakes.map { |wake| (wake.last.first - wake.first.first) * SNES::EffectWakeCost::CYCLES_A_SAMPLE }.max
    end
  end

  # A note at nought on the noise or wave voice can be written and then written over in one wake,
  # and an effect's events are each looked at for what kind they are. The build's sum of a wake
  # counts both.
  def test_the_builds_sum_of_a_wake_is_never_below_a_wake_of_notes_at_nought
    effects = { square: quiet_effect(nil, keeps_voices: true), hit: quiet_effect(:noise), bell: quiet_effect(:wave) }
    built = game_builder(effects)

    sum = SNES::EffectWakeCost.from_program(built.program(console: :snes)).wake
    measured = longest_wake(built)

    assert_operator measured, :>, 1000, "a wake was timed"
    assert_operator measured, :<=, sum
  end

  def test_a_song_that_starts_with_a_note_at_nought
    tune = Score.new(tempo: 125, length: 16, parts: [Part.new(notes: [note(0, :C4, volume: 0), note(8, :E4)]),
                                                     Part.new(plays: :noise, notes: [note(0, :C4, volume: 0)])])

    assert_agrees game({ square: quiet_effect(nil) }, tune: tune)
  end
end
