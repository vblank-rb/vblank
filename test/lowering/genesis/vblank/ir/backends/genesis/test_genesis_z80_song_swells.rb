# frozen_string_literal: true

require "test_helper"
require "stringio"

# A square note that swells in or fades out by itself (`swell:` or `decay:` on a Score::Part or a
# Score::Note) played by the Z80 (Runtime::ClockPlayer). The PSG counts nothing itself, so the
# player
# steps the note's loudness once a song tick with the count the interpreter keeps
# (IR::Tunes::Swell, and the same count downward, IR::Tunes.faded_volume): a step every `step`
# 64ths of a second, a frame being IR::Tunes::COUNTED_A_FRAME 256ths of a 64th, the first step a
# frame after the strike. A swell climbs to 15 and stops there. A song of a clock-driven game is
# laid
# out a tick a frame.
class TestGenesisZ80SongSwells < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites
  Tunes = VBlank::IR::Tunes

  WAKES = 50
  SWELLING_VOICE = 0
  RULER_VOICE = 1

  # The retail driver's 95th percentile of the clock cycles after the Timer B overflow its steady
  # ticks write a PSG voice's loudness for a step that follows no write of the voice's pitch in its
  # wake (title tune frames 894 to 1500 of the retail cartridge, 457 steps; the same measurement
  # test_genesis_z80_song_fades.rb holds the noise voice's steps to).
  RETAIL_STEADY_STEP_P95_CYCLES = 156_144

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # The part under test on the first square voice, and a second part that sounds a note on every
  # tick, so each tick's wake is known by the writes it makes.
  private def swelling_and_ruler(part: { swell: :fast, volume: 0 }, notes: [note(1, :C4, 20)])
    ruler = (0...24).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
              parts: [Score::Part.new(notes: notes, **part), Score::Part.new(notes: ruler)])
  end

  private def program_of(score)
    game = VBlank.game("Z80 SWELLS", consoles: %i[genesis]) do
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

  Latch = Data.define(:value, :wake, :late_by)

  # The loudness writes of PSG voice +voice+ in the order made, each with the number of the wake it
  # was made in and its cycles after that wake's overflow.
  private def loudness_writes(score, voice, frames: 80)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: frames) }
    overflows = run.z80_log.overflows
    starts = run.z80_log.arrivals.first.cycle
    run.sound_clock.sound_writes.filter_map do |chip, _register, value, clock|
      next unless chip == :psg && clock >= starts && (value & 0xF0) == (0x90 | (voice << 5))

      wake = overflows.rindex { |at| at <= clock } or next
      Latch.new(value: value & 0x0F, wake: wake, late_by: clock - overflows.fetch(wake))
    end
  end

  # The volume of the interpreter's own count (Tunes::Swell) of a note struck at +volume+, for each
  # tick from the strike's on.
  private def swell_volumes(volume, step, ticks)
    swell = Tunes::Swell.starting(step, volume)
    (0..ticks).map { swell.volume.tap { swell = swell.stepped } }
  end

  private def fade_volumes(volume, step, ticks) = (0..ticks).map { |n| Tunes.faded_volume(volume, step, n) }

  # The tick and attenuation of each write the count makes: every tick the volume moved on. Two
  # volumes can have one attenuation, and the voice is written all the same.
  private def stepped_writes(volumes)
    (1...volumes.size).filter_map { |tick| [tick, Chip::ATTENUATION.fetch(volumes.fetch(tick))] if volumes.fetch(tick) != volumes.fetch(tick - 1) }
  end

  def test_the_z80_logs_a_swelling_note_as_the_interpreter_does
    program = program_of(swelling_and_ruler)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: 90) }.z80_log.entries
    interpreter = Reference.new.run(program, frames: 90).audio

    assert_operator z80.size, :>=, 20
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    assert(z80.any? { |entry| entry.first == :voice && entry.any?(VBlank::Audio::NoteFade.swelling(1)) })
  end

  # A note swelling in from nothing: struck silent, then each step is written on the wake of the
  # tick
  # the interpreter's count steps it on.
  def test_a_swelling_note_steps_its_loudness_up_on_the_wake_of_each_tick_the_count_says
    score = swelling_and_ruler
    writes = loudness_writes(score, SWELLING_VOICE)
    ruler = loudness_writes(score, RULER_VOICE)
    expected = stepped_writes(swell_volumes(0, 1, 19))
    strike, *steps = writes

    assert_equal Chip::ATTENUATION.fetch(0), strike.value
    assert_equal ruler.fetch(1).wake, strike.wake
    steps = steps.first(expected.size)
    assert_equal expected.map(&:last), steps.map(&:value)
    assert_equal expected.map { |n, _| ruler.fetch(1 + n).wake }, steps.map(&:wake)
  end

  def test_a_slower_swell_steps_less_often
    score = swelling_and_ruler(part: { swell: :slow, volume: 4 })
    expected = stepped_writes(swell_volumes(4, 5, 19)).map(&:last)

    assert_equal [Chip::ATTENUATION.fetch(4), *expected], loudness_writes(score, SWELLING_VOICE).first(expected.size + 1).map(&:value)
  end

  # A swell stops at full: the voice is left at 15 and nothing writes it again until the note's end.
  def test_a_swell_stops_at_full
    score = swelling_and_ruler(part: { swell: :fast, volume: 12 })
    values = loudness_writes(score, SWELLING_VOICE).map(&:value)

    assert_equal [Chip::ATTENUATION.fetch(12), *stepped_writes(swell_volumes(12, 1, 19)).map(&:last)], values.first(4)
    assert_equal Chip::ATTENUATION.fetch(15), values.fetch(3)
    assert_equal [Chip::ATTENUATION.fetch(15), Chip::SILENT], values.drop(3).first(2), "full, then the note's end"
  end

  # A square note that fades out, from the part and from one note's own `decay:`.
  def test_a_square_part_that_fades_steps_its_loudness_down_by_the_fade_count
    score = swelling_and_ruler(part: { decay: :slow, volume: 15 })
    expected = stepped_writes(fade_volumes(15, 5, 19)).map(&:last)

    assert_equal [Chip::ATTENUATION.fetch(15), *expected], loudness_writes(score, SWELLING_VOICE).first(expected.size + 1).map(&:value)
  end

  def test_one_note_that_swells_in_a_part_that_does_not
    score = swelling_and_ruler(part: { volume: 3 }, notes: [note(1, :C4, 3), note(6, :C4, 12, swell: :fast, volume: 3)])
    values = loudness_writes(score, SWELLING_VOICE).map(&:value)

    assert_equal [Chip::ATTENUATION.fetch(3), Chip::SILENT], values.first(2)
    expected = stepped_writes(swell_volumes(3, 1, 11)).map(&:last)

    assert_equal [Chip::ATTENUATION.fetch(3), *expected], values.drop(2).first(expected.size + 1)
  end

  # The note after a swell is plain: the voice holds the volume it was struck at.
  def test_the_note_after_a_swell_is_not_stepped
    score = swelling_and_ruler(part: { volume: 3 }, notes: [note(1, :C4, 3, swell: :fast, volume: 3), note(6, :C4, 12)])
    values = loudness_writes(score, SWELLING_VOICE).map(&:value)

    after_rest = values.drop(values.index(Chip::SILENT) + 1)

    assert_equal [Chip::ATTENUATION.fetch(3), Chip::SILENT], after_rest.first(2), "struck at its volume and held there until its end"
  end

  def test_each_step_is_written_no_later_than_the_retail_driver_writes_its_steady_ones
    steps = loudness_writes(swelling_and_ruler, SWELLING_VOICE)[1, 12]

    assert_equal 12, steps.size
    assert_operator steps.map(&:late_by).max, :<=, RETAIL_STEADY_STEP_P95_CYCLES
  end

  def test_every_tick_of_a_swelling_song_costs_no_more_than_the_retail_drivers_95th_percentile
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(swelling_and_ruler), frames: 80) }
    arrivals = run.z80_log.arrivals
    ticks = arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns } or next
      (ended.cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE
    end

    assert_operator ticks.size, :>=, 60
    assert_operator ticks.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  # One part, or two, of notes that swell from the quietest and are held under the music volume,
  # on a timer of +rate+ wakes a second.
  private def held_swells(rate, parts: 1, **part)
    keys = [%i[C5 E5], %i[E4 G4]].first(parts)
    score = Score.new(tempo: 60, ticks_per_beat: 24, parts: keys.map do |pair|
      Score::Part.new(notes: Array.new(20) { |i| note(i * 6, pair[i % 2], 6) }, swell: 1, volume: 1, **part)
    end)
    VBlank.game("HELD SWELLS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: rate
      music_volume 80
      tunes = songs :music, [score]
      tunes.play 0
      game_loop { wait_vblank }
    end.program(console: :genesis)
  end

  private def checked_held_swells(rate, parts: 1, **part)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(held_swells(rate, parts: parts, **part), frames: 200) }
  end

  # At 120 wakes a second every other wake has no frame due: the swell is not counted on it, so it
  # neither climbs nor logs a hold a wake early. The checked run holds the log and the chip.
  def test_a_held_swell_on_a_timer_faster_than_the_frame_is_counted_only_on_frames_due
    assert_operator checked_held_swells(120).audio.count { |entry| entry.first == :loudness }, :>=, 20
  end

  # A timer slower than the frame has two frames or more due on a wake, and each of them writes
  # its swells' loudness before the notes' log entries are read, so a second frame's write is no
  # later than the first's. The checked run holds each write to the retail driver's lateness.
  def test_held_swells_on_a_timer_slower_than_the_frame_are_written_in_time
    [25, 30, 35, 40, 50, 59].each do |rate|
      run = checked_held_swells(rate, parts: 2)

      assert_operator run.audio.count { |entry| entry.first == :loudness }, :>=, 20, "#{rate} wakes a second"
    end
  end

  # A wake that steps a wobble and a swell is long enough for the checked run to read the chips
  # near its end: it must be told the wake is part way through until the wake is counted, or it
  # holds the chips of one wake to the count of the one before.
  def test_the_chips_are_not_read_between_a_wake_and_its_count
    [25, 30, 40].each do |rate|
      run = checked_held_swells(rate, vibrato: { depth: 15, speed: 1 })

      assert_operator run.audio.count { |entry| entry.first == :wobble }, :>=, 20, "#{rate} wakes a second"
    end
  end

  private def checked_run_with_chip_reads_changed(&change)
    run = Class.new(Genesis::CheckedRun) { define_method(:chip_reads) { super().map(&change) } }
    Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(swelling_and_ruler), frames: 90) }
  end

  def test_the_checked_run_passes_a_swelling_song_and_compares_its_climbing_voice
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(swelling_and_ruler), frames: 90) }
    midway = Chip::ATTENUATION.fetch(14)..Chip::ATTENUATION.fetch(1)

    assert(run.chip_reads.any? { |_, (psg, _)| midway.cover?(psg[Chip.psg_volume_register(SWELLING_VOICE)]) }, "a read found the voice mid-swell")
  end

  def test_a_swell_step_one_wrong_is_named_by_the_checked_run
    changed = false
    register = Chip.psg_volume_register(SWELLING_VOICE)
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with_chip_reads_changed do |logged, (psg, fm)|
        next [logged, [psg, fm]] if changed || !psg[register].between?(1, 14)

        changed = true
        [logged, [psg.dup.tap { |registers| registers[register] += 1 }, fm]]
      end
    end

    assert changed, "a read found the voice mid-swell"
    assert_match(/fading voice 0 .*holds attenuation/, failure.message)
  end

  def test_a_swell_step_a_tick_late_is_named_by_the_checked_run
    run = Class.new(Genesis::CheckedRun) { define_method(:song_ticks_at_chip_reads) { super().map { |ticks| ticks && ticks + 1 } } }
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(swelling_and_ruler), frames: 90) }
    end

    assert_match(/fading voice 0 .*holds attenuation/, failure.message)
  end
end
