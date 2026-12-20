# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require "lowering/genesis/vblank/ir/backends/genesis/test_genesis_z80_song_player"

# A recording played by the Z80 song player (Runtime::ClockRecordings): the FM chip's first timer is
# the sample clock, the poll sounds a byte of the recording on each of its ticks, and each wake
# passes the reader over the samples it covered, so the recording is where the chip's own clock has
# it. This is the skeleton of the recorded part: the recording is started by a request written into
# the Z80's memory, and its bytes are any bytes of the cartridge, so what is held is the clock, the
# skip, the cost and the room, before anything is built on them (a song's recorded notes come
# after).
#
# The truth is the chip's own: the console's clock at each overflow of its two timers
# (Core#take_timer_overflows). A recording at its natural rate reads one byte a tick of Timer A, so
# where it should be at a wake is the count of those ticks since it began, and what a wake must pay
# is the count in the interval it ends.
class TestGenesisZ80RecordingsSkeleton < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Recording = Genesis::Runtime::ClockRecordings
  Score = VBlank::Audio::Score
  FMInstrument = VBlank::Audio::FMInstrument

  CYCLES_A_TSTATE = Driver::CYCLES_A_TSTATE
  # The recording's bytes: the cartridge from here, in the window's fifth bank.
  START_ADDRESS = 0x20000
  SAMPLES = 14_000
  # Timer A's tick, in the Z80's T-states (a sample of the console's usual rate).
  TICK_TSTATES = 268.8

  Played = Data.define(:dac_writes, :wakes, :wake_returns, :ticks_a, :ticks_b, :snapshots, :unsafe_snapshots, :first_wake)
  Snapshot = Data.define(:frame, :place, :expected, :wakes_so_far, :between_wakes)

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  # One square note held for a while: its wakes are the driver's own and a note's.
  private def light_song
    Score.new(tempo: 60, ticks_per_beat: 24, length: 24, plays_once: true, parts: [Score::Part.new(notes: [note(1, :C4, 20)], volume: 8)])
  end

  # Two FM parts that load their instruments again each time the song comes round, and a square
  # part: the heaviest wakes the player makes (an instrument loaded,
  # ClockTestGenesisZ80SongPlayer::OUR_LONGEST_LOADING_TICK_TSTATES).
  private def loading_song
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12, loop_from: 4,
              parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 3), note(4, :E4, 2, instrument: organ), note(8, :G4, 3, volume: 8)]),
                      Score::Part.new(plays: organ, notes: [note(0, :C3, 6, volume: 8), note(6, :G3, 3, volume: 0), note(9, :A3, 3)]),
                      Score::Part.new(notes: [note(2, :G4, 3), note(7, :A4, 1)])])
  end

  private def game_body(score, wakes_a_second)
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes_a_second
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
  end

  # Builds the game with the player as +recordings+ says: [the Z80's labels, the cartridge].
  private def built(score, wakes_a_second, recordings:, sounder_nops: 0, pad_bytes: 0)
    body = game_body(score, wakes_a_second)
    plan = Genesis::Runtime::Wakes.plan_of(VBlank.game("RECORDING SKELETON", consoles: %i[genesis], &body).program(console: :genesis))
    Driver.with_clock_driver_built(plays_songs: true, sounder_pad_nops: sounder_nops, program_pad_bytes: pad_bytes) do
      Driver.with_recordings(recordings) do
        [Driver.program(plan).label_addresses, VBlank.build("RECORDING SKELETON", console: :genesis, out: nil, err: nil, &body)]
      end
    end
  end

  private def read_word(core, at) = core.z80_ram_read8(at) | (core.z80_ram_read8(at + 1) << 8)

  # Plays a recording from the cartridge's bytes for +frames+ frames, asked for once the song is
  # under way, and reads back every arrival and overflow the emulator logged. Nothing is asked for
  # when
  # +samples+ is nought.
  private def play(score, wakes_a_second: 50, samples: SAMPLES, frames: 100, recordings: true, sounder_nops: 0, pad_bytes: 0)
    labels, cartridge = built(score, wakes_a_second, recordings: recordings, sounder_nops: sounder_nops, pad_bytes: pad_bytes)
    path = File.join(Dir.mktmpdir("recording"), "recording.md")
    cartridge.write(path)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    core.run_frame
    core.take_timer_overflows
    dac = labels.fetch(:recording_dac_written, 0xFFF0)
    wake = labels.fetch(:wake_entry)
    wake_return = labels.fetch(:wake_return)
    core.watch_z80_arrivals([dac, wake, wake_return])
    ticks_a = []
    ticks_b = []
    119.times do
      core.run_frame
      core.take_timer_overflows.last.each { |timer, clock| (timer == :a ? ticks_a : ticks_b) << clock }
    end
    core.take_z80_arrivals
    start_asked(core, samples, wakes_a_second) if samples.positive?
    played_frames(core, frames, dac, wake, wake_return, ticks_a, ticks_b, samples)
  end

  # The recording is read a whole sample a tick, so a wake that covers a gap of ticks moves it four
  # samples for each tick of the first timer, nought of a sample over.
  private def start_asked(core, samples, wakes_a_second)
    bank = START_ADDRESS >> 15
    place = 0x8000 | (START_ADDRESS & 0x7FFF)
    { Recording::ASKED_BANK => bank, Recording::ASKED_PLACE => place, Recording::ASKED_COUNT => samples }.each do |at, value|
      core.z80_ram_write8(at, value & 0xFF)
      core.z80_ram_write8(at + 1, value >> 8)
    end
    gap = Driver.wake_gap_ticks(Genesis::Runtime::Wakes.plan_of(VBlank.game("RECORDING SKELETON", consoles: %i[genesis], &game_body(light_song, wakes_a_second)).program(console: :genesis)))
    step_and_advances = [0, 0, 1] + [gap, gap + 1].flat_map { |ticks| [0, 0, *[ticks * Recording::SAMPLES_A_TICK].flat_map { |samples_moved| [samples_moved & 0xFF, samples_moved >> 8] }] }
    step_and_advances.each_with_index { |byte, offset| core.z80_ram_write8(Recording::ASKED_STEP + offset, byte) }
    core.z80_ram_write8(Recording::ASKED, 1)
  end

  private def played_frames(core, frames, dac, wake, wake_return, ticks_a, ticks_b, samples)
    dac_writes = []
    wakes = []
    wake_returns = []
    snapshots = []
    unsafe = []
    frames.times do |frame|
      core.run_frame
      core.take_z80_arrivals.last.each { |at, clock| (at == dac ? dac_writes : at == wake ? wakes : wake_returns) << clock if [dac, wake, wake_return].include?(at) }
      core.take_timer_overflows.last.each { |timer, clock| (timer == :a ? ticks_a : ticks_b) << clock }
      snapshots << Snapshot.new(frame: frame, place: read_word(core, Recording::KEPT_PLACE), expected: core.z80_ram_read8(Recording::EXPECTED) * Recording::SAMPLES_A_TICK, wakes_so_far: wake_returns.size, between_wakes: wakes.size == wake_returns.size)
      unsafe << core.z80_ram_read8(Genesis::Runtime::ClockDriver::ROM_UNSAFE)
    end
    Played.new(dac_writes: dac_writes, wakes: wakes, wake_returns: wake_returns, ticks_a: ticks_a, ticks_b: ticks_b, snapshots: snapshots,
               unsafe_snapshots: unsafe, first_wake: samples)
  end

  # The count of Timer A's ticks after +from+ up to and including +to+ (the console's clock).
  private def ticks_between(played, from, to) = played.ticks_a.count { |clock| clock > from && clock <= to }

  # Where each wake that began a frame's snapshot sits among Timer B's overflows: the wake that
  # began the play is the nearest overflow to its arrival, and the ones after it follow one overflow
  # each (the clock logs an overflow as the sample it ran out in ends, so an arrival can be a few
  # clock units before its own).
  private def overflow_of_each_wake(played)
    first = played.ticks_b.each_index.min_by { |at| (played.ticks_b[at] - played.wakes.first).abs }
    played.wakes.each_index.map { |wake| first + wake }
  end

  # For each wake after the one that began the play, while the recording lasts: [the position the
  # reader should be at, the position it is at, the samples the interval after the wake holds, the
  # samples the Z80 expected for it].
  private def wake_checks(played)
    overflow = overflow_of_each_wake(played)
    start = played.ticks_b.fetch(overflow.first)
    place = 0x8000 | (START_ADDRESS & 0x7FFF)
    checks = []
    previous = 0
    played.snapshots.each do |snapshot|
      # A frame that holds two wakes (at a hundred a second) is read after the second, so it says
      # nothing of the first.
      moved = snapshot.wakes_so_far - previous
      previous = snapshot.wakes_so_far
      # ...and a frame that ends inside a wake reads what the wake has stored so far.
      next unless moved == 1 && snapshot.between_wakes

      at = snapshot.wakes_so_far - 1
      next unless played.ticks_b[overflow[at] + 1] && snapshot.place - place < SAMPLES - 300

      checks << [ticks_between(played, start, played.ticks_b.fetch(overflow[at])), snapshot.place - place,
                 ticks_between(played, played.ticks_b.fetch(overflow[at]), played.ticks_b.fetch(overflow[at] + 1)), snapshot.expected]
    end
    checks
  end

  # The runs of DAC writes with no wake or stop between them (a gap of a tick and a half or more
  # ends one), each held to the chip's own count of Timer A's overflows: a write for every
  # overflow, none lost. A sounder that takes longer than the tick catches each flag later and
  # never leaves a gap long enough to end a run, so only the count shows it.
  private def runs_of_dac_writes(played)
    tick = played.ticks_a.each_cons(2).map { |one, other| other - one }.sort.then { |gaps| gaps[gaps.size / 2] }
    runs = played.dac_writes.each_with_object([[]]) do |clock, all|
      all << [] if all.last.any? && (clock - all.last.last) > 1.5 * tick
      all.last << clock
    end
    [runs.select { |run| run.size >= 20 }, tick]
  end

  private def overflows_of_a_run(played, run, tick) = played.ticks_a.count { |clock| clock > run.first - tick && clock <= run.last }

  def test_every_tick_of_the_sample_clock_is_sounded_where_nothing_stops_the_z80
    played = play(light_song)
    runs, tick = runs_of_dac_writes(played)

    assert_operator runs.size, :>=, 20
    runs.each { |run| assert_equal run.size, overflows_of_a_run(played, run, tick), "a run of #{run.size} writes starting at #{run.first}" }
  end

  # The nearest wrong: a sounder longer than the tick by four NOPs. The sounder has the slack of
  # three (its cycle is then 268 of the 268.8 T-states); four make 272, which keeps the gaps of
  # the steady run under a tick and a half and the mean of them near the tick.
  def test_a_sounder_that_takes_longer_than_the_tick_loses_ticks_the_run_check_finds
    played = play(light_song, sounder_nops: 4)
    runs, tick = runs_of_dac_writes(played)

    assert_operator runs.count { |run| overflows_of_a_run(played, run, tick) > run.size }, :>=, 1
  end

  def test_the_reader_is_where_the_chips_own_ticks_say_at_every_wake
    played = play(light_song)
    checks = wake_checks(played)

    assert_operator checks.size, :>=, 40
    checks.each_with_index { |(truth, position, _), wake| assert_equal truth, position, "wake #{wake}: the reader is #{position - truth} samples from where the chip's clock has it" }
  end

  def test_each_wake_expects_the_samples_the_interval_it_begins_holds
    played = play(light_song)
    checks = wake_checks(played)

    assert_operator checks.size, :>=, 40
    checks.each_with_index { |(_, _, interval, expected), wake| assert_equal interval, expected, "wake #{wake} expected #{expected} of #{interval}" }
  end

  def test_the_expected_samples_are_a_whole_number_of_timer_b_ticks_that_alternate_as_the_wake_rate_asks
    played = play(light_song, wakes_a_second: 60)
    expected = wake_checks(played).map(&:last).uniq.sort

    assert_equal [0], expected.map { |samples| samples % Recording::SAMPLES_A_TICK }.uniq
    assert_operator expected.size, :>=, 2
  end

  # A wake of the loading song at a hundred and twenty a second runs past the next overflow of
  # Timer B, which the write that clears the flag would lose, leaving the recording a whole gap
  # behind for the rest of the note. The wake that runs on shows the flag up again and the next
  # wake moves the reader for both gaps.
  #
  # The Z80 program ends in 0 to 64 NOPs, which move where the first wake falls against Timer B
  # without changing what runs: a wake can enter before its own overflow is logged or after it.
  PROGRAM_PADS = [0, 8, 12, 24, 40, 64].freeze

  def test_a_wake_that_runs_past_the_next_overflow_of_timer_b_leaves_the_reader_in_place
    PROGRAM_PADS.each { |pad| assert_reader_in_place_past_overflow(pad) }
  end

  private def assert_reader_in_place_past_overflow(pad)
    played = play(loading_song, wakes_a_second: 120, frames: 130, pad_bytes: pad)
    longest = played.wakes.zip(played.wake_returns).filter_map { |entered, left| (left - entered) / CYCLES_A_TSTATE.to_f if left }.max
    start = played.ticks_b.min_by { |clock| (clock - played.wakes.first).abs }
    place = 0x8000 | (START_ADDRESS & 0x7FFF)
    checks = played.snapshots.filter_map do |snapshot|
      # A place of nought is a recording over (the reader keeps none).
      live = snapshot.place.positive? && snapshot.place - place < SAMPLES - 300
      next unless snapshot.between_wakes && snapshot.wakes_so_far.positive? && live

      # The overflow a wake was woken by is the nearest one to its entry: the core logs an
      # overflow as the chip sample it ran out in ends (up to 1008 cycles on), so a wake that
      # sees the flag can enter before its overflow is logged, and a window of a few cycles
      # would pick the overflow before.
      woken_by = played.ticks_b.min_by { |clock| (clock - played.wakes.fetch(snapshot.wakes_so_far - 1)).abs }
      [ticks_between(played, start, woken_by), snapshot.place - place]
    end

    assert_operator longest, :>, 29_800, "a wake longer than the gap at 120 a second (pad #{pad})"
    assert_operator checks.size, :>=, 20
    # The two gaps of the interval after a wake that ran on can differ by a tick of Timer B, which
    # is four samples; a reader a whole gap behind is hundreds.
    checks.each_with_index { |(truth, position), frame| assert_in_delta truth, position, Recording::SAMPLES_A_TICK, "pad #{pad}, frame #{frame}: the reader is #{position - truth} samples from where the chip's clock has it" }
  end

  def test_the_wakes_the_reader_is_right_at_hold_for_other_wake_rates
    [25, 60, 100].each do |rate|
      checks = wake_checks(play(light_song, wakes_a_second: rate))

      assert_operator checks.size, :>=, 10, "the recording lasted through #{checks.size} wakes at #{rate} a second"
      assert_equal checks.map(&:first), checks.map { |check| check[1] }, "at #{rate} wakes a second"
    end
  end

  # A sample is written on each tick of Timer A outside the wakes: what the interval holds is the
  # writes it saw plus the samples the wake covered (a wake of so many T-states covers that many
  # over 268.8, and a few more at its two ends).
  def test_no_tick_of_the_sample_clock_is_lost_outside_a_wake
    played = play(light_song)
    overflow = overflow_of_each_wake(played)
    lost = []
    played.wakes.each_index do |wake|
      next if wake.zero? || wake > 45

      from = played.wakes.fetch(wake)
      to = played.wakes.fetch(wake + 1)
      interval = ticks_between(played, played.ticks_b.fetch(overflow.fetch(wake)), played.ticks_b.fetch(overflow.fetch(wake) + 1))
      written = played.dac_writes.count { |clock| clock > from && clock <= to }
      covered = ((played.wake_returns.fetch(wake) - from) / CYCLES_A_TSTATE / TICK_TSTATES).ceil
      lost << [wake, interval - written - covered]
    end

    assert_operator lost.size, :>=, 40
    assert_empty(lost.reject { |_, extra| extra.between?(-1, 3) }, "ticks neither sounded nor covered by the wake: #{lost.reject { |_, extra| extra.between?(-1, 3) }}")
  end

  def test_outside_a_wake_the_dac_is_written_once_a_tick_and_a_stop_for_the_controllers_is_the_longest_gap
    played = play(light_song)
    gaps = played.dac_writes.each_cons(2).filter_map do |from, to|
      (to - from) / CYCLES_A_TSTATE.to_f unless played.wakes.any? { |wake| wake > from && wake < to }
    end

    assert_operator gaps.size, :>=, 10_000
    # The poll that sees the flag turns every 30 T-states, so a write comes a turn early or late
    # (two gaps, a turn apart, around the tick); the mean of the gaps that are not a stop is the
    # tick. (The median is one of the two gaps, whichever the sounder's length favours.)
    steady = gaps.select { |gap| gap < 1.5 * TICK_TSTATES }
    assert_in_delta TICK_TSTATES, steady.sum / steady.size, 2
    # The longest stop measured in this run is 562 T-states: the 68000 stops the Z80 for its read of
    # the controllers once a frame (rt_z80_kept_off_for_pad, its stopped path), a little over two
    # ticks.
    assert_operator gaps.max, :<=, 2.5 * TICK_TSTATES
  end

  # The DAC is quiet for the length of the wake and a tick at its two ends. Retail's gap across a
  # music tick, in its own driver on this console: 4,053 T-states with its title tune, 9,000 to
  # 19,000 playing, 29,256 for the tick that loads an instrument (traced in Genesis Plus GX,
  # 2026-12-19, gba-krba.279.108).
  def test_a_wake_silences_the_dac_for_its_own_length_and_no_more_than_two_ticks_over
    played = play(light_song)
    gaps = played.wakes.each_index.filter_map do |wake|
      from = played.dac_writes.reverse.find { |clock| clock < played.wakes.fetch(wake) }
      to = played.dac_writes.find { |clock| clock > played.wake_returns.fetch(wake) }
      next unless from && to && wake.positive? && wake < 50

      [((to - from) / CYCLES_A_TSTATE.to_f), (played.wake_returns.fetch(wake) - played.wakes.fetch(wake)) / CYCLES_A_TSTATE.to_f]
    end

    assert_operator gaps.size, :>=, 40
    gaps.each { |gap, wake| assert_operator gap - wake, :<=, 2 * TICK_TSTATES + 200, "a wake of #{wake.round} T-states made a gap of #{gap.round}" }
    assert_operator gaps.map(&:first).max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  def test_every_wake_of_a_playing_recording_holds_the_retail_tick_bound
    wakes = play(light_song)
    durations = wakes.wakes.zip(wakes.wake_returns).select(&:last).map { |from, to| (to - from) / CYCLES_A_TSTATE.to_f }

    assert_operator durations.size, :>=, 80
    assert_operator durations.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  def test_the_wake_that_loads_an_instrument_holds_our_longest_loading_tick_while_a_recording_plays
    wakes = play(loading_song)
    durations = wakes.wakes.zip(wakes.wake_returns).select(&:last).map { |from, to| (to - from) / CYCLES_A_TSTATE.to_f }

    assert_operator durations.size, :>=, 80
    assert_operator durations.max, :>, Driver::COMPILE_TICK_P95_TSTATES, "the song loads an instrument, so this is the loading tick"
    assert_operator durations.max, :<=, TestGenesisZ80SongPlayer::OUR_LONGEST_LOADING_TICK_TSTATES
  end

  def test_the_position_holds_through_the_loading_wakes_too
    checks = wake_checks(play(loading_song))

    assert_operator checks.size, :>=, 40
    assert_equal checks.map(&:first), checks.map { |check| check[1] }
  end

  # A wake with no recording playing does a few instructions and returns.
  def test_a_wake_with_no_recording_playing_costs_the_driver_a_little
    plain = play(light_song, samples: 0, recordings: false)
    idle = play(light_song, samples: 0)
    median = ->(played) { played.wakes.zip(played.wake_returns).select(&:last).map { |from, to| (to - from) / CYCLES_A_TSTATE.to_f }.sort.then { |list| list[list.size / 2] } }

    assert_operator median.call(idle) - median.call(plain), :<=, 160
  end

  # The 68000 stops the Z80 for its read of the controllers while a recording is read from the
  # cartridge on every tick (ROM_UNSAFE reads UNSAFE_STOPPED), and asks it to keep off the cartridge
  # as before when none plays.
  def test_the_68000_stops_the_z80_for_the_controllers_while_a_recording_plays_and_not_after
    played = play(light_song, samples: 6000, frames: 100)
    last_playing = played.snapshots.rindex { |snapshot| snapshot.place - (0x8000 | (START_ADDRESS & 0x7FFF)) < 5000 }

    assert_operator last_playing, :>=, 20
    assert_equal [Genesis::Runtime::Recordings::UNSAFE_STOPPED], played.unsafe_snapshots.first(last_playing + 1).last(15).uniq
    assert_equal [0], played.unsafe_snapshots.last(15).uniq
  end

  def test_a_game_without_a_recorded_part_has_none_of_the_recording_code
    labels, = built(light_song, 50, recordings: false)

    refute_includes labels.keys, :sound_sample
    refute_includes labels.keys, :recording_wake
  end

  def test_a_game_that_has_a_recorded_part_has_a_program_below_the_recordings_state
    labels, = built(light_song, 50, recordings: true)

    assert_includes labels.keys, :sound_sample
    assert_operator Driver.with_clock_driver_built(plays_songs: true) { Driver.with_recordings(true) { Driver.program(plan_for(light_song)).code.size } }, :<=, Recording::STATE
  end

  private def plan_for(score) = Genesis::Runtime::Wakes.plan_of(VBlank.game("PLAN", consoles: %i[genesis], &game_body(score, 50)).program(console: :genesis))

  # The fullest program a game can build with a recording beside others: effects, beeps and noises
  # (its own sounds without the wave), and a recording. It fits below the recordings' state: the
  # room the program freed is what lets a recorded part sit with them. A wave beside a recording is
  # refused (test_genesis_z80_recorded_beside.rb), so no game builds that program; the real limit,
  # the 6,808 bytes the program is refused at, is what holds it. Effects with a beep and a glide
  # (a recorded note that carries on at a new pitch) is over room too, 6,828 bytes against the
  # 6,800 a glide's program is refused at (ClockRecordings::GLIDE_STATE), so it is refused for room.
  def test_the_fullest_program_a_game_can_build_with_a_recording_fits_below_the_recordings_state
    plan = plan_for(light_song)
    program = Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) do
      Driver.with_recordings(true) { Driver.with_own_sounds(true) { Driver.program(plan) } }
    end

    # A room budget, not a correctness check: the build stays at least 121 bytes
    # under the 6,808 the program is refused at. The 16-bit step and the Timer B overrun handling
    # took about 75 bytes of the 200 this once left.
    assert_operator program.code.size, :<=, Recording::STATE - 121, "the program is #{program.code.size} bytes"
  end

  # A sound program that would run into the recordings' state is refused in plain words, with the
  # recording's own limit.
  def test_a_sound_program_past_the_recordings_state_is_refused_in_plain_words
    Driver.with_clock_driver_built(plays_songs: true) do
      Driver.with_recordings(true) do
        Driver.refuse_oversized_program!(Recording::STATE)
        error = assert_raises(Genesis::LoweringError) { Driver.refuse_oversized_program!(Recording::STATE + 1) }

        assert_match(/sound program of this game is #{Recording::STATE + 1} bytes/, error.message)
        assert_match(/1 more than the Genesis sound processor has room for/, error.message)
      end
    end
  end

  # The state is the 40 bytes below the voice records, each field in it and none on another.
  def test_the_recordings_state_sits_below_the_voice_records_and_no_field_shares_a_byte
    fields = { asked: [Recording::ASKED, 1], bank: [Recording::ASKED_BANK, 2], place: [Recording::ASKED_PLACE, 2],
               count: [Recording::ASKED_COUNT, 2], playing_bank: [Recording::PLAYING_BANK, 2], expected: [Recording::EXPECTED, 1],
               gap: [Recording::GAP_WRITTEN, 1], kept_place: [Recording::KEPT_PLACE, 2], unsafe_rest: [Recording::UNSAFE_REST, 1],
               after_stretch: [Recording::AFTER_STRETCH, 2], playing_row: [Recording::PLAYING_ROW, 2], step: [Recording::ASKED_STEP, 3],
               advance: [Recording::ASKED_ADVANCE, 2 * Recording::ADVANCE_BYTES], fraction: [Recording::MODEL_FRACTION, 2], went_on: [Recording::SOUNDER_WENT_ON, 1], passed: [Recording::TIMER_B_PASSED, 1], armed: [Recording::TIMER_B_ARMED, 1] }
    bytes = fields.values.flat_map { |at, size| (at...(at + size)).to_a }

    assert_equal Genesis::Runtime::ClockPlayer::VOICE_STATE, Recording::STATE + Recording::STATE_BYTES
    assert_equal bytes.uniq, bytes
    assert_operator bytes.min, :>=, Recording::STATE
    assert_operator bytes.max, :<, Recording::STATE + Recording::STATE_BYTES
  end
end
