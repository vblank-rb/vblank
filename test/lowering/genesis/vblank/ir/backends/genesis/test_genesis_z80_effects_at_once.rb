# frozen_string_literal: true

require "test_helper"

# `sound_driver effects_at_once:` with the Z80 playing the effects (Runtime::ClockEffects): the
# most effects of no group sounding at once. An effect asked for beyond that waits, and starts on
# the first wake after the room opens (the room is counted at the start of a wake, so an effect
# that ends on a wake does not make room for a start on that same wake), the highest rank first.
# An effect of a group is never held, and one asked again while it sounds starts over and takes
# no room. The Z80's sound log must equal the interpreter's, and the checked run must pass.
class TestGenesisZ80EffectsAtOnce < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50
  FRAMES = 160
  KEYS = %i[A5 B5 C6 G5].freeze

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def part(*notes, **options) = Score::Part.new(notes: notes, **options)

  # An effect with one note on the first square voice for +length+ ticks (+parts+ of them, on the
  # voices in turn).
  private def effect(key: :A5, length: 6, parts: 1, priority: 0, group: nil)
    squares = Array.new(parts) { |number| part(note(0, number.zero? ? key : :E5, length, volume: 12)) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, priority: priority, group: group, parts: squares)
  end

  # A song with a long note on its first voice and a note every fourth tick on its second.
  private def song(length: 80)
    ruler = part(*(0...(length / 4)).map { |number| note(number * 4, number.even? ? :E5 : :F5, 3, volume: 5) })
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [part(note(0, :C4, length - 2), volume: 8), ruler])
  end

  # Plays +effects+ (name to score, the first the lowest rank among equals) asked for at the frames
  # of +asks+ (a list of frame and name), with the effects at once limited to +limit+.
  private def program_of(effects:, asks:, limit:, song: nil)
    tune = song
    game = VBlank.game("Z80 EFFECTS AT ONCE", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES, effects_at_once: limit
      tunes = songs :music, [tune] if tune
      sfx = sound_effects :sfx, effects
      count = 0
      game_loop do
        tunes.play 0 if tune && count == 2
        asks.each { |at, name| sfx.play name if count == at }
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def z80_log(program) = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log.entries

  private def interpreter_log(program) = Reference.new.run(program, frames: FRAMES).audio

  # The effects as they started, in the order of the log.
  private def started(log) = log.select { |entry| entry.first == :sound_effect }.map { |entry| entry.last.to_s.delete_prefix("sfx.").to_sym }

  # The Z80's log holds every entry of the interpreter's, in its order. It may have logged the note
  # or two of the wake the run ended in that the interpreter's run stops before.
  private def assert_same_log(z80, interpreter)
    assert_operator interpreter.size, :>=, 8
    assert_equal interpreter, z80.first(interpreter.size)
    assert_operator z80.size, :<=, interpreter.size + 3
  end

  # Each case: the effects, when each is asked, the limit, the order the effects must start in
  # (what the interpreter's player does, stated here so that a model both sides got wrong fails),
  # and a song or none.
  Case = Data.define(:effects, :asks, :limit, :starts, :song)

  private def case_of(name)
    plain = ->(*priorities) { priorities.each_with_index.to_h { |priority, number| [:"e#{number}", effect(key: KEYS.fetch(number), length: 6, priority: priority)] } }
    case name
    # The lowest rank is asked first and starts; the two asked after it wait, and the higher
    # rank starts first.
    when :highest_rank_starts_first
      Case.new(plain.call(0, 1, 2), [[6, :e0], [7, :e1], [8, :e2]], 1, %i[e0 e2 e1], nil)
    # The highest rank is asked first. When it ends the lower ones start, the higher of them
    # first: a wake that ends an effect does not start the next one.
    when :a_wake_that_ends_an_effect_does_not_start_the_next
      Case.new(plain.call(0, 1, 2), [[6, :e2], [7, :e0], [8, :e1]], 1, %i[e2 e1 e0], nil)
    when :two_at_once
      Case.new(plain.call(0, 1, 2, 3), [[6, :e1], [9, :e0], [10, :e3], [11, :e2]], 2, %i[e1 e0 e3 e2], nil)
    when :a_limit_that_is_not_reached
      Case.new(plain.call(0, 1, 2), [[6, :e0], [9, :e1], [12, :e2]], 3, %i[e0 e1 e2], nil)
    when :asked_again_while_it_sounds
      Case.new(plain.call(0, 1), [[6, :e0], [8, :e1], [10, :e0]], 1, %i[e0 e0 e1], nil)
    when :a_group_is_never_held
      effects = { free: effect(length: 8), other: effect(key: :C6, length: 8, priority: 1), voiced: effect(key: :G5, length: 8, group: :voice, priority: 2) }
      Case.new(effects, [[6, :free], [8, :other], [10, :voiced]], 1, %i[free voiced other], nil)
    when :over_a_song
      Case.new(plain.call(0, 1, 2), [[6, :e0], [7, :e1], [8, :e2]], 1, %i[e0 e2 e1], song)
    when :more_parts_than_one
      effects = { wide: effect(parts: 2, length: 6), narrow: effect(key: :C6, length: 6, priority: 1) }
      Case.new(effects, [[6, :wide], [8, :narrow]], 1, %i[wide narrow], nil)
    end
  end

  CASES = %i[highest_rank_starts_first a_wake_that_ends_an_effect_does_not_start_the_next two_at_once
             a_limit_that_is_not_reached asked_again_while_it_sounds a_group_is_never_held over_a_song more_parts_than_one].freeze

  private def program_of_case(name)
    one = case_of(name)
    program_of(effects: one.effects, asks: one.asks, limit: one.limit, song: one.song)
  end

  CASES.each do |name|
    define_method(:"test_#{name}_starts_the_effects_in_the_interpreters_order") do
      program = program_of_case(name)
      z80 = z80_log(program)

      assert_same_log(z80, interpreter_log(program))
      assert_equal case_of(name).starts, started(z80).first(case_of(name).starts.size)
      assert_equal case_of(name).starts.size, started(interpreter_log(program)).size
    end

    define_method(:"test_the_checked_run_passes_#{name}") do
      program = program_of_case(name)
      Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Genesis::CheckedRun.new.run(program, frames: FRAMES) }
    end
  end

  # The T-states of each wake of the run, from its entry to its return, on the emulator's clock.
  private def wake_tstates(program)
    log = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true, z80_log: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log
    log.arrivals.each_index.filter_map do |at|
      next unless log.arrivals[at].kind == :wake

      ended = log.arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns }
      (ended.cycle - log.arrivals[at].cycle) / Driver::CYCLES_A_TSTATE if ended
    end
  end

  CASES.each do |name|
    define_method(:"test_no_wake_of_#{name}_takes_more_than_compiles_95th_percentile_tick") do
      assert_operator wake_tstates(program_of_case(name)).max, :<=, Driver::COMPILE_TICK_P95_TSTATES
    end
  end

  # What a game with no limit builds is the player it built before: the limit's code is in a game
  # that names one.
  def test_a_game_with_no_limit_has_no_room_counting_in_its_player
    plan = ->(program) { Genesis::Runtime::Wakes.plan_of(program) }
    limited = program_of_case(:two_at_once)
    free = program_of(effects: case_of(:two_at_once).effects, asks: [], limit: nil)
    size = ->(program) { Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { Driver.program(plan.call(program)) }.code.size }

    assert_operator size.call(limited), :>, size.call(free)
  end
end
