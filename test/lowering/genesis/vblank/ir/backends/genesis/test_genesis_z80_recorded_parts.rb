# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A song part that plays a recording, played by the Z80 song player (Runtime::ClockRecordings): each
# note starts the recording from its first sample in the wake of the song's tick that logs the note,
# a rest or the song's stop silences the DAC, and the sounder writes the cartridge's own bytes to
# the DAC in order. The log is the interpreter's, entry for entry, and the checked run agrees on
# which recording sounds.
#
# The recording is a ramp that goes round every 251 samples, so a byte read from the wrong place is
# a different byte, and the DAC register read at the end of a frame names the place the reader was
# at (the count of the DAC writes since the last wake on from where that wake left it).
class TestGenesisZ80RecordedParts < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Recording = Genesis::Runtime::ClockRecordings
  Score = VBlank::Audio::Score
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement
  Console = VBlank::Console

  # The recording's rate is the one the sound chip's first timer gives (Recordings::SAMPLES_A_SECOND),
  # so a note at its own pitch reads a byte a tick.
  RATE = 13_317
  SAMPLES = 6000
  PERIOD = 251
  DATA = (0...SAMPLES).map { |index| (index * 5) % PERIOD }.freeze
  QUIET = 0x80
  # The longest wake the player makes, as test_genesis_z80_song_player.rb holds it.
  LOADING_WAKE_PIN_TSTATES = 33_160

  Played = Data.define(:frames, :dac_writes, :wakes, :wake_returns, :begins, :log_mades, :reshows, :snapshots, :start_place, :ticks_a, :ticks_b)
  Snapshot = Data.define(:place, :fraction, :after_wake, :between_wakes, :register, :unsafe, :wakes_so_far)

  private def note(at, length, key: :C4, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def song(notes, length: 24, plays_once: true) = Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: plays_once, parts: [Score::Part.new(plays: :voice, notes: notes)])

  private def bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = VBlank::Audio::FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  # Two FM parts that load their instruments on the tick a recorded note starts on, the heaviest
  # wake a recorded part can be in.
  private def loading_with_recording
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12, plays_once: true,
              parts: [Score::Part.new(plays: bell, notes: [note(0, 3), note(6, 3, instrument: organ)]),
                      Score::Part.new(plays: organ, notes: [note(0, 6, volume: 8)]),
                      Score::Part.new(plays: :voice, notes: [note(0, 5), note(6, 3)])])
  end
  # +pad+ is a table the game reads, bytes of cartridge ahead of the recording (the recording's place
  # in the cartridge moves with it). +switch_to+ is [song number, count] to play another song then.
  private def body_of(score, wakes_a_second: 50, stop_at: nil, rate: RATE, beeps: false, volume: false, samples: SAMPLES, holds_from: nil, pad: 0, switch_to: nil)
    pcm = DATA.first(samples).map { |byte| byte - 128 }
    scores = Array(score)
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      sample :voice, pcm: pcm, rate: rate, holds_from: holds_from
      scratch_pad = (table :scratch_pad, Array.new(pad, 1), width: :byte) if pad.positive?
      tunes = songs :music, scores
      count = 0
      seen = 0
      game_loop do
        tunes.play 0 if count == 2
        tunes.play switch_to.first if switch_to && count == switch_to.last
        stop_music if count == stop_at
        beep 880 if beeps && count == 5
        music_volume 50 if volume && count == 5
        seen = scratch_pad[0] if pad.positive?
        count += 1
        wait_vblank
      end
    end
  end

  private def program_of(...) = VBlank.game("RECORDED PART", consoles: %i[genesis], &body_of(...)).program(console: :genesis)

  private def built(score, **options)
    body = body_of(score, **options)
    plan = Genesis::Runtime::Wakes.plan_of(VBlank.game("RECORDED PART", consoles: %i[genesis], &body).program(console: :genesis))
    Driver.with_clock_driver_built(plays_songs: true) do
      labels = Driver.with_recordings(true) { Driver.program(plan).label_addresses }
      [labels, VBlank.build("RECORDED PART", console: :genesis, out: nil, err: nil, &body)]
    end
  end

  private def read_word(core, at) = core.z80_ram_read8(at) | (core.z80_ram_read8(at + 1) << 8)

  # Plays the game for +frames+ frames in the emulator, keeping where the Z80 arrived at the labels
  # that matter and, at the end of each frame, where the reader was left and what the DAC holds.
  private def play(score, frames: 70, samples: SAMPLES, **options)
    labels, rom = built(score, samples: samples, **options)
    path = File.join(Dir.mktmpdir("recorded"), "recorded.md")
    rom.write(path)
    address = rom.bytes.index(DATA.first(samples).pack("C*").b)
    start_place = 0x8000 | (address & 0x7FFF)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    names = { dac: :recording_dac_writing, wake: :wake_entry, wake_return: :wake_return, begin: :recording_begin, log: :log_made, reshow: :recording_wake_end }
    core.watch_z80_arrivals(names.values.map { |name| labels.fetch(name) })
    by_address = names.to_h { |key, name| [labels.fetch(name), key] }
    arrivals = Hash.new { |hash, key| hash[key] = [] }
    snapshots = []
    ticks = { a: [], b: [] }
    frames.times do
      core.run_frame
      core.take_z80_arrivals.last.each { |at, clock| arrivals[by_address.fetch(at)] << clock }
      core.take_timer_overflows.last.each { |timer, clock| ticks.fetch(timer) << clock }
      after_wake = arrivals[:dac].count { |clock| clock > (arrivals[:wake_return].last || 0) }
      snapshots << Snapshot.new(place: read_word(core, Recording::KEPT_PLACE) - start_place, fraction: core.z80_ram_read8(Recording::MODEL_FRACTION), after_wake: after_wake,
                                between_wakes: arrivals[:wake].size == arrivals[:wake_return].size,
                                register: core.fm_registers.getbyte(0x2A), unsafe: core.z80_ram_read8(Driver::ROM_UNSAFE),
                                wakes_so_far: arrivals[:wake_return].size)
    end
    Played.new(frames: frames, dac_writes: arrivals[:dac], wakes: arrivals[:wake], wake_returns: arrivals[:wake_return],
               begins: arrivals[:begin], log_mades: arrivals[:log], reshows: arrivals[:reshow], snapshots: snapshots, start_place: start_place, ticks_a: ticks.fetch(:a), ticks_b: ticks.fetch(:b))
  end

  private def one_note = song([note(4, 6)])
  private def two_notes = song([note(2, 3), note(10, 4)])

  # --- the log and the checked run ---

  def test_the_z80_logs_what_the_interpreter_logs_for_recorded_notes
    program = program_of(two_notes)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: 120) }.z80_log.entries
    interpreter = VBlank::IR::Backends::Reference.new.run(program, frames: 120).audio

    assert_operator z80.size, :>=, 6
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    assert_equal [:note, :"music.0", 0], z80.select { |entry| entry.first == :note }.last(2).last, "a rest is logged where the part rests"
  end

  def test_the_checked_run_agrees_on_which_recording_sounds_at_every_frame
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(two_notes), frames: 120) }

    assert_equal %i[voice], run.moments.flat_map(&:sounding).uniq
  end

  # --- what the DAC receives ---

  # Frames that end between two wakes: where the reader is (as the last wake left it, and the DAC
  # writes since) says which byte the DAC holds.
  private def frames_with_byte_to_check(played)
    played.snapshots.select { |snapshot| snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place.positive? }
  end

  def test_the_dac_holds_the_cartridges_byte_the_reader_is_at_in_each_frame
    played = play(one_note)
    checked = frames_with_byte_to_check(played)

    assert_operator checked.size, :>=, 8
    checked.each do |snapshot|
      at = snapshot.place + snapshot.after_wake - 1
      assert_equal DATA.fetch(at), snapshot.register, "the DAC holds #{snapshot.register} where the cartridge's byte #{at} is #{DATA.fetch(at)}"
    end
  end

  def test_the_dac_bytes_come_in_the_cartridges_order_across_another_wake_rate
    played = play(one_note, wakes_a_second: 40)
    checked = frames_with_byte_to_check(played)

    assert_operator checked.size, :>=, 8
    checked.each { |snapshot| assert_equal DATA.fetch(snapshot.place + snapshot.after_wake - 1), snapshot.register }
  end

  def test_the_reader_advances_a_whole_wake_of_samples_at_each_wake
    played = play(one_note)
    places = frames_with_byte_to_check(played).map(&:place).uniq

    # Each wake's interval holds 264 or 268 samples at fifty wakes a second.
    assert_operator places.size, :>=, 6
    assert_equal [0], places.each_cons(2).map { |one, other| (other - one) % Recording::SAMPLES_A_TICK }.uniq
  end

  # --- when a note starts ---

  def test_a_note_starts_in_the_wake_that_logs_it
    played = play(two_notes)
    [[0, 1], [1, 3]].each do |play_at, entry_at| # [:enabled] is the first entry, then each note and its rest
      logged_at = played.log_mades.fetch(entry_at)
      wake = played.wakes.each_index.reverse_each.find { |at| played.wakes.fetch(at) <= logged_at }

      assert_operator played.begins.fetch(play_at), :>=, played.wakes.fetch(wake), "note #{play_at} starts after its wake began"
      assert_operator played.begins.fetch(play_at), :<=, played.wake_returns.fetch(wake), "note #{play_at} starts before its wake ends"
    end
  end

  # The reader at each wake the frame ends after, against the chip's own count of ticks since the
  # wake that began the play (the overflows of its first timer), the way the chip's clock says
  # where the recording is.
  def test_the_reader_is_where_the_chips_own_ticks_say_after_each_wake
    played = play(one_note)
    wake_at_start = played.wakes.each_index.reverse_each.find { |at| played.wakes.fetch(at) <= played.begins.first }
    start = played.ticks_b.min_by { |clock| (clock - played.wakes.fetch(wake_at_start)).abs }
    rest_at = played.log_mades.fetch(2) # the entry that logs the rest
    resting_wake = played.wakes.each_index.reverse_each.find { |at| played.wakes.fetch(at) <= rest_at }
    previous = 0
    checked = played.snapshots.filter_map do |snapshot|
      moved = snapshot.wakes_so_far - previous
      previous = snapshot.wakes_so_far
      next unless moved == 1 && snapshot.between_wakes && snapshot.place.positive?

      wake = snapshot.wakes_so_far - 1
      next if wake >= resting_wake # the reader stops where the rest does
      overflow = played.ticks_b.min_by { |clock| (clock - played.wakes.fetch(wake)).abs }
      [played.ticks_a.count { |clock| clock > start && clock <= overflow }, snapshot.place]
    end

    assert_operator checked.size, :>=, 6
    checked.each { |truth, place| assert_equal truth, place, "the reader is #{place - truth} samples from where the chip's clock has it" }
  end

  def test_the_second_note_starts_the_recording_again_from_its_first_sample
    played = play(two_notes)
    second = played.begins.last
    places = played.snapshots.each_index.select { |at| played.snapshots.fetch(at).between_wakes && played.snapshots.fetch(at).place.positive? }

    assert_operator played.begins.size, :>=, 2
    assert_operator places.map { |at| played.snapshots.fetch(at).place }.each_cons(2).count { |one, other| other < one }, :>=, 1,
                    "the reader goes back to the start where the second note begins (#{second})"
  end

  # --- a rest, and the song's stop ---

  def test_a_rest_silences_the_dac_and_stops_the_reader
    played = play(one_note, frames: 90)
    last_dac = played.dac_writes.last
    late = played.snapshots.last

    assert_equal QUIET, late.register
    assert_equal 0, played.dac_writes.count { |clock| clock > last_dac }
    assert_operator played.dac_writes.size, :>=, 1500
  end

  def test_the_songs_stop_silences_the_dac
    played = play(song([note(2, 20)]), stop_at: 20, frames: 60)

    assert_equal QUIET, played.snapshots.last.register
  end

  def test_the_z80_is_stopped_for_the_pad_only_while_a_recording_plays
    played = play(one_note, frames: 90)

    assert_includes played.snapshots.map(&:unsafe), Genesis::Runtime::Recordings::UNSAFE_STOPPED
    assert_equal 0, played.snapshots.last.unsafe
  end

  # --- what a game that asks for more is told ---

  # --- a note at another pitch ---

  # The step a note's key gives, in 256ths of a recording sample for each tick of the first timer
  # (the recording is declared at the tick's own rate, so a key an octave up is twice).
  private def step_of(key)
    clock = Console::GENESIS.sample_clock(RATE)
    voice = Struct.new(:rate, :note).new(RATE, nil)
    Genesis::Runtime::Recordings.z80_step(VBlank::IR::Mixing.step(voice, VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key), clock.rate), clock.rate)
  end

  # Where the recording is as the reader has it at a frame's end: 256ths of a sample, from the
  # wake's place and fraction and the ticks sounded since it, each a step.
  private def index_read_last(snapshot, step) = ((snapshot.place * 256) + snapshot.fraction + ((snapshot.after_wake - 1) * step)) >> 8

  # Each pitch plays the cartridge's bytes in the order the step gives, the wake leaving the reader
  # where the chip's own clock puts it (a wake's ticks times the step).
  def test_the_dac_holds_the_cartridges_byte_the_step_gives_at_each_pitch
    %i[C5 D4 G4 C3 E3].each do |key|
      step = step_of(key)
      played = play(song([note(4, 6, key: key)]), samples: 6000)
      checked = frames_with_byte_to_check(played)

      assert_operator checked.size, :>=, 6, "frames to read at #{key}"
      checked.each do |snapshot|
        at = index_read_last(snapshot, step)
        assert_equal DATA.fetch(at), snapshot.register, "the DAC holds #{snapshot.register} where byte #{at} is #{DATA.fetch(at)} at #{key} (step #{step})"
      end
    end
  end

  def test_the_reader_moves_a_wakes_ticks_times_the_step_at_each_wake
    step = step_of(:D4)
    places = frames_with_byte_to_check(play(song([note(4, 6, key: :D4)]))).map { |snapshot| (snapshot.place * 256) + snapshot.fraction }.uniq

    assert_operator places.size, :>=, 6
    gaps = places.each_cons(2).map { |one, other| (other - one) / step }
    assert_equal [0], places.each_cons(2).map { |one, other| (other - one) % step }.uniq, "a whole number of ticks of the step"
    assert_equal [0], gaps.map { |ticks| ticks % Recording::SAMPLES_A_TICK }.uniq
  end

  def test_a_fast_note_is_read_in_order_across_a_bank
    played = play(song([note(4, 6, key: :C5)]), samples: 3000, pad: pad_for_samples_ahead_of_bank_end(700))
    window_start = played.start_place
    checked = played.snapshots.select { |snapshot| snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place + window_start >= 0x8000 }
    crossed = 0
    checked.each do |snapshot|
      index = ((index_of_place(snapshot.place + window_start, window_start) * 256) + snapshot.fraction + ((snapshot.after_wake - 1) * step_of(:C5))) >> 8
      next if index >= 3000

      crossed += 1 if index > 700
      assert_equal DATA.fetch(index), snapshot.register, "byte #{index}"
    end
    assert_operator crossed, :>=, 3
  end

  def test_the_checked_run_agrees_at_other_pitches_and_wake_rates
    [[:C5, 50, 3000], [:D4, 50, 3000], [:G4, 25, 2222], [:C3, 100, 1111], [:E3, 40, 1500], [:C5, 50, 1]].each do |key, rate, samples|
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(song([note(4, 6, key: key)]), wakes_a_second: rate, samples: samples), frames: 90) }
    end
  end

  def test_a_recording_that_ends_at_another_pitch_is_quiet_when_the_chips_clock_says
    played = play(song([note(4, 12, key: :C5)]), samples: 1500)

    assert_operator played.dac_writes.size, :<=, 760 # 1500 samples at two a tick
    assert_equal QUIET, played.snapshots.last.register
  end

  def test_the_wake_that_loads_instruments_and_starts_a_recording_at_another_pitch_holds_the_loading_pin
    score = loading_with_recording
    notes = score.parts.last.notes.map { |sounded| note(sounded.at, sounded.length, key: :D4) }
    stepped = Score.new(tempo: 60, ticks_per_beat: 24, length: 12, plays_once: true, parts: [*score.parts.first(2), Score::Part.new(plays: :voice, notes: notes)])
    played = play(stepped)
    longest = played.wakes.zip(played.wake_returns).map { |entered, left| left - entered }.max / Driver::CYCLES_A_TSTATE

    assert_operator played.begins.size, :>=, 2
    assert_operator longest, :<=, LOADING_WAKE_PIN_TSTATES
  end

  def test_a_note_too_fast_for_the_wake_rate_is_refused_in_plain_words
    error = assert_raises(Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED PART", console: :genesis, out: nil, err: nil, &body_of(one_note, rate: 1_000_000)) }
    end

    assert_match(/too fast/, error.message)
  end

  private def refused_build(**options)
    Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED PART", console: :genesis, out: nil, err: nil, &body_of(one_note, **options)) }
  end

  def test_a_recorded_part_beside_the_games_own_sounds_is_refused_in_plain_words
    error = assert_raises(Genesis::Lowering::NotMadeYet) { refused_build(beeps: true) }

    assert_match(/recording.*sounds of its own/, error.message)
  end

  def test_a_recorded_part_beside_the_music_volume_is_refused_in_plain_words
    error = assert_raises(Genesis::Lowering::NotMadeYet) { refused_build(volume: true) }

    assert_match(/recording.*music volume/, error.message)
  end

  # The chip has one place to play a recording from, so two recorded parts would both start it. The
  # build's own checks refuse such a song first (a Genesis plays one recording at a time); the
  # table is held to it on its own too, for a program that reaches it by another road.
  def test_the_song_table_refuses_a_song_with_two_recorded_parts_in_plain_words
    two_parts = Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
                          parts: [Score::Part.new(plays: :voice, notes: [note(2, 3)]), Score::Part.new(plays: :voice, notes: [note(4, 3)])])
    error = assert_raises(Genesis::LoweringError) { Genesis::Z80SongTable.new(program_of(two_parts)).data }

    assert_match(/more than one recorded part/, error.message)
  end

  def test_the_builds_own_checks_stop_a_song_with_two_recorded_parts
    two_parts = Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true,
                          parts: [Score::Part.new(plays: :voice, notes: [note(2, 3)]), Score::Part.new(plays: :voice, notes: [note(4, 3)])])
    out = StringIO.new
    assert_raises(VBlank::StoppedByChecks) do
      Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED PART", console: :genesis, out: out, err: out, &body_of(two_parts)) }
    end

    assert_match(/1 of them at most/, out.string)
  end

  # The wake that loads two instruments and starts a recording is held to the loading wake's pin
  # (TestGenesisZ80SongPlayer::OUR_LONGEST_LOADING_TICK_TSTATES, never raised).
  def test_the_wake_that_loads_instruments_and_starts_a_recording_holds_the_loading_pin
    played = play(loading_with_recording)
    longest = played.wakes.zip(played.wake_returns).map { |entered, left| left - entered }.max / Driver::CYCLES_A_TSTATE

    assert_operator played.begins.size, :>=, 2
    assert_operator longest, :<=, LOADING_WAKE_PIN_TSTATES
  end

  # --- a recording that ends inside a note ---

  # A note of six ticks (a quarter of a second) over a recording of 1,500 samples (a ninth).
  private def run_out_of_recording = 1500

  def test_a_recording_that_ends_inside_its_note_is_quiet_and_free_as_the_interpreters_mixer_has_it
    program = program_of(one_note, samples: run_out_of_recording)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 90) }
    sounding = run.moments.map { |moment| moment.sounding.empty? ? 0 : 1 }
    noted = run.moments.map { |moment| moment.sounds == 2 ? 1 : 0 } # the note is logged and its rest is not yet

    assert_equal 1, sounding.each_cons(2).count { |one, other| one.zero? && other == 1 }, "the recording sounds once"
    assert_operator sounding.zip(noted).count { |heard, between| heard.zero? && between == 1 }, :>=, 2,
                    "it is quiet for frames before the note's rest"
  end

  def test_a_recording_that_ends_stops_writing_to_the_dac_and_leaves_it_quiet
    played = play(one_note, samples: run_out_of_recording)
    rest_at = played.log_mades.fetch(2)

    assert_operator played.dac_writes.size, :<=, run_out_of_recording
    assert_operator played.dac_writes.last, :<, rest_at - (3 * Genesis::TimerBSchedule::TICK_CYCLES), "no byte is written near the note's rest"
    assert_equal QUIET, played.snapshots.last.register
    # The recording is about seven frames long and its note fifteen: ten frames on, the DAC is quiet
    # with the rest still to come.
    started = played.snapshots.index { |snapshot| snapshot.place.positive? }
    assert_equal QUIET, played.snapshots.fetch(started + 10).register, "the DAC is quiet once the recording has ended"
  end

  def test_a_recording_that_goes_round_at_its_end_is_refused_in_plain_words
    error = assert_raises(Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED PART", console: :genesis, out: nil, err: nil, &body_of(one_note, holds_from: 100)) }
    end

    assert_match(/goes round/, error.message)
  end

  # The console's clock a pass is long: 262 lines of 3,420 cycles.
  PASS_CYCLES = 262 * 3420

  # A checked run that reads the Z80's recordings as +change+ makes them (the way the shape tests
  # change what the Z80 logged), to hold the check to a Z80 that ends a recording wrongly.
  private def checked_run_with_recordings_changed(change)
    Class.new(Genesis::CheckedRun) { define_method(:z80_recording_plays) { change.call(super()) } }.new
  end

  private def checked_run_of_a_recording_that_runs_out(run)
    Driver.with_clock_driver_built(plays_songs: true) { run.run(program_of(one_note, samples: run_out_of_recording), frames: 90) }
  end

  def test_a_z80_that_never_stops_a_recording_that_has_run_out_disagrees_with_the_interpreter
    run = checked_run_with_recordings_changed(->(plays) { plays.map { |play| play.with(ended: nil, end_wake: nil, end_cycle: nil, end_index: nil) } })
    failure = assert_raises(Disagreement) { checked_run_of_a_recording_that_runs_out(run) }

    assert_match(/mixer sounds/, failure.message)
  end

  def test_a_recording_that_ends_a_pass_early_disagrees_with_the_interpreter
    run = checked_run_with_recordings_changed(->(plays) { plays.map { |play| play.with(end_cycle: play.end_cycle - PASS_CYCLES) } })
    failure = assert_raises(Disagreement) { checked_run_of_a_recording_that_runs_out(run) }

    assert_match(/mixer sounds|played out|memory names/, failure.message)
  end

  def test_a_recording_that_ends_a_pass_late_disagrees_with_the_interpreter
    run = checked_run_with_recordings_changed(->(plays) { plays.map { |play| play.with(end_cycle: play.end_cycle + PASS_CYCLES) } })
    failure = assert_raises(Disagreement) { checked_run_of_a_recording_that_runs_out(run) }

    assert_match(/played out|memory names/, failure.message)
  end

  # A recording a whole number of passes long: the mixer frees its place on the pass it runs out in,
  # and the Z80 plays out its last byte by the chip's clock, so one a sample short of a pass, a pass
  # and a sample over each agree.
  def test_a_recording_a_whole_number_of_passes_long_agrees_with_the_interpreter
    pass = Console::GENESIS.sample_clock(RATE).samples_a_frame
    [(6 * pass) - 1, 6 * pass, (6 * pass) + 1].each do |samples|
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(one_note, samples: samples), frames: 90) }
    end
  end

  # A recording of any length ends where the chip's clock says: every one agrees with the
  # interpreter at a spread of lengths, at wake rates other than the usual.
  def test_recordings_of_many_lengths_agree_with_the_interpreter_at_other_wake_rates
    [25, 40, 100].product([300, 1111, 2222, 3333]).each do |rate, samples|
      Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(one_note, wakes_a_second: rate, samples: samples), frames: 90) }
    end
  end

  def test_the_dac_holds_the_cartridges_byte_at_the_slowest_and_the_fastest_wake_rate
    [25, 100].each do |rate|
      checked = frames_with_byte_to_check(play(one_note, wakes_a_second: rate))

      assert_operator checked.size, :>=, 4, "frames to read at #{rate} wakes a second"
      checked.each { |snapshot| assert_equal DATA.fetch(snapshot.place + snapshot.after_wake - 1), snapshot.register }
    end
  end

  # --- a recorded part beside other parts, a song's first tick and a switch of song ---

  # An FM part that notes while the recording sounds, and again after it has run out: its notes
  # are no start of the recording.
  def test_a_recorded_part_beside_an_fm_part_that_notes_during_the_recording_agrees_with_the_interpreter
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 30, plays_once: true,
                      parts: [Score::Part.new(plays: bell, notes: [note(4, 3), note(8, 3), note(14, 3), note(22, 3)]),
                              Score::Part.new(plays: :voice, notes: [note(2, 26)])])
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score, samples: 3000), frames: 120) }
    heard = run.moments.map { |moment| moment.sounding.empty? ? 0 : 1 }

    assert_equal 1, heard.each_cons(2).count { |one, other| one.zero? && other == 1 }, "the recording sounds once"
    assert_equal 1, heard.each_cons(2).count { |one, other| one == 1 && other.zero? }, "and ends once, whatever the FM part notes"
  end

  def test_a_note_on_the_songs_first_tick_agrees_with_the_interpreter
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(song([note(0, 6)])), frames: 90) }
  end

  def test_a_song_that_rests_before_its_note_and_between_two_agrees_with_the_interpreter
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(song([note(6, 3), note(14, 4)], length: 30)), frames: 120) }
  end

  # The recording a song sounds is cut where another song starts.
  def test_a_song_started_while_a_recording_sounds_cuts_it_where_the_interpreter_does
    long = song([note(2, 30)], length: 40)
    other = Score.new(tempo: 60, ticks_per_beat: 24, length: 12, plays_once: true, parts: [Score::Part.new(plays: bell, notes: [note(0, 3)])])
    run = Driver.with_clock_driver_built(plays_songs: true) do
      Genesis::CheckedRun.new.run(program_of([long, other], samples: 6000, switch_to: [1, 20]), frames: 70)
    end
    heard = run.moments.map { |moment| moment.sounding.empty? ? 0 : 1 }

    assert_equal 1, heard.each_cons(2).count { |one, other_one| one.zero? && other_one == 1 }, "the recording sounds"
    assert_equal 0, heard.last, "and is cut"
  end

  # --- a recording across a bank of the cartridge ---

  # The Z80 sees 32 KB of the cartridge at a time, so a recording across the end of one is read in
  # two stretches, each from the window's start in its own bank. +ahead+ is how many samples of it
  # are in the first stretch: the scratch table moves the recording until that many are.
  private def pad_for_samples_ahead_of_bank_end(ahead)
    base = 10_740 # where the recording sits with a table of any size ahead of it, less the table
    0x8000 - ahead - base
  end

  # The recording's index the reader is at after a wake, from where it left the window's place: the
  # window's own place before the bank's end, and the same offset into the next bank after it.
  private def index_of_place(place_in_window, start_place)
    return place_in_window - start_place if place_in_window >= start_place

    (0x10000 - start_place) + (place_in_window - 0x8000)
  end

  private def assert_dac_follows_cartridge_across_bank(ahead:, samples: 1500, **options)
    played = play(one_note, samples: samples, pad: pad_for_samples_ahead_of_bank_end(ahead), **options)
    window_start = played.start_place
    assert_operator window_start, :>, 0x8000 + 0x7000, "the recording starts near the end of the bank"
    checked = played.snapshots.select { |snapshot| snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place + window_start >= 0x8000 }
    crossed = checked.count { |snapshot| index_of_place(snapshot.place + window_start, window_start) + snapshot.after_wake > ahead }

    assert_operator crossed, :>=, 3, "the run reads past the bank's end at several frames"
    checked.each do |snapshot|
      at = index_of_place(snapshot.place + window_start, window_start) + snapshot.after_wake - 1
      next if at >= samples # past the last byte: the DAC is quiet, held by the other tests

      assert_equal DATA.fetch(at), snapshot.register, "the DAC holds #{snapshot.register} where the cartridge's byte #{at} is #{DATA.fetch(at)}, #{ahead} samples from the bank's end"
    end
  end

  # The bank ends in the middle of what the sounder reads between two wakes.
  def test_a_recording_across_a_bank_is_read_in_order_inside_a_stretch_of_the_sounder
    assert_dac_follows_cartridge_across_bank(ahead: 400)
  end

  # The bank ends inside what a wake passes over at once (the samples a wake owes, a dozen or so
  # just before the reader's place at each wake after the first).
  def test_a_recording_across_a_bank_is_read_in_order_when_the_bank_ends_inside_the_samples_a_wake_passes_over
    [250, 258, 520, 790].each { |ahead| assert_dac_follows_cartridge_across_bank(ahead: ahead) }
  end

  def test_a_recording_across_a_bank_is_read_in_order_at_another_wake_rate
    assert_dac_follows_cartridge_across_bank(ahead: 300, wakes_a_second: 25)
  end

  def test_the_checked_run_agrees_with_a_recording_across_a_bank
    program = program_of(one_note, samples: 1500, pad: pad_for_samples_ahead_of_bank_end(600))
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 90) }
  end

  # The recording's bank is shown again before the wake returns, so the wake that is held to the
  # loading pin and the tick bound is measured with that work in it.
  def test_the_bank_is_shown_again_inside_the_wake_that_is_measured
    played = play(loading_with_recording)
    inside = played.reshows.count do |at|
      entered = played.wakes.select { |clock| clock <= at }.max
      returned = played.wake_returns.select { |clock| clock >= at }.min
      entered && returned && (played.wakes.select { |clock| clock > entered }.min || Float::INFINITY) > returned
    end

    assert_operator played.reshows.size, :>=, 20
    assert_equal played.reshows.size, inside
  end

  # --- the cost ---

  def test_the_program_with_a_recorded_part_fits_the_room_a_recording_leaves
    labels, = built(one_note)
    size = Driver.with_clock_driver_built(plays_songs: true) { Driver.with_recordings(true) { Driver.program(Genesis::Runtime::Wakes.plan_of(program_of(one_note))).code.size } }

    assert_operator labels.size, :>, 0
    assert_operator size, :<=, Recording::STATE
  end

  def test_every_wake_with_a_recording_playing_is_under_the_tick_the_driver_is_held_to
    played = play(two_notes)
    longest = played.wakes.zip(played.wake_returns).map { |entered, left| left - entered }.max

    assert_operator longest / Driver::CYCLES_A_TSTATE, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end
end
