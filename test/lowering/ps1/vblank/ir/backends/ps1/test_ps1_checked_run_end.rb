# frozen_string_literal: true

require "test_helper"

# A checked run stops with the game held at the blank that ends the last pass, after the wakes of
# that pass's frames. The interpreter stops without them, so it plays the sound on to the same
# moment, and the log, the chip's registers and the recordings are held to it.
class TestPS1CheckedRunEnd < Minitest::Test
  PS1 = VBlank::IR::Backends::PS1

  # Turns of an empty loop that make a pass take four frames.
  LONG = 130_000

  # A checked run whose cartridge is broken as it plays: +fault+ is handed the run, to write to
  # the console's memory, once, at the first frame boundary with +pass+ passes ended that finds
  # the game in its code, or with +waiting+ finds it waiting for the blank that ends the next
  # one. +skip+ such boundaries are let go by first.
  class Broken < PS1::CheckedRun
    def initialize(pass:, skip: 0, waiting: false, &fault)
      super()
      @waiting = waiting
      @pass = pass
      @skip = skip
      @fault = fault
    end

    def place(name) = runtime_place(name)
    def code_place(label) = @places.code.fetch(label)
    def peek(address) = read32(address)
    def poke(address, value) = write32(address, value)
    def add(name, amount) = poke(place(name), peek(place(name)) + amount)

    private

    def play_frame
      super
      return unless @fault && passes == @pass && waiting? == @waiting
      return @skip -= 1 if @skip.positive?

      @fault.call(self)
      @fault = nil
    end
  end

  # A shaped recording looping beside a song whose recorded notes swell and whose lead changes
  # its waveform at every wake, under passes of +turns+ turns, woken +wakes+ times a frame.
  private def game(turns: LONG, wakes: 1, extras: true, ask: nil, asked_in: nil)
    VBlank.game("SHAPED AND SLOW", consoles: %i[ps1]) do
      enable_sound
      console = VBlank::Console.described(:ps1)
      sound_driver interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame) * wakes
      instrument :tone, pcm: (0...4000).map { |n| ((n % 23) * 9) - 100 }, rate: 8000, note: :C4
      song(:tune) do
        tempo 150
        voice(:keys, plays: :tone, envelope: { attack: 0.3, release: 0.3 }) do |v|
          8.times { |i| v.note(i.even? ? :C4 : :E4, :eighth) }
        end
        if extras
          voice(:lead) do |v|
            v.duty %i[eighth half]
            8.times { v.note :C5, :eighth }
          end
        end
      end
      song(:other) { |s| s.voice(:lead) { |v| v.note :G4, :whole } } if ask == :song
      clip = sample(:clip, pcm: (([100] * 15) + ([-100] * 15)).pack("c*"), rate: 13_000)
      passes = var(:passes, 0)
      busy = var(:busy, 0)
      game_loop do
        clip.play loop: true if passes == 0 && extras
        play_song :tune if passes == 1
        repeat(turns) { busy += 1 } if turns.positive?
        passes += 1
        if passes == asked_in
          beep 880 if ask == :beep
          play_song :tune, sent_after_rows: 1 if ask == :row
          clip.play if ask == :clip
          play_song :other if ask == :song
        end
        wait_vblank
      end
    end.program(console: :ps1)
  end

  private def agrees(program, frames)
    PS1::CheckedRun.new.run(program, frames: frames)
  end

  def test_short_passes_end_in_agreement_at_each_rate
    [1, Rational(3, 2), 2].each do |wakes|
      [20, 21].each { |frames| agrees(game(turns: 0, wakes: wakes), frames) }
    end
  end

  def test_shaped_notes_under_long_passes_end_in_agreement
    [20, 21, 22, 40].each do |frames|
      agrees(game, frames)
      agrees(game(extras: false), frames)
    end
    agrees(game(turns: 30_000), 21)
  end

  def test_long_passes_end_in_agreement_at_each_rate
    [Rational(3, 2), 2].each { |wakes| agrees(game(wakes: wakes), 21) }
  end

  def test_what_the_last_pass_asked_for_ends_in_agreement
    %i[song row beep clip].each do |ask|
      [0, LONG].each { |turns| agrees(game(turns: turns, ask: ask, asked_in: 21), 20) }
    end
  end

  # The game's code runs no further than the interpreter's run does: a list read out of range a
  # pass after the end is nobody's concern.
  def test_code_that_fails_a_pass_after_the_end_is_not_run
    program = VBlank.game("FAILS LATER", consoles: %i[ps1]) do
      enable_sound
      console = VBlank::Console.described(:ps1)
      sound_driver interrupts_per_second: Rational(console.cycles_a_second, console.cycles_a_frame)
      items = [1, 2, 3]
      passes = var(:passes, 0)
      sum = var(:sum, 0)
      game_loop do
        passes += 1
        sum += items[passes > 21 ? 9 : 0]
        wait_vblank
      end
    end.program(console: :ps1)

    agrees(program, 20)
  end

  private def assert_disagrees(run, program, frames, words)
    error = assert_raises(PS1::CheckedRun::Disagreement) { run.run(program, frames: frames) }
    assert_match(words, error.message)
  end

  # The faults below are written into the console as it plays the last pass, the one after pass
  # 20 of a run of 20 frames.

  # The timer's next wake moved on by one wake, so the cartridge never plays the one it was at.
  def test_a_wake_missing_from_the_last_pass_is_refused
    [1, Rational(3, 2), 2].each do |wakes|
      run = Broken.new(pass: 20) { |r| skip_next_wake(r, wakes) }

      assert_disagrees(run, game(wakes: wakes), 20, /disagree at wake \d+, .* not entered by it/)
    end
  end

  # Every wake from the last compared pass on comes a pass late.
  def test_a_wake_a_pass_late_is_refused
    run = Broken.new(pass: 19) do |r|
      r.add(PS1::Runtime::DriverTimer::LINE, 4 * VBlank::Console::PS1Hardware::LINES_A_FRAME)
      r.add(PS1::Runtime::DriverTimer::FRAME, 4)
      r.add(PS1::Runtime::DriverTimer::FRAME_END, 4 * VBlank::Console::PS1Hardware::LINES_A_FRAME)
    end

    assert_disagrees(run, game(wakes: 2), 20, /sound log holds \d+ entries in the cartridge/)
  end

  def test_an_entry_more_in_the_last_pass_is_refused
    run = Broken.new(pass: 20) { |r| r.add(PS1::Runtime::Sound::LOGGED, 1) }

    assert_disagrees(run, game, 20, /logged \d+ entries and the emulator saw \d+ reach the sound log/)
  end

  # The count of entries held one back, so the last entry is struck on the chip and lost from the
  # log: a note without its entry.
  def test_a_note_struck_without_its_entry_is_refused
    run = Broken.new(pass: 20, skip: 1) { |r| r.add(PS1::Runtime::Sound::LOGGED, -1) }

    assert_disagrees(run, game(wakes: 2), 20, /wake \d+ of the interpreter logged/)
  end

  # The runtime's switch for writing the chip turned off, through the last pass: it goes on logging
  # and its writes are dropped.
  def test_a_register_that_never_reached_the_chip_is_refused
    run = Broken.new(pass: 20) { |r| r.poke(r.place(PS1::Runtime::Sound::ON), 0) }

    # Once a frame: three wakes of the last pass change the lead's waveform, an odd number, so the
    # chip is left on the other one.
    assert_disagrees(run, game, 20, /register [0-9A-F]+h holds/)
  end

  # One blank counted as served that had no wake, so its sound work, the shapes' step with it, is
  # never done. The interpreter goes by the console's count of blanks and does it.
  def test_a_blanks_sound_work_skipped_in_the_last_pass_is_refused
    run = Broken.new(pass: 20) { |r| r.add(PS1::Runtime::SoundClock::DONE, 1) }

    assert_disagrees(run, game(extras: false), 20, /the mixer sounds/)
  end

  def test_live_levels_wrong_at_the_end_are_refused
    run = Broken.new(pass: 40) do |r|
      recordings = PS1::Runtime::Recordings
      recordings::PLACES.times do |place|
        at = r.place(recordings::PLACES_STATE) + (place * recordings::PLACE_BYTES)
        next if r.peek(at + recordings::HELD).zero?

        r.poke(at + recordings::LEVEL, r.peek(at + recordings::LEVEL) - 15)
      end
    end

    assert_disagrees(run, game(extras: false), 40, /the mixer sounds/)
  end

  # The runtime counts the blanks itself, in the word the length of the stopped pass comes from.
  # One taken off it in the third frame of the last pass would have the interpreter played on a
  # blank short.
  def test_a_blank_count_short_of_the_blanks_that_came_is_refused
    run = Broken.new(pass: 20, skip: 2) { |r| r.add(PS1::Runtime::Frame::FRAMES, -1) }

    assert_disagrees(run, game, 20, /counted \d+ blanks and \d+ blank interrupts ran/)
  end

  # The third voice, which the song never plays, added to the voices the next wake starts: a
  # strike on the chip with no entry in the log. Its volume is nought, so no register or recording
  # shows it.
  def test_a_voice_struck_with_no_entry_is_refused_at_each_rate
    [1, Rational(3, 2), 2].each do |wakes|
      run = Broken.new(pass: 5) { |r| r.add(PS1::Runtime::Sound::KEYS_ON, 1 << 2) }

      assert_disagrees(run, game(wakes: wakes), 20, /start voices 0100 that no entry was waiting to start/)
    end
  end

  # The game's tenth pass asks for a beep, which is logged at the blank that ends it (pass 11
  # ended, by the run's count) and waits for the next write of the keys. This fault is written
  # at the boundary of that blank, before the interrupt has run, so one write starts both.
  def test_a_voice_struck_beside_a_beep_that_waits_is_refused
    run = Broken.new(pass: 11, waiting: true) { |r| r.add(PS1::Runtime::Sound::KEYS_ON, 1 << 2) }

    assert_disagrees(run, game(ask: :beep, asked_in: 10), 20, /start voices 0100 that no entry was waiting to start/)
  end

  # The beep's own voice, struck again in the write after the one that started it.
  def test_a_beep_struck_twice_for_its_one_entry_is_refused
    run = Broken.new(pass: 11) { |r| r.add(PS1::Runtime::Sound::KEYS_ON, 1 << 1) }

    assert_disagrees(run, game(ask: :beep, asked_in: 10), 20, /start voices 0010 that no entry was waiting to start/)
  end

  # The runtime's switch for writing the chip turned off before the beep is asked of its voice, so
  # the beep is logged, its voice is never marked to start, and the next write of the keys goes by
  # without it. The fault is in memory the program reads: code written over while it runs may
  # still be in the processor's cache, so whether it took would depend on where the code lies.
  def test_a_beep_not_started_by_the_next_write_of_the_keys_is_refused
    run = Broken.new(pass: 11, waiting: true) { |r| r.poke(r.place(PS1::Runtime::Sound::ON), 0) }

    assert_disagrees(run, game(extras: false, ask: :beep, asked_in: 10), 20, /without starting voices 0010/)
  end

  private def skip_next_wake(run, wakes)
    lines = VBlank::Console::PS1Hardware::LINES_A_FRAME
    timer = PS1::Runtime::DriverTimer
    line = run.peek(run.place(timer::LINE)) + (lines / wakes).to_i
    run.poke(run.place(timer::LINE), line)
    return if line < run.peek(run.place(timer::FRAME_END))

    run.add(timer::FRAME, 1)
    run.add(timer::FRAME_END, lines)
  end
end
