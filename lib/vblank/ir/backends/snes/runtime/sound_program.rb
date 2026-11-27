# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # The sound program: the songs walked on the sound unit's own processor, as the console's own
          # games did it. Their drivers ran on the SPC700 and heard the game only through the four
          # mailboxes (the SNESdev wiki, "Audio drivers"; fullsnes, "SNES APU Main CPU Communication
          # Port"). For a game that plays on it (Lowering::Sound.sound_program?), the console's
          # processor keeps only what the pass asked for, and the songs (CompactSongs) are in the
          # sound unit's memory beside the recordings.
          #
          # ### The frame mark
          #
          # The interpreter's player moves on once at every vertical blank (Reference::Player#blank_wake),
          # and picks up what the pass that ended there asked for. So the pass's requests are kept here
          # (WANTED, STOPS) and copied, as the pass ends and before it waits, into the one word the
          # blank's interrupt sends (PUBLISHED): the song asked for in its low byte, and in its high byte
          # a count of the passes that stopped the music. The interrupt then sends it to the sound unit
          # as a command of its own (FRAME_MARK), the requests first and then the mark itself, which the
          # program answers at once and then wakes on: it starts or stops the song as asked, and walks
          # every part a frame (#emit_player). A pass that takes several frames sends the same word at
          # each blank inside it, so the song plays on through the pass, a note at its own frame.
          #
          # The high byte holds two counts and a bit: in its low four bits the passes that stopped the
          # music, in the next three the passes that held or let go of it (`hold_music`), and in its top
          # bit whether the last of those held it. The program acts on a count that has moved since the
          # mark before, so a word sent again at each blank of a long pass changes nothing more. A count
          # moves by one a pass, and a mark comes at every blank, so it never laps itself between two.
          #
          # ### One command at a time
          #
          # The game's own commands (a DSP write, Sound's rt_sound_write) use the same mailboxes, so the
          # interrupt must never write into them while one is being set out. A write marks itself BUSY;
          # an interrupt that finds it so leaves its mark OWED, and the write sends it as it finishes.
          #
          # ### The music volume
          #
          # In a game that sets it (SNES::Music.follows_level?), the level the pass left goes with the
          # mark (PUBLISHED_LEVEL), the command LEVEL_MARK with the level in its low five bits, and the
          # program plays the music at it as the interpreter does (Reference::Player#apply_music_volume,
          # #record_note_volume): each note and rest at its written volume times the level over
          # FULL_LEVEL, and at a new level every note held on a square or the wave voice again, in the
          # parts' order (every part's first time round starts with an event at its song's first frame,
          # a rest if nothing else, IR::Tunes.loop_passes, so that is the order they first held a note
          # in). A square note's level is in its volume registers; the wave
          # voice's is in its waveform, so a new level changes its source to the waveform recorded at
          # that loudness. Each part's loudness table (CompactSongs) says what a volume writes. A drum
          # hit takes the level as it is struck and rings out by itself, so a new level leaves it.
          #
          # ### What is logged, for a reader
          #
          # The program writes what it played into a ring of its own (LOG_AT), an entry of five bytes:
          # its count of wakes, two bytes, then what, its row and its level. The count is whole, not its
          # low byte, because a reader places an entry after a long silence by it, and a byte would wrap
          # in four seconds.
          #
          # What is a part's number for a note (NOTE_HIGH_ROW set for a row past 255), the part's number
          # and RESTED for a rest, the part's number and RELEVELED for a held note given a new music
          # volume, STARTED for a song started (the row is its number) and STOPPED for one silenced. A
          # note's or rest's level is its volume register's; in a game that sets the music volume, its
          # written volume in the high four bits and the volume heard in the low four, and a
          # RELEVELED entry's level is the volume heard. The
          # console's own sound log (Sound's rt_sound_log) keeps beside each entry how many marks had
          # gone (LOG_MARKS), and beside each pass's count the marks at its end (MARKS_BY_PASS), so a
          # reader puts the two logs in the interpreter's order (HeadlessRun#merged_sound_entries).
          module SoundProgram
            WANTED = "rt spc wanted"                   # The song the pass asked for, by its number; nought for none
            STOPS = "rt spc stops"                     # Stops asked for, counted
            STOPS_PUBLISHED = "rt spc stops published" # The stops counted as last published
            HELD_WANTED = "rt spc held wanted"         # $8000 where the last hold_music held the tune, else nought
            HOLDS = "rt spc holds"                     # Holds and lets go asked for, counted
            HOLDS_PUBLISHED = "rt spc holds published" # The holds counted as last published
            PUBLISHING = "rt spc publishing"           # A word rt_spc_publish works in
            PUBLISHED = "rt spc published"             # What the next blank's mark sends
            PUBLISHED_LEVEL = "rt spc published level" # The music volume the next mark sends, in a game that sets it
            MARKS = "rt spc marks"                     # Marks sent, counted
            BUSY = "rt spc busy"                       # 1 while a command of the game's is set out in the mailboxes
            OWED = "rt spc owed"                       # Blanks that came while BUSY, their marks not sent yet
            LOG_MARKS = "rt spc log marks"             # Marks sent as each sound log entry was written
            MARKS_BY_PASS = "rt spc marks by pass"     # Marks sent as each pass's wait ended

            # The command the blank's mark is, beside Sound's; in a game that sets the music volume,
            # LEVEL_MARK with the level in its low five bits.
            FRAME_MARK = 15
            LEVEL_MARK = 0x80
            LEVEL_BITS = 0x1F

            # The published word's high byte (the frame mark, above): the passes that stopped the music,
            # the passes that held or let go of it, and whether the last held it.
            STOPS_FIELD = 0x0F00
            HOLDS_FIELD = 0x7000
            HELD_BIT = 0x8000

            # The program's place in its direct page, after Sound's.
            PLAYING = 0x10
            STOPS_SEEN = 0x11
            ASKED_SONG = 0x12
            ASKED_STOPS = 0x13
            WAKES = 0x14
            WAKES_DONE = 0x16
            LOGGED = 0x18
            PART_COUNT = 0x1A
            PART = 0x1B
            WORK = 0x1C
            READ_AT = 0x1E
            ROW = 0x20
            LOG_WHAT = 0x22
            LOG_ROW = 0x23
            LOG_LEVEL = 0x24
            LOG_PLACE = 0x26
            BITS = 0x28
            SONG_VOICES = 0x29 # The voices the song playing's parts play on, a bit each
            HELD = 0x2A        # Nought, or HELD_BIT's high byte where the song is held
            HOLDS_SEEN = 0x2B  # The holds field of the last mark acted on
            # In a game that sets the music volume ("The music volume", below): where the loudness
            # table of the part being played is, the level its notes sounding were set at (its
            # FULL_LEVEL bit turned over, so nought is full), the level the last mark asked for, and
            # what a note writes to its volume registers and its source.
            LOUDNESS_AT = 0x2C
            LEVEL_NOW = 0x2E
            ASKED_LEVEL = 0x2F
            VOLUME_NOW = 0x30
            SOURCE_NOW = 0x31
            # Each part's place: where its stream reads next, the frames before its next event, its
            # volume register's level, its voice, whether it has stopped, and a noise part's ADSR2;
            # in a game that sets the music volume, the written volume of the note it holds (nought
            # for a rest or none), the volume its wave or noise notes are written at, and where its
            # loudness table is.
            PARTS = 0x34
            PART_BYTES = 12
            STREAM = 0
            LEFT = 2
            LEVEL = 4
            VOICE = 5
            STOPPED_PART = 6
            ENVELOPE_SET = 7
            WRITTEN = 8
            OWN_VOLUME = 9
            LOUDNESS_TABLE = 10

            # The program's log, the last LOG_ENTRIES of it, below the end of what is sent
            # (Sound::MEMORY_END), so nothing sent there is written over.
            LOG_ENTRIES = 128
            ENTRY_BYTES = 5
            LOG_AT = Sound::MEMORY_END - (LOG_ENTRIES * ENTRY_BYTES)

            NOTE_HIGH_ROW = 0x20
            RESTED = 0x40
            RELEVELED = 0x80
            STARTED = 0xFE
            STOPPED = 0xFF

            module_function

            def reserve(memory, follows_level: false)
              [WANTED, STOPS, STOPS_PUBLISHED, HELD_WANTED, HOLDS, HOLDS_PUBLISHED, PUBLISHING, PUBLISHED, MARKS, BUSY,
               OWED].each { |name| memory.reserve(name, 2) }
              memory.reserve(PUBLISHED_LEVEL, 2) if follows_level
              memory.reserve_table(LOG_MARKS, Sound::LOG_LENGTH * 2)
              memory.reserve_table(MARKS_BY_PASS, Frame::STEPS_KEPT * 2)
            end

            # The console's side: rt_spc_play (song R0 asked for), rt_spc_stop, rt_spc_publish (the
            # pass's requests made the next mark's, as the pass ends), and rt_spc_frame_mark, the blank's
            # interrupt's (a subroutine, A 16 bits wide). +level_at+ is where a game that sets the music
            # volume keeps it (IR::Tunes::LEVEL), which rt_spc_publish publishes beside the requests.
            def emit(asm, memory, level_at: nil)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_play")
              asm.lda(asm.direct(Sound::R0))
              asm.sta(at.call(WANTED))
              asm.rtl
              asm.label("rt_spc_stop")
              asm.stz(at.call(WANTED))
              asm.inc(at.call(STOPS))
              asm.rtl
              asm.label("rt_spc_hold")
              asm.lda(HELD_BIT)
              asm.sta(at.call(HELD_WANTED))
              asm.inc(at.call(HOLDS))
              asm.rtl
              asm.label("rt_spc_release")
              asm.stz(at.call(HELD_WANTED))
              asm.inc(at.call(HOLDS))
              asm.rtl

              emit_publish(asm, memory, level_at)
              emit_frame_mark(asm, memory)
            end

            # rt_spc_publish: the pass's requests made the word the next mark sends, and in a game that
            # sets the music volume, the level beside it.
            def emit_publish(asm, memory, level_at)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_publish")
              asm.lda(at.call(PUBLISHED))
              asm.and_a(0xFF00)
              asm.tay
              emit_count_published(asm, at, STOPS, STOPS_PUBLISHED, STOPS_FIELD, "rt_spc_publish_holds")
              asm.label("rt_spc_publish_holds")
              emit_count_published(asm, at, HOLDS, HOLDS_PUBLISHED, HOLDS_FIELD, "rt_spc_publish_song") do
                asm.and_a(~HELD_BIT & 0xFFFF)
                asm.ora(at.call(HELD_WANTED))
              end
              asm.label("rt_spc_publish_song")
              asm.tya
              asm.ora(at.call(WANTED))
              if level_at
                # The word and the level are two writes, and a blank between them would send the new
                # requests at the old level: the mailboxes are held from the blank's interrupt across
                # both, as around a command of the game's, and a mark it left owed goes as they end.
                asm.tax
                emit_busy(asm, memory)
                asm.stx(at.call(PUBLISHED))
                asm.lda(asm.abs(level_at))
                asm.sta(at.call(PUBLISHED_LEVEL))
                emit_free(asm, memory, "rt_spc_publish_free")
              else
                asm.sta(at.call(PUBLISHED)) # one write, so no blank finds it half made
              end
              asm.rtl
            end

            # rt_spc_frame_mark, the blank's interrupt's: the mark sent, or left owed while the mailboxes
            # are held. No mark before the blank that ends the first pass, frame 1 (Frame::SETTING_UP is
            # set just before it): the interpreter's first wake is there (Reference::Player#blank_wake at
            # V(1)).
            def emit_frame_mark(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_frame_mark")
              asm.lda(at.call(Frame::SETTING_UP))
              asm.beq("rt_spc_frame_mark_done")
              asm.lda(at.call(Sound::LIVE))
              asm.beq("rt_spc_frame_mark_done")
              asm.lda(at.call(BUSY))
              asm.beq("rt_spc_frame_mark_send")
              asm.inc(at.call(OWED))
              asm.label("rt_spc_frame_mark_done")
              asm.rts
              asm.label("rt_spc_frame_mark_send")
              emit_mark_sent(asm, memory, "rt_spc_mark")
              asm.rts
            end

            # In rt_spc_publish, Y the published word's high byte: where +count+ has moved since it was last
            # published, its field (+field+, a mask of the word) one more, wrapping inside the field, and
            # the block given the word in A to change the rest. +done+ is the label after.
            def emit_count_published(asm, at, count, published, field, done)
              asm.lda(at.call(count))
              asm.cmp(at.call(published))
              asm.beq(done)
              asm.sta(at.call(published))
              asm.tya
              asm.clc
              asm.adc(field & -field) # the field's lowest bit
              asm.and_a(field)
              asm.sta(at.call(PUBLISHING))
              asm.tya
              asm.and_a(~field & 0xFF00)
              asm.ora(at.call(PUBLISHING))
              yield if block_given?
              asm.tay
            end

            # The mark sent, A 16 bits wide before and after: once the command before has been answered
            # (Sound::PATIENCE looks, the program answering a mark as soon as it has read it), the
            # published word in mailboxes 2 and 3, FRAME_MARK in mailbox 1, and the next number in
            # mailbox 0. A mark the program never answers in time is lost, and that blank's wake with it.
            def emit_mark_sent(asm, memory, named)
              h = Console::SNESHardware
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.sep(0x20)
              asm.ldx(Sound::PATIENCE)
              asm.label("#{named}_wait")
              asm.lda(asm.abs(h::APUIO0))
              asm.cmp(at.call(Sound::SENT))
              asm.beq("#{named}_send")
              asm.dex
              asm.bne("#{named}_wait")
              asm.rep(0x20)
              asm.bra("#{named}_sent")
              asm.label("#{named}_send")
              asm.widths(a16: false, xy16: true)
              asm.lda(at.call(PUBLISHED))
              asm.sta(asm.abs(h::APUIO2))
              asm.lda(at.call(PUBLISHED, 1))
              asm.sta(asm.abs(h::APUIO3))
              if memory.reserved?(PUBLISHED_LEVEL)
                asm.lda(at.call(PUBLISHED_LEVEL))
                asm.ora(LEVEL_MARK)
              else
                asm.lda(FRAME_MARK)
              end
              asm.sta(asm.abs(h::APUIO1))
              asm.lda(at.call(Sound::SENT))
              asm.inc
              asm.sta(at.call(Sound::SENT))
              asm.sta(asm.abs(h::APUIO0))
              asm.rep(0x20)
              asm.inc(at.call(MARKS))
              asm.label("#{named}_sent")
            end

            # Around a command of the game's (Sound#emit_write), the mailboxes held from the blank's
            # interrupt: BUSY set before it, and after it every mark a blank left OWED sent, until none
            # is, BUSY clear and looked at once more (a blank between the two sends its own).
            #
            # Each mark sent takes one off OWED with a single DEC, which the interrupt cannot come
            # inside: a blank coming while the mark goes out adds its own to OWED, and the loop sends
            # that too. Clearing OWED instead would lose a mark the interrupt added between the read
            # and the clear, and the sound unit would stay a frame behind from then on.
            def emit_busy(asm, memory)
              asm.inc(asm.abs(memory[BUSY]))
            end

            #
            # +named+ starts the labels, one for each place the mailboxes are held from.
            def emit_free(asm, memory, named = "rt_spc_free")
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("#{named}_owed")
              asm.lda(at.call(OWED))
              asm.beq("#{named}_none_owed")
              emit_mark_sent(asm, memory, "#{named}_mark")
              asm.dec(at.call(OWED))
              asm.bra("#{named}_owed")
              asm.label("#{named}_none_owed")
              asm.stz(at.call(BUSY))
              asm.lda(at.call(OWED))
              asm.beq("#{named}_done")
              asm.inc(at.call(BUSY))
              asm.bra("#{named}_owed")
              asm.label("#{named}_done")
            end

            # The sound unit's side, in its program (Sound#driver): the wake on a FRAME_MARK. The song
            # table starts at +songs_at+ and the pitch table at +rows_at+ (CompactSongs#bytes_at).
            #
            # Its steps are Reference::Player#blank_wake's for a song of square parts: the song asked for
            # taken up (#switch_to_wanted_song: the one playing silenced, logged, and the new one from its
            # first frame), then each part's event on this frame played (#play_song_frame) and the frame
            # counted. A part waits its event's frames before the next (CompactSongs, "Times").
            def emit_player(spc, songs_at:, rows_at:, levels: false)
              ports = Sound::PORTS
              emit_wake(spc, ports, levels)
              emit_switch(spc, songs_at, levels)
              emit_part_walk(spc, rows_at, levels)
              emit_log_routine(spc)
              emit_level_routines(spc) if levels
              spc.label("player_voice_bits")
              spc.data_bytes((0...8).map { |voice| 1 << voice })
            end

            def emit_wake(spc, ports, levels)
              spc.instance_eval do
                label "frame_command"
                if levels
                  cmp :a, imm(LEVEL_MARK)
                  bcs "frame_level"
                end
                cmp :a, imm(FRAME_MARK)
                beq "frame"
                jmp "answer"
                if levels
                  label "frame_level"
                  and_ :a, imm(LEVEL_BITS)
                  mov direct(ASKED_LEVEL), :a
                end
                label "frame"
                mov direct(ASKED_SONG), direct(ports[2])
                mov direct(ASKED_STOPS), direct(ports[3])
                mov :a, direct(Sound::LAST_ANSWERED) # answered: the console can set out its next
                mov direct(ports[0]), :a
                incw direct(WAKES)
                mov :a, direct(ASKED_STOPS) # a hold asked: Reference::Player#hold, before the song is caught up with
                and_ :a, imm((HOLDS_FIELD | HELD_BIT) >> 8)
                cmp :a, direct(HOLDS_SEEN)
                beq "frame_held_seen"
                mov direct(HOLDS_SEEN), :a
                and_ :a, imm(HELD_BIT >> 8)
                mov direct(HELD), :a
                label "frame_held_seen"
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                cmp :a, direct(STOPS_SEEN)
                bne "frame_switch"
                mov :a, direct(ASKED_SONG)
                cmp :a, direct(PLAYING)
                bne "frame_switch"
                jmp "frame_walk"
              end
            end

            def emit_switch(spc, songs_at, levels)
              dsp = DSPWrites
              spc.instance_eval do
                label "frame_switch"
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                mov direct(STOPS_SEEN), :a
                mov direct(HELD), imm(0) # whatever changes the tune lets it go
                mov :a, direct(PLAYING)
                beq "frame_start"
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF) # the voices the song's parts play on let go
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(SONG_VOICES)
                mov direct(Sound::DSP_DATA), :a
                mov direct(LOG_LEVEL), imm(0)
                mov :y, direct(PLAYING)
                mov :a, imm(STOPPED)
                call "player_log"
                label "frame_start"
                mov direct(PART_COUNT), imm(0)
                mov direct(PLAYING), direct(ASKED_SONG)
                mov :a, direct(PLAYING)
                bne "frame_set_up"
                jmp "frame_done"
                label "frame_set_up"
                mov direct(LOG_LEVEL), imm(0)
                mov :y, :a
                mov :a, imm(STARTED)
                call "player_log"
                mov :a, direct(PLAYING) # the song's part table
                dec :a
                asl :a
                mov :y, :a
                mov :a, abs_y(songs_at + 1)
                mov direct(WORK), :a
                mov :a, abs_y(songs_at + 2)
                mov direct(WORK + 1), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(WORK)
                mov direct(PART_COUNT), :a
                mov direct(SONG_VOICES), imm(0)
                mov :x, imm(PARTS)
                mov direct(PART), imm(0)
                label "frame_set_up_part"
                mov :a, direct(PART)
                cmp :a, direct(PART_COUNT)
                beq "frame_walk"
                inc :y
                mov :a, direct_ind_y(WORK)
                mov direct_x(STREAM), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                mov direct_x(STREAM + 1), :a
                inc :y
                mov :a, direct_ind_y(WORK) # the channel, from 1: its voice is one less (DSPWrites::CHANNEL_VOICES)
                dec :a
                mov direct_x(VOICE), :a
                push :y
                mov :y, :a
                mov :a, abs_y("player_voice_bits")
                or_ :a, direct(SONG_VOICES)
                mov direct(SONG_VOICES), :a
                pop :y
                if levels # the part's own volume and loudness table, and no note held yet
                  inc :y
                  mov :a, direct_ind_y(WORK)
                  mov direct_x(OWN_VOLUME), :a
                  inc :y
                  mov :a, direct_ind_y(WORK)
                  mov direct_x(LOUDNESS_TABLE), :a
                  inc :y
                  mov :a, direct_ind_y(WORK)
                  mov direct_x(LOUDNESS_TABLE + 1), :a
                end
                mov :a, imm(0)
                mov direct_x(LEVEL), :a
                mov direct_x(STOPPED_PART), :a
                mov direct_x(WRITTEN), :a if levels
                push :y
                call "player_read_wait"
                pop :y
                mov :a, :x
                clrc
                adc :a, imm(PART_BYTES)
                mov :x, :a
                inc direct(PART)
                bra "frame_set_up_part"
              end
            end

            def emit_part_walk(spc, rows_at, levels)
              full = IR::Tunes::FULL_LEVEL
              spc.instance_eval do
                label "frame_walk"
                if levels # a new level reaches the notes held, a held song's too (Reference::Player#apply_music_volume)
                  mov :a, direct(ASKED_LEVEL)
                  eor :a, imm(full)
                  cmp :a, direct(LEVEL_NOW)
                  beq "frame_level_kept"
                  mov direct(LEVEL_NOW), :a
                  mov :x, imm(PARTS)
                  mov direct(PART), imm(0)
                  label "frame_relevel_part"
                  mov :a, direct(PART)
                  cmp :a, direct(PART_COUNT)
                  beq "frame_level_kept"
                  call "player_relevel"
                  mov :a, :x
                  clrc
                  adc :a, imm(PART_BYTES)
                  mov :x, :a
                  inc direct(PART)
                  bra "frame_relevel_part"
                  label "frame_level_kept"
                end
                mov :a, direct(HELD) # a held song's frame stands still, and none of its notes start
                bne "frame_done"
                mov :x, imm(PARTS)
                mov direct(PART), imm(0)
                label "frame_walk_part"
                mov :a, direct(PART)
                cmp :a, direct(PART_COUNT)
                beq "frame_done"
                call "player_part"
                mov :a, :x
                clrc
                adc :a, imm(PART_BYTES)
                mov :x, :a
                inc direct(PART)
                bra "frame_walk_part"
                label "frame_done"
                incw direct(WAKES_DONE)
                jmp "wait"
              end
              emit_part(spc, rows_at, levels)
              emit_noise_note(spc, levels)
              emit_reads(spc)
            end

            # One part's frame, X its place: its event played where its wait has run out, and the frame
            # counted off.
            def emit_part(spc, rows_at, levels)
              compact = CompactSongs
              dsp = DSPWrites
              spc.instance_eval do
                label "player_part"
                mov :a, direct_x(STOPPED_PART)
                beq "player_part_on"
                ret
                label "player_part_on"
                mov :a, direct_x(LEFT)
                or_ :a, direct_x(LEFT + 1)
                beq "player_event"
                jmp "player_count"
                label "player_event"
                call "player_read"
                cmp :a, imm(compact::VOLUME)
                bne "player_not_volume"
                call "player_read"
                mov direct_x(LEVEL), :a
                bra "player_event"
                label "player_not_volume"
                cmp :a, imm(compact::ENVELOPE)
                bne "player_not_envelope"
                call "player_read"
                mov direct_x(ENVELOPE_SET), :a
                bra "player_event"
                label "player_not_envelope"
                cmp :a, imm(compact::PAN)
                bne "player_not_pan"
                call "player_read"
                call "player_read"
                bra "player_event"
                label "player_not_pan"
                cmp :a, imm(compact::LOOP)
                bne "player_not_loop"
                call "player_read"
                push :a
                call "player_read"
                mov direct_x(STREAM + 1), :a
                pop :a
                mov direct_x(STREAM), :a
                bra "player_event"
                label "player_not_loop"
                cmp :a, imm(compact::STOP)
                bne "player_not_stop"
                mov :a, imm(1)
                mov direct_x(STOPPED_PART), :a
                ret
                label "player_not_stop"
                cmp :a, imm(compact::REST)
                bne "player_note"
                mov :y, direct_x(VOICE) # a rest lets the voice go
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                if levels # logged at its written volume, and heard at nought
                  call "player_written"
                  xcn :a
                  mov direct(LOG_LEVEL), :a
                  mov :a, imm(0)
                  mov direct_x(WRITTEN), :a
                  call "player_table_value"
                  call "player_loudness_write"
                else
                  mov :a, direct_x(LEVEL)
                  mov direct(LOG_LEVEL), :a
                end
                mov :a, direct(PART)
                or_ :a, imm(RESTED)
                mov :y, imm(0)
                call "player_log"
                jmp "player_wait"
                label "player_note"
                mov direct(ROW), :a
                mov direct(ROW + 1), imm(0)
                cmp :a, imm(compact::LONG_ROW)
                bne "player_row"
                call "player_read"
                clrc
                adc :a, imm(compact::ROW_LIMIT)
                mov direct(ROW), :a
                mov :a, imm(0)
                adc :a, imm(0)
                mov direct(ROW + 1), :a
                label "player_row"
                movw :ya, direct(ROW) # the row's place: three bytes a row
                addw :ya, direct(ROW)
                addw :ya, direct(ROW)
                mov direct(WORK), imm(rows_at & 0xFF)
                mov direct(WORK + 1), imm(rows_at >> 8)
                addw :ya, direct(WORK)
                movw direct(WORK), :ya
                call "player_note_loudness" if levels
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::NOISE_VOICE)
                bne "player_tone"
                call "player_noise"
                bra "player_key_on"
                label "player_tone"
                mov :a, direct_x(VOICE) # the voice's registers, as DSPWrites.song_note and .wave write them
                xcn :a
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL))
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, (levels ? direct(SOURCE_NOW) : direct_ind_y(WORK))
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), imm(dsp::ADSR_OFF)
                inc direct(Sound::DSP_ADDRESS)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), imm(dsp::FIXED_TOP)
                label "player_key_on"
                mov :y, direct_x(VOICE) # key-off's bit cleared, then key-on (DSPWrites.key_on)
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                eor :a, imm(0xFF)
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                and_ :a, direct(Sound::DSP_DATA)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_ON)
                mov direct(Sound::DSP_DATA), direct(BITS)
                unless levels # player_note_loudness set it
                  mov :a, direct_x(LEVEL)
                  mov direct(LOG_LEVEL), :a
                end
                mov :a, direct(ROW + 1)
                beq "player_note_logged_low"
                mov :a, imm(NOTE_HIGH_ROW)
                label "player_note_logged_low"
                or_ :a, direct(PART)
                mov :y, direct(ROW)
                call "player_log"
                label "player_wait"
                call "player_read_wait"
                label "player_count"
                mov :a, direct_x(LEFT)
                setc
                sbc :a, imm(1)
                mov direct_x(LEFT), :a
                mov :a, direct_x(LEFT + 1)
                sbc :a, imm(0)
                mov direct_x(LEFT + 1), :a
                ret
              end
            end

            # player_noise: a noise part's hit, X its place and WORK its row, as DSPWrites.noise writes it
            # but for the key-on: the volume registers, then the generator at the row's clock (a row of
            # CompactSongs::GENERATOR_ROW) or the metallic recording at the row's pitch, and the fade.
            # FLG's low five bits are the generator's clock and the rest are left as they are, and NON
            # switches the noise voice to the generator or back to its recording (fullsnes, "SNES APU
            # DSP Noise").
            def emit_noise_note(spc, levels)
              dsp = DSPWrites
              base = dsp::NOISE_VOICE << 4
              spc.instance_eval do
                label "player_noise"
                mov direct(Sound::DSP_ADDRESS), imm(base + dsp::VOLUME_LEFT)
                mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL))
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                mov :y, imm(1)
                mov :a, direct_ind_y(WORK)
                bmi "player_noise_generator"
                dec :y # a rattle: the row's pitch and recording, and the voice off the generator
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::NOISE_ON)
                mov direct(Sound::DSP_DATA), imm(0)
                bra "player_noise_envelope"
                label "player_noise_generator"
                inc direct(Sound::DSP_ADDRESS) # the looping recording beside the generator, at $1000
                mov direct(Sound::DSP_DATA), imm(0)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), imm(dsp::PITCH_ONE >> 8)
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::FLAGS)
                mov :a, direct(Sound::DSP_DATA)
                and_ :a, imm(dsp::SWITCHES)
                mov direct(BITS), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(WORK)
                and_ :a, imm(dsp::NOISE_CLOCK)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::NOISE_ON)
                mov direct(Sound::DSP_DATA), imm(1 << dsp::NOISE_VOICE)
                label "player_noise_envelope"
                mov direct(Sound::DSP_ADDRESS), imm(base + dsp::ADSR1)
                mov direct(Sound::DSP_DATA), imm(dsp::ATTACK)
                inc direct(Sound::DSP_ADDRESS)
                mov :a, direct_x(ENVELOPE_SET)
                mov direct(Sound::DSP_DATA), :a
                ret
              end
            end

            # player_read: the next byte of the stream of the part whose place X is, in A, the stream
            # moved on; Y is lost. player_read_wait: a wait read into the part's LEFT.
            def emit_reads(spc)
              long = CompactSongs::LONG_WAIT
              spc.instance_eval do
                label "player_read"
                mov :a, direct_x(STREAM)
                mov direct(READ_AT), :a
                mov :a, direct_x(STREAM + 1)
                mov direct(READ_AT + 1), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(READ_AT)
                inc direct_x(STREAM)
                bne "player_read_done"
                inc direct_x(STREAM + 1)
                label "player_read_done"
                ret
                label "player_read_wait"
                call "player_read"
                cmp :a, imm(long)
                beq "player_read_long_wait"
                mov direct_x(LEFT), :a
                mov :a, imm(0)
                mov direct_x(LEFT + 1), :a
                ret
                label "player_read_long_wait"
                call "player_read"
                mov direct_x(LEFT), :a
                call "player_read"
                mov direct_x(LEFT + 1), :a
                ret
              end
            end

            # The music volume's routines, X a part's place ("The music volume", above):
            #
            # - player_written: A the written volume of the part's event, 0 to 15 (its volume register's
            #   level over DSPWrites::VOLUME_STEP on a square voice, the part's own on the wave or noise
            #   voice);
            # - player_scaled: A that volume at the level now (IR::Tunes.scaled_volume: multiplied, and
            #   four shifts down, since FULL_LEVEL is sixteen);
            # - player_table_value: A what the part's loudness table holds for the volume in A;
            # - player_loudness_write: that written to the voice, its volume registers or, on the wave
            #   voice, its source (DSPWrites.loudness_at);
            # - player_relevel: a held note given the level now, logged as RELEVELED (a rest, none, and
            #   a drum hit, which rings out by itself, are left alone: Reference::Player#apply_music_volume);
            # - player_note_loudness: the note about to be played at the level now, its written and its
            #   heard volume logged, and what it writes to its volume registers and its source.
            #
            # Y is lost by each; X is kept.
            def emit_level_routines(spc)
              dsp = DSPWrites
              full = IR::Tunes::FULL_LEVEL
              spc.instance_eval do
                label "player_written"
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::NOISE_VOICE)
                beq "player_written_own"
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_written_own"
                mov :a, direct_x(LEVEL)
                (dsp::VOLUME_STEP.bit_length - 1).times { lsr :a } # VOLUME_STEP steps of the register a volume
                ret
                label "player_written_own"
                mov :a, direct_x(OWN_VOLUME)
                ret

                label "player_scaled"
                mov :a, direct(LEVEL_NOW)
                eor :a, imm(full)
                mov :y, :a
                mov :a, direct_x(WRITTEN)
                mul :ya # at most 15 x 16, so all in A
                IR::Tunes::LEVEL_SHIFT.times { lsr :a }
                ret

                label "player_table_value"
                mov :y, :a
                mov :a, direct_x(LOUDNESS_TABLE)
                mov direct(LOUDNESS_AT), :a
                mov :a, direct_x(LOUDNESS_TABLE + 1)
                mov direct(LOUDNESS_AT + 1), :a
                mov :a, direct_ind_y(LOUDNESS_AT)
                ret

                label "player_loudness_write"
                push :a
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_loudness_source"
                xcn :a
                mov direct(Sound::DSP_ADDRESS), :a
                pop :a
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                ret
                label "player_loudness_source"
                xcn :a
                or_ :a, imm(dsp::SOURCE)
                mov direct(Sound::DSP_ADDRESS), :a
                pop :a
                mov direct(Sound::DSP_DATA), :a
                ret

                label "player_relevel"
                mov :a, direct_x(WRITTEN)
                bne "player_relevel_held"
                ret
                label "player_relevel_held"
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::NOISE_VOICE)
                bne "player_relevel_on"
                ret
                label "player_relevel_on"
                call "player_scaled"
                mov direct(LOG_LEVEL), :a
                call "player_table_value"
                call "player_loudness_write"
                mov :a, direct(PART)
                or_ :a, imm(RELEVELED)
                mov :y, imm(0)
                call "player_log"
                ret

                label "player_note_loudness"
                call "player_written"
                mov direct_x(WRITTEN), :a
                xcn :a
                mov direct(LOG_LEVEL), :a
                call "player_scaled"
                or_ :a, direct(LOG_LEVEL)
                mov direct(LOG_LEVEL), :a
                and_ :a, imm(0x0F)
                call "player_table_value"
                push :a
                mov :a, direct_x(LEVEL)
                mov direct(VOLUME_NOW), :a
                mov :y, imm(2)
                mov :a, direct_ind_y(WORK)
                mov direct(SOURCE_NOW), :a
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_note_loudness_wave"
                pop :a
                mov direct(VOLUME_NOW), :a
                ret
                label "player_note_loudness_wave"
                pop :a
                mov direct(SOURCE_NOW), :a
                ret
              end
            end

            # player_log: an entry into the ring, A what and Y its row, LOG_LEVEL its level. X is kept.
            def emit_log_routine(spc)
              spc.instance_eval do
                label "player_log"
                mov direct(LOG_WHAT), :a
                mov direct(LOG_ROW), :y
                mov :a, direct(LOGGED)
                and_ :a, imm(LOG_ENTRIES - 1)
                mov :y, imm(ENTRY_BYTES)
                mul :ya
                mov direct(LOG_PLACE), imm(LOG_AT & 0xFF)
                mov direct(LOG_PLACE + 1), imm(LOG_AT >> 8)
                addw :ya, direct(LOG_PLACE)
                movw direct(LOG_PLACE), :ya
                mov :y, imm(0)
                mov :a, direct(WAKES)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(WAKES + 1)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(LOG_WHAT)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(LOG_ROW)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(LOG_LEVEL)
                mov direct_ind_y(LOG_PLACE), :a
                incw direct(LOGGED)
                ret
              end
            end
          end
        end
      end
    end
  end
end
