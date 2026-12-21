# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A recorded song note that glides, played by the Z80 song player (Runtime::ClockRecordings,
# :recording_glide): the note sounding carries on from where the reader has got to at the new
# pitch's step, from the wake that logs the glide. A glide when nothing sounds (the recording ran
# out, or the part rested) changes nothing and logs nothing, as the interpreter's mixer has it
# (Reference::Mixer#glide_music_note answers false). The log is the interpreter's entry for entry,
# and the reader's pace on each side of the glide is held to the mixer's own step
# (IR::Mixing.step), not to the table's.
class TestGenesisZ80RecordedGlides < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Recording = Genesis::Runtime::ClockRecordings
  Score = VBlank::Audio::Score
  Console = VBlank::Console

  RATE = 13_317
  PERIOD = 251
  QUIET = 0x80
  # The longest wake of loading_with_glide, over the lengths tried, as measured in the emulator:
  # exact, so a wake that grows fails and one that shrinks is recorded.
  LOADING_WAKE_PIN_TSTATES = 29_583

  Snapshot = Data.define(:place, :fraction, :between_wakes, :wakes_so_far, :after_wake, :register)
  Played = Data.define(:snapshots, :wakes, :wake_returns, :glides, :ticks_a, :ticks_b)

  private def note(at, length, key: :C4, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def song(notes, length: 96) = Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [Score::Part.new(plays: :voice, notes: notes)])

  # A long note at the recording's own pitch that glides an octave up at tick 30.
  private def gliding = song([note(2, 60), note(30, 20, key: :C5, glides: true)])

  private def body_of(score, samples: 30_000, wakes_a_second: 50, pad: 0)
    pcm = (0...samples).map { |index| ((index * 5) % PERIOD) - 128 }
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      sample :voice, pcm: pcm, rate: RATE
      scratch_pad = (table :scratch_pad, Array.new(pad, 1), width: :byte) if pad.positive?
      tunes = songs :music, [score]
      count = 0
      seen = 0
      game_loop do
        tunes.play 0 if count == 2
        seen = scratch_pad[0] if pad.positive?
        count += 1
        wait_vblank
      end
    end
  end

  private def program_of(...) = VBlank.game("RECORDED GLIDE", consoles: %i[genesis], &body_of(...)).program(console: :genesis)

  private def built(score, **options)
    body = body_of(score, **options)
    plan = Genesis::Runtime::Wakes.plan_of(VBlank.game("RECORDED GLIDE", consoles: %i[genesis], &body).program(console: :genesis))
    Driver.with_clock_driver_built(plays_songs: true) do
      labels = Driver.with_recordings(:glides) { Driver.program(plan).label_addresses }
      [labels, VBlank.build("RECORDED GLIDE", console: :genesis, out: nil, err: nil, &body)]
    end
  end

  private def read_word(core, at) = core.z80_ram_read8(at) | (core.z80_ram_read8(at + 1) << 8)

  private def play(score, frames: 150, **options)
    labels, rom = built(score, **options)
    path = File.join(Dir.mktmpdir("glide"), "glide.md")
    rom.write(path)
    address = rom.bytes.index(((0...6000).map { |index| (index * 5) % PERIOD }).pack("C*").b)
    start_place = 0x8000 | (address & 0x7FFF)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    names = { wake: :wake_entry, wake_return: :wake_return, glide: :recording_glided, dac: :recording_dac_writing }
    core.watch_z80_arrivals(names.values.map { |name| labels.fetch(name) })
    by_address = names.to_h { |key, name| [labels.fetch(name), key] }
    arrivals = Hash.new { |hash, key| hash[key] = [] }
    snapshots = []
    ticks = { a: [], b: [] }
    glides = []
    frames.times do
      core.run_frame
      core.take_z80_arrivals.last.each do |at, clock|
        kind = by_address.fetch(at)
        glides << [arrivals[:wake].size, clock] if kind == :glide
        arrivals[kind] << clock
      end
      core.take_timer_overflows.last.each { |timer, clock| ticks.fetch(timer) << clock }
      after_wake = arrivals[:dac].count { |clock| clock > (arrivals[:wake_return].last || 0) }
      snapshots << Snapshot.new(after_wake: after_wake, register: core.fm_registers.getbyte(0x2A), place: read_word(core, Recording::KEPT_PLACE) - start_place, fraction: read_word(core, Recording::MODEL_FRACTION),
                                between_wakes: arrivals[:wake].size == arrivals[:wake_return].size, wakes_so_far: arrivals[:wake_return].size)
    end
    Played.new(snapshots: snapshots, wakes: arrivals[:wake], wake_returns: arrivals[:wake_return], glides: glides, ticks_a: ticks.fetch(:a), ticks_b: ticks.fetch(:b))
  end

  private def mixer_step(key)
    clock = Console::GENESIS.sample_clock(RATE)
    VBlank::IR::Mixing.step(Struct.new(:rate, :note).new(RATE, nil), VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key), clock.rate)
  end

  # Samples the reader moved between two wakes' snapshots against the ticks of the chip's own clock
  # between them, each tick the mixer's step (its own rate against the Z80's tick).
  private def moved_against_mixer(played, snapshots, key)
    clock = Console::GENESIS.sample_clock(RATE)
    per_tick = (mixer_step(key) / 65_536.0) * clock.rate / Genesis::Runtime::Recordings::SAMPLES_A_SECOND
    points = snapshots.map do |snapshot|
      woken_by = played.ticks_b.min_by { |at| (at - played.wakes.fetch(snapshot.wakes_so_far - 1)).abs }
      [played.ticks_a.count { |at| at <= woken_by }, snapshot.place + (snapshot.fraction / 65_536.0)]
    end
    [points.size, points.last[1] - points.first[1], (points.last[0] - points.first[0]) * per_tick]
  end

  private def settled(played, from:, to:) = played.snapshots.select { |snapshot| snapshot.between_wakes && snapshot.place.positive? && snapshot.wakes_so_far.between?(from, to) }

  # --- the log and the checked run ---

  # The whole song is played, so a Z80 that drops the last note shows.
  private def logs_of(score, frames: 260, **options)
    program = program_of(score, **options)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
    [VBlank::IR::Backends::Reference.new.run(program, frames: frames).audio, z80]
  end

  def test_the_z80_logs_what_the_interpreter_logs_for_a_glide
    interpreter, z80 = logs_of(gliding)

    assert_operator z80.count { |entry| entry.first == :note }, :>=, 3
    assert_equal interpreter, z80
  end

  def test_the_checked_run_agrees_through_a_glide
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(gliding), frames: 150) }

    assert_equal %i[voice], run.moments.flat_map(&:sounding).uniq
  end

  # The glide's note, as the interpreter logs it: nothing, where its mixer has freed the voice.
  private def glide_pitch_count(log) = log.count { |entry| entry == [:note, :"music.0", VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C5)] }

  # A recording that has run out sounds nothing, and a glide then changes nothing and logs nothing.
  def test_a_glide_after_the_recording_ran_out_logs_nothing_as_the_interpreter_has_it
    interpreter, z80 = logs_of(song([note(2, 10), note(40, 10, key: :C5, glides: true), note(60, 6)]), samples: 1500)

    assert_equal 0, glide_pitch_count(interpreter)
    assert_equal interpreter, z80
  end

  # The mixer frees the voice at the pass its frame reaches the recording's end, which is before or
  # after the Z80's own reader gets there. A glide on either side of that pass is the interpreter's
  # to answer, so the recording's length is walked across several passes either side of the glide's
  # own wake, and each build is held to the interpreter's log and the checked run.
  def test_a_glide_within_a_pass_of_the_recordings_end_is_logged_as_the_interpreter_does
    score = song([note(2, 40), note(14, 10, key: :C5, glides: true), note(30, 4)])
    logged = (6200..7200).step(55).map do |samples|
      interpreter, z80 = logs_of(score, samples: samples, frames: 120)
      assert_equal interpreter, z80, "a recording of #{samples} samples"
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score, samples: samples), frames: 120) }
      glide_pitch_count(interpreter)
    end

    assert_equal [0, 1], logged.uniq.sort, "the walk crosses the pass the mixer frees the voice in"
  end

  private def agrees_with_the_interpreter(score, samples, frames, **options)
    program = program_of(score, samples: samples, **options)
    interpreter = VBlank::IR::Backends::Reference.new.run(program, frames: frames).audio
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
    assert_equal interpreter, z80, "a recording of #{samples} samples"
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: frames) }
  end

  # A glide an octave up some 5,550 samples into the note (ten song ticks), the recording running
  # out soon after it, within a pass or two, and a note at another pitch after that. The end of
  # the first play is held to the step the glide went on at: it is not the next note's, which no
  # read of the Z80's memory sees before the recording ends.
  def test_a_glide_then_a_note_at_another_pitch_agrees_with_the_interpreter
    score = song([note(2, 30), note(12, 10, key: :C5, glides: true), note(26, 8, key: :C3), note(40, 4)])
    (5600..5950).step(25) { |samples| agrees_with_the_interpreter(score, samples, 130) }
  end

  # At 100 wakes a second two glides on neighbouring song ticks fall one or two wakes apart, some
  # pairs within one pass, and the recording runs out soon after the second: each takes its own
  # step, and the end is where the two steps put it.
  def test_two_glides_in_wakes_near_each_other_each_take_their_own_step
    fast = Score.new(tempo: 150, ticks_per_beat: 24, length: 200, plays_once: true,
                     parts: [Score::Part.new(plays: :voice, notes: [note(4, 80), note(40, 4, key: :C5, glides: true),
                                                                    note(41, 4, key: :C6, glides: true), note(100, 4)])])
    (8100..8500).step(40) { |samples| agrees_with_the_interpreter(fast, samples, 120, wakes_a_second: 100) }
  end

  # A glide the Z80 takes a wake after the wake that logged its note is told in words.
  def test_a_glide_taken_a_wake_after_its_note_is_logged_disagrees_with_the_interpreter
    run = Class.new(Genesis::CheckedRun) do
      define_method(:z80_recording_plays) { super().map { |play| play.with(glides: play.glides.map { |cycle, index| [cycle, index + 40] }) } }
    end.new
    failure = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
      Driver.with_clock_driver_built(plays_songs: true) { run.run(program_of(gliding), frames: 150) }
    end

    assert_match(/glide|mixer sounds/, failure.message)
  end

  # --- the reader's pace ---

  def test_the_reader_goes_at_the_mixers_step_before_the_glide_and_at_the_glided_one_after_it
    played = play(gliding)
    glide_wake = played.glides.fetch(0).first
    before = settled(played, from: 3, to: glide_wake)
    after = settled(played, from: glide_wake + 2, to: glide_wake + 14)

    assert_equal 1, played.glides.size
    assert_operator before.size, :>=, 6
    assert_operator after.size, :>=, 6
    count, moved, expected = moved_against_mixer(played, before, :C4)
    assert_operator count, :>=, 6
    assert_in_delta expected, moved, 2
    count, moved, expected = moved_against_mixer(played, after, :C5)
    assert_operator count, :>=, 6
    assert_in_delta expected, moved, 2
  end

  # The bytes the DAC holds after the glide are the cartridge's at the place the mixer's step gives
  # (a sample either side, the two clocks' own quantising), so the sounder itself, not only the
  # wake's count, reads at the glided step.
  def test_the_dac_holds_the_cartridges_byte_the_mixers_glided_step_reads
    played = play(gliding)
    glide_wake = played.glides.fetch(0).first
    clock = Console::GENESIS.sample_clock(RATE)
    per_tick = (mixer_step(:C5) / 65_536.0) * clock.rate / Genesis::Runtime::Recordings::SAMPLES_A_SECOND
    checked = settled(played, from: glide_wake + 2, to: glide_wake + 14).select { |snapshot| snapshot.after_wake.positive? }

    assert_operator checked.size, :>=, 6
    checked.each do |snapshot|
      at = (snapshot.place + (snapshot.fraction / 65_536.0) + ((snapshot.after_wake - 1) * per_tick)).floor
      assert_includes [at - 1, at, at + 1].map { |index| index % PERIOD == 0 ? 0 : (index * 5) % PERIOD }, snapshot.register, "the DAC holds #{snapshot.register} near byte #{at}"
    end
  end

  # Two FM parts load their instruments on the tick the glide is on, the heaviest wake a glide
  # can be in. The wake's cost moves with where the program lands in the cartridge, so the
  # pin is the longest over several lengths of a table ahead of the recording.
  private def loading_with_glide
    bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                                { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                                { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                                { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])
    organ = VBlank::Audio::FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                                   { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12, plays_once: true,
              parts: [Score::Part.new(plays: bell, notes: [note(0, 3), note(6, 3, instrument: organ)]),
                      Score::Part.new(plays: organ, notes: [note(0, 6, volume: 8)]),
                      Score::Part.new(plays: :voice, notes: [note(0, 9), note(6, 3, key: :C5, glides: true)])])
  end

  def test_the_wake_that_loads_instruments_and_glides_holds_the_loading_pin_at_every_alignment
    longest = [0, 3, 13, 34, 77, 150].map do |pad|
      played = play(loading_with_glide, pad: pad, frames: 70)

      assert_equal 1, played.glides.size, "the glide is made (pad #{pad})"
      played.wakes.zip(played.wake_returns).map { |entered, left| left - entered }.max / Driver::CYCLES_A_TSTATE
    end

    assert_equal LOADING_WAKE_PIN_TSTATES, longest.max
  end

  private def program_code(recordings, **built_like)
    plan = Genesis::Runtime::Wakes.plan_of(program_of(song([note(2, 10)])))
    Driver.with_clock_driver_built(plays_songs: true, **built_like) { Driver.with_recordings(recordings) { yield Driver.program(plan) } }
  end

  def test_a_game_with_no_glide_builds_none_of_its_code
    plain = program_code(true, &:label_addresses)
    gliding = program_code(:glides, &:label_addresses)

    refute_includes plain.keys, :recording_glide
    assert_includes gliding.keys, :recording_glide
  end

  # The glide's code and the mixer's count of the note cost about two hundred bytes, in a build of
  # a game that names a glide only. The Z80's program there must stay under what the processor has
  # room for with the mixer's count below it (Runtime::ClockRecordings::GLIDE_STATE). A game that
  # also has effects, its own sounds and a wave would pass that, and a recorded part beside those
  # is refused already, so the sound program that passes it is refused in plain words.
  def test_the_glide_costs_about_two_hundred_bytes_and_a_program_past_its_room_is_refused_in_plain_words
    plain = program_code(true) { |program| program.code.size }
    glide = program_code(:glides) { |program| program.code.size }

    assert_operator glide - plain, :<=, 210
    assert_operator glide, :<=, Recording::GLIDE_STATE
    error = assert_raises(Genesis::LoweringError) { program_code(:glides, holds_voices: true) { |_| Driver.with_own_sounds(:wave) { Driver.with_recordings(:glides) { Driver.program(Genesis::Runtime::Wakes.plan_of(program_of(song([note(2, 10)])))) } } } }
    assert_match(/notes that glide/, error.message)
  end
end
