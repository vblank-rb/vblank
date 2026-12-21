# frozen_string_literal: true

require "test_helper"
require "woken_by_overflow"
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
  include WokenByOverflow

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

  Played = Data.define(:advance, :frames, :dac_writes, :wakes, :wake_returns, :begins, :log_mades, :reshows, :snapshots, :start_place, :ticks_a, :ticks_b)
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
  private def body_of(score, wakes_a_second: 50, stop_at: nil, rate: RATE, volume: false, samples: SAMPLES, holds_from: nil, pad: 0, switch_to: nil)
    pcm = (0...samples).map { |index| ((index * 5) % PERIOD) - 128 }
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
      snapshots << Snapshot.new(place: read_word(core, Recording::KEPT_PLACE) - start_place, fraction: read_word(core, Recording::MODEL_FRACTION), after_wake: after_wake,
                                between_wakes: arrivals[:wake].size == arrivals[:wake_return].size,
                                register: core.fm_registers.getbyte(0x2A), unsafe: core.z80_ram_read8(Driver::ROM_UNSAFE),
                                wakes_so_far: arrivals[:wake_return].size)
    end
    Played.new(advance: (0...(2 * Recording::ADVANCE_BYTES)).map { |at| core.z80_ram_read8(Recording::ASKED_ADVANCE + at) }, frames: frames, dac_writes: arrivals[:dac], wakes: arrivals[:wake], wake_returns: arrivals[:wake_return],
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

  # The step a note's key gives, in 65536ths of a recording sample for each tick of the first timer
  # (the recording is declared at the tick's own rate, so a key an octave up is twice).
  private def step_of(key)
    clock = Console::GENESIS.sample_clock(RATE)
    voice = Struct.new(:rate, :note).new(RATE, nil)
    Genesis::Runtime::Recordings.z80_fine_step(VBlank::IR::Mixing.step(voice, VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key), clock.rate), clock.rate)
  end

  # Where the recording is as the reader has it at a frame's end: 65536ths of a sample, from the
  # wake's place and fraction and the ticks sounded since it, each a step.
  private def index_read_last(snapshot, step) = ((snapshot.place * 65_536) + snapshot.fraction + ((snapshot.after_wake - 1) * step)) >> 16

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
    places = frames_with_byte_to_check(play(song([note(4, 6, key: :D4)]))).map { |snapshot| (snapshot.place * 65_536) + snapshot.fraction }.uniq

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
      index = ((index_of_place(snapshot.place + window_start, window_start) * 65_536) + snapshot.fraction + ((snapshot.after_wake - 1) * step_of(:C5))) >> 16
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

    ticks = ((1500 * 65_536) + step_of(:C5) - 1) / step_of(:C5)
    # Each wake covers the ticks it takes without sounding them: its length in ticks, at the most.
    covered = played.wakes.zip(played.wake_returns).sum { |entered, left| left && entered ? ((left - entered) / (Driver::CYCLES_A_TSTATE * 268.8)).ceil : 0 }

    assert_operator played.dac_writes.size, :<=, ticks
    assert_operator played.dac_writes.size, :>=, ticks - covered
    assert_equal QUIET, played.snapshots.last.register
  end

  # A recording sounded at half speed: the cartridge's bytes are the ones the interpreter's mixer
  # reads (IR::Mixing.samples_read at the mixer's own step, written out), the mixer's sample and
  # the Z80's tick being the same moment to the sample either way (two clocks of nearly one rate).
  # The Z80's literal steps are written out too, at C3 and at C5.
  def test_a_note_an_octave_down_plays_the_bytes_the_mixer_reads_and_the_steps_are_the_literal_ones
    clock = Console::GENESIS.sample_clock(RATE)
    voice = Struct.new(:rate, :note).new(RATE, nil)
    mixer_step = VBlank::IR::Mixing.step(voice, VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C3), clock.rate)

    assert_equal 33_567, mixer_step
    assert_equal 32_769, step_of(:C3)
    assert_equal 130_824, step_of(:C5)
    expected = VBlank::IR::Mixing.samples_read(DATA.map { |byte| byte - 128 }, mixer_step).map { |sample| sample + 128 }
    played = play(song([note(4, 6, key: :C3)]), samples: SAMPLES)
    checked = frames_with_byte_to_check(played)

    assert_operator checked.size, :>=, 6
    checked.each do |snapshot|
      tick = (((snapshot.place * 65_536) + snapshot.fraction) / step_of(:C3)) + snapshot.after_wake - 1
      moment = (tick * clock.rate / Genesis::Runtime::Recordings::SAMPLES_A_SECOND).floor
      heard = [moment - 1, moment, moment + 1].map { |sample| expected.fetch(sample) }
      assert_includes heard, snapshot.register, "tick #{tick}"
    end
  end

  # A swapped pair of moves would pass a note whose wakes alternate their gaps without anyone
  # noticing: each is held to the ticks of Timer B between two wakes times four samples times the
  # step.
  def test_each_wakes_move_is_its_gaps_ticks_times_four_samples_times_the_step
    gap = Driver.wake_gap_ticks(Genesis::Runtime::Wakes.plan_of(program_of(song([note(4, 6, key: :D4)]))))
    step = step_of(:D4)
    moves = play(song([note(4, 6, key: :D4)])).advance.each_slice(Recording::ADVANCE_BYTES).map { |bytes| bytes.each_slice(2).map { |low, high| low | (high << 8) } }

    assert_equal [gap, gap + 1].map { |ticks| [(ticks * 4 * step) & 0xFFFF, (ticks * 4 * step) >> 16] }, moves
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

  # The smallest rate a recording can be declared at for its note at the key C4 to be read at +fine+
  # 65536ths of a sample a tick, found by the same sum the table makes.
  private def rate_for_step(fine)
    fine_at = lambda do |rate|
      clock = Console::GENESIS.sample_clock(rate)
      voice = Struct.new(:rate, :note).new(rate, nil)
      Genesis::Runtime::Recordings.z80_fine_step(VBlank::IR::Mixing.step(voice, VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C4), clock.rate), clock.rate)
    end
    low, high = 1000, 2_000_000
    (low + high) / 2.then { 0 } if false
    while low < high
      middle = (low + high) / 2
      fine_at.call(middle) >= fine ? high = middle : low = middle + 1
    end
    [low, fine_at.call(low)]
  end

  private def build_at_rate(rate, wakes)
    Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED PART", console: :genesis, out: nil, err: nil, &body_of(one_note, rate: rate, wakes_a_second: wakes)) }
  end

  def test_a_note_at_sixty_four_samples_a_tick_is_refused_and_one_a_step_under_it_builds
    rate, step = rate_for_step(64 * 65_536)

    assert_operator step, :>=, 64 * 65_536
    assert_match(/too fast/, assert_raises(Genesis::Lowering::NotMadeYet) { build_at_rate(rate, 50) }.message)
    assert_equal :built, (build_at_rate(rate - 1, 50) && :built)
  end

  # A wake's move is held to one 32 KB stretch of the cartridge. At 25 wakes a second the longer
  # gap is 134 ticks of Timer B, so 62 samples a tick is a move of 33,232 and 61 is 32,696.
  def test_a_note_whose_wake_would_move_a_whole_stretch_is_refused_at_twenty_five_wakes_a_second
    rate62, = rate_for_step(62 * 65_536)
    rate61, = rate_for_step(61 * 65_536)

    assert_match(/too fast/, assert_raises(Genesis::Lowering::NotMadeYet) { build_at_rate(rate62, 25) }.message)
    assert_equal :built, (build_at_rate(rate62, 50) && :built)
    assert_equal :built, (build_at_rate(rate61, 25) && :built)
  end

  # A long note's pitch against the mixer's: the reader between the first and the last wake of the
  # first stretch of the cartridge moves as far as the ticks of the chip's own clock between them
  # take the interpreter's mixer (its step, written out, over its own rate against the Z80's tick).
  # The step is carried to a 65536th, so a recording at a step of three quarters, and one at a step
  # near the limit, are not a few samples off in thousands.
  private def reader_against_mixer(played, key, rate = RATE)
    clock = Console::GENESIS.sample_clock(rate)
    voice = Struct.new(:rate, :note).new(rate, nil)
    mixer_step = VBlank::IR::Mixing.step(voice, VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(key), clock.rate)
    per_tick = (mixer_step / 65_536.0) * clock.rate / Genesis::Runtime::Recordings::SAMPLES_A_SECOND
    window = played.start_place
    points = played.snapshots.filter_map do |snapshot|
      next unless snapshot.between_wakes && snapshot.wakes_so_far.positive? && snapshot.place.positive? && snapshot.place + window >= window

      woken_by = woken_by_overflow(played, snapshot.wakes_so_far - 1)
      [played.ticks_a.count { |clock_at| clock_at <= woken_by }, snapshot.place + (snapshot.fraction / 65_536.0)]
    end
    [points.size, points.last[1] - points.first[1], (points.last[0] - points.first[0]) * per_tick]
  end

  def test_a_long_recording_at_three_quarter_speed_keeps_the_mixers_pitch
    ideal = (RATE * VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:G3).fdiv(VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C4)) / Genesis::Runtime::Recordings::SAMPLES_A_SECOND)

    assert_in_delta ideal * 65_536, step_of(:G3), 1.0
    score = song([note(2, 80, key: :G3)], length: 96)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score, samples: 30_000), frames: 230) }
    count, moved, expected = reader_against_mixer(play(score, samples: 30_000, frames: 230), :G3)

    assert_operator count, :>=, 20
    assert_operator moved, :>, 10_000
    assert_in_delta expected, moved, 2
  end

  def test_a_long_recording_at_a_step_near_the_limit_keeps_the_mixers_pitch
    rate, step = rate_for_step(63 * 65_536)
    ideal = rate.fdiv(Genesis::Runtime::Recordings::SAMPLES_A_SECOND)

    assert_in_delta ideal * 65_536, step, 1.0
    score = song([note(2, 30)], length: 40)
    # The program ends in 0 to 64 NOPs: its length moves where the wakes fall against the sample
    # clock, and the checked run must hold at each.
    [0, 12, 16, 20, 40, 64].each do |pad|
      Driver.with_clock_driver_built(plays_songs: true, program_pad_bytes: pad) { Genesis::CheckedRun.new.run(program_of(score, samples: 65_000, rate: rate, wakes_a_second: 100), frames: 70) }
    end
    # Which frames end between two wakes depends on where the wakes fall, so the reader's place is
    # read at three wake rates, and the longest span read is what must be wide enough.
    reads = [100, 99, 101].map { |wakes| reader_against_mixer(play(score, samples: 65_000, rate: rate, wakes_a_second: wakes, frames: 70), :C4, rate) }
    # The window's place starts again at each 32 KB bank, so the reader's span is held to the
    # mixer's count in whole banks less or more: a place read after a bank change is 32 KB lower.
    spans = reads.select { |count, _, _| count >= 2 }
    spans.each do |_, moved, expected|
      off_by = ((expected - moved + (Recording::STRETCH_SAMPLES / 2)) % Recording::STRETCH_SAMPLES) - (Recording::STRETCH_SAMPLES / 2)

      assert_in_delta 0, off_by, 2
    end

    assert_operator spans.map { |_, _, expected| expected }.max, :>, 5000
  end

  # A checked run whose recordings end +shift_ticks+ sample ticks off where the Z80 marked them: the
  # end check must name an end 4 ticks early (before the begin note's count) and one 20 ticks late
  # (the begin wake ran 26 ticks, so a late end has that much room already).
  class ShiftedEndRun < Genesis::CheckedRun
    def initialize(shift_ticks)
      super()
      @shift_ticks = shift_ticks
    end

    private def z80_recording_plays
      super.map { |play| play.ended == :ran_out ? play.with(end_cycle: play.end_cycle + (@shift_ticks * z80_sample_tick_cycles)) : play }
    end
  end

  END_CHECK_PADS = [0, 12, 16, 20, 40, 64].freeze
  END_SHIFTS = [0, -4, 20].freeze

  def test_a_recording_ending_four_ticks_early_or_twenty_late_is_named_at_every_program_length
    rate, = rate_for_step(63 * 65_536)
    score = song([note(2, 30)], length: 40)
    END_CHECK_PADS.each do |pad|
      END_SHIFTS.each do |shift|
        run = lambda do
          Driver.with_clock_driver_built(plays_songs: true, program_pad_bytes: pad) { ShiftedEndRun.new(shift).run(program_of(score, samples: 65_000, rate: rate, wakes_a_second: 100), frames: 70) }
        end
        if shift.zero?
          run.call
        else
          error = assert_raises(Disagreement, "pad #{pad}, end #{shift} ticks off") { run.call }

          assert_match(/played out/, error.message)
        end
      end
    end
  end

  # A sounder with one NOP more in each sample's work is refused: the mixer's voice is gone before
  # the cartridge's (the comparison with the interpreter speaks before the end check does).
  def test_a_sounder_one_instruction_slower_than_the_sample_clock_is_refused_at_every_program_length
    rate, = rate_for_step(63 * 65_536)
    score = song([note(2, 30)], length: 40)
    END_CHECK_PADS.each do |pad|
      error = assert_raises(Disagreement, "pad #{pad}") do
        Driver.with_clock_driver_built(plays_songs: true, sounder_pad_nops: 1, program_pad_bytes: pad) do
          Genesis::CheckedRun.new.run(program_of(score, samples: 65_000, rate: rate, wakes_a_second: 100), frames: 70)
        end
      end

      assert_match(/the mixer sounds/, error.message)
    end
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

    # Only a wake with a recording playing shows the bank again: a dozen or more of them here.
    assert_operator played.reshows.size, :>=, 12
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
