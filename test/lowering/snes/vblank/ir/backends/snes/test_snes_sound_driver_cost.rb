# frozen_string_literal: true

require "test_helper"
require "stringio"

# What a sound driver's habits (`sound_driver`) cost the console's main processor a frame on the Super
# Nintendo, measured in bsnes, against the same game whose driver names none.
#
# The driver itself runs on the sound unit's own processor, the SPC700, woken by its timer
# (Runtime::SoundProgram; fullsnes, "SNES APU SPC700 I/O Ports"). What it spends there is held to one
# timer tick by IR::Backends::SNES::EffectWakeCost#fits?. What is measured here is the main processor's
# side: the routines that send the sound unit its requests and its marks (the profiler's `rt_spc_*`,
# `rt_sound_*` and, for requests at rows, `rt_row_*`).
#
# The answer key is what the console's own drivers spent there. A retail driver sends a request in the
# sound unit's four ports, one write each. Counted by hand, not measured: a write to a port is a 5-cycle
# long store at 8 master clocks a cycle (fullsnes, "SNES Timing"; the ports are in the slow region), so
# 4 x 5 x 8 = 160 master clocks a send. The habits add a mark that waits for the timer's tick, which is
# one send's work or less; with requests at rows, a timed interrupt for each send besides.
#
# The numbers below the budgets are measured, in master clocks a frame, with this test's game, which sends
# 0.23 requests a frame: a driver with no habits 759 on average (3045 before the cuts, 1359 before the blank cost a
# counter and one empty test and a request was a turn made ahead), 420 in a frame that asks nothing and 1932 in one
# that asks an effect by name (4217 when it is asked by a number the game keeps, listed and published at the pass end). The habits, measured on the build before the counter: on a tick 3100; with rows, 1622 in all (863 more
# than the plain frame; a request at a row still goes through rt_spc_effect_at_row, so the plain frame fell and the
# rows' own did less), and about the same with the last request kept. A retail driver sends a request in four port
# writes and spends about 384 a frame in that routine (measured in Super Bomberman's retail ROM in bsnes, the
# core's time count by address), so the plain frame is within twice theirs, the bar this bead set (768).
class TestSNESSoundDriverCost < Minitest::Test
  Score = VBlank::Audio::Score

  FRAME_CLOCKS = 262 * 1364 # A frame's master clocks: 262 lines of 1364
  SEND_CLOCKS = 4 * 5 * 8 # One request: four port writes (counted by hand, above)
  WAKES = Rational(8000, 0x60)
  ON_TICK_BUDGET = SEND_CLOCKS # The mark that waits for the tick: measured 55 over a driver with no habits
  PLAIN_BUDGET = 768 # A driver with no habits, a frame: twice a retail driver's 384; measured 759 (3045 before the cuts, in the order of the commits)
  ROWS_BUDGET = 1630 # ...the rows' interrupt and its checks, a frame in all: measured 1622 (1748 before the cuts)
  IDLE_BUDGET = 425 # A driver with no habits, a frame where nothing is asked: measured 420 (621 before the idle blank was cut)
  ONE_REQUEST_BUDGET = 1935 # ...a frame where one effect is asked: measured 1932 (3929; the turn is made ahead for each effect)
  BY_NUMBER_BUDGET = 4225 # ...a frame where one effect is asked by a number the game keeps, so it is listed: measured 4217

  private def effect(key)
    notes = [Score::Note.new(at: 0, key: key), Score::Note.new(at: 1, key: :C4), Score::Note.new(at: 2, key: :D4)]
    Score.new(tempo: 125, ticks_per_beat: 24, length: 4, plays_once: true, parts: [Score::Part.new(notes: notes)])
  end

  # Two effects asked for every 7 and 11 passes and a song, on a driver's interrupt, the driver described
  # by +driver+, each request at a row where +rows+. With +asks+ :idle nothing is asked in the frames measured
  # (the asks wait for a pass far past them), and with :every_pass one effect is asked in every pass, by its name, and with :by_number by a number the game keeps.
  private def game(driver, rows, asks = :some)
    effects = { a: effect(:A5), b: effect(:E5) }
    tune = Score.new(tempo: 150, length: 96, parts: [Score::Part.new(plays: :noise, notes: [Score::Note.new(at: 0, key: :C4)])])
    VBlank.game("DRIVER COST", consoles: %i[snes]) do
      screen :bitmap
      enable_sound
      sound_driver interrupts_per_second: WAKES, **driver
      list = sound_effects :sfx, effects
      music = songs :music, [tune]
      count = 0
      # `var`: a plain number is settled when the game is built, and the test measures an effect
      # picked by number as the game runs.
      which = var(:which, 0) if asks == :by_number
      game_loop do
        case asks
        when :some
          music.play 0, sent_after_rows: (40 if rows) if count == 5
          list.play :a, sent_after_rows: (200 if rows) if count % 7 == 3
          list.play :b, sent_after_rows: (20 if rows) if count % 11 == 6
        when :idle
          music.play 0 if count == 30_000
          list.play :a if count == 30_000
          list.play :b if count == 30_001
        when :every_pass
          list.play :a
        when :by_number
          list.play which
        end
        count = count + 1
        wait_vblank
      end
    end
  end

  # The master clocks a frame spent in the runtime's sound routines (SNESProfiler, each label's share of the
  # frames measured).
  private def sound_clocks(driver, rows: false, asks: :some)
    rom = game(driver, rows, asks).build_rom(console: :snes, out: StringIO.new, err: StringIO.new, profile: false)
    readings = rom.profile(out: StringIO.new, settle: 10, frames: 600).runtime
    readings.select { |row| row.routine.to_s.match?(/\Art_(spc|sound|row)_/) }.sum { |row| row.share * FRAME_CLOCKS }
  end

  def test_a_frame_that_asks_nothing_and_a_frame_that_asks_one_effect_cost_what_they_do
    idle = sound_clocks({}, asks: :idle)
    one = sound_clocks({}, asks: :every_pass)
    by_number = sound_clocks({}, asks: :by_number)

    assert_operator idle, :<, IDLE_BUDGET, "a frame asking nothing costs #{idle.round} master clocks"
    assert_operator one, :<, ONE_REQUEST_BUDGET, "a frame asking one effect costs #{one.round} master clocks"
    assert_operator by_number, :<, BY_NUMBER_BUDGET, "a frame asking one effect by number costs #{by_number.round} master clocks"
  end

  def test_the_habits_cost_the_sends_they_add
    plain = sound_clocks({})
    on_tick = sound_clocks({ effects_start: :on_next_tick })
    at_rows = sound_clocks({ effects_start: :on_next_tick }, rows: true)
    kept = sound_clocks({ effects_start: :on_next_tick, keeps_last_request: true }, rows: true)

    refute_predicate plain, :zero?, "the sound routines are seen by the profiler"
    assert_operator plain, :<, PLAIN_BUDGET, "a plain frame costs #{plain.round} master clocks"
    assert_operator on_tick - plain, :<, ON_TICK_BUDGET, "on_next_tick costs #{(on_tick - plain).round} master clocks a frame more"
    assert_operator at_rows, :<, ROWS_BUDGET, "a frame with rows costs #{at_rows.round} master clocks"
    assert_operator kept, :<, ROWS_BUDGET, "a frame with rows and the last request kept costs #{kept.round} master clocks"
  end
end
