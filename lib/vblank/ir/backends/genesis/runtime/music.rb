# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The music player. The game only names a tune (rt_music_play) or stops it (rt_music_stop), and the
          # player walks each part's notes (Genesis::Music) a frame at a time, sending each note's group of
          # commands to the sound chips as its frame comes.
          #
          # Where it runs. The blank interrupt moves it on a frame at each blank while the game runs
          # a pass (Sound's rt_sound_tick), so a pass of several frames keeps its notes a frame
          # apart, as a console's own driver does. Where a pass's wait ends (Sound's rt_sound_frame)
          # it moves on the frames the interrupt did not, which is where the interpreter moves its
          # music on (Reference#advance_frame), after the pass and by every frame it took. A frame
          # the interrupt left (the game was part way through a sound statement, or setting up) is
          # played there, with the notes of the frames after it.
          #
          # What it does each frame is Reference::Player#advance's steps, in its order: catch up with the
          # tune the game names (a different one, or a stop, quiets the old and starts the new from its
          # first frame; one that played once and ended stays quiet), then each part's next note if its frame
          # has come, then the frame on, round to the tune's loop frame at its end.
          #
          # What is in the registers. A group sent to the chips uses most of them, so nothing is kept in a
          # register across one. Where the player has got to is in work RAM, the tune, the part and the
          # note as addresses in the song table, which A0 and A1 are loaded from as each is wanted.
          module Music
            # The sound effects' timer, in a game whose effects are on one (IR::Tunes.effect_clock_step):
            # its count, a word from power-on, and how many ticks the frame playing now has, a word; and
            # while a pass over the effects starts what was asked for, at once, and plays nothing else,
            # not nought.
            EFFECT_CLOCK = "rt sfx clock"
            EFFECT_TICKED = "rt sfx ticked"
            EFFECTS_STARTING = "rt sfx starting"
            # ...and where the effects' tempo is counted on a driver's own interrupt
            # (IR::Tunes.effect_tempo_step), the clock above is the interrupt's and EFFECT_TICKED the
            # frame's interrupts. These are the tempo's count, a word from power-on, and whether an effect
            # started this frame moves on with the tick playing now, one not on the frame's first interrupt
            # (#emit_find_first_tick).
            EFFECT_TEMPO = "rt sfx tempo"
            STARTED_MOVE_ON = "rt sfx started move on"
            # ...and, where a song's start sets the count or the effects count at the tune's tempo, what it adds
            # until it next comes round after a song's start, nought for the tempo (rt_sfx_tempo_step).
            TEMPO_NOW = "rt sfx tempo now"
            NAMED = "rt music named" # The tune the game named last (Genesis::Music#number), nought for none
            PLAYING = "rt music playing" # The tune playing
            STOPS = "rt music stops" # How many times the game asked stop_music
            STOPS_SEEN = "rt music stops seen" # How many of those stops the player has acted on
            ENDED = "rt music ended" # A tune that played once and reached its end
            TUNE_HELD = "rt music tune held" # 1 while the game holds the tune, in a game that asks for it
            FRAME = "rt music frame" # How far into the tune, in frames
            AGAIN = "rt music again" # 1 once the tune has come round
            # ...and in a game with a song that keeps the fraction of a frame its loop has (IR::Tunes.exact_loop):
            # the frame this time round ends on, and where the count of the loop's fraction has got to, in 65536ths.
            LOOP_END = "rt music loop end"
            # ...and in a game whose driver has a sound effect take a voice from the song for good (Audio::SoundDriver's
            # +effects_take_voices_from_song+): a bit for each voice (bit 0 for channel 1) an effect has sounded on since
            # the song started, which the song's parts then leave silent.
            TAKEN = "rt music taken"
            LOOP_FRACTION = "rt music loop fraction"
            # ...and in a game with a song whose parts loop each on its own (IR::Tunes.part_loops?): each part's frame, a
            # word each, and whether it has come round (1) or is on its first time round (0), a word each.
            PART_FRAMES = "rt music part frames"
            PART_AGAINS = "rt music part agains"
            # ...and, where a part keeps the fraction of a frame its loop has, a word each for each part: the frame its time round ends
            # on, where its count of the loop's fraction of a frame has got to, where that count stood as the time round started, and
            # as the first started (the same four things LOOP_END, LOOP_FRACTION and LOOP_PHASE keep for a whole song).
            PART_ENDS = "rt music part ends"
            PART_FRACTIONS = "rt music part fractions"
            PART_PHASES = "rt music part phases"
            PART_STARTS = "rt music part starts"
            # ...and where that count stood as this time round started, which the notes of the loop add their place to
            # to find the frame they are struck on (IR::Tunes.due_frame).
            LOOP_PHASE = "rt music loop phase"
            SONG = "rt music song" # Where the playing tune's record is, an address
            CURSORS = "rt music cursors" # Each part's next note
            # Each part's frame its sounding note ends on, in a game whose songs drop their rests (Genesis::Music.note_ends?), or
            # NOTE_NEVER_ENDS for none; the part's frame counted as the part's note is, its place past the frame already added.
            ENDS = "rt music note ends"
            PART = "rt music part" # The part being played
            PARTS_IN = "rt music parts in" # How many parts there are
            ENTRY = "rt music entry" # Where the part being played's entry is, an address
            NOTE = "rt music note" # Its note being played
            # The music volume, in a game that sets it (Genesis::Music#follows_level?): the level the notes
            # sounding were set at, with its FULL_LEVEL bit turned over so the nought memory starts at means
            # full; each part's note's volume as written, while its voice holds it (nought for a rest, or
            # none); and which parts' voices hold one, in the order they first took one since the tune
            # started (Reference::Player's @sounding, a Hash kept in the order its keys came).
            LEVEL_SET = "rt music level set"
            HELD = "rt music held"
            HELD_ORDER = "rt music held order"
            HELD_END = "rt music held end"
            HELD_IN = "rt music held in"
            HELD_WALK = "rt music held walk"
            CHANNEL_FOUND = "rt music channel found"
            LOUDNESS_LIST = "rt music loudness list" # Which of a part's lists of loudness groups a strike reads
            # A game whose FM parts change instrument under the music volume keeps a mark here: the note's instrument is in its volume
            # word (SongTable::FM_VARIANT_BITS) and chooses among the lists as its side does.
            FM_VARIANTS_MARK = "rt music fm variants"
            # Each console voice's note that changes as it plays, VOICE_BYTES a voice, in a game with one: a
            # wobble's record (Genesis::Music#wobble_record), nought for a voice holding still, the frames still
            # to wait, the frames its swing has left, and whether it is above the note's pitch.
            WOBBLES = "rt music wobbles"
            WOBBLE_RECORD = 0
            WOBBLE_WAIT = 2
            WOBBLE_LEFT = 4
            WOBBLE_RISING = 6
            # ...a square note's shapes' record and its note's frame, kept in 0..7 so nought is its first alone...
            SHAPES = "rt music shapes"
            SHAPE_RECORD = 0
            SHAPE_FRAME = 2
            # ...and a swell's record, its loudness and its count as the interpreter keeps them (IR::Tunes::Swell).
            SWELLS = "rt music swells"
            SWELL_RECORD = 0
            SWELL_VOLUME = 2
            SWELL_COUNTED = 4
            SWELL_RISING = 6
            VOICE_BYTES = 8
            VOICE_AT = "rt music voice at" # The voice being stepped, VOICE_BYTES a voice
            SWELL_CEILING = "rt music swell ceiling"
            SLIDE_CURSOR = "rt music slide cursor" # Where the sliding note's next frame is; nought when none slides
            # A game whose FM parts slide keeps a cursor for each voice that can: the first square, then the six FM voices.
            FM_SLIDE_MARK = "rt music fm slides"
            SLIDE_CURSORS_WITH_FM = 1 + Genesis::Music::FM_PARTS

            PARTS = Genesis::Music::PARTS
            # A game whose songs have FM parts keeps a mark here, and the player then keeps the changes of the
            # chip's six FM voices beside the four console voices, and a place for each of the extra parts.
            FM_MARK = "rt music fm"
            # Reserved in a game whose notes are Genesis::Music::NOTE_SHORT_BYTES long; it holds nothing.
            SHORT_NOTES = "rt music short notes"

            # Reserved in a game whose songs keep their notes as kinds (Genesis::Music#words);
            # it holds nothing.
            KIND_NOTES = "rt music kind notes"

            # Where the song note that is due is copied to (see emit_copy_kind_into_note): in the
            # layout a note has elsewhere, so the rest of the player reads it where it always did.
            NOTE_COPY = "rt music note copy"
            CONSOLE_PARTS = Genesis::Music::CONSOLE_PARTS

            module_function

            # +follows_level+ for a game that sets the music volume; +effects+ how many sound effects it has.
            def reserve(memory, follows_level: false, effects: 0, holds: false, wobbles: false, steps_shapes: false, swells: false,
                        slides: false, fm_slides: false, sides: false, fm_variants: false, effect_clock_step: nil, effect_tempo_step: nil, tempo_now: false, fm: false, exact_loop: false,
                        takes_voices: false, part_loops: false, short_notes: false, part_exact: false, note_ends: false)
              memory.reserve(FM_MARK, 2) if fm
              memory.reserve(SHORT_NOTES, 2) if short_notes
              memory.reserve(TAKEN, 2) if takes_voices && effects.positive?
              [LOOP_END, LOOP_FRACTION, LOOP_PHASE].each { |name| memory.reserve(name, 2) } if exact_loop
              voices = voice_count(fm)
              parts = part_count(fm)
              [PART_FRAMES, PART_AGAINS].each { |name| memory.reserve(name, parts * 2) } if part_loops
              [PART_ENDS, PART_FRACTIONS, PART_PHASES, PART_STARTS].each { |name| memory.reserve(name, parts * 2) } if part_loops && part_exact
              [EFFECT_CLOCK, EFFECT_TICKED, EFFECTS_STARTING].each { |name| memory.reserve(name, 2) } if effect_clock_step
              [EFFECT_TEMPO, STARTED_MOVE_ON].each { |name| memory.reserve(name, 2) } if effect_clock_step && effect_tempo_step
              memory.reserve(TEMPO_NOW, 2) if effect_clock_step && effect_tempo_step && tempo_now
              memory.reserve(TUNE_HELD, 2) if holds
              memory.reserve(LOUDNESS_LIST, 2) if sides || fm_variants
              memory.reserve(FM_VARIANTS_MARK, 2) if fm_variants
              memory.reserve(SLIDE_CURSOR, fm_slides ? 4 * SLIDE_CURSORS_WITH_FM : 4) if slides
              memory.reserve(FM_SLIDE_MARK, 2) if slides && fm_slides
              memory.reserve(WOBBLES, voices * VOICE_BYTES) if wobbles
              memory.reserve(SHAPES, voices * VOICE_BYTES) if steps_shapes
              memory.reserve(SWELLS, voices * VOICE_BYTES) if swells
              memory.reserve(SWELL_CEILING, 2) if swells
              memory.reserve(VOICE_AT, 2) if wobbles || steps_shapes || swells
              [NAMED, PLAYING, STOPS, STOPS_SEEN, ENDED, FRAME, AGAIN, PART, PARTS_IN].each { |name| memory.reserve(name, 2) }
              [SONG, ENTRY, NOTE].each { |name| memory.reserve(name, 4) }
              memory.reserve(CURSORS, parts * 2)
              memory.reserve(ENDS, parts * 2) if note_ends
              Effects.reserve(memory, effects) if effects.positive?
              return unless follows_level

              [LEVEL_SET, HELD_END, HELD_WALK, CHANNEL_FOUND].each { |name| memory.reserve(name, 2) }
              [HELD, HELD_IN].each { |name| memory.reserve(name, parts * 2) }
              # ...and a word past the last part, which taking a part out of a full list reads as it moves the
              # rest down.
              memory.reserve(HELD_ORDER, (parts + 1) * 2)
            end

            # What a game whose songs keep their notes as kinds needs besides what #reserve gave it.
            # Known only once the table is built (Genesis::Music#words), which is after the rest of
            # the runtime's memory is reserved.
            def reserve_kind_notes(memory)
              memory.reserve(KIND_NOTES, 2)
              memory.reserve(NOTE_COPY, note_bytes(memory))
            end

            # How many bytes of code the player gains from reading notes kept as kinds, in a game
            # whose notes are +short+ (SHORT_NOTES), +ends+ (ENDS), +places+ (#note_places?) and
            # +narrow+ (SongTable.kind_entry): the copy of a kind into the note the rest of the
            # player reads, and the group command that runs another group. Both are emitted into a
            # scratch assembler and counted, so this follows the code. What the walk's own call site
            # changes is a few bytes either way, and is left out.
            def kind_player_bytes(short:, ends:, places:, narrow:)
              memory = Memory.new
              memory.reserve(SHORT_NOTES, 2) if short
              memory.reserve(ENDS, 2) if ends
              memory.reserve(LOOP_END, 2) if places
              memory.reserve(KIND_NOTES, 2)
              memory.reserve(NOTE_COPY, note_bytes(memory))
              copy = M68000.new("kind notes")
              emit_copy_kind_into_note(copy, ->(name, plus = 0) { copy.disp(5, memory.displacement(name) + plus) }, memory, kind_entry(memory, narrow))
              with_calls = M68000.new("group with calls")
              emit_group(with_calls, calls: true)
              without_calls = M68000.new("group without calls")
              emit_group(without_calls)
              copy.here + with_calls.here - without_calls.here
            end

            # +level_at+ is where a game that sets its music volume keeps it (IR::Tunes::LEVEL), or nil;
            # +effects+ how many sound effects the game has; +recorded+ for a game with a part that plays a
            # recording.
            def emit(asm, memory, level_at: nil, effects: 0, recorded: false, effect_clock_step: nil, effect_tempo_step: nil,
                     count_at_song_start: nil, tune_tempo_steps: nil, narrow_notes: false, wakes: nil, lent_channel: nil)
              at = ->(name, plus = 0) { asm.disp(5, memory.displacement(name) + plus) }
              sharing = effects.positive?
              emit_game_side(asm, at, memory)
              emit_tune_hold(asm, at, memory) if holds?(memory)
              emit_frames(asm, at, sharing, memory, sharing && effect_clock_step,
                          memory.reserved?(TEMPO_NOW) ? :routine : effect_tempo_step) unless wakes
              emit_voice_changes(asm, at, memory)
              emit_switch(asm, at, memory, level_at, sharing, recorded, (count_at_song_start if sharing && effect_clock_step), wakes: wakes, lent_channel: lent_channel)
              if memory.reserved?(TEMPO_NOW)
                emit_tempo_step_routine(asm, at, tune_tempo_steps ? :tune : effect_tempo_step)
                emit_tune_tempo_steps(asm, tune_tempo_steps) if tune_tempo_steps
              end
              emit_song_frame(asm, at, memory, level_at, sharing, recorded, (kind_entry(memory, narrow_notes) if kind_notes?(memory)), lent_channel)
              emit_level(asm, at, memory, level_at, recorded, lent_channel) if level_at
              Effects.emit(asm, memory, level_at, recorded: recorded) if sharing
              emit_lending(asm, at, memory, lent_channel) if lent_channel
              emit_group(asm, falls: memory.reserved?(Sound::FALL_STEPS), calls: kind_notes?(memory), keeps: !lent_channel.nil?)
            end

            def holds?(memory) = memory.reserved?(TUNE_HELD)
            def exact_loops?(memory) = memory.reserved?(LOOP_END)
            def part_loops?(memory) = memory.reserved?(PART_FRAMES)
            def part_exact?(memory) = memory.reserved?(PART_PHASES)

            # Whether a note's word that says whether it sounds holds its place past its frame in its high byte (a song, or a
            # part, that keeps the fraction of a frame its loop has).
            def note_places?(memory) = exact_loops?(memory) || part_exact?(memory)

            # How long a note of the game's table is, in bytes (Genesis::Music#note_bytes).
            def note_bytes(memory) = note_base_bytes(memory) + (note_ends?(memory) ? (note_places?(memory) ? 4 : 2) : 0)
            def note_base_bytes(memory) = memory.reserved?(SHORT_NOTES) ? Genesis::Music::NOTE_SHORT_BYTES : Genesis::Music::NOTE_BYTES
            def note_ends?(memory) = memory.reserved?(ENDS)

            # Where the words of a song part's note are in the table (SongTable.kind_entry), and how
            # long the note is.
            def kind_notes?(memory) = memory.reserved?(KIND_NOTES)
            def kind_entry(memory, narrow) = SongTable.kind_entry(ends: note_ends?(memory), places: note_places?(memory), narrow: narrow)
            def kind_bytes(memory) = SongTable.kind_length(note_base_bytes(memory))
            def takes_voices?(memory) = memory.reserved?(TAKEN)
            def wobbles?(memory) = memory.reserved?(WOBBLES)
            def plays_fm_voices?(memory) = memory.reserved?(FM_MARK)

            # The voices the player keeps a note's changes for, and the parts a song can have, in a game whose
            # songs have FM parts (+fm+) or not.
            def voice_count(fm) = fm ? Genesis::Music::VOICES_WITH_FM : CONSOLE_PARTS
            def part_count(fm) = fm ? Genesis::Music::PARTS_WITH_FM : PARTS
            def steps_shapes?(memory) = memory.reserved?(SHAPES)
            def swells?(memory) = memory.reserved?(SWELLS)
            def slides?(memory) = memory.reserved?(SLIDE_CURSOR)
            def fm_slides?(memory) = memory.reserved?(FM_SLIDE_MARK)
            def shares_voices?(memory) = memory.reserved?(Effects::HOLDERS)
            def sides?(memory) = memory.reserved?(LOUDNESS_LIST)
            def fm_variants?(memory) = memory.reserved?(FM_VARIANTS_MARK)

            # What of a note's volume word a held note keeps: its volume, its side, and in a game whose FM parts change instrument, its instrument.
            def held_bits(memory) = Genesis::Music::PLAIN_VOLUME | Genesis::Music::LEFT_ONLY | Genesis::Music::RIGHT_ONLY | (fm_variants?(memory) ? Genesis::Music::FM_VARIANT_BITS : 0)

            # A0 = the song table, and A1 = the place in it D0's low word gives.
            def emit_table_place(asm, register = 1)
              asm.and(:l, asm.imm(0xFFFF), asm.d(0))
              asm.lea(asm.abs_l("music_data"), asm.a(0))
              asm.lea(asm.idx(0, 0, 0), asm.a(register))
            end

            # The group whose place is the word at +field+ from +pointer+ (an operand holding an address),
            # sent to the chips.
            def emit_group_at(asm, pointer, field)
              asm.movea(:l, pointer, asm.a(0))
              asm.move(:w, asm.disp(0, field), asm.d(0))
              asm.jsr(asm.abs_l("rt_sound_group"))
            end

            # The note at ENTRY and NOTE taken up by what changes as it plays, a tune's or an effect's.
            def emit_note_changes(asm, memory)
              asm.jsr(asm.abs_l("rt_music_note_wobble")) if wobbles?(memory)
              asm.jsr(asm.abs_l("rt_music_note_shapes")) if steps_shapes?(memory)
              asm.jsr(asm.abs_l("rt_music_note_swell")) if swells?(memory)
              asm.jsr(asm.abs_l("rt_music_note_slide")) if slides?(memory)
            end

            # The voice D4 names, VOICE_BYTES a voice, stopped wobbling, stepping and sliding, as an effect's
            # end stops it (Reference::Player#finish_effect). +channel+ is where its channel is.
            def emit_voice_stops_changing(asm, at, memory, channel)
              %i[wobbles shapes].each do |kind|
                name = kind == :wobbles ? WOBBLES : SHAPES
                next unless memory.reserved?(name)

                asm.lea(at.call(name), asm.a(1))
                asm.clr(:w, asm.idx(1, 0, 4, :w))
              end
              return unless slides?(memory)

              asm.cmp(:w, asm.imm(Genesis::Music::SLIDING_CHANNEL), channel)
              asm.branch(:ne, "rt_voice_stops_changing_done")
              asm.clr(:l, at.call(SLIDE_CURSOR))
              asm.label("rt_voice_stops_changing_done")
            end

            # A held tune's notes hold still, and an effect's move on (Reference::Player#held_still?). With
            # no effects the whole walk stops at the top; with them each voice is asked. Inline, the voice in
            # D4: on to +next_voice+ when it holds still.
            def emit_skip_voice_held_still(asm, at, memory, next_voice, label)
              return unless holds?(memory) && shares_voices?(memory)

              asm.tst(:w, at.call(TUNE_HELD))
              asm.branch(:eq, label)
              asm.jsr(asm.abs_l("rt_sfx_effect_holds"))
              asm.branch(:eq, next_voice)
              asm.label(label)
            end

            # What a stopping tune's voices stop doing: all of it, but on a voice a sound effect holds, which
            # goes on as the effect's (Reference::Player#silence_song).
            def emit_tune_voices_stop_changing(asm, at, memory)
              blocks = [(WOBBLES if wobbles?(memory)), (SHAPES if steps_shapes?(memory)), (SWELLS if swells?(memory))].compact
              voice_count(plays_fm_voices?(memory)).times do |voice|
                kept = "rt_music_quiet_changes_#{voice}"
                if shares_voices?(memory)
                  asm.move(:w, asm.imm(voice * 2), asm.d(4))
                  asm.jsr(asm.abs_l("rt_sfx_effect_holds"))
                  asm.branch(:ne, kept)
                end
                blocks.each { |name| asm.clr(:w, at.call(name, voice * VOICE_BYTES)) }
                asm.clr(:l, at.call(SLIDE_CURSOR)) if slides?(memory) && voice.zero?
                asm.clr(:l, at.call(SLIDE_CURSOR, 4 * (voice - CONSOLE_PARTS + 1))) if fm_slides?(memory) && voice >= CONSOLE_PARTS
                asm.label(kept)
              end
            end

            # A note of the part at ENTRY on the voice a play has borrowed (IR::ChipSounds): the
            # part carries on in time, silent, and the instrument it would have loaded is kept
            # (Reference::Player#play_song_frame). +passed+ is where the part goes on from.
            def emit_skip_lent_voice(asm, at, passed, channel)
              asm.tst(:w, at.call(ChipSounds::LENT))
              asm.branch(:eq, "rt_music_part_owns_voice")
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              asm.cmp(:w, asm.imm(channel), asm.disp(0, Genesis::Music::CHANNEL))
              asm.branch(:ne, "rt_music_part_owns_voice")
              asm.jsr(asm.abs_l("rt_music_keep_skipped"))
              asm.bra(passed)
              asm.label("rt_music_part_owns_voice")
            end

            # A borrowed voice's held note is not moved by the music volume.
            def emit_relevel_skip_lent(asm, at, channel)
              asm.tst(:w, at.call(ChipSounds::LENT))
              asm.branch(:eq, "rt_music_relevel_owns_voice")
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              asm.cmp(:w, asm.imm(channel), asm.disp(0, Genesis::Music::CHANNEL))
              asm.branch(:eq, "rt_music_relevel_next")
              asm.label("rt_music_relevel_owns_voice")
            end

            # What a game that borrows a song's voice needs of the player: rt_music_lend stops what
            # changes the note on +channel+, rt_music_keep_patch keeps an instrument's number (a
            # group's GROUP_KEEP), and rt_music_keep_skipped keeps the number of a note's, at NOTE,
            # that is not played.
            def emit_lending(asm, at, memory, channel)
              voice = channel - 1
              asm.label("rt_music_lend")
              asm.clr(:w, at.call(WOBBLES, voice * VOICE_BYTES)) if wobbles?(memory)
              asm.clr(:l, at.call(SLIDE_CURSOR, 4 * (voice - CONSOLE_PARTS + 1))) if fm_slides?(memory)
              asm.rts
              asm.label("rt_music_keep_patch")
              asm.move(:w, asm.d(0), at.call(ChipSounds::SONG_PATCH))
              asm.clr(:w, at.call(ChipSounds::PLAY_HOLDS))
              asm.rts
              emit_keep_skipped(asm, at)
            end

            # A note's head group keeps its instrument's number as its first command, where it has
            # one.
            def emit_keep_skipped(asm, at)
              asm.label("rt_music_keep_skipped")
              asm.movea(:l, at.call(NOTE), asm.a(0))
              asm.moveq(0, asm.d(0))
              asm.move(:w, asm.disp(0, Genesis::Music::NOTE_HEAD), asm.d(0))
              emit_table_place(asm, 2)
              asm.cmp(:w, asm.imm(Genesis::Music::GROUP_KEEP), asm.ind(2))
              asm.branch(:ne, "rt_music_kept_none")
              asm.move(:w, asm.disp(2, 2), at.call(ChipSounds::SONG_PATCH))
              asm.label("rt_music_kept_none")
              asm.rts
            end

            # rt_music_hold_tune, rt_music_release_tune: it stays where it is, or carries on.
            def emit_tune_hold(asm, at, memory)
              asm.label(Wakes.applied_label(memory, "rt_music_hold_tune"))
              asm.move(:w, asm.imm(1), at.call(TUNE_HELD))
              asm.rts
              asm.label(Wakes.applied_label(memory, "rt_music_release_tune"))
              asm.clr(:w, at.call(TUNE_HELD))
              asm.rts
            end

            # rt_music_play(tune): play it from the next frame, unless it is playing already.
            # rt_music_play_now(tune): the same, and a tune that is starting plays its first frame here
            # (Reference::Player#start_song_here). rt_music_stop(): no tune.
            # rt_music_play_from_list(which, list): the song at place +which+ of song list +list+, from the
            # next frame; a place outside the list leaves the music as it is. ..._now the same, and here.
            def emit_game_side(asm, at, memory)
              return emit_game_side_on_z80(asm, memory) if ClockDriver.plays_songs?

              asm.label(Wakes.applied_label(memory, "rt_music_play"))
              asm.move(:w, asm.d(0), at.call(NAMED))
              asm.rts

              asm.label(Wakes.here_label(memory, "rt_music_play_now"))
              asm.move(:w, asm.d(0), at.call(NAMED))
              asm.label("rt_music_start_here")
              asm.jsr(asm.abs_l("rt_music_switch"))
              asm.tst(:w, asm.d(0))
              asm.branch(:eq, "rt_music_start_here_done")
              asm.tst(:w, at.call(PLAYING))
              asm.branch(:eq, "rt_music_start_here_done")
              # On a driver's timer the song walks this tick as a wake's would, from the tick the
              # tempo's stretch is looked up at.
              if Wakes.calls?(memory)
                asm.jsr(asm.abs_l("rt_wakes_call_counts"))
                asm.move(:w, at.call(FRAME), at.call(Wakes::WALKED))
              end
              asm.jsr(asm.abs_l("rt_music_song_frame"))
              asm.label("rt_music_start_here_done")
              asm.rts

              asm.label(Wakes.applied_label(memory, "rt_music_stop"))
              asm.clr(:w, at.call(NAMED))
              asm.addq(:w, 1, at.call(STOPS))
              asm.rts

              asm.label(Wakes.applied_label(memory, "rt_music_play_from_list"))
              asm.jsr(asm.abs_l("rt_music_name_from_list"))
              asm.rts

              asm.label(Wakes.here_label(memory, "rt_music_play_from_list_now"))
              asm.jsr(asm.abs_l("rt_music_name_from_list"))
              asm.tst(:w, asm.d(0))
              asm.branch(:ne, "rt_music_start_here")
              asm.rts

              # rt_music_name_from_list: NAMED = the song at place D0 (32 bits) of list D1, and D0 = 1; or
              # D0 = nought, and nothing named, for a place outside the list. Compared as a number that
              # cannot be negative, below nought is past any list's end, so one test guards both.
              asm.label("rt_music_name_from_list")
              asm.lea(asm.abs_l("music_data"), asm.a(0))
              asm.moveq(0, asm.d(2))
              asm.move(:w, asm.disp(0, Genesis::Music::LISTS_AT), asm.d(2))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.add(:l, asm.d(1), asm.d(2))
              asm.move(:w, asm.idx(0, 0, 2), asm.d(2))
              asm.lea(asm.idx(0, 0, 2), asm.a(1))
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.ind(1), asm.d(3))
              asm.cmp(:l, asm.d(3), asm.d(0))
              asm.branch(:cc, "rt_music_name_from_list_outside")
              asm.add(:l, asm.d(0), asm.d(0))
              asm.move(:w, asm.idx(1, 2, 0), at.call(NAMED))
              asm.moveq(1, asm.d(0))
              asm.rts
              asm.label("rt_music_name_from_list_outside")
              asm.moveq(0, asm.d(0))
              asm.rts
            end

            # Where the Z80 plays the songs (ClockPlayer), the requests the game queues reach it in
            # its ring and what the 68000 would do with them is nothing. The labels stay: a request
            # is named by its routine's place in the list the ring is published with
            # (Wakes.request_routines).
            def emit_game_side_on_z80(asm, memory)
              %w[rt_music_play rt_music_stop rt_music_play_from_list].each do |name|
                asm.label(Wakes.applied_label(memory, name))
                asm.rts
              end
              return if holds?(memory)

              Wakes::HOLD_ROUTINES.each do |name|
                asm.label(Wakes.applied_label(memory, name))
                asm.rts
              end
            end

            # rt_music_frame: one frame of the player: with sound effects, Reference::Player#advance's order:
            # the tune caught up with, the effects that outrank it, its parts, and the other effects.
            #
            # In a game whose sound effects are on a timer, the timer moves on first (+clock_step+, its
            # step): ADDI sets the carry as its count comes round, and SCS keeps that as the frame's
            # tick. Each side of the tune is two passes over the effects (#emit_effect_pass): what was
            # asked for starts, and then, on a frame with a tick, every effect moves on that tick.
            def emit_frames(asm, at, sharing, memory, clock_step = nil, tempo_step = nil)
              tempo_step = nil unless clock_step
              asm.label("rt_music_frame")
              asm.jsr(asm.abs_l("rt_music_switch"))
              emit_step_effect_clock(asm, at, clock_step) if clock_step
              emit_find_first_tick(asm, at, tempo_step) if tempo_step
              emit_effect_pass(asm, at, "rt_sfx_above", clock_step) if sharing
              asm.tst(:w, at.call(PLAYING))
              asm.branch(:eq, "rt_music_frame_played")
              asm.jsr(asm.abs_l("rt_music_song_frame"))
              asm.label("rt_music_frame_played")
              emit_effect_pass(asm, at, "rt_sfx_below", clock_step) if sharing
              if clock_step && IR::Tunes.most_ticks_a_frame(clock_step) > 1
                tempo_step ? emit_later_interrupts(asm, at, tempo_step) : emit_later_ticks(asm)
              end
              asm.jsr(asm.abs_l("rt_music_swells")) if swells?(memory)
              asm.jsr(asm.abs_l("rt_music_slides")) if slides?(memory)
              asm.jsr(asm.abs_l("rt_music_wobbles")) if wobbles?(memory)
              asm.jsr(asm.abs_l("rt_music_shapes")) if steps_shapes?(memory)
              asm.rts
            end

            # The sound effects' timer moved on a frame, inline: the step added to its count in a long,
            # the count's 16 bits kept (EFFECT_CLOCK) and the ticks past them the frame's (EFFECT_TICKED).
            def emit_step_effect_clock(asm, at, step)
              asm.moveq(0, asm.d(0))
              asm.move(:w, at.call(EFFECT_CLOCK), asm.d(0))
              asm.add(:l, asm.imm(step), asm.d(0))
              asm.move(:w, asm.d(0), at.call(EFFECT_CLOCK))
              asm.swap(asm.d(0))
              asm.move(:w, asm.d(0), at.call(EFFECT_TICKED))
            end

            # Each later tick of a frame the effects' timer ticks more than once on, inline after
            # the first's pass below the tune: both passes again (IR::Tunes, "Several ticks in one
            # frame").
            def emit_later_ticks(asm)
              asm.label("rt_sfx_later_tick")
              asm.subq(:w, 1, at.call(EFFECT_TICKED))
              asm.branch(:le, "rt_sfx_later_ticks_done")
              asm.jsr(asm.abs_l("rt_sfx_above"))
              asm.jsr(asm.abs_l("rt_sfx_below"))
              asm.bra("rt_sfx_later_tick")
              asm.label("rt_sfx_later_ticks_done")
            end

            # With the tempo counted on a driver's own interrupt (IR::Tunes.effect_tempo_step),
            # inline after the clock has moved on: each of the frame's interrupts (EFFECT_TICKED) in
            # turn adds the tempo's step to its count until one comes round, the frame's first tick.
            # EFFECT_TICKED is left the interrupts from that one on, nought for a frame with no
            # tick. An effect started this frame moves on with that tick unless it is on the first
            # interrupt, the one it started on (STARTED_MOVE_ON). The starting passes are written at
            # once, as without the interrupt (#emit_effect_pass).
            def emit_find_first_tick(asm, at, tempo_step)
              asm.clr(:w, at.call(STARTED_MOVE_ON))
              asm.label("rt_sfx_interrupt")
              asm.tst(:w, at.call(EFFECT_TICKED))
              asm.branch(:eq, "rt_sfx_interrupts_found")
              emit_step_effect_tempo(asm, at, tempo_step)
              asm.branch(:ne, "rt_sfx_interrupts_found")
              asm.subq(:w, 1, at.call(EFFECT_TICKED))
              asm.move(:w, asm.imm(1), at.call(STARTED_MOVE_ON))
              asm.bra("rt_sfx_interrupt")
              asm.label("rt_sfx_interrupts_found")
            end

            # The tempo's count moved on an interrupt (EFFECT_TEMPO), inline: the flags not equal where it
            # comes round, a tick. Uses D0. Where it adds something of its own until it next comes round
            # (TEMPO_NOW), +step+ is :routine, a call to the routine that does (#emit_tempo_step_routine).
            def emit_step_effect_tempo(asm, at, step)
              return asm.jsr(asm.abs_l("rt_sfx_tempo_step")) if step == :routine

              asm.moveq(0, asm.d(0))
              asm.move(:w, at.call(EFFECT_TEMPO), asm.d(0))
              asm.add(:l, asm.imm(step), asm.d(0))
              asm.move(:w, asm.d(0), at.call(EFFECT_TEMPO))
              asm.swap(asm.d(0))
              asm.tst(:w, asm.d(0))
            end

            # ...that routine: it adds TEMPO_NOW until the count comes round, then puts it back to nought;
            # otherwise the effects' own step, or on the tune's tempo (+step+ :tune) the playing song's
            # (rt_tune_tempo_steps, nought for none). Returns with the flags not equal where it came round:
            # a return leaves them as they are. Uses D0, D1 and A0.
            def emit_tempo_step_routine(asm, at, step)
              asm.label("rt_sfx_tempo_step")
              asm.moveq(0, asm.d(0))
              asm.moveq(0, asm.d(1))
              asm.move(:w, at.call(TEMPO_NOW), asm.d(1))
              asm.branch(:ne, "rt_sfx_tempo_now")
              if step == :tune
                asm.move(:w, at.call(PLAYING), asm.d(1))
                asm.add(:w, asm.d(1), asm.d(1))
                asm.lea(asm.abs_l("rt_tune_tempo_steps"), asm.a(0))
                asm.move(:w, asm.idx(0, 0, 1, :w), asm.d(1))
              elsif step >= IR::Tunes::CLOCK_MODULUS
                asm.move(:l, asm.imm(step), asm.d(1)) # a whole count: the add below comes round every time
              else
                asm.move(:w, asm.imm(step), asm.d(1))
              end
              asm.label("rt_sfx_tempo_now")
              asm.move(:w, at.call(EFFECT_TEMPO), asm.d(0))
              asm.add(:l, asm.d(1), asm.d(0))
              asm.move(:w, asm.d(0), at.call(EFFECT_TEMPO))
              asm.swap(asm.d(0))
              asm.tst(:w, asm.d(0))
              asm.branch(:eq, "rt_sfx_tempo_kept")
              asm.clr(:w, at.call(TEMPO_NOW))
              asm.tst(:w, asm.d(0))
              asm.label("rt_sfx_tempo_kept")
              asm.rts
            end

            # ...and what the count adds while each song plays (IR::Tunes.tune_tempo_steps), a word for each
            # number the player knows a tune by, nought for none.
            def emit_tune_tempo_steps(asm, steps)
              asm.label("rt_tune_tempo_steps")
              asm.data_words(0, *steps)
            end

            # ...and each interrupt after the first tick's, inline after its pass below the tune:
            # the tempo moved on, and where it comes round, both passes again with an effect started
            # this frame moving on too.
            def emit_later_interrupts(asm, at, tempo_step)
              asm.move(:w, asm.imm(1), at.call(STARTED_MOVE_ON))
              asm.label("rt_sfx_later_interrupt")
              asm.subq(:w, 1, at.call(EFFECT_TICKED))
              asm.branch(:le, "rt_sfx_later_interrupts_done")
              emit_step_effect_tempo(asm, at, tempo_step)
              asm.branch(:eq, "rt_sfx_later_interrupt")
              asm.jsr(asm.abs_l("rt_sfx_above"))
              asm.jsr(asm.abs_l("rt_sfx_below"))
              asm.bra("rt_sfx_later_interrupt")
              asm.label("rt_sfx_later_interrupts_done")
            end

            # A call of one of the passes over the effects, +routine+, inline. When they are on a
            # timer it is two: one that starts what was asked for at once, as a sound driver strikes
            # an effect's first note the moment it is told (EFFECTS_STARTING, Effects#emit_frame),
            # and then, past it on a frame the effects' timer has no tick, one that moves every
            # effect on the tick.
            def emit_effect_pass(asm, at, routine, clock_step)
              unless clock_step
                asm.jsr(asm.abs_l(routine))
                return
              end

              asm.move(:w, asm.imm(1), at.call(EFFECTS_STARTING))
              asm.jsr(asm.abs_l(routine))
              asm.clr(:w, at.call(EFFECTS_STARTING))
              asm.tst(:w, at.call(EFFECT_TICKED))
              asm.branch(:eq, "#{routine}_untimed")
              asm.jsr(asm.abs_l(routine))
              asm.label("#{routine}_untimed")
            end

            # What changes as a note plays: each kind the game's songs have.
            def emit_voice_changes(asm, at, memory)
              emit_wobbles(asm, at, memory) if wobbles?(memory)
              emit_shapes(asm, at, memory) if steps_shapes?(memory)
              emit_swells(asm, at, memory) if swells?(memory)
              emit_slides(asm, at, memory) if slides?(memory)
            end

            # A1 = the state in block +name+ of the voice of the part at ENTRY, A0 = the note at NOTE.
            def emit_note_voice(asm, at, name)
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              asm.move(:w, asm.disp(0, Genesis::Music::CHANNEL), asm.d(0))
              asm.subq(:w, 1, asm.d(0))
              asm.lsl(:w, 3, asm.d(0)) # VOICE_BYTES a voice
              asm.lea(at.call(name), asm.a(1))
              asm.lea(asm.idx(1, 0, 0, :w), asm.a(1))
              asm.movea(:l, at.call(NOTE), asm.a(0))
            end

            # A routine (+label+) that is handed a channel in D0 and clears +name+'s record for that voice:
            # the game's own sound took the voice (Reference::Player#game_sound_on).
            def emit_stop_voice_change(asm, at, label, name)
              asm.label(label)
              asm.subq(:w, 1, asm.d(0))
              asm.lsl(:w, 3, asm.d(0))
              asm.lea(at.call(name), asm.a(1))
              asm.clr(:w, asm.idx(1, 0, 0, :w))
              asm.rts
            end

            # A walk over the console's voices at VOICE_AT, the block's code for each with A1 at that voice's
            # state in block +name+ and D4 at the voice, given the label that goes on to the next.
            def emit_each_voice(asm, at, name, label, voices)
              asm.clr(:w, at.call(VOICE_AT))
              asm.label("#{label}_voice")
              asm.move(:w, at.call(VOICE_AT), asm.d(4))
              asm.lea(at.call(name), asm.a(1))
              asm.lea(asm.idx(1, 0, 4, :w), asm.a(1))
              asm.lsr(:w, 2, asm.d(4)) # two bytes a voice, which the holders' table and the like read
              yield "#{label}_next"
              asm.label("#{label}_next")
              asm.add(:w, asm.imm(VOICE_BYTES), at.call(VOICE_AT))
              asm.cmp(:w, asm.imm(voices * VOICE_BYTES), at.call(VOICE_AT))
              asm.branch(:ne, "#{label}_voice")
              asm.rts
            end

            # rt_music_wobbles: every wobbling voice moved on a frame, the voices in order, once everything
            # due on the frame has played (Reference::Player#step_wobbles), as IR::Tunes::Wobble#stepped counts
            # it. A held tune's notes hold still.
            def emit_wobbles(asm, at, memory)
              m = Genesis::Music
              asm.label("rt_music_wobbles")
              emit_held_tune_returns(asm, at, memory, "rt_music_wobbles_go")
              emit_each_voice(asm, at, WOBBLES, "rt_music_wobble", voice_count(plays_fm_voices?(memory))) do |next_voice|
                asm.tst(:w, asm.disp(1, WOBBLE_RECORD))
                asm.branch(:eq, next_voice)
                emit_skip_voice_held_still(asm, at, memory, next_voice, "rt_music_wobble_moves")
                emit_reload_voice(asm, at, WOBBLES)
                asm.tst(:w, asm.disp(1, WOBBLE_WAIT))
                asm.branch(:eq, "rt_music_wobble_going")
                asm.subq(:w, 1, asm.disp(1, WOBBLE_WAIT))
                asm.bra(next_voice)
                asm.label("rt_music_wobble_going")
                asm.tst(:w, asm.disp(1, WOBBLE_LEFT))
                asm.branch(:ne, "rt_music_wobble_hold")
                asm.eor(:w, asm.imm(1), asm.disp(1, WOBBLE_RISING))
                asm.move(:w, asm.disp(1, WOBBLE_RECORD), asm.d(0))
                emit_table_place(asm, 2)
                asm.move(:w, asm.disp(2, m::WOBBLE_SPEED), asm.disp(1, WOBBLE_LEFT))
                asm.move(:w, asm.disp(2, m::WOBBLE_DOWN), asm.d(0))
                asm.tst(:w, asm.disp(1, WOBBLE_RISING))
                asm.branch(:eq, "rt_music_wobble_turn")
                asm.move(:w, asm.disp(2, m::WOBBLE_UP), asm.d(0))
                asm.label("rt_music_wobble_turn")
                asm.jsr(asm.abs_l("rt_sound_group"))
                emit_reload_voice(asm, at, WOBBLES)
                asm.label("rt_music_wobble_hold")
                asm.subq(:w, 1, asm.disp(1, WOBBLE_LEFT))
              end
              emit_stop_voice_change(asm, at, "rt_music_stop_wobble", WOBBLES)

              # rt_music_note_wobble: the voice of the part at ENTRY wobbling as the note at NOTE sets, or
              # holding still (Reference::Player#set_voice).
              asm.label("rt_music_note_wobble")
              emit_note_voice(asm, at, WOBBLES)
              # A note that slides does not wobble: the word is its slide's record.
              asm.moveq(0, asm.d(0))
              asm.move(:w, asm.disp(0, m::NOTE_VOLUME), asm.d(1))
              asm.and(:w, asm.imm(m::SLIDES), asm.d(1))
              asm.branch(:ne, "rt_music_note_wobble_says")
              asm.move(:w, asm.disp(0, m::NOTE_WOBBLE), asm.d(0))
              asm.label("rt_music_note_wobble_says")
              asm.move(:w, asm.d(0), asm.disp(1, WOBBLE_RECORD))
              asm.branch(:eq, "rt_music_note_wobble_done")
              emit_table_place(asm, 2)
              asm.move(:w, asm.disp(2, m::WOBBLE_WAITS), asm.disp(1, WOBBLE_WAIT))
              # A vibrato that carries takes the swing up where the voice's last wobble left it, which is
              # still here, however long ago it stopped (IR::Tunes::Wobble.starting).
              asm.tst(:w, asm.disp(2, m::WOBBLE_CARRIES))
              asm.branch(:ne, "rt_music_note_wobble_done")
              asm.clr(:w, asm.disp(1, WOBBLE_LEFT))
              asm.clr(:w, asm.disp(1, WOBBLE_RISING))
              asm.label("rt_music_note_wobble_done")
              asm.rts
            end

            # In a game with no effects, a held tune's voices all hold still, so its walk does not start.
            def emit_held_tune_returns(asm, at, memory, label)
              return unless holds?(memory) && !shares_voices?(memory)

              asm.tst(:w, at.call(TUNE_HELD))
              asm.branch(:eq, label)
              asm.rts
              asm.label(label)
            end

            # A1 = the state in block +name+ of the voice at VOICE_AT, again, after a call used it.
            def emit_reload_voice(asm, at, name)
              asm.move(:w, at.call(VOICE_AT), asm.d(0))
              asm.lea(at.call(name), asm.a(1))
              asm.lea(asm.idx(1, 0, 0, :w), asm.a(1))
            end

            # rt_music_shapes: every square note that steps its shapes given the shape of the frame it is on,
            # the voices in order, after the wobbles (Reference::Player#step_shapes). The record holds a group
            # for each of a note's four frames, nought where the shape stays. A shape writes nothing on a
            # PSG voice, which has the one, but the log says it.
            def emit_shapes(asm, at, memory)
              m = Genesis::Music
              asm.label("rt_music_shapes")
              emit_held_tune_returns(asm, at, memory, "rt_music_shapes_go")
              emit_each_voice(asm, at, SHAPES, "rt_music_shapes", voice_count(plays_fm_voices?(memory))) do |next_voice|
                asm.tst(:w, asm.disp(1, SHAPE_RECORD))
                asm.branch(:eq, next_voice)
                emit_skip_voice_held_still(asm, at, memory, next_voice, "rt_music_shapes_step")
                emit_reload_voice(asm, at, SHAPES)
                asm.move(:w, asm.disp(1, SHAPE_FRAME), asm.d(1))
                asm.branch(:eq, "rt_music_shapes_on") # a note's first frame is its head's
                asm.and(:w, asm.imm(m::SHAPE_FRAMES_MASK), asm.d(1))
                asm.add(:w, asm.d(1), asm.d(1))
                asm.add(:w, asm.disp(1, SHAPE_RECORD), asm.d(1))
                asm.move(:w, asm.d(1), asm.d(0))
                emit_table_place(asm, 2)
                asm.move(:w, asm.ind(2), asm.d(0))
                asm.branch(:eq, "rt_music_shapes_on")
                asm.jsr(asm.abs_l("rt_sound_group"))
                emit_reload_voice(asm, at, SHAPES)
                asm.label("rt_music_shapes_on")
                asm.move(:w, asm.disp(1, SHAPE_FRAME), asm.d(0))
                asm.addq(:w, 1, asm.d(0))
                asm.cmp(:w, asm.imm(8), asm.d(0))
                asm.branch(:cs, "rt_music_shapes_kept")
                asm.moveq(4, asm.d(0))
                asm.label("rt_music_shapes_kept")
                asm.move(:w, asm.d(0), asm.disp(1, SHAPE_FRAME))
              end
              emit_stop_voice_change(asm, at, "rt_music_stop_shapes", SHAPES)

              # rt_music_note_shapes: the voice of the part at ENTRY stepping as the note at NOTE sets, or
              # holding its shape (Reference::Player#set_voice).
              asm.label("rt_music_note_shapes")
              emit_note_voice(asm, at, SHAPES)
              asm.move(:w, asm.disp(0, m::NOTE_SHAPES), asm.disp(1, SHAPE_RECORD))
              asm.clr(:w, asm.disp(1, SHAPE_FRAME))
              asm.rts
            end

            # rt_music_swells: every swelling note held under the music volume, the voices in order, before
            # the wobbles (Reference::Player#step_swells): struck where IR::Tunes::Swell#held_under returns, then
            # counted on a frame as Swell#stepped does. Runtime::Sound does the climbing; this only knows how
            # far it has got.
            def emit_swells(asm, at, memory)
              m = Genesis::Music
              loudest = IR::Tunes::LOUDEST
              asm.label("rt_music_swells")
              asm.moveq(loudest, asm.d(0))
              asm.jsr(asm.abs_l("rt_music_scaled"))
              asm.move(:w, asm.d(0), at.call(SWELL_CEILING))
              emit_each_voice(asm, at, SWELLS, "rt_music_swell", voice_count(plays_fm_voices?(memory))) do |next_voice|
                asm.tst(:w, asm.disp(1, SWELL_RECORD))
                asm.branch(:eq, next_voice)
                asm.tst(:w, asm.disp(1, SWELL_RISING))
                asm.branch(:eq, "rt_music_swell_kept")
                # Climbing: held once it reaches the ceiling, unless that is full, where it stops by itself.
                asm.move(:w, at.call(SWELL_CEILING), asm.d(0))
                asm.cmp(:w, asm.imm(loudest), asm.d(0))
                asm.branch(:cc, "rt_music_swell_count")
                asm.move(:w, asm.disp(1, SWELL_VOLUME), asm.d(1))
                asm.cmp(:w, asm.d(0), asm.d(1))
                asm.branch(:cs, "rt_music_swell_count")
                asm.bra("rt_music_swell_hold")
                # Held: struck lower if the ceiling came down, and let climb if it went up.
                asm.label("rt_music_swell_kept")
                asm.move(:w, asm.disp(1, SWELL_VOLUME), asm.d(1))
                asm.cmp(:w, at.call(SWELL_CEILING), asm.d(1))
                asm.branch(:eq, next_voice)
                asm.branch(:cc, "rt_music_swell_hold")
                asm.clr(:w, asm.disp(1, SWELL_COUNTED))
                asm.move(:w, asm.imm(1), asm.disp(1, SWELL_RISING))
                asm.move(:w, asm.imm(m::SWELL_ONWARDS), asm.d(0))
                asm.bra("rt_music_swell_strike")
                asm.label("rt_music_swell_hold")
                asm.move(:w, at.call(SWELL_CEILING), asm.disp(1, SWELL_VOLUME))
                asm.clr(:w, asm.disp(1, SWELL_COUNTED))
                asm.clr(:w, asm.disp(1, SWELL_RISING))
                asm.move(:w, asm.imm(m::SWELL_HOLDS), asm.d(0))
                asm.label("rt_music_swell_strike") # D0 = which list of the record's
                asm.add(:w, asm.disp(1, SWELL_RECORD), asm.d(0))
                asm.move(:w, asm.disp(1, SWELL_VOLUME), asm.d(1))
                asm.add(:w, asm.d(1), asm.d(1))
                asm.add(:w, asm.d(1), asm.d(0))
                emit_table_place(asm, 2)
                asm.move(:w, asm.ind(2), asm.d(0))
                asm.jsr(asm.abs_l("rt_sound_group"))
                emit_reload_voice(asm, at, SWELLS)
                asm.label("rt_music_swell_count")
                asm.tst(:w, asm.disp(1, SWELL_RISING))
                asm.branch(:eq, next_voice)
                asm.cmp(:w, asm.imm(loudest), asm.disp(1, SWELL_VOLUME))
                asm.branch(:cc, next_voice)
                asm.move(:w, asm.disp(1, SWELL_RECORD), asm.d(0))
                emit_table_place(asm, 2)
                asm.move(:w, asm.disp(2, m::SWELL_STEP), asm.d(2))
                asm.move(:w, asm.disp(1, SWELL_COUNTED), asm.d(0))
                asm.add(:w, asm.imm(IR::Tunes::COUNTED_A_FRAME), asm.d(0))
                asm.move(:w, asm.disp(1, SWELL_VOLUME), asm.d(1))
                asm.label("rt_music_swell_climb")
                asm.cmp(:w, asm.d(2), asm.d(0))
                asm.branch(:cs, "rt_music_swell_climbed")
                asm.sub(:w, asm.d(2), asm.d(0))
                asm.addq(:w, 1, asm.d(1))
                asm.cmp(:w, asm.imm(loudest), asm.d(1))
                asm.branch(:cs, "rt_music_swell_climb")
                asm.label("rt_music_swell_climbed")
                asm.move(:w, asm.d(0), asm.disp(1, SWELL_COUNTED))
                asm.move(:w, asm.d(1), asm.disp(1, SWELL_VOLUME))
              end
              emit_stop_voice_change(asm, at, "rt_music_stop_swell", SWELLS)

              # rt_music_note_swell: the voice of the part at ENTRY counting as the note at NOTE sets, from
              # its loudness at the level, or holding no swell (Reference::Player#hold_swell_under_level).
              asm.label("rt_music_note_swell")
              emit_note_voice(asm, at, SWELLS)
              asm.move(:w, asm.disp(0, m::NOTE_SWELL), asm.disp(1, SWELL_RECORD))
              asm.branch(:eq, "rt_music_note_swell_done")
              asm.move(:w, asm.disp(0, m::NOTE_VOLUME), asm.d(0))
              asm.btst(m::SLIDES.bit_length - 1, asm.d(0))
              asm.branch(:eq, "rt_music_note_swell_counts")
              # A note that slides is left to climb: striking it again would start its slide over.
              asm.clr(:w, asm.disp(1, SWELL_RECORD))
              asm.rts
              asm.label("rt_music_note_swell_counts")
              asm.and(:w, asm.imm(m::RINGS_ALONE - 1), asm.d(0))
              asm.move(:l, asm.a(1), asm.pre(M68000::SP))
              asm.jsr(asm.abs_l("rt_music_scaled"))
              asm.movea(:l, asm.post(M68000::SP), asm.a(1))
              asm.move(:w, asm.d(0), asm.disp(1, SWELL_VOLUME))
              asm.clr(:w, asm.disp(1, SWELL_COUNTED))
              asm.move(:w, asm.imm(1), asm.disp(1, SWELL_RISING))
              asm.label("rt_music_note_swell_done")
              asm.rts
            end

            # rt_music_slides: the sliding note's frame played from its record, every frame the player runs,
            # since on the Advance the voice moves by itself even under `hold_music`.
            # rt_music_note_slide: the record of the note at NOTE taken up, or nothing, when the part at ENTRY
            # plays on a voice that slides: the first square, and where FM parts slide (fm_slides?) each FM voice,
            # which has a cursor of its own.
            def emit_slides(asm, at, memory)
              m = Genesis::Music
              asm.label("rt_music_slides")
              if fm_slides?(memory)
                SLIDE_CURSORS_WITH_FM.times { |cursor| emit_slide_frame(asm, at, 4 * cursor, "rt_music_slides_#{cursor}") }
                asm.rts
              else
                asm.tst(:l, at.call(SLIDE_CURSOR))
                asm.branch(:eq, "rt_music_slides_done")
                asm.movea(:l, at.call(SLIDE_CURSOR), asm.a(1))
                asm.move(:w, asm.post(1), asm.d(0))
                asm.move(:l, asm.a(1), at.call(SLIDE_CURSOR))
                asm.cmp(:w, asm.imm(m::SLIDE_END), asm.d(0))
                asm.branch(:eq, "rt_music_slides_over")
                asm.tst(:w, asm.d(0))
                asm.branch(:eq, "rt_music_slides_done")
                asm.jmp(asm.abs_l("rt_sound_group"))
                asm.label("rt_music_slides_over")
                asm.clr(:l, at.call(SLIDE_CURSOR))
                asm.label("rt_music_slides_done")
                asm.rts
              end

              asm.label("rt_music_note_slide")
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              if fm_slides?(memory)
                emit_cursor_of_channel(asm, at)
              else
                asm.cmp(:w, asm.imm(m::SLIDING_CHANNEL), asm.disp(0, m::CHANNEL))
                asm.branch(:ne, "rt_music_note_slide_done")
              end
              asm.movea(:l, at.call(NOTE), asm.a(1))
              asm.move(:w, asm.disp(1, m::NOTE_VOLUME), asm.d(0))
              asm.btst(m::SLIDES.bit_length - 1, asm.d(0))
              asm.branch(:ne, "rt_music_note_slides")
              fm_slides?(memory) ? asm.clr(:l, asm.idx(2, 0, 1, :w)) : asm.clr(:l, at.call(SLIDE_CURSOR))
              asm.rts
              asm.label("rt_music_note_slides")
              asm.move(:w, asm.disp(1, m::NOTE_WOBBLE), asm.d(0))
              emit_table_place(asm, 1)
              fm_slides?(memory) ? asm.move(:l, asm.a(1), asm.idx(2, 0, 1, :w)) : asm.move(:l, asm.a(1), at.call(SLIDE_CURSOR))
              asm.label("rt_music_note_slide_done")
              asm.rts
            end

            # One cursor's frame, walked inline: the group at the cursor played, as the one cursor of a game with no FM slide is. The cursor
            # is +offset+ bytes into SLIDE_CURSOR.
            def emit_slide_frame(asm, at, offset, label)
              asm.tst(:l, at.call(SLIDE_CURSOR, offset))
              asm.branch(:eq, "#{label}_done")
              asm.movea(:l, at.call(SLIDE_CURSOR, offset), asm.a(1))
              asm.move(:w, asm.post(1), asm.d(0))
              asm.move(:l, asm.a(1), at.call(SLIDE_CURSOR, offset))
              asm.cmp(:w, asm.imm(Genesis::Music::SLIDE_END), asm.d(0))
              asm.branch(:eq, "#{label}_over")
              asm.tst(:w, asm.d(0))
              asm.branch(:eq, "#{label}_done")
              asm.jsr(asm.abs_l("rt_sound_group"))
              asm.bra("#{label}_done")
              asm.label("#{label}_over")
              asm.clr(:l, at.call(SLIDE_CURSOR, offset))
              asm.label("#{label}_done")
            end

            # A2 and D1 = the cursor of the voice the part at ENTRY (A0) plays on (D1 its offset), or on to rt_music_note_slide_done for a voice that
            # cannot slide: channel 1, the first square, has the first cursor, and the FM channels (IR::Tunes::FM_CHANNEL on) the
            # ones after it.
            def emit_cursor_of_channel(asm, at)
              m = Genesis::Music
              asm.move(:w, asm.disp(0, m::CHANNEL), asm.d(1))
              asm.cmp(:w, asm.imm(m::SLIDING_CHANNEL), asm.d(1))
              asm.branch(:ne, "rt_music_note_slide_fm")
              asm.moveq(0, asm.d(1))
              asm.bra("rt_music_note_slide_cursor")
              asm.label("rt_music_note_slide_fm")
              asm.cmp(:w, asm.imm(IR::Tunes::FM_CHANNEL), asm.d(1))
              asm.branch(:lo, "rt_music_note_slide_done")
              asm.cmp(:w, asm.imm(IR::Tunes::FM_CHANNEL + Genesis::Music::FM_PARTS - 1), asm.d(1))
              asm.branch(:hi, "rt_music_note_slide_done")
              asm.sub(:w, asm.imm(IR::Tunes::FM_CHANNEL - 1), asm.d(1))
              asm.label("rt_music_note_slide_cursor")
              asm.lsl(:w, 2, asm.d(1))
              asm.lea(at.call(SLIDE_CURSOR), asm.a(2))
            end

            # rt_music_switch: caught up with the tune the game names (Reference::Player#switch_to_wanted_song).
            # D0 is 1 when that changed what is playing, nought when not.
            def emit_switch(asm, at, memory, level_at, sharing, recorded, count_at_song_start = nil, wakes: nil, lent_channel: nil)
              m = Genesis::Music
              asm.label("rt_music_switch")
              asm.move(:w, at.call(ENDED), asm.d(0))
              asm.branch(:eq, "rt_music_switch_live")
              asm.cmp(:w, at.call(NAMED), asm.d(0))
              asm.branch(:ne, "rt_music_switch_forget")
              asm.move(:w, at.call(STOPS), asm.d(0))
              asm.cmp(:w, at.call(STOPS_SEEN), asm.d(0))
              asm.branch(:ne, "rt_music_switch_forget")
              # Still named, and no stop since: the tune that ended stays quiet.
              asm.tst(:w, at.call(PLAYING))
              asm.branch(:eq, "rt_music_switch_ended")
              asm.jsr(asm.abs_l("rt_music_quiet"))
              asm.label("rt_music_switch_ended")
              asm.clr(:w, at.call(PLAYING))
              asm.moveq(0, asm.d(0))
              asm.rts
              asm.label("rt_music_switch_forget")
              asm.clr(:w, at.call(ENDED))
              asm.label("rt_music_switch_live")
              asm.move(:w, at.call(NAMED), asm.d(0))
              asm.cmp(:w, at.call(PLAYING), asm.d(0))
              asm.branch(:ne, "rt_music_switch_change")
              asm.move(:w, at.call(STOPS), asm.d(0))
              asm.cmp(:w, at.call(STOPS_SEEN), asm.d(0))
              asm.branch(:ne, "rt_music_switch_change")
              asm.moveq(0, asm.d(0))
              asm.rts
              asm.label("rt_music_switch_change")
              asm.clr(:w, at.call(TUNE_HELD)) if holds?(memory)
              asm.clr(:w, at.call(TAKEN)) if takes_voices?(memory) # a song starting gives the voices back
              asm.move(:w, at.call(STOPS), at.call(STOPS_SEEN))
              asm.tst(:w, at.call(PLAYING))
              asm.branch(:eq, "rt_music_switch_quiet")
              asm.jsr(asm.abs_l("rt_music_quiet"))
              asm.label("rt_music_switch_quiet")
              asm.move(:w, at.call(NAMED), asm.d(0))
              asm.move(:w, asm.d(0), at.call(PLAYING))
              asm.branch(:eq, "rt_music_switch_changed")
              # The tune's word in the table of songs, whose place is at SONGS_AT.
              asm.subq(:w, 1, asm.d(0))
              asm.add(:w, asm.d(0), asm.d(0))
              asm.lea(asm.abs_l("music_data"), asm.a(0))
              asm.add(:w, asm.disp(0, m::SONGS_AT), asm.d(0))
              emit_table_place(asm, 1)
              asm.move(:w, asm.ind(1), asm.d(0))
              emit_table_place(asm, 1)
              asm.move(:l, asm.a(1), at.call(SONG))
              asm.clr(:w, at.call(FRAME))
              asm.clr(:w, at.call(AGAIN))
              if exact_loops?(memory) # the first time round ends where the tune's length says, its count standing at the record's
                asm.move(:w, asm.disp(1, m::LENGTH), at.call(LOOP_END))
                asm.move(:w, asm.disp(1, m::EXACT_FIRST), at.call(LOOP_FRACTION))
                asm.move(:w, asm.disp(1, m::EXACT_FIRST), asm.d(0)) # ...and the count as the first time round starts: one loop's fraction back
                asm.sub(:w, asm.disp(1, m::EXACT_FRACTION), asm.d(0))
                asm.move(:w, asm.d(0), at.call(LOOP_PHASE))
              end
              if count_at_song_start # where a song's start sets the effects' tick count (IR::Tunes.effect_count_at_song_start)
                asm.move(:w, asm.imm(count_at_song_start), at.call(EFFECT_TEMPO))
                asm.move(:w, asm.imm(count_at_song_start), at.call(TEMPO_NOW)) # ...and counted at it until it comes round
              end
              emit_song_start_count(asm, at, memory, wakes) if wakes&.count_at_song_start
              asm.jsr(asm.abs_l("rt_music_from_the_top"))
              asm.label("rt_music_switch_changed")
              asm.moveq(1, asm.d(0))
              asm.rts

              asm.label("rt_music_from_the_top")
              part_count(plays_fm_voices?(memory)).times { |part| asm.clr(:w, at.call(CURSORS, part * 2)) }
              part_count(plays_fm_voices?(memory)).times { |part| asm.move(:w, asm.imm(Genesis::Music::NOTE_NEVER_ENDS), at.call(ENDS, part * 2)) } if note_ends?(memory)
              if part_loops?(memory) # each part on its own clock starts again from its first frame
                part_count(plays_fm_voices?(memory)).times do |part|
                  asm.clr(:w, at.call(PART_FRAMES, part * 2))
                  asm.clr(:w, at.call(PART_AGAINS, part * 2))
                end
                emit_part_exact_start(asm, at) if part_exact?(memory)
              end
              asm.rts

              # The playing tune stops (Reference::Player#silence_song; SONG is still the tune's): the voices
              # its parts play on let go, but one a sound effect holds, which stays the effect's; every voice the
              # tune held free, no note held, and the tune's own stop logged (Music.stop_entry).
              asm.label("rt_music_quiet")
              asm.jsr(asm.abs_l("rt_recordings_release_music")) if recorded
              emit_tune_voices_stop_changing(asm, at, memory)
              if level_at
                part_count(plays_fm_voices?(memory)).times do |part|
                  asm.clr(:w, at.call(HELD, part * 2))
                  asm.clr(:w, at.call(HELD_IN, part * 2))
                end
                asm.clr(:w, at.call(HELD_END))
              end
              asm.movea(:l, at.call(SONG), asm.a(0))
              asm.move(:w, asm.disp(0, m::VOICES), asm.d(0))
              Effects.emit_release_tune_voices(asm, at) if sharing
              emit_lent_voice_kept_sounding(asm, at, lent_channel) if lent_channel
              asm.jsr(asm.abs_l("rt_sound_silence"))
              emit_group_at(asm, at.call(SONG), m::STOP_LOG)
              asm.rts
            end

            # A tune stopping leaves a borrowed voice sounding, and forgets the instrument kept for
            # it: D0 the voices about to be stopped.
            def emit_lent_voice_kept_sounding(asm, at, channel)
              asm.clr(:w, at.call(ChipSounds::SONG_PATCH))
              asm.tst(:w, at.call(ChipSounds::PLAY_HOLDS))
              asm.branch(:eq, "rt_music_quiet_nothing_lent")
              asm.and(:w, asm.imm(~(1 << (ChipWrites::FM_FIRST_VOICE + channel - IR::Tunes::FM_CHANNEL)) & 0xFFFF), asm.d(0))
              asm.label("rt_music_quiet_nothing_lent")
            end

            # Where a song's start sets the tempo count on a timer's wake
            # (Reference::Player#step_tempo_counts): the song's own where the effects tick on the
            # song's tempo, the effects' count and its share otherwise.
            def emit_song_start_count(asm, at, memory, wakes)
              count = wakes.count_at_song_start
              places = wakes.on_song_tempo ? [Wakes::SONG_COUNT, Wakes::SONG_SHARE] : [EFFECT_TEMPO, TEMPO_NOW]
              places.each { |place| asm.move(:w, asm.imm(count), at.call(place)) if memory.reserved?(place) }
            end

            # Sets each part's count of its loop's fraction at the start of the first time round (rt_music_from_the_top), from the
            # part's loop record: it ends where the record says, its count stands at the record's first fraction, and as the time round
            # started it stood one loop's fraction back. A record's three exact words are nought for a part that comes round on whole
            # frames. D0 to D3 and A0 to A3 are used.
            def emit_part_exact_start(asm, at)
              m = Genesis::Music
              asm.movea(:l, at.call(SONG), asm.a(3))
              asm.move(:w, asm.disp(3, m::PART_COUNT), asm.d(3))
              asm.lea(asm.disp(3, m::RECORD_BYTES), asm.a(3))
              asm.moveq(0, asm.d(2))
              asm.label("rt_music_part_exact_start")
              asm.tst(:w, asm.d(3))
              asm.branch(:eq, "rt_music_part_exact_started")
              asm.move(:w, asm.disp(3, m::PART_LOOP), asm.d(0))
              asm.branch(:eq, "rt_music_part_exact_next")
              emit_table_place(asm, 2) # A2 = the part's loop record
              asm.lea(at.call(PART_ENDS), asm.a(1))
              asm.move(:w, asm.ind(2), asm.idx(1, 0, 2, :w))
              asm.move(:w, asm.disp(2, m::PART_LOOP_FIRST), asm.d(0))
              asm.lea(at.call(PART_FRACTIONS), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 2, :w))
              asm.sub(:w, asm.disp(2, m::PART_LOOP_FRACTION), asm.d(0))
              asm.lea(at.call(PART_PHASES), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 2, :w))
              asm.lea(at.call(PART_STARTS), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 2, :w))
              asm.label("rt_music_part_exact_next")
              asm.lea(asm.disp(3, m::PART_BYTES), asm.a(3))
              asm.addq(:w, 2, asm.d(2))
              asm.subq(:w, 1, asm.d(3))
              asm.bra("rt_music_part_exact_start")
              asm.label("rt_music_part_exact_started")
            end

            # Sets FALL_SHIFT for the note about to start: how many 256ths of a frame later its first drop falls in this time
            # round than in the first (IR::Tunes.fall_shift). Both counts add the note's place and wrap at a frame, so a
            # word's own wrap is the fraction. D0 to D2 and A0 are used.
            def emit_note_fall_shift(asm, at, memory)
              m = Genesis::Music
              asm.movea(:l, at.call(NOTE), asm.a(0))
              asm.move(:w, asm.disp(0, m::NOTE_SOUNDS), asm.d(1))
              asm.and(:w, asm.imm(0xFF00), asm.d(1))
              if part_exact?(memory) # the part's own counts, as this round started and as the first round did
                asm.move(:w, at.call(PART), asm.d(2))
                asm.add(:w, asm.d(2), asm.d(2))
                asm.lea(at.call(PART_PHASES), asm.a(0))
                asm.move(:w, asm.idx(0, 0, 2, :w), asm.d(0))
                asm.lea(at.call(PART_STARTS), asm.a(0))
                asm.move(:w, asm.idx(0, 0, 2, :w), asm.d(2))
              else
                asm.move(:w, at.call(LOOP_PHASE), asm.d(0))
                asm.movea(:l, at.call(SONG), asm.a(0))
                asm.move(:w, asm.disp(0, m::EXACT_FIRST), asm.d(2))
                asm.sub(:w, asm.disp(0, m::EXACT_FRACTION), asm.d(2)) # ...against the count as the first round started
              end
              asm.add(:w, asm.d(1), asm.d(0)) # the count as this round started, and the place
              asm.add(:w, asm.d(1), asm.d(2))
              asm.and(:l, asm.imm(0xFFFF), asm.d(0))
              asm.and(:l, asm.imm(0xFFFF), asm.d(2))
              asm.sub(:l, asm.d(2), asm.d(0))
              asm.add(:l, asm.imm(128), asm.d(0)) # rounded to the nearest 256th, a half up
              asm.asr(:l, 8, asm.d(0))
              asm.move(:w, asm.d(0), at.call(Sound::FALL_SHIFT))
            end

            # rt_music_song_frame: each part's note whose frame has come, then the frame on
            # (Reference::Player#play_song_frame and #advance_song_frame).
            def emit_song_frame(asm, at, memory, level_at, sharing, recorded, entry, lent_channel = nil)
              m = Genesis::Music
              asm.label("rt_music_song_frame")
              ControllerRead.emit_settle_before_writes(asm, at) if memory.reserved?(ControllerRead::PENDING)
              asm.movea(:l, at.call(SONG), asm.a(0))
              asm.move(:w, asm.disp(0, m::PART_COUNT), at.call(PARTS_IN))
              asm.jsr(asm.abs_l("rt_music_relevel")) if level_at
              if holds?(memory) # a tune held stays on this frame, and no note of it starts
                asm.tst(:w, at.call(TUNE_HELD))
                asm.branch(:ne, "rt_music_song_frame_done")
              end
              asm.clr(:w, at.call(PART))
              asm.label("rt_music_part")
              asm.move(:w, at.call(PART), asm.d(0))
              asm.cmp(:w, at.call(PARTS_IN), asm.d(0))
              asm.branch(:cc, "rt_music_parts_done")
              asm.jsr(asm.abs_l("rt_music_entry"))
              if part_loops?(memory) # a part that loops on its own is on its second list from its own first round
                asm.tst(:w, asm.disp(0, m::PART_LOOP))
                asm.branch(:eq, "rt_music_part_with_song")
                asm.move(:w, at.call(PART), asm.d(1))
                asm.add(:w, asm.d(1), asm.d(1))
                asm.lea(at.call(PART_AGAINS), asm.a(1))
                asm.tst(:w, asm.idx(1, 0, 1, :w))
                asm.branch(:eq, "rt_music_part_pass")
                asm.lea(asm.disp(0, m::AGAIN), asm.a(0))
                asm.bra("rt_music_part_pass")
                asm.label("rt_music_part_with_song")
              end
              asm.tst(:w, at.call(AGAIN))
              asm.branch(:eq, "rt_music_part_pass")
              asm.lea(asm.disp(0, m::AGAIN), asm.a(0))
              asm.label("rt_music_part_pass")
              asm.move(:w, asm.disp(0, m::NOTE_COUNT), asm.d(2))
              asm.move(:w, asm.disp(0, m::NOTES_AT), asm.d(3))
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(CURSORS), asm.a(1))
              asm.move(:w, asm.idx(1, 0, 1, :w), asm.d(0))
              asm.cmp(:w, asm.d(2), asm.d(0))
              asm.branch(:cc, note_ends?(memory) ? "rt_music_part_idle" : "rt_music_part_next")
              # The next note: its frame, and where its groups are.
              asm.mulu(asm.imm(entry ? entry.bytes : note_bytes(memory)), asm.d(0))
              asm.and(:l, asm.imm(0xFFFF), asm.d(3))
              asm.add(:l, asm.d(3), asm.d(0))
              asm.lea(asm.abs_l("music_data"), asm.a(0))
              asm.lea(asm.idx(0, 0, 0), asm.a(1))
              asm.move(:w, asm.disp(1, m::NOTE_FRAME), asm.d(0))
              if note_places?(memory) # a note of the loop with a place falls a frame later where it and the count add up past a frame
                if entry
                  emit_entry_place(asm, entry, entry.place_at, 1)
                else
                  asm.move(:w, asm.disp(1, m::NOTE_SOUNDS), asm.d(1))
                  asm.and(:w, asm.imm(0xFF00), asm.d(1))
                end
                if part_exact?(memory) # ...by the count of the part's own loop
                  asm.move(:w, at.call(PART), asm.d(2))
                  asm.add(:w, asm.d(2), asm.d(2))
                  asm.lea(at.call(PART_PHASES), asm.a(0))
                  asm.add(:w, asm.idx(0, 0, 2, :w), asm.d(1))
                else
                  asm.add(:w, at.call(LOOP_PHASE), asm.d(1))
                end
                asm.branch(:cc, "rt_music_note_on_its_frame")
                asm.addq(:w, 1, asm.d(0))
                asm.label("rt_music_note_on_its_frame")
              end
              if part_loops?(memory) # the frame a note is due on is the part's own, where it loops on its own
                asm.movea(:l, at.call(ENTRY), asm.a(0))
                asm.move(:w, at.call(FRAME), asm.d(1))
                asm.tst(:w, asm.disp(0, m::PART_LOOP))
                asm.branch(:eq, "rt_music_part_clock_chosen")
                asm.move(:w, at.call(PART), asm.d(1))
                asm.add(:w, asm.d(1), asm.d(1))
                asm.lea(at.call(PART_FRAMES), asm.a(0))
                asm.move(:w, asm.idx(0, 0, 1, :w), asm.d(1))
                asm.label("rt_music_part_clock_chosen")
                asm.cmp(:w, asm.d(1), asm.d(0))
              else
                asm.cmp(:w, at.call(FRAME), asm.d(0))
              end
              asm.branch(:ne, note_ends?(memory) ? "rt_music_part_idle" : "rt_music_part_next")
              asm.label("rt_music_part_play")
              emit_copy_kind_into_note(asm, at, memory, entry) if entry
              asm.move(:l, asm.a(1), at.call(NOTE))
              if recorded # a part that plays a recording: its note in Recordings' place
                asm.movea(:l, at.call(ENTRY), asm.a(0))
                asm.move(:w, asm.disp(0, m::CHANNEL), asm.d(0))
                asm.cmp(:w, asm.imm(m::RECORDED_CHANNEL), asm.d(0))
                asm.branch(:cs, "rt_music_part_console")
                asm.jsr(asm.abs_l("rt_music_recorded_note"))
                asm.bra("rt_music_part_passed")
                asm.label("rt_music_part_console")
              end
              emit_skip_lent_voice(asm, at, "rt_music_part_passed", lent_channel) if lent_channel
              if sharing
                # A voice a sound effect holds with a higher rank: the part carries on in time, silent here
                # (Reference::Player#play_song_frame).
                if takes_voices?(memory) # a voice an effect has sounded on: silent for the song, carrying on in time
                  asm.movea(:l, at.call(ENTRY), asm.a(0))
                  asm.move(:w, asm.disp(0, m::CHANNEL), asm.d(1))
                  asm.subq(:w, 1, asm.d(1))
                  asm.moveq(1, asm.d(0))
                  asm.lsl(:w, asm.d(1), asm.d(0))
                  asm.and(:w, at.call(TAKEN), asm.d(0))
                  asm.branch(:ne, "rt_music_part_passed")
                end
                asm.movea(:l, at.call(SONG), asm.a(0))
                asm.move(:w, asm.disp(0, m::RANK), asm.d(0))
                Effects.emit_claim_call(asm, at, fm: plays_fm_voices?(memory), note_places: note_places?(memory))
                asm.branch(:eq, "rt_music_part_passed")
              end
              emit_note_fall_shift(asm, at, memory) if memory.reserved?(Sound::FALL_SHIFT)
              emit_group_at(asm, at.call(NOTE), m::NOTE_HEAD)
              emit_note_loudness(asm, at, memory) if level_at
              emit_group_at(asm, at.call(NOTE), m::NOTE_TAIL)
              asm.clr(:w, at.call(Sound::FALL_SHIFT)) if memory.reserved?(Sound::FALL_SHIFT)
              emit_note_changes(asm, memory)
              asm.label("rt_music_part_passed")
              emit_note_end_kept(asm, at, memory) if note_ends?(memory)
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(CURSORS), asm.a(1))
              asm.addq(:w, 1, asm.idx(1, 0, 1, :w))
              asm.label("rt_music_part_next")
              asm.jsr(asm.abs_l("rt_music_part_clock")) if part_loops?(memory)
              asm.addq(:w, 1, at.call(PART))
              asm.bra("rt_music_part")

              emit_note_end_due(asm, at, memory) if note_ends?(memory)
              emit_part_clock(asm, at, part_exact?(memory)) if part_loops?(memory)

              # rt_music_entry: ENTRY and A0 = where part PART's entry is.
              asm.label("rt_music_entry")
              asm.move(:w, at.call(PART), asm.d(0))
              asm.mulu(asm.imm(m::PART_BYTES), asm.d(0))
              asm.add(:l, at.call(SONG), asm.d(0))
              asm.add(:l, asm.imm(m::RECORD_BYTES + (exact_loops?(memory) ? m::EXACT_BYTES : 0)), asm.d(0))
              asm.move(:l, asm.d(0), at.call(ENTRY))
              asm.movea(:l, asm.d(0), asm.a(0))
              asm.rts

              emit_recorded_note(asm, at, memory, level_at) if recorded

              asm.label("rt_music_parts_done")
              if part_loops?(memory) # a song whose parts loop on their own neither ends nor comes round as a whole
                asm.movea(:l, at.call(ENTRY), asm.a(0))
                asm.tst(:w, asm.disp(0, m::PART_LOOP))
                asm.branch(:ne, "rt_music_song_frame_done")
              end
              asm.addq(:w, 1, at.call(FRAME))
              asm.movea(:l, at.call(SONG), asm.a(0))
              asm.move(:w, at.call(FRAME), asm.d(0))
              asm.cmp(:w, exact_loops?(memory) ? at.call(LOOP_END) : asm.disp(0, m::LENGTH), asm.d(0))
              asm.branch(:cs, "rt_music_song_frame_done")
              asm.tst(:w, asm.disp(0, m::PLAYS_ONCE))
              asm.branch(:eq, "rt_music_round")
              asm.move(:w, at.call(PLAYING), at.call(ENDED)) # a tune that plays once: ended
              asm.rts
              asm.label("rt_music_round")
              asm.move(:w, asm.disp(0, m::LOOP_FRAME), at.call(FRAME))
              asm.move(:w, asm.imm(1), at.call(AGAIN))
              emit_next_loop_end(asm, at) if exact_loops?(memory)
              asm.jsr(asm.abs_l("rt_music_from_the_top"))
              asm.label("rt_music_song_frame_done")
              asm.rts
            end

            # A1 = the note of a part's list that is due, then the note as the rest of the player
            # reads one: the kind's words and the note's own put together in NOTE_COPY, which A1 is
            # left pointing at. It is a few moves for each note, once, as the note is due, where the
            # table keeps the chip writes of a pitch once for every note that shares them. A sound
            # effect's notes (Effects) are whole notes of their own and are read as they were.
            def emit_copy_kind_into_note(asm, at, memory, entry)
              m = Genesis::Music
              base = note_base_bytes(memory)
              asm.move(:l, asm.a(2), asm.pre(M68000::SP))
              asm.lea(at.call(NOTE_COPY), asm.a(2))
              asm.move(:w, asm.disp(1, entry.frame_at), asm.disp(2, m::NOTE_FRAME))
              emit_entry_end(asm, entry, base) if entry.end_at
              emit_entry_number(asm, entry, entry.kind_at, 0)
              asm.mulu(asm.imm(kind_bytes(memory)), asm.d(0))
              asm.lea(asm.abs_l("music_data", m::KINDS_AT), asm.a(0))
              asm.lea(asm.idx(0, 0, 0), asm.a(0))
              (kind_bytes(memory) / 2).times { |word| asm.move(:w, asm.disp(0, word * 2), asm.disp(2, m::NOTE_HEAD + (word * 2))) }
              if entry.place_at
                emit_entry_place(asm, entry, entry.place_at, 0)
                asm.or(:w, asm.d(0), asm.disp(2, m::NOTE_SOUNDS))
              end
              if entry.end_place_at
                emit_entry_place(asm, entry, entry.end_place_at, 0)
                asm.move(:w, asm.d(0), asm.disp(2, SongTable.note_end_place_at(base)))
              end
              asm.movea(:l, asm.a(2), asm.a(1))
              asm.movea(:l, asm.post(M68000::SP), asm.a(2))
            end

            # D<register> = the number at +at+ of the note at A1: a word, or a byte counted up from
            # nought.
            def emit_entry_number(asm, entry, at, register)
              if entry.narrow
                asm.moveq(0, asm.d(register))
                asm.move(:b, asm.disp(1, at), asm.d(register))
              else
                asm.move(:w, asm.disp(1, at), asm.d(register))
              end
            end

            # D<register> = a place of the note at A1 as the note's volume word keeps it: in its
            # high byte.
            def emit_entry_place(asm, entry, at, register)
              emit_entry_number(asm, entry, at, register)
              if entry.narrow
                asm.lsl(:w, 8, asm.d(register))
              else
                asm.and(:w, asm.imm(0xFF00), asm.d(register))
              end
            end

            # The frame the note's rest comes on, into the copy's word at +base+: a wide note has
            # it, and a narrow one has how many frames after its own frame it is, or
            # NARROW_NEVER_ENDS.
            def emit_entry_end(asm, entry, base)
              unless entry.narrow
                asm.move(:w, asm.disp(1, entry.end_at), asm.disp(2, SongTable.note_end_at(base)))
                return
              end

              m = Genesis::Music
              asm.moveq(0, asm.d(0))
              asm.move(:b, asm.disp(1, entry.end_at), asm.d(0))
              asm.cmp(:w, asm.imm(SongTable::NARROW_NEVER_ENDS), asm.d(0))
              asm.branch(:ne, "rt_music_copy_end_counted")
              asm.move(:w, asm.imm(m::NOTE_NEVER_ENDS), asm.d(0))
              asm.bra("rt_music_copy_end_kept")
              asm.label("rt_music_copy_end_counted")
              asm.add(:w, asm.ind(1), asm.d(0))
              asm.label("rt_music_copy_end_kept")
              asm.move(:w, asm.d(0), asm.disp(2, SongTable.note_end_at(base)))
            end

            # rt_music_part_idle: no note of the part is due this frame. The part's sounding note ends here if its frame is the one
            # the note named (Genesis::Music.note_ends?): the part's one rest plays, as a rest of the list would, and the part's
            # cursor stays where it was.
            def emit_note_end_due(asm, at, memory)
              m = Genesis::Music
              asm.label("rt_music_part_idle")
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              asm.move(:w, at.call(FRAME), asm.d(1))
              if part_loops?(memory)
                asm.tst(:w, asm.disp(0, m::PART_LOOP))
                asm.branch(:eq, "rt_music_idle_clock_chosen")
                asm.move(:w, at.call(PART), asm.d(1))
                asm.add(:w, asm.d(1), asm.d(1))
                asm.lea(at.call(PART_FRAMES), asm.a(1))
                asm.move(:w, asm.idx(1, 0, 1, :w), asm.d(1))
                asm.label("rt_music_idle_clock_chosen")
              end
              asm.move(:w, at.call(PART), asm.d(0))
              asm.add(:w, asm.d(0), asm.d(0))
              asm.lea(at.call(ENDS), asm.a(1))
              asm.cmp(:w, asm.idx(1, 0, 0, :w), asm.d(1))
              asm.branch(:ne, "rt_music_part_next")
              asm.move(:w, asm.disp(0, m::HOLDS), asm.d(0))
              asm.and(:w, asm.imm(0xFFFE), asm.d(0))
              asm.branch(:eq, "rt_music_part_next")
              emit_table_place(asm, 1)
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(CURSORS), asm.a(0))
              asm.subq(:w, 1, asm.idx(0, 0, 1, :w)) # played as a note, so the cursor moves on past it: it is put back one first
              asm.bra("rt_music_part_play")
            end

            # What the note just played (NOTE) says about the frame it ends on, kept for its part: the frame a part's clock reaches
            # when its rest is due. A note's place past its frame, added to where the loop's count stood as this time round
            # started, can carry into the next frame, as it does for a note's own frame.
            def emit_note_end_kept(asm, at, memory)
              off_at = note_base_bytes(memory)
              asm.movea(:l, at.call(NOTE), asm.a(1))
              asm.move(:w, asm.disp(1, SongTable.note_end_at(off_at)), asm.d(0))
              if note_places?(memory)
                asm.cmp(:w, asm.imm(Genesis::Music::NOTE_NEVER_ENDS), asm.d(0))
                asm.branch(:eq, "rt_music_note_end_kept")
                asm.move(:w, asm.disp(1, SongTable.note_end_place_at(off_at)), asm.d(1))
                if part_exact?(memory)
                  asm.move(:w, at.call(PART), asm.d(2))
                  asm.add(:w, asm.d(2), asm.d(2))
                  asm.lea(at.call(PART_PHASES), asm.a(0))
                  asm.add(:w, asm.idx(0, 0, 2, :w), asm.d(1))
                else
                  asm.add(:w, at.call(LOOP_PHASE), asm.d(1))
                end
                asm.branch(:cc, "rt_music_note_end_kept")
                asm.addq(:w, 1, asm.d(0))
                asm.label("rt_music_note_end_kept")
              end
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(ENDS), asm.a(0))
              asm.move(:w, asm.d(0), asm.idx(0, 0, 1, :w))
            end

            # rt_music_part_clock: the part at ENTRY moves its own frame on, if it loops on its own
            # (Reference::Player#advance_part_frames): at its end it goes back to the frame it comes round to,
            # on its list for the rounds after the first, from that list's first note. D0, D1, A0 to A2 are used.
            def emit_part_clock(asm, at, exact)
              m = Genesis::Music
              asm.label("rt_music_part_clock")
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              asm.move(:w, asm.disp(0, m::PART_LOOP), asm.d(0))
              asm.branch(:eq, "rt_music_part_clock_done")
              emit_table_place(asm, 2) # A2 = the part's loop: where it comes round at, then to
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(PART_FRAMES), asm.a(1))
              asm.addq(:w, 1, asm.idx(1, 0, 1, :w))
              asm.move(:w, asm.idx(1, 0, 1, :w), asm.d(0))
              if exact
                asm.lea(at.call(PART_ENDS), asm.a(0))
                asm.cmp(:w, asm.idx(0, 0, 1, :w), asm.d(0))
              else
                asm.cmp(:w, asm.ind(2), asm.d(0))
              end
              asm.branch(:cs, "rt_music_part_clock_done")
              asm.move(:w, asm.disp(2, 2), asm.idx(1, 0, 1, :w))
              emit_part_next_end(asm, at) if exact
              asm.lea(at.call(PART_AGAINS), asm.a(1))
              asm.move(:w, asm.imm(1), asm.idx(1, 0, 1, :w))
              asm.lea(at.call(CURSORS), asm.a(1))
              asm.clr(:w, asm.idx(1, 0, 1, :w))
              asm.label("rt_music_part_clock_done")
              asm.rts
            end

            # The part at ENTRY has come round (rt_music_part_clock; D1 its word's place in the arrays, A2 its loop record): where its next
            # time round ends. A part that keeps the fraction of its loop adds the loop's fraction to its count, and the time round is the
            # loop's whole frames, and one more where the count comes round (IR::Tunes.exact_loop_between); any other ends where its
            # record says. D0 to D3, A0 and A1 are used.
            def emit_part_next_end(asm, at)
              m = Genesis::Music
              asm.lea(at.call(PART_FRACTIONS), asm.a(0))
              asm.lea(at.call(PART_PHASES), asm.a(1))
              asm.move(:w, asm.idx(0, 0, 1, :w), asm.idx(1, 0, 1, :w))
              asm.move(:w, asm.disp(2, m::PART_LOOP_WHOLE), asm.d(0))
              asm.move(:w, asm.disp(2, m::PART_LOOP_FRACTION), asm.d(2))
              asm.move(:w, asm.d(0), asm.d(3))
              asm.or(:w, asm.d(2), asm.d(3))
              asm.lea(at.call(PART_ENDS), asm.a(1))
              asm.branch(:eq, "rt_music_part_end_whole") # a part that comes round on whole frames
              asm.moveq(0, asm.d(3))
              asm.move(:w, asm.idx(0, 0, 1, :w), asm.d(3))
              asm.and(:l, asm.imm(0xFFFF), asm.d(2))
              asm.add(:l, asm.d(2), asm.d(3))
              asm.move(:w, asm.d(3), asm.idx(0, 0, 1, :w))
              asm.swap(asm.d(3)) # the carry out of the count: 1 where it came round
              asm.add(:w, asm.d(3), asm.d(0))
              asm.add(:w, asm.disp(2, 2), asm.d(0))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 1, :w))
              asm.bra("rt_music_part_end_set")
              asm.label("rt_music_part_end_whole")
              asm.move(:w, asm.ind(2), asm.idx(1, 0, 1, :w))
              asm.label("rt_music_part_end_set")
            end

            # A0 = the playing tune's record, as it comes round: LOOP_END is where the next time round ends. A
            # tune that keeps the fraction of its loop adds the loop's fraction to the count, and the time round
            # is its whole frames, and one more where the count comes round (IR::Tunes.exact_loop); any other
            # ends at its length. D0 to D2 are used.
            def emit_next_loop_end(asm, at)
              m = Genesis::Music
              asm.move(:w, at.call(LOOP_FRACTION), at.call(LOOP_PHASE))
              asm.move(:w, asm.disp(0, m::LENGTH), at.call(LOOP_END))
              asm.move(:w, asm.disp(0, m::EXACT_WHOLE), asm.d(0))
              asm.move(:w, asm.disp(0, m::EXACT_FRACTION), asm.d(1))
              asm.move(:w, asm.d(0), asm.d(2))
              asm.or(:w, asm.d(1), asm.d(2))
              asm.branch(:eq, "rt_music_loop_end_set") # a tune that comes round on whole frames
              asm.moveq(0, asm.d(2))
              asm.move(:w, at.call(LOOP_FRACTION), asm.d(2))
              asm.and(:l, asm.imm(0xFFFF), asm.d(1))
              asm.add(:l, asm.d(1), asm.d(2))
              asm.move(:w, asm.d(2), at.call(LOOP_FRACTION))
              asm.swap(asm.d(2)) # the carry out of the count: 1 where it came round
              asm.add(:w, asm.d(2), asm.d(0))
              asm.add(:w, asm.disp(0, m::LOOP_FRAME), asm.d(0))
              asm.move(:w, asm.d(0), at.call(LOOP_END))
              asm.label("rt_music_loop_end_set")
            end

            # rt_music_recorded_note: the note at NOTE of a part that plays a recording, D0 its channel
            # (Genesis::Music::RECORDED_CHANNEL on): a note takes the place for the part (rt_recordings_note),
            # and logs itself if it found it; a rest gives the part's place back and logs itself whether the
            # part had it or not (Reference::Player#play_song_frame).
            def emit_recorded_note(asm, at, memory, level_at)
              m = Genesis::Music
              asm.label("rt_music_recorded_note")
              asm.sub(:w, asm.imm(m::RECORDED_CHANNEL - 1), asm.d(0)) # the part's own number in Recordings' place
              asm.move(:w, asm.d(0), asm.d(1))
              asm.movea(:l, at.call(NOTE), asm.a(0))
              asm.move(:w, asm.disp(0, m::NOTE_RECORDING), asm.d(2))
              asm.branch(:ne, "rt_music_recorded_note_plays")
              asm.move(:w, asm.d(1), asm.d(0))
              asm.jsr(asm.abs_l("rt_recordings_note_release"))
              asm.bra("rt_music_recorded_note_log")
              asm.label("rt_music_recorded_note_plays")
              if memory.reserved?(Recordings::GLIDES) # a note that glides (SongTable::GLIDES, the row's top bit)
                asm.branch(:pl, "rt_music_recorded_note_strikes")
                asm.and(:w, asm.imm(m::GLIDES - 1), asm.d(2))
                asm.subq(:w, 1, asm.d(2))
                asm.move(:w, asm.d(2), asm.d(0))
                asm.jsr(asm.abs_l("rt_recordings_glide"))
                asm.tst(:w, asm.d(0))
                asm.branch(:eq, "rt_music_recorded_note_done") # no note to carry on: not heard
                asm.bra("rt_music_recorded_note_log")
                asm.label("rt_music_recorded_note_strikes")
              end
              asm.subq(:w, 1, asm.d(2))
              asm.move(:w, asm.d(2), asm.d(0))
              asm.movea(:l, at.call(SONG), asm.a(0))
              asm.move(:w, asm.disp(0, m::RANK), asm.d(2))
              asm.addq(:w, 1, asm.d(2)) # above the game's own sounds, at nought
              asm.jsr(asm.abs_l("rt_recordings_note"))
              asm.tst(:w, asm.d(0))
              asm.branch(:eq, "rt_music_recorded_note_done") # no place: not heard
              asm.label("rt_music_recorded_note_log")
              emit_group_at(asm, at.call(NOTE), m::NOTE_HEAD)
              emit_recorded_note_level(asm, at, memory) if level_at
              asm.label("rt_music_recorded_note_done")
              asm.rts
            end

            # The heard recorded note at NOTE under the music volume (Reference::Player#record_note_volume): the
            # part's record held for a new level to reach, nought for a rest, the part in HELD_ORDER, and its
            # loudness at the level logged. A Genesis plays a recording at the one loudness, so only the log
            # hears it.
            def emit_recorded_note_level(asm, at, _memory)
              m = Genesis::Music
              asm.movea(:l, at.call(NOTE), asm.a(0))
              asm.moveq(0, asm.d(3))
              asm.tst(:w, asm.disp(0, m::NOTE_RECORDING))
              asm.branch(:eq, "rt_music_recorded_level_rest")
              asm.move(:w, asm.disp(0, m::NOTE_WOBBLE), asm.d(3))
              asm.label("rt_music_recorded_level_rest")
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(HELD), asm.a(1))
              asm.move(:w, asm.d(3), asm.idx(1, 0, 1, :w))
              emit_part_listed(asm, at, "rt_music_recorded_level_listed")
              asm.movea(:l, at.call(NOTE), asm.a(0))
              asm.move(:w, asm.disp(0, m::NOTE_WOBBLE), asm.d(0))
              asm.jsr(asm.abs_l("rt_music_level_entry"))
              asm.move(:w, asm.ind(1), asm.d(0))
              asm.jsr(asm.abs_l("rt_sound_group"))
            end

            # The part at PART (D1, two bytes a part) put at the end of HELD_ORDER, if it is not there.
            def emit_part_listed(asm, at, label)
              asm.lea(at.call(HELD_IN), asm.a(1))
              asm.tst(:w, asm.idx(1, 0, 1, :w))
              asm.branch(:ne, label)
              asm.move(:w, asm.imm(1), asm.idx(1, 0, 1, :w))
              asm.move(:w, at.call(HELD_END), asm.d(1))
              asm.lea(at.call(HELD_ORDER), asm.a(1))
              asm.move(:w, at.call(PART), asm.idx(1, 0, 1, :w))
              asm.addq(:w, 2, at.call(HELD_END))
              asm.label(label)
            end

            # A note's loudness, between its head and its tail (Genesis::Music#part_layout): its volume as
            # written held for a new level to reach, if its voice holds one, and its loudness at the level
            # written and logged.
            def emit_note_loudness(asm, at, memory)
              m = Genesis::Music
              asm.movea(:l, at.call(NOTE), asm.a(0))
              asm.move(:w, asm.disp(0, m::NOTE_VOLUME), asm.d(3))
              # A note that fades by itself is not held for a new level: one struck again would start its
              # fade over (IR::Tunes.changes_by_itself?), so the level reaches its next note.
              asm.move(:w, asm.d(3), asm.d(0))
              asm.btst(m::RINGS_ALONE.bit_length - 1, asm.d(0))
              asm.branch(:eq, "rt_music_note_may_hold")
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              asm.move(:w, asm.disp(0, m::CHANNEL), asm.d(0))
              asm.jsr(asm.abs_l("rt_music_unhold"))
              asm.bra("rt_music_note_not_held")
              asm.label("rt_music_note_may_hold")
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              if note_ends?(memory) # the word keeps the part's rest beside its holds bit
                asm.move(:w, asm.disp(0, m::HOLDS), asm.d(0))
                asm.and(:w, asm.imm(1), asm.d(0))
              else
                asm.tst(:w, asm.disp(0, m::HOLDS))
              end
              asm.branch(:eq, "rt_music_note_not_held")
              asm.move(:w, asm.d(3), asm.d(0))
              asm.and(:w, asm.imm(held_bits(memory)), asm.d(0))
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(HELD), asm.a(1))
              asm.move(:w, asm.d(0), asm.idx(1, 0, 1, :w))
              emit_part_listed(asm, at, "rt_music_note_listed")
              asm.label("rt_music_note_not_held")
              asm.movea(:l, at.call(NOTE), asm.a(0))
              asm.move(:w, asm.disp(0, m::NOTE_VOLUME), asm.d(0))
              asm.and(:w, asm.imm(held_bits(memory)), asm.d(0))
              if swells?(memory)
                # A note that swells logs where it starts, and climbs by itself from there.
                asm.move(:w, asm.disp(0, m::NOTE_SWELL), asm.d(3))
                asm.branch(:eq, "rt_music_note_plain")
                asm.and(:w, asm.imm(m::PLAIN_VOLUME), asm.d(0))
                asm.jsr(asm.abs_l("rt_music_scaled"))
                asm.add(:w, asm.d(0), asm.d(0))
                asm.add(:w, asm.d(3), asm.d(0))
                asm.add(:w, asm.imm(m::SWELL_STARTS), asm.d(0))
                emit_table_place(asm, 2)
                asm.move(:w, asm.ind(2), asm.d(0))
                asm.jsr(asm.abs_l("rt_sound_group"))
                asm.bra("rt_music_note_loud")
                asm.label("rt_music_note_plain")
              end
              asm.jsr(asm.abs_l("rt_music_loudness"))
              asm.label("rt_music_note_loud") if swells?(memory)
            end

            # The music volume moved (Reference::Player#apply_music_volume): at the start of a frame of the
            # tune, before any note, every part whose voice holds a note writes and logs its loudness at the
            # new level, in the order the parts first took their voices (HELD_ORDER).
            #
            # rt_music_unhold: the playing tune's part on channel D0 taken out of HELD_ORDER, its note no longer
            # held, as a sound effect takes its voice (Reference::Player#play_effect_frame).
            #
            # rt_music_loudness: the part at ENTRY's loudness group for the volume in D0 at the level.
            # rt_music_scaled: D0 = the volume in D0 at the level (IR::Tunes.scaled_volume).
            # rt_music_level_entry: A1 = where the level's entry is in the record at place D0.
            def emit_level(asm, at, memory, level_at, recorded, lent_channel = nil)
              m = Genesis::Music
              full = IR::Tunes::FULL_LEVEL
              asm.label("rt_music_relevel")
              asm.move(:w, asm.abs_l(level_at, 2), asm.d(0))
              asm.eor(:w, asm.imm(full), asm.d(0))
              asm.cmp(:w, at.call(LEVEL_SET), asm.d(0))
              asm.branch(:ne, "rt_music_relevel_moved")
              asm.rts
              asm.label("rt_music_relevel_moved")
              asm.move(:w, asm.d(0), at.call(LEVEL_SET))
              asm.clr(:w, at.call(HELD_WALK)) # where in HELD_ORDER, two bytes a part
              asm.label("rt_music_relevel_part")
              asm.move(:w, at.call(HELD_WALK), asm.d(1))
              asm.cmp(:w, at.call(HELD_END), asm.d(1))
              asm.branch(:cc, "rt_music_relevel_done")
              asm.lea(at.call(HELD_ORDER), asm.a(1))
              asm.move(:w, asm.idx(1, 0, 1, :w), at.call(PART))
              asm.move(:w, at.call(PART), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.lea(at.call(HELD), asm.a(1))
              asm.move(:w, asm.idx(1, 0, 1, :w), asm.d(3))
              asm.branch(:eq, "rt_music_relevel_next")
              asm.jsr(asm.abs_l("rt_music_entry"))
              emit_relevel_skip_lent(asm, at, lent_channel) if lent_channel
              if recorded
                asm.cmp(:w, asm.imm(m::RECORDED_CHANNEL), asm.disp(0, m::CHANNEL))
                asm.branch(:cs, "rt_music_relevel_console")
                asm.move(:w, asm.disp(0, m::CHANNEL), asm.d(1))
                asm.sub(:w, asm.imm(m::RECORDED_CHANNEL - 1), asm.d(1))
                asm.move(:w, asm.d(3), asm.pre(M68000::SP))
                asm.move(:w, asm.d(1), asm.d(0))
                asm.jsr(asm.abs_l("rt_recordings_sounding_for"))
                asm.move(:w, asm.post(M68000::SP), asm.d(3))
                asm.tst(:w, asm.d(0))
                asm.branch(:eq, "rt_music_relevel_next")
                asm.move(:w, asm.d(3), asm.d(0))
                asm.jsr(asm.abs_l("rt_music_level_entry"))
                asm.move(:w, asm.ind(1), asm.d(0))
                asm.jsr(asm.abs_l("rt_sound_group"))
                asm.bra("rt_music_relevel_next")
                asm.label("rt_music_relevel_console")
              end
              asm.move(:w, asm.d(3), asm.d(0))
              asm.jsr(asm.abs_l("rt_music_loudness"))
              asm.label("rt_music_relevel_next")
              asm.addq(:w, 2, at.call(HELD_WALK))
              asm.bra("rt_music_relevel_part")
              asm.label("rt_music_relevel_done")
              asm.rts

              asm.label("rt_music_level_entry")
              asm.move(:w, at.call(LEVEL_SET), asm.d(1))
              asm.eor(:w, asm.imm(full), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(1))
              asm.add(:w, asm.d(1), asm.d(0))
              emit_table_place(asm, 1)
              asm.rts

              asm.label("rt_music_unhold")
              asm.tst(:w, at.call(PLAYING))
              asm.branch(:eq, "rt_music_unhold_done")
              asm.move(:w, asm.d(0), at.call(CHANNEL_FOUND))
              asm.movea(:l, at.call(SONG), asm.a(0))
              asm.move(:w, asm.disp(0, m::PART_COUNT), at.call(PARTS_IN))
              # An effect's own entry and part are its own: this finds the tune's on that channel.
              asm.move(:w, at.call(PART), asm.pre(M68000::SP))
              asm.move(:l, at.call(ENTRY), asm.pre(M68000::SP))
              asm.clr(:w, at.call(PART))
              asm.label("rt_music_unhold_find")
              asm.move(:w, at.call(PART), asm.d(0))
              asm.cmp(:w, at.call(PARTS_IN), asm.d(0))
              asm.branch(:cc, "rt_music_unhold_back")
              asm.jsr(asm.abs_l("rt_music_entry"))
              asm.move(:w, asm.disp(0, m::CHANNEL), asm.d(0))
              asm.cmp(:w, at.call(CHANNEL_FOUND), asm.d(0))
              asm.branch(:eq, "rt_music_unhold_found")
              asm.addq(:w, 1, at.call(PART))
              asm.bra("rt_music_unhold_find")
              asm.label("rt_music_unhold_found")
              asm.move(:w, at.call(PART), asm.d(0))
              asm.add(:w, asm.d(0), asm.d(0))
              asm.lea(at.call(HELD), asm.a(1))
              asm.clr(:w, asm.idx(1, 0, 0, :w))
              asm.lea(at.call(HELD_IN), asm.a(1))
              asm.tst(:w, asm.idx(1, 0, 0, :w))
              asm.branch(:eq, "rt_music_unhold_back")
              asm.clr(:w, asm.idx(1, 0, 0, :w))
              # Out of the list: every part after it moves down a place.
              asm.lea(at.call(HELD_ORDER), asm.a(1))
              asm.moveq(0, asm.d(1))
              asm.label("rt_music_unhold_seek")
              asm.move(:w, at.call(PART), asm.d(0))
              asm.cmp(:w, asm.idx(1, 0, 1, :w), asm.d(0))
              asm.branch(:eq, "rt_music_unhold_shift")
              asm.addq(:w, 2, asm.d(1))
              asm.bra("rt_music_unhold_seek")
              asm.label("rt_music_unhold_shift")
              asm.move(:w, asm.idx(1, 2, 1, :w), asm.idx(1, 0, 1, :w))
              asm.addq(:w, 2, asm.d(1))
              asm.cmp(:w, at.call(HELD_END), asm.d(1))
              asm.branch(:cs, "rt_music_unhold_shift")
              asm.subq(:w, 2, at.call(HELD_END))
              asm.label("rt_music_unhold_back")
              asm.move(:l, asm.post(M68000::SP), at.call(ENTRY))
              asm.move(:w, asm.post(M68000::SP), at.call(PART))
              asm.label("rt_music_unhold_done")
              asm.rts

              asm.label("rt_music_loudness")
              if sides?(memory)
                # The note's side in its upper bits is which of the part's lists: each is a word for each of
                # the sixteen volumes, 32 bytes.
                asm.move(:w, asm.d(0), asm.d(2))
                asm.lsr(:w, 5, asm.d(2))
                # With FM instruments the instrument's number, above the side's bits, is which block of four lists.
                asm.and(:w, asm.imm(fm_variants?(memory) ? 0x3E0 : 0x60), asm.d(2))
                asm.move(:w, asm.d(2), at.call(LOUDNESS_LIST))
              end
              asm.and(:w, asm.imm(m::PLAIN_VOLUME), asm.d(0))
              asm.jsr(asm.abs_l("rt_music_scaled"))
              asm.add(:w, asm.d(0), asm.d(0))
              asm.movea(:l, at.call(ENTRY), asm.a(0))
              asm.add(:w, asm.disp(0, m::LOUDNESS_GROUPS), asm.d(0))
              asm.add(:w, at.call(LOUDNESS_LIST), asm.d(0)) if sides?(memory)
              emit_table_place(asm, 1)
              asm.move(:w, asm.ind(1), asm.d(0))
              asm.jmp(asm.abs_l("rt_sound_group"))

              asm.label("rt_music_scaled")
              asm.move(:w, at.call(LEVEL_SET), asm.d(1))
              asm.eor(:w, asm.imm(full), asm.d(1))
              asm.mulu(asm.d(1), asm.d(0))
              asm.lsr(:w, IR::Tunes::LEVEL_SHIFT, asm.d(0))
              asm.rts
            end

            # rt_sound_group (D0 = where a group is in the table): each of its commands sent to the chips, or
            # its entry put in the sound log, until its end.
            def emit_group(asm, falls: false, calls: false, keeps: false)
              m = Genesis::Music
              asm.label("rt_sound_group")
              emit_table_place(asm, 2)
              asm.label("rt_sound_group_next")
              asm.move(:w, asm.post(2), asm.d(6))
              asm.branch(:eq, "rt_sound_group_done")
              asm.moveq(0, asm.d(0))
              asm.move(:w, asm.post(2), asm.d(0))
              asm.moveq(0, asm.d(1))
              asm.move(:w, asm.post(2), asm.d(1))
              asm.move(:l, asm.a(2), asm.pre(M68000::SP))
              # A call runs the group whose place is its first number, with the walk's own place
              # kept on the stack.
              commands = Sound::ROUTINES.merge(m::GROUP_LOG => "rt_sound_log")
              commands = commands.merge(m::GROUP_CALL => "rt_sound_group") if calls
              commands = commands.merge(Sound::FALL_ROUTINES) if falls
              commands = commands.merge(m::GROUP_KEEP => "rt_music_keep_patch") if keeps
              commands.each do |command, routine|
                skip = "rt_sound_group_not_#{command}"
                asm.cmp(:w, asm.imm(command), asm.d(6))
                asm.branch(:ne, skip)
                asm.jsr(asm.abs_l(routine))
                asm.bra("rt_sound_group_sent")
                asm.label(skip)
              end
              asm.label("rt_sound_group_sent")
              asm.movea(:l, asm.post(M68000::SP), asm.a(2))
              asm.bra("rt_sound_group_next")
              asm.label("rt_sound_group_done")
              asm.rts
            end
          end
        end
      end
    end
  end
end
