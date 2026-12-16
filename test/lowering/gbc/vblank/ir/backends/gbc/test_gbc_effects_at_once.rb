# frozen_string_literal: true

require "test_helper"

# `sound_driver effects_at_once:` in a Color cartridge: with effects played from their rows in the
# banks, which the games on every Color run are too small to have, and what effects held back cost.
class TestGBCEffectsAtOnce < Minitest::Test
  Score = VBlank::Audio::Score
  WAKES = Rational(8000, 96)

  private def effect(length, notes, priority: 0, group: nil)
    Score.new(tempo: 125, ticks_per_beat: 24, length: length, plays_once: true, priority: priority, group: group,
              parts: [Score::Part.new(notes: notes.map { |at| Score::Note.new(at: at, key: :A5, length: 1) })])
  end

  private def program_of(&)
    builder = Builder.new(options: VBlank::Cartridge::Options.new(console: :gbc))
    builder.instance_eval(&)
    builder.finalize_program
    builder.program
  end

  # Too many effects for each to have routines of its own. Ten are asked for on one pass, one of a
  # group among them, and one of those waiting and one of those sounding are asked for again.
  private def table_game
    effects = Array.new(40) do |n|
      [:"e#{n}", effect(6 + (n % 7), (0...3).map { |k| k * 2 }, priority: n % 5, group: (:voice if n == 4))]
    end.to_h
    rate = WAKES
    proc do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 2
      list = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        if count == 10
          list.play 0
          list.play 4
          list.play 9
          list.play 14
          list.play 3
          list.play 8
          list.play 13
          list.play 18
          list.play 23
          list.play 28
        end
        if count == 14
          list.play 14
          list.play 0
        end
        list.play 4 if count == 40
        count.store! count + 1
        wait_vblank
      end
    end
  end

  def test_effects_kept_in_the_banks_start_as_the_interpreter_has_them
    built = VBlank.build("TABLE", console: :gbc, out: nil, err: nil, &table_game)

    assert built.built.code.key?("rt_sfx_started"), "the effects are played from their rows"
    run = VBlank::IR::Backends::GBC::CheckedRun.new.run(program_of(&table_game), frames: 200)
    begun = run.audio.filter_map { |entry| entry.last if entry.first == :sound_effect }

    %w[0 4 9 14 3 8 13 18 23 28].each { |number| assert_includes begun, :"sfx.e#{number}" }
  end

  # A game of +count+ effects with room for one: the first sounds, the second is asked for and held
  # back, and then asked for again `this_frame: true`. A build refuses that on a timer
  # (Guardrails::Checks::EffectOnTimerThisFrame), so the tree is asked for it after it is made.
  private def held_then_this_frame(count)
    effects = Array.new(count) { |n| [:"e#{n}", effect(n.zero? ? 12 : 3, [0], priority: n.zero? ? 1 : 0)] }.to_h
    rate = WAKES
    program = program_of do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 1
      list = sound_effects :sfx, effects
      count_var = var(:count, 0)
      game_loop do
        list.play 0 if count_var == 3
        list.play 1 if count_var == 5
        list.play 1 if count_var == 9
        count_var.store! count_var + 1
        wait_vblank
      end
    end
    program.walk.select { |node| node.kind == :play_sound_effect }.last.this_frame = true
    program
  end

  private def assert_held_effect_starts_once(program)
    run = VBlank::IR::Backends::GBC::CheckedRun.new.run(program, frames: 90)
    begun = run.audio.filter_map { |entry| entry.last if entry.first == :sound_effect }

    assert_equal %i[sfx.e0 sfx.e1], begun
  end

  def test_a_held_effect_asked_for_this_frame_starts_at_once_and_only_once
    assert_held_effect_starts_once(held_then_this_frame(2))
  end

  def test_a_held_effect_in_the_banks_asked_for_this_frame_starts_at_once_and_only_once
    assert_held_effect_starts_once(held_then_this_frame(40))
  end

  # One effect that sounds for the whole measurement, asked for with +waiting+ more that a cap of
  # one holds back for all of it. With +ask_them+ false the game is the same and never asks for
  # the others.
  private def waiting_game(waiting, ask_them:)
    effects = { sounding: effect(1500, [0], priority: 9) }
    waiting.times { |n| effects[:"w#{n}"] = effect(6, [0], priority: n % 5) }
    asked = ask_them ? effects.keys.drop(1) : []
    rate = WAKES
    proc do
      enable_sound
      sound_driver interrupts_per_second: rate, effects_at_once: 1
      fx = sound_effects :sfx, effects
      count = var(:count, 0)
      game_loop do
        fx.play :sounding if count == 2
        asked.each { |name| fx.play name if count == 6 }
        count.store! count + 1
        wait_vblank
      end
    end
  end

  SOUND_ROUTINES = /\Art_(timer|music|sfx|claim|note_sounds|voice)/
  FRAMES_MEASURED = 180

  # The processor's cycles a wake spends in the sound program's routines, once every request has
  # been heard.
  private def cycles_a_wake(game)
    VBlank::Diagnostics::Emulator.load!
    cartridge = VBlank::IR::Backends::GBC.new.build(program_of(&game))
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.gbc")
      File.binwrite(path, cartridge.bytes)
      core = RubyGBAEmulator::Core.new(path, dir, nil)
      30.times { core.run_frame }
      spent = core.profile_gb(FRAMES_MEASURED)[:spent]
      fixed = cartridge.built.code.select { |_label, place| place.address < 0x4000 }
      starts = fixed.map { |label, place| [label, place.address] }.sort_by(&:last)
      cycles = spent.sum do |key, took|
        address = key & 0xFFFF
        next 0 unless address < 0x4000

        at = starts.bsearch_index { |_label, start| start > address } || starts.length
        at.positive? && starts[at - 1].first.to_s.match?(SOUND_ROUTINES) ? took : 0
      end
      console = VBlank::Console::COLOR
      cycles / (FRAMES_MEASURED * console.cycles_a_frame * WAKES / console.cycles_a_second).to_f
    ensure
      core&.destroy
    end
  end

  private def cycles_a_waiting_effect(waiting)
    with = cycles_a_wake(waiting_game(waiting, ask_them: true))
    without = cycles_a_wake(waiting_game(waiting, ask_them: false))
    (with - without) / waiting
  end

  # The console's own sound engines look at each of their few channels on every frame and skip a
  # quiet one with a load and a test (pret's pokered, audio/engine_1.asm, Audio1_UpdateMusic's loop
  # over its eight channels). An effect held back is to be skipped as cheaply: the cap is looked at
  # only on a wake where an effect was asked for or ended. The budget is in the processor's cycles
  # an effect a wake, over what the same effect costs never asked for.
  MOST_CYCLES_A_WAITING_EFFECT = 40

  def test_an_effect_held_back_costs_a_wake_next_to_nothing
    assert_operator cycles_a_waiting_effect(10), :<=, MOST_CYCLES_A_WAITING_EFFECT
  end

  # Played from their rows, a wake walks the effects awake, so one held back must be off that
  # list. Left on it, it costs a wake several hundred cycles.
  def test_an_effect_held_back_in_the_banks_is_passed_over_without_being_played
    assert_operator cycles_a_waiting_effect(39), :<=, MOST_CYCLES_A_WAITING_EFFECT
  end
end
