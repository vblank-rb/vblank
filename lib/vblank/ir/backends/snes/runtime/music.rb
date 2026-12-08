# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # The music player. The game only names a tune (rt_music_play) or stops it (rt_music_stop),
          # and the player walks each part's notes (SNES::Music) a frame at a time, handing each note's
          # group of commands to the sound unit as its frame comes.
          #
          # Where it runs. The Advance and the Color play their music from the screen's interrupt.
          # Here that interrupt would come between any two of the game's own writes to the sound
          # unit, and the mailboxes take one command at a time: a note sent from the interrupt in
          # the middle of a beep's write would spoil both. So the player runs where a pass's wait
          # ends (Sound's rt_sound_frame), once for every frame the pass took — which is also where
          # the interpreter moves its music on (Reference#advance_frame), after the pass and by every
          # frame it took. A game that keeps up hears each note on its own frame; one that falls
          # behind hears the frames it missed at once, as the interpreter logs them.
          #
          # What it does each frame is Reference::Player#advance's steps, in its order: catch up
          # with the tune the game names (a different one, or a stop, quiets the old and starts the
          # new from its first frame; one that played once and ended stays quiet), then each part's
          # next note if its frame has come, then the frame on, round to the tune's loop frame at its
          # end.
          module Music
            # The sound effects' timer, in a game whose effects are on one (IR::Tunes.effect_clock_step):
            # its count, a word from power-on, and whether the frame playing now has a tick; and while a
            # pass over the effects starts what was asked for, at once, and plays nothing else, not nought.
            EFFECT_CLOCK = "rt sfx clock"
            EFFECT_TICKED = "rt sfx ticked"
            EFFECTS_STARTING = "rt sfx starting"
            # ...and where the effects' tempo is counted on a driver's own interrupt
            # (IR::Tunes.effect_tempo_step), the clock above is the interrupt's, and these are the tempo's
            # count, a word from power-on, and whether an effect started this frame moves on with the tick
            # playing now: not on the frame's first interrupt, the one it started on.
            EFFECT_TEMPO = "rt sfx tempo"
            STARTED_MOVE_ON = "rt sfx started move on"
            # ...and where a song's start sets the count, or the effects count at the tune's tempo, what it adds
            # until it next comes round after a song's start, nought for the tempo (#emit_step_effect_tempo).
            TEMPO_NOW = "rt sfx tempo now"
            NAMED = "rt music named" # The tune the game named last (SNES::Music#number), nought for none
            PLAYING = "rt music playing" # The tune playing
            STOPS = "rt music stops" # How many times the game asked stop_music
            STOPS_SEEN = "rt music stops seen" # How many of those stops the player has acted on
            ENDED = "rt music ended" # A tune that played once and reached its end
            TUNE_HELD = "rt music tune held" # 1 while the game holds the tune, in a game that asks for it
            FRAME = "rt music frame" # How far into the tune, in frames
            AGAIN = "rt music again" # 1 once the tune has come round
            SONG = "rt music song" # Where the playing tune's record is in the table
            CURSORS = "rt music cursors" # Each part's next note
            NEXT_NOTE_FRAME = "rt music next note frame" # The frame the next of those is due
            NO_NOTE_DUE = 0xFFFF # Value for when no part has a note left this time round
            PART = "rt music part" # The part being played
            PARTS_IN = "rt music parts in" # How many parts there are
            COUNT = "rt music count" # How many notes the part has this time round
            LIST = "rt music list" # Where those notes are
            ENTRY = "rt music entry" # Where the part being played's entry is in the table
            NOTE = "rt music note" # Its note being played
            # The music volume, in a game that sets it (SNES::Music#follows_level?): the level the
            # notes sounding were set at, kept with its FULL_LEVEL bit turned over so the nought
            # memory starts at means full; each part's note's volume as written, while its voice holds
            # it (nought for a rest, or none); a note's loudness at the level, worked out; the level
            # itself while a loudness is worked out; and where the part's loudness groups are while
            # one is found.
            LEVEL_SET = "rt music level set"
            HELD = "rt music held"
            LOUDNESS = "rt music loudness"
            LEVEL_NOW = "rt music level now"
            LOUDNESS_TABLE = "rt music loudness table"
            # The parts whose voices hold a NOTE, in the order they first took one since the tune
            # started (Reference::Player's @sounding, a Hash kept in the order its keys came): each
            # part's number, two bytes apart, and where the list ends, and whether each part is in it.
            # A sound effect taking a part's voice takes the part out, and the part's next note puts
            # it back at the end, so the order is the parts' only until an effect plays.
            HELD_ORDER = "rt music held order"
            HELD_END = "rt music held end"
            HELD_IN = "rt music held in"
            HELD_WALK = "rt music held walk"
            CHANNEL_FOUND = "rt music channel found"
            # ...and, for a part that plays a recording, so that a new level reaches its note with no
            # walk to find it: the place its last note took (Recordings), as the place's offset one up,
            # nought for a part on a console voice; the number Recordings knows the part by; that
            # number for the note being played; and the level doubled, a word to each level in a
            # part's record.
            HELD_PLACE = "rt music held place"
            HELD_OWNER = "rt music held owner"
            NOTE_OWNER = "rt music note owner"
            LEVEL_TWICE = "rt music level twice"
            # A note that wobbles its pitch (SNES::Music#wobble_record), in a game with one. The sound
            # chip has no wobble, so the player does it a frame at a time, as the interpreter counts
            # it (IR::Tunes::Wobble): each console voice's record, nought for a voice holding still;
            # the frames still to wait; the frames its swing has left; and whether it is above the
            # note's pitch. WOBBLE_AT is the voice being stepped.
            WOBBLE_RECORD = "rt music wobble record"
            WOBBLE_WAIT = "rt music wobble wait"
            WOBBLE_LEFT = "rt music wobble left"
            WOBBLE_RISING = "rt music wobble rising"
            WOBBLE_AT = "rt music wobble at"
            # A square note that steps its shapes (SNES::Music#shape_record), in a game with one: each
            # console voice's record, nought for a voice holding its shape, and its note's frame, kept
            # in 0..7 so nought is the note's first frame alone.
            SHAPE_RECORD = "rt music shape record"
            SHAPE_FRAME = "rt music shape frame"
            # A note that swells under the music volume (SNES::Music#swell_record), in a game with one:
            # each console voice's record, nought for no such note, and its count as the
            # interpreter keeps it (IR::Tunes::Swell). SWELL_AT is the voice being stepped, and the
            # rest are what stepping it works with.
            SWELL_RECORD = "rt music swell record"
            SWELL_VOLUME = "rt music swell volume"
            SWELL_COUNTED = "rt music swell counted"
            SWELL_RISING = "rt music swell rising"
            SWELL_AT = "rt music swell at"
            SWELL_CEILING = "rt music swell ceiling"
            SWELL_NEEDS = "rt music swell needs"
            SWELL_GROUPS = "rt music swell groups"
            # A note that slides (SNES::Music#slide_record), in a game with one: where in its record
            # the next frame is, nought when no note slides. Only one voice slides, so one word.
            SLIDE_CURSOR = "rt music slide cursor"
            # Which of a part's lists of loudness groups a strike reads, in a game with a note from one
            # speaker and a music volume (SNES::Music#loudness_group).
            LOUDNESS_LIST = "rt music loudness list"

            module_function

            # +follows_level+ for a game that sets the music volume (SNES::Music.follows_level?);
            # +effects+ how many sound effects the game has (Effects).
            def reserve(memory, follows_level: false, effects: 0, holds: false, wobbles: false, steps_shapes: false, swells: false,
                        slides: false, sides: false, effect_clock_step: nil, effect_tempo_step: nil, counts_tempo_now: false,
                        driver_habits: nil, count_at_song_start: nil)
              [EFFECT_CLOCK, EFFECT_TICKED, EFFECTS_STARTING].each { |name| memory.reserve(name, 2) } if effect_clock_step
              [EFFECT_TEMPO, STARTED_MOVE_ON].each { |name| memory.reserve(name, 2) } if effect_clock_step && effect_tempo_step
              memory.reserve(TEMPO_NOW, 2) if effect_clock_step && effect_tempo_step && counts_tempo_now
              memory.reserve(TUNE_HELD, 2) if holds
              memory.reserve(LOUDNESS_LIST, 2) if sides
              memory.reserve(SLIDE_CURSOR, 2) if slides
              if swells
                [SWELL_RECORD, SWELL_VOLUME, SWELL_COUNTED, SWELL_RISING].each { |name| memory.reserve(name, SNES::Music::CONSOLE_PARTS * 2) }
                [SWELL_AT, SWELL_CEILING, SWELL_NEEDS, SWELL_GROUPS].each { |name| memory.reserve(name, 2) }
              end
              if steps_shapes
                [SHAPE_RECORD, SHAPE_FRAME].each { |name| memory.reserve(name, SNES::Music::CONSOLE_PARTS * 2) }
                memory.reserve(WOBBLE_AT, 2) unless wobbles
              end
              if wobbles
                [WOBBLE_RECORD, WOBBLE_WAIT, WOBBLE_LEFT, WOBBLE_RISING].each { |name| memory.reserve(name, SNES::Music::CONSOLE_PARTS * 2) }
                memory.reserve(WOBBLE_AT, 2)
              end
              [NAMED, PLAYING, STOPS, STOPS_SEEN, ENDED, FRAME, NEXT_NOTE_FRAME, AGAIN, SONG, PART, PARTS_IN, COUNT, LIST,
               ENTRY, NOTE].each { |name| memory.reserve(name, 2) }
              memory.reserve(CURSORS, SNES::Music::PARTS * 2)
              Effects.reserve(memory, effects) if effects.positive?
              if driver_habits # the effects on a driver's wakes (DriverWakes.on_wakes?)
                DriverWakes.reserve(memory, driver_habits, most_wakes: IR::Tunes.most_ticks_a_frame(effect_clock_step),
                                                           count_at_song_start: count_at_song_start)
              end
              return unless follows_level

              [LEVEL_SET, LOUDNESS, LEVEL_NOW, LOUDNESS_TABLE, HELD_END, HELD_WALK, CHANNEL_FOUND].each { |name| memory.reserve(name, 2) }
              [HELD, HELD_IN].each { |name| memory.reserve(name, SNES::Music::PARTS * 2) }
              # ...and a word past the last part, which taking a part out of a full list reads as it
              # moves the rest down (rt_music_unhold).
              memory.reserve(HELD_ORDER, (SNES::Music::PARTS + 1) * 2)
              [HELD_PLACE, HELD_OWNER].each { |name| memory.reserve(name, SNES::Music::PARTS * 2) }
              [NOTE_OWNER, LEVEL_TWICE].each { |name| memory.reserve(name, 2) }
            end

            # +level_at+ is where a game that sets its music volume keeps it (IR::Tunes::LEVEL), or nil;
            # +effects+ how many sound effects the game has; +notes_apart+ for a game whose song
            # parts' notes are apart from the table (SongBanks).
            def emit(asm, memory, level_at: nil, effects: 0, recorded: false, notes_apart: false, effect_clock_step: nil,
                     effect_tempo_step: nil, count_at_song_start: nil, tune_tempo_steps: nil, driver_habits: nil)
              count_at_song_start = nil unless effects.positive? && effect_clock_step
              effect_tempo_step = :tune if tune_tempo_steps && effect_tempo_step # the song playing's (#emit_step_effect_tempo)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              sharing = effects.positive?
              refuse_notes_held_apart_in_table!(memory) unless notes_apart
              reserve_notes_apart_unheld!(memory) if notes_apart && !notes_apart?(memory)
              emit_game_side(asm, at, memory)
              emit_tune_hold(asm, at) if holds?(memory)
              if DriverWakes.on_wakes?(memory)
                DriverWakes.emit_frame(asm, at, memory, step: effect_clock_step, tempo: effect_tempo_step, habits: driver_habits,
                                                        level_at: level_at, count_at_song_start: count_at_song_start)
              else
                emit_frames(asm, at, sharing, memory, sharing && effect_clock_step, effect_tempo_step)
              end
              emit_wobbles(asm, at, memory) if wobbles?(memory)
              emit_shapes(asm, at, memory) if steps_shapes?(memory)
              emit_swells(asm, at, memory) if swells?(memory)
              emit_slides(asm, at, memory) if slides?(memory)
              emit_switch(asm, at, memory, level_at, sharing, recorded, count_at_song_start)
              emit_tune_tempo_steps(asm, tune_tempo_steps) if tune_tempo_steps && effect_clock_step && sharing
              emit_song_frame(asm, at, memory, level_at, sharing, recorded)
              emit_level(asm, at, memory, level_at, recorded) if level_at
              Effects.emit(asm, memory, level_at, recorded: recorded) if sharing
              emit_note_copies(asm, memory) if notes_apart
              emit_group(asm)
            end

            # A song's notes apart. A game whose songs do not fit a bank of the cartridge keeps its
            # song parts' notes in banks of their own (SongBanks), NOTES_A_PIECE to a bank, and a
            # part's entry names its first note by number. A note's number gives its piece (the high
            # bits) and its place in the piece (the low bits, sixteen bytes a note), and
            # "music_note_pieces" gives where each piece went, so a note is read through a 24-bit
            # pointer on the direct page (NOTE_POINTER, rt_music_note_point), not with the table's
            # one label. Looking ahead to a part's next note reads its frame alone through the
            # pointer; the note that is due is copied into NOTE_COPY (rt_music_note_copy_pointed),
            # and every routine reads the note there (#emit_note_field), a tune's or an effect's
            # alike: an effect's notes stay in the table, and its note is copied from there
            # (rt_music_note_from_table) before the routines a tune's and an effect's notes share. A
            # game whose songs fit reads its notes in the table as it always did, and has neither place.
            #
            # Why the pointer's room is held. The 65816 reads through a 24-bit pointer only where the
            # pointer itself is on the direct page, `LDA [dp],Y` (the WDC 65816 data sheet, "Direct
            # Indirect Long Indexed"; the SNESdev wiki's 65c816 pages). That page is small, and the
            # game's busiest variables take what the runtime leaves of it. Whether the notes go apart
            # is known only once the songs are laid out, after the variables have their places
            # (SongBanks.lay_out). So a build first tries without holding the room: a try whose notes
            # went apart takes the pointer from what the variables left, and where they left too
            # little it stops (NotesApartUnheld). The next try holds the room before the variables
            # are placed (#reserve_notes_apart, from Runtime#reserve_music, given SNES's
            # +notes_apart+ setting). A game whose songs fit one bank never holds it, and builds the
            # bytes it always did.
            NOTE_COPY = "rt music note copy"
            NOTE_POINTER = "rt music note pointer"
            NOTE_POINTER_BYTES = 4 # Three of address, and the nought the 16-bit store of its bank writes

            # Raised where the songs' notes went apart but the direct page has no room left for their
            # pointer, because no room was held for it before the variables were placed. The build
            # tries again with the room held (SNES#settings_after).
            class NotesApartUnheld < Memory::Full; end

            def reserve_notes_apart(memory)
              memory.reserve(NOTE_COPY, SNES::Music::NOTE_BYTES)
              memory.reserve_scratch(NOTE_POINTER, NOTE_POINTER_BYTES)
            end

            # The notes' places, taken once the songs are laid out with their notes apart, where
            # #reserve_notes_apart did not hold them first: raises NotesApartUnheld where the
            # variables left the direct page too little room for the pointer.
            def reserve_notes_apart_unheld!(memory)
              memory.reserve(NOTE_COPY, SNES::Music::NOTE_BYTES)
              if memory.scratch_free < NOTE_POINTER_BYTES
                raise NotesApartUnheld, "the runtime's direct page has no room for the pointer to the songs' notes"
              end

              memory.reserve_scratch(NOTE_POINTER, NOTE_POINTER_BYTES)
            end

            # Raises where the notes' places were held (#reserve_notes_apart) but the songs were laid
            # out with their notes in the table. The player reads a note from NOTE_COPY wherever
            # those places are, so it would read every note from the wrong place.
            def refuse_notes_held_apart_in_table!(memory)
              return unless notes_apart?(memory)

              raise LoweringError, "the songs' notes were held apart, but they were laid out in the table"
            end

            # Whether the song parts' notes are apart from the table (NOTE_COPY).
            def notes_apart?(memory) = memory.reserved?(NOTE_COPY)

            # A = +field+ of the note at NOTE, a tune's or an effect's (SNES::Music's NOTE_ names): read
            # in the table with X = NOTE, which it loads unless +x_holds_note+; or, with the notes
            # apart, from NOTE_COPY, leaving X and Y as they were.
            def emit_note_field(asm, memory, field, x_holds_note: false)
              if notes_apart?(memory)
                asm.lda(asm.abs(memory[NOTE_COPY], field))
              else
                asm.ldx(asm.abs(memory[NOTE])) unless x_holds_note
                asm.lda(asm.long_x("music_data", field))
              end
            end

            # rt_music_note_point (JSR): NOTE_POINTER = where the song note whose number is A is.
            # rt_music_note_copy_pointed (JSR): the note there copied into NOTE_COPY.
            # rt_music_note_from_table (JSR): the note at X in the table copied there, an effect's.
            # Each uses A, X and Y.
            def emit_note_copies(asm, memory)
              pieces = SongBanks::NOTES_A_PIECE
              pointer = memory[NOTE_POINTER]
              copy = memory[NOTE_COPY]
              asm.label("rt_music_note_point")
              asm.pha
              asm.and_a(pieces - 1) # its place in the piece...
              Math.log2(SNES::Music::NOTE_BYTES).to_i.times { asm.asl }
              asm.sta(asm.direct(pointer))
              asm.pla
              asm.xba # ...and the piece, from the high bits
              asm.and_a(0x00FF)
              (Math.log2(pieces).to_i - 8).times { asm.lsr }
              Math.log2(SongBanks::PIECE_ENTRY_BYTES).to_i.times { asm.asl }
              asm.tax
              asm.lda(asm.long_x(SongBanks::PIECES_LABEL))
              asm.clc
              asm.adc(asm.direct(pointer))
              asm.sta(asm.direct(pointer))
              asm.lda(asm.long_x(SongBanks::PIECES_LABEL, 2)) # its bank, and the nought after it
              asm.sta(asm.direct(pointer + 2))
              asm.rts

              asm.label("rt_music_note_copy_pointed")
              asm.ldy(SNES::Music::NOTE_BYTES - 2)
              asm.label("rt_music_note_copy_pointed_word")
              asm.lda(asm.ind_long_y(pointer))
              asm.sta(asm.abs_y(copy))
              asm.dey
              asm.dey
              asm.bpl("rt_music_note_copy_pointed_word")
              asm.rts

              asm.label("rt_music_note_from_table")
              asm.ldy(0)
              asm.label("rt_music_note_from_table_word")
              asm.lda(asm.long_x("music_data"))
              asm.sta(asm.abs_y(copy))
              asm.inx
              asm.inx
              asm.iny
              asm.iny
              asm.cpy(SNES::Music::NOTE_BYTES)
              asm.bne("rt_music_note_from_table_word")
              asm.rts
            end

            # Whether the game holds its music (TUNE_HELD).
            def holds?(memory) = memory.reserved?(TUNE_HELD)

            # Whether the game has a note that wobbles (WOBBLE_RECORD).
            def wobbles?(memory) = memory.reserved?(WOBBLE_RECORD)

            # Whether the game has a note that steps its shapes (SHAPE_RECORD).
            def steps_shapes?(memory) = memory.reserved?(SHAPE_RECORD)

            # Whether the game has a note that swells under the music volume (SWELL_RECORD).
            def swells?(memory) = memory.reserved?(SWELL_RECORD)

            # Whether the game has a note that slides (SLIDE_CURSOR).
            def slides?(memory) = memory.reserved?(SLIDE_CURSOR)

            # Whether the game has sound effects, which share the voices (Effects).
            def shares_voices?(memory) = memory.reserved?(Effects::HOLDERS)

            # Whether a note from one speaker stays there as the music volume moves (LOUDNESS_LIST).
            def sides?(memory) = memory.reserved?(LOUDNESS_LIST)

            # Whether a note changes as it plays in this game, and so #emit_note_changes calls anything.
            def changes_notes?(memory) = wobbles?(memory) || steps_shapes?(memory) || swells?(memory) || slides?(memory)

            # The note at ENTRY and NOTE taken up by what changes as it plays, a tune's or an effect's.
            def emit_note_changes(asm, memory)
              asm.jsr(asm.abs("rt_music_note_wobble")) if wobbles?(memory)
              asm.jsr(asm.abs("rt_music_note_shapes")) if steps_shapes?(memory)
              asm.jsr(asm.abs("rt_music_note_swell")) if swells?(memory)
              asm.jsr(asm.abs("rt_music_note_slide")) if slides?(memory)
            end

            # The voice Y names stopped wobbling, stepping and sliding, A left nought, as an effect's
            # end stops it (Reference::Player#finish_effect). +channel+ is where its channel is.
            def emit_voice_stops_changing(asm, memory, channel)
              asm.lda(0)
              asm.sta(asm.abs_y(memory[WOBBLE_RECORD])) if wobbles?(memory)
              asm.sta(asm.abs_y(memory[SHAPE_RECORD])) if steps_shapes?(memory)
              return unless slides?(memory)

              asm.lda(channel)
              asm.cmp(SNES::Music::SLIDING_CHANNEL)
              asm.bne("rt_voice_stops_changing_done")
              asm.stz(asm.abs(memory[SLIDE_CURSOR]))
              asm.label("rt_voice_stops_changing_done")
            end

            # A held tune's notes hold still, and an effect's move on (Reference::Player#held_still?).
            # With no effects the whole walk stops at the top; with them each voice is asked. Inline,
            # Y the voice: on to +next+ when it holds still. A wide branch, since Y's walk can be long.
            def emit_skip_voice_held_still(asm, at, memory, next_voice, label)
              return unless holds?(memory) && shares_voices?(memory)

              asm.lda(at.call(TUNE_HELD))
              asm.beq(label)
              asm.jsr(asm.abs("rt_sfx_effect_holds"))
              asm.branch_long(:beq, next_voice)
              asm.ldy(at.call(WOBBLE_AT))
              asm.label(label)
            end

            # A stopping tune's voices stop changing, but one a sound effect holds, which goes on as
            # the effect's (Reference::Player#silence_song).
            def emit_tune_voices_stop_changing(asm, at, memory)
              records = [(WOBBLE_RECORD if wobbles?(memory)), (SHAPE_RECORD if steps_shapes?(memory)),
                         (SWELL_RECORD if swells?(memory))].compact
              unless shares_voices?(memory)
                SNES::Music::CONSOLE_PARTS.times { |voice| records.each { |name| asm.stz(asm.abs(memory[name], voice * 2)) } }
                asm.stz(at.call(SLIDE_CURSOR)) if slides?(memory)
                return
              end

              SNES::Music::CONSOLE_PARTS.times do |voice|
                kept = "rt_music_quiet_changes_#{voice}"
                asm.ldy(voice * 2)
                asm.jsr(asm.abs("rt_sfx_effect_holds"))
                asm.bne(kept)
                records.each { |name| asm.stz(asm.abs(memory[name], voice * 2)) }
                asm.stz(at.call(SLIDE_CURSOR)) if slides?(memory) && voice.zero?
                asm.label(kept)
              end
            end

            # rt_music_slides: the sliding note's frame played from its record, every frame the
            # player runs, since on the Advance the voice moves by itself even under `hold_music`.
            # rt_music_note_slide: the record of the note at NOTE taken up, or nothing, when the
            # part at ENTRY plays on the one voice that slides.
            def emit_slides(asm, at, memory)
              m = SNES::Music
              asm.label("rt_music_slides")
              asm.ldx(at.call(SLIDE_CURSOR))
              asm.beq("rt_music_slides_done")
              asm.lda(asm.long_x("music_data"))
              asm.inx
              asm.inx
              asm.stx(at.call(SLIDE_CURSOR))
              asm.cmp(m::SLIDE_END)
              asm.beq("rt_music_slides_over")
              asm.tax
              asm.beq("rt_music_slides_done")
              asm.jmp(asm.abs("rt_sound_group"))
              asm.label("rt_music_slides_over")
              asm.stz(at.call(SLIDE_CURSOR))
              asm.label("rt_music_slides_done")
              asm.rts

              asm.label("rt_music_note_slide")
              asm.ldx(at.call(ENTRY))
              asm.lda(asm.long_x("music_data", m::CHANNEL))
              asm.cmp(m::SLIDING_CHANNEL)
              asm.bne("rt_music_note_slide_done")
              emit_note_field(asm, memory, m::NOTE_VOLUME)
              asm.bit(m::SLIDES)
              asm.bne("rt_music_note_slides")
              asm.stz(at.call(SLIDE_CURSOR))
              asm.rts
              asm.label("rt_music_note_slides")
              emit_note_field(asm, memory, m::NOTE_WOBBLE, x_holds_note: true)
              asm.sta(at.call(SLIDE_CURSOR))
              asm.label("rt_music_note_slide_done")
              asm.rts
            end

            # rt_music_swells: every swelling note held under the music volume, the voices in order,
            # before the wobbles (Reference::Player#step_swells): struck where IR::Tunes::Swell#held_under
            # returns, then counted on a frame as Swell#stepped does. The sound chip does the climbing; this
            # only knows how far it has got.
            def emit_swells(asm, at, memory)
              m = SNES::Music
              loudest = IR::Tunes::LOUDEST
              volume = asm.abs_y(memory[SWELL_VOLUME])
              counted = asm.abs_y(memory[SWELL_COUNTED])
              rising = asm.abs_y(memory[SWELL_RISING])
              record = asm.abs_y(memory[SWELL_RECORD])
              asm.label("rt_music_swells")
              asm.lda(loudest)
              asm.jsr(asm.abs("rt_music_scaled"))
              asm.sta(at.call(SWELL_CEILING))
              asm.stz(at.call(SWELL_AT))
              asm.label("rt_music_swell_voice")
              asm.ldy(at.call(SWELL_AT))
              asm.lda(record)
              asm.branch_long(:beq, "rt_music_swell_next")
              asm.lda(rising)
              asm.beq("rt_music_swell_kept")
              # Climbing: held once it reaches the ceiling, unless that is full, where the voice stops by itself.
              asm.lda(at.call(SWELL_CEILING))
              asm.cmp(loudest)
              asm.bcs("rt_music_swell_count")
              asm.lda(volume)
              asm.cmp(at.call(SWELL_CEILING))
              asm.bcc("rt_music_swell_count")
              asm.bra("rt_music_swell_hold")
              # Held: struck lower if the ceiling came down, and let climb if it went up.
              asm.label("rt_music_swell_kept")
              asm.lda(volume)
              asm.cmp(at.call(SWELL_CEILING))
              asm.branch_long(:beq, "rt_music_swell_next")
              asm.bcs("rt_music_swell_hold")
              asm.lda(0)
              asm.sta(counted)
              asm.lda(1)
              asm.sta(rising)
              asm.lda(m::SWELL_ONWARDS)
              asm.bra("rt_music_swell_strike")
              asm.label("rt_music_swell_hold")
              asm.lda(at.call(SWELL_CEILING))
              asm.sta(volume)
              asm.lda(0)
              asm.sta(counted)
              asm.sta(rising)
              asm.lda(m::SWELL_HOLDS)
              asm.label("rt_music_swell_strike") # A = which list of the record's
              asm.clc
              asm.adc(record)
              asm.sta(at.call(SWELL_GROUPS))
              asm.lda(volume)
              asm.asl
              asm.clc
              asm.adc(at.call(SWELL_GROUPS))
              asm.tax
              asm.lda(asm.long_x("music_data"))
              asm.tax
              asm.jsr(asm.abs("rt_sound_group"))
              asm.ldy(at.call(SWELL_AT))
              asm.label("rt_music_swell_count")
              asm.lda(rising)
              asm.beq("rt_music_swell_next")
              asm.lda(volume)
              asm.cmp(loudest)
              asm.bcs("rt_music_swell_next")
              asm.lda(record)
              asm.tax
              asm.lda(asm.long_x("music_data", m::SWELL_STEP))
              asm.sta(at.call(SWELL_NEEDS))
              asm.lda(counted)
              asm.clc
              asm.adc(IR::Tunes::COUNTED_A_FRAME)
              asm.sta(counted)
              asm.label("rt_music_swell_climb")
              asm.lda(counted)
              asm.cmp(at.call(SWELL_NEEDS))
              asm.bcc("rt_music_swell_next")
              asm.sec
              asm.sbc(at.call(SWELL_NEEDS))
              asm.sta(counted)
              asm.lda(volume)
              asm.inc
              asm.sta(volume)
              asm.cmp(loudest)
              asm.bcc("rt_music_swell_climb")
              asm.label("rt_music_swell_next")
              asm.inc(at.call(SWELL_AT))
              asm.inc(at.call(SWELL_AT))
              asm.lda(at.call(SWELL_AT))
              asm.cmp(SNES::Music::CONSOLE_PARTS * 2)
              asm.branch_long(:bne, "rt_music_swell_voice")
              asm.rts

              # rt_music_stop_swell(channel): the game's own sound took the voice
              # (Reference::Player#game_sound_on).
              asm.label("rt_music_stop_swell")
              asm.lda(asm.direct(Sound::R0))
              asm.dec
              asm.asl
              asm.tay
              asm.lda(0)
              asm.sta(record)
              asm.rtl

              # rt_music_note_swell: the voice of the part at ENTRY counting as the note at NOTE sets,
              # from its loudness at the level, or holding no swell (Reference::Player#hold_swell_under_level).
              asm.label("rt_music_note_swell")
              asm.ldx(at.call(ENTRY))
              asm.lda(asm.long_x("music_data", m::CHANNEL))
              asm.dec
              asm.asl
              asm.tay
              emit_note_field(asm, memory, m::NOTE_SWELL)
              asm.sta(record)
              asm.beq("rt_music_note_swell_done")
              emit_note_field(asm, memory, m::NOTE_VOLUME, x_holds_note: true)
              asm.bit(m::SLIDES)
              asm.beq("rt_music_note_swell_counts")
              # A note that slides is left to climb: striking it again would start its slide over.
              asm.lda(0)
              asm.sta(record)
              asm.rts
              asm.label("rt_music_note_swell_counts")
              asm.and_a(m::RINGS_ALONE - 1)
              asm.jsr(asm.abs("rt_music_scaled"))
              asm.sta(volume)
              asm.lda(0)
              asm.sta(counted)
              asm.lda(1)
              asm.sta(rising)
              asm.label("rt_music_note_swell_done")
              asm.rts
            end

            # rt_music_shapes: every square note that steps its shapes given the shape of the frame it
            # is on, the voices in order, after the wobbles (Reference::Player#step_shapes). The
            # record holds a group for each of a note's four frames, nought where the shape stays.
            def emit_shapes(asm, at, memory)
              m = SNES::Music
              asm.label("rt_music_shapes")
              if holds?(memory) && !shares_voices?(memory)
                asm.lda(at.call(TUNE_HELD))
                asm.beq("rt_music_shapes_go")
                asm.rts
                asm.label("rt_music_shapes_go")
              end
              asm.stz(at.call(WOBBLE_AT))
              asm.label("rt_music_shapes_voice")
              asm.ldy(at.call(WOBBLE_AT))
              asm.lda(asm.abs_y(memory[SHAPE_RECORD]))
              asm.branch_long(:beq, "rt_music_shapes_next")
              emit_skip_voice_held_still(asm, at, memory, "rt_music_shapes_next", "rt_music_shapes_step")
              asm.lda(asm.abs_y(memory[SHAPE_FRAME]))
              asm.beq("rt_music_shapes_on") # a note's first frame is its head's
              asm.and_a(3)
              asm.asl
              asm.clc
              asm.adc(asm.abs_y(memory[SHAPE_RECORD]))
              asm.tax
              asm.lda(asm.long_x("music_data"))
              asm.beq("rt_music_shapes_on")
              asm.tax
              asm.jsr(asm.abs("rt_sound_group"))
              asm.ldy(at.call(WOBBLE_AT))
              asm.label("rt_music_shapes_on")
              asm.lda(asm.abs_y(memory[SHAPE_FRAME]))
              asm.inc
              asm.cmp(8)
              asm.bcc("rt_music_shapes_kept")
              asm.lda(4)
              asm.label("rt_music_shapes_kept")
              asm.sta(asm.abs_y(memory[SHAPE_FRAME]))
              asm.label("rt_music_shapes_next")
              asm.inc(at.call(WOBBLE_AT))
              asm.inc(at.call(WOBBLE_AT))
              asm.lda(at.call(WOBBLE_AT))
              asm.cmp(m::CONSOLE_PARTS * 2)
              asm.bne("rt_music_shapes_voice")
              asm.rts

              # rt_music_stop_shapes(channel): the game's own sound took the voice
              # (Reference::Player#game_sound_on).
              asm.label("rt_music_stop_shapes")
              asm.lda(asm.direct(Sound::R0))
              asm.dec
              asm.asl
              asm.tay
              asm.lda(0)
              asm.sta(asm.abs_y(memory[SHAPE_RECORD]))
              asm.rtl

              # rt_music_note_shapes: the voice of the part at ENTRY stepping as the note at NOTE
              # sets, or holding its shape (Reference::Player#set_voice).
              asm.label("rt_music_note_shapes")
              asm.ldx(at.call(ENTRY))
              asm.lda(asm.long_x("music_data", m::CHANNEL))
              asm.dec
              asm.asl
              asm.tay
              emit_note_field(asm, memory, m::NOTE_SHAPES)
              asm.sta(asm.abs_y(memory[SHAPE_RECORD]))
              asm.lda(0)
              asm.sta(asm.abs_y(memory[SHAPE_FRAME]))
              asm.rts
            end

            # rt_music_wobbles: every wobbling voice moved on a frame, the voices in order, once
            # everything due on the frame has played (Reference::Player#step_wobbles), as
            # IR::Tunes::Wobble#stepped counts it. A held tune's notes hold still.
            def emit_wobbles(asm, at, memory)
              m = SNES::Music
              asm.label("rt_music_wobbles")
              if holds?(memory) && !shares_voices?(memory)
                asm.lda(at.call(TUNE_HELD))
                asm.beq("rt_music_wobbles_go")
                asm.rts
                asm.label("rt_music_wobbles_go")
              end
              asm.stz(at.call(WOBBLE_AT))
              asm.label("rt_music_wobble_voice")
              asm.ldy(at.call(WOBBLE_AT))
              asm.lda(asm.abs_y(memory[WOBBLE_RECORD]))
              asm.branch_long(:beq, "rt_music_wobble_next")
              emit_skip_voice_held_still(asm, at, memory, "rt_music_wobble_next", "rt_music_wobble_moves")
              asm.lda(asm.abs_y(memory[WOBBLE_WAIT]))
              asm.beq("rt_music_wobble_going")
              asm.dec
              asm.sta(asm.abs_y(memory[WOBBLE_WAIT]))
              asm.bra("rt_music_wobble_next")
              asm.label("rt_music_wobble_going")
              asm.lda(asm.abs_y(memory[WOBBLE_LEFT]))
              asm.bne("rt_music_wobble_hold")
              asm.lda(asm.abs_y(memory[WOBBLE_RISING]))
              asm.eor(1)
              asm.sta(asm.abs_y(memory[WOBBLE_RISING]))
              asm.lda(asm.abs_y(memory[WOBBLE_RECORD]))
              asm.tax
              asm.lda(asm.long_x("music_data", m::WOBBLE_SPEED))
              asm.sta(asm.abs_y(memory[WOBBLE_LEFT]))
              asm.lda(asm.abs_y(memory[WOBBLE_RISING]))
              asm.beq("rt_music_wobble_down")
              asm.lda(asm.long_x("music_data", m::WOBBLE_UP))
              asm.bra("rt_music_wobble_turn")
              asm.label("rt_music_wobble_down")
              asm.lda(asm.long_x("music_data", m::WOBBLE_DOWN))
              asm.label("rt_music_wobble_turn")
              asm.tax
              asm.jsr(asm.abs("rt_sound_group"))
              asm.ldy(at.call(WOBBLE_AT))
              asm.label("rt_music_wobble_hold")
              asm.lda(asm.abs_y(memory[WOBBLE_LEFT]))
              asm.dec
              asm.sta(asm.abs_y(memory[WOBBLE_LEFT]))
              asm.label("rt_music_wobble_next")
              asm.inc(at.call(WOBBLE_AT))
              asm.inc(at.call(WOBBLE_AT))
              asm.lda(at.call(WOBBLE_AT))
              asm.cmp(m::CONSOLE_PARTS * 2)
              asm.bne("rt_music_wobble_voice")
              asm.rts

              # rt_music_stop_wobble(channel): the game's own sound took the voice, so no note of a
              # song's wobbles on it (Reference::Player#game_sound_on).
              asm.label("rt_music_stop_wobble")
              asm.lda(asm.direct(Sound::R0))
              asm.dec
              asm.asl
              asm.tay
              asm.lda(0)
              asm.sta(asm.abs_y(memory[WOBBLE_RECORD]))
              asm.rtl

              # rt_music_note_wobble: the voice of the part at ENTRY wobbling as the note at NOTE
              # sets, or holding still (Reference::Player#set_voice).
              asm.label("rt_music_note_wobble")
              asm.ldx(at.call(ENTRY))
              asm.lda(asm.long_x("music_data", m::CHANNEL))
              asm.dec
              asm.asl
              asm.tay
              asm.ldx(at.call(NOTE)) unless notes_apart?(memory)
              if slides?(memory)
                # A note that slides does not wobble: the word is its slide's record.
                emit_note_field(asm, memory, m::NOTE_VOLUME, x_holds_note: true)
                asm.bit(m::SLIDES)
                asm.beq("rt_music_note_wobble_says")
                asm.lda(0)
                asm.sta(asm.abs_y(memory[WOBBLE_RECORD]))
                asm.rts
                asm.label("rt_music_note_wobble_says")
              end
              emit_note_field(asm, memory, m::NOTE_WOBBLE, x_holds_note: true)
              asm.sta(asm.abs_y(memory[WOBBLE_RECORD]))
              asm.beq("rt_music_note_wobble_done")
              asm.tax
              asm.lda(asm.long_x("music_data", m::WOBBLE_WAITS))
              asm.sta(asm.abs_y(memory[WOBBLE_WAIT]))
              # A vibrato that carries takes the swing up where the voice's last wobble left it, which
              # is still here, however long ago it stopped (IR::Tunes::Wobble.starting).
              asm.lda(asm.long_x("music_data", m::WOBBLE_CARRIES))
              asm.bne("rt_music_note_wobble_done")
              asm.lda(0)
              asm.sta(asm.abs_y(memory[WOBBLE_LEFT]))
              asm.sta(asm.abs_y(memory[WOBBLE_RISING]))
              asm.label("rt_music_note_wobble_done")
              asm.rts
            end

            # rt_music_hold_tune, rt_music_release_tune: it stays where it is, or carries on
            # (Reference::Player#hold).
            def emit_tune_hold(asm, at)
              asm.label("rt_music_hold_tune")
              asm.lda(1)
              asm.sta(at.call(TUNE_HELD))
              asm.rtl
              asm.label("rt_music_release_tune")
              asm.stz(at.call(TUNE_HELD))
              asm.rtl
            end

            # rt_music_play(tune): play it from the next frame, unless it is playing already.
            # rt_music_play_now(tune): the same, and a tune that is starting plays its first frame
            # here (Reference::Player#start_song_here). rt_music_stop(): no tune.
            #
            # In a game that names a song at a row, a song named or stopped another way is no longer the
            # one named at a row (DriverWakes::SONG_AT_ROW).
            def emit_game_side(asm, at, memory)
              song_rows = DriverWakes.song_rows?(memory)
              asm.label("rt_music_play")
              asm.lda(asm.direct(Sound::R0))
              asm.sta(at.call(NAMED))
              asm.stz(at.call(DriverWakes::SONG_AT_ROW)) if song_rows
              asm.rtl

              asm.label("rt_music_play_now")
              asm.lda(asm.direct(Sound::R0))
              asm.sta(at.call(NAMED))
              asm.stz(at.call(DriverWakes::SONG_AT_ROW)) if song_rows
              # The tune named, caught up with here: one that starts plays its first frame.
              asm.label("rt_music_start_here")
              asm.jsr(asm.abs("rt_music_switch"))
              asm.beq("rt_music_start_here_done")
              asm.lda(at.call(PLAYING))
              asm.beq("rt_music_start_here_done")
              asm.jsr(asm.abs("rt_music_song_frame"))
              asm.label("rt_music_start_here_done")
              asm.rtl

              asm.label("rt_music_stop")
              asm.stz(at.call(NAMED))
              asm.stz(at.call(DriverWakes::SONG_AT_ROW)) if song_rows
              asm.inc(at.call(STOPS))
              asm.rtl

              # rt_music_play_from_list(which, list): the song at place +which+ of song list +list+
              # (SNES::Music#list_number), from the next frame; a place outside the list leaves the
              # music as it is (Reference::Player#request_song_at). rt_music_play_from_list_now: the
              # same, and a song it names that is starting plays its first frame here.
              asm.label("rt_music_play_from_list")
              asm.jsr(asm.abs("rt_music_name_from_list"))
              asm.rtl

              asm.label("rt_music_play_from_list_now")
              asm.jsr(asm.abs("rt_music_name_from_list"))
              asm.bne("rt_music_start_here")
              asm.rtl

              # rt_music_name_from_list: NAMED = the song at place R0 (32 bits) of list R1, and A = 1;
              # or A = nought, and nothing named, for a place outside the list.
              asm.label("rt_music_name_from_list")
              asm.lda(asm.direct(Sound::R0 + 2))
              asm.bne("rt_music_name_from_list_outside") # below nought, or far past any list's end
              asm.lda(asm.direct(Sound::R1))
              asm.asl
              asm.clc
              asm.adc(asm.long("music_data", SNES::Music::LISTS_AT))
              asm.tax
              asm.lda(asm.long_x("music_data"))
              asm.sta(at.call(LIST))
              asm.tax
              asm.lda(asm.direct(Sound::R0))
              asm.cmp(asm.long_x("music_data")) # how many songs the list holds
              asm.bcs("rt_music_name_from_list_outside")
              asm.asl
              asm.clc
              asm.adc(at.call(LIST))
              asm.tax
              asm.lda(asm.long_x("music_data", 2))
              asm.sta(at.call(NAMED))
              asm.stz(at.call(DriverWakes::SONG_AT_ROW)) if song_rows
              asm.lda(1)
              asm.rts
              asm.label("rt_music_name_from_list_outside")
              asm.lda(0)
              asm.rts
            end

            # rt_music_frame: one frame of the player (Sound's rt_sound_frame plays one for each frame
            # the pass just ended took) — with sound effects, Reference::Player#advance's order: the
            # tune caught up with, the effects that outrank it, its parts, and the other effects
            # (Effects).
            #
            # In a game whose sound effects are on a timer, the timer moves on first (+clock_step+, its
            # step), and each side of the tune is two passes over the effects (#emit_effect_pass): what
            # was asked for starts, and then, on a frame with a tick, every effect moves on that tick.
            def emit_frames(asm, at, sharing, memory, clock_step = nil, tempo_step = nil)
              strikes = clock_step && memory.reserved?(Strikes::FROM_SENT)
              tempo_step = nil unless clock_step
              asm.label("rt_music_frame")
              asm.jsr(asm.abs("rt_music_switch"))
              asm.jsl(asm.long("rt_strikes_mark")) if strikes
              Strikes.emit_first_offset(asm, memory, EFFECT_CLOCK, clock_step) if strikes
              Strikes.emit_tick_offset_kept(asm, memory) if strikes && !tempo_step
              emit_step_effect_clock(asm, at, clock_step) if clock_step
              emit_find_first_tick(asm, at, memory, clock_step, tempo_step, strikes) if tempo_step
              emit_effect_pass(asm, at, memory, "rt_sfx_above", clock_step, strikes: strikes) if sharing
              asm.lda(at.call(PLAYING))
              asm.beq("rt_music_frame_played")
              asm.jsr(asm.abs("rt_music_song_frame"))
              asm.label("rt_music_frame_played")
              emit_effect_pass(asm, at, memory, "rt_sfx_below", clock_step, strikes: strikes) if sharing
              if sharing && clock_step && IR::Tunes.most_ticks_a_frame(clock_step) > 1
                tempo_step ? emit_later_interrupts(asm, at, memory, clock_step, tempo_step, strikes) : emit_later_ticks(asm, at, memory, clock_step, strikes)
              end
              emit_frame_end(asm, memory, strikes: strikes)
            end

            # What every frame ends with, inline: the notes that swell, slide, wobble and step their shapes
            # moved on, the sound unit told the frame's strikes are over, and back.
            def emit_frame_end(asm, memory, strikes:)
              asm.jsr(asm.abs("rt_music_swells")) if swells?(memory)
              asm.jsr(asm.abs("rt_music_slides")) if slides?(memory)
              asm.jsr(asm.abs("rt_music_wobbles")) if wobbles?(memory)
              asm.jsr(asm.abs("rt_music_shapes")) if steps_shapes?(memory)
              asm.jsl(asm.long("rt_strikes_until_now")) if strikes
              asm.rts
            end

            # The sound effects' timer moved on a frame, inline: the step's low 16 bits added to its
            # count (EFFECT_CLOCK), and EFFECT_TICKED the frame's ticks, the step's whole counts and the
            # carry.
            def emit_step_effect_clock(asm, at, step)
              asm.lda(at.call(EFFECT_CLOCK))
              asm.clc
              asm.adc(step & 0xFFFF)
              asm.sta(at.call(EFFECT_CLOCK))
              asm.lda(step >> 16) # LDA leaves the carry
              asm.adc(0)
              asm.sta(at.call(EFFECT_TICKED))
            end

            # A call of one of the passes over the effects, +routine+, inline. When they are on a timer it
            # is two: one that starts what was asked for at once, as a sound driver strikes an effect's
            # first note the moment it is told (EFFECTS_STARTING, Effects#emit_frame), and then, past it on
            # a frame the effects' timer has no tick, one that moves every effect on the tick. With
            # +strikes+ the pass's notes are struck inside the frame (Strikes), the starting pass's at
            # the frame's start, and UNTIL_NOW follows what each sent. The sound unit does its list in the
            # order it was told, so the starting pass below the tune, told after the tick's pass above it,
            # is struck at that tick where the pass above sent something for it.
            def emit_effect_pass(asm, at, memory, routine, clock_step, strikes: false)
              unless clock_step
                asm.jsr(asm.abs(routine))
                return
              end

              asm.lda(1)
              asm.sta(at.call(EFFECTS_STARTING))
              if strikes && memory.reserved?(Strikes::START_OFFSET)
                asm.lda(asm.abs(memory[Strikes::START_OFFSET]))
                asm.sta(asm.abs(memory[Strikes::OFFSET]))
              elsif strikes
                asm.stz(asm.abs(memory[Strikes::OFFSET]))
              end
              asm.jsr(asm.abs(routine))
              asm.jsl(asm.long("rt_strikes_close")) if strikes
              asm.stz(at.call(EFFECTS_STARTING))
              asm.lda(at.call(EFFECT_TICKED))
              asm.beq("#{routine}_untimed")
              Strikes.emit_tick_offset_taken(asm, memory) if strikes
              asm.jsr(asm.abs(routine))
              asm.jsl(asm.long("rt_strikes_close")) if strikes
              asm.label("#{routine}_untimed")
            end

            # Each later tick of a frame the effects' timer ticks more than once on, inline after the
            # first's pass below the tune: both passes again (IR::Tunes, "Several ticks in one frame"),
            # with +strikes+ each a tick further into the frame.
            def emit_later_ticks(asm, at, memory, step, strikes)
              asm.label("rt_sfx_later_tick")
              asm.lda(at.call(EFFECT_TICKED))
              asm.branch_long(:beq, "rt_sfx_later_ticks_done")
              asm.dec
              asm.sta(at.call(EFFECT_TICKED))
              asm.branch_long(:beq, "rt_sfx_later_ticks_done")
              Strikes.emit_next_offset(asm, memory, step) if strikes
              asm.jsr(asm.abs("rt_sfx_above"))
              asm.jsl(asm.long("rt_strikes_close")) if strikes
              asm.jsr(asm.abs("rt_sfx_below"))
              asm.jsl(asm.long("rt_strikes_close")) if strikes
              asm.brl("rt_sfx_later_tick")
              asm.label("rt_sfx_later_ticks_done")
            end

            # With the tempo counted on a driver's own interrupt (IR::Tunes.effect_tempo_step), inline after
            # the clock has moved on: EFFECT_TICKED holds the frame's interrupts, and each in turn adds the
            # tempo's step to its count until one comes round, which is the frame's first tick. EFFECT_TICKED
            # is left the interrupts from that one on, nought for a frame with no tick; with +strikes+, the
            # starting pass is struck on the frame's first interrupt (START_OFFSET, the frame's start where
            # it has none) and the tick on its own (TICK_OFFSET). An effect started this frame moves on with
            # that tick unless it is on the first interrupt, the one it started on (STARTED_MOVE_ON).
            def emit_find_first_tick(asm, at, memory, clock_step, tempo_step, strikes)
              asm.stz(at.call(STARTED_MOVE_ON))
              if strikes
                asm.lda(at.call(EFFECT_TICKED))
                asm.bne("rt_sfx_some_interrupt")
                asm.stz(asm.abs(memory[Strikes::OFFSET]))
                asm.label("rt_sfx_some_interrupt")
                asm.lda(asm.abs(memory[Strikes::OFFSET]))
                asm.sta(asm.abs(memory[Strikes::START_OFFSET]))
              end
              asm.label("rt_sfx_interrupt")
              asm.lda(at.call(EFFECT_TICKED))
              asm.beq("rt_sfx_interrupts_found")
              emit_step_effect_tempo(asm, at, tempo_step, memory)
              asm.bcs("rt_sfx_interrupts_found")
              asm.dec(at.call(EFFECT_TICKED))
              asm.lda(1)
              asm.sta(at.call(STARTED_MOVE_ON))
              Strikes.emit_next_offset(asm, memory, clock_step) if strikes
              asm.bra("rt_sfx_interrupt")
              asm.label("rt_sfx_interrupts_found")
              Strikes.emit_tick_offset_kept(asm, memory) if strikes
            end

            # A tune starting sets the effects' tempo count where a driver's song start does
            # (IR::Tunes.effect_count_at_song_start), inline, and counts it at that until it next comes round
            # (TEMPO_NOW). The frame's ticks are then counted from there.
            def emit_tick_count_at_song_start(asm, at, count)
              asm.lda(count)
              asm.sta(at.call(EFFECT_TEMPO))
              asm.sta(at.call(TEMPO_NOW))
            end

            # The tempo's count moved on an interrupt, inline, the carry set where it comes round: a tick. It
            # adds +step+, or for :tune the step of the song playing from "tune_tempo_steps", a word a song by
            # its number, nought for none (IR::Tunes.tune_tempo_steps); and where a song's start set what it
            # adds until it comes round (TEMPO_NOW), that, put back to nought as it does. Uses X.
            def emit_step_effect_tempo(asm, at, step, memory = nil)
              # A step of a whole count (the effects tick as often as the interrupt comes) leaves the count
              # where it was and sets the carry: a tick on every interrupt.
              whole_count = step.is_a?(Integer) && step >= IR::Tunes::CLOCK_MODULUS
              unless memory&.reserved?(TEMPO_NOW)
                return asm.sec if whole_count

                asm.lda(at.call(EFFECT_TEMPO))
                asm.clc
                asm.adc(step)
                asm.sta(at.call(EFFECT_TEMPO))
                return
              end

              asm.lda(at.call(TEMPO_NOW))
              asm.bne(stepped = "rt_sfx_tempo_stepped_#{asm.here}")
              kept = "rt_sfx_tempo_kept_#{asm.here}"
              if whole_count
                asm.sec
                asm.bra(kept)
              elsif step == :tune
                asm.lda(at.call(PLAYING))
                asm.asl
                asm.tax
                asm.lda(asm.long_x("tune_tempo_steps"))
              else
                asm.lda(step)
              end
              asm.label(stepped)
              asm.clc
              asm.adc(at.call(EFFECT_TEMPO))
              asm.sta(at.call(EFFECT_TEMPO))
              asm.bcc(kept)
              asm.stz(at.call(TEMPO_NOW)) # STZ leaves the carry
              asm.label(kept)
            end

            # "tune_tempo_steps": what the effects' tempo count adds while each song plays, a word for no song
            # and then one a song, in the order declared (IR::Tunes.tune_tempo_steps).
            def emit_tune_tempo_steps(asm, steps)
              asm.label("tune_tempo_steps")
              asm.data_words(0, *steps)
            end

            # ...and each interrupt after the first tick's, inline after its pass below the tune: the tempo
            # moved on, and where it comes round, both passes again with an effect started this frame
            # moving on too, with +strikes+ each on its interrupt.
            def emit_later_interrupts(asm, at, memory, clock_step, tempo_step, strikes)
              asm.lda(1)
              asm.sta(at.call(STARTED_MOVE_ON))
              asm.label("rt_sfx_later_interrupt")
              asm.lda(at.call(EFFECT_TICKED))
              asm.branch_long(:beq, "rt_sfx_later_interrupts_done")
              asm.dec
              asm.sta(at.call(EFFECT_TICKED))
              asm.branch_long(:beq, "rt_sfx_later_interrupts_done")
              Strikes.emit_next_offset(asm, memory, clock_step) if strikes
              emit_step_effect_tempo(asm, at, tempo_step, memory)
              asm.bcc("rt_sfx_later_interrupt")
              asm.jsr(asm.abs("rt_sfx_above"))
              asm.jsl(asm.long("rt_strikes_close")) if strikes
              asm.jsr(asm.abs("rt_sfx_below"))
              asm.jsl(asm.long("rt_strikes_close")) if strikes
              asm.bra("rt_sfx_later_interrupt")
              asm.label("rt_sfx_later_interrupts_done")
            end

            # rt_music_switch: caught up with the tune the game names (Reference::Player#switch_to_wanted_song).
            # A is 1 when that changed what is playing, nought when not.
            def emit_switch(asm, at, memory, level_at, sharing, recorded, count_at_song_start = nil)
              asm.label("rt_music_switch")
              asm.lda(at.call(ENDED))
              asm.beq("rt_music_switch_live")
              asm.cmp(at.call(NAMED))
              asm.bne("rt_music_switch_forget")
              asm.lda(at.call(STOPS))
              asm.cmp(at.call(STOPS_SEEN))
              asm.bne("rt_music_switch_forget")
              # Still named, and no stop since: the tune that ended stays quiet.
              asm.lda(at.call(PLAYING))
              asm.beq("rt_music_switch_ended")
              asm.jsr(asm.abs("rt_music_quiet"))
              asm.label("rt_music_switch_ended")
              asm.stz(at.call(PLAYING))
              asm.lda(0)
              asm.rts
              asm.label("rt_music_switch_forget")
              asm.stz(at.call(ENDED))
              asm.label("rt_music_switch_live")
              asm.lda(at.call(NAMED))
              asm.cmp(at.call(PLAYING))
              asm.bne("rt_music_switch_change")
              asm.lda(at.call(STOPS))
              asm.cmp(at.call(STOPS_SEEN))
              asm.bne("rt_music_switch_change")
              asm.lda(0)
              asm.rts
              asm.label("rt_music_switch_change")
              asm.stz(at.call(TUNE_HELD)) if holds?(memory)
              asm.lda(at.call(STOPS))
              asm.sta(at.call(STOPS_SEEN))
              asm.lda(at.call(PLAYING))
              asm.beq("rt_music_switch_quiet")
              asm.jsr(asm.abs("rt_music_quiet"))
              asm.label("rt_music_switch_quiet")
              asm.lda(at.call(NAMED))
              asm.sta(at.call(PLAYING))
              asm.beq("rt_music_switch_changed")
              asm.dec # the tune's word in the table of songs, whose place is at SONGS_AT
              asm.asl
              asm.clc
              asm.adc(asm.long("music_data", SNES::Music::SONGS_AT))
              asm.tax
              asm.lda(asm.long_x("music_data"))
              asm.sta(at.call(SONG))
              asm.stz(at.call(FRAME))
              asm.stz(at.call(AGAIN))
              emit_tick_count_at_song_start(asm, at, count_at_song_start) if count_at_song_start
              asm.jsr(asm.abs("rt_music_from_the_top"))
              asm.label("rt_music_switch_changed")
              asm.lda(1)
              asm.rts

              asm.label("rt_music_from_the_top")
              SNES::Music::PARTS.times { |p| asm.stz(at.call(CURSORS, p * 2)) }
              asm.lda(at.call(FRAME)) # a walk now, to find where each part's notes begin
              asm.sta(at.call(NEXT_NOTE_FRAME))
              asm.rts

              # The playing tune stops (Reference::Player#silence_song; SONG is still the tune's): the
              # voices its parts play on let go — but one a sound effect holds, which stays the
              # effect's — every voice the tune held free, no note held, and the tune's own stop
              # logged (Music.stop_entry).
              asm.label("rt_music_quiet")
              asm.jsl(asm.long("rt_recordings_release_music")) if recorded # the places its parts hold
              emit_tune_voices_stop_changing(asm, at, memory)
              if level_at
                SNES::Music::PARTS.times do |p|
                  asm.stz(asm.abs(memory[HELD], p * 2))
                  asm.stz(asm.abs(memory[HELD_IN], p * 2))
                  asm.stz(asm.abs(memory[HELD_PLACE], p * 2)) if recorded # the next tune's part may be a console voice's
                end
                asm.stz(at.call(HELD_END))
              end
              asm.ldx(at.call(SONG))
              asm.lda(asm.long_x("music_data", SNES::Music::VOICES))
              asm.sta(asm.direct(Sound::R0))
              Effects.emit_release_tune_voices(asm, memory) if sharing
              asm.lda(asm.direct(Sound::R0))
              asm.sta(asm.direct(Sound::R1))
              asm.lda(Sound::SET_KEY_OFF_BITS)
              asm.jsl(asm.long("rt_sound_command"))
              asm.ldx(at.call(SONG))
              asm.lda(asm.long_x("music_data", SNES::Music::STOP_LOG))
              asm.tax
              asm.jmp(asm.abs("rt_sound_group"))
            end

            # rt_music_recorded_note: the note at NOTE of a part that plays a recording, A its channel
            # (SNES::Music::RECORDED_CHANNEL on): a note takes a place for the part (rt_recordings_note),
            # and logs itself if it found one; a rest gives the part's place back and logs itself
            # whether the part had one or not (Reference::Player#play_song_frame).
            def emit_recorded_note(asm, at, memory, level_at)
              m = SNES::Music
              asm.label("rt_music_recorded_note")
              asm.sec
              asm.sbc(m::RECORDED_CHANNEL - 1) # the part's own number in Recordings' places
              asm.sta(asm.direct(Sound::R1))
              asm.sta(at.call(NOTE_OWNER)) if level_at
              emit_note_field(asm, memory, m::NOTE_RECORDING)
              asm.bne("rt_music_recorded_note_plays")
              asm.lda(asm.direct(Sound::R1))
              asm.sta(asm.direct(Sound::R0))
              asm.jsl(asm.long("rt_recordings_note_release"))
              asm.bra("rt_music_recorded_note_log")
              asm.label("rt_music_recorded_note_plays")
              if memory.reserved?(Recordings::GLIDES)
                asm.bpl("rt_music_recorded_note_strikes")
                asm.and_a(m::GLIDES - 1)
                asm.dec
                asm.sta(asm.direct(Sound::R0))
                asm.jsl(asm.long("rt_recordings_glide"))
                asm.cmp(0)
                asm.branch_long(:beq, "rt_music_recorded_note_done")
                asm.brl("rt_music_recorded_note_log")
                asm.label("rt_music_recorded_note_strikes")
              end
              asm.dec
              asm.sta(asm.direct(Sound::R0))
              asm.ldx(at.call(SONG))
              asm.lda(asm.long_x("music_data", m::RANK))
              asm.inc # above the game's own sounds, at nought
              asm.sta(asm.direct(Sound::R2))
              asm.jsl(asm.long("rt_recordings_note"))
              asm.cmp(0)
              asm.branch_long(:beq, "rt_music_recorded_note_done") # no place: not heard
              asm.label("rt_music_recorded_note_log")
              emit_note_field(asm, memory, m::NOTE_HEAD)
              asm.tax
              emit_log_of_group(asm)
              emit_recorded_note_level(asm, at, memory) if level_at
              asm.label("rt_music_recorded_note_done")
              asm.rts
            end

            # The heard recorded note at NOTE under the music volume (Reference::Player#record_note_volume):
            # the part's record held for a new level to reach, nought for a rest, the part in HELD_ORDER,
            # and its loudness at the level given to its place and logged.
            def emit_recorded_note_level(asm, at, memory)
              m = SNES::Music
              asm.lda(at.call(PART))
              asm.asl
              asm.tay
              emit_note_field(asm, memory, m::NOTE_WOBBLE)
              asm.sta(at.call(LOUDNESS_TABLE))
              emit_note_field(asm, memory, m::NOTE_RECORDING, x_holds_note: true)
              asm.beq("rt_music_recorded_level_rest")
              asm.lda(at.call(LOUDNESS_TABLE))
              asm.label("rt_music_recorded_level_rest")
              asm.sta(asm.abs_y(memory[HELD]))
              asm.lda(at.call(NOTE_OWNER))
              asm.sta(asm.abs_y(memory[HELD_OWNER]))
              asm.lda(asm.abs(memory[Recordings::PLACE])) # the place the note took, or the one it glides in
              asm.inc
              asm.sta(asm.abs_y(memory[HELD_PLACE]))
              asm.lda(asm.abs_y(memory[HELD_IN]))
              asm.bne("rt_music_recorded_level_listed")
              asm.lda(1)
              asm.sta(asm.abs_y(memory[HELD_IN]))
              asm.ldx(at.call(HELD_END))
              asm.lda(at.call(PART))
              asm.sta(asm.abs_x(memory[HELD_ORDER]))
              asm.inx
              asm.inx
              asm.stx(at.call(HELD_END))
              asm.label("rt_music_recorded_level_listed")
              emit_level_entry(asm, at)
              emit_note_field(asm, memory, m::NOTE_RECORDING)
              asm.beq("rt_music_recorded_level_log")
              asm.ldx(at.call(LOUDNESS))
              asm.lda(asm.long_x("music_data", m::LEVEL_VOLUMES))
              asm.sta(asm.direct(Sound::R0))
              asm.jsl(asm.long("rt_recordings_loud"))
              asm.label("rt_music_recorded_level_log")
              asm.ldx(at.call(LOUDNESS))
              asm.lda(asm.long_x("music_data"))
              asm.tax
              emit_log_of_group(asm)
            end

            # The entry a group logs put in the sound log, for a group known to be that entry and
            # nothing more, X where it is: a recorded note's head and its loudness at a level
            # (SongTable#recorded_note_layout, #recorded_level_record). Walking such a group a command
            # at a time (rt_sound_group) takes several times the instructions, and a chord under a
            # falling music volume logs two for every part.
            def emit_log_of_group(asm)
              asm.lda(asm.long_x("music_data", SNES::Music::COMMAND_FIRST))
              asm.sta(asm.direct(Sound::R0))
              asm.jsl(asm.long("rt_sound_log"))
            end

            # LOUDNESS = where the level's entry is in the record at LOUDNESS_TABLE.
            def emit_level_entry(asm, at)
              asm.lda(at.call(LEVEL_SET))
              asm.eor(IR::Tunes::FULL_LEVEL)
              asm.asl
              asm.clc
              asm.adc(at.call(LOUDNESS_TABLE))
              asm.sta(at.call(LOUDNESS))
            end

            # rt_music_song_frame: each part's note whose frame has come, then the frame on
            # (Reference::Player#play_song_frame and #advance_song_frame).
            def emit_song_frame(asm, at, memory, level_at, sharing, recorded)
              m = SNES::Music
              asm.label("rt_music_song_frame")
              asm.ldx(at.call(SONG))
              asm.lda(asm.long_x("music_data", m::PART_COUNT))
              asm.sta(at.call(PARTS_IN))
              asm.jsr(asm.abs("rt_music_relevel")) if level_at
              if holds?(memory) # a tune held stays on this frame, and no note of it starts
                asm.lda(at.call(TUNE_HELD))
                asm.branch_long(:bne, "rt_music_song_frame_done")
              end
              # Most frames start no note, so the parts are walked only on the frame the next is due.
              asm.lda(at.call(FRAME))
              asm.cmp(at.call(NEXT_NOTE_FRAME))
              asm.branch_long(:bne, "rt_music_parts_done")
              asm.lda(NO_NOTE_DUE)
              asm.sta(at.call(NEXT_NOTE_FRAME))
              asm.stz(at.call(PART))
              asm.label("rt_music_part")
              asm.lda(at.call(PART))
              asm.cmp(at.call(PARTS_IN))
              asm.branch_long(:bcs, "rt_music_parts_done")
              asm.jsr(asm.abs("rt_music_entry"))
              asm.lda(at.call(AGAIN))
              asm.beq("rt_music_part_pass")
              m::AGAIN.times { asm.inx }
              asm.label("rt_music_part_pass")
              asm.lda(asm.long_x("music_data", m::NOTE_COUNT))
              asm.sta(at.call(COUNT))
              asm.lda(asm.long_x("music_data", m::NOTES_AT))
              asm.sta(at.call(LIST))
              asm.lda(at.call(PART))
              asm.asl
              asm.tay
              asm.lda(asm.abs_y(memory[CURSORS]))
              asm.cmp(at.call(COUNT))
              asm.branch_long(:bcs, "rt_music_part_next")
              emit_frame_of_note_at_cursor(asm, at, memory) # the next note: its frame, and where its group is
              asm.cmp(at.call(FRAME))
              asm.beq("rt_music_part_note_due")
              emit_next_note_frame_kept(asm, at)
              asm.brl("rt_music_part_next")
              asm.label("rt_music_part_note_due")
              if notes_apart?(memory)
                asm.jsr(asm.abs("rt_music_note_copy_pointed"))
              else
                asm.stx(at.call(NOTE))
              end
              if recorded # a part that plays a recording: its note in Recordings' places
                asm.ldx(at.call(ENTRY))
                asm.lda(asm.long_x("music_data", m::CHANNEL))
                asm.cmp(m::RECORDED_CHANNEL)
                asm.bcc("rt_music_part_console")
                asm.jsr(asm.abs("rt_music_recorded_note"))
                asm.brl("rt_music_part_passed")
                asm.label("rt_music_part_console")
              end
              if sharing
                # A voice a sound effect holds with a higher rank: the part carries on in time,
                # silent here (Reference::Player#play_song_frame).
                asm.ldx(at.call(SONG))
                asm.lda(asm.long_x("music_data", m::RANK))
                Effects.emit_claim_call(asm, memory)
                asm.branch_long(:beq, "rt_music_part_passed")
              end
              emit_note_field(asm, memory, m::NOTE_HEAD)
              asm.tax
              asm.jsr(asm.abs("rt_sound_group"))
              emit_note_loudness(asm, at, memory) if level_at
              emit_note_field(asm, memory, m::NOTE_TAIL)
              asm.tax
              asm.jsr(asm.abs("rt_sound_group"))
              emit_note_changes(asm, memory)
              asm.label("rt_music_part_passed")
              asm.lda(at.call(PART))
              asm.asl
              asm.tax
              asm.inc(asm.abs_x(memory[CURSORS]))
              asm.lda(asm.abs_x(memory[CURSORS])) # the part's note after this one: its frame, if it has one
              asm.cmp(at.call(COUNT))
              asm.bcs("rt_music_part_next")
              emit_frame_of_note_at_cursor(asm, at, memory)
              asm.cmp(at.call(FRAME))
              asm.beq("rt_music_part_next") # one note a part a frame, as Reference::Player#play_song_frame
              emit_next_note_frame_kept(asm, at)
              asm.label("rt_music_part_next")
              asm.inc(at.call(PART))
              asm.brl("rt_music_part")

              # rt_music_entry: ENTRY and X = where part PART's entry is.
              asm.label("rt_music_entry")
              asm.lda(at.call(PART))
              emit_times(asm, m::PART_BYTES)
              asm.clc
              asm.adc(at.call(SONG))
              asm.clc
              asm.adc(m::RECORD_BYTES)
              asm.sta(at.call(ENTRY))
              asm.tax
              asm.rts

              emit_recorded_note(asm, at, memory, level_at) if recorded

              asm.label("rt_music_parts_done")
              asm.inc(at.call(FRAME))
              asm.ldx(at.call(SONG))
              asm.lda(at.call(FRAME))
              asm.cmp(asm.long_x("music_data", m::LENGTH))
              asm.bcc("rt_music_song_frame_done")
              asm.lda(asm.long_x("music_data", m::PLAYS_ONCE))
              asm.beq("rt_music_round")
              asm.lda(at.call(PLAYING)) # a tune that plays once: ended
              asm.sta(at.call(ENDED))
              asm.rts
              asm.label("rt_music_round")
              asm.lda(asm.long_x("music_data", m::LOOP_FRAME))
              asm.sta(at.call(FRAME))
              asm.lda(1)
              asm.sta(at.call(AGAIN))
              asm.jsr(asm.abs("rt_music_from_the_top"))
              asm.label("rt_music_song_frame_done")
              asm.rts
            end

            # A = the frame of the note the cursor in A points to in the part's list at LIST. With the
            # notes in the table, X = where the note is; with them apart, NOTE_POINTER points to it,
            # and rt_music_note_copy_pointed copies it once it is due.
            def emit_frame_of_note_at_cursor(asm, at, memory)
              m = SNES::Music
              unless notes_apart?(memory)
                emit_times(asm, m::NOTE_BYTES)
                asm.clc
                asm.adc(at.call(LIST))
                asm.tax
                asm.lda(asm.long_x("music_data", m::NOTE_FRAME))
                return
              end

              asm.clc
              asm.adc(at.call(LIST))
              asm.jsr(asm.abs("rt_music_note_point"))
              asm.ldy(m::NOTE_FRAME)
              asm.lda(asm.ind_long_y(memory[NOTE_POINTER]))
            end

            # With a note's frame in A and the carry from comparing it with FRAME: kept in
            # NEXT_NOTE_FRAME if it is ahead of FRAME and sooner than the one kept.
            def emit_next_note_frame_kept(asm, at)
              kept = asm.here
              asm.bcc("rt_music_next_note_kept_#{kept}")
              asm.cmp(at.call(NEXT_NOTE_FRAME))
              asm.bcs("rt_music_next_note_kept_#{kept}")
              asm.sta(at.call(NEXT_NOTE_FRAME))
              asm.label("rt_music_next_note_kept_#{kept}")
            end

            # A note's loudness, between its head and its tail (SNES::Music#part_layout): its volume as
            # written held for a new level to reach, if its voice holds one, and its loudness at the
            # level written and logged.
            def emit_note_loudness(asm, at, memory)
              m = SNES::Music
              emit_note_field(asm, memory, m::NOTE_VOLUME)
              asm.and_a(m::PLAIN_VOLUME | m::LEFT_ONLY | m::RIGHT_ONLY)
              asm.pha
              # A note that fades by itself is not held for a new level: one struck again would
              # start its fade over (IR::Tunes.changes_by_itself?), so the level reaches its next note.
              emit_note_field(asm, memory, m::NOTE_VOLUME, x_holds_note: true)
              asm.bit(m::RINGS_ALONE)
              asm.beq("rt_music_note_may_hold")
              asm.ldx(at.call(ENTRY))
              asm.lda(asm.long_x("music_data", m::CHANNEL))
              asm.jsr(asm.abs("rt_music_unhold"))
              asm.bra("rt_music_note_not_held")
              asm.label("rt_music_note_may_hold")
              asm.ldx(at.call(ENTRY))
              asm.lda(asm.long_x("music_data", m::HOLDS))
              asm.beq("rt_music_note_not_held")
              asm.lda(at.call(PART))
              asm.asl
              asm.tay
              asm.lda(asm.stack(1))
              asm.sta(asm.abs_y(memory[HELD]))
              asm.lda(asm.abs_y(memory[HELD_IN]))
              asm.bne("rt_music_note_not_held") # in the list already, where it first came
              asm.lda(1)
              asm.sta(asm.abs_y(memory[HELD_IN]))
              asm.ldx(at.call(HELD_END))
              asm.lda(at.call(PART))
              asm.sta(asm.abs_x(memory[HELD_ORDER]))
              asm.inx
              asm.inx
              asm.stx(at.call(HELD_END))
              asm.label("rt_music_note_not_held")
              asm.pla
              if swells?(memory)
                # A note that swells logs its loudness and writes nothing: it stays at full volume, climbing.
                asm.sta(at.call(LOUDNESS))
                emit_note_field(asm, memory, m::NOTE_SWELL)
                asm.beq("rt_music_note_plain")
                asm.sta(at.call(SWELL_GROUPS))
                asm.lda(at.call(LOUDNESS))
                asm.and_a(m::PLAIN_VOLUME)
                asm.jsr(asm.abs("rt_music_scaled"))
                asm.asl
                asm.clc
                asm.adc(at.call(SWELL_GROUPS))
                asm.clc
                asm.adc(m::SWELL_STARTS)
                asm.tax
                asm.lda(asm.long_x("music_data"))
                asm.tax
                asm.jsr(asm.abs("rt_sound_group"))
                asm.bra("rt_music_note_loud")
                asm.label("rt_music_note_plain")
                asm.lda(at.call(LOUDNESS))
              end
              asm.jsr(asm.abs("rt_music_loudness"))
              asm.label("rt_music_note_loud") if swells?(memory)
            end

            # The music volume moved (Reference::Player#apply_music_volume): at the start of a frame
            # of the tune, before any note, every part whose voice holds a note writes and logs its
            # loudness at the new level, in the order the parts first took their voices (HELD_ORDER) —
            # the order of the parts, since every part's first time round starts with an event at
            # frame 0 (IR::Tunes.loop_passes), until a sound effect takes one.
            #
            # rt_music_unhold: the playing tune's part on channel A taken out of HELD_ORDER, its note
            # no longer held, as a sound effect takes its voice (Reference::Player#play_effect_frame).
            #
            # rt_music_loudness: the part at ENTRY's loudness group for the volume in A at the level.
            # rt_music_scaled: A = the volume in A at the level (IR::Tunes.scaled_volume), the level
            # times the volume by adding, and a shift.
            # A part that plays a recording, its record on the stack and its entry in X: its sounding
            # note's place given the new loudness, and logged only if it has one
            # (Reference::Mixer#rescale_music). On to the next part.
            #
            # Eight parts take a new level on one frame, and that frame may be one a chord starts on,
            # which is the longest the music has. So a recorded part's turn here looks nothing up that
            # was known when its note started: the place the note took and the number Recordings knows
            # the part by were kept then (HELD_PLACE, HELD_OWNER), its record is in HELD, and what it
            # logs is one entry read straight from that record.
            def emit_relevel_recorded_part(asm, at, memory)
              m = SNES::Music
              asm.ldx(asm.abs_y(memory[HELD_PLACE]))
              asm.beq("rt_music_relevel_console") # a part on a console voice, A still what it holds
              asm.stx(asm.direct(Sound::R2))
              asm.clc
              asm.adc(at.call(LEVEL_TWICE))
              asm.sta(at.call(LOUDNESS))
              asm.tax
              asm.lda(asm.long_x("music_data", m::LEVEL_VOLUMES))
              asm.sta(asm.direct(Sound::R1))
              asm.lda(asm.abs_y(memory[HELD_OWNER]))
              asm.sta(asm.direct(Sound::R0))
              asm.jsl(asm.long("rt_recordings_rescale_place"))
              asm.cmp(0)
              asm.beq("rt_music_relevel_next")
              asm.ldx(at.call(LOUDNESS))
              asm.lda(asm.long_x("music_data"))
              asm.tax
              emit_log_of_group(asm)
              asm.bra("rt_music_relevel_next")
              asm.label("rt_music_relevel_console")
            end

            def emit_level(asm, at, memory, level_at, recorded)
              m = SNES::Music
              full = IR::Tunes::FULL_LEVEL
              asm.label("rt_music_relevel")
              asm.lda(asm.abs(level_at))
              asm.eor(full)
              asm.cmp(at.call(LEVEL_SET))
              asm.bne("rt_music_relevel_moved")
              asm.rts
              asm.label("rt_music_relevel_moved")
              asm.sta(at.call(LEVEL_SET))
              if recorded
                asm.eor(full)
                asm.asl
                asm.sta(at.call(LEVEL_TWICE))
              end
              asm.stz(at.call(HELD_WALK)) # where in HELD_ORDER, two bytes a part
              asm.label("rt_music_relevel_part")
              asm.lda(at.call(HELD_WALK))
              asm.cmp(at.call(HELD_END))
              asm.bcs("rt_music_relevel_done")
              asm.tax
              asm.lda(asm.abs_x(memory[HELD_ORDER]))
              asm.sta(at.call(PART))
              asm.asl
              asm.tay
              asm.lda(asm.abs_y(memory[HELD]))
              asm.branch_long(:beq, "rt_music_relevel_next")
              emit_relevel_recorded_part(asm, at, memory) if recorded
              asm.pha
              asm.jsr(asm.abs("rt_music_entry"))
              asm.pla
              asm.jsr(asm.abs("rt_music_loudness"))
              asm.label("rt_music_relevel_next")
              asm.inc(at.call(HELD_WALK))
              asm.inc(at.call(HELD_WALK))
              asm.bra("rt_music_relevel_part")
              asm.label("rt_music_relevel_done")
              asm.rts

              asm.label("rt_music_unhold")
              asm.sta(at.call(CHANNEL_FOUND))
              asm.lda(at.call(PLAYING))
              asm.beq("rt_music_unhold_done")
              asm.ldx(at.call(SONG))
              asm.lda(asm.long_x("music_data", m::PART_COUNT))
              asm.sta(at.call(PARTS_IN))
              asm.stz(at.call(PART))
              asm.label("rt_music_unhold_find")
              asm.lda(at.call(PART))
              asm.cmp(at.call(PARTS_IN))
              asm.bcs("rt_music_unhold_done")
              asm.jsr(asm.abs("rt_music_entry"))
              asm.lda(asm.long_x("music_data", m::CHANNEL))
              asm.cmp(at.call(CHANNEL_FOUND))
              asm.beq("rt_music_unhold_found")
              asm.inc(at.call(PART))
              asm.bra("rt_music_unhold_find")
              asm.label("rt_music_unhold_found")
              asm.lda(at.call(PART))
              asm.asl
              asm.tay
              asm.lda(0)
              asm.sta(asm.abs_y(memory[HELD]))
              asm.lda(asm.abs_y(memory[HELD_IN]))
              asm.beq("rt_music_unhold_done")
              asm.lda(0)
              asm.sta(asm.abs_y(memory[HELD_IN]))
              # Out of the list: every part after it moves down a place.
              asm.ldx(0)
              asm.label("rt_music_unhold_seek")
              asm.lda(asm.abs_x(memory[HELD_ORDER]))
              asm.cmp(at.call(PART))
              asm.beq("rt_music_unhold_shift")
              asm.inx
              asm.inx
              asm.bra("rt_music_unhold_seek")
              asm.label("rt_music_unhold_shift")
              asm.lda(asm.abs_x(memory[HELD_ORDER], 2))
              asm.sta(asm.abs_x(memory[HELD_ORDER]))
              asm.inx
              asm.inx
              asm.cpx(at.call(HELD_END))
              asm.bcc("rt_music_unhold_shift")
              asm.dec(at.call(HELD_END))
              asm.dec(at.call(HELD_END))
              asm.label("rt_music_unhold_done")
              asm.rts

              asm.label("rt_music_loudness")
              if sides?(memory)
                # The note's side in its upper bits is which of the part's lists: each is a word for
                # each of the sixteen volumes, 32 bytes.
                asm.sta(at.call(LOUDNESS))
                5.times { asm.lsr }
                asm.and_a(0x60)
                asm.sta(at.call(LOUDNESS_LIST))
                asm.lda(at.call(LOUDNESS))
                asm.and_a(m::PLAIN_VOLUME)
              end
              asm.jsr(asm.abs("rt_music_scaled"))
              asm.sta(at.call(LOUDNESS))
              asm.ldx(at.call(ENTRY))
              asm.lda(asm.long_x("music_data", m::LOUDNESS_GROUPS))
              asm.sta(at.call(LOUDNESS_TABLE))
              asm.lda(at.call(LOUDNESS))
              asm.asl
              asm.clc
              asm.adc(at.call(LOUDNESS_TABLE))
              if sides?(memory)
                asm.clc
                asm.adc(at.call(LOUDNESS_LIST))
              end
              asm.tax
              asm.lda(asm.long_x("music_data"))
              asm.tax
              asm.jmp(asm.abs("rt_sound_group"))

              asm.label("rt_music_scaled")
              asm.tax
              asm.lda(at.call(LEVEL_SET))
              asm.eor(full)
              asm.sta(at.call(LEVEL_NOW))
              asm.lda(0)
              asm.cpx(0)
              asm.beq("rt_music_scaled_summed")
              asm.label("rt_music_scaled_add")
              asm.clc
              asm.adc(at.call(LEVEL_NOW))
              asm.dex
              asm.bne("rt_music_scaled_add")
              asm.label("rt_music_scaled_summed")
              IR::Tunes::LEVEL_SHIFT.times { asm.lsr }
              asm.rts
            end

            # rt_sound_group (X = where a group is in the table): each of its commands sent to the sound
            # unit, or its entry put in the sound log, until its end.
            def emit_group(asm)
              m = SNES::Music
              asm.label("rt_sound_group")
              asm.lda(asm.long_x("music_data"))
              asm.beq("rt_sound_group_done")
              asm.cmp(m::GROUP_LOG)
              asm.beq("rt_sound_group_log")
              asm.pha
              asm.lda(asm.long_x("music_data", m::COMMAND_FIRST))
              asm.sta(asm.direct(Sound::R0))
              asm.lda(asm.long_x("music_data", m::COMMAND_SECOND))
              asm.sta(asm.direct(Sound::R1))
              asm.pla
              asm.phx
              asm.jsl(asm.long("rt_sound_command"))
              asm.plx
              asm.bra("rt_sound_group_next")
              asm.label("rt_sound_group_log")
              asm.lda(asm.long_x("music_data", m::COMMAND_FIRST))
              asm.sta(asm.direct(Sound::R0))
              asm.phx
              asm.jsl(asm.long("rt_sound_log"))
              asm.plx
              asm.label("rt_sound_group_next")
              asm.txa
              asm.clc
              asm.adc(m::COMMAND_BYTES)
              asm.tax
              asm.bra("rt_sound_group")
              asm.label("rt_sound_group_done")
              asm.rts
            end

            # A times +count+, a power of two, by shifting.
            def emit_times(asm, count)
              raise ArgumentError, "#{count} is not a power of two" unless count.positive? && (count & (count - 1)).zero?

              (count.bit_length - 1).times { asm.asl }
            end
          end
        end
      end
    end
  end
end
