# frozen_string_literal: true

require "test_helper"
require "console/ps1/vblank/builder/test_this_frame_on_the_timer_on_the_playstation"

# `this_frame: true` on the timer in a PlayStation program: the request is stamped with the line
# the call is on, and the first wake after it takes it up, as the interpreter is played to do.
class TestPS1ThisFrameOnTheTimer < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  include ThisFrameOnTheTimerGame

  # `addiu t3, t3, -263`, the lines of a frame taken off as the program finds the line the next
  # wake's frame started on. One less or one more there moves the stamp a line.
  FRAME_STARTED = 0x256B_0000 | (-VBlank::Console::PS1Hardware::LINES_A_FRAME & 0xFFFF)
  JUMP = 0x0800_0000                # `j`, to the address put in its low bits
  PUT_INTERRUPTS_BACK = 0x4083_6000 # `mtc0 v1, status`

  # A checked run whose cartridge is changed as its first frame ends, before any call.
  class Patched < PS1::CheckedRun
    def initialize(&patch)
      super()
      @patch = patch
    end

    def code_place(label) = @places.code.fetch(label)
    def peek(address) = read32(address)
    def poke(address, value) = write32(address, value)

    private

    def play_frame
      super
      @patch&.call(self)
      @patch = nil
    end
  end

  # A checked run that takes each call to be made +off+ frames from where the console made it.
  class Moved < PS1::CheckedRun
    def initialize(off)
      super()
      @off = off
    end

    private

    def call_moment(line, nought_blank) = super&.then { |frames| frames + @off }
  end

  private def assert_disagrees(run, program, with: /wake \d+|sound log/)
    error = assert_raises(PS1::CheckedRun::Disagreement) { run.run(program, frames: 30) }
    assert_match(with, error.message)
  end

  # A checked run of a program that stamps each call +lines+ lines after the call's (before it,
  # where negative).
  private def stamping_off(lines)
    Patched.new do |r|
      start = r.code_place("rt_sound_send_now")
      at = (start...(start + 400)).step(4).find { |place| r.peek(place) == FRAME_STARTED }
      r.poke(at, FRAME_STARTED - lines)
    end
  end

  def test_a_request_heard_a_wake_late_is_refused
    assert_disagrees(stamping_off(62), this_frame_game(wakes: FASTER, turns: LONG), with: /was stamped/)
  end

  def test_a_call_stamped_a_line_late_is_refused
    assert_disagrees(stamping_off(1), this_frame_game(wakes: FASTER, turns: LONG), with: /was stamped/)
  end

  def test_a_call_stamped_a_line_early_is_refused
    assert_disagrees(stamping_off(-1), this_frame_game(wakes: FASTER, turns: LONG), with: /was stamped/)
  end

  # A checked run that keeps the moment it takes each call to be made at, and how many of the
  # console's cycles each read of the line counter took between the arrivals either side.
  class Calls < PS1::CheckedRun
    attr_reader :calls, :read_cycles

    private

    def call_moments = (@calls = super)

    def stamped_call_line(lines, read, stamp, number, nought_blank)
      (@read_cycles ||= []) << (read.last.cycle - read.first.cycle)
      super
    end
  end

  # The line check allows a call the line, or lines, the counter was on as the program read it. The
  # read is over in a few cycles of the two thousand a line lasts, so that is one line, save where
  # a line ends inside the read and the counter is really either.
  def test_each_call_is_held_to_the_lines_of_its_read_of_the_counter
    run = Calls.new
    run.run(many_calls_game, frames: 60)

    assert_operator run.read_cycles.size, :>, 100
    assert_operator run.read_cycles.max, :<, 20
  end

  # A row part way down the call's own line is after the call, which is at that line's start,
  # whichever of the two the pass sends first. With the last request alone heard, the one taken
  # for the later shows.
  def test_a_row_part_way_down_the_calls_line_is_after_the_call
    run = Calls.new
    run.run(mixed_game(%i[now], wakes: 1, turns: 9_000), frames: 12)
    call = run.calls.first
    row = ((call - call.floor) * VBlank::Console::PS1Hardware::LINES_A_FRAME).round + Rational(1, 2)

    [%i[bell_at_row now], %i[now bell_at_row]].each do |asks|
      game = mixed_game(asks, wakes: 1, turns: 9_000, row: row, keeps_last_request: true)
      assert PS1::CheckedRun.new.run(game, frames: 12), asks.inspect
    end
  end

  # A wake due part way through a line runs at the next line's tick, so a call on that line comes
  # before it and it takes the request. Many calls, each further from the next than a wake is from
  # the next so that each shows on its own, put some on such lines.
  def test_a_call_on_the_line_a_wake_is_due_part_way_through_is_heard_by_that_wake
    program = many_calls_game
    run = Calls.new
    run.run(program, frames: 60)

    assert_operator calls_on_a_wake_line(program, run.calls), :>, 0, "no call fell on a line a wake is due part way through"
  end

  private def many_calls_game
    VBlank.game("MANY CALLS", consoles: %i[ps1]) do
      enable_sound
      console = VBlank::Console.described(:ps1)
      sound_driver interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame) * Rational(30, 7), effects_at_once: 1
      chime = VBlank::Audio::Score.new(
        tempo: 125, ticks_per_beat: 24, length: 2, plays_once: true,
        parts: [VBlank::Audio::Score::Part.new(plays: :noise, notes: [VBlank::Audio::Score::Note.new(at: 0, key: :A5, length: 1)])]
      )
      sfx = sound_effects :sfx, { chime: chime }
      busy = var(:busy, 0)
      game_loop do
        repeat(12) do
          sfx.play :chime, this_frame: true
          repeat(13_000) { busy += 1 }
        end
        wait_vblank
      end
    end.program(console: :ps1)
  end

  # How many of +calls+, moments in frames at the start of a line, are on a line a wake of
  # +program+'s timer is due part way through.
  private def calls_on_a_wake_line(program, calls)
    lines = VBlank::Console::PS1Hardware::LINES_A_FRAME
    timeline = VBlank::IR::SoundTimeline.of(program)
    frame = VBlank::Console.described(:ps1).cycles_a_frame
    wake_lines = (1..200).map { |n| timeline.timer_wake(n) * lines / frame }.reject { |at| at.denominator == 1 }.map(&:floor)
    calls.count { |call| wake_lines.include?((call * lines).round) }
  end

  # What a game does not name it does not carry: the routine that stamps a call is in the program
  # of a game that names `this_frame:` alone.
  def test_only_a_game_that_names_this_frame_carries_the_stamping
    carried = ->(program) { PS1.new.build(program).built.code.key?("rt_sound_send_now") }

    assert carried.(this_frame_game(wakes: 1))
    refute carried.(plain_game)
  end

  private def plain_game
    rate = FASTER * 60
    VBlank.game("PLAIN", consoles: %i[ps1]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      song(:tune) { voice(:lead) { |v| v.note :C5, :eighth } }
      game_loop { play_song :tune, sent_after_rows: 3 }
    end.program(console: :ps1)
  end

  # The stamp of an effect's request turned into a jump to the routine that plays an effect's
  # first step where the game asks, with the interrupts put back in its delay slot.
  def test_a_request_heard_at_the_call_is_refused
    run = Patched.new do |r|
      start = r.code_place("rt_sound_send_now")
      r.poke(start, JUMP | ((r.code_place("rt_sfx_play_now") >> 2) & 0x03FF_FFFF))
      r.poke(start + 4, PUT_INTERRUPTS_BACK)
    end

    assert_disagrees(run, this_frame_game(wakes: FASTER, turns: LONG, song: false))
  end

  # No program can be heard by a wake that has run, so the interpreter is moved instead: where it
  # takes a call to be made a wake later than the console made it, the console heard it too soon.
  def test_a_request_heard_by_the_wake_before_the_call_is_refused
    assert_disagrees(Moved.new(1 / FASTER), this_frame_game(wakes: FASTER, turns: LONG))
  end
end
