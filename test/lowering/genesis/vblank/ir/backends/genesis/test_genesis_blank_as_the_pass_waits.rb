# frozen_string_literal: true

require "test_helper"

# A pass is marked as waiting for its blank a few instructions before it sleeps for it. A blank
# that comes between the two must be the one that ends the pass, as any blank after the pass's work
# is: taken for a blank of the wait and then slept past, it ends the pass a frame late, and the
# wakes stop for that frame.
class TestGenesisBlankAsThePassWaits < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Console = VBlank::Console

  # A turn of the busy loop more each pass, so the pass's end crosses the blank's moment a turn at
  # a time.
  SWEEP = 48
  BASE = 3640

  # How long one wake may follow the one before over the timer's period: the blank, a stride of the
  # line interrupt, and a wake that runs long.
  LATE_LINES = 40

  # A blank this near the mark, in the processor's cycles, is on the edge. One taken before the mark
  # runs its interrupt's work first, so it is found further back.
  NEAR_AFTER_CYCLES = 300
  NEAR_BEFORE_CYCLES = 3000
  # The console's clocks to one of the processor's.
  M68K_CYCLE = 7

  # Read off the console's own clock, not held to the interpreter: a pass that ends on a blank just
  # after the frame the emulator stops at is never found waiting, so no checked run reads it.
  def test_a_blank_at_any_moment_round_the_mark_ends_the_pass
    run = Genesis::HeadlessRun.new.run(game(BASE), frames: 6 * SWEEP)
    arrivals = run.sound_clock.counted_arrivals
    blanks = arrivals.select { |arrival| arrival.kind == :blank }.map(&:cycle)
    marks = arrivals.each_index.select { |at| arrivals[at].kind == :wait_marked }
    from_mark = marks.map { |at| blanks.map { |blank| (blank - arrivals[at].cycle) / M68K_CYCLE }.min_by(&:abs) }
    blanks_slept = marks.filter_map do |at|
      over = (at...arrivals.size).find { |each| arrivals[each].kind == :wait_over } or next
      arrivals[at..over].count { |arrival| arrival.kind == :blank }
    end
    wakes = arrivals.select { |arrival| arrival.kind == :wake }.map(&:cycle)
    longest = wakes.each_cons(2).map { |before, after| after - before }.max
    period = Rational(Console::GENESIS.cycles_a_second, 60)

    assert from_mark.any? { |cycles| cycles.between?(-NEAR_BEFORE_CYCLES, 0) }, "a blank just before the mark"
    assert from_mark.any? { |cycles| cycles.between?(0, NEAR_AFTER_CYCLES) }, "a blank just after the mark"
    assert_equal [1], blanks_slept.uniq, "the blanks from each pass's mark to its end"
    assert_operator longest, :<, period + (LATE_LINES * Console::GENESIS.cycles_a_line),
                    "the longest between two wakes, in the console's clock"
  end

  private def game(base)
    sweep = SWEEP
    score = VBlank::Audio::Score
    tune = score.new(parts: [score::Part.new(notes: %i[C4 E4 G4 C5].each_with_index.map { |key, i| score::Note.new(at: i * 12, key: key) })],
                     tempo: 150, ticks_per_beat: 24, length: 48)
    VBlank.game("BLANK AT WAIT", consoles: %i[genesis]) do
      screen :tiled
      enable_sound
      sound_driver interrupts_per_second: 60
      music = songs :music, [tune]
      music.play 0
      pass = var :pass, 0
      work = var :work, 0
      game_loop do
        pass += 1
        turns = var :turns, base
        turns = base + (pass % sweep)
        turns.times { work += 1 }
      end
    end.program(console: :genesis)
  end
end
