# frozen_string_literal: true

require "test_helper"

# A song whose parts loop each on its own (`length:` and `loop_from:` on a Score::Part,
# IR::Tunes.part_loops?) played by the Z80 (Runtime::ClockPlayer). Each part comes round at its own
# length, from its own loop point, on a clock of its own from the song's first tick, so nothing of
# the song as a whole comes round: no part's instrument is forgotten by another part's turn, and the
# song's own tick count (which the tempo stretches are keyed on) does not move
# (Reference::Player#advance_part_frames). The checked run holds the chips to the interpreter's log,
# so what is tested here is that the Z80's own log is the interpreter's across several times round
# of every part, and that a loop point or length one tick out is noticed.
class TestGenesisZ80SongPartLoops < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  FMInstrument = VBlank::Audio::FMInstrument

  WAKES = 50
  FRAMES = 240

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

# Four parts that come round at 9, 8, 12 and 5 ticks, three from a point of their own, the first an
# FM part (which loads its instrument again each time round) and the last a noise part. The FM part
# is first because a wake that strikes all four keys the FM voice on after the others' writes, and
# the retail driver's key-on lateness is held to a wake with fewer writes before it.
  private def looping_parts(first_from: 2, first_length: 8)
    [Score::Part.new(plays: bell, notes: [note(0, :C3, 4), note(5, :E3, 3, volume: 8)], length: 9, loop_from: 3),
     Score::Part.new(notes: [note(0, :C4, 2), note(4, :E4, 1, volume: 7), note(5, :G4, 3)], length: first_length, loop_from: first_from),
     Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7), note(6, :A4, 1)], length: 12),
     Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)], length: 5, loop_from: 1)]
  end

  private def part_loop_score(**options) = Score.new(tempo: 60, ticks_per_beat: 24, parts: looping_parts(**options))

  private def program_of(score)
    game = VBlank.game("Z80 PART LOOPS", consoles: %i[genesis]) do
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

  private def played(score, frames: FRAMES)
    program = program_of(score)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
    [z80, Reference.new.run(program, frames: frames).audio]
  end

  private def first_difference(one, other)
    [one.size, other.size].min.times.find { |number| one[number] != other[number] }
  end

  def test_the_z80_logs_parts_that_loop_on_their_own_as_the_interpreter_does
    z80, interpreter = played(part_loop_score)
    at = first_difference(z80, interpreter)

    assert_operator z80.size, :>=, 120, "the Z80 logged several times round of every part"
    assert_nil at, -> { "the Z80's entry #{at} is #{z80[at].inspect}, the interpreter's is #{interpreter[at].inspect}" }
  end

  def test_the_fm_part_loads_its_instrument_each_time_it_comes_round
    z80, = played(part_loop_score)

    assert_operator z80.count { |entry| entry.first == :instrument }, :>=, 4
  end

# The FM part and the others are played by the checked run apart: a wake that loads an FM
# instrument and strikes three more parts is so long that it can still be writing its chips at the
# wait a pass ends on, where the checked run reads them (the log it made first is already there).
  def test_the_checked_run_holds_parts_that_loop_on_their_own_to_the_interpreter
    [looping_parts.drop(1), looping_parts.first(1)].each do |parts|
      score = Score.new(tempo: 60, ticks_per_beat: 24, parts: parts)
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: 400) }

      assert_operator run.audio.size, :>=, 200
    end
  end

  # The check can fail: a part that comes round a tick later, or to a point a tick on, logs other
  # entries than the song the interpreter played.
  def test_a_loop_point_or_length_one_tick_out_is_not_the_interpreters_song
    z80, = played(part_loop_score)
    [{ first_from: 3 }, { first_length: 9 }].each do |change|
      _, wrong = played(part_loop_score(**change))

      refute_nil first_difference(z80, wrong), "a part's #{change.keys.first} one tick out"
    end
  end
end
