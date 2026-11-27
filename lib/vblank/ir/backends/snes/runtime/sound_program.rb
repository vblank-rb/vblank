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
          # ### Sound effects
          #
          # The pass's effects are kept here too (EFFECT_QUEUE), each by its number in the order
          # declared, and published with the word (EFFECTS_PUBLISHED). The blank's interrupt sends each
          # as a command of its own (EFFECT_ASKED) before the mark, then empties the queue, so the marks
          # sent at the blanks inside a long pass send none, and the program decides each in the order
          # sent, against the state the last wake left, as the interpreter decides them as they are
          # asked for (Reference::Player#request_effect).
          #
          # The program keeps a record of each effect in its memory, after the songs (CompactSongs,
          # EffectPlan): whether it is asked for, sounding or cut off, its frame, and its parts' places.
          # At each wake it walks them highest rank first (IR::Tunes.effects_by_rank), the song's frame
          # in its place among them (Reference::Player#blank_wake), copying a sounding effect's parts
          # into the direct page to walk them and back. Every note, the song's and an effect's, takes
          # its voice first (player_claim, Reference::Player#claim_channel): a voice is held by a rank,
          # kept as its place among the game's ranks, and a note of a lower rank plays nothing, its part
          # moving on in time. An effect's end lets go of every voice it still holds, in the order the
          # voices were first taken, and the song's part there is heard again from its next note.
          #
          # ### What is logged, for a reader
          #
          # The program writes what it played into a ring of its own (LOG_AT), an entry of six bytes:
          # its count of wakes, two bytes, then what, its row, its level and whose it is (nought for
          # the song's, an effect's number in rank order and one for an effect's). The count is whole, not its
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
            # In a game with sound effects ("Sound effects", above): the effects the pass asked for,
            # by their number in the order declared, a word each; how many; and how many of them the
            # next mark sends first.
            EFFECT_QUEUE = "rt spc effect queue"
            EFFECTS_ASKED = "rt spc effects asked"
            EFFECTS_PUBLISHED = "rt spc effects published"
            EFFECT_PLACE = "rt spc effect place" # The queue's next entry to send, in bytes
            EFFECT_QUEUE_LENGTH = 16

            # The command an effect asked for is, its number in mailbox 2.
            EFFECT_ASKED = 7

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

            # In a game with sound effects ("Sound effects", above): the song's rank place, the rank
            # place of whoever holds each of the four voices (nought for nobody), the voices sound
            # effects hold, a bit each, and the voices in the order anybody first took them (which is
            # the order an effect's end gives them back in); in a game that sets the music volume, the
            # voices whose song notes a new level reaches, in the order they were first held, and which
            # song part is on each voice.
            TUNE_PLACE = 0x64
            HOLDERS = 0x65
            EFFECT_VOICES = 0x69
            CLAIM_ORDER = 0x6A
            CLAIM_COUNT = 0x6E
            HELD_ORDER = 0x6F
            HELD_COUNT = 0x73
            PART_OF_VOICE = 0x74
            # ...and while a wake walks them: whether the song's frame has been played, the effect
            # being walked (its number in rank order), the rank place its notes take voices at,
            # whether an effect's parts are walked, whether the event sounds, where its record is, how
            # long it lasts, its parts left to walk, a count the walks keep (the held notes', the
            # voices', the bytes copied), the voice taken, and who the log's entries are of (nought
            # for the song, an effect's number in rank order and one).
            SONG_DONE = 0x78
            EFFECT = 0x79
            RANK = 0x7A
            EFFECT_WALK = 0x7B
            SOUNDS = 0x7C
            EFFECT_AT = 0x7D
            TOTAL = 0x7F
            PARTS_LEFT = 0x81
            ORDER_AT = 0x82
            CLAIM_VOICE = 0x83
            LOG_WHO = 0x84
            # ...and deciding one asked for: its group, its priority's place, and its number.
            ASK_GROUP = 0x85
            ASK_PRIORITY = 0x86
            ASK_EFFECT = 0x87
            # The parts of the effect being walked, copied out of its record and back, laid out as a
            # song part's first EFFECT_PART_BYTES; then the effect of each group asked for last and not
            # refused, its number in rank order and one.
            EFFECT_WORK = 0x88
            SONG_PARTS = 4
            EFFECT_PART_BYTES = 8
            GROUP_LAST = EFFECT_WORK + (SONG_PARTS * EFFECT_PART_BYTES)
            GROUPS = 0xF0 - GROUP_LAST
            # An effect's record, in the sound unit's memory beside the songs (CompactSongs, EffectPlan):
            # its state and its frame, then a place for each part.
            EFFECT_STATE = 0
            EFFECT_FRAME = 1
            EFFECT_HEAD = 3
            STATE_ASKED = 0x01
            STATE_RUNNING = 0x02
            STATE_STOPPING = 0x04
            # The most effects, numbered in a byte with one for who the log's entries are of.
            MOST_EFFECTS = 0xFE

            # The program's log, the last LOG_ENTRIES of it, below the end of what is sent
            # (Sound::MEMORY_END), so nothing sent there is written over.
            LOG_ENTRIES = 128
            ENTRY_BYTES = 6
            LOG_AT = Sound::MEMORY_END - (LOG_ENTRIES * ENTRY_BYTES)

            NOTE_HIGH_ROW = 0x20
            RESTED = 0x40
            RELEVELED = 0x80
            STARTED = 0xFE
            STOPPED = 0xFF
            EFFECT_STARTED = 0xFD  # The row is the effect's number in rank order
            EFFECT_RELEASED = 0xFC # The row is that number, and the voice given back times 32

            module_function

            def reserve(memory, follows_level: false, effects: false)
              [WANTED, STOPS, STOPS_PUBLISHED, HELD_WANTED, HOLDS, HOLDS_PUBLISHED, PUBLISHING, PUBLISHED, MARKS, BUSY,
               OWED].each { |name| memory.reserve(name, 2) }
              memory.reserve(PUBLISHED_LEVEL, 2) if follows_level
              if effects
                [EFFECTS_ASKED, EFFECTS_PUBLISHED, EFFECT_PLACE].each { |name| memory.reserve(name, 2) }
                memory.reserve_table(EFFECT_QUEUE, EFFECT_QUEUE_LENGTH * 2)
              end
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
              emit_effect_asked(asm, memory) if memory.reserved?(EFFECT_QUEUE)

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
              effects = memory.reserved?(EFFECT_QUEUE)
              if level_at || effects
                # The word and the level (or the effects asked) are two writes, and a blank between
                # them would send the new requests at the old level, or without their effects: the
                # mailboxes are held from the blank's interrupt across both, as around a command of
                # the game's, and a mark it left owed goes as they end.
                asm.tax
                emit_busy(asm, memory)
                asm.stx(at.call(PUBLISHED))
                if level_at
                  asm.lda(asm.abs(level_at))
                  asm.sta(at.call(PUBLISHED_LEVEL))
                end
                if effects
                  asm.lda(at.call(EFFECTS_ASKED))
                  asm.sta(at.call(EFFECTS_PUBLISHED))
                end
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
              emit_effects_sent(asm, memory, named) if memory.reserved?(EFFECT_QUEUE)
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

            # rt_spc_effect: the effect number R0 of a list whose first effect, in the order declared, is
            # R1 and which holds R2 (EffectPlan#lists), queued for the next mark; a number naming none
            # of the list plays nothing (Reference::Player#request_effect). A queue already full drops
            # it, counted with the game's writes dropped (Sound::DROPPED).
            def emit_effect_asked(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_effect")
              asm.lda(asm.direct(Sound::R0 + 2))
              asm.bne("rt_spc_effect_none")
              asm.lda(asm.direct(Sound::R0))
              asm.cmp(asm.direct(Sound::R2))
              asm.bcs("rt_spc_effect_none")
              asm.clc
              asm.adc(asm.direct(Sound::R1))
              asm.tay
              asm.lda(at.call(EFFECTS_ASKED))
              asm.cmp(EFFECT_QUEUE_LENGTH)
              asm.bcs("rt_spc_effect_dropped")
              asm.asl
              asm.tax
              asm.tya
              asm.sta(memory.indexed(asm, EFFECT_QUEUE))
              asm.inc(at.call(EFFECTS_ASKED))
              asm.label("rt_spc_effect_none")
              asm.rtl
              asm.label("rt_spc_effect_dropped")
              asm.inc(at.call(Sound::DROPPED))
              asm.rtl
            end

            # Before a mark, A 16 bits wide before and after: each effect rt_spc_publish published sent
            # as a command of its own (EFFECT_ASKED), in the order asked, once the command before has
            # been answered, and the queue emptied. The program decides each as it comes, so the marks
            # of a long pass's blanks, which come before its end, send none.
            def emit_effects_sent(asm, memory, named)
              h = Console::SNESHardware
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.lda(at.call(EFFECTS_PUBLISHED))
              asm.beq("#{named}_effects_sent")
              asm.stz(at.call(EFFECT_PLACE))
              asm.label("#{named}_effect")
              asm.sep(0x20)
              asm.ldx(Sound::PATIENCE)
              asm.label("#{named}_effect_wait")
              asm.lda(asm.abs(h::APUIO0))
              asm.cmp(at.call(Sound::SENT))
              asm.beq("#{named}_effect_send")
              asm.dex
              asm.bne("#{named}_effect_wait")
              asm.rep(0x20)
              asm.inc(at.call(Sound::DROPPED))
              asm.bra("#{named}_effect_next")
              asm.label("#{named}_effect_send")
              asm.widths(a16: false, xy16: true)
              asm.ldx(at.call(EFFECT_PLACE))
              asm.lda(memory.indexed(asm, EFFECT_QUEUE))
              asm.sta(asm.abs(h::APUIO2))
              asm.lda(EFFECT_ASKED)
              asm.sta(asm.abs(h::APUIO1))
              asm.lda(at.call(Sound::SENT))
              asm.inc
              asm.sta(at.call(Sound::SENT))
              asm.sta(asm.abs(h::APUIO0))
              asm.rep(0x20)
              asm.label("#{named}_effect_next")
              asm.inc(at.call(EFFECT_PLACE))
              asm.inc(at.call(EFFECT_PLACE))
              asm.dec(at.call(EFFECTS_PUBLISHED))
              asm.bne("#{named}_effect")
              asm.stz(at.call(EFFECTS_ASKED))
              asm.label("#{named}_effects_sent")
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
              far = memory.reserved?(EFFECT_QUEUE) # the effects sent first make the mark too long for a short branch
              asm.label("#{named}_owed")
              asm.lda(at.call(OWED))
              far ? asm.branch_long(:beq, "#{named}_none_owed") : asm.beq("#{named}_none_owed")
              emit_mark_sent(asm, memory, "#{named}_mark")
              asm.dec(at.call(OWED))
              far ? asm.brl("#{named}_owed") : asm.bra("#{named}_owed")
              asm.label("#{named}_none_owed")
              asm.stz(at.call(BUSY))
              asm.lda(at.call(OWED))
              asm.beq("#{named}_done")
              asm.inc(at.call(BUSY))
              far ? asm.brl("#{named}_owed") : asm.bra("#{named}_owed")
              asm.label("#{named}_done")
            end

            # The sound unit's side, in its program (Sound#driver): the wake on a FRAME_MARK. The song
            # table starts at +songs_at+ and the pitch table at +rows_at+ (CompactSongs#bytes_at).
            #
            # Its steps are Reference::Player#blank_wake's for a song of square parts: the song asked for
            # taken up (#switch_to_wanted_song: the one playing silenced, logged, and the new one from its
            # first frame), then each part's event on this frame played (#play_song_frame) and the frame
            # counted. A part waits its event's frames before the next (CompactSongs, "Times").
            #
            # With +effects+ (an EffectPlan naming any), the sound effects too ("Sound effects", above).
            def emit_player(spc, songs_at:, rows_at:, levels: false, effects: nil, store: 0)
              ports = Sound::PORTS
              plan = effects unless effects.nil? || effects.effects.empty?
              emit_wake(spc, ports, levels, plan)
              emit_switch(spc, songs_at, levels, plan)
              emit_part_walk(spc, rows_at, levels, plan)
              emit_log_routine(spc)
              emit_level_routines(spc) if levels
              if plan
                emit_effect_asked_command(spc, ports)
                emit_effect_frame(spc, songs_at, levels)
                emit_claims(spc, levels)
                emit_effect_tables(spc, plan, store)
              end
              spc.label("player_voice_bits")
              spc.data_bytes((0...8).map { |voice| 1 << voice })
            end

            def emit_wake(spc, ports, levels, plan)
              spc.instance_eval do
                label "frame_command"
                if levels
                  cmp :a, imm(LEVEL_MARK)
                  bcs "frame_level"
                end
                cmp :a, imm(FRAME_MARK)
                beq "frame"
                if plan
                  cmp :a, imm(EFFECT_ASKED)
                  bne "frame_not_effect"
                  jmp "effect_asked"
                  label "frame_not_effect"
                end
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

            def emit_switch(spc, songs_at, levels, plan)
              dsp = DSPWrites
              spc.instance_eval do
                label "frame_switch"
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                mov direct(STOPS_SEEN), :a
                mov direct(HELD), imm(0) # whatever changes the tune lets it go
                mov :a, direct(PLAYING)
                beq "frame_start"
                if plan # the voices the song's parts play on let go, but those an effect holds (Reference::Player#silence_song)
                  mov :a, direct(EFFECT_VOICES)
                  eor :a, imm(0xFF)
                  and_ :a, direct(SONG_VOICES)
                  mov direct(BITS), :a
                  mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                  mov :a, direct(Sound::DSP_DATA)
                  or_ :a, direct(BITS)
                  mov direct(Sound::DSP_DATA), :a
                  (0...dsp::CHANNEL_VOICES.size).each do |voice|
                    bbs direct_bit(EFFECT_VOICES, voice), "frame_silence_kept_#{voice}"
                    mov direct(HOLDERS + voice), imm(0)
                    label "frame_silence_kept_#{voice}"
                  end
                  mov direct(HELD_COUNT), imm(0)
                else
                  mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF) # the voices the song's parts play on let go
                  mov :a, direct(Sound::DSP_DATA)
                  or_ :a, direct(SONG_VOICES)
                  mov direct(Sound::DSP_DATA), :a
                end
                mov direct(LOG_LEVEL), imm(0)
                mov :y, direct(PLAYING)
                mov :a, imm(STOPPED)
                call "player_log"
                label "frame_start"
                mov direct(PART_COUNT), imm(0)
                mov direct(PLAYING), direct(ASKED_SONG)
                mov direct(TUNE_PLACE), imm(0) if plan
                mov :a, direct(PLAYING)
                bne "frame_set_up"
                jmp(plan ? "frame_walk" : "frame_done")
                label "frame_set_up"
                if plan # the song's rank, as its place among the game's (EffectPlan)
                  dec :a
                  mov :y, :a
                  mov :a, abs_y("player_song_places")
                  mov direct(TUNE_PLACE), :a
                  mov :a, direct(PLAYING)
                end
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
                if plan && levels # which part is on the voice, for the new level
                  mov :a, direct(PART)
                  mov abs_y(PART_OF_VOICE), :a
                end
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

            def emit_part_walk(spc, rows_at, levels, plan)
              if plan
                emit_ranked_walk(spc, plan)
                spc.label("song_frame")
                emit_song_frame(spc, levels, plan, "song_frame_end")
                spc.label("song_frame_end")
                spc.ret
              else
                spc.label("frame_walk")
                emit_song_frame(spc, levels, nil, "frame_done")
                spc.label("frame_done")
                spc.incw(spc.direct(WAKES_DONE))
                spc.jmp("wait")
              end
              emit_part(spc, rows_at, levels, plan)
              emit_noise_note(spc, levels)
              emit_reads(spc)
            end

            # The wake's walk in a game with sound effects (Reference::Player#blank_wake): every effect,
            # highest rank first, and the song's frame before the first that does not outrank the tune,
            # or after them all.
            def emit_ranked_walk(spc, plan)
              count = plan.effects.size
              spc.instance_eval do
                label "frame_walk"
                mov direct(SONG_DONE), imm(0)
                mov direct(EFFECT), imm(0)
                label "frame_effect"
                mov :a, direct(EFFECT)
                cmp :a, imm(count)
                beq "frame_effects_done"
                call "effect_select"
                mov :a, direct(SONG_DONE)
                bne "frame_effect_now"
                mov :a, abs_y("player_effect_places")
                cmp :a, direct(TUNE_PLACE)
                beq "frame_song_first"
                bcs "frame_effect_now" # it outranks the tune
                label "frame_song_first"
                call "song_frame"
                mov direct(SONG_DONE), imm(1)
                label "frame_effect_now"
                mov :y, imm(EFFECT_STATE) # an effect not asked for, sounding or cut off has nothing to do
                mov :a, direct_ind_y(EFFECT_AT)
                beq "frame_effect_idle"
                mov :y, direct(EFFECT)
                call "effect_frame"
                label "frame_effect_idle"
                inc direct(EFFECT)
                bra "frame_effect"
                label "frame_effects_done"
                mov :a, direct(SONG_DONE)
                bne "frame_done"
                call "song_frame"
                label "frame_done"
                incw direct(WAKES_DONE)
                jmp "wait"
              end
            end

            # The song's frame (Reference::Player#play_song_frame): a new level reaching the notes held,
            # then, unless the song is held, each part's event. +done+ is the label after it. With +plan+
            # the notes held are given the level in the order they were first held since the song last
            # changed hands (HELD_ORDER), as Reference::Player#apply_music_volume walks them, and the
            # parts play at the song's rank.
            def emit_song_frame(spc, levels, plan, done)
              full = IR::Tunes::FULL_LEVEL
              spc.instance_eval do
                if levels # a new level reaches the notes held, a held song's too (Reference::Player#apply_music_volume)
                  mov :a, direct(ASKED_LEVEL)
                  eor :a, imm(full)
                  cmp :a, direct(LEVEL_NOW)
                  beq "frame_level_kept"
                  mov direct(LEVEL_NOW), :a
                  if plan
                    mov direct(ORDER_AT), imm(0)
                    label "frame_relevel_part"
                    mov :a, direct(ORDER_AT)
                    cmp :a, direct(HELD_COUNT)
                    beq "frame_level_kept"
                    mov :y, :a
                    mov :a, abs_y(HELD_ORDER)
                    mov :y, :a
                    mov :a, abs_y(PART_OF_VOICE)
                    mov direct(PART), :a
                    mov :y, :a
                    mov :a, abs_y("player_part_places")
                    mov :x, :a
                    call "player_relevel"
                    inc direct(ORDER_AT)
                    bra "frame_relevel_part"
                  else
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
                  end
                  label "frame_level_kept"
                end
                mov :a, direct(HELD) # a held song's frame stands still, and none of its notes start
                bne done
                if plan
                  mov direct(RANK), direct(TUNE_PLACE)
                  mov direct(EFFECT_WALK), imm(0)
                end
                mov :x, imm(PARTS)
                mov direct(PART), imm(0)
                label "frame_walk_part"
                mov :a, direct(PART)
                cmp :a, direct(PART_COUNT)
                beq done
                call "player_part"
                mov :a, :x
                clrc
                adc :a, imm(PART_BYTES)
                mov :x, :a
                inc direct(PART)
                bra "frame_walk_part"
              end
            end

            # One part's frame, X its place: its event played where its wait has run out, and the frame
            # counted off.
            #
            # With +plan+ the event takes its voice first (player_claim), and plays nothing where it may
            # not; and an effect's note is played at its own volume, never the music's.
            def emit_part(spc, rows_at, levels, plan)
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
                if plan
                  mov direct(SOUNDS), imm(0)
                  call "player_claim"
                  bcc "player_rest_claimed"
                  jmp "player_wait"
                  label "player_rest_claimed"
                end
                mov :y, direct_x(VOICE) # a rest lets the voice go
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                if levels # logged at its written volume, and heard at nought
                  if plan # an effect's at its own
                    mov :a, direct(EFFECT_WALK)
                    beq "player_rest_song"
                    mov :a, direct_x(LEVEL)
                    mov direct(LOG_LEVEL), :a
                    bra "player_rest_logged"
                    label "player_rest_song"
                  end
                  call "player_written"
                  xcn :a
                  mov direct(LOG_LEVEL), :a
                  mov :a, imm(0)
                  mov direct_x(WRITTEN), :a
                  call "player_table_value"
                  call "player_loudness_write"
                  label "player_rest_logged" if plan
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
                if plan
                  mov direct(SOUNDS), imm(1)
                  call "player_claim"
                  bcc "player_note_claimed"
                  jmp "player_wait"
                  label "player_note_claimed"
                end
                if levels && plan # an effect's note at its own volume, a song's at the music's
                  mov :a, direct(EFFECT_WALK)
                  beq "player_note_of_song"
                  mov :a, direct_x(LEVEL)
                  mov direct(VOLUME_NOW), :a
                  mov direct(LOG_LEVEL), :a
                  mov :y, imm(2)
                  mov :a, direct_ind_y(WORK)
                  mov direct(SOURCE_NOW), :a
                  bra "player_note_loud"
                  label "player_note_of_song"
                  call "player_note_loudness"
                  label "player_note_loud"
                elsif levels
                  call "player_note_loudness"
                end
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

            # effect_asked, the command EFFECT_ASKED, mailbox 2 the effect's number in the order declared:
            # decided as it comes (Reference::Player#request_effect). An effect of a group is not played
            # where its group's pending one has a higher priority; one of at least that priority cuts
            # that one off at the next wake (STATE_STOPPING) and is asked in its place. The pending one
            # is always the one of the group asked for last and not refused, if it is still asked for or
            # sounding and not stopping: asking for one either cuts that one off or is refused, so there
            # is never more than one (GROUP_LAST).
            def emit_effect_asked_command(spc, ports)
              spc.instance_eval do
                label "effect_asked"
                mov :y, direct(ports[2])
                mov :a, abs_y("player_effect_ranks")
                mov direct(ASK_EFFECT), :a
                call "effect_select"
                mov :a, abs_y("player_effect_groups")
                beq "effect_asked_set"
                mov direct(ASK_GROUP), :a
                mov :a, abs_y("player_effect_priorities")
                mov direct(ASK_PRIORITY), :a
                mov :x, direct(ASK_GROUP)
                mov :a, direct_x(GROUP_LAST - 1)
                beq "effect_asked_group"
                dec :a
                call "effect_select"
                mov :y, imm(EFFECT_STATE)
                mov :a, direct_ind_y(EFFECT_AT)
                mov direct(BITS), :a
                and_ :a, imm(STATE_ASKED)
                bne "effect_asked_pending"
                mov :a, direct(BITS)
                and_ :a, imm(STATE_RUNNING | STATE_STOPPING)
                cmp :a, imm(STATE_RUNNING)
                bne "effect_asked_group"
                label "effect_asked_pending"
                mov :y, direct(EFFECT)
                mov :a, abs_y("player_effect_priorities")
                cmp :a, direct(ASK_PRIORITY)
                beq "effect_asked_cuts"
                bcs "effect_asked_done" # the pending one's priority is higher: refused
                label "effect_asked_cuts"
                mov :a, direct(BITS)
                and_ :a, imm(0xFF ^ STATE_ASKED)
                or_ :a, imm(STATE_STOPPING)
                mov :y, imm(EFFECT_STATE)
                mov direct_ind_y(EFFECT_AT), :a
                label "effect_asked_group"
                mov :x, direct(ASK_GROUP)
                mov :a, direct(ASK_EFFECT)
                inc :a
                mov direct_x(GROUP_LAST - 1), :a
                mov :a, direct(ASK_EFFECT)
                call "effect_select"
                label "effect_asked_set"
                mov :y, imm(EFFECT_STATE)
                mov :a, direct_ind_y(EFFECT_AT)
                or_ :a, imm(STATE_ASKED)
                mov direct_ind_y(EFFECT_AT), :a
                label "effect_asked_done"
                jmp "answer"

                # effect_select: A an effect's number in rank order, kept in EFFECT and Y, and EFFECT_AT
                # where its record is.
                label "effect_select"
                mov direct(EFFECT), :a
                mov :y, :a
                mov :a, abs_y("player_effect_records_low")
                mov direct(EFFECT_AT), :a
                mov :a, abs_y("player_effect_records_high")
                mov direct(EFFECT_AT + 1), :a
                ret
              end
            end

            # effect_frame, after effect_select (Reference::Player#play_effect_frame): one effect's frame.
            # Cut off, it lets go first; asked for, it starts from its first frame; at its end it lets
            # go of the voices it still holds; and sounding, each part plays whatever is due, at the
            # effect's rank, and the frame is counted. Its parts are walked in EFFECT_WORK, copied there
            # from its record and back.
            def emit_effect_frame(spc, songs_at, levels)
              row_bytes = levels ? CompactSongs::LEVEL_PART_ROW_BYTES : CompactSongs::PART_ROW_BYTES
              spc.instance_eval do
                label "effect_frame"
                mov :a, abs_y("player_effect_places")
                mov direct(RANK), :a
                mov :a, abs_y("player_effect_totals_low")
                mov direct(TOTAL), :a
                mov :a, abs_y("player_effect_totals_high")
                mov direct(TOTAL + 1), :a
                mov :y, imm(EFFECT_STATE)
                mov :a, direct_ind_y(EFFECT_AT)
                and_ :a, imm(STATE_STOPPING)
                beq "effect_frame_not_cut"
                call "effect_finish"
                label "effect_frame_not_cut"
                mov :y, imm(EFFECT_STATE)
                mov :a, direct_ind_y(EFFECT_AT)
                and_ :a, imm(STATE_ASKED)
                beq "effect_frame_not_asked"
                call "effect_start"
                bra "effect_frame_walk"
                label "effect_frame_not_asked"
                mov :a, direct_ind_y(EFFECT_AT)
                and_ :a, imm(STATE_RUNNING)
                bne "effect_frame_running"
                ret
                label "effect_frame_running"
                mov :y, imm(EFFECT_FRAME + 1)
                mov :a, direct_ind_y(EFFECT_AT)
                push :a
                dec :y
                mov :a, direct_ind_y(EFFECT_AT)
                pop :y
                cmpw :ya, direct(TOTAL)
                bcc "effect_frame_in"
                jmp "effect_finish" # its end: it returns from here
                label "effect_frame_in"
                mov :x, imm(EFFECT_WORK) # the parts' places in, from the record
                mov :y, imm(EFFECT_HEAD)
                call "effect_parts_bytes"
                label "effect_frame_copy_in"
                mov :a, direct_ind_y(EFFECT_AT)
                mov direct_x(0), :a
                inc :x
                inc :y
                dec direct(ORDER_AT)
                bne "effect_frame_copy_in"
                label "effect_frame_walk"
                mov :y, direct(EFFECT)
                mov :a, abs_y("player_effect_part_counts")
                mov direct(PARTS_LEFT), :a
                mov direct(PART), imm(0)
                mov direct(EFFECT_WALK), imm(1)
                mov :a, direct(EFFECT)
                inc :a
                mov direct(LOG_WHO), :a
                mov :x, imm(EFFECT_WORK)
                label "effect_frame_part"
                call "player_part"
                mov :a, :x
                clrc
                adc :a, imm(EFFECT_PART_BYTES)
                mov :x, :a
                inc direct(PART)
                dec direct(PARTS_LEFT)
                bne "effect_frame_part"
                mov direct(EFFECT_WALK), imm(0)
                mov direct(LOG_WHO), imm(0)
                mov :x, imm(EFFECT_WORK) # and back
                mov :y, imm(EFFECT_HEAD)
                call "effect_parts_bytes"
                label "effect_frame_copy_out"
                mov :a, direct_x(0)
                mov direct_ind_y(EFFECT_AT), :a
                inc :x
                inc :y
                dec direct(ORDER_AT)
                bne "effect_frame_copy_out"
                mov :y, imm(EFFECT_FRAME) # the frame counted
                mov :a, direct_ind_y(EFFECT_AT)
                inc :a
                mov direct_ind_y(EFFECT_AT), :a
                bne "effect_frame_counted"
                inc :y
                mov :a, direct_ind_y(EFFECT_AT)
                inc :a
                mov direct_ind_y(EFFECT_AT), :a
                label "effect_frame_counted"
                ret

                # effect_parts_bytes: ORDER_AT the bytes of the effect's parts' places. Y is kept.
                label "effect_parts_bytes"
                push :y
                mov :y, direct(EFFECT)
                mov :a, abs_y("player_effect_part_counts")
                (EFFECT_PART_BYTES.bit_length - 1).times { asl :a }
                mov direct(ORDER_AT), :a
                pop :y
                ret

                # effect_start: the effect's record running from its first frame, and every part in
                # EFFECT_WORK from its song's first frame, as the song's are set up (emit_switch); the
                # start logged.
                label "effect_start"
                mov :y, imm(EFFECT_STATE)
                mov :a, direct_ind_y(EFFECT_AT)
                and_ :a, imm(0xFF ^ STATE_ASKED)
                or_ :a, imm(STATE_RUNNING)
                mov direct_ind_y(EFFECT_AT), :a
                mov :a, imm(0)
                inc :y
                mov direct_ind_y(EFFECT_AT), :a
                inc :y
                mov direct_ind_y(EFFECT_AT), :a
                mov :y, direct(EFFECT)
                mov :a, abs_y("player_effect_part_counts")
                mov direct(PARTS_LEFT), :a
                mov :a, abs_y("player_effect_songs") # its part table
                dec :a
                asl :a
                mov :y, :a
                mov :a, abs_y(songs_at + 1)
                mov direct(WORK), :a
                mov :a, abs_y(songs_at + 2)
                mov direct(WORK + 1), :a
                mov :x, imm(EFFECT_WORK)
                mov :y, imm(0)
                label "effect_start_part"
                inc :y
                mov :a, direct_ind_y(WORK)
                mov direct_x(STREAM), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                mov direct_x(STREAM + 1), :a
                inc :y
                mov :a, direct_ind_y(WORK) # the channel, from 1
                dec :a
                mov direct_x(VOICE), :a
                (row_bytes - CompactSongs::PART_ROW_BYTES).times { inc :y } # the part's loudness, which an effect's note does not take
                mov :a, imm(0)
                mov direct_x(LEVEL), :a
                mov direct_x(STOPPED_PART), :a
                push :y
                call "player_read_wait"
                pop :y
                mov :a, :x
                clrc
                adc :a, imm(EFFECT_PART_BYTES)
                mov :x, :a
                dec direct(PARTS_LEFT)
                bne "effect_start_part"
                mov :a, direct(EFFECT)
                inc :a
                mov direct(LOG_WHO), :a
                mov direct(LOG_LEVEL), imm(0)
                mov :y, imm(0)
                mov :a, imm(EFFECT_STARTED)
                call "player_log"
                mov direct(LOG_WHO), imm(0)
                ret

                # effect_finish: RANK the effect's rank place (Reference::Player#finish_effect). It stops,
                # and every voice it still holds is let go and free, in the order they were first taken,
                # each logged with the voice as its row.
                label "effect_finish"
                mov :y, imm(EFFECT_STATE)
                mov :a, direct_ind_y(EFFECT_AT)
                and_ :a, imm(0xFF ^ (STATE_RUNNING | STATE_STOPPING))
                mov direct_ind_y(EFFECT_AT), :a
                mov :a, direct(EFFECT)
                inc :a
                mov direct(LOG_WHO), :a
                mov direct(ORDER_AT), imm(0)
                label "effect_finish_voice"
                mov :a, direct(ORDER_AT)
                cmp :a, direct(CLAIM_COUNT)
                beq "effect_finish_done"
                mov :y, :a
                mov :a, abs_y(CLAIM_ORDER)
                mov direct(CLAIM_VOICE), :a
                mov :y, :a
                mov :a, abs_y(HOLDERS)
                cmp :a, direct(RANK)
                bne "effect_finish_next"
                mov :a, imm(0)
                mov abs_y(HOLDERS), :a
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                eor :a, imm(0xFF)
                and_ :a, direct(EFFECT_VOICES)
                mov direct(EFFECT_VOICES), :a
                mov direct(Sound::DSP_ADDRESS), imm(DSPWrites::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                mov direct(LOG_LEVEL), imm(0)
                mov :y, direct(CLAIM_VOICE)
                mov :a, imm(EFFECT_RELEASED)
                call "player_log"
                label "effect_finish_next"
                inc direct(ORDER_AT)
                bra "effect_finish_voice"
                label "effect_finish_done"
                mov direct(LOG_WHO), imm(0)
                ret
              end
            end

            # player_claim, X a part's place, SOUNDS whether its event sounds, RANK the rank place it
            # plays at and EFFECT_WALK whether it is an effect's (Reference::Player#claim_channel): the
            # carry set where a holder of higher rank keeps the voice; otherwise clear, and the voice
            # held while the event sounds, a rest giving it back. In a game that sets the music volume,
            # an effect taking a voice takes the song's note there out of those a new level reaches,
            # and a song's event on a square or the wave voice puts it back in, last. X is kept.
            def emit_claims(spc, levels)
              spc.instance_eval do
                label "player_claim"
                mov :a, direct_x(VOICE)
                mov direct(CLAIM_VOICE), :a
                mov :y, :a
                mov :a, abs_y(HOLDERS)
                cmp :a, direct(RANK)
                beq "player_claim_taken"
                bcc "player_claim_taken"
                ret # the carry is set
                label "player_claim_taken"
                push :x
                mov :x, imm(0) # the voice among those first taken, or put there
                label "player_claim_seen"
                cmp :x, direct(CLAIM_COUNT)
                beq "player_claim_first"
                mov :a, direct_x(CLAIM_ORDER)
                cmp :a, direct(CLAIM_VOICE)
                beq "player_claim_known"
                inc :x
                bra "player_claim_seen"
                label "player_claim_first"
                mov :a, direct(CLAIM_VOICE)
                mov direct_x(CLAIM_ORDER), :a
                inc direct(CLAIM_COUNT)
                label "player_claim_known"
                pop :x
                mov :a, direct(SOUNDS)
                beq "player_claim_holder"
                mov :a, direct(RANK)
                label "player_claim_holder"
                mov :y, direct(CLAIM_VOICE)
                mov abs_y(HOLDERS), :a
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                mov :a, direct(EFFECT_WALK)
                and_ :a, direct(SOUNDS)
                beq "player_claim_not_effect"
                mov :a, direct(EFFECT_VOICES)
                or_ :a, direct(BITS)
                bra "player_claim_bits"
                label "player_claim_not_effect"
                mov :a, direct(BITS)
                eor :a, imm(0xFF)
                and_ :a, direct(EFFECT_VOICES)
                label "player_claim_bits"
                mov direct(EFFECT_VOICES), :a
                if levels
                  push :x
                  mov :x, imm(0) # the voice's place among those held, if it has one
                  label "player_claim_held"
                  cmp :x, direct(HELD_COUNT)
                  beq "player_claim_not_held"
                  mov :a, direct_x(HELD_ORDER)
                  cmp :a, direct(CLAIM_VOICE)
                  beq "player_claim_is_held"
                  inc :x
                  bra "player_claim_held"
                  label "player_claim_is_held"
                  mov :a, direct(EFFECT_WALK)
                  beq "player_claim_held_done" # a song's note held stays where it is
                  label "player_claim_unhold" # an effect's takes it out, the rest moved up
                  inc :x
                  cmp :x, direct(HELD_COUNT)
                  beq "player_claim_unheld"
                  mov :a, direct_x(HELD_ORDER)
                  mov direct_x(HELD_ORDER - 1), :a
                  bra "player_claim_unhold"
                  label "player_claim_unheld"
                  dec direct(HELD_COUNT)
                  bra "player_claim_held_done"
                  label "player_claim_not_held"
                  mov :a, direct(EFFECT_WALK)
                  bne "player_claim_held_done"
                  mov :a, direct(CLAIM_VOICE)
                  cmp :a, imm(DSPWrites::NOISE_VOICE) # a drum hit rings out by itself
                  beq "player_claim_held_done"
                  mov direct_x(HELD_ORDER), :a
                  inc direct(HELD_COUNT)
                  label "player_claim_held_done"
                  pop :x
                end
                clrc
                ret
              end
            end

            # The effects' tables, by their number in rank order (EffectPlan): where each one's record
            # is (low and high bytes), its rank place, its song, its length (low and high bytes), its
            # group, its priority's place and its part count; each effect's number in rank order by its
            # number in the order declared; each song's rank place; and the song parts' places, for the
            # walk of the held notes. +store+ is where the records are (CompactSongs#store_at).
            def emit_effect_tables(spc, plan, store)
              effects = plan.effects
              columns = {
                "player_effect_records_low" => effects.map { |effect| (store + effect.record_at) & 0xFF },
                "player_effect_records_high" => effects.map { |effect| (store + effect.record_at) >> 8 },
                "player_effect_places" => effects.map(&:place), "player_effect_songs" => effects.map(&:song_number),
                "player_effect_totals_low" => effects.map { |effect| effect.total_frames & 0xFF },
                "player_effect_totals_high" => effects.map { |effect| effect.total_frames >> 8 },
                "player_effect_groups" => effects.map(&:group), "player_effect_priorities" => effects.map(&:priority),
                "player_effect_part_counts" => effects.map { |effect| effect.channels.size },
                "player_effect_ranks" => effects.sort_by(&:declared).map { |effect| effects.index(effect) },
                "player_song_places" => plan.song_places,
                "player_part_places" => (0...SONG_PARTS).map { |part| PARTS + (part * PART_BYTES) }
              }
              columns.each do |label, bytes|
                spc.label(label)
                spc.data_bytes(bytes)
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
                inc :y
                mov :a, direct(LOG_WHO)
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
