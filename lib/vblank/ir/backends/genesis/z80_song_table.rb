# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # A game's songs as the Z80 reads them: byte streams, one for each part of a song, in the
        # form the console's Z80-sequenced sound drivers keep a song in. Only a game built with the
        # Z80 clock driver (Runtime::ClockDriver) has this table, and its 68000 player (Music) is
        # unchanged beside it.
        #
        # ### Why a byte stream
        #
        # The Z80 has 8 KB of memory and reads the cartridge one byte at a time through a 32 KB
        # window (ClockDriver#emit_rom_reader). The 68000's table (SongTable) is made of 16-bit
        # words that name groups of chip writes, which suits a 68000 that reads a word in one
        # instruction. A Z80 driver reads a byte in a few instructions and follows a pointer by
        # loading two registers. So a song is kept as such drivers keep it (the SMPS pages of the
        # Sonic Retro wiki describe the form): a stream of commands for each channel, a note a tag
        # byte and its pitch, and the time until the next as a length counted in ticks. What a pitch
        # means to a chip is worked out here, at build time, so the Z80 writes the bytes it reads
        # and does no arithmetic on a pitch.
        #
        # ### The table
        #
        # Every number is little-endian, which is the Z80's order, and every place is a count of
        # bytes from the table's start, in 16 bits, so the table is at most 64 KB (the 68000's holds
        # the same). The Z80 adds a place to the table's own address, carrying into the bank
        # register.
        #
        #   0   FORMAT, the number of songs, the number of song lists, flags
        #   4   places (u16): the songs, the lists, the FM patches, the sound effects' entries, the
        #       levels, the sound effect lists
        #   the songs      a place for each song, in the order declared, 0 for a sound effect
        #   the lists      a place for each song list; each is a count and the songs' numbers
        #                  (from 1)
        #   the patches    PATCH_BYTES for each FM instrument
        #   a song         its length in ticks (u16), the tick it comes round to (u16), the song's
        #                  rank (its place among the game's ranks, #ranks, and in the top three
        #                  bits how many sound effects outrank it), the number of parts, the number
        #                  of tempo stretches, flags, the number of the sound log entry of its stop
        #                  (u16), the PSG voices and the FM voices its parts play (a bit each); then
        #                  PART_BYTES for each part; then 4 bytes
        #                  for each stretch (the tick it starts at, and what the song's tempo count
        #                  adds a wake in 65536ths of a tick, as the interpreter's
        #                  IR::Tunes.song_wake_steps)
        #   a part         the bytes of the player's channel record from its first wait on, as
        #                  they are when the part starts: the first wait (kept one more than
        #                  the stream says, worked out by the build), the bank of its stream (filled
        #                  in as the song loads) and the place of its stream (u16, which the load
        #                  turns into a window place, as it fills in the bank),
        #                  its info byte (the voice, and whether it is FM or noise), its volume, its
        #                  first FM patch (NO_PATCH for another voice), the patch loaded (none), the
        #                  number of the sound log entry that loading its first patch makes (u16),
        #                  and its channel's rank and flags
        #   a stream       the ticks before the first event, then events, ended by LOOP or END
        #   an event       its commands, the tag NOTE (and the voice's two chip bytes) or REST, the
        #                  numbers the sound log keeps the entries it makes as (two words, or three
        #                  on a noise part), and the ticks until the next event; a wait of 0 to 127
        #                  is a byte, and one of 128 to 32767 is two, high byte first with its top
        #                  bit set
        #   an effect      EFFECT_ENTRY_BYTES at the effects' place, in the order of the effects'
        #                  ranks (the highest first): see EFFECT_GROUP_AT and the rest. Its record
        #                  is EFFECT_PART_BYTES for each part, then the parts' streams, as a song's
        #                  are. A last entry of EFFECT_LAST_GROUP ends the entries.
        #
        # A note's two chip bytes are the PSG's 10-bit length of wave, low byte first, for a square
        # or the noise voice, and for an FM voice the values for registers $A4 and $A0 (octave and
        # top bits, then the low byte). SET_VOLUME and SET_PATCH (the patch's number, then the
        # number of the sound log entry its load makes, u16) come before the note they are for and
        # stay in force until changed. The wait after a song's last event runs to the end of the
        # song and on to the first event after the tick it comes round to, so a loop is a LOOP back
        # to an event with no time of its own: the part's later passes are the tail of its first
        # pass where they are the same events (IR::Tunes.loop_passes), and a stream of their own
        # where not. The event a LOOP names starts with SET_VOLUME and SET_PATCH, so it needs no
        # state from the end.
        #
        # A song whose parts loop each on its own (IR::Tunes.part_loops?) has SONG_PARTS_LOOP in its
        # flags: nothing of it comes round as a whole, so its length and loop point are unused and
        # its tick count stays put. Each part's stream is made as above from the part's own end and
        # loop point, and the player forgets the part's loaded instrument at each LOOP.
        #
        # A game that makes a `wave` has a row for each different wave after the levels' entries,
        # and in its head, after the rest, the word WAVES_PLACE_AT that says where the rows are. A
        # row is
        # WAVE_ROW_BYTES: the eight writes of the first FM voice that make the wave
        # (ChipWrites.wave_changes), a register and its value each. A request names a wave by its
        # row's number (Runtime::ClockPlayer :own_wave), as it names a song or an effect, and the
        # Z80 writes the row as the wake ends.
        #
        # It also has, at PSG_PLACE_AT in the head, a row of PSG_ROW_BYTES for each different `beep`
        # and `noise`: how many bytes the PSG takes (two for the voice's length of wave, and for a
        # noise the setting too), those bytes, the voice, its volume, and the step it fades by (a
        # byte, below nought for a fade). Such a game's head has both words
        # (GAME_SOUNDS_HEAD_BYTES), whether the rows are there or not.
        #
        # A square note that fades out or swells in is NOTE_FADES, the step it counts by (FADE_UP
        # set where it climbs) then the pitch; the note after it, or a rest, that does not is
        # preceded by CLEAR_FADE.
        #
        # A square note that steps through tone shapes (Audio::Duty) is preceded by SET_SHAPES,
        # and the note after it, or a rest, that does not by CLEAR_SHAPES. The PSG has one shape
        # and writes none: the player only logs each change of shape, as the interpreter does.
        #
        # A square note that slides its pitch (Audio::PitchSlide) is preceded by SET_SLIDE and the
        # place, in the table, of its record: one 16-bit word for each frame from the strike, the
        # voice's length of wave where that frame moves it, 0 where it moves nothing, SLIDE_SILENCE
        # where the voice switches itself off, and SLIDE_END after the last
        # (ChipWrites.slide_words). The Z80 writes a word's tone as it reads it, one a frame that
        # comes due on its wakes (Audio::ShapeClock). The note after it, or a rest, that does not
        # slide is preceded by CLEAR_SLIDE.
        #
        # A square note that wobbles its pitch (Audio::Vibrato) is preceded by SET_WOBBLE: the
        # frames it waits, the frames each swing holds, whether it carries and whether the swing's
        # low end is the note's own pitch, the length of wave at each end of the swing
        # (ChipWrites.wobble) and the numbers of the sound log's entries for the two steps. The Z80
        # steps it once a wake as the interpreter does and logs each move. The note after it that
        # does not wobble, or a rest, is preceded by CLEAR_WOBBLE.
        #
        # In a game that sets the music volume (`music_volume`) the table also holds, after the
        # slide records, a word for each volume of each channel naming the sound log's [:loudness,
        # channel, volume] entry (LEVELS_PLACE_AT), and a note that changes by itself (a fall, a
        # fade, a slide: IR::Tunes.changes_by_itself?) is preceded by SET_CHANGES, which keeps a new
        # music volume off its voice until the part's next note. A note that swells in is then
        # NOTE_FADES with the number of the first of the sixteen sound log entries it logs when it
        # strikes again (#swell_entries_first), one for each volume, and the player counts it a wake
        # at a time as the interpreter does (Reference::Player#step_swells).
        #
        # A recorded part's note is NOTE_RECORDED and the place of its row, its rest REST_RECORDED;
        # the rows and the recordings' bytes are at the end of the table (#append_recordings), and
        # the part is kept as a part of a seventh FM voice (RECORDED_PART), which no chip has.
        #
        # What a part's notes may say beyond that (a swell on the noise voice, a sound
        # effect's priority) is refused in plain words until a slice makes it. Tags from
        # FIRST_SPARE_TAG up are kept for them.
        #
        # ### What it costs the Z80 to step a part
        #
        # The player that reads this table (Runtime::ClockPlayer) says what a part costs it, counted
        # from Zilog's instruction lengths and measured in the emulator against the retail driver's
        # tick (ClockDriver::COMPILE_TICK_P95_TSTATES). The format is made so a part that is waiting
        # costs a fixed few instructions, whatever the song holds, and the bytes of an event are
        # read in order with no search.
        class Z80SongTable < SongTable
          LoweringError = Genesis::LoweringError

          # A song, an effect or the table as a whole too big for the numbers the table keeps in
          # 16 bits.
          class FieldTooBig < LoweringError; end

          FORMAT = 1
          NO_PATCH = 0xFF

          # Where each number of the table's head is.
          FORMAT_AT = 0
          SONG_COUNT_AT = 1
          LIST_COUNT_AT = 2
          FLAGS_AT = 3
          SONGS_PLACE_AT = 4
          LISTS_PLACE_AT = 6
          PATCHES_PLACE_AT = 8
          EFFECTS_PLACE_AT = 10
          LEVELS_PLACE_AT = 12 # The place of the levels' log entries (#append_level_entries), 0 for a game that sets no music volume
          EFFECT_LISTS_PLACE_AT = 14 # The place of the places of the sound effect lists (like the song lists', 0 for a game with no sound effects)
          Z80_HEAD_BYTES = 16
          WAVES_PLACE_AT = 16 # The place of the waves' rows (#append_wave_rows), in a game that makes sounds of its own
          PSG_PLACE_AT = 18 # The place of the beeps' and noises' rows (#append_psg_rows), likewise
          GAME_SOUNDS_HEAD_BYTES = 20

          # The sound effects, numbered from 1 in the order of their rank, the highest first (the
          # order a wake plays them in, IR::Tunes.effects_by_rank). An effect's entry at
          # EFFECTS_PLACE_AT is EFFECT_ENTRY_BYTES long: the fields the player reads when an effect
          # is asked for, started and finished, and the numbers of the sound log's entries it makes.
          # Its record (the head and the parts' streams) is laid out as a song's is, after the
          # songs'.
          EFFECT_ENTRY_BYTES = 64
          EFFECT_IMAGES_AT = 24 # the parts' EFFECT_PART_BYTES each, a copy of the start of the effect's record
          EFFECT_GROUP_AT = 0 # counted from 1, nought for none
          EFFECT_PRIORITY_AT = 1
          EFFECT_RANK_AT = 2 # the rank's place, with EFFECT_RANK_BIT: what the channels of the effect hold their voices at
          EFFECT_PARTS_AT = 3
          EFFECT_SLOT_AT = 4 # where the first of its channel records is, a place in the memory's low byte
          EFFECT_LENGTH_AT = 5 # in ticks, two bytes
          EFFECT_START_LOG_AT = 7 # two bytes: [:sound_effect, name]
          EFFECT_PARTS_PLACE_AT = 9 # two bytes: where the first of the part records is in the table
          EFFECT_NOTE_LOG_AT = 11 # [:note, name, 0], logged for each voice it lets go of
          EFFECT_VOICE_LOGS_AT = 13 # [:voice, channel, name, 0, 0] for each of the four voices
          EFFECT_NOISE_LOG_AT = 21 # [:noise, nil]
          EFFECT_PART_BYTES = 6 # in an effect's record: the part's first wait (two), the place its stream goes on from (two), its voice and its volume
          EFFECT_LAST_GROUP = 0xFF # the group byte of the entry after the last effect's
          EFFECT_RANK_BIT = 0x40 # in a rank byte: an effect's, not a song's
          MOST_RANK_PLACES = 0x20 # a rank byte keeps the place in five bits (and in a song's, the effects above it in three more)
          RANK_ABOVE_SHIFT = 5
          WAVE_WRITES = 8 # key off, the four operators' levels, the pitch's two bytes, key on
          WAVE_ROW_BYTES = WAVE_WRITES * 2
          PSG_ROW_BYTES = 8 # the count and bytes for the PSG (two or three), the voice, its volume, its step
          MOST_WAVES = 254 # A request names a row in a byte, and nought is no wave asked
          LEVEL_VOLUMES = IR::Tunes::LOUDEST + 1 # The volumes a voice can sound at, 0 to 15
          LEVEL_CHANNELS = 10 # The channels the song player has parts on: 1 to 4 on the PSG, 5 to 10 on the FM chip
          MOST_RECORDED_LOUDNESSES = 256 # The loudnesses of a recorded part's notes, a byte's place each (rest included)

          # Where each number of a song's record is, in bytes, and how long each part's and each
          # tempo stretch's is.
          #
          # A song's head and each part's record are laid out in the order the player's memory holds
          # what they become (Runtime::ClockPlayer :song_load), so the player copies each as one
          # block and works nothing out: the length and the tick it comes round to, then the rank
          # (the byte before the part count), then the counts, the flags, the stop's log entry and
          # the voices the parts play (the PSG's, then the FM chip's). A part's record is the
          # channel record's own bytes from its first wait on, with the numbers the player would
          # work out already worked out.
          SONG_LENGTH_AT = 0
          SONG_LOOP_TO_AT = 2
          SONG_PARTS_AT = 5
          SONG_STRETCHES_AT = 6
          SONG_FLAGS_AT = 7
          SONG_STOP_ENTRY_AT = 8
          SONG_VOICES_AT = 10 # The PSG voices, then (at the next byte) the FM voices
          SONG_HEAD_BYTES = 12
          SONG_PLAYS_ONCE = 1
          SONG_PARTS_LOOP = 2 # The parts come round each on its own, so the song as a whole does not
          PART_BYTES = 14
          STRETCH_BYTES = 4

          # What the tempo count adds in a wake, in 65536ths of a tick, is a 16-bit word, so a whole
          # tick (a tempo equal to the wake rate) does not fit it. It is kept as 0, which no other
          # step can be: the count has no fraction to add and every wake is a tick.
          WHOLE_TICK_STEP = 65_536

          # A place in the table is a 16-bit count of bytes from its start, so the table holds at
          # most this many, and a song's length in ticks is a 16-bit word too.
          MOST_TABLE_BYTES = 65_536
          MOST_SONG_TICKS = 65_535

          # Where each number of a part's record is: its first wait (worked out by the build), the
          # place of its stream (the player turns it into a window place), the bank (the player
          # fills it in), the part's info byte as the
          # player keeps it (Runtime::ClockPlayer::PART_INFO: the voice, and whether it is FM or
          # noise), its volume, its first patch, the instrument loaded (none), the number of the
          # log entry its first patch's load makes, and the rank and flags of its channel.
          PART_STREAM_AT = 2
          PART_INFO_AT = 6
          PART_VOLUME_AT = 7
          PART_PATCH_AT = 8
          PART_METALLIC = 1

          # A recorded part's channel byte, and what a recording's row is: its bytes' place in the
          # table and how many, a word each; the step it is read at, a word of 65536ths of a sample
          # and a byte of whole samples for each tick of the sample clock; and how far a wake that
          # covers a gap of ticks moves the reader (#advance_bytes), for the gap the wakes have the
          # least and the gap one tick more.
          RECORDED_PART = IR::Tunes::FM_CHANNEL + 7
          RECORD_ROW_BYTES = 15
          # In a game with a glide a row also holds, after those, how far the interpreter's mixer
          # reads
          # in a frame at the row's pitch, four bytes (Runtime::ClockRecordings::MIXER_FRAME_STEP).
          MIXER_FRAME_STEP_BYTES = 4
          # In a game whose songs have a recording that goes round, a row holds after the moves the
          # sample the reader goes back to at the recording's end (NO_HOLD for one that does not).
          LOOP_FROM_BYTES = 2
          # The Z80 reads a recording by a step of whole samples a tick under this, in 65536ths.
          MOST_RECORDING_STEP = 64 * 65_536
          # A wake moves the reader by fewer samples than this, which is one stretch of the
          # cartridge window (Runtime::ClockRecordings::STRETCH_SAMPLES).
          MOST_WAKE_MOVE = 0x8000
          # A recording that goes round is counted in a word, so it has fewer samples than this.
          MOST_LOOPING_SAMPLES = 0xFFFF
          # What a row says for a recording that does not go round, in the word where a looping
          # row holds the sample it goes back to.
          NO_HOLD = 0xFFFF
          # The Row of a recording played at a step, in 65536ths of a sample a tick.
          Row = Data.define(:name, :step, :frame_step)

          # An FM patch: the algorithm and feedback as register $B0 holds them, the operators that
          # are heard (a bit for each, the first operator's the lowest), the LFO speed (NO_LFO for
          # none), each operator's seven registers in the order $30, $40, $50, $60, $70, $80,
          # $90, the operators first to fourth, and last what register $B4 (the speakers and the
          # depths of the LFO) holds for a note on both speakers.
          PATCH_BYTES = 32
          PATCH_SPEAKERS_AT = 31
          NO_LFO = 0xFF

          # The tags of a stream's commands.
          REST = 0x00
          NOTE_RECORDED = 0x05 # a note of a recorded part: the place of its row, two bytes
          REST_RECORDED = 0x06
          GLIDE_RECORDED = 0x07 # a note of a recorded part that carries on the note sounding at a new pitch: the place of its row (the same recording at the new step), two bytes
          NOTE = 0x01
          NOTE_FALLS = 0x02 # a NOTE that falls: its steps, every and after in ticks, and the attenuation it starts at
          CLEAR_FALL = 0x14 # the voice's last note fell or named its attenuation: it is back to its part's volume
          NOTE_ATTENUATED = 0x03 # a NOTE struck at a named attenuation and not falling: that attenuation
          NOTE_FADES = 0x04 # a NOTE that fades out or swells in: the step (FADE_UP set where it climbs), then the pitch
          CLEAR_FADE = 0x15 # the voice's last note faded or swelled and this one does not, or is a rest
          SET_SHAPES = 0x16 # the next note steps through tone shapes: a byte of four shapes, the lowest sound log entry number they make (u16), and each shape's entry past it (4 bytes)
          CLEAR_SHAPES = 0x17 # the voice's last note stepped its shapes and this one does not, or is a rest
          SET_SLIDE = 0x18 # the next note slides: the place of its record of tone words in the table (u16)
          CLEAR_SLIDE = 0x19 # the voice's last note slid and this one does not, or is a rest
          SET_WOBBLE = 0x1A # the next note wobbles its pitch: its wait, speed, flags, the two tones of its swing (u16 each) and the log entries for the two steps (u16 each)
          CLEAR_WOBBLE = 0x1B # the voice's last note wobbled and this one does not, or is a rest
          SET_CHANGES = 0x1C # the next event's note changes by itself (IR::Tunes.changes_by_itself?), so a new music volume leaves it alone; only in a game that sets the music volume
          FADE_UP = 0x80
          SET_VOLUME = 0x10
          SET_PATCH = 0x11
          LOOP = 0x20
          END_OF_STREAM = 0x21
          FIRST_SPARE_TAG = 0x30

          LONGEST_WAIT = 0x7FFF
          LOOP_BYTES = 3

          # The most parts a song has: four on the square, wave and noise voices, six on the FM
          # chip.
          MOST_PARTS = 10

          # The head's length, for a game that makes sounds of its own (`beep`, `noise`, `wave`,
          # `stop_wave`: Lowering::Sound.own_sounds?) or not.
          def self.head_bytes(game_sounds) = game_sounds ? GAME_SOUNDS_HEAD_BYTES : Z80_HEAD_BYTES

          # The rows of the waves +program+ makes, one for each different wave in the order the
          # program first makes them: the writes of ChipWrites.wave_changes that the Z80 sends the
          # FM chip. The number of a wave is its place in this list.
          def self.wave_rows(program)
            program.walk.select { |node| node.kind == :wave }.map do |node|
              ChipWrites.wave_changes(shape: node.shape, frequency: node.frequency, volume: node.volume)
            end.uniq
          end

          # The rows of the beeps and noises +program+ makes, one for each different one in the
          # order
          # the program first makes them (#psg_row): the number of a beep or a noise is its place in
          # this list.
          def self.psg_rows(program)
            defined = program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
            program.walk.filter_map do |node|
              case node.kind
              when :beep
                psg_row([:beep, VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay, volume: node.volume, defined: defined)])
              when :noise
                psg_row([:noise, VBlank::Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay, volume: node.volume, metallic: node.metallic)])
              end
            end.uniq
          end

          # The row of a sound log entry that is a beep or a noise: what ChipWrites says it sends
          # the
          # PSG, as the bytes the PSG takes (Runtime::Sound.command_for), then the loudness it sets.
          def self.psg_row(entry)
            writes = ChipWrites.for_entry(entry)
            loud = writes.find { |write| write.first == :loud }
            bytes = writes.reject { |write| write.first == :loud }.flat_map do |write|
              command = Runtime::Sound.command_for(write)
              command.last == Runtime::Sound::ONE_BYTE ? [command[1]] : command[1, 2]
            end
            row = [bytes.size, *bytes, loud[1], loud[2], loud[3] & 0xFF]
            row + ([0] * (PSG_ROW_BYTES - row.size))
          end

          def initialize(program)
            super
            @wakes_a_second = IR::Tunes.effect_interrupt_rate(program)
            @sample_nodes = program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
            @program = program
          end

          # The table's bytes, as numbers.
          #
          # +number_of+ gives the number the sound log keeps an entry as, for the entries a note
          # makes (Lowering::Sound#sound_entry_number): the numbers are written in the table, so the
          # Z80 logs what the interpreter does. It is read once, on the first call.
          def data(&number_of) = @data ||= build_data(number_of)

          # The section the table is kept in, labelled "z80_music_data".
          def section(&number_of)
            asm = M68000.new("z80_music")
            asm.label("z80_music_data")
            asm.data_bytes(data(&number_of))
            asm.section
          end

          # The recording and the step each row of the table is for, by the row's place in the table
          # (what a recorded note names, and Runtime::ClockRecordings::PLAYING_ROW keeps).
          def recording_rows_by_place
            data
            @rows.each_index.to_h { |row| [@rows_at + (row * row_bytes), @rows.fetch(row)] }
          end

          # The place in the table of the row for the game's `play_sample` +node+ (a recording and a
          # pitch), which the 68000 hands the Z80 to ask for the play. Public for the lowering.
          def play_row_place(node)
            data
            @rows_at + (@play_rows.fetch([node.name, play_frequency(node)]) * row_bytes)
          end

          # The step, in 65536ths of a sample a tick of the first timer, that a note of recording
          # +name+
          # at +frequency+ is read at: what its row holds. Public for the checked run
          # (HeadlessRun), which holds a glided recording's end to the step each glide went on at.
          def step_of(name, frequency)
            declared = declared_samples.fetch(name)
            clock = Console::GENESIS.sample_clock(declared.rate)
            [Runtime::Recordings.z80_fine_step(IR::Mixing.step(Assets::Sample.of(declared), frequency, clock.rate), clock.rate), 1].max
          end

          # The FM instruments the table has patches for, in the order of the patches.
          def patch_instruments
            data
            @patches.dup
          end

          private

          def not_made_yet_error = Lowering::NotMadeYet
          def console_title = "Genesis"

          # What a part's notes carry while the stream is read: the volume and the patch the next
          # note is struck with.
          Held = Struct.new(:volume, :patch, :falling, :may_fall, :fading, :may_fade, :shaping, :may_shape, :sliding, :may_slide, :slides, :wobbling, :may_wobble, :rows)
          # +slides+ are each [where a SET_SLIDE's operand is, the number of its record]; +rows+ each
          # [where a recorded note's operand is, the number of its row].
          Stream = Data.define(:body, :loops, :slides, :rows)

          # A song's head and the streams its parts read. A stream's +loops+ are each [where a
          # LOOP's operand is, where it goes]. +place_slots+ are each [where a part's stream place
          # goes in the head, how many bytes of the stream it is past its start].
          Record = Data.define(:head, :streams, :place_slots)

          def build_data(number_of)
            @number_of = number_of || ->(_entry) { 0 }
            @slide_records = []
            @slide_fixups = []
            @row_fixups = []
            @rows = []
            @swell_entries = {}
            @songs.each { |song| refuse_not_made_yet!(song) }
            @patches = fm_instruments.uniq
            records = @songs.map { |song| song_record(song) unless @effect_names.include?(song.name) }
            wave_rows = self.class.wave_rows(@program)
            psg_rows = self.class.psg_rows(@program)
            songs_at = self.class.head_bytes(Lowering::Sound.own_sounds?(@program))
            lists_at = songs_at + (2 * @songs.size)
            bodies = @lists.map { |list| [list.songs.size, *list.songs.map { |name| number(name) }] }
            cursor = lists_at + (2 * @lists.size)
            list_places = bodies.map { |body| cursor.tap { cursor += body.size } }
            patches_at = cursor
            records_at = patches_at + (@patches.size * PATCH_BYTES)
            places, laid = lay_out_records(records, records_at, @songs)
            effects = effects_by_rank
            refuse_effects_beyond_player_limits!(effects)
            effect_records = effects.map { |song, rank| effect_record(song, rank) }
            effects_first_at = records_at + laid.size
            effect_places, effect_laid = lay_out_records(effect_records, effects_first_at, effects.map(&:first))
            effects_at = effects.empty? ? 0 : effects_first_at + effect_laid.size
            effect_entries = effects.each_with_index.flat_map { |(song, rank), number| effect_entry(song, rank, effects, number, effect_places.fetch(number), effect_laid.slice(effect_places.fetch(number) - effects_first_at, song.voices.size * EFFECT_PART_BYTES)) }
            effect_entries.concat([EFFECT_LAST_GROUP] + ([0] * (EFFECT_ENTRY_BYTES - 1))) unless effects.empty?
            effect_lists_at = effects.empty? ? 0 : effects_at + effect_entries.size
            effect_list_bodies = @effect_lists.map { |list| [list.effects.size, *list.effects.map { |name| effects.index { |song, _| song.name == name } + 1 }] }
            table = [FORMAT, @songs.size, @lists.size, @patches.empty? ? 0 : 1]
            table.concat(words_le([songs_at, lists_at, patches_at, effects_at, 0, effect_lists_at]))
            table.concat(words_le([0, 0])) if songs_at == GAME_SOUNDS_HEAD_BYTES # the rows' places, once they are laid out
            table.concat(words_le(places.map { |place| place || 0 }))
            table.concat(words_le(list_places))
            table.concat(bodies.flatten)
            table.concat(@patches.flat_map { |patch| patch_bytes(patch) })
            table.concat(laid)
            table.concat(effect_laid)
            table.concat(effect_entries)
            append_effect_lists(table, effect_list_bodies) unless effects.empty?
            append_slide_records(table)
            append_level_entries(table)
            append_wave_rows(table, wave_rows)
            append_psg_rows(table, psg_rows)
            register_play_rows
            append_recordings(table)
            refuse_table_too_long!(table)
            table
          end

          # A game that sets the music volume has the sound log's number for each [:loudness,
          # channel, volume] entry the player logs when a level reaches a voice or a note is struck
          # at it: a word for each volume (0 to 15) of each channel (1 to 10) in the order channel
          # then volume, the channels no part plays on left 0. The Z80 finds a number by that place
          # (Runtime::ClockPlayer :level_entry), as the entries are numbered in the order the build
          # meets them and so are not one after the other.
          def append_level_entries(table)
            return unless follows_level?

            played = @songs.reject { |song| @effect_names.include?(song.name) }.flat_map { |song| channels_of(song).map(&:last) }.uniq
            words = (1..LEVEL_CHANNELS).flat_map do |channel|
              (0...LEVEL_VOLUMES).map { |volume| played.include?(channel) ? @number_of.call([:loudness, channel, volume]) : 0 }
            end
            table[LEVELS_PLACE_AT, 2] = words_le([table.size])
            table.concat(words_le(words))
            table.concat(words_le(recorded_level_words))
          end

          # The loudnesses (out of IR::Tunes::MIX_FULL) a recorded part's notes are struck at,
          # the first being nought for a rest, a note too quiet to count (the interpreter holds
          # none of those under a new level) and the rest in order. A recorded note names its
          # loudness by its place here, so one byte says it.
          def recorded_loudnesses
            @recorded_loudnesses ||= begin
              parts = @songs.reject { |song| @effect_names.include?(song.name) }.flat_map { |song| song.voices.select { |part| IR::Tunes.part_kind(part) == :recorded } }
              loud = parts.flat_map { |part| part.events.filter_map { |event| IR::Tunes.mix_loudness(event[3] || part.volume) if event[1].positive? } }.select(&:positive?)
              [0, *loud.uniq.sort]
            end
          end

          def recorded_loudness_index(volume)
            loudness = IR::Tunes.mix_loudness(volume)
            loudness.positive? ? recorded_loudnesses.index(loudness) : 0
          end

          # The sound log's number of each [:loudness, [:mixer, 0], n] entry a recorded note is
          # logged at: a word for each of the loudnesses (#recorded_loudnesses) at each level of
          # 0 to FULL_LEVEL, in that order, after the channels' words (LEVEL_CHANNELS of them, so
          # the Z80 finds them at a channel number of LEVEL_CHANNELS, Runtime::ClockPlayer
          # :level_lane_entry). A recorded part has one voice in the mixer (the lane 0), as a song
          # has one recorded part (see #refuse_not_made_yet!).
          def recorded_level_words
            return [] unless @songs.any? { |song| !@effect_names.include?(song.name) && song.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded } }

            if recorded_loudnesses.size > MOST_RECORDED_LOUDNESSES
              raise Lowering::NotMadeYet.new("The songs of this game play recordings at #{recorded_loudnesses.size - 1} different volumes, in a game that sets the music volume. " \
                                             "The Genesis song player on the sound processor keeps #{MOST_RECORDED_LOUDNESSES - 1}. To fix this, use fewer volumes for the notes that play a recording.",
                                             part: "many volumes of recorded notes")
            end
            recorded_loudnesses.flat_map do |loudness|
              (0..IR::Tunes::FULL_LEVEL).map { |level| @number_of.call([:loudness, [:mixer, 0], IR::Tunes.scaled_volume(loudness, level)]) }
            end
          end

          # The rows of the waves the game makes, after the levels', their place in the head: for
          # each, its eight writes as a register and a value. A wave's writes are all of the FM
          # chip's first part.
          def append_wave_rows(table, rows)
            return if rows.empty?

            raise LoweringError, "This game makes more than #{MOST_WAVES} different waves, more than the Genesis sound processor can name. To fix this, make fewer different waves." if rows.size > MOST_WAVES

            table[WAVES_PLACE_AT, 2] = words_le([table.size])
            rows.each do |writes|
              raise LoweringError, "a wave writes #{writes.inspect}, which is not eight writes of the FM chip's first part" unless writes.size == WAVE_WRITES && writes.all? { |write| write.first == :fm && write[1] < 0x100 }

              table.concat(writes.flat_map { |write| [write[1], write[2]] })
            end
          end

          # The rows of the beeps and noises the game makes, after the waves', their place in the
          # head.
          def append_psg_rows(table, rows)
            return if rows.empty?

            raise LoweringError, "This game makes more than #{MOST_WAVES} different beeps and noises, more than the Genesis sound processor can name. To fix this, make fewer different ones." if rows.size > MOST_WAVES

            table[PSG_PLACE_AT, 2] = words_le([table.size])
            rows.each { |row| table.concat(row) }
          end

          # The slides' records after the songs, and the places they are at written where each
          # SET_SLIDE asks for one.
          def append_slide_records(table)
            places = []
            @slide_records.each do |words|
              places << table.size
              table.concat(words_le(words.last == ChipWrites::SLIDE_SILENCE ? words : [*words, ChipWrites::SLIDE_END]))
            end
            @slide_fixups.each { |operand, number| table[operand, 2] = words_le([places.fetch(number)]) }
          end

          # Each song's place, and all the records' bytes, the first starting at +at+.
          def lay_out_records(records, at, owners)
            cursor = at
            places = []
            out = []
            records.zip(owners).each do |record, owner|
              places << (cursor if record)
              next unless record

              chunk = record_bytes(record, cursor)
              refuse_beyond_table!(owner, cursor + chunk.size)
              out.concat(chunk)
              cursor += chunk.size
            end
            [places, out]
          end

          # Stops the build in plain words when the record of +song+ would end past the last byte a
          # place in the table can name (MOST_TABLE_BYTES): the songs and effects laid out before it
          # filled the table.
          def refuse_beyond_table!(song, ends_at)
            return if ends_at <= MOST_TABLE_BYTES

            raise FieldTooBig, "The #{kind_of_song(song)} \"#{song.name}\" does not fit in the sound processor's table. " \
                               "The songs and sound effects of this game are together too big. The table holds #{MOST_TABLE_BYTES} bytes at most. " \
                               "Make some songs or sound effects shorter, or use fewer of them."
          end

          # Stops the build in plain words when +song+ has more ticks than a 16-bit length holds.
          def refuse_too_long!(song)
            return if song.total_frames <= MOST_SONG_TICKS

            raise FieldTooBig, "The #{kind_of_song(song)} \"#{song.name}\" is too long for the sound processor. " \
                               "It has #{song.total_frames} ticks. The most is #{MOST_SONG_TICKS} ticks. Make the #{kind_of_song(song)} shorter."
          end

          def kind_of_song(song) = @effect_names.include?(song.name) ? "sound effect" : "song"

          # A record placed at +at+ in the table: its head, then each stream, with the streams'
          # places and LOOP targets filled in.
          def record_bytes(record, at)
            cursor = at + record.head.size
            starts = record.streams.map { |stream| cursor.tap { cursor += stream.body.size } }
            head = record.head.dup
            record.streams.each_with_index do |stream, number|
              stream.slides.each { |operand, slide| @slide_fixups << [starts.fetch(number) + operand, slide] }
              stream.rows.each { |operand, row| @row_fixups << [starts.fetch(number) + operand, row] }
            end
            record.place_slots.each_with_index { |(slot, past), number| head[slot, 2] = words_le([starts.fetch(number) + past]) }
            head + record.streams.each_with_index.flat_map do |stream, number|
              stream.body.dup.tap { |bytes| stream.loops.each { |operand, target| bytes[operand, 2] = words_le([starts.fetch(number) + target]) } }
            end
          end

          # The sound effects with their ranks, the highest rank first: the order the player keeps
          # them in, and walks them in.
          def effects_by_rank = IR::Tunes.effects_by_rank(@effect_names.map { |name| song_named(name) }).map { |name, rank| [song_named(name), rank] }

          # How many of the player's channel records the effects before effect +number+ take: the
          # effects' parts are laid one after another, in the order of the effects.
          def effect_slot(effects, number) = effects.first(number).sum { |song, _| song.voices.size }

          def refuse_effects_beyond_player_limits!(effects)
            slots = effects.sum { |song, _| song.voices.size }
            if slots > Runtime::ClockPlayer::EFFECT_CHANNELS
              raise Lowering::NotMadeYet.new("The game's sound effects have #{slots} parts in all. The Genesis song player on the sound processor " \
                                             "has room for #{Runtime::ClockPlayer::EFFECT_CHANNELS}. To fix this, give the effects fewer parts.", part: "sound effects with #{slots} parts")
            end
            return if ranks.size <= MOST_RANK_PLACES

            raise Lowering::NotMadeYet.new("The game's songs and sound effects have #{ranks.size} different ranks. The Genesis song player on the sound processor " \
                                           "keeps #{MOST_RANK_PLACES} at most. To fix this, give some of them the same priority.", part: "many ranks")
          end

          # Effect number +number+'s entry (EFFECT_ENTRY_BYTES long), whose record is at
          # +record_at+.
          def effect_entry(song, rank, effects, number, record_at, images)
            channels = channels_of(song).map(&:last)
            voice_logs = (1..4).map { |channel| channels.include?(channel) ? @number_of.call([:voice, channel, song.name, 0, 0]) : 0 }
            noise_log = channels.include?(Reference::Player::NOISE_CHANNEL) ? @number_of.call([:noise, nil]) : 0
            entry = [group_number(song.group), song.priority || 0, rank_place(rank) | EFFECT_RANK_BIT, song.voices.size,
                     (Runtime::ClockPlayer::EFFECT_CHANNEL_BASE & 0xFF) + (effect_slot(effects, number) * Runtime::ClockPlayer::CHANNEL_BYTES),
                     *words_le([song.total_frames, @number_of.call([:sound_effect, song.name]), record_at, @number_of.call([:note, song.name, 0]), *voice_logs, noise_log])]
            entry + ([0] * (EFFECT_IMAGES_AT - entry.size)) + images + ([0] * (EFFECT_ENTRY_BYTES - EFFECT_IMAGES_AT - images.size))
          end

          # The effect lists' places, then each list: how many effects and each one's number.
          def append_effect_lists(table, bodies)
            cursor = table.size + (2 * bodies.size)
            places = bodies.map { |body| cursor.tap { cursor += body.size } }
            table.concat(words_le(places))
            table.concat(bodies.flatten)
          end

          # +rank+ is the song's own for a song, or the effect's: the rank byte of the head says,
          # above the place, how many effects outrank it (an effect's own head says none).
          def song_record(song, rank: IR::Tunes.song_rank(song))
            refuse_too_long!(song)
            channels = channels_of(song)
            above = @effect_names.include?(song.name) ? 0 : effects_by_rank.count { |_, other| other > rank }
            total = song.total_frames
            from = IR::Tunes.loop_frame(song)
            passes = IR::Tunes.loop_passes(song)
            streams = channels.each_with_index.map do |(part, _channel), number|
              own = part.own_loop
              part_stream(song, channels.fetch(number).last, part, passes.fetch(number), own ? own.end_frame : total, own ? own.from_frame : from)
            end
            stretches = tempo_stretches(song)
            stop = @number_of.call(Music.stop_entry(song.name))
            infos = channels.map { |part, channel| part_info(part, channel == RECORDED_CHANNEL ? RECORDED_PART : channel) }
            head = [*words_le([total, from]), rank_place(rank) | (above << RANK_ABOVE_SHIFT), channels.size, stretches.size, song_flags(song), *words_le([stop]),
                    voice_bits(infos, fm: false), voice_bits(infos, fm: true)]
            waits = streams.map { |stream| first_wait_of(stream.body) }
            channels.each_with_index do |(part, channel), number|
              head.concat([*words_le([waits.fetch(number).first + 1]), 0, 0, 0, 0, infos.fetch(number), part.volume, part_start_patch(part), NO_PATCH, *words_le([part_start_entry(channel, part)]), rank_place(rank), 0])
            end
            stretches.each { |at, step| head.concat(words_le([at, stretch_step_word(song, step)])) }
            Record.new(head: head, streams: streams, place_slots: channels.each_index.map { |number| [SONG_HEAD_BYTES + (number * PART_BYTES) + PART_STREAM_AT, waits.fetch(number).last] })
          end

          # A stream's first wait in ticks, and how many bytes it takes (one, or two if long).
          def first_wait_of(body) = body.first < 0x80 ? [body.first, 1] : [((body.first & 0x7F) << 8) | body.fetch(1), 2]

          # A part's info byte as the player keeps it (Runtime::ClockPlayer::PART_INFO): an FM part
          # (a recorded one is the seventh FM voice, which no chip has) its voice and FM_BIT, the
          # noise part the noise voice with NOISE_BIT and, for a metallic one, RATTLE_BIT, any other
          # its PSG voice.
          def part_info(part, channel)
            player = Runtime::ClockPlayer
            if channel >= IR::Tunes::FM_CHANNEL
              (channel - IR::Tunes::FM_CHANNEL) | (1 << player::FM_BIT)
            elsif channel == ChipWrites::NOISE_VOICE + 1
              (1 << player::NOISE_BIT) | ChipWrites::NOISE_VOICE | (part_flags(part) == PART_METALLIC ? 1 << player::RATTLE_BIT : 0)
            else
              channel - 1
            end
          end

          # The voices a song's parts play, a bit each: the PSG's, or (with +fm+) the FM chip's.
          def voice_bits(infos, fm:)
            player = Runtime::ClockPlayer
            infos.reduce(0) do |bits, info|
              next bits if info.anybits?(1 << player::FM_BIT) != fm

              bits | (fm ? ((info & 7) < 6 ? 1 << (info & 7) : 0) : 1 << (info & 3))
            end
          end

          # An effect as the Z80 starts it: for each part, EFFECT_PART_BYTES that are what the
          # part's channel record starts as (its first wait, which the player keeps one more than
          # the stream says, where its stream goes on past that wait, its voice and its volume),
          # then the streams. Nothing else of a song's head is read.
          def effect_record(song, rank)
            refuse_too_long!(song)
            channels = channels_of(song)
            total = song.total_frames
            from = IR::Tunes.loop_frame(song)
            passes = IR::Tunes.loop_passes(song)
            streams = channels.each_with_index.map { |(part, channel), number| part_stream(song, channel, part, passes.fetch(number), total, from) }
            head = []
            past = []
            channels.each_with_index do |(part, channel), number|
              body = streams.fetch(number).body
              wait, bytes = first_wait_of(body)
              past << bytes
              info = if IR::Tunes.part_kind(part) == :noise
                       0x80 | ChipWrites::NOISE_VOICE | (part_flags(part) == PART_METALLIC ? 1 << Runtime::ClockPlayer::RATTLE_BIT : 0)
                     else
                       channel - 1
                     end
              head.concat([*words_le([wait + 1, 0]), info, part.volume])
            end
            Record.new(head: head, streams: streams, place_slots: channels.each_index.map { |number| [(number * EFFECT_PART_BYTES) + 2, past.fetch(number)] })
          end

          def song_flags(song)
            return SONG_PARTS_LOOP if IR::Tunes.part_loops?(song)

            IR::Tunes.plays_once?(song) ? SONG_PLAYS_ONCE : 0
          end

          def part_flags(part) = IR::Tunes.part_kind(part) == :noise && IR::Tunes.said_metallic(part, []) ? PART_METALLIC : 0
          # The part's patch byte: an FM part's first instrument. A noise part has no instrument, so
          # its byte is the step its hits fade by (Audio::Sound::FADE_STEP_SIXTY_FOURTHS, 0 for
          # none), which the player keeps where an FM part keeps its patch
          # (Runtime::ClockPlayer::PART_DECAY).
          def part_start_patch(part)
            return @patches.index(part.fm) if part.fm

            IR::Tunes.part_kind(part) == :noise ? Audio::Sound::FADE_STEP_SIXTY_FOURTHS.fetch(part.decay) : NO_PATCH
          end

          # The number of the sound log entry that loading +part+'s first patch makes, nought for a
          # part with none.
          def part_start_entry(channel, part) = part.fm ? @number_of.call([:instrument, channel, part.fm]) : 0

          # A part's stream: the wait before its first event, its first pass's events, and then
          # where it goes next.
          def part_stream(song, channel, part, pass, total, from)
            first = events_until_frame_repeats(pass.first)
            again = events_until_frame_repeats(pass.again)
            return Stream.new(body: [0, END_OF_STREAM], loops: [], slides: [], rows: []) if first.empty?

            kind = IR::Tunes.part_kind(part)
            held = Held.new(part.volume, (@patches.index(part.fm) if part.fm), false, part.events.any? { |event| IR::Tunes.said_fall(event) }, false,
                            part.events.any? { |event| said_fade_stepping(part, kind, event) },
                            false, !part.duties.nil? || part.events.any? { |event| event[Audio::Music::Part::DUTY_SLOT] },
                            false, kind == :square && part.events.any? { |event| Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event)) }, [],
                            false, kind == :square && part.events.any? { |event| Audio::Vibrato.moves?(IR::Tunes.said_vibrato(part, event)) }, [])
            out = []
            loops = []
            append_wait(out, first.first.first)
            shared_from = first.size - again.size if !again.empty? && first.last(again.size) == again
            wait_after_last = ->(event) { total - event.first + (again.empty? ? 0 : again.first.first - from) }
            event_at = first.each_with_index.map do |event, number|
              out.size.tap do
                following = first[number + 1]
                append_event(out, song, channel, part, kind, event, following ? following.first - event.first : wait_after_last.call(event), held, force: number == shared_from)
              end
            end
            if again.empty?
              out << END_OF_STREAM
            elsif shared_from
              loops << [out.size + 1, event_at.fetch(shared_from)]
              out.concat([LOOP, 0, 0])
            else
              loops << [out.size + 1, out.size + LOOP_BYTES]
              out.concat([LOOP, 0, 0])
              again_at = out.size
              again.each_with_index do |event, number|
                following = again[number + 1]
                append_event(out, song, channel, part, kind, event, following ? following.first - event.first : wait_after_last.call(event), held, force: number.zero?)
              end
              loops << [out.size + 1, again_at]
              out.concat([LOOP, 0, 0])
            end
            Stream.new(body: out, loops: loops, slides: held.slides, rows: held.rows)
          end

          # +events+ up to the first that falls on the frame of the one before it. The interpreter
          # plays one event of a part a frame and takes the next when its frame comes, so an event
          # on a frame already played is never due: the part plays nothing more until the song comes
          # round (Reference::Player#play_song_frame). So the table never has a wait of nought
          # between events, which would play the second at once.
          def events_until_frame_repeats(events)
            repeated = (1...events.size).find { |at| events.fetch(at).first <= events.fetch(at - 1).first }
            repeated ? events.first(repeated) : events
          end

          # An event: the commands that change what it is struck with, then NOTE and its chip bytes
          # or REST, then the wait.
          def append_event(out, song, channel, part, kind, event, wait, held, force:)
            frequency = event[1]
            return append_recorded_event(out, song, channel, part, event, wait, held) if kind == :recorded

            out << SET_CHANGES if follows_level? && IR::Tunes.changes_by_itself?(part, event)
            if frequency.positive?
              volume = event[3] || part.volume
              falls = said_fall_heard(event, volume)
              out << CLEAR_FALL if (held.falling || (force && held.may_fall)) && !falls&.steps&.positive?
              append_shapes(out, channel, IR::Tunes.said_duty(part, event), held, force: force)
              append_slide(out, channel, part, kind, event, volume, held, force: force)
              append_wobble(out, channel, part, kind, event, held, force: force)
              fade = said_fade_heard(part, kind, event, volume, falls)
              out << CLEAR_FADE if (held.fading || (force && held.may_fade)) && !fade
              held.fading = !fade.nil?
              held.falling = !falls.nil?
              (out.concat([SET_VOLUME, volume]); held.volume = volume) if force || held.volume != volume
              held.volume = nil if falls || (fade && volume.zero?) # the note sets the part's volume to its own attenuation
              if kind == :fm
                patch = @patches.index(event[2] || part.fm)
                (out.concat([SET_PATCH, patch, *words_le([@number_of.call([:instrument, channel, event[2] || part.fm])])]); held.patch = patch) if force || held.patch != patch
              end
              append_note_tag(out, channel, part, kind, event, volume, fade)
              out.concat(pitch_bytes(kind, frequency))
            else
              out << CLEAR_FALL if held.falling || (force && held.may_fall)
              out << CLEAR_FADE if held.fading || (force && held.may_fade)
              out << CLEAR_SHAPES if held.shaping || (force && held.may_shape)
              out << CLEAR_SLIDE if held.sliding || (force && held.may_slide)
              out << CLEAR_WOBBLE if held.wobbling || (force && held.may_wobble)
              held.wobbling = false
              held.shaping = false
              held.sliding = false
              held.falling = false
              held.fading = false
              out << REST
            end
            out.concat(words_le(entry_numbers(song, channel, part, kind, event)))
            append_wait(out, wait)
          end

          # A note of a recorded part: NOTE and the place, in the table, of the row of the recording
          # it plays (filled in once the rows are placed, #append_recordings), or REST. The numbers
          # of the log's entries are the note's alone: a recorded note makes no voice entry
          # (Reference::Player#play_song_frame logs [:note] and sets no voice for it), so the second
          # is nought and the Z80 does not log it.
          def append_recorded_event(out, song, channel, part, event, wait, held)
            frequency = event[1]
            if frequency.positive?
              glides = IR::Tunes.glides?(event)
              # In a game that sets the music volume the note's loudness (its place in
              # #recorded_loudnesses) comes first, then the row's place.
              out << (glides ? GLIDE_RECORDED : NOTE_RECORDED)
              out << recorded_loudness_index(event[3] || part.volume) if follows_level?
              out.concat([0, 0])
              # A glide reads on the recording the note sounding plays, at the new pitch's step.
              held.rows << [out.size - 2, row_for(glides ? IR::Tunes.struck_instrument(part, event) : (event[2] || part.instrument), frequency)]
            else
              out << REST_RECORDED
            end
            out.concat(words_le([@number_of.call([:note, song.name, frequency]), 0]))
            append_wait(out, wait)
          end

          # The number of the row for recording +name+ played at +frequency+, made on first asking.
          # The Z80 sounds a recording one step of it on each tick of the FM chip's first timer
          # (Runtime::ClockRecordings), whatever the pitch, so a note of any pitch is a row with its
          # own step. A step too big for the Z80's reader, or for the move of a wake, is refused in
          # plain words.
          def row_for(name, frequency, who: "A song part plays")
            declared = declared_samples.fetch(name) { raise LoweringError, "the instrument #{name.inspect} is not declared" }
            info = Assets::Sample.of(declared)
            refuse_recording_that_goes_round!(name, info, who) if info.loop_length.positive?
            clock = Console::GENESIS.sample_clock(declared.rate)
            mixer_step = IR::Mixing.step(info, frequency, clock.rate)
            step = [Runtime::Recordings.z80_fine_step(mixer_step, clock.rate), 1].max
            refuse_too_fast_recording!(name, step, who)
            refuse_hold_shorter_than_wake_move!(name, info, step) if info.loop_length.positive?
            # What the interpreter's mixer reads in a frame (Reference::Mixer#mix), held to the
            # four bytes a
            # row keeps: a frame that reads more than that frees any recording at once.
            row = Row.new(name: name, step: step, frame_step: [clock.samples_a_frame * mixer_step, (1 << (8 * MIXER_FRAME_STEP_BYTES)) - 1].min)
            @rows.index(row) || @rows.push(row).size - 1
          end

          # A recording with a hold point goes round in a song's note (Runtime::ClockRecordings,
          # in a :loops build), where the interpreter's mixer reads back by the hold at the end
          # (Reference::Mixer#mix_voice). What the Z80 does not make is a game's own play of it
          # (`play_sample` logs each time it comes round), a note that glides on it, or one whose
          # samples a word cannot count.
          def refuse_recording_that_goes_round!(name, info, who)
            reason = if who != "A song part plays"
                       "#{who} #{name.inspect}, which goes round again at its end (it has a hold point). The Genesis sound processor does not make that yet. " \
                       "To fix this, declare the recording with no hold point."
                     elsif glides?
                       "#{who} #{name.inspect}, which goes round again at its end (it has a hold point), in a song with a note that glides. The Genesis sound processor does not make both yet. " \
                       "To fix this, declare the recording with no hold point, or leave the glide out."
                     elsif info.length >= MOST_LOOPING_SAMPLES
                       "#{who} #{name.inspect}, which goes round again at its end and has #{info.length} samples. The Genesis sound processor counts #{MOST_LOOPING_SAMPLES - 1} at most for one that goes round. " \
                       "To fix this, declare a shorter recording, or one with no hold point."
                     end
            raise Lowering::NotMadeYet.new(reason, part: "a recording that goes round") if reason
          end

          # A wake moves the reader by the samples of one gap of its ticks, and the Z80 takes the
          # hold at its end back once in a wake, so a hold at most as long as the move would need
          # another turn.
          def refuse_hold_shorter_than_wake_move!(name, info, step)
            moved = (((wake_gap_ticks + 1) * Runtime::ClockRecordings::SAMPLES_A_TICK * step) >> 16) + 2
            return if info.loop_length > moved

            raise Lowering::NotMadeYet.new("A song part plays #{name.inspect}, which goes round again at its end over only #{info.loop_length} samples. " \
                                           "At this pitch the Genesis sound processor reads #{moved} samples between two wakes. " \
                                           "To fix this, hold the recording from further back, or play it at a lower pitch.", part: "a recording that goes round in a short hold")
          end

          # The ticks of the first timer a wake's gap is, at the least (the gap is that or one
          # more).
          def wake_gap_ticks = @wake_gap_ticks ||= Runtime::ClockDriver.wake_gap_ticks(Runtime::Wakes.plan_of(@program))

          def refuse_too_fast_recording!(name, step, who)
            return if step < MOST_RECORDING_STEP && advance_bytes(step, wake_gap_ticks + 1).any?

            raise Lowering::NotMadeYet.new("#{who} #{name.inspect} at a speed that is too fast for the Genesis sound processor. " \
                                           "It plays #{MOST_RECORDING_STEP / 65_536} or more samples of the recording for each sample the sound chip makes, " \
                                           "or covers #{MOST_WAKE_MOVE} or more of them between two wakes. " \
                                           "To fix this, play the recording at a lower pitch, or declare it at a lower rate.", part: "a recorded note too fast")
          end

          # How far a wake that covers +gap+ ticks of Timer B moves the reader: a word of 65536ths
          # of a sample and a word of whole samples. Nothing, an empty list, where that is a whole
          # stretch of the window or more (MOST_WAKE_MOVE).
          def advance_bytes(step, gap)
            moved = gap * Runtime::ClockRecordings::SAMPLES_A_TICK * step
            return [] if (moved >> 16) >= MOST_WAKE_MOVE

            words_le([moved & 0xFFFF, moved >> 16])
          end

          def declared_samples = @sample_nodes

          # A row for each recording the game plays itself (`play_sample`) at each pitch, after the
          # songs' own rows. Its place in the table is what the 68000 hands the Z80 to ask for the
          # play (#play_row_place).
          def register_play_rows
            @play_rows = {}
            @program.walk.each do |node|
              next unless node.kind == :play_sample

              frequency = play_frequency(node)
              @play_rows[[node.name, frequency]] ||= row_for(node.name, frequency, who: "The game plays")
            end
          end

          def play_frequency(node)
            info = Assets::Sample.of(declared_samples.fetch(node.name) { raise LoweringError, "the instrument #{node.name.inspect} is not declared" })
            Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
          end

          # Whether a note of the game's songs glides, so that each row also carries the mixer's
          # frame
          # step (the Z80's player reads it only then, ClockDriver.takes_glides?).
          def glides? = self.class.glides?(@program)

          # Whether a song's recorded part plays a recording with a hold point, so that each row
          # also holds the sample it goes back to (Runtime::ClockDriver.takes_loops?).
          def loops? = self.class.recording_holds?(@program)

          # Whether each row carries the mixer's frame step: a game with a glide, or one that sets
          # the music volume with a recording that does not go round, both of which are held to the
          # interpreter's mixer holding the note (Runtime::ClockDriver.tracks_mixer?).
          def mixer_rows? = glides? || (follows_level? && !loops?)

          def row_bytes = RECORD_ROW_BYTES + (loops? ? LOOP_FROM_BYTES : 0) + (mixer_rows? ? MIXER_FRAME_STEP_BYTES : 0)

          def le_bytes(number, count) = Array.new(count) { |at| (number >> (8 * at)) & 0xFF }

          # The rows of the recordings the songs' notes play, and the recordings' bytes after them,
          # at the end of the table. A row is the recording's place in the table and its length in
          # samples, two words; a note's operand is the place of its row. The bytes are the ones
          # the chip's DAC takes, from nought to 255 with the middle quiet.
          def append_recordings(table)
            return if @rows.empty?

            rows_at = @rows_at = table.size
            bytes_at = rows_at + (@rows.size * row_bytes)
            places = {}
            bytes = []
            rows = @rows.map do |row|
              data = declared_samples.fetch(row.name).bytes.unpack("c*").map { |sample| sample + 128 }
              place = places[data] ||= (bytes_at + bytes.size).tap { bytes.concat(data) }
              [*words_le([place, data.size]), row.step & 0xFF, (row.step >> 8) & 0xFF, row.step >> 16, *advance_bytes(row.step, wake_gap_ticks), *advance_bytes(row.step, wake_gap_ticks + 1),
               *(words_le([hold_sample(row.name)]) if loops?), *(le_bytes(row.frame_step, MIXER_FRAME_STEP_BYTES) if mixer_rows?)]
            end
            @row_fixups.each { |operand, row| table[operand, 2] = words_le([rows_at + (row * row_bytes)]) }
            table.concat(rows.flatten)
            table.concat(bytes)
          end

          # The sample recording +name+ goes back to at its end, or NO_HOLD.
          def hold_sample(name)
            info = Assets::Sample.of(declared_samples.fetch(name))
            info.loop_length.positive? ? info.length - info.loop_length : NO_HOLD
          end

          # SET_SLIDE before a heard note on the first square voice that slides, naming its record
          # (one for each distinct frequency and slide, kept once); CLEAR_SLIDE where the note after
          # a sliding one, or the first after a loop, does not.
          def append_slide(out, channel, part, kind, event, volume, held, force:)
            slide = IR::Tunes.said_slide(part, event)
            if kind == :square && channel == SLIDING_CHANNEL && volume.positive? && Audio::PitchSlide.moves?(slide)
              words = ChipWrites.slide_words(event[1], slide)
              number = @slide_records.index(words) || @slide_records.push(words).size - 1
              out.concat([SET_SLIDE, 0, 0])
              held.slides << [out.size - 2, number]
              held.sliding = true
            elsif held.sliding || (force && held.may_slide)
              out << CLEAR_SLIDE
              held.sliding = false
            end
          end

          # SET_WOBBLE before a heard note on a square voice that wobbles (Audio::Vibrato), with the
          # wait, the speed, whether it carries and whether its low end is the note's own pitch (a
          # depth of one), the tone at each end of the swing (ChipWrites.wobble) and the numbers of
          # the sound log's entries for the two steps. CLEAR_WOBBLE where the note after a wobbling
          # one, or the first after a loop, does not.
          def append_wobble(out, channel, part, kind, event, held, force:)
            vibrato = IR::Tunes.said_vibrato(part, event)
            if kind == :square && ChipWrites::SQUARE_VOICES.key?(channel) && Audio::Vibrato.moves?(vibrato)
              tones = [vibrato.above, -vibrato.below].map { |steps| ChipWrites.wobble(channel, event[1], steps).first.last }
              entries = [vibrato.above, -vibrato.below].map { |steps| @number_of.call([:wobble, channel, steps]) }
              flags = (vibrato.carries ? 1 : 0) | (vibrato.below.zero? ? 2 : 0)
              out.concat([SET_WOBBLE, vibrato.after, vibrato.speed, flags, *words_le(tones), *words_le(entries)])
              held.wobbling = true
            elsif held.wobbling || (force && held.may_wobble)
              out << CLEAR_WOBBLE
              held.wobbling = false
            end
          end

          # The tone shapes of a note that steps them (Audio::Duty): SET_SHAPES before it, with
          # the four shapes as the chip's numbers (two bits each, the note's first frame lowest)
          # and the sound log's entries for the shapes (#duty_entry_bytes). A note that does not,
          # after one that did, clears the voice's.
          def append_shapes(out, channel, duty, held, force:)
            if duty&.steps?
              shapes = duty.shapes.each_with_index.sum { |shape, frame| Audio::Duty::NUMBERS.fetch(shape) << (2 * frame) }
              out.concat([SET_SHAPES, shapes, *duty_entry_bytes(channel, duty)])
              held.shaping = true
            elsif held.shaping || (force && held.may_shape)
              out << CLEAR_SHAPES
              held.shaping = false
            end
          end

          # The numbers of the sound log entries [:duty, +channel+, shape] for the shapes of
          # +duty+: the lowest, as two bytes, then how far past it each shape's is, a byte for
          # each of the chip's four shapes (Audio::Duty::NUMBERS), nought for one the note does
          # not use. The log numbers its entries in the order the game meets them, so they are not
          # one after the other, and the Z80 keeps the one number and four small ones where it
          # would need four.
          def duty_entry_bytes(channel, duty)
            used = duty.shapes.uniq
            numbers = used.to_h { |shape| [shape, @number_of.call([:duty, channel, shape])] }
            lowest = numbers.values.min
            if numbers.values.max - lowest > 0xFF
              raise Lowering::NotMadeYet.new("A song steps tone shapes on voice #{channel}, and the sound log's entries for them are more than 255 apart. " \
                                             "The Genesis song player on the sound processor does not make that yet. To fix this, step fewer shapes.", part: "shapes far apart")
            end

            [*words_le([lowest]), *Audio::Duty::NUMBERS.keys.map { |shape| numbers.key?(shape) ? numbers.fetch(shape) - lowest : 0 }]
          end

          # The fall of +event+ where its note is heard (a note too quiet to hear is struck plainly,
          # as ChipWrites.song_note writes it), or nil.
          def said_fall_heard(event, volume) = (IR::Tunes.said_fall(event) if volume.positive?)

          # The fade of the note of +event+ where the voice counts it itself and the player steps it
          # (Audio::NoteFade): a square note whose fade has a step, that is heard, does not fall (a
          # fall names its own attenuation), and is not struck at full when it climbs.
          def said_fade_heard(part, kind, event, volume, falls)
            return unless falls.nil? && said_fade_stepping(part, kind, event)

            fade = IR::Tunes.said_fade(part, event)
            fade if fade.swells? ? (volume < IR::Tunes::LOUDEST || follows_level?) : volume.positive?
          end

          def said_fade_stepping(part, kind, event)
            fade = IR::Tunes.said_fade(part, event)
            fade if kind == :square && event[1].positive? && fade&.step&.positive?
          end

          # NOTE, or the tag of a note that falls or names the attenuation it starts at, with what
          # the Z80 sets the voice from. A note too quiet to be heard is a plain NOTE, as the chip
          # writes it (ChipWrites.song_note).
          def append_note_tag(out, channel, part, kind, event, volume, fade)
            fall = IR::Tunes.said_fall(event)
            return out.concat([NOTE_FADES, fade.step | FADE_UP, *words_le([swell_entries_first(channel, fade.step)])]) if fade&.swells? && follows_level?
            return out.concat([NOTE_FADES, fade.step | (fade.swells? ? FADE_UP : 0)]) if fade
            return out << NOTE unless fall && volume.positive?

            refuse_fall_on_fm!(kind)
            start = fall.attenuation || ChipWrites::ATTENUATION.fetch(volume)
            return out.concat([NOTE_ATTENUATED, start]) unless fall.steps.positive?

            out.concat([NOTE_FALLS, fall.steps, *fall_ticks(fall), start])
          end

          # The number of the first of the sixteen entries [:loudness, channel, volume, swelling at
          # +step+], one for each volume 0 to 15 in order, which a swelling note under the music
          # volume logs when it is struck again (Reference::Player#step_swells). The entries are
          # numbered one after another where this is the first time they are asked for, which the
          # player relies on.
          def swell_entries_first(channel, step)
            @swell_entries[[channel, step]] ||= begin
              numbers = (0...LEVEL_VOLUMES).map { |volume| @number_of.call([:loudness, channel, volume, Audio::NoteFade.swelling(step)]) }
              raise ArgumentError, "the entries of a swelling note are not numbered one after another" unless numbers.uniq.size == 1 || numbers.each_cons(2).all? { |one, other| other == one + 1 }

              numbers.first
            end
          end

          # The +every+ and +after+ of +fall+, in ticks as its Score wrote them, which the Z80
          # counts.
          def fall_ticks(fall)
            fall.ticks.tap do |ticks|
              if ticks.last.zero? || ticks.any? { |count| count > 0xFF }
                raise Lowering::NotMadeYet.new("A song note falls with `after:` of 0 ticks, or `after:` or `every:` of more than 255 ticks. " \
                                               "The Genesis song player on the sound processor does not make that yet. To fix this, give `after:` from 1 to 255 ticks and `every:` from 1 to 255.", part: "a fall")
              end
            end
          end

          def tick_rate_at(song, tick) = song.tick_rates.take_while { |from, _| from <= tick }.last.last

          # Whether a note of +song+ is still falling where the tempo changes: at a tick after the
          # one it is struck on and before its last drop, or its end where that comes first. The Z80
          # counts the fall on the song's ticks, so it would follow the new tempo, where the
          # interpreter keeps the pace the note was struck at.
          #
          # This refuses more than it must: the interpreter's pace is the one where the first drop
          # is, so a change before that drop, or one tick before the last, can be one the Z80
          # would play right. Refusing is safe there.
          def fall_crosses_tempo_change?(song)
            return false unless song.laid_in_ticks && song.tick_rates.map(&:last).uniq.size > 1

            song.voices.any? do |part|
              part.events.each_with_index.any? do |event, index|
                fall = IR::Tunes.said_fall(event)
                next false unless fall&.steps&.positive? && event[1].positive?

                struck = event.first
                every, after = fall_ticks(fall)
                drops = (ChipWrites::SILENT - (fall.attenuation || ChipWrites::ATTENUATION.fetch(event[3] || part.volume))).fdiv(fall.steps).ceil
                next false unless drops.positive?

                stop = [struck + after + ((drops - 1) * every), note_end(song, part, index)].compact.min
                (struck + 1...stop).any? { |tick| tick_rate_at(song, looped_tick(song, tick)) != tick_rate_at(song, struck) }
              end
            end
          end

          # The tick the note at event +index+ of +part+ gives up its voice on, or nil for one that
          # holds it for good: the next event's, round the loop after the last.
          def note_end(song, part, index)
            following = part.events[index + 1]
            return following.first if following
            return song.total_frames if song.plays_once

            from = song.loop_frame.to_i
            again = part.events.find { |event| event.first >= from }
            again && (song.total_frames + again.first - from)
          end

          # The tick of the song +tick+ ticks from its start plays, gone round its loop.
          def looped_tick(song, tick)
            return tick if song.plays_once || tick < song.total_frames

            from = song.loop_frame.to_i
            from + ((tick - from) % (song.total_frames - from))
          end

          def refuse_fall_on_fm!(kind)
            return unless kind == :fm

            raise Lowering::NotMadeYet.new("A song note on an FM part falls. A fall is for the square and noise voices. To fix this, leave `fall:` out of the FM part's notes.", part: "a fall on an FM part")
          end

          # The sound log's entries a note makes, as numbers, in the order the interpreter logs them
          # (Reference::Player#play_song_frame): the note, the voice it sets, and for a noise part
          # the hit.
          def entry_numbers(song, channel, part, kind, event)
            frequency = event[1]
            entries = [[:note, song.name, frequency],
                       IR::Tunes.voice_entry(channel, song.name, frequency, event[3] || part.volume, fade: IR::Tunes.said_fade(part, event), fall: IR::Tunes.said_fall(event),
                                                                                                    slide: IR::Tunes.said_slide(part, event), duty: (IR::Tunes.said_duty(part, event) if frequency.positive?),
                                                                                                    side: IR::Tunes.note_side(part, event), vibrato: (IR::Tunes.said_vibrato(part, event) if frequency.positive?))]
            if kind == :noise
              entries << (frequency.zero? ? [:noise, nil] : [:noise, { pitch: frequency, decay: part.decay, volume: part.volume,
                                                                       metallic: IR::Tunes.said_metallic(part, event) }])
            end
            entries.map { |entry| @number_of.call(entry) }
          end

          # The two bytes a voice is written to play +frequency+ Hz.
          def pitch_bytes(kind, frequency)
            case kind
            when :square then words_le([ChipWrites.tone_length(frequency)])
            when :noise then words_le([ChipWrites.noise_length(frequency)])
            else
              block, number = ChipWrites.fm_pitch(frequency)
              [(block << 3) | (number >> 8), number & 0xFF]
            end
          end

          def append_wait(out, ticks)
            if ticks > LONGEST_WAIT
              raise LoweringError, "A song part waits more than #{LONGEST_WAIT} ticks between two notes. The Genesis song player counts " \
                                   "a wait in 15 bits. To fix this, put a note or a rest in the gap, or make the song shorter."
            end
            ticks < 0x80 ? out << ticks : out.concat([0x80 | (ticks >> 8), ticks & 0xFF])
          end

          def patch_bytes(instrument)
            heard = instrument.carriers.sum { |number| 1 << (number - 1) }
            operators = instrument.operators.flat_map do |operator|
              [(operator.detune << 4) | operator.multiple, operator.total_level, (operator.rate_scaling << 6) | operator.attack,
               (operator.amplitude_modulation ? 0x80 : 0) | operator.decay, operator.sustain_rate,
               (operator.sustain_level << 4) | operator.release, operator.ssg_eg]
            end
            [(instrument.feedback << 3) | instrument.algorithm, heard, instrument.lfo_speed || NO_LFO, *operators, ChipWrites.fm_speakers(instrument)]
          end

          def fm_instruments
            @songs.reject { |song| @effect_names.include?(song.name) }.flat_map do |song|
              song.voices.select { |part| IR::Tunes.part_kind(part) == :fm }.flat_map { |part| [part.fm, *part.events.filter_map { |event| event[2] }] }
            end
          end

          # [tick, step] for each stretch of the song's tempo (IR::Tunes.song_wake_steps).
          def tempo_stretches(song) = IR::Tunes.song_wake_steps(song, @wakes_a_second)

          # A tempo stretch's step as the table keeps it: the whole tick as 0 (WHOLE_TICK_STEP), and
          # anything outside one wake's tick as a build error, never cut to size.
          def stretch_step_word(song, step)
            return 0 if step == WHOLE_TICK_STEP
            return step if step.between?(1, WHOLE_TICK_STEP - 1)

            if step < 1
              slowest = (Rational(@wakes_a_second) / WHOLE_TICK_STEP).to_f.round(4)
              raise FieldTooBig, "The #{kind_of_song(song)} \"#{song.name}\" has a tempo that is too slow for the sound processor. " \
                                 "The slowest tempo is #{slowest} ticks a second at #{@wakes_a_second} wakes a second. Make the tempo faster."
            end

            raise_not_made_yet(song, "a tempo faster than one tick in a wake", "Give the song a tempo of no more than one tick in a wake.")
          end

          # Little-endian 16-bit words. A number that does not fit stops the build: the table's
          # fields are fixed in size, so it is never cut to size.
          def words_le(words)
            words.flat_map do |word|
              raise FieldTooBig, "The songs and sound effects of this game are together too big for the sound processor's table. Make some of them shorter, or use fewer of them." unless word.between?(0, 0xFFFF)

              [word & 0xFF, (word >> 8) & 0xFF]
            end
          end

          # The part of a song's notes the table does not carry yet, in plain words. A part's
          # +places+ are not here: they move an event only in a loop that keeps its fraction of a
          # frame (IR::Tunes.due_frame), which #refuse_not_made_yet! refuses on its own.
          def said_by(part)
            { fade: (part.fade unless IR::Tunes.part_kind(part) == :square), slide: (part.slide unless IR::Tunes.part_kind(part) == :square), vibrato: (part.vibrato unless IR::Tunes.part_kind(part) == :square), pan: part.pan, chip_envelope: part.chip_envelope,
              envelope: part.envelope, from_file: part.from_file,
              wave_from_file: part.wave_from_file }.find { |_, value| !value.nil? }&.first
          end

          def refuse_not_made_yet!(song)
            raise_not_made_yet(song, "a game whose sound driver names no timer", "Name a timer with `sound_driver`.") unless @wakes_a_second
            raise_not_made_yet(song, "a song that keeps the fraction of a frame its loop has", "Leave out `exact_loop:`.") if IR::Tunes.exact_loop(song) || IR::Tunes.part_exact_loops?(song)
            if song.laid_in_ticks && song.tick_rates.size > Runtime::ClockPlayer::MOST_STRETCHES
              raise_not_made_yet(song, "a song with more than #{Runtime::ClockPlayer::MOST_STRETCHES} tempo changes", "Give the song fewer tempo changes.")
            end
            if fall_crosses_tempo_change?(song)
              raise_not_made_yet(song, "a note still falling where the tempo changes", "End the note or its fall before the change.")
            end
            raise_not_made_yet(song, "a song with more than #{MOST_PARTS} parts", "Remove the extra parts.") if song.voices.size > MOST_PARTS
            # The chip has one place a recording plays from, and a second recorded part would
            # start it again: the console's limit, not one yet to be made. (The build's own checks
            # stop such a song first.)
            if song.voices.count { |part| IR::Tunes.part_kind(part) == :recorded } > 1
              raise LoweringError, "The song #{song.name.inspect} has more than one recorded part. " \
                                   "The Genesis plays one recording at a time. " \
                                   "To fix this, keep one part that plays a recording."
            end
            song.voices.each do |part|
              kind = IR::Tunes.part_kind(part)
              made = %i[square noise fm].include?(kind) || (kind == :recorded && !@effect_names.include?(song.name))
              raise_not_made_yet(song, "a #{kind} part", "Use square, noise or FM parts.") unless made
              said = said_by(part)
              raise_not_made_yet(song, "a part that sets its #{said.to_s.tr('_', ' ')}", "Leave it out of the part.") if said
              own = part.events.find { |event| event_sets_more?(event, kind) }
              raise_not_made_yet(song, "a note that sets more than its pitch, volume and instrument", "Leave the extra settings out of the notes.") if own
              slides_and_swells = follows_level? && part.events.any? do |event|
                IR::Tunes.said_fade(part, event)&.swells_by_itself? && Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event))
              end
              raise_not_made_yet(song, "a note that swells and slides in a game that sets `music_volume`", "Leave the swell or the slide out.") if slides_and_swells
              refuse_effect_part!(song, part, kind) if @effect_names.include?(song.name)
              refuse_slide_beside_effects!(song, part, kind) unless @effect_names.empty? || @effect_names.include?(song.name)
            end
          end

          # A song's slide is one record for the whole player, which a sound effect on its voice
          # would have to share.
          def refuse_slide_beside_effects!(song, part, _kind)
            return unless part.events.any? { |event| Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event)) }

            raise_not_made_yet(song, "a note that slides, in a game with sound effects", "Leave the slide out of the song, or the sound effects out of the game.")
          end

          # What a sound effect's part may not do on the Z80 yet: a fall, a fade or a slide of its
          # notes (the falls and fades step on the song's ticks, and the slide is one record for the
          # whole player), a drum that fades, or any part in a game that sets the music volume (an
          # effect's notes are not under it).
          def refuse_effect_part!(song, part, kind)
            raise_not_made_yet(song, "a part in a game that sets `music_volume`", "Take `music_volume` out of the game.") if follows_level?
            said = part.events.filter_map do |event|
              next "falls" if IR::Tunes.said_fall(event)
              next "fades" if said_fade_stepping(part, kind, event)

              "slides" if Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event))
            end.first
            said ||= "fades" if kind == :noise && part_start_patch(part).positive?
            raise_not_made_yet(song, "a part whose notes #{said}", "Leave the #{said.delete_suffix('s')} out of the sound effect.") if said
          end

          # Whether +event+ names anything past its frame, pitch, volume and (on an FM part)
          # instrument.
          def event_sets_more?(event, kind)
            event.each_with_index.any? { |slot, at| !slot.nil? && ((at > 3 && at != Audio::Music::Part::FALL_SLOT && !(at == Audio::Music::Part::GLIDE_SLOT && kind == :recorded) && at != Audio::Music::Part::DUTY_SLOT && !(at == Audio::Music::Part::FADE_SLOT && kind == :square) && !(at == Audio::Music::Part::SLIDE_SLOT && kind == :square) && !(at == Audio::Music::Part::VIBRATO_SLOT && kind == :square)) || (at == 2 && kind != :fm)) }
          end

          def raise_not_made_yet(song, what, fix)
            raise Lowering::NotMadeYet.new("The #{@effect_names.include?(song.name) ? 'sound effect' : 'song'} #{song.name.inspect} has #{what}. The Genesis song player on the sound processor " \
                                           "does not make that yet. To fix this, #{fix.sub(/\A./, &:downcase)}", part: what)
          end
        end
      end
    end
  end
end
