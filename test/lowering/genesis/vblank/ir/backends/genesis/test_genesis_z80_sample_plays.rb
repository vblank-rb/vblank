# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A recording the game plays itself (`play_sample` and `stop_sample`, or a recording's `play` and
# `stop`), in a game whose songs the Z80 song player plays (Runtime::ClockPlayer with
# Runtime::ClockRecordings). The game asks through the 68000's ring of requests, as it asks for a
# `beep`. The Z80 logs the play where it takes the request, starts the recording in that wake
# (the way a recorded note starts), and drops a play asked for while the chip's one place for
# recordings is sounding, as the interpreter's mixer drops a play that finds every voice busy
# (the Genesis has one). A stop frees the place if the recording it names is the one sounding, or if
# it names none.
#
# The recording is a ramp that goes round every 251 samples, so a byte read from the wrong place is
# a different byte. The log is the interpreter's, entry for entry, and the checked run agrees on
# which recording sounds at every frame.
class TestGenesisZ80SamplePlays < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Disagreement = VBlank::IR::Backends::RunComparison::Disagreement
  Driver = Genesis::Runtime::ClockDriver
  Recording = Genesis::Runtime::ClockRecordings
  Score = VBlank::Audio::Score

  RATE = 13_317
  SAMPLES = 6000
  PERIOD = 251
  DATA = (0...SAMPLES).map { |index| (index * 5) % PERIOD }.freeze
  QUIET = 0x80
  # The longest wake of a song that loads instruments beside a play, as measured in the emulator:
  # exact, so a wake that grows fails and one that shrinks is recorded. The wake is a song
  # tick that loads FM instruments. Its time is more than the work in it, because the chip is
  # polled while it is busy: a shorter load before this wake moves where the chip's busy time ends
  # in the wake, and so how long the polling lasts. The work in the wake is the same as with any
  # other length of load before it.
  LOADING_WAKE_PIN_TSTATES = 25_941
  TICK_PIN_TSTATES = 15_640
  FRAMES = 130
  PASSES_TO_ASK_ON = [6, 7, 9].freeze

  Played = Data.define(:frames, :dac_writes, :wakes, :wake_returns, :begins, :log_mades, :snapshots, :start_place)
  Snapshot = Data.define(:place, :fraction, :after_wake, :between_wakes, :register, :playing_row, :wakes_so_far)

  private def note(at, length, key: :C4, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # A song with a part of square notes, which the Z80 plays beside the recording.
  private def song(length: 400) = Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [Score::Part.new(notes: [note(1, 300, volume: 9)])])

  private def bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = VBlank::Audio::FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  # Two FM parts that load their instruments on the tick the game's play is asked on: the heaviest
  # wake a song can be in.
  private def loading_song
    Score.new(tempo: 60, ticks_per_beat: 24, length: 400, plays_once: true,
              parts: [Score::Part.new(plays: bell, notes: [note(0, 3), note(24, 3, instrument: organ)]),
                      Score::Part.new(plays: organ, notes: [note(0, 6, volume: 8)])])
  end

  # +asks+ are [pass, :play or :stop, which recording], in the order the game asks them; a stop with
  # no recording stops them all. At most three passes for each kind of ask, since the game is plain
  # Ruby that is walked as it plays, not unrolled from a list.
  private def passes_for(asks, what, which) = [*asks.filter_map { |at, kind, name| at if kind == what && name == which }, -1, -1, -1].first(3)

  private def body_of(asks, score: song, wakes_a_second: 50, loop: false, holds_from: nil, samples: SAMPLES)
    pcm = (0...samples).map { |index| ((index * 5) % PERIOD) - 128 }
    play_voice0, play_voice1, play_voice2 = passes_for(asks, :play, :voice)
    play_other0, play_other1, play_other2 = passes_for(asks, :play, :other)
    stop_voice0, stop_voice1, stop_voice2 = passes_for(asks, :stop, :voice)
    stop_other0, stop_other1, stop_other2 = passes_for(asks, :stop, :other)
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      voice = sample :voice, pcm: pcm, rate: RATE, holds_from: holds_from
      other = sample :other, pcm: pcm.reverse, rate: RATE
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        voice.play(loop: loop) if count == play_voice0 || count == play_voice1 || count == play_voice2
        other.play if count == play_other0 || count == play_other1 || count == play_other2
        voice.stop if count == stop_voice0 || count == stop_voice1 || count == stop_voice2
        other.stop if count == stop_other0 || count == stop_other1 || count == stop_other2
        count += 1
        wait_vblank
      end
    end
  end

  private def program_of(...) = VBlank.game("SAMPLE PLAYS", consoles: %i[genesis], &body_of(...)).program(console: :genesis)

  private def built(asks, **options)
    body = body_of(asks, **options)
    program = VBlank.game("SAMPLE PLAYS", consoles: %i[genesis], &body).program(console: :genesis)
    plan = Genesis::Runtime::Wakes.plan_of(program)
    Driver.with_clock_driver_built(plays_songs: true) do
      rom = VBlank.build("SAMPLE PLAYS", console: :genesis, out: nil, err: nil, &body)
      [Driver.built_like(rom.built.code) { Driver.program(plan).label_addresses }, rom]
    end
  end

  private def read_word(core, at) = core.z80_ram_read8(at) | (core.z80_ram_read8(at + 1) << 8)

  # Plays the game for +frames+ frames in the emulator, keeping where the Z80 arrived at the labels
  # that matter and, at the end of each frame, where the reader was left and what the DAC holds.
  private def play(asks, frames: FRAMES, **options)
    labels, rom = built(asks, **options)
    path = File.join(Dir.mktmpdir("sample_plays"), "sample_plays.md")
    rom.write(path)
    samples = options.fetch(:samples, SAMPLES)
    address = rom.bytes.index(DATA.first(samples).pack("C*").b)
    start_place = 0x8000 | (address & 0x7FFF)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    names = { dac: :recording_dac_writing, wake: :wake_entry, wake_return: :wake_return, begin: :recording_begin, log: :log_made }
    core.watch_z80_arrivals(names.values.map { |name| labels.fetch(name) })
    by_address = names.to_h { |key, name| [labels.fetch(name), key] }
    arrivals = Hash.new { |hash, key| hash[key] = [] }
    snapshots = []
    frames.times do
      core.run_frame
      core.take_z80_arrivals.last.each { |at, clock| arrivals[by_address.fetch(at)] << clock }
      after_wake = arrivals[:dac].count { |clock| clock > (arrivals[:wake_return].last || 0) }
      snapshots << Snapshot.new(place: read_word(core, Recording::KEPT_PLACE) - start_place, fraction: read_word(core, Recording::MODEL_FRACTION), after_wake: after_wake,
                                between_wakes: arrivals[:wake].size == arrivals[:wake_return].size, register: core.fm_registers.getbyte(0x2A),
                                playing_row: read_word(core, Recording::PLAYING_ROW), wakes_so_far: arrivals[:wake_return].size)
    end
    Played.new(frames: frames, dac_writes: arrivals[:dac], wakes: arrivals[:wake], wake_returns: arrivals[:wake_return], begins: arrivals[:begin],
               log_mades: arrivals[:log], snapshots: snapshots, start_place: start_place)
  end

  private def z80_log_of(program, frames)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
  end

  private def sample_entries(entries) = entries.select { |entry| %i[sample stop_sample].include?(entry.first) }

  PLAY_AND_STOP = [[6, :play, :voice], [40, :stop, :voice], [60, :play, :voice]].freeze

  # --- the log and the checked run ---

  def test_the_z80_logs_what_the_interpreter_logs_for_plays_and_stops
    program = program_of(PLAY_AND_STOP)
    z80 = z80_log_of(program, 120)
    interpreter = VBlank::IR::Backends::Reference.new.run(program, frames: 120).audio

    assert_equal [[:sample, :voice], [:stop_sample], [:sample, :voice]], sample_entries(z80)
    assert_equal interpreter, z80
  end

  def test_a_play_asked_for_while_the_recording_sounds_is_logged_and_not_heard
    asks = [[6, :play, :voice], [10, :play, :other]]
    program = program_of(asks)
    z80 = z80_log_of(program, 60)
    played = play(asks, frames: 60)

    assert_equal [[:sample, :voice], [:sample, :other]], sample_entries(z80)
    assert_equal 1, played.begins.size, "the second play found the place busy and did not start"
    assert_equal VBlank::IR::Backends::Reference.new.run(program, frames: 60).audio, z80
  end

  def test_the_checked_run_agrees_on_which_recording_sounds_at_every_frame
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(PLAY_AND_STOP), frames: 120) }

    assert_equal %i[voice], run.moments.flat_map(&:sounding).uniq
    assert_operator run.moments.count { |moment| moment.sounding == %i[voice] }, :>=, 30
  end

  def test_the_checked_run_agrees_when_a_play_is_dropped_and_when_another_recording_is_stopped
    asks = [[6, :play, :voice], [10, :play, :other], [14, :stop, :other], [50, :play, :other], [70, :stop, :other]]
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(asks), frames: 100) }

    assert_equal %i[voice other], run.moments.flat_map(&:sounding).uniq
  end

  # The Z80 hears a request at its next wake, and the interpreter logs and mixes the play or stop at
  # that wake too, as it does a beep (Reference::SoundProgram). So the Z80's log and the recording
  # sounding at every moment equal the interpreter's with nothing allowed, however the song's notes
  # fall between the pass that asks and the wake that hears it.
  def test_the_z80_log_and_moments_equal_the_interpreters_when_a_song_note_falls_between_the_ask_and_the_wake
    asks = [[8, :play, :voice], [30, :stop, :voice]]

    [50, 25, 100].each do |rate|
      program = program_of(asks, wakes_a_second: rate)
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 60) }
      interpreter = VBlank::IR::Backends::Reference.new.recording_calls_heard_at_wake.run(program, frames: 60).audio

      assert_equal %i[voice], run.moments.flat_map(&:sounding).uniq, "at #{rate} wakes a second"
      assert_equal interpreter, run.z80_log.entries, "at #{rate} wakes a second"
    end
  end

  # A play asked for on each of the passes, and stopped twelve passes on, holds the checked run's
  # bounds at every wake rate, 25 a second included.
  def test_the_checked_run_holds_a_play_and_a_stop_at_each_wake_rate_on_each_pass
    [25, 40, 50, 100].each do |rate|
      PASSES_TO_ASK_ON.each do |at|
        Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of([[at, :play, :voice], [at + 12, :stop, :voice]], wakes_a_second: rate), frames: 60) }
      end
    end
  end

  # --- what the DAC receives ---

  private def frames_with_byte_to_check(played)
    played.snapshots.select { |snapshot| snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place.positive? }
  end

  def test_the_dac_holds_the_cartridges_byte_the_reader_is_at_in_each_frame
    checked = frames_with_byte_to_check(play([[6, :play, :voice]], frames: 50))

    assert_operator checked.size, :>=, 8
    checked.each do |snapshot|
      at = snapshot.place + snapshot.after_wake - 1
      assert_equal DATA.fetch(at), snapshot.register, "the DAC holds #{snapshot.register} where the cartridge's byte #{at} is #{DATA.fetch(at)}"
    end
  end

  def test_a_play_starts_in_the_wake_that_takes_its_request_and_logs_it
    played = play([[6, :play, :voice]], frames: 40)
    logged_at = played.log_mades.fetch(1) # [:enabled] is the first entry
    wake = played.wakes.each_index.reverse_each.find { |at| played.wakes.fetch(at) <= logged_at }

    assert_equal 1, played.begins.size
    assert_operator played.begins.first, :>=, played.wakes.fetch(wake)
    assert_operator played.begins.first, :<=, played.wake_returns.fetch(wake)
  end

  def test_a_play_after_the_recording_ran_out_starts_again_from_its_first_sample
    played = play([[6, :play, :voice], [60, :play, :voice]], frames: 100)
    places = frames_with_byte_to_check(played).map(&:place)

    assert_equal 2, played.begins.size
    assert_operator places.each_cons(2).count { |one, other| other < one }, :>=, 1, "the reader goes back to the start"
  end

  # --- a stop ---

  def test_a_stop_silences_the_dac_and_stops_the_reader
    played = play([[6, :play, :voice], [14, :stop, :voice]], frames: 40)

    assert_equal QUIET, played.snapshots.last.register
    assert_equal 0, played.snapshots.last.playing_row
    assert_operator played.dac_writes.size, :<, 2500, "it did not play to its end (6000 samples)"
    assert_operator played.dac_writes.size, :>=, 1000
  end

  def test_a_stop_for_another_recording_leaves_the_sounding_one_playing
    played = play([[6, :play, :voice], [14, :stop, :other]], frames: 28)

    assert_operator played.dac_writes.size, :>=, 3000
    assert_operator played.snapshots.last.playing_row, :>, 0
  end

  def test_a_stop_with_nothing_sounding_writes_nothing_to_the_dac
    played = play([[2, :stop, :voice], [6, :play, :other], [30, :stop, :voice]], frames: 20)

    assert_equal 0, played.snapshots[3].register, "the DAC is untouched while nothing has played"
    assert_operator played.dac_writes.size, :>=, 1000
    assert_operator played.snapshots.last.playing_row, :>, 0, "a stop of another recording leaves the sounding one"
  end

  # --- what a game that asks for more is told ---

  def test_a_recording_that_loops_is_refused_in_plain_words
    error = assert_raises(Genesis::Lowering::NotMadeYet) { built([[6, :play, :voice]], loop: true) }

    assert_match(/goes round|loop/, error.message)
  end

  def test_a_recording_with_a_hold_point_is_refused_in_plain_words
    error = assert_raises(Genesis::Lowering::NotMadeYet) { built([[6, :play, :voice]], holds_from: 100) }

    assert_match(/goes round again|hold point/, error.message)
  end

  # --- the cost of a wake ---

  private def longest_wake_tstates(played) = played.wakes.zip(played.wake_returns).map { |entered, left| left - entered }.max / Driver::CYCLES_A_TSTATE

  def test_the_wake_that_loads_instruments_and_takes_a_play_holds_the_loading_pin
    played = play([[2, :play, :voice]], score: loading_song, frames: 60)

    assert_equal 1, played.begins.size
    assert_equal LOADING_WAKE_PIN_TSTATES, longest_wake_tstates(played)
  end

  def test_every_wake_with_a_play_and_a_stop_holds_the_tick_bound
    played = play(PLAY_AND_STOP, frames: 100)
    returned = played.wakes.zip(played.wake_returns).reject { |entered, left| entered.nil? || left.nil? }
    longest = returned.map { |entered, left| left - entered }.max / Driver::CYCLES_A_TSTATE

    assert_operator longest, :<=, TICK_PIN_TSTATES
  end
end
