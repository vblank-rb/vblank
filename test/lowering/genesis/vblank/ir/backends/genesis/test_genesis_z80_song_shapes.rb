# frozen_string_literal: true

require "test_helper"

# A square part that steps through tone shapes (`duty:` given a list of two or four, Audio::Duty)
# on the Z80 (Runtime::ClockPlayer). The Genesis's PSG has one square shape, so a shape writes
# nothing to it (Chip#shape in ChipWrites): the interpreter logs each change as [:duty, voice,
# shape] and the chip stays as it was. The Z80 therefore plays the part exactly as it plays the
# same notes with no shapes, and the voice's entry in its sound log names the shapes the note was
# struck with.
class TestGenesisZ80SongShapes < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score

  WAKES = 50

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def score_of(duty)
    notes = [note(0, :C4, 6), note(6, :E4, 6), note(12, :G4, 6)]
    Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
              parts: [Score::Part.new(notes: notes, duty: duty)])
  end

  private def program_of(score)
    game = VBlank.game("Z80 SHAPES", consoles: %i[genesis]) do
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

  private def checked(duty)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score_of(duty)), frames: 60) }
  end

  def test_a_part_that_steps_shapes_is_built_and_checked_against_the_interpreter
    run = checked(%i[half quarter])

    assert(run.chip_reads.any?, "the checked run read the chips")
  end

  def test_the_chip_is_written_as_for_the_same_notes_with_no_shapes
    shaped = checked(%i[half quarter eighth half]).sound_clock.sound_writes.map { |chip, register, value, _| [chip, register, value] }
    plain = checked(:half).sound_clock.sound_writes.map { |chip, register, value, _| [chip, register, value] }

    assert_equal plain, shaped
  end

  private def z80_entries_and_interpreter(duty, frames: 60)
    program = program_of(score_of(duty))
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
    [z80, Reference.new.run(program, frames: frames).audio]
  end

  # The interpreter steps shapes at the end of every wake, so a song with fewer ticks than wakes
  # logs a shape change on wakes that are no tick: the Z80's log has every one, in the
  # interpreter's order.
  def test_the_z80_logs_each_shape_change_as_the_interpreter_does
    z80, interpreter = z80_entries_and_interpreter(%i[half quarter])

    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    assert_operator z80.count { |entry| entry.first == :duty }, :>=, 10
    assert(z80.any? { |entry| entry.first == :voice && entry.last.is_a?(VBlank::Audio::Duty) })
  end

  def test_four_shapes_going_round_are_logged_each_time_one_differs_from_the_one_before
    z80, interpreter = z80_entries_and_interpreter(%i[eighth eighth half three_quarter])
    shapes = z80.select { |entry| entry.first == :duty }.map(&:last)

    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    assert_equal %i[half three_quarter eighth half three_quarter eighth], shapes.first(6)
  end

  # A note that does not step its shapes stops the stepping of the one before, and so does a rest.
  def test_the_shapes_stop_where_the_next_note_gives_none
    notes = [note(0, :C4, 6, duty: %i[half quarter]), note(6, :E4, 6), note(12, :G4, 6, duty: %i[half quarter]), note(18, :C4, 3)]
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true, parts: [Score::Part.new(notes: notes)])
    program = program_of(score)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: 60) }.z80_log.entries
    interpreter = Reference.new.run(program, frames: 60).audio

    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    voices = z80.each_index.select { |at| z80[at].first == :voice }

    assert_empty z80[voices[1]..voices[2]].select { |entry| entry.first == :duty }, "the second note steps none"
  end

  private def checked_run_with_z80_entries_changed(&change)
    run = Class.new(Genesis::CheckedRun) do
      define_method(:z80_entries_difference) do |log, **allowed|
        entries = change.call(log.entries)
        super(log.with(entries: entries), **allowed)
      end
    end
    Driver.with_clock_driver_built(plays_songs: true) { run.new.run(program_of(score_of(%i[half quarter])), frames: 60) }
  end

  def test_a_shape_one_wrong_in_the_z80s_log_is_named_by_the_checked_run
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      checked_run_with_z80_entries_changed do |entries|
        at = entries.index { |entry| entry.first == :duty }
        entries.dup.tap { |changed| changed[at] = [:duty, entries[at][1], :eighth] }
      end
    end

    assert_match(/Z80's sound log/, failure.message)
  end

  def test_every_wake_of_a_song_that_steps_shapes_costs_no_more_than_the_retail_drivers_95th_percentile
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(score_of(%i[half quarter eighth half])), frames: 80) }
    arrivals = run.z80_log.arrivals
    wakes = arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns } or next
      (ended.cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE
    end

    assert_operator wakes.size, :>=, 60
    assert_operator wakes.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end
end
