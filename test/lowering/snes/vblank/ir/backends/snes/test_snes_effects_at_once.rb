# frozen_string_literal: true

require "test_helper"
require "stringio"

# `sound_driver effects_at_once:` on the Super Nintendo's sound program (SNES::Runtime::SoundProgram): ten sound effects with
# recorded parts asked in one pass are too dear for one wake of the driver's timer, so no more than the cap run at once
# and the rest wait, highest rank first, for one to end (Reference::Player#effects_starting does the same). Every wake then
# ends inside its tick, in bsnes, and the cartridge agrees with the interpreter.
class TestSNESEffectsAtOnce < Minitest::Test
  SNES = VBlank::IR::Backends::SNES
  Score = VBlank::Audio::Score

  # Timer 0 counts 8000 a second, so a divider of 96 wakes 83 and a third a second.
  WAKES = Rational(8000, 96)
  PORT_ZERO = 0x2140
  FRAME_SAMPLES = 533 # 32,000 samples a second over about 60 frames
  SETTLED_FRAMES = 30 # Frames from power-on past the sound unit being sent its program
  PHASE_MARK = SNES::Runtime::SoundProgram::PHASE_MARK
  ASKED_AT = 35       # The pass every effect is asked in

  # +count+ effects of no group, each a recorded part of two notes, all asked in one pass on the driver's timer, which starts
  # with at most +limit+ of them running where it is given. +counted+ keeps the effects on one
  # count, by naming a habit of
  # the count that changes nothing here: this game never silences its music.
  private def game(count: 10, limit: nil, starts_on_tick: false, asked_at: ASKED_AT, every: nil, counted: false)
    keys = %i[C4 D4 E4 F4 G4 A4 B4 C5 D5 E5]
    effects = count.times.to_h do |number|
      notes = Array.new(2) { |note| Score::Note.new(at: note * 12, key: keys[number % keys.size], length: 6) }
      [:"e#{number}", Score.new(tempo: 150, ticks_per_beat: 24, length: 24, plays_once: true, parts: [Score::Part.new(plays: :click, notes: notes)])]
    end
    driver = { interrupts_per_second: WAKES, effects_at_once: limit, effects_start: (:on_next_tick if starts_on_tick), silent_music_stops_ticks: (true if counted) }.compact
    VBlank.game("AT ONCE", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(**driver)
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass == asked_at || (every && pass > asked_at && ((pass - asked_at) % every).zero?)
        wait_vblank
      end
    end
  end

  # Each wake of +built+'s deciding of its asks, from the phase mark that begins it to the one that ends it, over +frames+ frames,
  # as the sound unit's cycles.
  private def decide_lengths(built, frames: 80)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases do
      built.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false)
    end
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten
      began = nil
      writes.select { |write| write.chip == :dsp && write.address == PHASE_MARK }.filter_map do |mark|
        phase = phases.fetch(mark.value)
        began = mark.sample if phase == :deciding
        next unless phase == :decided && began

        ((mark.sample - began) * SNES::EffectWakeCost::CYCLES_A_SAMPLE).tap { began = nil }
      end
    end
  end

  # Each wake of +built+ over +frames+ frames, as the sound unit's cycles from its first phase mark to the end of the wake.
  private def wake_lengths(built, frames: 80)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases { built.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false) }
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten
      marks = writes.select { |write| write.chip == :dsp && write.address == PHASE_MARK }
      began = nil
      marks.filter_map do |mark|
        phase = phases.fetch(mark.value)
        began = mark.sample if phase == :deciding
        next unless phase == :wake_ended && began

        ((mark.sample - began) * SNES::EffectWakeCost::CYCLES_A_SAMPLE).tap { began = nil }
      end
    end
  end

  # Each wake of +built+ over +frames+ frames, as the sound unit's cycles from where it starts on
  # its tick (the check for the blank's owed work, which comes before the asks are decided) to
  # the end of the wake. Where the tick is already held as a blank's work starts, ahead of the
  # turn, the wake is measured from there.
  private def wake_lengths_from_tick(built, frames: 100)
    phases = SNES::Runtime::SoundProgram::PHASES.invert
    rom = SNES::Runtime::SoundProgram.marking_phases { built.build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false, from_cache: false) }
    VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      writes = Array.new(frames) { probe.step.sound_writes }.drop(SETTLED_FRAMES).flatten
      began = held = nil
      writes.select { |write| write.chip == :dsp && write.address == PHASE_MARK }.filter_map do |mark|
        phase = phases.fetch(mark.value)
        held ||= mark.sample if phase == :held_mixing
        began = held || mark.sample if phase == :blank_owing
        next unless phase == :wake_ended && began

        ((mark.sample - began) * SNES::EffectWakeCost::CYCLES_A_SAMPLE).tap { began = held = nil }
      end
    end
  end

  # Eight effects asked in one pass, at each of eighteen passes (the frame and the timer's tick come
  # round together every eighteen frames, so each alignment of the ask's blank with the tick is
  # played), in the game as built: the build holds it to the cap its estimate allows, and every wake
  # ends inside the tick when it is measured from the tick, so the blank's owed work that comes
  # before the asks are decided is in it.
  def test_eight_effects_asked_at_every_alignment_with_the_blank_end_every_wake_inside_the_tick
    program = game(count: 8, limit: nil).program(console: :snes)
    tick = tick_cycles(program)
    longest = longest_wake_at_each_alignment(limit: nil)

    assert_equal 6, VBlank::IR::Tunes.effects_at_once(program), "the cap the build gave it"
    assert_operator longest, :<=, tick - SNES::EffectWakeCost::WAKE_MARGIN,
                    "the longest wake from its tick, in cycles, against its tick"
  end

  # The same asks with no cap, which the build never makes for this game: the longest wake, a tick
  # due as the blank comes among them, is under the build's own sum, which is what the cap is worked
  # out from.
  def test_eight_effects_asked_at_every_alignment_with_no_cap_stay_under_the_builds_sum
    sum = SNES::EffectWakeCost.from_program(game(count: 8, limit: nil).program(console: :snes), at_once: nil).wake
    longest = SNES::EffectWakeCost.passing_over { longest_wake_at_each_alignment(limit: nil) }

    assert_operator sum, :>=, longest, "the sum is never under the wake bsnes takes"
  end

  private def tick_cycles(program) = SNES::Runtime::SoundProgram.timer_clock(program).target * SNES::EffectWakeCost::CYCLES_A_COUNT

  # The longest wake from its tick over the eighteen passes the eight effects can be asked at.
  private def longest_wake_at_each_alignment(limit:)
    (ASKED_AT...(ASKED_AT + 18)).map { |at| wake_lengths_from_tick(game(count: 8, limit: limit, asked_at: at)).max }.max
  end

  # The dearest wake there is for eight effects: they are asked again every second pass, so a wake
  # that decides and starts all eight comes straight after one that did and ran to near its tick's
  # end, with the blank's owed work before it (the tick is already due as the blank's mark comes).
  # Measured 2026-12-16 from the tick, the longest is about 12670 cycles, over the tick less its
  # margin (12048), so eight effects asked at once do not fit and the build gives such a game a cap
  # of fewer. The build's sum is above the measured wake, and no more than a tenth over it.
  def test_eight_effects_asked_again_every_second_pass_take_a_wake_past_the_tick_and_the_sum_holds_it
    # Counted effects: the wake that runs past its tick is one they make; laid on the wakes, these
    # end inside it.
    built = game(count: 8, limit: nil, every: 2, counted: true)
    program = built.program(console: :snes)
    tick = SNES::Runtime::SoundProgram.timer_clock(program).target * SNES::EffectWakeCost::CYCLES_A_COUNT
    longest = SNES::EffectWakeCost.passing_over { wake_lengths_from_tick(built, frames: 140) }.max
    sum = SNES::EffectWakeCost.from_program(program, at_once: nil).wake

    assert_operator longest, :>, tick - SNES::EffectWakeCost::WAKE_MARGIN,
                    "the longest wake from its tick, against its tick"
    assert_operator sum, :>=, longest, "the sum is never under the wake bsnes takes"
    assert_operator sum, :<=, longest * 1.1, "the sum is no more than a tenth over it"
    assert_operator VBlank::IR::Tunes.effects_at_once(program), :<, 8, "the cap the build gave it"
  end

  def test_ten_recorded_effects_asked_together_play_from_the_sound_program_under_a_cap
    program = game(limit: 4).program(console: :snes)

    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"
  end

  def test_the_cartridge_agrees_with_the_interpreter_while_the_effects_hold_the_rest_back
    run = SNES::CheckedRun.new.run(game(limit: 4).program(console: :snes), frames: 300)

    assert_operator run.audio.size, :>, 20, "the effects sounded"
  end

  def test_every_wake_ends_inside_its_tick_where_the_cap_holds_the_rest_back
    tick = SNES::Runtime::SoundProgram.timer_clock(game(limit: 4).program(console: :snes)).target * SNES::EffectWakeCost::CYCLES_A_COUNT
    lengths = wake_lengths(game(limit: 4))

    assert_operator lengths.size, :>, 30, "wakes were read"
    assert_operator lengths.max, :<=, tick - SNES::EffectWakeCost::WAKE_MARGIN, "the longest wake, in cycles, against its tick"
  end

  def test_a_cap_above_what_fits_is_refused_with_the_number_that_does
    error = assert_raises(SNES::LoweringError) { game(limit: 9).program(console: :snes).then { |program| SNES.new.build(program) } }

    assert_match(/effects_at_once: 9/, error.message)
    assert_match(/most it can run is 5/, error.message, "the number that fits")
  end

  # A driver that starts effects on a tick keeps the asks waiting until the effects' count comes
  # round, and the cap then decides them (Reference::Player#effects_starting): ten effects asked
  # together start on the tick, no more than the cap at a time, and the cartridge agrees with the
  # interpreter.
  def test_a_cap_with_effects_started_on_a_tick_plays_from_the_sound_program
    program = game(limit: 2, starts_on_tick: true).program(console: :snes)

    assert SNES.new.build(program).built.runtime.key?(SNES::Runtime::SoundProgram::PASS_BITS), "on the sound program"
  end

  def test_the_cartridge_agrees_with_the_interpreter_under_a_cap_with_effects_started_on_a_tick
    [2, 4].each do |cap|
      run = SNES::CheckedRun.new.run(game(limit: cap, starts_on_tick: true).program(console: :snes), frames: 300)

      assert_operator run.audio.size, :>, 20, "a cap of #{cap}: the effects sounded"
    end
  end

  # Effects of a group are never held back by the cap: the group cuts them against each other
  # where they are asked, and the waiting one starts on the tick with the free ones that found room.
  def test_a_cap_with_effects_started_on_a_tick_agrees_where_some_effects_are_in_a_group
    effects = 8.times.to_h do |number|
      notes = Array.new(2) { |note| Score::Note.new(at: note * 12, key: :C4, length: 6) }
      settings = number < 2 ? { group: :pair, priority: number + 1 } : {}
      [:"e#{number}", Score.new(tempo: 150, ticks_per_beat: 24, length: 24, plays_once: true, **settings,
                                parts: [Score::Part.new(plays: :click, notes: notes)])]
    end
    program = VBlank.game("GROUPED CAP", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver(interrupts_per_second: WAKES, effects_at_once: 2, effects_start: :on_next_tick)
      instrument :click, pcm: [70, -70] * 200, rate: 8000, note: :C4
      sfx = sound_effects :sfx, effects
      pass = var :pass, 0
      game_loop do
        pass += 1
        effects.each_key { |name| sfx.play name } if pass == ASKED_AT || pass == ASKED_AT + 40
        wait_vblank
      end
    end.program(console: :snes)

    assert_operator SNES::CheckedRun.new.run(program, frames: 300).audio.size, :>, 20, "the effects sounded"
  end

  def test_every_wake_ends_inside_its_tick_under_a_cap_with_effects_started_on_a_tick
    built = game(limit: 4, starts_on_tick: true)
    program = built.program(console: :snes)
    tick = SNES::Runtime::SoundProgram.timer_clock(program).target * SNES::EffectWakeCost::CYCLES_A_COUNT
    bound = SNES::EffectWakeCost.from_program(program).wake
    longest = wake_lengths(built).max

    assert_operator longest, :<=, tick - SNES::EffectWakeCost::WAKE_MARGIN, "the longest wake against its tick"
    assert_operator longest, :<=, bound, "bsnes takes #{longest}, the sum says #{bound}"
  end

  # The sum the build checks the game against, held to bsnes: the dearest wake never takes more than
  # the sum says, and the sum is no more than a third over it (a fifth before it counted the turns
  # of the effects a cap leaves out, at the dearest one takes), so what the cap's holding and
  # counting cost (EffectWakeCost's CAP terms) is in it, no less and no more. One effect at a time
  # and five are the two ends of what fits.
  def test_the_dearest_wake_is_within_the_sum_the_cap_is_checked_against
    # Counted effects: the sum is near the wake they take. Over laid ones it is further above it, on
    # the safe side.
    [1, 5].each do |cap|
      built = game(limit: cap, counted: true)
      bound = SNES::EffectWakeCost.from_program(built.program(console: :snes)).wake
      real = wake_lengths(built).max

      assert_operator real, :<=, bound, "a cap of #{cap}: bsnes takes #{real}, the sum says #{bound}"
      assert_operator real, :>=, bound * 0.75, "a cap of #{cap}: the sum says #{bound}, bsnes takes #{real}"
    end
  end

  # The game names no cap, and ten effects asked at once do not fit one tick: the build gives it the largest cap that does.
  def test_a_game_that_names_no_cap_gets_the_most_that_fits
    program = game(limit: nil).program(console: :snes)

    assert_equal 5, VBlank::IR::Tunes.effects_at_once(program), "the cap the build gave it"
    assert_equal SNES::EffectWakeCost.most_at_once_that_fits(program), VBlank::IR::Tunes.effects_at_once(program)
    assert SNES::EffectWakeCost.from_program(program).fits?
  end

  def test_a_game_that_names_no_cap_and_needs_none_is_given_none
    program = game(count: 3, limit: nil).program(console: :snes)

    assert_nil VBlank::IR::Tunes.effects_at_once(program)
  end

  def test_the_cartridge_agrees_with_the_interpreter_under_the_cap_the_build_chose
    run = SNES::CheckedRun.new.run(game(limit: nil).program(console: :snes), frames: 300)

    assert_operator run.audio.size, :>, 20, "the effects sounded"
  end

  def test_every_wake_ends_inside_its_tick_under_the_cap_the_build_chose
    tick = SNES::Runtime::SoundProgram.timer_clock(game(limit: nil).program(console: :snes)).target * SNES::EffectWakeCost::CYCLES_A_COUNT

    assert_operator wake_lengths(game(limit: nil)).max, :<=, tick - SNES::EffectWakeCost::WAKE_MARGIN
  end

  # Eight effects asked at once, the most one place each takes, end every wake inside a tick of 96
  # counts but for its margin. The build's own sum for them (EffectWakeCost#wake) is still above
  # the tick, so the build gives such a game a cap of fewer, and the wake is measured with the sum
  # passed over, as the cap's own test does.
  def test_eight_effects_asked_together_end_every_wake_inside_the_tick
    built = game(count: 8, limit: nil)
    clock = SNES::Runtime::SoundProgram.timer_clock(built.program(console: :snes))
    tick = clock.target * SNES::EffectWakeCost::CYCLES_A_COUNT
    longest = SNES::EffectWakeCost.passing_over { wake_lengths(built) }.max

    assert_operator longest, :<=, tick - SNES::EffectWakeCost::WAKE_MARGIN,
                    "the longest wake, in cycles, against its tick"
  end

  # What the cap adds to deciding the asks (EffectWakeCost's CAP terms: the held asks listed, the room counted, each word weighed),
  # held to bsnes apart from the rest of the wake: the deciding's phase marks in a game with the cap against the same game with none,
  # at the wake every effect is asked on. The terms are no less than that, so none is left out, and no more than a tenth over, so
  # a term cannot grow unseen. Effects of a group are not in these games, so that term (CAP_COUNT_GROUPED) is not held here.
  def test_the_caps_own_cycles_are_in_the_sum_to_within_a_tenth
    [[3, 1], [3, 2], [8, 1], [8, 4], [10, 1], [10, 4], [16, 1], [16, 3]].each do |count, cap|
      capped = game(count: count, limit: cap)
      real = decide_lengths(capped).max - SNES::EffectWakeCost.passing_over { decide_lengths(game(count: count, limit: nil)) }.max
      terms = SNES::EffectWakeCost.from_program(capped.program(console: :snes)).cap_decide_cycles

      assert_operator terms, :>=, real, "#{count} effects, a cap of #{cap}: bsnes takes #{real}, the terms say #{terms}"
      assert_operator real, :>=, terms * 0.9, "#{count} effects, a cap of #{cap}: the terms say #{terms}, bsnes takes #{real}"
    end
  end
end
