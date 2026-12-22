# frozen_string_literal: true

require "test_helper"
require "stringio"

# A song note that falls (`fall:` on a Score::Note, Audio::NoteFall) played by the Z80
# (Runtime::ClockPlayer). A song of a clock-driven game is laid out a tick a frame, so a fall's
# `after:` and `every:` are counted in the song's ticks, as the retail sound drivers count them: the
# note's voice drops its steps of attenuation on the wake of the tick each drop is due on. The
# interpreter's answer for how far a note has fallen is NoteFall#attenuation_at.
class TestGenesisZ80SongFalls < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites

  WAKES = 50

  # The retail driver's 95th percentile of the clock cycles after the Timer B overflow its steady
  # ticks write a square's loudness for a fall's drop, in Genesis Plus GX over frames 894 to 1500 of
  # the title tune (457 drops, median 139770, maximum 211029 cycles), a drop being a PSG loudness
  # write that follows no write of the same voice's pitch in its wake. The checked run holds every
  # write to Z80WakeOrder::PSG_VOLUME_LATE_BY_MOST; the drops of this song are held under this.
  RETAIL_STEADY_DROP_P95_CYCLES = 156_144

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # A falling note on the first square voice, and a second part that sounds a note each tick on the
  # second voice, so each tick's wake is known by the writes it makes.
  private def falling_and_ruler(fall:, volume: 15, **named)
    ruler = (0...24).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }
    Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :A4, 16, volume: volume, fall: fall, **named)]), Score::Part.new(notes: ruler)])
  end

  private def program_of(score)
    game = VBlank.game("Z80 FALLS", consoles: %i[genesis]) do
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

  # The wake of tick +tick+ of the ruler part (a note on every tick, so a loudness write each).
  private def wake_of_tick(ruler, tick) = ruler.fetch(tick).wake

  # A sentence where the drops of +drops+ (the writes after the strike) do not land on the wakes of
  # the ticks they are due on, as the interpreter's NoteFall counts them, or nil.
  private def drops_difference(drops, ruler, fall, start, struck_tick)
    levels = (0..40).map { |n| fall.attenuation_at(start, n) }
    expected = (1..40).filter_map { |n| [n, levels.fetch(n)] if levels.fetch(n) != levels.fetch(n - 1) }
    drops = drops.first(expected.size) # the writes after the last drop are the note's end
    return "#{drops.size} drops, the interpreter's fall makes #{expected.size}" unless drops.size == expected.size

    drops.zip(expected).each_with_index do |(write, (n, value)), at|
      due = wake_of_tick(ruler, struck_tick + n)
      return "drop #{at + 1} wrote #{write.value}, the fall is at #{value} then" unless write.value == value
      return "drop #{at + 1} was made in wake #{write.wake}, the tick it is due on (#{struck_tick + n}) is wake #{due}" unless write.wake == due
    end
    nil
  end

  # The interpreter's fall for a note on a song laid out a tick a frame: its times are whole ticks
  # of 256ths.
  private def fall_of(steps:, every:, after:) = VBlank::Audio::NoteFall.new(steps: steps, every: every * 256, after: after * 256)

  FALL = { steps: 4, every: 2, after: 3 }.freeze

  def test_the_z80_logs_a_falling_note_as_the_interpreter_does
    program = program_of(falling_and_ruler(fall: FALL))
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: 90) }.z80_log.entries
    interpreter = Reference.new.run(program, frames: 90).audio

    assert_operator z80.size, :>=, 20
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    assert(z80.any? { |entry| entry.first == :voice && entry[Chip::FALL_OF_VOICE_ENTRY].is_a?(VBlank::Audio::NoteFall) })
  end

  def test_the_voice_drops_its_steps_on_the_wake_of_each_ticks_due_drop
    writes = loudness_writes(falling_and_ruler(fall: FALL), 0)
    ruler = loudness_writes(falling_and_ruler(fall: FALL), 1)
    strike, *drops = writes
    fall = fall_of(**FALL)

    assert_equal 0, strike.value
    assert_equal wake_of_tick(ruler, 1), strike.wake
    assert_nil drops_difference(drops, ruler, fall, 0, 1)
  end

  def test_a_note_named_by_attenuation_falls_from_there
    score = falling_and_ruler(fall: FALL, volume: nil, attenuation: 6)
    writes = loudness_writes(score, 0)

    assert_equal [6, 10, 14, 15], writes.first(4).map(&:value)
  end

  def test_a_note_named_by_attenuation_with_no_fall_holds_it
    score = falling_and_ruler(fall: nil, volume: nil, attenuation: 6)
    writes = loudness_writes(score, 0)

    assert_equal [6, 15], writes.first(2).map(&:value)
  end

  # Each voice's fall is kept in the record of its own voice, so three parts falling at once, each
  # from a different attenuation, drop apart; the checked run holds every drop to the interpreter's.
  def test_a_fall_on_each_square_voice_and_the_noise_voice_at_once_is_checked_against_the_interpreter
    parts = [[:A4, 0], [:C5, 2]].map do |key, attenuation|
      Score::Part.new(notes: [note(1, key, 16, volume: nil, attenuation: attenuation, fall: FALL)])
    end
    noise = Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5, 16, volume: 15, fall: FALL)])
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true, parts: [*parts, noise])
    voices = [0, 1, Chip::NOISE_VOICE].map { |voice| loudness_writes(score, voice).map(&:value) }

    assert_equal [0, 4, 8, 12, 15], voices[0].first(5)
    assert_equal [2, 6, 10, 14, 15], voices[1].first(5)
    assert_equal [0, 4, 8, 12, 15], voices[2].first(5)
  end

  # A note struck after the tempo has changed falls at the new tempo's ticks, and one struck before
  # it at the old: the checked run holds the chip to the interpreter's frames for both.
  def test_a_fall_after_a_tempo_change_drops_at_the_new_tempos_ticks
    notes = [note(1, :A4, 8, volume: 15, fall: FALL), note(16, :C5, 8, volume: 15, fall: FALL)]
    score = Score.new(tempo: [[0, 60], [12, 90]], ticks_per_beat: 24, length: 28, plays_once: true,
                      parts: [Score::Part.new(notes: notes)])

    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: 90) }
  end

  # A song that opens with silence and strikes first after its tempo has changed.
  def test_a_song_that_opens_with_a_rest_past_a_tempo_change_falls_at_the_new_tempo
    score = Score.new(tempo: [[0, 60], [12, 90]], ticks_per_beat: 24, length: 28, plays_once: true,
                      parts: [Score::Part.new(notes: [note(16, :A4, 8, volume: 15, fall: FALL)])])

    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: 90) }
  end

  # The Z80 counts a fall on the song's ticks, so one still falling where the tempo changes would
  # take the new tempo's pace. It is refused; one that has dropped as far as it goes, or ended,
  # before the change is played.
  def test_a_fall_still_running_where_the_tempo_changes_is_refused
    crossing = Score.new(tempo: [[0, 60], [6, 90]], ticks_per_beat: 24, length: 28, plays_once: true,
                         parts: [Score::Part.new(notes: [note(1, :A4, 16, volume: 15, fall: FALL)])])
    error = assert_raises(Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis.new.build(program_of(crossing)) }
    end

    assert_match(/The song .* has a note still falling where the tempo changes/, error.message)
  end

  def test_a_fall_that_loops_into_another_tempo_is_refused
    looping = Score.new(tempo: [[0, 60], [6, 90]], ticks_per_beat: 24, length: 12,
                        parts: [Score::Part.new(notes: [note(8, :A4, 2, volume: 15, fall: FALL)])])
    ended = Score.new(tempo: [[0, 60], [6, 90]], ticks_per_beat: 24, length: 12,
                      parts: [Score::Part.new(notes: [note(1, :A4, 4, volume: 15, fall: FALL), note(7, :C5, 4, volume: 15, fall: FALL)])])
    Driver.with_clock_driver_built(plays_songs: true) do
      assert_raises(Genesis::Lowering::NotMadeYet) do
        Genesis.new.build(program_of(Score.new(tempo: [[0, 60], [6, 90]], ticks_per_beat: 24, length: 12,
                                               parts: [Score::Part.new(notes: [note(8, :A4, 16, volume: 15, fall: FALL)])])))
      end
      Genesis.new.build(program_of(looping))
      Genesis.new.build(program_of(ended))
    end
  end

  # 16 ticks a second, then 48 from tick 12: a wait converted to frames at the new tempo and back
  # at the old one is a third of itself.
  QUICKENS = [[0, 960], [12, 2880]].freeze
  private_constant :QUICKENS

  # A note at tick 8 of the song that quickens, lasting +length+ ticks.
  private def across_the_change(fall, length: 16)
    Score.new(tempo: QUICKENS, ticks_per_beat: 1, length: 28, plays_once: true,
              parts: [Score::Part.new(notes: [note(8, :A4, length, volume: 15, fall: fall)])])
  end

  private def assert_refused_where_the_tempo_changes(score)
    error = assert_raises(Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis.new.build(program_of(score)) }
    end

    assert_match(/has a note still falling where the tempo changes/, error.message)
  end

  # The drops are at the ticks written, 11 and then 13 and on, which the change lies between,
  # whatever the second wait comes to in frames.
  def test_a_fall_whose_second_drop_is_past_the_change_is_refused
    assert_refused_where_the_tempo_changes(across_the_change({ steps: 4, every: 2, after: 3 }))
  end

  def test_a_fall_of_one_tick_waits_from_the_change_on_is_refused
    assert_refused_where_the_tempo_changes(across_the_change({ steps: 4, every: 1, after: 4 }))
  end

  # The one drop, to silence, is on the change's own tick, and the note goes on past it with no
  # drop left.
  def test_a_note_that_outlasts_a_tempo_change_with_its_fall_done_is_played
    writes = loudness_writes(across_the_change({ steps: 15, every: 1, after: 4 }), 0)

    assert_equal [0, 15], writes.first(2).map(&:value)
  end

  # A sound effect played over the song leaves the song's ticks counted from the song's own start.
  def test_a_fall_after_a_sound_effect_is_held_to_the_songs_own_ticks
    score = Score.new(tempo: [[0, 1800], [12, 2700]], ticks_per_beat: 1, length: 40, plays_once: true,
                      parts: [Score::Part.new(notes: [note(0, :C4, 4), note(20, :A4, 8, volume: 15, fall: FALL)])])
    chime = Score.new(tempo: 60, ticks_per_beat: 24, length: 2, plays_once: true,
                      parts: [Score::Part.new(plays: :noise, decay: :none, notes: [note(0, :A5, 2, volume: 9)])])
    game = VBlank.game("Z80 FALLS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      effects = sound_effects :chimes, [chime]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        effects.play 0 if count == 14
        count += 1
        wait_vblank
      end
    end

    Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) do
      Genesis::CheckedRun.new.run(game.program(console: :genesis), frames: 90)
    end
  end

  def test_a_noise_hit_falls
    ruler = (0...24).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
                      parts: [Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5, 16, volume: 15, fall: FALL)]), Score::Part.new(notes: ruler)])
    writes = loudness_writes(score, Chip::NOISE_VOICE)

    assert_equal [0, 4, 8, 12, 15], writes.first(5).map(&:value)
  end

  def test_each_drop_is_written_no_later_than_the_retail_driver_writes_its_steady_ones
    drops = loudness_writes(falling_and_ruler(fall: FALL), 0)[1, 4]

    assert_equal 4, drops.size
    assert_operator drops.map(&:late_by).max, :<=, RETAIL_STEADY_DROP_P95_CYCLES
  end

  # The check can fail: drops one tick later than the fall's are named.
  def test_drops_a_tick_late_are_named
    ruler = loudness_writes(falling_and_ruler(fall: FALL), 1)
    drops = loudness_writes(falling_and_ruler(fall: FALL), 0)[1..]
    late = fall_of(steps: 4, every: 2, after: 4)

    assert_match(/drop 1 was made in wake/, drops_difference(drops, ruler, late, 0, 1))
  end

  # Drops of another size are named too, so the value check is not satisfied by the right wakes
  # alone.
  def test_drops_of_the_wrong_size_are_named
    ruler = loudness_writes(falling_and_ruler(fall: FALL), 1)
    drops = loudness_writes(falling_and_ruler(fall: FALL), 0)[1..]

    assert_match(/drop 1 wrote 4, the fall is at 3 then/, drops_difference(drops, ruler, fall_of(steps: 3, every: 2, after: 3), 0, 1))
  end

  # The longest tick of the song with a falling note and a ruler part, which has the voice drop on
  # four of its ticks, held to what the retail driver's tick costs
  # (ClockDriver::COMPILE_TICK_P95_TSTATES).
  def test_every_tick_of_a_falling_song_costs_no_more_than_the_retail_drivers_95th_percentile
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(falling_and_ruler(fall: FALL)), frames: 80) }
    arrivals = run.z80_log.arrivals
    ticks = arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns } or next
      (ended.cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE
    end

    assert_operator ticks.size, :>=, 60
    assert_operator ticks.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  # The checked run played over the falling song, with the chips' registers it reads at the games'
  # waits changed by +change+ (given each read's [entries, [psg registers, fm registers]]).
  # A song that comes round, so its second time round strikes each note again, held to the
  # checked run for some three times round.
  private def checked_loop(parts, length: 26)
    score = Score.new(tempo: 1800, ticks_per_beat: 1, length: length, parts: parts)

    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: 170) }
  end

  private def falling_notes(*spans) = spans.map { |at, length| note(at, :A4, length, volume: 15, fall: FALL) }

  def test_a_loop_that_opens_with_a_rest_has_its_falls_held
    checked_loop([Score::Part.new(notes: falling_notes([3, 10], [18, 8]))])
  end

  def test_a_part_with_a_loop_of_its_own_has_its_falls_held
    checked_loop([Score::Part.new(notes: [note(0, :C4, 4)], length: 26), Score::Part.new(notes: falling_notes([3, 5]), length: 10)], length: nil)
  end

  private def checked_run_with_chip_reads_changed(&change)
    run = Class.new(Genesis::CheckedRun) { define_method(:chip_reads) { super().map(&change) } }
    Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(falling_and_ruler(fall: FALL)), frames: 90) }
  end

  # The checked run holds a falling voice's attenuation, at each wait, to the interpreter's
  # NoteFall#attenuation_at (the fall counted in the wakes since the note's own). A drop the chip
  # holds one step off the fall's is named.
  def test_a_drop_one_step_wrong_is_named_by_the_checked_run
    changed = false
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with_chip_reads_changed do |logged, (psg, fm)|
        next [logged, [psg, fm]] if changed || !psg[1].between?(1, 14)

        changed = true
        [logged, [psg.dup.tap { |registers| registers[1] += 1 }, fm]]
      end
    end

    assert changed, "a read found the voice mid-fall"
    assert_match(/falling voice 0 .*holds attenuation/, failure.message)
  end

  # A drop a tick late: the chip is read a tick before the fall says, so the voice holds the drop
  # before it.
  def test_a_drop_a_tick_late_is_named_by_the_checked_run
    run = Class.new(Genesis::CheckedRun) { define_method(:song_ticks_at_chip_reads) { super().map { |ticks| ticks && ticks + 1 } } }
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(falling_and_ruler(fall: FALL)), frames: 90) }
    end

    assert_match(/falling voice 0 .*holds attenuation/, failure.message)
  end

  def test_the_checked_run_passes_a_falling_song_and_compares_its_falling_voice
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(falling_and_ruler(fall: FALL)), frames: 90) }

    assert_equal run.chip_reads.size, run.song_ticks_at_chip_reads.size
    assert(run.chip_reads.any? { |_, (psg, _)| psg[1].between?(1, 14) }, "a read found the voice mid-fall")
  end

  def test_a_fall_that_drops_at_once_is_refused_in_plain_words
    error = assert_raises(VBlank::IR::Backends::Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(falling_and_ruler(fall: { steps: 4, every: 2, after: 0 })), frames: 10) }
    end

    assert_match(/fall/, error.message)
  end

  def test_a_fall_on_an_fm_part_is_refused
    fm = VBlank::Audio::FMInstrument.new(algorithm: 7, operators: [{ multiple: 1 }, { multiple: 2 }, { multiple: 4 }, { multiple: 8 }])
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 8, plays_once: true, parts: [Score::Part.new(plays: fm, notes: [note(0, :C4, 4, fall: FALL)])])
    assert_raises(ArgumentError, VBlank::IR::Backends::Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(score), frames: 10) }
    end
  end
end
