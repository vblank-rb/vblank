# frozen_string_literal: true

require "test_helper"

# The game's own sounds (`beep`, `noise`, `wave`, `stop_wave`) with the Z80 playing the songs
# (Runtime::ClockPlayer). Each sound travels from the 68000 to the Z80's ring as one request: the
# number of its row in the cartridge's table and its sound log entry (and, before it, the stops of
# what a song's note was doing on the voice), and takes effect on the first wake at or after the
# blank that ends the pass that made it, where the interpreter's program stamps it
# (Reference::SoundProgram#end_pass). A beep takes the second square voice, so a song's note there
# stops wobbling, stepping its shapes and swelling (Reference::Player#game_sound_on), and a fall
# or a fade it had gives way to the beep's own loudness. The sound's own fade is counted a wake at
# a time (Runtime::ClockPlayer, OWN_FADING).
#
# `wave` is eight writes of the FM chip (the first FM voice plays the waveform as four sines), a
# row of the table that the wake writes once, after every request is taken.
class TestGenesisZ80OwnSounds < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Driver = Genesis::Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites

  WAKES = 50
  FRAMES = 110
  BEEP_AT = 10
  SWELLING_BEEP_AT = 9 # before the second voice's swell, counted by time, has finished

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  private def ruler(length) = (0...length).map { |tick| note(tick, tick.even? ? :C5 : :D5, 1, volume: 5) }

  # A ruler on the first square voice, so each wake is known by what it writes, and +second+ on the
  # second, the voice a beep takes.
  private def score_with(second, **options)
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true, parts: [Score::Part.new(notes: ruler(40)), second], **options)
  end

  private def plain_score = score_with(Score::Part.new(notes: (0..9).map { |step| note(step * 4, :C4, 4, volume: 9) }))

  # A long note on the second voice, so a beep finds it sounding.
  private def long_note_score(**part) = score_with(Score::Part.new(notes: [note(1, :C4, 38, volume: 9)], **part))

  # The game plays the song on pass 2, beeps on +beep_at+ (decaying as +beep_decay+ says), makes a
  # noise on +noise_at+, stops the wave on +stop_wave_at+ and sets the music volume to +level+ on
  # pass +level_at+ (nil: never).
  private def program_of(score, beep_at: nil, beep_decay: :fast, noise_at: nil, stop_wave_at: nil, level_at: nil, level: 50, second_beep_at: nil, waves: {}, wakes: WAKES, play_at: 2, late_beep_at: nil)
    game = VBlank.game("Z80 OWN", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == play_at
        music_volume level if count == level_at
        beep 880, decay: beep_decay if count == beep_at
        beep 440, decay: :none if count == second_beep_at
        noise :explosion if count == noise_at
        waves.each { |at, (shape, pitch, volume)| wave shape, pitch, volume: volume if count == at }
        stop_wave if count == stop_wave_at
        beep 880, decay: :none if count == late_beep_at
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  private def z80_log(program, frames: FRAMES)
    Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log.entries
  end

  private def interpreter_log(program, frames: FRAMES) = Reference.new.run(program, frames: frames).audio

  private def checked_run(program, frames: FRAMES) = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program, frames: frames) }

  private def assert_logs_alike(score, at_least: 10, **own)
    program = program_of(score, **own)
    z80 = z80_log(program)
    interpreter = interpreter_log(program)

    assert_operator z80.size, :>=, at_least
    assert_equal interpreter.first(z80.size), z80.first(interpreter.size)
    z80
  end

  private def entries_of(log, kind, channel) = log.select { |entry| entry.first == kind && entry[1] == channel }

  def test_a_beep_over_a_song_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, beep_at: BEEP_AT)

    assert_equal 1, z80.count { |entry| entry.first == :beep }
  end

  def test_each_decay_of_a_beep_logs_what_the_interpreter_logs
    %i[fast medium slow none].each { |decay| assert_logs_alike(plain_score, beep_at: BEEP_AT, beep_decay: decay) }
  end

  def test_a_noise_over_a_song_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, noise_at: BEEP_AT)

    assert_equal 1, z80.count { |entry| entry.first == :noise }
  end

  def test_two_sounds_in_one_pass_log_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, beep_at: BEEP_AT, noise_at: BEEP_AT, stop_wave_at: BEEP_AT)

    assert_equal %i[beep noise stop_wave], z80.map(&:first) & %i[beep noise stop_wave]
  end

  def test_stopping_the_wave_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, stop_wave_at: BEEP_AT)

    assert_equal 1, z80.count { |entry| entry.first == :stop_wave }
  end

  # The beep is heard from the wake that takes its request: a pass later is a different log.
  def test_a_beep_a_pass_late_is_not_the_interpreters_log
    z80 = z80_log(program_of(plain_score, beep_at: BEEP_AT))

    refute_equal interpreter_log(program_of(plain_score, beep_at: BEEP_AT + 3)).first(z80.size), z80
  end

  def test_the_checked_run_passes_a_beep_over_a_song
    checked_run(program_of(plain_score, beep_at: BEEP_AT))
  end

  def test_the_checked_run_passes_a_beep_that_decays_slowly
    run = checked_run(program_of(plain_score, beep_at: BEEP_AT, beep_decay: :slow))

    assert_equal 1, run.z80_log.entries.count { |entry| entry.first == :beep }
  end

  def test_the_checked_run_passes_a_beep_after_a_beep
    checked_run(program_of(plain_score, beep_at: BEEP_AT, beep_decay: :slow, second_beep_at: BEEP_AT + 3))
  end

  def test_the_checked_run_passes_a_noise_over_a_song
    checked_run(program_of(plain_score, noise_at: BEEP_AT))
  end

  def test_the_checked_run_passes_the_wave_stopped
    checked_run(program_of(plain_score, stop_wave_at: BEEP_AT))
  end

  # The bytes the PSG is sent for the sound, in the order the 68000 player would have sent them
  # (Runtime::Sound.command_for): a noise is its tone's two bytes, its setting, and its loudness,
  # and a setting alone is one byte, not one and a second.
  private def psg_bytes(run) = run.sound_clock.sound_writes.filter_map { |chip, _register, value, _clock| value if chip == :psg }

  private def written_for(entry)
    Chip.for_entry(entry).flat_map do |write|
      command, first, second = Genesis::Runtime::Sound.command_for(write)
      case command
      when Genesis::Runtime::Sound::WRITE_PSG then second == Genesis::Runtime::Sound::ONE_BYTE ? [first] : [first, second]
      when Genesis::Runtime::Sound::SET_LOUD then [0x90 | ((first >> 8) << 5) | Chip::ATTENUATION.fetch(first & 0xFF)]
      else []
      end
    end
  end

  def test_a_noise_sends_the_psg_the_bytes_the_68000_player_would_send
    run = checked_run(program_of(plain_score, noise_at: BEEP_AT))
    entry = run.z80_log.entries.find { |logged| logged.first == :noise }
    bytes = psg_bytes(run)
    sent = written_for(entry)
    at = (0..(bytes.size - sent.size)).find { |from| bytes.slice(from, sent.size) == sent }

    refute_nil at, "the PSG was sent #{sent.inspect} in a row"
  end

  def test_a_beep_sends_the_psg_the_bytes_the_68000_player_would_send
    run = checked_run(program_of(plain_score, beep_at: BEEP_AT))
    entry = run.z80_log.entries.find { |logged| logged.first == :beep }
    bytes = psg_bytes(run)
    sent = written_for(entry)

    refute_nil (0..(bytes.size - sent.size)).find { |from| bytes.slice(from, sent.size) == sent }, "the PSG was sent #{sent.inspect} in a row"
  end

  # A beep takes the voice a wobbling note holds: the note's wobble stops, as the interpreter's
  # does (Reference::Player#game_sound_on).
  def test_a_beep_stops_the_wobble_of_the_note_on_its_voice
    score = long_note_score(vibrato: { depth: :wide, speed: :fast, after: 1 })
    z80 = assert_logs_alike(score, beep_at: BEEP_AT)
    unbeeped = z80_log(program_of(score))
    beep = z80.index { |entry| entry.first == :beep }

    assert_operator entries_of(unbeeped, :wobble, 2).size, :>, entries_of(z80, :wobble, 2).size
    assert_empty entries_of(z80.drop(beep), :wobble, 2)
    checked_run(program_of(score, beep_at: BEEP_AT))
  end

  def test_a_beep_stops_the_tone_shapes_of_the_note_on_its_voice
    score = long_note_score(duty: %i[half quarter eighth half])
    z80 = assert_logs_alike(score, beep_at: BEEP_AT)
    unbeeped = z80_log(program_of(score))
    beep = z80.index { |entry| entry.first == :beep }

    assert_operator entries_of(unbeeped, :duty, 2).size, :>, entries_of(z80, :duty, 2).size
    assert_empty entries_of(z80.drop(beep), :duty, 2)
    checked_run(program_of(score, beep_at: BEEP_AT))
  end

  # A `noise` has no channel to take from a song's note: it stops none of the second voice's.
  def test_a_noise_leaves_the_wobble_on_the_second_voice
    score = long_note_score(vibrato: { depth: :wide, speed: :fast, after: 1 })
    z80 = assert_logs_alike(score, noise_at: BEEP_AT)
    noise = z80.index { |entry| entry.first == :noise }

    refute_empty entries_of(z80.drop(noise), :wobble, 2)
  end

  def test_the_checked_run_passes_a_beep_over_a_note_that_falls
    score = score_with(Score::Part.new(notes: [note(1, :A4, 30, volume: 15, fall: { steps: 4, every: 2, after: 3 })]))

    checked_run(program_of(score, beep_at: BEEP_AT, beep_decay: :none))
  end

  def test_the_checked_run_passes_a_beep_over_a_note_that_fades
    score = score_with(Score::Part.new(notes: [note(1, :A4, 30, volume: 15)], decay: :slow))

    checked_run(program_of(score, beep_at: BEEP_AT, beep_decay: :none))
  end

  # A note the song strikes on the beep's voice takes it back: the beep's fade is over.
  def test_a_song_note_after_a_fading_beep_takes_the_voice_back
    score = score_with(Score::Part.new(notes: [note(1, :C4, 4, volume: 9), note(20, :E4, 10, volume: 12)]))

    checked_run(program_of(score, beep_at: BEEP_AT, beep_decay: :slow))
  end

  def test_a_noise_over_a_drum_part_is_taken_back_by_the_next_hit
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
                      parts: [Score::Part.new(notes: ruler(40)),
                              Score::Part.new(plays: :noise, decay: :none, notes: [note(2, :A5, 2, volume: 6), note(24, :A5, 2, volume: 9)])])

    checked_run(program_of(score, noise_at: 10))
  end

  # In a game that sets the music volume the sound's requests are numbered one later.
  def test_a_beep_in_a_game_that_sets_the_music_volume_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, beep_at: BEEP_AT, level_at: 4)

    assert_equal 1, z80.count { |entry| entry.first == :beep }
    assert_includes z80.map(&:first), :loudness
    checked_run(program_of(plain_score, beep_at: BEEP_AT, level_at: 4))
  end

  def test_a_beep_in_a_game_that_sets_the_music_volume_stops_the_swell_of_its_voice
    score = long_note_score(swell: :fast)
    z80 = assert_logs_alike(score, beep_at: SWELLING_BEEP_AT, level_at: 4)
    unbeeped = z80_log(program_of(score, level_at: 4))

    assert_operator unbeeped.count { |entry| entry.first == :loudness && entry[1] == 2 }, :>, z80.count { |entry| entry.first == :loudness && entry[1] == 2 }
    checked_run(program_of(score, beep_at: SWELLING_BEEP_AT, level_at: 4))
  end

  # The wake that takes a beep, a noise and a stopped wave in one batch, with a beep fading each
  # wake after it, costs the Z80 no more than the tick of the sound driver Compile wrote for a game
  # on this console (Driver::COMPILE_TICK_P95_TSTATES, whose comment says where that was measured),
  # as test_genesis_z80_tick_cost.rb holds a song's ticks.
  def test_the_wake_that_takes_three_sounds_costs_no_more_than_compiles_95th_percentile_tick
    log = checked_run(program_of(plain_score, beep_at: BEEP_AT, beep_decay: :slow, noise_at: BEEP_AT, stop_wave_at: BEEP_AT)).z80_log
    spans = log.arrivals.each_index.filter_map do |at|
      next unless log.arrivals[at].kind == :wake

      ended = log.arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns }
      (ended.cycle - log.arrivals[at].cycle) / Driver::CYCLES_A_TSTATE if ended
    end

    assert_operator spans.size, :>=, 40, "a tick for each wake"
    assert_operator spans.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  def test_the_requests_are_numbered_as_the_ring_names_them
    names = Genesis::Runtime::Wakes::Z80_OWN_SOUND_ROUTINES
    player = Genesis::Runtime::ClockPlayer

    assert_equal "rt_sound_silence", names.fetch(player::OWN_SILENCE)
    assert_equal "rt_sound_log", names.fetch(player::OWN_LOG)
    assert_equal "rt_music_stop_wobble", names.fetch(player::OWN_STOP_WOBBLE)
    assert_equal "rt_music_stop_shapes", names.fetch(player::OWN_STOP_SHAPES)
    assert_equal "rt_music_stop_swell", names.fetch(player::OWN_STOP_SWELL)
    assert_equal "rt_sound_wave", names.fetch(player::OWN_WAVE)
    assert_equal "rt_sound_beep", names.fetch(player::OWN_BEEP)
    assert_equal "rt_sound_noise", names.fetch(player::OWN_NOISE)
  end

  # The FM chip's writes (register, value), in the order they were sent.
  private def fm_writes(run) = run.sound_clock.sound_writes.filter_map { |chip, register, value, _clock| [register, value] if chip == :fm }

  def test_a_wave_over_a_song_logs_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, waves: { BEEP_AT => [:square, :C4, :full] })

    assert_equal 1, z80.count { |entry| entry.first == :wave }
  end

  def test_each_waveform_and_volume_of_a_wave_logs_what_the_interpreter_logs
    [[:sine, :half], [:triangle, :quarter], [:sawtooth, :full]].each do |shape, volume|
      assert_logs_alike(plain_score, waves: { BEEP_AT => [shape, :A3, volume] })
    end
  end

  def test_a_wave_and_then_its_stop_log_what_the_interpreter_logs
    z80 = assert_logs_alike(plain_score, waves: { BEEP_AT => [:square, :C4, :full] }, stop_wave_at: BEEP_AT + 8, wakes: 100)

    assert_equal %i[wave stop_wave], z80.map(&:first) & %i[wave stop_wave]
  end

  def test_the_checked_run_passes_a_wave_over_a_song
    checked_run(program_of(plain_score, waves: { BEEP_AT => [:square, :C4, :full] }))
  end

  def test_the_checked_run_passes_a_wave_and_its_stop
    checked_run(program_of(plain_score, waves: { BEEP_AT => [:sawtooth, :E4, :half] }, stop_wave_at: BEEP_AT + 8, wakes: 100))
  end

  # The FM chip is sent the wave voice's setup once, as the game starts (the registers every wave
  # sets alike), and each wave sends only what differs: the key off, the levels, the pitch and the
  # key on, in a row with nothing between them from the sound. Together they leave the chip as the
  # writes the 68000 player would send do.
  def test_a_wave_sends_the_fm_chip_the_setup_once_and_then_what_differs
    score = plain_score
    game = VBlank.game("Z80 WAVE SETUP", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        if count == 10
          wave :triangle, :C4, volume: :full
        elsif count == 18
          wave :sine, :E4, volume: :half
        end
        count += 1
        wait_vblank
      end
    end
    run = checked_run(game.program(console: :genesis))
    entries = run.z80_log.entries.select { |logged| logged.first == :wave }
    written = fm_writes(run)
    setup = Chip.wave_voice_setup.map { |write| [write[1], write[2]] }

    refute_includes written.map(&:first), 0xFF, "a pair that is no write was sent to the chip"
    assert_equal 1, written.each_cons(setup.size).count(setup), "the wave voice's setup was sent once"
    entries.each do |entry|
      changes = Chip.wave_changes(entry.last).map { |write| [write[1], write[2]] }

      refute_nil (0..(written.size - changes.size)).find { |from| written.slice(from, changes.size) == changes }, "the FM chip was sent #{changes.inspect} in a row"
    end
  end

  # One wave's 34 writes (register, value), as the 68000 player sent them before the wave voice's
  # setup was taken out of each wave: the key off, each operator's settings, the algorithm and
  # speakers, the four levels, the pitch, the key on.
  SAWTOOTH_C4_FULL_WRITES = [[40, 0], [48, 1], [80, 31], [96, 0], [112, 0], [128, 15], [144, 0], [56, 2], [88, 31], [104, 0], [120, 0], [136, 15],
                             [152, 0], [52, 3], [84, 31], [100, 0], [116, 0], [132, 15], [148, 0], [60, 4], [92, 31], [108, 0], [124, 0], [140, 15],
                             [156, 0], [176, 7], [180, 192], [64, 10], [72, 18], [68, 23], [76, 26], [164, 29], [160, 8], [40, 240]].freeze
  SINE_A3_QUARTER_WRITES = [[40, 0], [48, 1], [80, 31], [96, 0], [112, 0], [128, 15], [144, 0], [56, 2], [88, 31], [104, 0], [120, 0], [136, 15],
                            [152, 0], [52, 3], [84, 31], [100, 0], [116, 0], [132, 15], [148, 0], [60, 4], [92, 31], [108, 0], [124, 0], [140, 15],
                            [156, 0], [176, 7], [180, 192], [64, 26], [72, 82], [68, 82], [76, 82], [164, 28], [160, 59], [40, 240]].freeze

  # The setup and a wave's changes together leave each register as the whole wave's writes do, and
  # the setup has no register a wave's changes write (so a wave after another sets what differs).
  def test_the_wave_voice_setup_and_changes_leave_the_registers_the_whole_wave_does
    [[{ shape: :sawtooth, frequency: 261.63, volume: :full }, SAWTOOTH_C4_FULL_WRITES],
     [{ shape: :sine, frequency: 220.0, volume: :quarter }, SINE_A3_QUARTER_WRITES]].each do |params, literal|
      pairs = ->(writes) { writes.map { |write| [write[1], write[2]] } }

      assert_equal literal, pairs.(Chip.wave(params))
      assert_equal literal.to_h, pairs.(Chip.wave_voice_setup + Chip.wave_changes(params)).to_h
      assert_equal 26, Chip.wave_voice_setup.size
      assert_empty Chip.wave_voice_setup.map { |write| write[1] } & Chip.wave_changes(params).map { |write| write[1] }
    end
  end

  # A patch byte wrong, or the writes a wake late, is not the interpreter's log or the checked run.
  def test_a_wave_asked_a_pass_late_is_not_the_interpreters_log
    z80 = z80_log(program_of(plain_score, waves: { BEEP_AT => [:square, :C4, :full] }))

    refute_equal interpreter_log(program_of(plain_score, waves: { BEEP_AT + 3 => [:square, :C4, :full] })).first(z80.size), z80
  end

  # A wake that takes the wave's writes is held to the cost bound of any wake of a song's player.
  def test_no_wake_of_a_wave_takes_more_than_compiles_95th_percentile_tick
    program = program_of(plain_score, waves: { BEEP_AT => [:sawtooth, :C4, :full] })
    log = Driver.with_clock_driver_built(plays_songs: true, z80_log: true) { Genesis::HeadlessRun.new.run(program, frames: FRAMES) }.z80_log
    wakes = log.arrivals.each_index.filter_map do |at|
      next unless log.arrivals[at].kind == :wake

      ended = log.arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns }
      (ended.cycle - log.arrivals[at].cycle) / Driver::CYCLES_A_TSTATE if ended
    end

    assert_operator wakes.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
  end

  private def wake_tstates_of(program, frames: FRAMES)
    log = Driver.with_clock_driver_built(plays_songs: true, z80_log: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }.z80_log
    log.arrivals.each_index.filter_map do |at|
      next unless log.arrivals[at].kind == :wake

      ended = log.arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns }
      (ended.cycle - log.arrivals[at].cycle) / Driver::CYCLES_A_TSTATE if ended
    end
  end

  # Two songs, the first played on pass 2 and the second on +switch_at+, with the own sound
  # (:wave, :beep, :noise or nil) made on pass 6, a few passes after the first song starts.
  # Whether a switch wake runs long depends on where the switch falls among the song's ticks, so
  # the tests try every pass from 3 up.
  private def switch_program(own, switch_at, wakes: 100)
    first = plain_score
    second = score_with(Score::Part.new(notes: (0..9).map { |step| note(step * 4, :E4, 4, volume: 9) }))
    game = VBlank.game("Z80 OWN SWITCH", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      tunes = songs :music, [first, second]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        tunes.play 1 if count == switch_at
        wave :sawtooth, :C4, volume: :full if own == :wave && count == 6
        beep 880, decay: :fast if own == :beep && count == 6
        noise :explosion if own == :noise && count == 6
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  # The switch's wake takes up the new song and silences the old one's voices, which the song's own
  # tick is also doing on the wake it falls on. Where the switch lands on a tick, the wake is the
  # longest the driver makes, so every pass the switch can be asked on is tried.
  private def assert_no_switch_wake_over_the_bound(own, wakes)
    over = (3..56).filter_map do |at|
      longest = wake_tstates_of(switch_program(own, at, wakes: wakes), frames: 75).max
      "switch on pass #{at}: #{longest}" if longest > Driver::COMPILE_TICK_P95_TSTATES
    end

    assert_empty over, "wakes over #{Driver::COMPILE_TICK_P95_TSTATES} T-states at #{wakes} wakes a second, own sound #{own.inspect}"
  end

  SWITCH_WAKE_RATES = [25, 50, 100].freeze

  [nil, :wave, :beep, :noise].each do |own|
    SWITCH_WAKE_RATES.each do |wakes|
      define_method("test_no_song_switch_wake_is_over_the_bound_with_#{own || :no}_own_sound_at_#{wakes}_wakes_a_second") do
        assert_no_switch_wake_over_the_bound(own, wakes)
      end
    end
  end

  # The checked run holds every chip write to the retail driver's lateness bound, so a switch
  # whose notes or whose own sound's fade are written late fails it.
  %i[wave beep noise].each do |own|
    SWITCH_WAKE_RATES.each do |wakes|
      define_method("test_the_checked_run_passes_a_song_switch_over_a_#{own}_at_#{wakes}_wakes_a_second") do
        (3..40).each { |at| checked_run(switch_program(own, at, wakes: wakes), frames: 75) }
      end
    end
  end

  # The song's ticks fall on different wakes, so a wave's writes share a wake with a song tick on
  # some passes and not on others. The bound holds on every pass the wave can be made on, through
  # the whole song to the wake that stops it (the song starts on pass 2 and runs about 100 passes),
  # at the wake rates a wave can be built at (at 25 a second the pass's requests do not fit the
  # ring), and with the song started a few passes later so that its ticks fall on other wakes.
  private def assert_no_wake_of_a_wave_over_the_bound_on_any_pass(wakes, play_at)
    (4..110).each do |at|
      program = program_of(plain_score, waves: { at => [:sawtooth, :C4, :full] }, wakes: wakes, play_at: play_at)

      assert_operator wake_tstates_of(program, frames: FRAMES + 10).max, :<=, Driver::COMPILE_TICK_P95_TSTATES,
                      "wave on pass #{at}, #{wakes} wakes a second, song from pass #{play_at}"
    end
  end

  def test_no_wake_of_a_wave_is_over_the_bound_on_any_pass_at_50_wakes_a_second
    assert_no_wake_of_a_wave_over_the_bound_on_any_pass(50, 2)
  end

  def test_no_wake_of_a_wave_is_over_the_bound_on_any_pass_at_100_wakes_a_second
    assert_no_wake_of_a_wave_over_the_bound_on_any_pass(100, 2)
  end

  def test_no_wake_of_a_wave_is_over_the_bound_on_any_pass_with_the_song_started_on_pass_3
    assert_no_wake_of_a_wave_over_the_bound_on_any_pass(50, 3)
  end

  def test_no_wake_of_a_wave_is_over_the_bound_on_any_pass_with_the_song_started_on_pass_7
    assert_no_wake_of_a_wave_over_the_bound_on_any_pass(50, 7)
  end

  # A wave's writes take two wakes, and a request asked after it (a stop of the wave, a second
  # wave) is carried out after the last of them, as the interpreter orders it: the chip ends as the
  # interpreter's log says, which the checked run reads at each pass's end.
  def test_a_stop_asked_in_the_pass_of_a_wave_comes_after_its_writes
    program = program_of(plain_score, waves: { BEEP_AT => [:sawtooth, :C4, :full] }, stop_wave_at: BEEP_AT, wakes: 100)
    run = checked_run(program)

    assert_equal %i[wave stop_wave], run.z80_log.entries.map(&:first) & %i[wave stop_wave]
  end

  def test_a_second_wave_asked_in_the_pass_after_a_wave_is_not_mixed_into_its_writes
    program = program_of(plain_score, waves: { BEEP_AT => [:sawtooth, :C4, :full], (BEEP_AT + 1) => [:square, :E4, :half] }, wakes: 100)
    run = checked_run(program)

    assert_equal 2, run.z80_log.entries.count { |entry| entry.first == :wave }
  end

  # A wave sends the chip a few writes (what differs from the one before), so a wave on every
  # pass, or on every second, third or fourth, fits the wakes at 50 and 100 a second: it is built
  # and the Z80 plays what the interpreter plays, with no batch lost (a run stops on one lost).
  # The two waves alternate so each differs from the one before.
  private def waves_every_program(period, wakes)
    score = plain_score
    game = VBlank.game("Z80 WAVES EVERY #{period}", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        if count % period == 0 && count < 100
          if count % (period * 2) == 0
            wave :sawtooth, :C4, volume: :full
          else
            wave :square, :E4, volume: :half
          end
        end
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  WAVE_RATES = [50, 100].freeze

  [1, 2, 3].each do |period|
    WAVE_RATES.each do |wakes|
      define_method(:"test_a_wave_every_#{period}_passes_at_#{wakes}_wakes_a_second_is_heard_as_the_interpreter_hears_it") do
        program = waves_every_program(period, wakes)
        run = checked_run(program, frames: 120)
        z80 = run.z80_log.entries

        assert_operator z80.count { |entry| entry.first == :wave }, :>=, 30 / period
        assert_equal interpreter_log(program, frames: 120).first(z80.size), z80
      end
    end
  end

  private def wave_game(wakes, name, &body)
    score = plain_score
    game = VBlank.game("Z80 #{name}", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      tunes = songs :music, [score]
      instance_exec(tunes, &body)
    end
    game.program(console: :genesis)
  end

  # A wave the game makes on every pass, however few wakes a second there are, is built and heard as
  # the interpreter hears it: a wave is one request with the number of its row in the cartridge, and
  # the wake that takes several waves writes the last one's registers once. Nothing is refused for
  # how often an `if` comes true, and no batch is lost (a run stops on one lost).
  [25, 50, 100].each do |wakes|
    define_method(:"test_a_wave_on_every_pass_at_#{wakes}_wakes_a_second_is_heard_as_the_interpreter_hears_it") do
      program = wave_game(wakes, "WAVE EVERY PASS") do |tunes|
        count = 0
        game_loop do
          tunes.play 0 if count == 2
          if count < 100
            if count.even?
              wave :sawtooth, :C4, volume: :full
            else
              wave :square, :E4, volume: :half
            end
          end
          count += 1
          wait_vblank
        end
      end
      run = checked_run(program, frames: 130)

      assert_equal 100, run.z80_log.entries.count { |entry| entry.first == :wave }
      assert_equal interpreter_log(program, frames: 130).first(run.z80_log.entries.size), run.z80_log.entries
    end
  end

  # What the code makes only now and then is a burst the wakes drain in between: one wave a second
  # at 25 wakes a second, and two waves in a pass the game makes once, are built and heard.
  def test_a_wave_made_now_and_then_is_built_where_a_wave_on_every_pass_is_refused
    program = wave_game(25, "WAVE EVERY SECOND") do |tunes|
      game_loop do
        tunes.play 0
        every(60) { wave :sawtooth, :C4, volume: :full }
        wait_vblank
      end
    end

    assert_operator checked_run(program, frames: 150).z80_log.entries.count { |entry| entry.first == :wave }, :>=, 2
  end

  def test_two_waves_in_a_pass_that_is_made_once_are_built_and_heard_at_50_wakes_a_second
    program = wave_game(50, "TWO WAVES ONCE") do |tunes|
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        if count == 10
          wave :sawtooth, :C4, volume: :full
          wave :square, :E4, volume: :half
        end
        count += 1
        wait_vblank
      end
    end

    assert_equal 2, checked_run(program, frames: 80).z80_log.entries.count { |entry| entry.first == :wave }
  end

  # A wave inside a counted loop is as many waves as the loop counts, each logged and the last one
  # heard: four in a pass at 50 wakes a second and eight at 100 are built and played.
  def test_waves_from_a_counted_loop_on_every_pass_are_heard_as_the_interpreter_hears_them
    [[50, 4], [100, 8]].each do |wakes, turns|
      program = wave_game(wakes, "WAVES IN A LOOP") do |tunes|
        count = 0
        game_loop do
          tunes.play 0 if count == 2
          repeat(turns) { |_turn| wave :sawtooth, :C4, volume: :full } if count < 30
          count += 1
          wait_vblank
        end
      end
      run = checked_run(program, frames: 60)

      assert_equal 30 * turns, run.z80_log.entries.count { |entry| entry.first == :wave }, "#{turns} waves a pass, #{wakes} wakes a second"
    end
  end

  # More waves than a wake takes beside a song's tick (eight, with the passes waiting for it) would
  # sound late, so the build refuses them in plain words, naming a way out.
  def test_waves_from_a_counted_loop_that_a_wake_cannot_take_are_refused
    [[25, 3], [50, 5], [100, 10]].each do |wakes, turns|
      program = wave_game(wakes, "WAVES IN A BIG LOOP") do |tunes|
        game_loop do
          tunes.play 0
          repeat(turns) { |_turn| wave :sawtooth, :C4, volume: :full }
          wait_vblank
        end
      end
      error = assert_raises(Genesis::LoweringError, "#{turns} waves a pass, #{wakes} wakes a second") { z80_log(program) }

      assert_includes error.message, "waves"
      assert_includes error.message, "wake the sound driver more often"
    end
  end

  def test_the_waves_of_a_counted_loop_that_the_wakes_carry_are_heard_as_the_interpreter_hears_them
    program = wave_game(100, "WAVES IN A LOOP THAT FIT") do |tunes|
      count = 0
      game_loop do
        tunes.play 0
        repeat(3) { |_turn| wave :sawtooth, :C4, volume: :full } if count < 40
        count += 1
        wait_vblank
      end
    end
    run = checked_run(program, frames: 60)

    assert_operator run.z80_log.entries.count { |entry| entry.first == :wave }, :>=, 100
  end

  # Waves on each side of a wait in one loop are two waves in a pass on average: built and heard.
  def test_waves_either_side_of_a_wait_in_the_loop_are_heard_as_the_interpreter_hears_them
    program = wave_game(50, "WAVES EACH SIDE") do |tunes|
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        wave :sawtooth, :C4, volume: :full if count < 30
        wait_vblank
        wave :square, :E4, volume: :half if count < 30
        count += 1
        wait_vblank
      end
    end
    run = checked_run(program, frames: 90)

    assert_equal 60, run.z80_log.entries.count { |entry| entry.first == :wave }
  end

  # A loop that counts as many times as a variable says is as many waves as the variable says, and
  # the build accepts it as it does any other sound a loop makes.
  def test_a_wave_in_a_loop_counted_by_a_variable_is_heard_as_the_interpreter_hears_it
    program = wave_game(100, "WAVES IN A VARIABLE LOOP") do |tunes|
      times = 2
      count = 0
      game_loop do
        times = 2 if pressed(:a) # a write, so that times is a number the game keeps
        tunes.play 0 if count == 2
        repeat(times) { |_turn| wave :sawtooth, :C4, volume: :full } if count < 20
        count += 1
        wait_vblank
      end
    end
    run = checked_run(program, frames: 50)

    assert_equal 40, run.z80_log.entries.count { |entry| entry.first == :wave }
  end

  # The cartridge keeps one row for each different wave the game makes, however often it makes it.
  def test_the_cartridge_keeps_one_row_for_each_different_wave
    table_size = lambda do |waves|
      program = program_of(plain_score, waves: waves)
      Driver.with_clock_driver_built(plays_songs: true) { Driver.with_own_sounds(:wave) { Genesis::Z80SongTable.new(program).data.size } }
    end
    one = table_size.({ 10 => [:sawtooth, :C4, :full] })
    again = table_size.({ 10 => [:sawtooth, :C4, :full], 20 => [:sawtooth, :C4, :full], 30 => [:sawtooth, :C4, :full] })
    two = table_size.({ 10 => [:sawtooth, :C4, :full], 20 => [:square, :E4, :half] })

    assert_equal one, again
    assert_equal one + 16, two
  end

  # A beep or a noise is sent as the number of its row in the cartridge's table, one row for each
  # different one the game makes, however often it makes it.
  def test_the_cartridge_keeps_one_row_for_each_different_beep_and_noise
    score = plain_score
    table_size = lambda do |beeps, noises|
      game = VBlank.game("Z80 PSG ROWS", consoles: %i[genesis]) do
        enable_sound
        sound_driver interrupts_per_second: WAKES
        songs :music, [score]
        game_loop do
          beeps.each { |tone| beep tone }
          noises.each { |preset| noise preset }
          wait_vblank
        end
      end
      program = game.program(console: :genesis)
      Driver.with_clock_driver_built(plays_songs: true) { Driver.with_own_sounds(true) { Genesis::Z80SongTable.new(program).data.size } }
    end
    one = table_size.([880], [])
    again = table_size.([880, 880, 880], [])
    two = table_size.([880, 440], [])
    with_noise = table_size.([880], [:explosion])

    assert_equal one, again
    assert_equal one + Genesis::Z80SongTable::PSG_ROW_BYTES, two
    assert_equal one + Genesis::Z80SongTable::PSG_ROW_BYTES, with_noise
  end

  # The wave voice's setup is written by the sound processor as it starts, before any wake, so a
  # song started on the first passes and a wave made on them share no wake with it.
  def test_no_wake_is_over_the_bound_with_a_song_and_a_wave_on_the_first_passes
    [50, 100].each do |wakes|
      [0, 1].each do |play_at|
        [0, 1, 4].each do |wave_at|
          program = program_of(plain_score, waves: { wave_at => [:sawtooth, :C4, :full] }, wakes: wakes, play_at: play_at)

          assert_operator wake_tstates_of(program, frames: 60).max, :<=, Driver::COMPILE_TICK_P95_TSTATES, "song on pass #{play_at}, wave on pass #{wave_at}, #{wakes} wakes a second"
          checked_run(program, frames: 60)
        end
      end
    end
  end

  # The wave voice's registers are written only as the game starts, so a wave that follows a
  # different one must still set the levels and the pitch: the checked run holds the chip to the
  # log.
  def test_a_wave_after_a_different_wave_sets_what_differs
    score = plain_score
    game = VBlank.game("Z80 WAVES AFTER OTHERS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 100
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        if count == 10 || count == 18
          wave :sawtooth, :C4, volume: :full
        elsif count == 14
          wave :sine, :A3, volume: :quarter
        elsif count == 22
          wave :square, :E5, volume: :half
        end
        count += 1
        wait_vblank
      end
    end
    checked_run(game.program(console: :genesis))
  end

  # A song stopped, or one switched for another, between two waves leaves the wave voice's setup
  # alone (a song with no FM part writes none of it): the waves around them are heard as the
  # interpreter has them. (A switch asked on some other passes runs a wake past the bound in any
  # game with sounds of its own; that is its own fault, not the wave's.)
  def test_a_wave_after_a_song_stopped_or_switched_is_heard_as_the_interpreter_hears_it
    first = plain_score
    second = score_with(Score::Part.new(notes: (0..4).map { |step| note(step * 6, :E4, 4, volume: 9) }))
    game = VBlank.game("Z80 WAVE SONG SWITCH", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: 100
      tunes = songs :music, [first, second]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        tunes.play 1 if count == 20
        stop_music if count == 30
        if count == 10
          wave :sawtooth, :C4, volume: :full
        elsif count == 16
          wave :square, :E4, volume: :half
        elsif count == 24 || count == 34
          wave :sine, :G4, volume: :full
        end
        count += 1
        wait_vblank
      end
    end
    program = game.program(console: :genesis)
    run = checked_run(program, frames: 80)

    assert_equal interpreter_log(program, frames: 80).first(run.z80_log.entries.size), run.z80_log.entries
  end

  # A wave on one pass and a beep on the next (never both in one pass: the ring has room for one
  # wave's batch beside a waiting one). At 50 wakes a second two blanks can fall between two wakes,
  # so one wake takes both batches, and the wave's batch is cut. The beep's batch is taken, logged
  # sounded on that wake as the interpreter has it, not a wake late.
  private def wave_then_beep_program(at, wakes: WAKES)
    score = plain_score
    game = VBlank.game("Z80 WAVE THEN BEEP", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: wakes
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        if count == at
          wave :sawtooth, :C4, volume: :full
        else
          beep 880 if count == at + 1
        end
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  def test_a_beep_on_the_pass_after_a_wave_is_taken_on_its_own_wake_at_50_wakes_a_second
    (4..30).each do |at|
      run = checked_run(wave_then_beep_program(at), frames: at + 45)

      assert_includes run.z80_log.entries.map(&:first), :wave, "wave on pass #{at}"
    end
  end

  # A beep asked after the wave in the same pass sounds on that pass's wake, as the interpreter has
  # it: only the wave's own writes come a wake later. The chip is held to the log at the end of
  # every pass, the beep's registers included, while the wave's rest is left to come.
  def test_a_beep_asked_after_a_wave_in_one_pass_sounds_on_the_first_wake
    (4..16).each do |at|
      run = checked_run(program_of(plain_score, waves: { at => [:sawtooth, :C4, :full] }, late_beep_at: at, wakes: 100), frames: at + 45)

      assert_equal %i[wave beep], run.z80_log.entries.map(&:first) & %i[wave beep], "wave and beep on pass #{at}"
    end
  end

  # A song note cannot be struck on the wave's chip voice while the wave's rest waits, because no
  # such song is built: the wave plays on the first voice of the FM chip, and an FM part of a song
  # is refused beside a wave (Music#refuse_fm_beside_wave!), and so is a wave part, which the Z80
  # song player does not play. So no wake of a song can overwrite what a wave still has to write.
  private def song_with_part_on(plays)
    Score.new(tempo: 60, ticks_per_beat: 24, length: 40, plays_once: true,
              parts: [Score::Part.new(plays: plays, notes: (0..7).map { |step| note(2 + (step * 5), :C4, 3, volume: 9) })])
  end

  def test_a_song_with_an_fm_part_is_refused_beside_a_wave
    bell = VBlank::Audio::FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                                { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                                { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                                { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])
    error = assert_raises(Genesis::LoweringError) { z80_log(program_of(song_with_part_on(bell), waves: { 10 => [:sawtooth, :C4, :full] })) }

    assert_includes error.message, "wave"
  end

  def test_a_song_with_a_wave_part_is_refused_beside_a_wave
    error = assert_raises(Genesis::LoweringError) { z80_log(program_of(song_with_part_on(:wave), waves: { 10 => [:sawtooth, :C4, :full] })) }

    assert_includes error.message, "wave"
  end

  # Over a run long enough for both to finish, the Z80's log is the interpreter's whole log.
  def test_the_z80_log_of_a_wave_over_a_whole_song_is_the_interpreters_whole_log
    program = program_of(plain_score, waves: { BEEP_AT => [:sawtooth, :C4, :full] }, stop_wave_at: BEEP_AT + 20, wakes: 100)

    assert_equal interpreter_log(program, frames: FRAMES + 10), z80_log(program, frames: FRAMES + 10)
  end
end
