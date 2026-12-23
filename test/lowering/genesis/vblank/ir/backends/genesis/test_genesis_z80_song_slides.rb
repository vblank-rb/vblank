# frozen_string_literal: true

require "test_helper"

# A square note that slides its pitch (`slide_up:` or `slide_down:` on a Score::Part or a
# Score::Note, Audio::PitchSlide) played by the Z80 (Runtime::ClockPlayer). The first square voice
# of the Advance slides by itself; the Genesis's PSG has no such circuit, so the player writes the
# voice's tone from a record the table holds for the note (one tone word a frame, nought where
# nothing moves), which Genesis::ChipWrites.slide_words works out from the shared model. It reads a
# word for each frame its wakes pass (Audio::ShapeClock). The interpreter logs a slide only as the
# voice entry's slide, never a pitch a frame, so the checked run holds the Z80's tone to the same
# model (ChipWrites.sliding_after).
class TestGenesisZ80SongSlides < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites
  Slide = VBlank::Audio::PitchSlide

  WAKES = 50
  SLIDING_VOICE = 0

  # The retail driver's 95th percentile of the clock cycles after the Timer B overflow its steady
  # ticks write a PSG voice's tone (the first byte of a length of wave), measured over the title
  # tune's frames 894 to 1500 of the retail cartridge: 1186 writes, median 119040, p95 179901.
  RETAIL_STEADY_TONE_P95_CYCLES = 179_901

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def slide_score(part: { slide_down: :fast, volume: 8 }, notes: [note(1, :C4, 20)])
    ruler = (0...24).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
              parts: [Score::Part.new(notes: notes, **part), Score::Part.new(notes: ruler)])
  end

  private def program_of(score, level: nil, wakes: WAKES)
    game = VBlank.game("Z80 SLIDES", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      music_volume level if level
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
  # cycles after that wake's overflow. A tone is two writes: the voice's bits and the low four bits
  # of the length, then the top six.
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

  private def frequency_of(key) = VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key)

  # The words of the slide the table holds for a note of +frequency+ Hz, without the end.
  private def words_of(frequency, slide) = Chip.slide_words(frequency, slide)

  def test_the_z80_logs_a_sliding_note_as_the_interpreter_does
    program = program_of(slide_score)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: 90) }.z80_log.entries
    interpreter = Reference.new.run(program, frames: 90).audio

    assert_operator z80.size, :>=, 20
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    assert(z80.any? { |entry| entry.first == :voice && entry[Chip::SLIDE_OF_VOICE_ENTRY].is_a?(Slide) })
  end

  # The wake, counted from nought, in which the frame +after+ frames past the first one of wake
  # +strike+ falls.
  private def wake_of_frame(strike, after)
    step = VBlank::Audio::ShapeClock.step(WAKES)
    passed = ->(wakes) { VBlank::Audio::ShapeClock.frames_by_wake(wakes, step) }

    (strike..).find { |wake| passed.(wake + 1) - passed.(strike) > after }
  end

  # The strike is a tone write, then one more for each word of the record that moves the tone, on
  # the wake the word's frame falls in.
  def test_a_sliding_note_writes_its_tone_on_the_wake_of_each_word_the_model_gives
    slide = Slide.downward(every: 1, shift: 5)
    words = words_of(frequency_of(:C4), slide)
    writes = tone_writes(slide_score, SLIDING_VOICE)
    strike, *steps = writes
    moving = words.each_with_index.select { |word, _| word.positive? && word < Chip::SLIDE_SILENCE }

    assert_equal Chip.tone_length(frequency_of(:C4)), strike.value
    assert_operator moving.size, :>=, 10
    steps = steps.first(moving.size)
    assert_equal moving.map(&:first), steps.map(&:value)
    assert_equal moving.map { |_, frame| wake_of_frame(strike.wake, frame) }, steps.map(&:wake)
  end

  def test_a_slide_up_that_runs_off_the_top_goes_silent
    slide = Slide.upward(every: 1, shift: 2)
    words = words_of(frequency_of(:C4), slide)
    run = Driver.with_clock_driver_built(plays_songs: true) do
      Genesis::CheckedRun.new.run(program_of(slide_score(part: { slide_up: { every: 1, shift: 2 }, volume: 8 })), frames: 90)
    end
    silent = Chip::ATTENUATION.fetch(0)

    assert_equal Chip::SLIDE_SILENCE, words.last
    assert(run.chip_reads.any? { |_, (psg, _)| psg[Chip.psg_volume_register(SLIDING_VOICE)] == silent }, "the voice was found switched off")
  end

  # The first note's record outlasts it: the note after it, which does not slide, must stop it.
  def test_the_note_after_a_slide_is_plain
    score = slide_score(notes: [note(1, :C4, 2), note(3, :E4, 8, slide_down: :none)])
    tones = tone_writes(score, SLIDING_VOICE, frames: 90).map(&:value)

    assert_equal Chip.tone_length(frequency_of(:E4)), tones.last
  end

  def test_each_tone_is_written_no_later_than_the_retail_driver_writes_its_steady_ones
    steps = tone_writes(slide_score, SLIDING_VOICE)[1, 10]

    assert_equal 10, steps.size
    assert_operator steps.map(&:late_by).max, :<=, RETAIL_STEADY_TONE_P95_CYCLES
  end

  def test_every_wake_of_a_sliding_song_costs_no_more_than_the_retail_drivers_95th_percentile
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(slide_score), frames: 80) }
    arrivals = run.z80_log.arrivals
    ticks = arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns } or next
      (ended.cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE
    end

    assert_operator ticks.size, :>=, 60
    assert_operator ticks.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  private def checked_run_with(method, level: nil, &change)
    run = Class.new(Genesis::CheckedRun) { define_method(method) { super().map(&change) } }
    Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(slide_score, level: level), frames: 90) }
  end

  # Under a music volume a sliding note is struck at the level's loudness, which the log holds in a
  # [:loudness ...] entry after the note's voice entry: the voice is held to that one.
  def test_a_sliding_note_under_a_music_volume_holds_the_loudness_of_the_level
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(slide_score, level: 50), frames: 90) }

    assert_includes run.audio, [:loudness, 1, 4]
  end

  def test_a_sliding_note_left_at_its_own_volume_is_named_by_the_checked_run
    register = Chip.psg_volume_register(SLIDING_VOICE)
    unscaled = Chip::ATTENUATION.fetch(8)
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with(:chip_reads, level: 50) do |logged, (psg, fm)|
        next [logged, [psg, fm]] if psg[register] == Chip::SILENT

        [logged, [psg.dup.tap { |registers| registers[register] = unscaled }, fm]]
      end
    end

    assert_match(/sliding voice 0 holds attenuation #{unscaled}/, failure.message)
  end

  # A wake of a slow timer has two frames of the slide to step, beside a part whose swell is held
  # under the music volume. The checked run holds each loudness written to the retail driver's
  # lateness, so a slide stepped after the notes' bookkeeping, with those writes behind it, fails.
  def test_a_slide_of_two_frames_a_wake_holds_up_no_write_beside_a_swell
    parts = [{ slide_up: :fast }, { swell: 1, volume: 1 }].zip([%i[C5 E5], %i[E4 G4]], [6, 9]).map do |part, keys, length|
      Score::Part.new(notes: Array.new(20) { |at| note(at * length, keys[at % 2], length) }, **part)
    end
    program = program_of(Score.new(tempo: 60, ticks_per_beat: 24, parts: parts), level: 80, wakes: 25)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 200) }

    assert_operator run.audio.count { |entry| entry.first == :loudness }, :>=, 20
  end

  def test_the_checked_run_passes_a_sliding_song_and_compares_its_moving_voice
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(slide_score), frames: 90) }
    struck = Chip.tone_length(frequency_of(:C4))

    assert(run.chip_reads.any? { |_, (psg, _)| psg[Chip.psg_tone_register(SLIDING_VOICE)].between?(struck + 1, 1023) }, "a read found the voice mid-slide")
  end

  def test_a_slide_step_one_wrong_is_named_by_the_checked_run
    changed = false
    register = Chip.psg_tone_register(SLIDING_VOICE)
    struck = Chip.tone_length(frequency_of(:C4))
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with(:chip_reads) do |logged, (psg, fm)|
        next [logged, [psg, fm]] if changed || psg[register] <= struck

        changed = true
        [logged, [psg.dup.tap { |registers| registers[register] += 1 }, fm]]
      end
    end

    assert changed, "a read found the voice mid-slide"
    assert_match(/sliding voice 0 .*holds tone/, failure.message)
  end

  def test_a_slide_step_a_wake_late_is_named_by_the_checked_run
    run = Class.new(Genesis::CheckedRun) { define_method(:wakes_at_chip_reads) { super().map { |wakes| wakes && wakes + 1 } } }
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(slide_score), frames: 90) }
    end

    assert_match(/sliding voice 0 .*holds tone/, failure.message)
  end
end
