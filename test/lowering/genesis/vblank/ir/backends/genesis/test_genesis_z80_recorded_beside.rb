# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# A song with a part that plays a recording, in a game that also makes sounds of its own (`beep`,
# `noise`, `stop_wave`), played by the Z80 song player (Runtime::ClockPlayer with
# Runtime::ClockRecordings). The recording plays on the chip's sixth FM voice through the DAC; the
# game's sounds use the square and noise voices, so none takes the recording's voice. The log is the
# interpreter's whole log, entry for entry, over a run long enough for both to finish; the checked
# run agrees at every frame; the DAC holds the cartridge's bytes in order while the sounds play; and
# every wake holds the tick bound the player is held to, for every pass a sound can be made on.
#
# Sound effects and the `wave` sit beside a recorded part as well; a game whose sound program
# would not fit the sound processor's room with a glide too is refused in plain words, with the
# figures.
class TestGenesisZ80RecordedBeside < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Recording = Genesis::Runtime::ClockRecordings
  Score = VBlank::Audio::Score

  RATE = 13_317
  SAMPLES = 6000
  GLIDE_SAMPLES = 30_000
  PERIOD = 251
  DATA = (0...SAMPLES).map { |index| (index * 5) % PERIOD }.freeze
  FRAMES = 160

  private def note(at, length, key: :C4, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # A recorded part and a square part on the voice a beep takes (the second), a long note on it.
  # With +glide+ the recorded part's second note glides an octave up while the first sounds, which
  # needs a recording long enough to still be playing (GLIDE_SAMPLES).
  private def song(glide: false)
    recorded = glide ? [note(2, 24), note(14, 8, key: :C5, glides: true), note(30, 4)] : [note(2, 6), note(14, 8), note(26, 4)]
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(plays: :voice, notes: recorded),
                      Score::Part.new(notes: [note(1, 30, volume: 9)])])
  end

  private def effect = Score.new(tempo: 60, ticks_per_beat: 24, length: 6, plays_once: true, parts: [Score::Part.new(notes: [note(0, 3, key: :E5, volume: 12)])])

  # +asks+ is the pass each of the game's sounds is made on, by kind (:effect, :effect_again, :beep, :noise, :wave, :stop_wave).
  private def body_of(asks, pad: 0, wakes: 50)
    glide = asks.key?(:glide)
    score = song(glide: glide)
    hit = effect
    pcm = (0...(glide ? GLIDE_SAMPLES : SAMPLES)).map { |index| ((index * 5) % PERIOD) - 128 }
    effects = asks.key?(:effect)
    effect_at = asks.fetch(:effect, -1)
    effect_again_at = asks.fetch(:effect_again, -1)
    beeps = asks.key?(:beep)
    noises = asks.key?(:noise)
    waves = asks.key?(:wave)
    stops = asks.key?(:stop_wave)
    stop_wave_at = asks.fetch(:stop_wave, -1)
    beep_at = asks.fetch(:beep, -1)
    noise_at = asks.fetch(:noise, -1)
    wave_at = asks.fetch(:wave, -1)
    exclusive = asks.key?(:exclusive)
    proc do
      enable_sound
      sound_driver interrupts_per_second: wakes
      sample :voice, pcm: pcm, rate: RATE
      scratch_pad = (table :scratch_pad, Array.new(pad, 1), width: :byte) if pad.positive?
      tunes = songs :music, [score]
      sfx = sound_effects :sfx, { hit: hit } if effects
      count = 0
      seen = 0
      game_loop do
        tunes.play 0 if count == 2
        if exclusive
          # One chain of choices: an effect and a beep cannot be asked in one pass.
          if effects && count == effect_at
            sfx.play :hit
          elsif beeps && count == beep_at
            beep 880
          end
        else
          sfx.play :hit if effects && (count == effect_at || count == effect_again_at)
          beep 880 if beeps && count == beep_at
        end
        noise :explosion if noises && count == noise_at
        wave :square, 440 if waves && count == wave_at
        stop_wave if stops && count == stop_wave_at
        seen = scratch_pad[0] if pad.positive?
        count += 1
        wait_vblank
      end
    end
  end

  private def program_of(asks, **) = VBlank.game("RECORDED BESIDE", consoles: %i[genesis], &body_of(asks, **)).program(console: :genesis)

  private def holds_voices?(asks) = asks.key?(:effect)

  private def z80_built(asks, &block) = Driver.with_clock_driver_built(plays_songs: true, holds_voices: holds_voices?(asks), &block)

  private def log_of(asks, frames: FRAMES, pad: 0) = z80_built(asks) { Genesis::HeadlessRun.new.run(program_of(asks, pad: pad), frames: frames) }.z80_log.entries

  CASES = {
    beep: { beep: 8 },
    noise: { noise: 8 },
    stop_wave: { stop_wave: 8 },
    beep_during_a_recorded_note: { beep: 5 },
    beep_and_noise: { beep: 10, noise: 24 },
    beep_noise_and_stop_wave: { beep: 8, noise: 8, stop_wave: 8 },
    beep_during_a_glide: { beep: 16, glide: true },
    effect: { effect: 12 },
    effect_during_a_recorded_note: { effect: 5 },
    effect_started_again: { effect: 9, effect_again: 11 },
    wave: { wave: 8 },
    wave_during_a_recorded_note: { wave: 5 },
    effect_or_beep: { effect: 9, beep: 12, exclusive: true }
  }.freeze

  # --- the log and the checked run ---

  private def assert_the_interpreters_whole_log(name)
    asks = CASES.fetch(name)
    program = program_of(asks)
    interpreter = VBlank::IR::Backends::Reference.new.run(program, frames: FRAMES).audio
    z80 = log_of(asks)

    assert_equal :stop_music, interpreter.last.first, "the run is long enough for the interpreter's song to finish"
    assert_equal interpreter, z80
  end

  def test_a_beep_beside_a_recorded_part_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:beep)
  def test_a_noise_beside_a_recorded_part_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:noise)
  def test_a_stopped_wave_beside_a_recorded_part_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:stop_wave)
  def test_a_beep_while_a_recorded_note_sounds_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:beep_during_a_recorded_note)
  def test_a_beep_and_a_noise_log_the_interpreters_whole_log = assert_the_interpreters_whole_log(:beep_and_noise)
  def test_all_three_in_one_pass_log_the_interpreters_whole_log = assert_the_interpreters_whole_log(:beep_noise_and_stop_wave)
  def test_a_sound_effect_beside_a_recorded_part_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:effect)
  def test_a_sound_effect_during_a_recorded_note_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:effect_during_a_recorded_note)
  def test_a_sound_effect_started_again_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:effect_started_again)
  def test_a_wave_beside_a_recorded_part_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:wave)
  def test_a_wave_during_a_recorded_note_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:wave_during_a_recorded_note)
  def test_an_effect_or_a_beep_in_one_game_logs_the_interpreters_whole_log = assert_the_interpreters_whole_log(:effect_or_beep)

  def test_a_beep_while_a_recorded_note_glides_logs_the_interpreters_whole_log
    assert_the_interpreters_whole_log(:beep_during_a_glide)
    glided = log_of(CASES.fetch(:beep_during_a_glide)).count { |entry| entry == [:note, :"music.0", VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(:C5)] }

    assert_equal 1, glided, "the recorded note's glide is made, so the beep is beside one"
  end

  # --- a row at the end of the cartridge's window ---

  # The song table's row of a recording is read with one block move where all of it is in the
  # cartridge window, and a byte at a time (through the next bank's switch) where it runs off the
  # window's end. A scratch pad of a length that puts the row's count seven bytes from the end of
  # the window makes the row run off it.
  ROW_COUNT_BYTES = [SAMPLES & 0xFF, SAMPLES >> 8].pack("C*").b

  private def row_address_with_pad(asks, pad)
    rom = z80_built(asks) { VBlank.build("RECORDED BESIDE", console: :genesis, out: nil, err: nil, &body_of(asks, pad: pad)) }
    rom.bytes.index(ROW_COUNT_BYTES)
  end

  private def pad_that_ends_the_window_in_the_row(asks)
    base = row_address_with_pad(asks, 1)

    assert_equal 1000, row_address_with_pad(asks, 1001) - base, "the pad is before the song table, so a longer pad moves the row"
    ((0x7FFF - 6 - (base & 0x7FFF)) % 0x8000) + 1
  end

  def test_a_row_that_runs_off_the_end_of_the_window_is_read_through_the_next_bank
    asks = { beep: 8 }
    pad = pad_that_ends_the_window_in_the_row(asks)
    interpreter = VBlank::IR::Backends::Reference.new.run(program_of(asks, pad: pad), frames: FRAMES).audio
    played = play(asks, pad: pad)

    assert_operator played.row_reads_through_fetch, :>, 0, "the row is read the slow way at pad #{pad}"
    assert_equal interpreter, log_of(asks, pad: pad)
    z80_built(asks) { Genesis::CheckedRun.new.run(program_of(asks, pad: pad), frames: FRAMES) }
    checked = played.snapshots.select { |snapshot| snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place.positive? }
    assert_operator checked.size, :>=, 8
    checked.each do |snapshot|
      at = snapshot.place + snapshot.after_wake - 1
      assert_equal DATA.fetch(at), snapshot.register
    end
  end

  def test_a_row_all_in_the_window_is_read_with_the_block_move
    assert_equal 0, play({ beep: 8 }).row_reads_through_fetch
  end

  def test_the_checked_run_agrees_at_every_frame_for_each_combination
    CASES.each_value do |asks|
      run = z80_built(asks) { Genesis::CheckedRun.new.run(program_of(asks), frames: FRAMES) }

      assert_includes run.moments.flat_map(&:sounding), :voice
    end
  end

  # --- what the DAC receives, and what each wake costs ---

  Played = Data.define(:snapshots, :wakes, :wake_returns, :row_reads_through_fetch)
  Snapshot = Data.define(:place, :after_wake, :between_wakes, :register, :dac_clock, :begun_clock)

  private def read_word(core, at) = core.z80_ram_read8(at) | (core.z80_ram_read8(at + 1) << 8)

  private def play(asks, pad: 0, wakes: 50)
    body = body_of(asks, pad: pad, wakes: wakes)
    plan = Genesis::Runtime::Wakes.plan_of(VBlank.game("RECORDED BESIDE", consoles: %i[genesis], &body).program(console: :genesis))
    rom = z80_built(asks) { VBlank.build("RECORDED BESIDE", console: :genesis, out: nil, err: nil, &body) }
    labels = Driver.built_like(rom.built.code) { Driver.program(plan).label_addresses }
    path = File.join(Dir.mktmpdir("recorded_beside"), "recorded.md")
    rom.write(path)
    address = rom.bytes.index(DATA.pack("C*").b)
    start_place = 0x8000 | (address & 0x7FFF)
    core = VBlank::Diagnostics::Emulator.open_genesis(path)
    names = { dac: :recording_dac_writing, wake: :wake_entry, wake_return: :wake_return, begin: :recording_begin, slow_row: :recording_row_slow }
    core.watch_z80_arrivals(names.values.map { |name| labels.fetch(name) })
    by_address = names.to_h { |key, name| [labels.fetch(name), key] }
    arrivals = Hash.new { |hash, key| hash[key] = [] }
    snapshots = []
    FRAMES.times do
      core.run_frame
      core.take_z80_arrivals.last.each { |at, clock| arrivals[by_address.fetch(at)] << clock }
      after_wake = arrivals[:dac].count { |clock| clock > (arrivals[:wake_return].last || 0) }
      snapshots << Snapshot.new(place: read_word(core, Recording::KEPT_PLACE) - start_place, after_wake: after_wake,
                                between_wakes: arrivals[:wake].size == arrivals[:wake_return].size, register: core.fm_registers.getbyte(0x2A),
                                dac_clock: arrivals[:dac].last, begun_clock: arrivals[:begin].last)
    end
    Played.new(snapshots: snapshots, wakes: arrivals[:wake], wake_returns: arrivals[:wake_return], row_reads_through_fetch: arrivals[:slow_row].size)
  end

  def test_the_dac_holds_the_cartridges_byte_in_order_while_sounds_play
    [CASES.fetch(:beep_and_noise), CASES.fetch(:beep_during_a_recorded_note), CASES.fetch(:effect_during_a_recorded_note), CASES.fetch(:wave_during_a_recorded_note)].each do |asks|
      checked = play(asks).snapshots.select { |snapshot| snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place.positive? }

      assert_operator checked.size, :>=, 8
      checked.each do |snapshot|
        at = snapshot.place + snapshot.after_wake - 1
        assert_equal DATA.fetch(at), snapshot.register, "the DAC holds #{snapshot.register} where the cartridge's byte #{at} is #{DATA.fetch(at)}"
      end
    end
  end

  # The sample the DAC holds is where the rate puts it: the samples since the note began are the
  # time since then at the recording's rate (RATE), within the samples of one wake's gap, which is
  # how far the reader's kept place can trail the sounder. The test above holds the byte to the
  # reader's own place, which a place wrong the same way in both would pass.
  def test_the_dac_place_is_where_the_recordings_rate_puts_it
    gap_samples = (RATE / 50.0).ceil
    [CASES.fetch(:beep_and_noise), CASES.fetch(:beep_during_a_recorded_note), CASES.fetch(:effect_during_a_recorded_note), CASES.fetch(:wave_during_a_recorded_note)].each do |asks|
      checked = play(asks).snapshots.select { |snapshot| snapshot.between_wakes && snapshot.after_wake.positive? && snapshot.place.positive? && snapshot.begun_clock }

      assert_operator checked.size, :>=, 8
      checked.each do |snapshot|
        held = snapshot.place + snapshot.after_wake - 1
        expected = (snapshot.dac_clock - snapshot.begun_clock) * RATE / VBlank::Console::GENESIS.cycles_a_second

        assert_in_delta expected, held, gap_samples, "the DAC holds sample #{held} where the rate puts it near #{expected.round}"
      end
    end
  end

  private def longest_wake(asks, pad: 0, wakes: 50)
    played = play(asks, pad: pad, wakes: wakes)
    played.wakes.zip(played.wake_returns).select(&:last).map { |from, to| (to - from) / Driver::CYCLES_A_TSTATE.to_f }.max
  end

  # The longest wake, with the recording's work counted inside it, on every pass a sound can be
  # made on, through the whole song to the wake that stops it (the song starts on pass 2 and runs
  # about 100 passes; a recorded note starts or ends on many of them): under the tick the retail
  # driver is held to, whichever pass it is made on, at each wake rate a game can ask for and at a
  # spread of scratch pad lengths (they move the recording's place in the cartridge, and so the
  # bank's show-again work). The largest batch a game's own sounds make, a beep, a noise and a stop
  # of the wave in one pass, is swept as well as each alone (at 25 wakes a second the ring cannot
  # hold that batch, which the build refuses in plain words, so it is swept at 50 and 100).
  SWEPT_PASSES = (4..110)

  private def asks_of(kind, at) = kind == :all_three ? { beep: at, noise: at, stop_wave: at } : { kind => at }

  private def assert_every_wake_holds_the_bound_on_every_pass(kind, wakes)
    SWEPT_PASSES.each do |at|
      assert_operator longest_wake(asks_of(kind, at), wakes: wakes), :<=, Driver::COMPILE_TICK_P95_TSTATES, "#{kind} on pass #{at}, #{wakes} wakes a second"
    end
  end

  def test_a_beep_beside_a_glide_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second
    SWEPT_PASSES.each do |at|
      assert_operator longest_wake({ beep: at, glide: true }), :<=, Driver::COMPILE_TICK_P95_TSTATES, "beep on pass #{at}"
    end
  end

  def test_a_beep_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:beep, 50)
  def test_a_noise_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:noise, 50)
  def test_a_stopped_wave_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:stop_wave, 50)
  def test_the_largest_batch_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:all_three, 50)
  def test_the_largest_batch_on_every_pass_holds_the_retail_tick_bound_at_100_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:all_three, 100)
  def test_a_beep_on_every_pass_holds_the_retail_tick_bound_at_25_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:beep, 25)
  def test_a_beep_on_every_pass_holds_the_retail_tick_bound_at_100_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:beep, 100)
  def test_a_noise_on_every_pass_holds_the_retail_tick_bound_at_25_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:noise, 25)
  def test_a_stopped_wave_on_every_pass_holds_the_retail_tick_bound_at_25_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:stop_wave, 25)
  def test_a_noise_on_every_pass_holds_the_retail_tick_bound_at_100_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:noise, 100)
  def test_a_stopped_wave_on_every_pass_holds_the_retail_tick_bound_at_100_wakes_a_second = assert_every_wake_holds_the_bound_on_every_pass(:stop_wave, 100)

  def test_every_wake_holds_the_retail_tick_bound_at_every_pad_length
    [0, 7, 1000, 5000, 20_000].each do |pad|
      assert_operator longest_wake(CASES.fetch(:beep_noise_and_stop_wave), pad: pad), :<=, Driver::COMPILE_TICK_P95_TSTATES, "pad #{pad}"
    end
  end

  # The same sweep for the sounds that cost the most in a wake: a sound effect started, the wave
  # written, and both with a beep, on every pass the recorded song's notes start on. A wake that
  # starts one of these on the pass a recorded note begins is the longest one there is.
  EFFECT_PASSES = (4..46)
  PASSES_WITH_NOTES = [9, 23, 39].freeze

  private def assert_every_wake_holds_the_bound_over(asks_at, wakes, passes: EFFECT_PASSES)
    passes.each do |at|
      assert_operator longest_wake(asks_at.call(at), wakes: wakes), :<=, Driver::COMPILE_TICK_P95_TSTATES, "#{asks_at.call(at).inspect}, #{wakes} wakes a second"
    end
  end

  def test_a_sound_effect_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second = assert_every_wake_holds_the_bound_over(->(at) { { effect: at } }, 50)
  def test_a_sound_effect_on_every_pass_holds_the_retail_tick_bound_at_25_wakes_a_second = assert_every_wake_holds_the_bound_over(->(at) { { effect: at } }, 25)
  def test_a_sound_effect_on_every_pass_holds_the_retail_tick_bound_at_100_wakes_a_second = assert_every_wake_holds_the_bound_over(->(at) { { effect: at } }, 100)
  def test_a_wave_on_every_pass_holds_the_retail_tick_bound_at_50_wakes_a_second = assert_every_wake_holds_the_bound_over(->(at) { { wave: at } }, 50)
  def test_a_wave_on_every_pass_holds_the_retail_tick_bound_at_25_wakes_a_second = assert_every_wake_holds_the_bound_over(->(at) { { wave: at } }, 25)
  def test_a_wave_on_every_pass_holds_the_retail_tick_bound_at_100_wakes_a_second = assert_every_wake_holds_the_bound_over(->(at) { { wave: at } }, 100)
  # An effect and a beep that cannot be asked in one pass, in a game that has both: each is inside
  # the bound.
  def test_an_effect_or_a_beep_on_every_pass_holds_the_retail_tick_bound = assert_every_wake_holds_the_bound_over(->(at) { { effect: at, beep: at + 3, exclusive: true } }, 50)
  def test_an_effect_and_a_beep_asked_on_different_passes_are_inside_the_bound_beside_a_started_effect
    [9, 39].each do |at|
      assert_operator longest_wake({ effect: at, beep: 1000, exclusive: true }), :<=, Driver::COMPILE_TICK_P95_TSTATES, "pass #{at}"
    end
  end

  def test_an_effect_and_a_wave_each_hold_the_retail_tick_bound_at_every_pad_length
    [0, 7, 1000, 5000, 20_000].each do |pad|
      PASSES_WITH_NOTES.each do |at|
        assert_operator longest_wake({ effect: at }, pad: pad), :<=, Driver::COMPILE_TICK_P95_TSTATES, "pad #{pad}, pass #{at}"
        assert_operator longest_wake({ wave: at }, pad: pad), :<=, Driver::COMPILE_TICK_P95_TSTATES, "pad #{pad}, pass #{at}"
      end
    end
  end

  # --- what stays refused ---

  private def refusal_of(asks, wakes: 50)
    z80_built(asks) { VBlank.build("RECORDED BESIDE", console: :genesis, out: nil, err: nil, &body_of(asks, wakes: wakes)) }
    nil
  rescue Genesis::LoweringError => e
    e
  end

  # A wave and an effect that can come in one pass were already refused for the time a wave takes
  # (SoundRequestsPerPass.wave_wake_cost); a recorded part changes nothing about that.
  def test_an_effect_and_a_wave_in_one_pass_beside_a_recorded_part_are_refused_in_plain_words
    error = refusal_of({ effect: 8, wave: 8 })

    assert_kind_of Genesis::LoweringError, error
    assert_match(/1 waves and start 1 sound effects/, error.message)
  end

  # A song with a recorded part, a sound effect and a beep or a noise that can come in one pass: the
  # wake that starts them with a recorded note runs past the bound (16,800 T-states against
  # 15,640), so the build says so rather than let the sounds come late.
  def test_an_effect_and_a_beep_in_one_pass_beside_a_recorded_part_are_refused_with_the_figures
    [{ effect: 10, beep: 10 }, { effect: 10, noise: 10 }].each do |asks|
      error = refusal_of(asks)

      assert_kind_of Genesis::LoweringError, error, asks.inspect
      assert_match(/sound effect.*`beep` or a `noise`/m, error.message)
    end
  end

  # At 25 wakes a second a wake takes the requests of two or three passes (the second's batch
  # waits for the first's wake: SoundRequestsPerPass.batches_waiting), so an effect on one pass and
  # a beep on the next share a wake of the same length as both in one pass.
  def test_an_effect_and_a_beep_on_consecutive_passes_are_refused_at_25_wakes_a_second
    error = refusal_of({ effect: 10, beep: 11, exclusive: true }, wakes: 25)

    assert_kind_of Genesis::LoweringError, error
    assert_match(/sound effect.*`beep` or a `noise`/m, error.message)
  end

  # A wake at 50 a second can take two passes' requests, and every such wake measured inside the
  # bound (SoundRequestsPerPass::MOST_PASSES_FOR_EFFECT_BESIDE_OWN_SOUND), so it is not refused.
  def test_an_effect_and_a_beep_on_consecutive_passes_are_not_refused_at_50_wakes_a_second
    assert_nil refusal_of({ effect: 10, beep: 11, exclusive: true }, wakes: 50)
  end

  def test_an_effect_and_a_beep_on_consecutive_passes_are_not_refused_at_100_wakes_a_second
    assert_nil refusal_of({ effect: 10, beep: 11, exclusive: true }, wakes: 100)
  end

  def test_an_effect_alone_is_not_refused_at_25_wakes_a_second
    assert_nil refusal_of({ effect: 10 }, wakes: 25)
  end

  # The refusal speaks to a game's author: no processor's clock counts in it.
  def test_the_refusal_of_an_effect_and_a_beep_says_nothing_of_the_sound_processors_clock
    error = refusal_of({ effect: 10, beep: 10 })

    refute_match(/T-states/, error.message)
  end

  # The nearest wrong refusal is one that also turns away a game whose effect and beep cannot come
  # in one pass, or one with only an effect or only a beep.
  def test_an_effect_and_a_beep_that_cannot_come_in_one_pass_are_not_refused
    [{ effect: 10, beep: 12, exclusive: true }, { effect: 10 }, { beep: 10 }].each do |asks|
      assert_nil refusal_of(asks), asks.inspect
    end
  end

  # A game whose sound program is over the sound processor's room is refused: the refusal says how
  # many bytes it is and how many are over. The game is the one with the most in it that fits
  # (effects, the game's own sounds and a glide, with the recordings); +program_pad_bytes+ makes
  # the program longer.
  # (Effects and a wave are refused for the time a wave takes before the room is counted, above.)
  def test_effects_and_a_beep_beside_a_glide_are_refused_with_the_figures_when_the_program_is_too_long
    asks = { effect: 12, beep: 8, noise: 9, glide: true, exclusive: true }
    error = assert_raises(Genesis::LoweringError) do
      Driver.with_clock_driver_built(plays_songs: true, holds_voices: true, program_pad_bytes: 400) do
        VBlank.build("RECORDED BESIDE", console: :genesis, out: nil, err: nil, &body_of(asks))
      end
    end

    assert_match(/sound program of this game is \d+ bytes\. That is \d+ more/, error.message)
  end

  # An effect whose part plays a recording takes a mixer voice from the song's recorded part, by
  # rank (Reference::Mixer#start_music_note). It is refused with the effects.
  def test_an_effect_that_plays_a_recording_is_refused_in_plain_words
    pcm = (0...SAMPLES).map { |index| ((index * 5) % PERIOD) - 128 }
    score = song
    recorded_effect = Score.new(tempo: 60, ticks_per_beat: 24, length: 6, plays_once: true, parts: [Score::Part.new(plays: :voice, notes: [note(0, 3)])])
    body = proc do
      enable_sound
      sound_driver interrupts_per_second: 50
      sample :voice, pcm: pcm, rate: RATE
      tunes = songs :music, [score]
      sfx = sound_effects :sfx, { hit: recorded_effect }
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        sfx.play :hit if count == 12
        count += 1
        wait_vblank
      end
    end
    error = assert_raises(Genesis::LoweringError) do
      Driver.with_clock_driver_built(plays_songs: true, holds_voices: true) { VBlank.build("RECORDED BESIDE", console: :genesis, out: nil, err: nil, &body) }
    end

    assert_match(/recorded part/, error.message)
  end

  # --- the room ---

  private def program_size(holds: false, own: false, recordings: true)
    plan = Genesis::Runtime::Wakes.plan_of(program_of({}))
    Driver.with_clock_driver_built(plays_songs: true, holds_voices: holds) do
      Driver.with_own_sounds(own) { Driver.with_recordings(recordings) { Driver.program(plan).code.size } }
    end
  end

  # What a beep and a noise add to the recordings' program: it fits below the recordings' state
  # with a glide too, which has the least room.
  def test_the_own_sounds_beside_a_recording_fit_below_the_recordings_state_with_and_without_a_glide
    assert_operator program_size(own: true), :<=, Recording::STATE
    assert_operator program_size(own: true, recordings: :glides), :<=, Recording::GLIDE_STATE
  end
end
