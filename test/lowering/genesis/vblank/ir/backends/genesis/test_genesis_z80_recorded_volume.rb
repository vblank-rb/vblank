# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A song with a part that plays a recording, in a game that sets the music volume, played by the
# Z80 song player (Runtime::ClockPlayer with Runtime::ClockRecordings). The interpreter logs
# [:loudness, [:mixer, lane], n] as each recorded note starts, and again whenever the music volume
# moves while the mixer still holds the note (Reference::Player#apply_music_volume,
# Reference::Mixer#rescale_music). A Genesis plays a recording at one loudness (the DAC takes the
# cartridge's bytes as they are), so the volume is only ever heard in the log: what is held here is
# that the log is the interpreter's, entry for entry, over a whole run, whichever pass the volume
# moves on, and that the DAC still holds the cartridge's own bytes.
class TestGenesisZ80RecordedVolume < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Recording = Genesis::Runtime::ClockRecordings
  Score = VBlank::Audio::Score

  RATE = 13_317
  SAMPLES = 6000
  PERIOD = 251
  DATA = (0...SAMPLES).map { |index| (index * 5) % PERIOD }.freeze
  FRAMES = 150
  WAKE_RATES = [50, 100].freeze

  private def note(at, length, key: :C4, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # The recording is about 22 frames long, so the first recorded note (14 ticks, about 29 frames)
  # outlasts it and the mixer frees its voice before the part's rest. The square part holds long
  # notes, so a level change finds it sounding too, before or after the recorded part's voice in
  # the order the voices first held a note.
  private def song(recorded_first: true, recorded_notes: [note(2, 14), note(20, 6, volume: 5), note(30, 4, volume: 12)])
    recorded = Score::Part.new(plays: :voice, notes: recorded_notes)
    square = Score::Part.new(notes: [note(1, 30, volume: 9)])
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true, parts: recorded_first ? [recorded, square] : [square, recorded])
  end

  # +levels+ is the music volume as a percentage by the pass it is set on.
  private def body_of(score, levels, wakes: 50, pad: 0, samples: SAMPLES, beep_at: nil, wave_at: nil)
    pcm = (0...samples).map { |index| ((index * 5) % PERIOD) - 128 }
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes
      sample :voice, pcm: pcm, rate: RATE
      scratch_pad = (table :scratch_pad, Array.new(pad, 1), width: :byte) if pad.positive?
      tunes = songs :music, [score]
      count = 0
      seen = 0
      game_loop do
        tunes.play 0 if count == 2
        music_volume levels.fetch(count) if levels.key?(count)
        beep 880 if count == beep_at
        wave :square, 440 if count == wave_at
        seen = scratch_pad[0] if pad.positive?
        count += 1
        wait_vblank
      end
    end
  end

  private def program_of(score, levels, **) = VBlank.game("RECORDED VOLUME", consoles: %i[genesis], &body_of(score, levels, **)).program(console: :genesis)

  private def z80_log(score, levels, **) = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(score, levels, **), frames: FRAMES) }.z80_log.entries

  private def interpreter_log(score, levels, **) = VBlank::IR::Backends::Reference.new.run(program_of(score, levels, **), frames: FRAMES).audio

  private def assert_the_interpreters_whole_log(score, levels, why = nil, **)
    interpreter = interpreter_log(score, levels, **)

    assert_equal :stop_music, interpreter.last.first, "the run is long enough for the interpreter's song to finish"
    assert_equal interpreter, z80_log(score, levels, **), why
  end

  def test_the_interpreter_logs_a_loudness_for_the_recorded_part_that_the_z80_must_log
    interpreter = interpreter_log(song, { 10 => 50 })

    assert_includes interpreter, [:loudness, [:mixer, 0], 0], "a rest is a loudness of nought"
    assert_operator interpreter.count { |entry| entry.first == :loudness && entry[1] == [:mixer, 0] }, :>=, 4
  end

  def test_a_level_while_a_recorded_note_sounds_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(song, { 10 => 50 })
  def test_a_level_before_the_song_starts_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(song, { 0 => 50 })
  def test_two_levels_while_notes_sound_log_the_interpreters_whole_log = assert_the_interpreters_whole_log(song, { 10 => 50, 16 => 100 })
  def test_a_level_after_the_recording_ran_out_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(song, { 36 => 50 })
  def test_a_level_after_the_recorded_notes_rest_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(song, { 45 => 50 })
  def test_the_level_nought_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(song, { 10 => 0, 20 => 100 })
  def test_a_square_part_before_the_recorded_part_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(song(recorded_first: false), { 10 => 50, 40 => 70 })
  def test_a_recorded_part_first_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(song, { 10 => 50, 40 => 70 })

  def test_notes_of_different_volumes_log_the_interpreters_whole_log
    notes = [note(2, 3, volume: 15), note(8, 3, volume: 1), note(14, 3, volume: 7.5), note(20, 3), note(26, 3, volume: 0), note(32, 3, volume: 12)]

    assert_the_interpreters_whole_log(song(recorded_notes: notes), { 6 => 50, 22 => 100, 40 => 25 })
  end

  # Whichever pass the volume moves on, about a frame either side of where the mixer frees the
  # recording's voice and where the part rests, the log is the interpreter's.
  def test_the_level_on_every_pass_logs_the_interpreters_whole_log
    (3..90).each do |at|
      assert_the_interpreters_whole_log(song, { at => 50 }, "the level set on pass #{at}")
    end
  end

  # The mixer frees the recording's voice at the blank its frame reaches the recording's end, and
  # the Z80's own reader reaches it on a tick, so where they fall apart depends on the recording's
  # length and the wake rate. A level near the end finds the voice held by one and free in the
  # other, so the log tells which of them the Z80 follows.
  def test_a_level_near_the_end_of_recordings_of_every_length_logs_the_interpreters_whole_log
    (4800..7200).step(400).each do |samples|
      WAKE_RATES.each do |wakes|
        (26..36).each do |at|
          assert_the_interpreters_whole_log(song, { at => 50 }, "the level set on pass #{at}, #{samples} samples, #{wakes} wakes a second", samples: samples, wakes: wakes)
        end
      end
    end
  end

  def test_the_level_on_every_pass_with_the_square_part_first_logs_the_interpreters_whole_log
    (3..90).step(3) do |at|
      assert_the_interpreters_whole_log(song(recorded_first: false), { at => 50, at + 7 => 100 }, "the level set on pass #{at}")
    end
  end

  def test_the_checked_run_agrees_at_every_frame
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(song, { 10 => 50, 24 => 100 }), frames: FRAMES) }

    assert_includes run.moments.flat_map(&:sounding), :voice
  end

  # --- the sound processor's room ---

  private def program_size(own: false, recordings: true)
    plan = Genesis::Runtime::Wakes.plan_of(program_of(song, {}))
    Driver.with_clock_driver_built(plays_songs: true) do
      Driver.with_own_sounds(own) { Driver.with_recordings(recordings) { Driver.with_music_volume(true) { Driver.program(plan).code.size } } }
    end
  end

  def test_the_volume_beside_a_recording_and_a_beep_fits_below_the_recordings_state
    assert_operator program_size, :<=, Recording::STATE
    assert_operator program_size(own: true), :<=, Recording::STATE
  end

  def test_the_volume_and_a_glide_beside_a_recording_fit_below_the_glide_state
    assert_operator program_size(recordings: :glides), :<=, Recording::GLIDE_STATE
  end

  # The wave, and a beep with a glide, do not fit the sound processor's memory beside the volume and
  # a recording: the build says how many bytes it is over.
  def test_the_volume_and_a_wave_beside_a_recording_are_refused_with_the_figures
    error = assert_raises(Genesis::LoweringError) do
      Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED VOLUME", console: :genesis, out: nil, err: nil, &body_of(song, { 10 => 50 }, wave_at: 8)) }
    end

    assert_match(/sound program of this game is \d+ bytes/, error.message)
    assert_match(/more than the Genesis sound processor has room for/, error.message)
  end

  # What a build tells the 68000 to do as it starts the Z80: [the bytes of the program it copies,
  # the bytes it fills after them], read from the counts in the cartridge's own code (the word
  # before each loop's label, a MOVE.W #count - 1,D0).
  private def bytes_copied_and_filled(score, levels, pad_bytes)
    rom = Driver.with_clock_driver_built(plays_songs: true, program_pad_bytes: pad_bytes) { VBlank.build("RECORDED VOLUME", console: :genesis, out: nil, err: nil, &body_of(score, levels)) }
    %w[rt_clock_driver_copy rt_clock_driver_copy_filled].map do |label|
      at = rom.built.code[label]
      at ? rom.bytes.byteslice(at - 2, 2).unpack1("n") + 1 : 0
    end
  end

  # The most bytes the same build takes, from what it says of a program too long: its size less how
  # far over it is.
  private def room_refused_past(score, levels)
    error = assert_raises(Genesis::LoweringError) { bytes_copied_and_filled(score, levels, Recording::STATE) }
    size, over = error.message.scan(/\d+/).first(2).map(&:to_i)
    size - over
  end

  # The fill ends where the room the program is refused past ends, in a build with the recordings'
  # state alone and in one that keeps the mixer's count below it.
  def test_the_copy_is_filled_to_the_room_the_program_is_refused_past
    { {} => Recording::STATE, { 10 => 50 } => Recording::GLIDE_STATE }.each do |levels, room|
      assert_equal room, room_refused_past(song, levels)
      assert_equal room, bytes_copied_and_filled(song, levels, 0).sum
    end
  end

  # --- what the DAC receives, and what each wake costs ---

  Played = Data.define(:snapshots, :wakes, :wake_returns)
  Snapshot = Data.define(:place, :after_wake, :between_wakes, :register)

  private def read_word(core, at) = core.z80_ram_read8(at) | (core.z80_ram_read8(at + 1) << 8)

  private def play(levels, pad: 0, wakes: 50, score: song)
    body = body_of(score, levels, pad: pad, wakes: wakes)
    plan = Genesis::Runtime::Wakes.plan_of(VBlank.game("RECORDED VOLUME", consoles: %i[genesis], &body).program(console: :genesis))
    rom = Driver.with_clock_driver_built(plays_songs: true) { VBlank.build("RECORDED VOLUME", console: :genesis, out: nil, err: nil, &body) }
    labels = Driver.built_like(rom.built.code) { Driver.program(plan).label_addresses }
    path = File.join(Dir.mktmpdir("recorded_volume"), "recorded.md")
    rom.write(path)
    start_place = 0x8000 | (rom.bytes.index(DATA.pack("C*").b) & 0x7FFF)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    names = { dac: :recording_dac_writing, wake: :wake_entry, wake_return: :wake_return }
    core.watch_z80_arrivals(names.values.map { |name| labels.fetch(name) })
    by_address = names.to_h { |key, name| [labels.fetch(name), key] }
    arrivals = Hash.new { |hash, key| hash[key] = [] }
    snapshots = []
    FRAMES.times do
      core.run_frame
      core.take_z80_arrivals.last.each { |at, clock| arrivals[by_address.fetch(at)] << clock }
      after_wake = arrivals[:dac].count { |clock| clock > (arrivals[:wake_return].last || 0) }
      snapshots << Snapshot.new(place: read_word(core, Recording::KEPT_PLACE) - start_place, after_wake: after_wake,
                                between_wakes: arrivals[:wake].size == arrivals[:wake_return].size, register: core.fm_registers.getbyte(0x2A))
    end
    Played.new(snapshots: snapshots, wakes: arrivals[:wake], wake_returns: arrivals[:wake_return])
  end

  # The music volume does not scale the DAC: the byte it holds is the cartridge's, as it is with
  # the volume at its full (the interpreter's mixer scales its own mix, a Genesis does not).
  def test_the_dac_holds_the_cartridges_byte_in_order_while_the_level_moves
    # The last byte is left out: a frame that ends on it can find the recording run out (DAC quiet).
    checked = play({ 8 => 50, 12 => 0, 14 => 100 }).snapshots.select do |snapshot|
      snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place.positive? && snapshot.place + snapshot.after_wake < DATA.size
    end

    assert_operator checked.size, :>=, 8
    checked.each do |snapshot|
      at = snapshot.place + snapshot.after_wake - 1

      assert_equal DATA.fetch(at), snapshot.register, "the DAC holds #{snapshot.register} where the cartridge's byte #{at} is #{DATA.fetch(at)}"
    end
  end

  private def longest_wake(levels, pad: 0, wakes: 50, score: song)
    played = play(levels, pad: pad, wakes: wakes, score: score)
    played.wakes.zip(played.wake_returns).select(&:last).map { |from, to| (to - from) / Driver::CYCLES_A_TSTATE.to_f }.max
  end

  # The longest wake, on every pass the volume can move on through the whole song, under the tick
  # the retail driver is held to: a level that reaches the recorded voice's log entry shares a wake
  # with the song's tick that starts or ends a recorded note.
  def test_a_level_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second
    (3..110).each do |at|
      assert_operator longest_wake({ at => 50 }), :<=, Driver::COMPILE_TICK_P95_TSTATES, "the level set on pass #{at}"
    end
  end

  # Two FM parts load their instruments on the tick a recorded note starts: the heaviest wake a
  # recorded part can be in, with a new level reaching the three voices (and the log of each) in it.
  private def bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = VBlank::Audio::FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  private def loading_with_recording
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12, plays_once: true,
              parts: [Score::Part.new(plays: bell, notes: [note(0, 3), note(6, 3, instrument: organ)]),
                      Score::Part.new(plays: organ, notes: [note(0, 6, volume: 8)]),
                      Score::Part.new(plays: :voice, notes: [note(0, 5), note(6, 3)])])
  end

  # The log only: the wake that loads two instruments beside the music volume is longer than the
  # loading pin without a recorded part in it already (every voice's level is kept and logged as its
  # note starts), so the pin is not asked of it here.
  def test_a_level_beside_loading_instruments_logs_the_interpreters_whole_log
    (2..12).each do |at|
      assert_the_interpreters_whole_log(loading_with_recording, { at => 50 }, "the level set on pass #{at}")
    end
  end

  # The longest wake of those two songs over the passes the level can be set on, measured in the
  # emulator: both are longer than the loading pin of a song with no level
  # (TestGenesisZ80RecordedParts::LOADING_WAKE_PIN_TSTATES), as the comment above says, and a gap to
  # the retail driver's bound that is tracked. The pin is exactly what they measure now, so a wake
  # that grows fails, and one that shrinks is pinned again.
  #
  # Re-recorded at 36,927 and 41,305 (from 36,931 and 41,309): the reset release phase is now
  # independent of the program's length (the copy to the Z80 takes the same time whatever its
  # length, #emit_copy_filled_to_room), a measurement fix and not a code cost. The wake's own code
  # did not change.
  LEVEL_LOADING_WAKE_PIN_TSTATES = 36_927
  LEVEL_LOADING_WITH_SQUARE_WAKE_PIN_TSTATES = 41_305

  def test_the_wake_that_loads_instruments_beside_the_level_and_a_recorded_note_holds_its_pin
    longest = (2..12).map { |at| longest_wake({ at => 50 }, score: loading_with_recording) }.max

    assert_equal LEVEL_LOADING_WAKE_PIN_TSTATES, longest
  end

  def test_the_wake_that_loads_instruments_beside_the_level_a_recorded_note_and_a_square_part_holds_its_pin
    longest = (2..12).map { |at| longest_wake({ at => 50 }, score: loading_with_recording_and_a_square_part) }.max

    assert_equal LEVEL_LOADING_WITH_SQUARE_WAKE_PIN_TSTATES, longest
  end

  # The loading wake with a square part added, so a PSG loudness is written beside the FM writes.
  private def loading_with_recording_and_a_square_part
    parts = loading_with_recording.parts
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12, plays_once: true, parts: [*parts, Score::Part.new(notes: [note(0, 5, volume: 9), note(6, 3, volume: 12)])])
  end

  # The key writes (a note keyed on, a voice's loudness, an operator's level) are no later after
  # their wake's overflow than the retail driver's own, which the checked run holds too
  # (Z80WakeOrder#key_write_lateness_difference): each kind's figure, with and without an
  # instrument loaded in the tick (Z80WakeOrder::*_LATE_BY_MOST).
  LATE_BY_MOST = {
    [:psg_volume, false] => Genesis::Z80WakeOrder::PSG_VOLUME_LATE_BY_MOST,
    [:psg_volume, true] => Genesis::Z80WakeOrder::PSG_VOLUME_AFTER_LOAD_LATE_BY_MOST,
    [:fm_key_on, false] => Genesis::Z80WakeOrder::FM_KEY_ON_LATE_BY_MOST,
    [:fm_key_on, true] => Genesis::Z80WakeOrder::FM_KEY_ON_AFTER_LOAD_LATE_BY_MOST,
    [:fm_total_level, false] => Genesis::Z80WakeOrder::FM_TOTAL_LEVEL_LATE_BY_MOST,
    [:fm_total_level, true] => Genesis::Z80WakeOrder::FM_TOTAL_LEVEL_LATE_BY_MOST
  }.freeze

  def test_the_level_beside_loading_instruments_and_a_recorded_note_writes_no_later_than_the_retail_driver
    kinds = []
    [loading_with_recording, loading_with_recording_and_a_square_part].each do |score|
      (2..12).each do |at|
        key_writes(score, { at => 50 }).group_by { |write| [write.kind, write.after_load] }.each do |kind, writes|
          kinds << kind
          assert_operator writes.map(&:late_by).max, :<=, LATE_BY_MOST.fetch(kind), "#{kind.inspect} writes, level set on pass #{at}"
        end
      end
    end
    # No key-on falls in a tick that loaded no instrument in these songs.
    assert_equal (LATE_BY_MOST.keys - [[:fm_key_on, false]]).sort_by(&:to_s), kinds.uniq.sort_by(&:to_s), "every other kind of write is measured"
  end

  def test_the_checked_run_holds_the_key_write_bounds_beside_loading_instruments_and_a_recorded_note
    [loading_with_recording, loading_with_recording_and_a_square_part].each do |score|
      (2..12).each do |at|
        run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score, { at => 50 }), frames: 120) }

        assert_includes run.moments.flat_map(&:sounding), :voice, "the level set on pass #{at}"
      end
    end
  end

  private def key_writes(score, levels)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(score, levels), frames: 120) }
    log = run.z80_log
    order = Genesis::Z80WakeOrder.new(moments: [], overflows: log.overflows, arrivals: [], blanks: [])
    order.key_write_lateness(run.sound_clock.sound_writes, starts: log.arrivals.first.cycle)
  end

  def test_the_level_holds_the_retail_tick_bound_at_every_pad_length
    [0, 7, 1000, 5000, 20_000].each do |pad|
      (6..40).step(2) do |at|
        assert_operator longest_wake({ at => 50, at + 5 => 100 }, pad: pad), :<=, Driver::COMPILE_TICK_P95_TSTATES, "the level set on pass #{at}, pad #{pad}"
      end
    end
  end
end
