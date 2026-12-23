# frozen_string_literal: true

require "test_helper"

# A square note that wobbles its pitch (`vibrato:` on a Score::Part or a Score::Note,
# Audio::Vibrato) played by the Z80 (Runtime::ClockPlayer). No voice of the console wobbles by
# itself, so the player steps the wobble once a frame of the time its wakes pass
# (Audio::ShapeClock), as the interpreter does (IR::Tunes::Wobble, Reference::Player#step_wobbles):
# it logs [:wobble, channel, steps] when the pitch moves, and the chip's tone is the note's moved
# by that many steps (Genesis::ChipWrites.wobble). The checked run holds the chip to the
# interpreter's log, so what is tested here is what that cannot see: on which wake each write is
# made, a swing that carries from one note to the next, and a wobble that stops with its note.
class TestGenesisZ80SongWobbles < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites

  WAKES = 50
  WOBBLING_VOICE = 0
  WOBBLING_CHANNEL = 1
  AFTER = 2
  SPEED = 2 # :fast

  # A tone write's lateness is held to the retail driver's steady tone writes, the PSG tone write
  # a slide makes being the same write (see TestGenesisZ80SongSlides).
  RETAIL_STEADY_TONE_P95_CYCLES = 179_901

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def wobble_score(vibrato: { depth: :wide, speed: :fast, after: AFTER }, notes: [note(1, :C4, 20)], length: 24)
    ruler = (0...length).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true,
              parts: [Score::Part.new(notes: notes, vibrato: vibrato, volume: 8), Score::Part.new(notes: ruler)])
  end

  private def program_of(score)
    game = VBlank.game("Z80 WOBBLES", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  Tone = Data.define(:value, :wake, :late_by)

  # The tones written to PSG voice +voice+, in order, each with the wake it was written in and its
  # cycles after that wake's overflow.
  private def tone_writes(score, voice, frames: 80)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: frames) }
    overflows = run.z80_log.overflows
    starts = run.z80_log.arrivals.first.cycle
    first = nil
    run.sound_clock.sound_writes.filter_map do |chip, _register, value, clock|
      next unless chip == :psg && clock >= starts

      if (value & 0x90) == 0x80 && ((value >> 5) & 3) == voice
        first = [value & 0x0F, clock]
        next
      end
      next unless first && (value & 0x80).zero?

      low, at = first
      first = nil
      wake = overflows.rindex { |overflow| overflow <= at } or next
      Tone.new(value: low | ((value & 0x3F) << 4), wake: wake, late_by: at - overflows.fetch(wake))
    end
  end

  # The wake, counted from nought, in which the frame +after+ frames past the first one of wake
  # +strike+ falls.
  private def wake_of_frame(strike, after)
    step = VBlank::Audio::ShapeClock.step(WAKES)
    passed = ->(wakes) { VBlank::Audio::ShapeClock.frames_by_wake(wakes, step) }

    (strike..).find { |wake| passed.(wake + 1) - passed.(strike) > after }
  end

  private def frequency_of(key) = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key)

  private def z80_and_interpreter_logs(score, frames: 90)
    program = program_of(score)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
    [z80, Reference.new.run(program, frames: frames).audio]
  end

  private def assert_logs_alike(score, frames: 90)
    z80, interpreter = z80_and_interpreter_logs(score, frames: frames)

    assert_operator z80.size, :>=, 20
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    z80
  end

  def test_the_z80_logs_a_wobbling_note_as_the_interpreter_does
    z80 = assert_logs_alike(wobble_score)

    assert_operator z80.count { |entry| entry.first == :wobble }, :>=, 6
  end

  # The wobble waits `after` frames, counting the one the note struck in, turns, and turns again
  # every `speed` frames, each on the wake its frame falls in; each turn writes the note's pitch
  # moved by the swing's steps.
  def test_a_wobbling_note_writes_its_tone_on_the_wake_of_each_turn
    vibrato = VBlank::Audio::Vibrato.new(depth: 8, speed: SPEED, after: AFTER)
    strike, *turns = tone_writes(wobble_score, WOBBLING_VOICE)
    steps = [vibrato.above, -vibrato.below].cycle.first(6)
    expected = steps.map { |step| Chip.wobble(WOBBLING_CHANNEL, frequency_of(:C4), step).first.last }

    assert_equal Chip.tone_length(frequency_of(:C4)), strike.value
    assert_equal expected, turns.first(6).map(&:value)
    due = (0...6).map { |turn| wake_of_frame(strike.wake, AFTER + (turn * SPEED)) }
    assert_equal due, turns.first(6).map(&:wake)
  end

  def test_a_note_after_a_wobble_that_does_not_wobble_holds_its_own_pitch
    score = wobble_score(notes: [note(1, :C4, 4), note(5, :E4, 12, vibrato: :none)])
    z80 = assert_logs_alike(score)
    tones = tone_writes(score, WOBBLING_VOICE, frames: 90)
    last_wobble = z80.rindex { |entry| entry.first == :wobble }
    struck = z80.index { |entry| entry.first == :voice && entry[3] == frequency_of(:E4) }

    assert_operator last_wobble, :<, struck
    assert_equal Chip.tone_length(frequency_of(:E4)), tones.last.value
  end

  def test_a_rest_ends_the_wobble
    score = wobble_score(notes: [note(1, :C4, 4), note(8, :E4, 4)])
    z80 = assert_logs_alike(score)

    assert_operator z80.count { |entry| entry.first == :wobble }, :>=, 2
  end

  # A vibrato that carries takes up the swing where the note before left it, across a rest too.
  def test_a_swing_that_carries_goes_on_in_the_next_note
    vibrato = { depth: :wide, speed: :slow, after: 0, carries: true }
    score = wobble_score(vibrato: vibrato, notes: [note(1, :C4, 3), note(4, :E4, 3), note(9, :G4, 8)])
    z80 = assert_logs_alike(score)

    assert_operator z80.count { |entry| entry.first == :wobble }, :>=, 3
  end

  def test_a_swing_that_does_not_carry_starts_over_in_each_note
    vibrato = { depth: :wide, speed: :slow, after: 1 }
    assert_logs_alike(wobble_score(vibrato: vibrato, notes: [note(1, :C4, 3), note(4, :E4, 3), note(9, :G4, 8)]))
  end

  # A depth of 1 swings one step up and none down, so the swing's low end is the note's own pitch.
  def test_a_swing_whose_low_end_is_the_notes_pitch_is_logged_as_the_interpreter_does
    vibrato = { depth: 1, speed: :fast, after: 0, carries: true }
    assert_logs_alike(wobble_score(vibrato: vibrato, notes: [note(1, :C4, 3), note(4, :E4, 3), note(8, :G4, 8)]))
  end

  def test_a_note_that_wobbles_on_the_second_square_voice_is_logged_as_the_interpreter_does
    ruler = (0...24).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
                      parts: [Score::Part.new(notes: ruler), Score::Part.new(notes: [note(1, :C4, 20)], vibrato: { depth: :medium, speed: :fast, after: 1 }, volume: 8)])
    z80 = assert_logs_alike(score)

    assert_equal [2], z80.select { |entry| entry.first == :wobble }.map { |entry| entry[1] }.uniq
  end

  def test_each_tone_is_written_no_later_than_the_retail_driver_writes_its_steady_ones
    turns = tone_writes(wobble_score, WOBBLING_VOICE)[1, 10]

    assert_equal 10, turns.size
    assert_operator turns.map(&:late_by).max, :<=, RETAIL_STEADY_TONE_P95_CYCLES
  end

  def test_every_wake_of_a_wobbling_song_costs_no_more_than_the_retail_drivers_95th_percentile
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(wobble_score), frames: 80) }
    arrivals = run.z80_log.arrivals
    ticks = arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns } or next
      (ended.cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE
    end

    assert_operator ticks.size, :>=, 60
    assert_operator ticks.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  private def checked_run_with(method, &change)
    run = Class.new(Genesis::CheckedRun) { define_method(method) { super().map(&change) } }
    Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(wobble_score), frames: 90) }
  end

  def test_the_checked_run_passes_a_wobbling_song_and_finds_the_voice_off_its_note
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(wobble_score), frames: 90) }
    struck = Chip.tone_length(frequency_of(:C4))

    assert(run.chip_reads.any? { |_, (psg, _)| psg[Chip.psg_tone_register(WOBBLING_VOICE)] != struck && psg[Chip.psg_tone_register(WOBBLING_VOICE)].positive? }, "a read found the voice mid-wobble")
  end

  def test_a_wobble_step_one_wrong_is_named_by_the_checked_run
    changed = false
    register = Chip.psg_tone_register(WOBBLING_VOICE)
    struck = Chip.tone_length(frequency_of(:C4))
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with(:chip_reads) do |logged, (psg, fm)|
        next [logged, [psg, fm]] if changed || psg[register] == struck || psg[register].zero?

        changed = true
        [logged, [psg.dup.tap { |registers| registers[register] += 1 }, fm]]
      end
    end

    assert changed, "a read found the voice mid-wobble"
    assert_match(/psg register .* holds/, failure.message)
  end

  # A write a wake before its log entry (the log one entry short of the chip) is a pitch the log
  # does not say yet.
  def test_a_wobble_logged_a_wake_late_is_named_by_the_checked_run
    run = Class.new(Genesis::CheckedRun) do
      define_method(:chip_reads) do
        super().map do |logged, registers|
          entries = audio_as_logged.take(logged)
          entries.last&.first == :wobble ? [logged - 1, registers] : [logged, registers]
        end
      end
    end
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(wobble_score), frames: 90) }
    end

    assert_match(/psg register .* holds/, failure.message)
  end
end
