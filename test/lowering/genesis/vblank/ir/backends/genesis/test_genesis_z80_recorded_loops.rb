# frozen_string_literal: true

require "test_helper"
require "woken_by_overflow"
require "tmpdir"

# A song part whose recording has a hold point (`holds_from:`) goes round: the Z80's reader goes
# back to the hold point where it passes the recording's last byte, as the interpreter's mixer reads
# back by the recording's hold (Reference::Mixer#mix_voice), and the place is never freed. The
# recording is a ramp, so a byte read from the wrong place is a different byte; where the reader
# should be is worked out here from the chip's own count of ticks (the overflows of its first
# timer) since the note began and the step, never from the Z80's own reader.
class TestGenesisZ80RecordedLoops < Minitest::Test
  include WokenByOverflow

  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Recording = Genesis::Runtime::ClockRecordings
  Score = VBlank::Audio::Score
  Console = VBlank::Console

  RATE = 13_317
  SAMPLES = 6000
  PERIOD = 251
  # The hold point: the last thousand samples go round.
  HOLDS_FROM = 5000
  BACK = SAMPLES - HOLDS_FROM
  DATA = (0..SAMPLES).map { |index| (index * 5) % PERIOD }.freeze
  QUIET = 0x80

  Played = Data.define(:wakes, :wake_returns, :begins, :snapshots, :ticks_a, :ticks_b, :start_place)
  Snapshot = Data.define(:after_wake, :between_wakes, :register, :wakes_so_far, :unsafe)

  private def note(at, length, key: :C4, **options) = Score::Note.new(at: at, key: key, length: length, **options)
  private def song(notes, length: 60) = Score.new(tempo: 60, ticks_per_beat: 24, length: length, plays_once: true, parts: [Score::Part.new(plays: :voice, notes: notes)])
  # A note two seconds long, over a recording a quarter second long that goes round.
  private def long_note(key: :C4) = song([note(4, 48, key: key)])

  # +pad+ is a table the game reads, bytes of cartridge ahead of the recording (the recording's place
  # in the cartridge moves with it).
  private def body_of(score, wakes_a_second: 50, samples: SAMPLES, holds_from: HOLDS_FROM, pad: 0, stop_at: nil, players: 1)
    pcm = (0...samples).map { |index| ((index * 5) % PERIOD) - 128 }
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      sample :voice, pcm: pcm, rate: RATE, holds_from: holds_from
      scratch_pad = (table :scratch_pad, Array.new(pad, 1), width: :byte) if pad.positive?
      tunes = songs :music, [score]
      count = 0
      seen = 0
      connected = 0
      game_loop do
        tunes.play 0 if count == 2
        stop_music if count == stop_at
        seen = scratch_pad[0] if pad.positive?
        connected = players_connected if players > 2
        count += 1
        wait_vblank
      end
    end
  end

  private def program_of(*arguments, players: 1, **options) = VBlank.game("RECORDED LOOP", consoles: %i[genesis], players: players, &body_of(*arguments, players: players, **options)).program(console: :genesis)

  private def built(score, **options)
    body = body_of(score, **options)
    plan = Genesis::Runtime::Wakes.plan_of(VBlank.game("RECORDED LOOP", consoles: %i[genesis], &body).program(console: :genesis))
    Driver.with_clock_driver_built(plays_songs: true) do
      labels = Driver.with_recordings(:loops) { Driver.program(plan).label_addresses }
      [labels, VBlank.build("RECORDED LOOP", console: :genesis, out: nil, err: nil, &body)]
    end
  end

  # Plays the game for +frames+ frames in the emulator, keeping where the Z80 arrived at the wake
  # and the play's start, the chip's timer overflows, and what the DAC holds at each frame's end.
  private def play(score, frames: 150, samples: SAMPLES, **options)
    labels, rom = built(score, samples: samples, **options)
    path = File.join(Dir.mktmpdir("recorded_loop"), "recorded_loop.md")
    rom.write(path)
    address = rom.bytes.index(DATA.first(samples).pack("C*").b)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    names = { dac: :recording_dac_writing, wake: :wake_entry, wake_return: :wake_return, begin: :recording_begin }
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
      snapshots << Snapshot.new(after_wake: after_wake, between_wakes: arrivals[:wake].size == arrivals[:wake_return].size,
                                register: core.fm_registers.getbyte(0x2A), wakes_so_far: arrivals[:wake_return].size,
                                unsafe: core.z80_ram_read8(Driver::ROM_UNSAFE))
    end
    Played.new(wakes: arrivals[:wake], wake_returns: arrivals[:wake_return], begins: arrivals[:begin], snapshots: snapshots, ticks_a: ticks.fetch(:a), ticks_b: ticks.fetch(:b),
               start_place: 0x8000 | (address & 0x7FFF))
  end

  # The step a note's key gives, in 65536ths of a recording sample for each tick of the first timer.
  private def step_of(key)
    clock = Console::GENESIS.sample_clock(RATE)
    voice = Struct.new(:rate, :note).new(RATE, nil)
    Genesis::Runtime::Recordings.z80_fine_step(VBlank::IR::Mixing.step(voice, VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key), clock.rate), clock.rate)
  end

  # The recording's sample the reader reads on each tick from the note's first, as the interpreter's
  # mixer walks it (Reference::Mixer#mix_voice): a step a tick, the part of a sample that is over
  # carried on, and back by the hold at the end, as many times as it takes.
  private def samples_read(step, ticks, count: SAMPLES, back: BACK)
    position = 0
    fraction = 0
    Array.new(ticks) do
      at = position
      fraction += step & 0xFFFF
      position += (step >> 16) + (fraction >> 16)
      fraction &= 0xFFFF
      position -= back while position >= count
      at
    end
  end

  # Each frame that ends between two wakes after a sample was sounded: [the byte the DAC holds, the
  # byte the recording has there, the chip's ticks since the note began (to the wake the frame
  # follows)], the sample the n-th tick reads being #samples_read's.
  private def dac_against_chip_clock(played, step:, count: SAMPLES, back: BACK)
    start = played.ticks_b.min_by { |clock| (clock - played.wakes.fetch(played.wakes.rindex { |at| at <= played.begins.first })).abs }
    read = samples_read(step, 40_000, count: count, back: back)
    played.snapshots.filter_map do |snapshot|
      next unless snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.wakes_so_far.positive?

      wake = snapshot.wakes_so_far - 1
      overflow = played.ticks_b.min_by { |clock| (clock - played.wakes.fetch(wake)).abs }
      next if overflow <= start

      ticks = played.ticks_a.count { |clock| clock > start && clock <= overflow }
      [snapshot.register, DATA.fetch(read.fetch(ticks + snapshot.after_wake - 1)), ticks]
    end
  end

  private def assert_dac_follows_the_loop(played, step: step_of(:C4), count: SAMPLES, back: BACK, rounds: 3)
    checked = dac_against_chip_clock(played, step: step, count: count, back: back)

    assert_operator checked.size, :>=, 40
    assert_operator checked.map { |entry| entry[2] }.max * step, :>, (count + (rounds * back)) * 65_536, "the note goes round #{rounds} times at least"
    checked.each { |heard, truth, ticks| assert_equal truth, heard, "after #{ticks} ticks the DAC holds #{heard} where the loop has #{truth}" }
  end

  def test_a_recording_with_a_hold_point_goes_back_to_it_at_its_end_in_the_chips_own_time
    assert_dac_follows_the_loop(play(long_note))
  end

  def test_the_loop_follows_the_chips_clock_at_other_wake_rates
    [25, 40, 100].each { |rate| assert_dac_follows_the_loop(play(long_note, wakes_a_second: rate)) }
  end

  def test_the_loop_follows_the_chips_clock_at_other_pitches
    %i[C5 D4 G3].each { |key| assert_dac_follows_the_loop(play(long_note(key: key)), step: step_of(key), rounds: 1) }
  end

  def test_a_hold_that_is_longer_than_most_of_the_recording_goes_round
    played = play(long_note, holds_from: 300)

    assert_dac_follows_the_loop(played, count: SAMPLES, back: SAMPLES - 300)
  end

  # --- a recording across a bank of the cartridge ---

  # The pad that puts the recording so that +ahead+ of its samples are before the end of a 32 KB
  # bank of the cartridge, which the Z80 sees one at a time: found from where the recording sits
  # with a pad of one.
  private def pad_for_samples_ahead_of_bank_end(ahead, samples: SAMPLES, **options)
    _, rom = built(long_note, pad: 2, samples: samples, holds_from: samples - BACK, **options)
    at = rom.bytes.index(DATA.first(samples).pack("C*").b) & 0x7FFF
    2 + ((0x8000 - ahead - at) % 0x8000)
  end

  private def play_across_a_bank(ahead, samples: SAMPLES, **options)
    played = play(long_note, pad: pad_for_samples_ahead_of_bank_end(ahead, samples: samples, **options), samples: samples, holds_from: samples - BACK, **options)
    assert_equal 0x10000 - ahead, played.start_place, "the recording has #{ahead} samples before its bank's end"
    played
  end

  # The bank ends inside the hold (the loop goes back into the bank before), before it (the hold
  # is all in the next bank), a few samples before the recording's end, at its very last byte and
  # a byte past it (the end is inside the window).
  #
  # A recording starts at an odd place of the cartridge here, so the samples ahead of the bank's end
  # are odd, and a recording of 6001 samples is the one whose last byte is the bank's last.
  def test_a_loop_across_a_bank_follows_the_chips_clock
    [[5501, SAMPLES], [3001, SAMPLES], [5991, SAMPLES], [SAMPLES + 1, SAMPLES], [SAMPLES + 1, SAMPLES + 1]].each do |ahead, samples|
      assert_dac_follows_the_loop(play_across_a_bank(ahead, samples: samples), count: samples, back: BACK)
    end
  end

  def test_a_loop_across_a_bank_follows_the_chips_clock_at_another_wake_rate
    [[5501, SAMPLES], [SAMPLES + 1, SAMPLES + 1]].each do |ahead, samples|
      assert_dac_follows_the_loop(play_across_a_bank(ahead, samples: samples, wakes_a_second: 25), count: samples, back: BACK)
    end
  end

  # --- the checked run, the log and the place ---

  def test_the_checked_run_agrees_that_the_recording_sounds_for_the_whole_note
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(long_note), frames: 150) }

    assert_equal %i[voice], run.moments.flat_map(&:sounding).uniq
    assert_operator run.moments.count { |moment| moment.sounding.include?(:voice) }, :>=, 100
  end

  def test_the_checked_run_agrees_with_a_loop_across_a_bank
    program = program_of(long_note, pad: pad_for_samples_ahead_of_bank_end(5501))
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 150) }
  end

  # The game reads how many players are connected, which makes the build read the Team Player at
  # all: a game that names four players and reads none of them reads no tap.
  def test_the_game_beside_a_team_player_reads_the_team_player
    assert Genesis::Runtime::Frame.reads_team_player?(program_of(long_note, players: 4))
  end

  # Four players on a Team Player: the controllers are read for several lines of the screen each
  # frame, with the Z80 stopped while a recording sounds. The recording is where the chip's clock
  # has it all the same (the checked run holds the sounding to the interpreter's).
  def test_the_checked_run_agrees_with_a_loop_beside_a_team_player
    program = program_of(long_note, players: 4)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: 150) }
  end

  def test_the_z80_logs_what_the_interpreter_logs_for_a_note_that_goes_round
    program = program_of(long_note)
    z80 = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: 150) }.z80_log.entries
    interpreter = VBlank::IR::Backends::Reference.new.run(program, frames: 150).audio

    assert_operator z80.size, :>=, 3
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
  end

  # A note a rest ends silences the DAC and frees the place, as one that does not go round.
  def test_a_rest_silences_a_recording_that_goes_round
    played = play(song([note(4, 24)], length: 40), frames: 110)

    assert_equal QUIET, played.snapshots.last.register
  end

  # The 68000 stops the Z80 for the pad rather than ask it to keep off the cartridge for as long as
  # a recording plays, which a loop does until its note's rest.
  def test_the_z80_is_stopped_for_the_pad_for_the_whole_of_a_loop_and_asked_to_keep_off_after
    played = play(song([note(4, 24)], length: 40), frames: 110)
    playing = played.snapshots.each_index.select { |at| played.snapshots.fetch(at).between_wakes && played.snapshots.fetch(at).register.positive? && played.snapshots.fetch(at).register != QUIET }

    assert_operator playing.size, :>=, 40
    assert_equal [Genesis::Runtime::Recordings::UNSAFE_STOPPED], playing.map { |at| played.snapshots.fetch(at).unsafe }.uniq
    assert_equal 0, played.snapshots.last.unsafe
  end

  # --- what is refused, in plain words ---

  private def build_error(**options)
    assert_raises(Genesis::Lowering::NotMadeYet) do
      Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED LOOP", console: :genesis, out: nil, err: nil, &body_of(long_note, **options)) }
    end
  end

  def test_a_hold_shorter_than_what_a_wake_reads_is_refused
    assert_match(/only 10 samples/, build_error(holds_from: SAMPLES - 10).message)
  end

  # --- the cost ---

  # The longest wake of loading_with_loop, as measured in the emulator: exact, so a wake
  # that grows fails and one that shrinks is recorded.
  LOADING_WAKE_PIN_TSTATES = 29_034

  private def bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = VBlank::Audio::FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  # Two FM parts that load their instruments on the tick a recorded note starts on, with the note
  # going round for the rest of the song: the heaviest wake a recorded part can be in, and the
  # wakes after it that find the place with the loop in them.
  private def loading_with_loop
    Score.new(tempo: 60, ticks_per_beat: 24, length: 60, plays_once: true,
              parts: [Score::Part.new(plays: bell, notes: [note(0, 3), note(6, 3, instrument: organ)]),
                      Score::Part.new(plays: organ, notes: [note(0, 6, volume: 8)]),
                      Score::Part.new(plays: :voice, notes: [note(0, 48)])])
  end

  def test_the_wake_that_loads_instruments_beside_a_loop_holds_the_loading_pin
    played = play(loading_with_loop)
    longest = played.wakes.zip(played.wake_returns).map { |entered, left| left - entered }.max / Driver::CYCLES_A_TSTATE

    assert_equal LOADING_WAKE_PIN_TSTATES, longest
  end

  def test_every_wake_with_a_loop_playing_is_under_the_tick_the_driver_is_held_to
    played = play(long_note)
    longest = played.wakes.zip(played.wake_returns).map { |entered, left| left - entered }.max

    assert_operator longest / Driver::CYCLES_A_TSTATE, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  def test_the_program_with_a_loop_fits_the_room_the_recordings_state_leaves
    plan = Genesis::Runtime::Wakes.plan_of(program_of(long_note))
    size = Driver.with_clock_driver_built(plays_songs: true) { Driver.with_recordings(:loops) { Driver.program(plan).code.size } }

    assert_operator size, :<=, Recording::GLIDE_STATE
  end
end
