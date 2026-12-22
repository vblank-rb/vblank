# frozen_string_literal: true

require "test_helper"
require "sound_moments_game"
require "tmpdir"
require "stringio"

# The songs as the Z80 reads them (Genesis::Z80SongTable): a stream of bytes for each part, made for
# a game built with the Z80 clock driver and its cartridge reader. A reader of the format is written
# here, in Ruby, from the format's own description, and what it gives back for each part must be the
# events the interpreter plays (IR::Tunes.loop_passes), in the chip's values. The Z80 reads the
# table from the cartridge in a real run, and the table is held to the 68000's for size.
class TestGenesisZ80SongTable < Minitest::Test
  Genesis = VBlank::IR::Backends::Genesis
  Table = Genesis::Z80SongTable
  Driver = Genesis::Runtime::ClockDriver
  Chip = Genesis::ChipWrites
  Score = VBlank::Audio::Score
  FMInstrument = VBlank::Audio::FMInstrument

  Event = Data.define(:offset, :pitch, :volume, :patch, :entries)
  ReadPart = Data.define(:channel, :volume, :patch, :metallic, :first, :again)
  ReadSong = Data.define(:length, :loop_to, :plays_once, :parts, :stretches)

  WAKES = 50
  NOISE_CHANNEL = 4

  private def bell = FMInstrument.new(algorithm: 4, feedback: 3, operators: [{ multiple: 1, attack: 31, decay: 8, sustain_level: 6, release: 7 },
                                                                            { multiple: 14, total_level: 30, attack: 31, decay: 12 },
                                                                            { multiple: 1, attack: 31, decay: 6, release: 7 },
                                                                            { multiple: 2, total_level: 25, attack: 31, decay: 10, detune: 3 }])

  private def organ = FMInstrument.new(algorithm: 7, operators: [{ multiple: 1 }, { multiple: 2, total_level: 10 }, { multiple: 4, total_level: 20 }, { multiple: 8, total_level: 30 }])

  private def note(at, key, length = 1, **options) = Score::Note.new(at: at, key: key, length: length, **options)

  # Two squares and a noise part, a tempo that changes at tick 4, and a loop from tick 2.
  private def squares_and_noise
    Score.new(tempo: [[0, 60], [4, 120]], ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 2), note(4, :E4, 1, volume: 7)]),
                      Score::Part.new(notes: [note(1, :G4, 3), note(5, :G4, 1, volume: 7), note(6, :A4, 1)]),
                      Score::Part.new(plays: :noise, decay: :none, notes: [note(1, :A5), note(3, :A5, 1, volume: 9)])])
  end

  # A song that plays once, with a wait too long for one byte, and a rest before its first note.
  private def long_waits
    Score.new(tempo: 60, ticks_per_beat: 24, length: 700, plays_once: true,
              parts: [Score::Part.new(notes: [note(3, :C4, 2), note(300, :D4, 100), note(650, :E4, 20)])])
  end

  # Two FM parts, one of them naming another instrument for a note.
  private def fm_song
    Score.new(tempo: 60, ticks_per_beat: 24, length: 12,
              parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 3), note(4, :E4, 2, instrument: organ), note(8, :G4, 3)]),
                      Score::Part.new(plays: organ, notes: [note(0, :C3, 6, volume: 8), note(6, :G3, 6)])])
  end

  # A note held across the tick the song comes round to, so the later passes are not the first's
  # tail.
  private def held_across_the_loop
    Score.new(tempo: 60, ticks_per_beat: 24, length: 8, loop_from: 2,
              parts: [Score::Part.new(notes: [note(0, :C4, 5), note(6, :E4, 1)])])
  end

  private def program_of(*scores)
    builder = VBlank::Builder.new(options: VBlank::Cartridge::Options.new(console: :genesis))
    builder.instance_eval do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores
      game_loop do
        tunes.play 0
        wait_vblank
      end
    end
    builder.finalize_program
    builder.program
  end

  # --- A reader of the format, from its description ---

  private def u16(bytes, at) = bytes[at] | (bytes[at + 1] << 8)

  # The numbers of the sound log entries an event makes: two, and a third for the noise voice's hit.
  private def read_entries(bytes, at, channel) = Array.new(channel == NOISE_CHANNEL ? 3 : 2) { |number| u16(bytes, at + (2 * number)) }

  private def read_wait(bytes, at)
    bytes[at] < 0x80 ? [bytes[at], at + 1] : [((bytes[at] & 0x7F) << 8) | bytes[at + 1], at + 2]
  end

  private def read_table(bytes)
    songs_at = u16(bytes, Table::SONGS_PLACE_AT)
    Array.new(bytes[Table::SONG_COUNT_AT]) { |number| (place = u16(bytes, songs_at + (2 * number))).zero? ? nil : read_song(bytes, place) }
  end

  private def read_song(bytes, at)
    length = u16(bytes, at + Table::SONG_LENGTH_AT)
    loop_to = u16(bytes, at + Table::SONG_LOOP_TO_AT)
    part_count = bytes[at + Table::SONG_PARTS_AT]
    stretch_count = bytes[at + Table::SONG_STRETCHES_AT]
    parts = Array.new(part_count) { |number| read_part(bytes, at + Table::SONG_HEAD_BYTES + (Table::PART_BYTES * number), length, loop_to) }
    stretches_at = at + Table::SONG_HEAD_BYTES + (Table::PART_BYTES * part_count)
    stretches = Array.new(stretch_count) { |number| [u16(bytes, stretches_at + (Table::STRETCH_BYTES * number)), u16(bytes, stretches_at + (Table::STRETCH_BYTES * number) + 2)] }
    ReadSong.new(length: length, loop_to: loop_to, plays_once: bytes[at + Table::SONG_FLAGS_AT] == Table::SONG_PLAYS_ONCE, parts: parts, stretches: stretches)
  end

  # The channel the interpreter numbers a part by, from the info byte the player keeps (the voice,
  # and whether it is FM or noise).
  private def channel_of_info(info)
    player = Genesis::Runtime::ClockPlayer
    if info.anybits?(1 << player::FM_BIT)
      VBlank::IR::Tunes::FM_CHANNEL + (info & 7)
    elsif info.anybits?(1 << player::NOISE_BIT)
      NOISE_CHANNEL
    else
      (info & 3) + 1
    end
  end

  private def read_part(bytes, at, length, loop_to)
    info = bytes[at + Table::PART_INFO_AT]
    channel = channel_of_info(info)
    volume = bytes[at + Table::PART_VOLUME_AT]
    patch = bytes[at + Table::PART_PATCH_AT]
    metallic = info.anybits?(1 << Genesis::Runtime::ClockPlayer::RATTLE_BIT)
    # The first wait is kept one more than the stream says (the player counts it down before it
    # looks), and the stream's place is past it.
    first_wait = u16(bytes, at) - 1
    events_at = u16(bytes, at + Table::PART_STREAM_AT)
    # A noise part's patch byte is the step its hits fade by, not an instrument.
    held = { volume: volume, patch: (patch == 0xFF || channel < VBlank::IR::Tunes::FM_CHANNEL ? nil : patch) }
    first, ending, last_wait = read_events(bytes, events_at, first_wait, held, channel)
    again = read_again(bytes, first, ending, last_wait, held, length, loop_to, channel)
    ReadPart.new(channel: channel, volume: volume, patch: patch, metallic: metallic, first: first.map { |event, _| event }, again: again)
  end

  # Events from +at+ up to the LOOP or END that ends the stream: each with where its bytes began
  # (its commands first), and what ended the stream, and the wait after the last event.
  private def read_events(bytes, at, offset, held, channel)
    events = []
    began = at
    loop do
      case bytes[at]
      when Table::SET_VOLUME
        held[:volume] = bytes[at + 1]
        at += 2
      when Table::SET_PATCH
        held[:patch] = bytes[at + 1]
        held[:patch_entry] = u16(bytes, at + 2)
        at += 4
      when Table::NOTE
        entries = read_entries(bytes, at + 3, channel)
        wait, after = read_wait(bytes, at + 3 + (2 * entries.size))
        events << [Event.new(offset: offset, pitch: [bytes[at + 1], bytes[at + 2]], volume: held[:volume], patch: held[:patch], entries: entries), began, wait]
        offset += wait
        at = began = after
      when Table::REST
        entries = read_entries(bytes, at + 1, channel)
        wait, after = read_wait(bytes, at + 1 + (2 * entries.size))
        events << [Event.new(offset: offset, pitch: 0, volume: nil, patch: nil, entries: entries), began, wait]
        offset += wait
        at = began = after
      when Table::LOOP then return [events, [:loop, u16(bytes, at + 1)], events.last[2]]
      when Table::END_OF_STREAM then return [events, [:end], events.last&.last]
      else flunk "unknown tag #{bytes[at]} at #{at}"
      end
    end
  end

  # The part's passes after the first: the tail of the first where the stream goes back into it, the
  # stream it goes to where that is another, none where it ends. The wait after the first pass's
  # last event runs to the song's end and on to the first event after the tick the song comes round
  # to.
  private def read_again(bytes, first, ending, last_wait, held, length, loop_to, channel)
    return [] if ending.first == :end

    start = loop_to + (last_wait - (length - first.last.first.offset))
    target = ending.last
    index = first.index { |_, began, _| began == target }
    if index
      base = first[index].first.offset
      return first.drop(index).map { |event, _, _| event.with(offset: start + event.offset - base) }
    end

    read_events(bytes, target, start, held, channel).first.map(&:first)
  end

  # --- What the interpreter plays, in the chip's values ---

  private def expected_events(song, channel, part, events, instruments, numbers)
    kind = VBlank::IR::Tunes.part_kind(part)
    events.map do |event|
      sounds = event[1].positive?
      Event.new(offset: event[0], pitch: sounds ? expected_pitch(kind, event[1]) : 0,
                volume: (event[3] || part.volume if sounds),
                patch: (instruments.index(event[2] || part.fm) if sounds && kind == :fm),
                entries: expected_entries(song, channel, part, kind, event).map { |entry| numbers.fetch(entry) })
    end
  end

  # What the interpreter logs for a note of a square or noise part
  # (Reference::Player#play_song_frame).
  private def expected_entries(song, channel, part, kind, event)
    frequency = event[1]
    voice = [:voice, channel, song.name, frequency, event[3] || part.volume]
    entries = [[:note, song.name, frequency], voice]
    return entries unless kind == :noise

    entries << (frequency.zero? ? [:noise, nil] : [:noise, { pitch: frequency, decay: part.decay, volume: part.volume, metallic: part.metallic }])
  end

  # The channel the interpreter numbers each of a song's parts by: the squares 1 and 2, the noise 4.
  private def channels_of(song)
    squares = 0
    fms = 0
    song.voices.map do |part|
      case VBlank::IR::Tunes.part_kind(part)
      when :noise then NOISE_CHANNEL
      when :fm then VBlank::IR::Tunes::FM_CHANNEL + (fms += 1) - 1
      else squares += 1
      end
    end
  end

  private def expected_pitch(kind, frequency)
    case kind
    when :square then [Chip.tone_length(frequency) & 0xFF, Chip.tone_length(frequency) >> 8]
    when :noise then [Chip.noise_length(frequency) & 0xFF, Chip.noise_length(frequency) >> 8]
    else
      block, number = Chip.fm_pitch(frequency)
      [(block << 3) | (number >> 8), number & 0xFF]
    end
  end

  private def assert_reads_as_the_interpreter_plays(*scores)
    program = program_of(*scores)
    table = Table.new(program)
    numbers = Hash.new { |held, entry| held[entry] = held.size + 1 }
    songs = read_table(table.data { |entry| numbers[entry] })
    declared = VBlank::IR::Tunes.declared_songs(program)
    assert_equal declared.size, songs.size
    declared.zip(songs).each do |song, read|
      assert_equal [song.total_frames, VBlank::IR::Tunes.loop_frame(song), VBlank::IR::Tunes.plays_once?(song)], [read.length, read.loop_to, read.plays_once]
      assert_equal VBlank::IR::Tunes.song_wake_steps(song, WAKES), read.stretches
      passes = VBlank::IR::Tunes.loop_passes(song)
      song.voices.zip(passes, read.parts, channels_of(song)).each do |part, pass, got, channel|
        [pass.first, pass.again].zip([got.first, got.again]).each do |expected, read_back|
          assert_equal expected_events(song, channel, part, expected, table.patch_instruments, numbers), read_back, "the notes of #{song.name} read back"
        end
      end
    end
    [program, table]
  end

  # The song's head is copied to the player's memory in blocks, so each number sits in the table at
  # the same distance from its block's first byte as in the player's memory; and a part's record
  # is the channel record's own bytes.
  def test_the_songs_layout_is_the_players_memory_layout
    player = Genesis::Runtime::ClockPlayer

    assert_equal player::LOOP_TO - player::LENGTH, Table::SONG_LOOP_TO_AT - Table::SONG_LENGTH_AT
    assert_equal player::STRETCH_COUNT - player::PART_COUNT, Table::SONG_STRETCHES_AT - Table::SONG_PARTS_AT
    assert_equal player::PLAYS_ONCE - player::PART_COUNT, Table::SONG_FLAGS_AT - Table::SONG_PARTS_AT
    assert_equal player::STOP_ENTRY - player::PART_COUNT, Table::SONG_STOP_ENTRY_AT - Table::SONG_PARTS_AT
    assert_equal player::VOICES - player::PART_COUNT, Table::SONG_VOICES_AT - Table::SONG_PARTS_AT
    assert_equal Table::SONG_VOICES_AT + 1, Table::SONG_HEAD_BYTES - 1
    assert_equal player::PART_PLACE - player::PART_WAIT, Table::PART_STREAM_AT
    assert_equal player::PART_INFO - player::PART_WAIT, Table::PART_INFO_AT
    assert_equal player::PART_VOLUME - player::PART_WAIT, Table::PART_VOLUME_AT
    assert_equal player::PART_PATCH - player::PART_WAIT, Table::PART_PATCH_AT
    assert_equal Table::PART_BYTES, player::CHANNEL_FLAGS - player::PART_WAIT + 1
  end

  def test_squares_and_noise_with_a_tempo_change_and_a_loop_read_back_as_the_interpreter_plays_them
    program, = assert_reads_as_the_interpreter_plays(squares_and_noise)
    pass = VBlank::IR::Tunes.loop_passes(VBlank::IR::Tunes.declared_songs(program).first).first

    assert_equal pass.again, pass.first.last(pass.again.size), "the later passes are the first's tail, which the stream goes back into"
  end

  def test_waits_of_two_bytes_and_a_song_that_plays_once_read_back
    assert_reads_as_the_interpreter_plays(long_waits)
  end

  def test_fm_parts_with_a_note_that_names_another_instrument_read_back
    _, table = assert_reads_as_the_interpreter_plays(fm_song)

    assert_equal [bell, organ], table.patch_instruments
  end

  def test_a_note_held_across_the_loop_gives_the_later_passes_a_stream_of_their_own
    program, = assert_reads_as_the_interpreter_plays(held_across_the_loop)
    pass = VBlank::IR::Tunes.loop_passes(VBlank::IR::Tunes.declared_songs(program).first).first

    refute_equal pass.again, pass.first.last(pass.again.size)
    assert_operator pass.again.size, :>, 1
  end

  def test_several_songs_are_each_read_back_in_the_order_declared
    assert_reads_as_the_interpreter_plays(squares_and_noise, long_waits, fm_song, held_across_the_loop)
  end

  def test_a_patch_holds_the_instruments_registers
    table = Table.new(program_of(fm_song))
    patch = table.data[u16(table.data, Table::PATCHES_PLACE_AT), Table::PATCH_BYTES]

    assert_equal [bell.algorithm, bell.feedback, bell.carriers.sum { |number| 1 << (number - 1) }, 0xFF], [patch[0] & 7, patch[0] >> 3, patch[1], patch[2]]
    bell.operators.each_with_index do |operator, at|
      registers = patch[3 + (7 * at), 7]

      assert_equal [operator.detune, operator.multiple, operator.total_level, operator.rate_scaling, operator.attack],
                   [registers[0] >> 4, registers[0] & 0xF, registers[1], registers[2] >> 6, registers[2] & 0x1F]
      assert_equal [operator.decay, operator.sustain_rate, operator.sustain_level, operator.release, operator.ssg_eg],
                   [registers[3] & 0x1F, registers[4], registers[5] >> 4, registers[5] & 0xF, registers[6]]
    end
  end

  # The last byte of a patch is what register $B4 takes for a note on both speakers, with the
  # instrument's depths of the chip's slow wave.
  def test_a_patch_holds_what_the_speakers_register_takes
    waving = FMInstrument.new(algorithm: 7, lfo_speed: 3, amplitude_depth: 2, pitch_depth: 5,
                              operators: [{ multiple: 1, amplitude_modulation: true }, { multiple: 2 }, { multiple: 4 }, { multiple: 8 }])
    score = Score.new(tempo: 60, ticks_per_beat: 24, length: 4, parts: [Score::Part.new(plays: bell, notes: [note(0, :C4, 2)]), Score::Part.new(plays: waving, notes: [note(0, :C3, 2)])])
    table = Table.new(program_of(score))
    patches = table.data[u16(table.data, Table::PATCHES_PLACE_AT), 2 * Table::PATCH_BYTES]

    assert_equal [0xC0, 0xC0 | (2 << 4) | 5], [patches[Table::PATCH_SPEAKERS_AT], patches[Table::PATCH_BYTES + Table::PATCH_SPEAKERS_AT]]
  end

  def test_a_note_setting_more_than_the_table_carries_is_refused_in_plain_words
    panning = Score.new(tempo: 60, ticks_per_beat: 24, length: 8, parts: [Score::Part.new(notes: [note(0, :C4, 4, pan: :left)])])
    error = assert_raises(Genesis::Lowering::NotMadeYet) { Table.new(program_of(panning)).data }

    assert_match(/song player/, error.message)
  end

  # --- In the cartridge, and read by the Z80 ---

  private def built(reader:)
    scores = [squares_and_noise, fm_song]
    program = program_of(*scores)
    rom = Driver.with_clock_driver_built(rom_reader: reader) do
      VBlank.build("Z80SONGS", console: :genesis, out: StringIO.new, err: StringIO.new) do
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
    [rom, Table.new(program)]
  end

  def test_the_z80_reads_the_tables_head_and_songs_from_the_cartridge
    rom, table = built(reader: true)
    numbers = rom.built.sound_entries
    bytes = table.data { |entry| numbers.index(entry) }
    address = rom.built.code.fetch("z80_music_data")
    Dir.mktmpdir do |dir|
      path = File.join(dir, "game.bin")
      rom.write(path)
      file = File.binread(path)

      assert_equal bytes, file.byteslice(address, bytes.size).bytes, "the table is in the cartridge as built"
      core = VBlank::Console.for(:genesis).open_core(path, save_dir: dir)
      begin
        10.times { core.run_frame }
        wanted = 40
        # Where the 68000 told the Z80 the table is, as the game started, is where its address says.
        bank = core.z80_ram_read8(Driver::TABLE_BANK) | (core.z80_ram_read8(Driver::TABLE_BANK + 1) << 8)
        place = core.z80_ram_read8(Driver::TABLE_PLACE) | (core.z80_ram_read8(Driver::TABLE_PLACE + 1) << 8)

        assert_equal [address >> 15, 0x8000 | (address & 0x7FFF)], [bank, place]
        [[Driver::PROBE_BANK, bank & 0xFF], [Driver::PROBE_BANK + 1, bank >> 8], [Driver::PROBE_PLACE, place & 0xFF],
         [Driver::PROBE_PLACE + 1, place >> 8], [Driver::PROBE_COUNT, wanted]].each { |at, value| core.z80_ram_write8(at, value) }
        2.times { core.run_frame }
        read = Array.new(wanted) { |at| core.z80_ram_read8(Driver::PROBE_REPLY + at) }

        assert_equal bytes.first(wanted), read
        assert_equal [Table::FORMAT, 2, 1], read.values_at(Table::FORMAT_AT, Table::SONG_COUNT_AT, Table::LIST_COUNT_AT)
      ensure
        core.destroy
      end
    end
  end

  def test_a_game_without_the_clock_driver_or_its_reader_has_no_table_in_its_cartridge
    scores = [squares_and_noise]
    plain = VBlank.build("PLAINSONGS", console: :genesis, out: StringIO.new, err: StringIO.new) do
      enable_sound
      sound_driver interrupts_per_second: WAKES
      tunes = songs :music, scores
      game_loop do
        tunes.play 0
        wait_vblank
      end
    end

    refute_includes plain.built.code, "z80_music_data"
    refute_includes built(reader: false).first.built.code, "z80_music_data"
  end

  # --- Size and cost ---

  def test_the_table_for_small_songs_is_smaller_than_the_68000s
    rom, table = built(reader: true)
    choice = rom.built.song_table
    on_the_68000 = choice.kinds ? choice.kinds_bytes + choice.player_bytes : choice.whole_bytes

    assert_operator table.data.size, :<, on_the_68000, "the Z80's table is #{table.data.size} bytes and the 68000's #{on_the_68000} (whole notes #{choice.whole_bytes}, kinds #{choice.kinds_bytes})"
  end
end
