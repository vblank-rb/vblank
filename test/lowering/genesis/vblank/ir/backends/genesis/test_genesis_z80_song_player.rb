# frozen_string_literal: true

require "test_helper"
require "stringio"

# The song player on the Z80 (Runtime::ClockPlayer), in the test build where the Z80 plays the songs
# and the 68000's player does nothing. What the Z80 puts in its own sound log is held to what the
# interpreter logs for the same game, entry for entry.
class TestGenesisZ80SongPlayer < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Runtime = Genesis::Runtime
  Driver = Runtime::ClockDriver
  Score = VBlank::Audio::Score
  Chip = Genesis::ChipWrites
  FMInstrument = VBlank::Audio::FMInstrument

  WAKES = 50

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # Two square parts, a noise hit, a tempo change at tick 4 and a loop from tick 2.
  private def squares_and_noise
    Score.new(tempo: [[0, 60], [4, 120]], ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(4, :E4, 1, volume: 7)]),
                      Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7), note(6, :A4, 1)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)])])
  end

  private def bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = FMInstrument.new(algorithm: 7, lfo_speed: 3, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 },
                                                                               { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  # Two FM parts (one naming another instrument for a note, and a note too quiet to hear) and a
  # square part, over a loop that comes round to the middle of a note's rest.
  private def fm_and_square
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12, loop_from: 4,
              parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 3), note(4, :E4, 2, instrument: organ), note(8, :G4, 3, volume: 8)]),
                      Score::Part.new(plays: organ, notes: [note(0, :C3, 6, volume: 8), note(6, :G3, 3, volume: 0), note(9, :A3, 3)]),
                      Score::Part.new(notes: [note(2, :G4, 3), note(7, :A4, 1)])])
  end

  private def plays_once
    Score.new(tempo: 60, ticks_per_beat: 24, length: 10, plays_once: true,
              parts: [Score::Part.new(notes: [note(1, :C4, 2), note(5, :D4, 3)])])
  end

  # The game: it asks for the first song on its third pass.
  private def program_of(*scores)
    game = VBlank.game("Z80 SONGS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  # The game: it asks for the first song on every pass, as a game that names its song each frame
  # does.
  private def program_asking_every_pass(*scores)
    game = VBlank.game("Z80 SONGS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores
      game_loop do
        tunes.play 0
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  # What the Z80 logged playing +program+ for +frames+ frames, and what the interpreter did.
  private def played(program, frames)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }
    interpreter = Reference.new.run(program, frames: frames)
    [run.z80_log.entries, interpreter.audio]
  end

  private def assert_logs_what_the_interpreter_logs(program, frames, least:, because: "")
    z80, interpreter = played(program, frames)

    assert_operator z80.size, :>=, least, "the Z80 logged the song's entries #{because}"
    # The run ends part way through a frame the interpreter had not reached, so only what both
    # logged is held.
    at = [z80.size, interpreter.size].min.times.find { |number| z80[number] != interpreter[number] }

    assert_nil at, -> { "the Z80's entry #{at} is #{z80[at].inspect}, the interpreter's is #{interpreter[at].inspect}" }
  end

  # --- FM parts ---

  def test_the_z80_logs_fm_parts_as_the_interpreter_does
    assert_logs_what_the_interpreter_logs(program_of(fm_and_square), 120, least: 40)
  end

  def test_the_z80_logs_the_instrument_again_as_the_song_comes_round
    z80, = played(program_of(fm_and_square), 120)
    loaded = z80.select { |entry| entry.first == :instrument }

    assert_operator loaded.size, :>, 6, "each voice loads its instrument at the start and again each time round"
  end

  def test_the_checked_run_holds_fm_parts_to_the_interpreter
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(fm_and_square), frames: 120) }

    assert_operator run.audio.size, :>=, 40
  end

  # The game plays the song on its third pass, and stops the music on pass +stop_at+ when it is
  # given one.
  private def program_stopping_at(score, stop_at)
    game = VBlank.game("Z80 STOPS", consoles: %i[genesis]) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, [score]
      count = 0
      game_loop do
        tunes.play 0 if count == 2
        stop_music if count == stop_at
        count += 1
        wait_vblank
      end
    end
    game.program(console: :genesis)
  end

  # How many times each FM voice's key was written off in a run of the song.
  private def key_offs_by_voice(program, frames)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }
    run.sound_clock.sound_writes.each_with_object(Hash.new(0)) do |(chip, register, value, _clock), counts|
      counts[value & 7] += 1 if chip == :fm && (register & 0xFF) == Chip::KEY && (value & 0xF0).zero?
    end
  end

  # Stopping the music keys off each FM voice the song played, the lowest first: a voice left on
  # would go on sounding with nothing to end it.
  def test_stopping_the_music_keys_off_every_fm_voice_the_song_played
    held = Score.new(tempo: 60, ticks_per_beat: 24, length: 48, plays_once: true,
                     parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 40)]), Score::Part.new(plays: organ, notes: [note(0, :C3, 40)])])
    played_on = key_offs_by_voice(program_stopping_at(held, nil), 40)
    stopped = key_offs_by_voice(program_stopping_at(held, 30), 40)

    # Each voice is keyed off as its note starts, before its instrument loads; the stop adds one.
    [0, 1].each { |voice| assert_equal played_on[voice] + 1, stopped[voice], "FM voice #{voice} is keyed off by the stop" }
  end

  # --- The checked run: the cartridge against the interpreter ---

  # Played by the checked run, the game's sound log, pass for pass, is the interpreter's (the Z80's
  # entries held at the blank their wake or their request is of), the chips hold what the log says
  # at every wait, each wake is entered after its moment and before the next overflow, and every
  # write that starts a note or sets a PSG voice's loudness is made inside a wake.
  def test_the_checked_run_holds_the_z80s_songs_to_the_interpreter
    [squares_and_noise, plays_once].each do |score|
      run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::CheckedRun.new.run(program_of(score), frames: 120) }

      assert_operator run.audio.size, :>=, 8
    end
  end

  def test_the_checked_run_holds_a_song_asked_for_every_pass_to_the_interpreter
    run = Driver.with_clock_driver_built(plays_songs: true) do
      Genesis::CheckedRun.new.run(program_asking_every_pass(squares_and_noise), frames: 120)
    end

    assert_operator run.audio.size, :>=, 100
  end

  # The check can fail: the Z80's clock started a whole tick early or late (the delay it counts to
  # the timer's start moved by a tick) has every wake a tick out, which the checked run names in
  # either direction, though the log of entries is still the interpreter's.
  def test_the_checked_run_names_wakes_a_tick_early_or_late
    tick = Genesis::TimerBSchedule::TICK_CYCLES
    [tick, -tick].each do |off|
      error = assert_raises(VBlank::IR::Backends::RunComparison::Disagreement) do
        Driver.with_clock_driver_built(plays_songs: true, start_delay_cycles: Driver::START_DELAY_CYCLES + off) do
          Genesis::CheckedRun.new.run(program_of(squares_and_noise), frames: 120)
        end
      end

      assert_match(/wake \d+|overflow|timer ran out/, error.message, "a start #{off} cycles out")
    end
  end

  # --- A table that crosses a bank of the window ---

  # The body of the game with +filler+ bytes of table ahead of the songs, which puts the songs'
  # table that far on in the cartridge.
  private def filler_body(filler, scores)
    proc do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores
      padding = table :padding, Array.new(filler) { |at| at & 0x7F }, width: :byte
      count = 0
      seen = 0
      game_loop do
        tunes.play 0 if count == 2
        seen = padding[count & 7]
        count += 1
        wait_vblank
      end
    end
  end

  private def program_after(filler, scores)
    VBlank.game("Z80 FILLER", consoles: %i[genesis], &filler_body(filler, scores)).program(console: :genesis)
  end

  # Where the songs' table is in the cartridge of that same game.
  private def table_address_after(filler, scores)
    rom = Driver.with_clock_driver_built(plays_songs: true) do
      VBlank.build("Z80 FILLER", console: :genesis, out: StringIO.new, err: StringIO.new, &filler_body(filler, scores))
    end
    rom.built.code.fetch("z80_music_data")
  end

  # The table starts a few bytes before the end of the window's first 32 KB, so the Z80 reads its
  # head in one bank and its streams in the next: the place carries into the bank register and a
  # read runs on from the end of the window into the next bank.
  def test_the_z80_plays_from_a_table_that_crosses_into_the_next_bank_of_the_window
    scores = [squares_and_noise]
    first = table_address_after(1000, scores)
    filler = 1000 + 0x8000 - 40 - first
    address = table_address_after(filler, scores)

    assert_equal 0x8000 - 40, address
    assert_operator address + Genesis::Z80SongTable.new(program_of(*scores)).data.size, :>, 0x8000
    assert_logs_what_the_interpreter_logs(program_after(filler, scores), 90, least: 20)
  end

  # A song's load copies its head, each part's record and each tempo stretch as blocks, with one
  # look at the window's last page: a block that reaches the window's last byte, or runs past it, is
  # copied a byte at a time instead, as the read passes into the next bank. The song's record is at
  # SONG_AT in this game's table, after the lists. The table starts +before_edge+ bytes before the
  # end of the window, so that the edge falls inside each kind of block and exactly at the end of
  # each kind of block: the head's times, its counts, a part's record and a tempo stretch's
  # (squares_and_noise has three parts and two tempo stretches). The table starts at an even
  # address, so the counts' own end, which is odd, is not one of the edges.
  SONG_AT = 22

  def test_the_z80_loads_a_song_whose_blocks_run_to_or_past_the_end_of_the_window
    scores = [squares_and_noise]
    table = Genesis::Z80SongTable.new(program_of(*scores))
    parts_at = SONG_AT + Genesis::Z80SongTable::SONG_HEAD_BYTES
    stretches_at = parts_at + (3 * Genesis::Z80SongTable::PART_BYTES)

    assert_equal [3, 2], [table.data.fetch(SONG_AT + Genesis::Z80SongTable::SONG_PARTS_AT), table.data.fetch(SONG_AT + Genesis::Z80SongTable::SONG_STRETCHES_AT)]

    first = table_address_after(1000, scores)
    { head_times_inside: SONG_AT + 2, head_times_end: SONG_AT + 4, head_counts_inside: SONG_AT + 8,
      part_record_inside: parts_at + 6, part_record_end: parts_at + Genesis::Z80SongTable::PART_BYTES,
      part_record_last_end: stretches_at,
      stretch_record_inside: stretches_at + 2, stretch_record_end: stretches_at + Genesis::Z80SongTable::STRETCH_BYTES }.each do |block, before_edge|
      filler = 1000 + 0x8000 - before_edge - first

      assert_equal 0x8000 - before_edge, table_address_after(filler, scores), block.to_s
      assert_logs_what_the_interpreter_logs(program_after(filler, scores), 90, least: 20, because: block.to_s)
    end
  end

  # --- The room the Z80's memory is filled to ---

  # What a songs-only build tells the 68000 to do as it starts the Z80: [the bytes of the program it
  # copies, the bytes it fills after them], read from the counts in the cartridge's own code (the
  # word before each loop's label, a MOVE.W #count - 1,D0).
  private def bytes_copied_and_filled(pad_bytes)
    score = squares_and_noise
    body = proc do
      enable_sound
      sound_driver interrupts_per_second: 50
      tunes = songs :music, [score]
      count = var(:count, 0)
      game_loop do
        tunes.play 0 if count == 2
        count = count + 1
        wait_vblank
      end
    end
    rom = Driver.with_clock_driver_built(plays_songs: true, program_pad_bytes: pad_bytes) { VBlank.build("SONGS ONLY ROOM", console: :genesis, out: nil, err: nil, &body) }
    %w[rt_clock_driver_copy rt_clock_driver_copy_filled].map do |label|
      at = rom.built.code[label]
      at ? rom.bytes.byteslice(at - 2, 2).unpack1("n") + 1 : 0
    end
  end

  # Without recordings or levels the room is the voices' state, and the fill ends there, as the
  # program is refused past it.
  def test_the_copy_is_filled_to_the_voice_state_the_program_is_refused_past_in_a_songs_only_build
    assert_equal Runtime::ClockPlayer::VOICE_STATE, bytes_copied_and_filled(0).sum
    error = assert_raises(Genesis::LoweringError) { bytes_copied_and_filled(Runtime::ClockPlayer::VOICE_STATE) }
    size, over = error.message.scan(/\d+/).first(2).map(&:to_i)

    assert_equal Runtime::ClockPlayer::VOICE_STATE, size - over
  end

  # --- The writes to the PSG ---

  # The bytes the PSG takes for the chip writes (ChipWrites) of +entries+, in order: a voice's
  # length of wave as two bytes, its loudness as one (the attenuation of its volume), the noise
  # setting, and a voice stopped as its loudness at the quietest (the PSG's documentation, on
  # plutiedev.com and in Sega's hardware manual).
  private def psg_bytes(entries, voicing)
    Chip.writes(entries, voicing).flat_map do |write|
      case write.first
      when :tone then [0x80 | (write[1] << 5) | (write[2] & 0x0F), (write[2] >> 4) & 0x3F]
      when :noise_setting then [0xE0 | write[1]]
      when :loud then [0x90 | (write[1] << 5) | Chip::ATTENUATION.fetch(write[2])]
      when :silence then (0..3).select { |voice| write[1][voice] == 1 }.map { |voice| 0x9F | (voice << 5) }
      else []
      end
    end
  end

  # The bytes the Z80 wrote to the PSG as the game played, in order, and the game's voicing.
  private def psg_bytes_written(scores, frames)
    rom = Driver.with_clock_driver_built(plays_songs: true) do
      VBlank.build("PSGSONG", console: :genesis, out: StringIO.new, err: StringIO.new) do
        enable_sound
        sound_driver interrupts_per_second: WAKES
        tunes = songs :music, scores
        count = var(:count, 0)
        game_loop do
          tunes.play 0 if count == 2
          count = count + 1
          wait_vblank
        end
      end
    end
    written = VBlank::Playthroughs::Probe.open(rom) do |probe|
      probe.watch_sound
      (1..frames).flat_map { probe.step.sound_writes.select { |write| write.chip == :psg }.map(&:value) }
    end
    [written, rom.built.sound_voicing]
  end

  def test_the_z80_writes_the_psg_as_the_interpreters_log_says
    scores = [squares_and_noise]
    written, voicing = psg_bytes_written(scores, 80)
    written = written.drop(4) if written.first(4) == [0x9F, 0xBF, 0xDF, 0xFF] # the chip silenced as the game starts
    expected = psg_bytes(Reference.new.run(program_of(*scores), frames: 120).audio, voicing)

    assert_operator written.size, :>=, 30, "the Z80 wrote the voices"
    assert_equal expected.first(written.size), written
  end

  def test_the_z80_logs_a_song_of_squares_and_noise_as_the_interpreter_does
    assert_logs_what_the_interpreter_logs(program_of(squares_and_noise), 90, least: 20)
  end

  # A request that runs over the end of the Z80's ring, which wraps within its page, started the
  # song over when the command was read on past the page.
  def test_a_song_asked_for_every_pass_is_never_started_over
    program = program_asking_every_pass(squares_and_noise)
    z80, = played(program, 120)

    assert_equal 0, z80.count { |entry| entry.first == :stop_music }
    assert_logs_what_the_interpreter_logs(program, 120, least: 150)
  end

  def test_the_z80_logs_a_song_that_plays_once_and_its_end
    assert_logs_what_the_interpreter_logs(program_of(plays_once), 90, least: 8)
  end

  # --- What a tick costs ---

  # The T-states of each wake of a run, from the Z80's entry to the wake to its return, with how
  # many entries the sound log got in it.
  private def ticks_of(program, frames)
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program, frames: frames) }
    arrivals = run.z80_log.arrivals
    arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).index { |arrival| arrival.kind == :wake_returns } or next
      logged = arrivals[at + 1, ended].count { |arrival| arrival.kind == :log_entry }
      [(arrivals[at + 1 + ended].cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE, logged]
    end
  end

  # Each tick of a song of three parts is held to what the retail driver's tick costs, measured on
  # this console (Runtime::ClockDriver::COMPILE_TICK_P95_TSTATES). The heaviest tick of this song,
  # the start of the song and its first notes, measured 10047 T-states, and its median 5029.
  def test_every_tick_of_the_song_costs_no_more_than_the_retail_drivers_95th_percentile_and_the_median_no_more_than_its_median
    ticks = ticks_of(program_of(squares_and_noise), 120).map(&:first)

    assert_operator ticks.size, :>=, 80
    assert_operator ticks.max, :<=, Driver::COMPILE_TICK_P95_TSTATES
    assert_operator ticks.sort[ticks.size / 2], :<=, Driver::COMPILE_TICK_MEDIAN_TSTATES
  end

  # A tick where no part has an event due is the driver's own tick and a turn through the three
  # parts: a part waiting costs ClockPlayer::PART_WAITING_TSTATES, so such a tick is far under one
  # with notes.
  def test_a_tick_with_nothing_due_costs_less_than_a_tick_with_a_note
    ticks = ticks_of(program_of(squares_and_noise), 120)
    idle = ticks.select { |_, logged| logged.zero? }.map(&:first).sort
    played = ticks.select { |_, logged| logged.positive? }.map(&:first).sort

    assert_operator idle[idle.size / 2], :<, played.first
    assert_operator Runtime::ClockPlayer::PART_WAITING_TSTATES, :<, 300
  end
  # The longest tick of the FM song that loads instruments, measured on this build: a wake that
  # loads two (each is 28 writes to the chip, which the Z80 makes at about 200 T-states apiece, as
  # the retail driver's measured ticks leave no room for much less) and starts their notes.
  # The chip's busy flag is waited on for each of those writes, so the figure moves a few dozen
  # T-states with where the program's length puts the Z80 against the chip's busy time (31,543
  # before
  # the slide tags, 31,597 with them). Reading each note's stream after every part has written
  # (ClockPlayer#emit_part_finish) adds a second turn through the parts and a copy of each note's
  # place, which moved it to 33,019: the price of the chip writes of the later parts coming
  # sooner. The
  # held-tune test at the top of :song_frame and :voices_step moved it to 33,160.
  # Shorter ticks since had not been recorded, as the test only asked for no longer: re-recorded at
  # 29,844, and held exactly.
  OUR_LONGEST_LOADING_TICK_TSTATES = 29_844

  # The T-states of each wake of the FM song, with whether it loaded an instrument (eight or more
  # of the chip's operator registers written inside it, as Z80WakeOrder::INSTRUMENT_LOAD_WRITES).
  private def fm_ticks
    run = Driver.with_clock_driver_built(plays_songs: true) { Genesis::HeadlessRun.new.run(program_of(fm_and_square), frames: 120) }
    arrivals = run.z80_log.arrivals
    writes = run.sound_clock.sound_writes
    arrivals.each_index.filter_map do |at|
      next unless arrivals[at].kind == :wake

      ended = arrivals.drop(at + 1).find { |arrival| arrival.kind == :wake_returns } or next
      loads = writes.count { |chip, register, _, clock| chip == :fm && Genesis::Z80WakeOrder::FM_OPERATOR_REGISTERS.cover?(register & 0xFF) && clock.between?(arrivals[at].cycle, ended.cycle) }
      [(ended.cycle - arrivals[at].cycle) / Driver::CYCLES_A_TSTATE, loads >= Genesis::Z80WakeOrder::INSTRUMENT_LOAD_WRITES]
    end
  end

  # A tick that loads no instrument is held to the retail driver's 95th percentile as the PSG song's
  # are; a tick that loads one is as long as its writes make it, held to exactly today's.
  def test_the_fm_songs_ticks_with_no_instrument_load_cost_no_more_than_the_retail_drivers_95th_percentile
    ticks = fm_ticks

    assert_operator ticks.count(&:last), :>=, 6, "the song loads its instruments as it starts and each time round"
    assert_operator ticks.reject(&:last).map(&:first).max, :<=, Driver::COMPILE_TICK_P95_TSTATES
    assert_equal OUR_LONGEST_LOADING_TICK_TSTATES, ticks.select(&:last).map(&:first).max
  end
end
