# frozen_string_literal: true

require "test_helper"
require "stringio"

# The bound on a wake of a game with recorded effects capped at one running (EffectWakeCost,
# `at_once:`), held to bsnes. The sound program takes a turn for every effect with a recorded part
# in each wake (SoundProgram#emit_effect_lanes), whether the effect is asked, sounding or neither,
# so a capped game's wake costs the idle turns of the effects not running too.
class TestSNESCappedEffectsWakeBound < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  WAKES = Rational(8000, 96) # timer 0 at a divider of 96 (fullsnes, "SNES APU Timers")
  CYCLES_A_SAMPLE = SNES::EffectWakeCost::CYCLES_A_SAMPLE
  MARK_CYCLES = 10 # a phase mark's own two instructions, counted in each span they end

  private def song(lanes)
    chords = [%i[C4 E4 G4 C5], %i[E4 G4 C5 E5], %i[G3 B3 D4 G4], %i[C3 C3 G3 G3]].first(lanes)
    chords = [%i[C4 E4 G4 C5]] if lanes.zero? # a song of one square, no lane
    Score.new(tempo: 120, ticks_per_beat: 24, length: 96, plays_once: false, priority: 5,
              parts: chords.map do |keys|
                notes = keys.each_with_index.map { |key, i| Score::Note.new(at: i * 24, key: key, length: 20) }
                Score::Part.new(plays: lanes.zero? ? nil : :pluck, notes: notes)
              end)
  end

  private def effect_named(number)
    keys = %i[C4 D4 E4 F4 G4 A4 B4 C5 D5 E5]
    Score.new(tempo: 150, ticks_per_beat: 24, length: 12, plays_once: true, cuts_own_notes: true,
              parts: [Score::Part.new(plays: :click, notes: [Score::Note.new(at: 0, key: keys[number], length: 4),
                                                             Score::Note.new(at: 6, key: keys[(number + 3) % 10], length: 4)])])
  end

  # Ten recorded effects over a song of +lanes+ recorded lanes at a music volume, on the sound
  # unit's timer, with no more than +at_once+ effects running at a time. +asked+ names the pass the
  # effects are all asked on, or none.
  private def game(lanes: 2, at_once: 1, asked: nil)
    tune = song(lanes)
    effects = (0...10).to_h { |number| [:"e#{number}", effect_named(number)] }
    VBlank.game("CAPPED EFFECTS", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES, effects_at_once: at_once, effects_tempo: :song,
                   effects_start: :on_next_tick, silent_music_stops_ticks: true)
      instrument :pluck, pcm: [50, -50] * 400, rate: 8000, note: :C4
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
      fx = sound_effects :sfx, effects
      music = songs :music, [tune]
      count = var(:count, 0)
      game_loop do
        music.play 0 if count == 2
        music_volume 60 if count == 30
        effects.each_key { |name| fx.play name } if asked && count == asked
        count = count + 1
        wait_vblank
      end
    end
  end

  # Each wake of +builder+'s game over +frames+ frames: its phase marks, as [sample, phase], in
  # order, from the first to the wake's end. The sound program is built with its phase marks
  # (SoundProgram.marking_phases) and played whatever the bound says. A blank's own work between
  # wakes is left out.
  private def wake_marks(builder, frames:)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases do
      SNES::EffectWakeCost.passing_over do
        builder.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
      end
    end
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      marks = Array.new(frames) { probe.step.sound_writes }.flatten
                   .select { |write| write.chip == :dsp && write.address == SNES::Runtime::SoundProgram::PHASE_MARK }
                   .map { |write| [write.sample, phases.fetch(write.value)] }
                   .reject { |_, phase| phase.to_s.start_with?("blank_") }
      marks.slice_after { |_, phase| phase == :wake_ended }.select { |wake| wake.last.last == :wake_ended }
    end
  end

  # Each wake of +builder+'s game in cycles from its first phase mark to the wake's end, the mark's
  # own cost taken off.
  private def wake_lengths(builder, frames:)
    wake_marks(builder, frames: frames).map { |wake| ((wake.last.first - wake.first.first) * CYCLES_A_SAMPLE) - MARK_CYCLES }
  end

  # A capped wake plays one effect at most, but every effect with a recorded part takes its turn in
  # the lanes' frame (idle, for those not running), so the effects' turns are in the sum even where
  # none runs: the cap leaves out what an effect plays, and not its turn. Held to bsnes: the dearest
  # turn of an effect with nothing to do, from its mark to the next effect's, nine times over, for
  # the nine a cap of one leaves out.
  def test_the_turns_of_effects_not_running_are_in_a_capped_games_lanes_frame
    cost = SNES::EffectWakeCost
    sums = cost.from_program(game(lanes: 1).program(console: :snes))
    idle = wake_marks(game(lanes: 1), frames: 300).flat_map do |marks|
      marks.each_cons(2).filter_map do |(at, phase), (later, after)|
        ((later - at) * CYCLES_A_SAMPLE) - MARK_CYCLES if phase == :lane_effect && after == :lane_effect
      end
    end

    idle = idle.select { |spent| spent < 100 } # a turn that also takes the song's lanes past a wake with no tick is longer
    assert_operator idle.max, :>=, 80, "an idle turn was timed"
    assert_operator 9 * idle.max, :<=, sums.effect_lanes_cycles([]), "nine effects' turns, one running, in cycles"
  end

  # No effect is asked, so no effect has anything to play, and each of the ten still takes its turn
  # in the lanes' frame. The bound counts those idle turns for the effects it leaves out of a capped
  # wake.
  def test_the_bound_of_a_capped_game_is_never_below_a_wake_with_no_effect_asked
    [0, 1, 2].each do |lanes|
      cost = SNES::EffectWakeCost.from_program(game(lanes: lanes).program(console: :snes))
      longest = wake_lengths(game(lanes: lanes), frames: 300).max

      assert_operator longest, :<=, cost.wake, "#{lanes} lanes of a song, ten effects capped at one, none asked: the longest wake"
    end
  end
end
