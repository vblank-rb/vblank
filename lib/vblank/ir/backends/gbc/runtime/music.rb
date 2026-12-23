# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # The music player, which runs in the frame's interrupt — once for every frame the
          # screen shows, however long the game's passes take — as the Advance's does: the game
          # only names a tune (rt_music_play) or stops it (rt_music_stop), and the player
          # walks each part's notes (GBC::Music) a frame at a time, writing each note into its
          # voice's registers as its frame comes.
          #
          # How loud a note sounds is its own volume times the music's level — the game's
          # `music_volume`, kept in a variable of the game's (IR::Tunes::LEVEL) — read as the note
          # starts. A game that never sets how loud the music is plays it at full.
          #
          # It runs between any two instructions of the game, so it keeps every register, uses
          # nothing the game's code uses, and reads only the part of the cartridge always in view.
          module Music
            NAMED = "rt music named" # The tune the game named last, 1 up (0 for none)
            PLAYING = "rt music playing" # The tune playing, 1 up
            START = "rt music start" # 1 when the named tune is to start at the next frame
            FRAME = "rt music frame" # 16 bits: the frame of the tune about to play
            AGAIN = "rt music again" # 1 once the tune has come round
            SONG = "rt music song" # Where the playing tune is in the music table
            NEXT = "rt music next" # Each part's next note, 16 bits each
            PART = "rt music part" # The part being played: its voice, its tone, how many notes, where they are
            PARTS = 4
            # What each voice is holding, for a new music level to reach it: the volume its note was
            # written at (0 for a rest), for the two square voices and the wave voice; and for the
            # two square voices, which take a volume only as a note starts and so are sounded again,
            # the note's tuning and duty. A drum hit on the noise voice rings and fades by itself,
            # so it is not held. LEVEL_SET is the level the held notes were set at, kept as the
            # level with its 16s bit turned over, so a memory that starts at nought means full.
            HELD = "rt music held"
            TUNINGS = "rt music tunings"
            DUTIES = "rt music duties"
            LEVEL_SET = "rt music level set"
            NOTE_VOLUME = "rt music note volume" # The note being played's volume, as written
            # ...and how it slides its pitch, in a game where a note does (GBC::Music.note_bytes).
            NOTE_SLIDE = "rt music note slide"
            # ...and its own waveform, 1 up, or nought for its part's, in a game where a wave note
            # names one (GBC::Music.note_bytes).
            NOTE_WAVE = "rt music note wave"
            # ...and, in a game where a note plays from one speaker, a rest's speakers, set once the
            # voice is quiet, or 0xFF for a note, whose speakers are set before it starts.
            REST_SPEAKER = "rt music rest speaker"
            NOT_A_REST = 0xFF
            HELD_VOICES = 3
            # The waveform in the wave voice, 1 up, in a game with sound effects: a song's part and an
            # effect's can each sound in their own, so a note puts its own in when it is not there.
            WAVE_LOADED = "rt music wave loaded"
            # A wave note held across a recording, in a game that plays one (Runtime::Clips): the
            # recording has the voice while it plays, so the note's tuning and waveform are kept
            # beside what HELD keeps of it, and WAVE_BACK is set as the recording ends, for the next
            # frame to put the note back (rt_music_wave_back) rather than leave it quiet until the
            # part's next note.
            WAVE_TUNING = "rt music wave tuning"
            WAVE_SHAPE = "rt music wave shape"
            WAVE_BACK = "rt music wave back"
            # 1 while the game holds the tune where it is, in a game that asks for it
            # (Reference::Player#hold). One byte, which the player clears as the tune changes.
            TUNE_HELD = "rt music tune held"
            # 16 bits: the ticks from here with no note to start and no loop to take, so each is
            # counted off without walking the parts. A game whose songs walk several ticks in a wake
            # keeps it (DriverTimer.walks_several?).
            QUIET_TICKS = "rt music quiet ticks"

            # A square part's first register, by voice.
            SQUARE_REGISTERS = { 1 => Console::GBCHardware::NR11, 2 => Console::GBCHardware::NR21 }.freeze

            module_function

            # Whether the display's interrupt is let in while the player runs outside an interrupt:
            # in a game that bends rows. One that plays a recording lets it in its own way
            # (Runtime::Clips), and on a driver's timer the player runs from the wakes
            # (Runtime::DriverTimer).
            def line_interrupt_let_in?(memory, rows_bent)
              rows_bent && !Clips.any?(memory) && !DriverTimer.any?(memory)
            end

            # What +block+ emits, with the display's interrupt let in while it runs where the game
            # wants it (#line_interrupt_let_in?), and as it is otherwise. Entered and left with
            # interrupts held off.
            #
            # A bent row is scrolled as the line before it ends, and a frame of music takes several
            # lines, so music that held every interrupt off would leave those rows unbent. The
            # blank's interrupt still waits for the music to end.
            def emit_line_interrupt_let_in(asm, memory, rows_bent)
              return yield unless line_interrupt_let_in?(memory, rows_bent)

              DriverTimer.emit_interrupts_let_in(asm, Console::GBCHardware::INT_STAT) { yield }
            end

            # A at the sound chip's +register+ (its address, or [:c] for the one C names).
            def emit_sound_write(asm, _memory, register)
              asm.load_high(register, :a)
            end

            # Songs kept in the cartridge's banks (GBC::Music#sections): the bank the game's code put
            # in view last (SM83#select_rom_bank notes it here), which the player puts back once it
            # has read a part's notes from that part's own bank — kept at PART_BANK in [PART].
            BANK_NOTED = "rt music bank noted"
            PART_BANK = 6

            def banked?(memory) = memory.reserved?(BANK_NOTED)

            # Whether each wave note puts its waveform in, rather than the tune at its start: in a game
            # whose sound effects or recordings can sound on the wave voice with a waveform of their
            # own (WAVE_LOADED holds which is in), so a note after them finds its own gone, or whose
            # wave notes name waveforms of their own.
            def reloads_wave?(memory) = memory.reserved?(WAVE_LOADED)

            # Whether a wave note can name a waveform of its own (NOTE_WAVE).
            def note_waves?(memory) = memory.reserved?(NOTE_WAVE)

            # A = the waveform of the note being played, 1 up: its own (NOTE_WAVE), or else its part's
            # ([PART] + 1). +own+ is the label the own way goes to, one for each place this is written.
            def emit_note_waveform(asm, memory, part, own)
              if note_waves?(memory)
                asm.load(:a, [memory[NOTE_WAVE]])
                asm.and_a(:a)
                asm.jump_relative(:nz, own)
              end
              asm.load(:a, [part + 1])
              asm.inc(:a)
              asm.label(own) if note_waves?(memory)
            end

            # Whether a wave note held across a recording is put back as it ends (WAVE_BACK).
            def wave_back?(memory) = memory.reserved?(WAVE_BACK)

            # Whether the game holds its music (TUNE_HELD).
            def holds?(memory) = memory.reserved?(TUNE_HELD)

            # A tune that plays once and has reached its end, in a game that has one
            # (IR::Tunes.plays_once?): its number, 1 up, as PLAYING had it, or 0 for none. Set at the
            # end of its last frame; the next frame quiets it (rt_music_end), as the interpreter's
            # player does (Reference::Player#advance_song_frame keeps @ended, and
            # #switch_to_wanted_song quiets it on the step after). Quieted on the last frame itself,
            # that frame is silent and the tune is one frame short.
            #
            # It stays ended while the game goes on naming it, even in a pass that names another tune
            # first and then this one again, so the switch keeps it (rt_music_tick). Another tune
            # taken up, or a stop, forgets it.
            ENDED = "rt music ended"

            def tune_plays_once?(memory) = memory.reserved?(ENDED)

            # Songs' entries kept in a bank (GBC::Music#entries_in_banks?): the playing song's entry,
            # copied here from its bank as the song starts, which SONG then names. Every reading of the
            # song after that — its parts, its length, where it comes round from — reads this copy, so
            # the player puts no bank in view for it on any other frame.
            ENTRY_COPY = "rt music entry copy"

            def entries_in_banks?(memory) = memory.reserved?(ENTRY_COPY)

            # The sound effects' timer, in a game whose effects are on one (IR::Tunes.effect_clock_step):
            # its count, two bytes from power-on, and whether the frame playing now has a tick (not
            # nought) or none; and while a pass over the effects starts what was asked for, at once, and
            # plays nothing else, not nought. Each side of the tune is two such passes (#emit_tick): what
            # was asked for starts, and then, on a frame with a tick, every effect moves on that tick.
            EFFECT_CLOCK = "rt sfx clock"
            EFFECT_TICKED = "rt sfx ticked"
            EFFECTS_STARTING = "rt sfx starting"
            # ...and where the effects' tempo is counted on a driver's own interrupt
            # (IR::Tunes.effect_tempo_step), the clock above is the interrupt's and EFFECT_TICKED
            # the frame's interrupts. These are the tempo's count, two bytes from power-on, and
            # whether an effect started this frame moves on with the tick playing now, one not on
            # the frame's first interrupt (#emit_find_first_tick).
            EFFECT_TEMPO = "rt sfx tempo"
            STARTED_MOVE_ON = "rt sfx started move on"
            # ...and, where a song's start sets the count or the effects count at the tune's tempo, what it adds
            # until it next comes round after a song's start, nought for the tempo (rt_sfx_tempo_step).
            TEMPO_NOW = "rt sfx tempo now"

            def reserve(memory, effects: [], slides: false, pans: false, wobbles: false, shapes: false, waves: false, swells: false,
                        noise_swells: false, banked: false, holds: false, effect_table: false, entries_in_banks: false, tune_plays_once: false,
                        effect_clock_step: nil, effect_tempo_step: nil, tempo_now: false)
              if effect_clock_step
                memory.reserve(EFFECT_CLOCK, 2)
                memory.reserve(EFFECT_TICKED, 1)
                memory.reserve(EFFECTS_STARTING, 1)
              end
              if effect_clock_step && effect_tempo_step
                memory.reserve(EFFECT_TEMPO, 2)
                memory.reserve(STARTED_MOVE_ON, 1)
                memory.reserve(TEMPO_NOW, 2) if tempo_now
              end
              memory.reserve(BANK_NOTED, 1) if banked || entries_in_banks
              memory.reserve(ENTRY_COPY, GBC::Music::ENTRY_MOST) if entries_in_banks
              memory.reserve(TUNE_HELD, 1) if holds
              memory.reserve(ENDED, 1) if tune_plays_once
              reserve_song_player(memory, banked)
              memory.reserve(WAVE_LOADED, 1) unless effects.empty? && !Clips.any?(memory) && !waves
              memory.reserve(NOTE_WAVE, 1) if waves
              if Clips.any?(memory)
                memory.reserve(WAVE_TUNING, 2)
                memory.reserve(WAVE_SHAPE, 1)
                memory.reserve(WAVE_BACK, 1)
              end
              memory.reserve(NOTE_SLIDE, 1) if slides
              memory.reserve(REST_SPEAKER, 1) if pans
              memory.reserve(WOBBLES, WOBBLE_BYTES * WOBBLE_VOICES) if wobbles
              memory.reserve(SHAPE_WALKS, SHAPE_BYTES * SHAPE_VOICES) if shapes
              memory.reserve(SWELLS, SWELL_BYTES * (noise_swells ? SWELL_VOICES.length : SQUARE_SWELLS.length)) if swells || noise_swells
              memory.reserve(SWELL_NOISE_TONE, 1) if noise_swells
              (effect_table ? EffectTable : Effects).reserve(memory, effects)
            end

            # A song's swelling note held under the music volume, in a game that moves the music volume
            # and has one, for each of the two square voices, and the noise voice in a game where a
            # drum hit swells (IR::Tunes::Swell says how it is counted):
            # 1 while the voice has one, the 64ths of a second each step lasts, how loud the voice has
            # it now, the 256ths of a 64th counted toward its next step (16 bits, low byte first), and
            # 1 while it is still swelling. Six bytes a voice, and what the noise voice's hit sounds like.
            SWELLS = "rt music swells"
            SWELL_BYTES = 6
            SQUARE_SWELLS = [1, 2].freeze
            SWELL_VOICES = [*SQUARE_SWELLS, 4].freeze # The two squares, and GBC::Music::NOISE_VOICE
            SWELL_NOISE_TONE = "rt music swell noise tone"
            SWELL_STEP = 1
            SWELL_VOLUME = 2
            SWELL_COUNTED = 3
            SWELL_SWELLING = 5

            def swells?(memory) = memory.reserved?(SWELLS)
            def noise_swells?(memory) = memory.reserved?(SWELL_NOISE_TONE)
            def swell_voices(memory) = noise_swells?(memory) ? SWELL_VOICES : SQUARE_SWELLS
            def swell_at(memory, voice) = memory[SWELLS] + (swell_voices(memory).index(voice) * SWELL_BYTES)

            # Voice +voice+ holds no swell for the music volume: it went quiet, or another sound took
            # it. Nothing in a game with none, nor on a voice that holds none.
            def emit_end_swell(asm, memory, voice)
              return unless swells?(memory) && swell_voices(memory).include?(voice)

              asm.xor_a(:a)
              asm.load([swell_at(memory, voice)], :a)
            end

            # A square note's shapes, in a game where a square note sets them, for each of the two
            # square voices (Audio::Duty says what they are, and Reference::Player#step_shapes how they
            # step): the shapes' bits, the frame of the note it is on, 1 while a note (not a rest)
            # holds there, and the shape it played last frame. Four bytes a voice.
            SHAPE_WALKS = "rt music shapes"
            SHAPE_BYTES = 4
            SHAPE_VOICES = 2
            SHAPE_FRAME = 1
            SHAPE_ON = 2
            SHAPE_LAST = 3

            def shapes?(memory) = memory.reserved?(SHAPE_WALKS)

            # A voice holding the held tune's note moves no further: on to +still+ while the tune is held,
            # unless a sound effect holds this voice, whose note keeps moving
            # (Reference::Player#held_still?). Spends A, DE and HL.
            def emit_skip_voice_held_still(asm, memory, voice, still)
              return unless holds?(memory)

              moves = "#{still}_moves"
              asm.load(:a, [memory[TUNE_HELD]])
              asm.and_a(:a)
              asm.jump_relative(:z, moves)
              if memory.reserved?(Effects::HOLDERS)
                asm.load(:a, [memory[Effects::HOLDERS] + voice - 1])
                asm.load(:e, :a)
                asm.load(:d, 0)
                asm.load(:hl, "music_rank_effects")
                asm.add_hl(:de)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump_relative(:nz, moves)
              end
              asm.jump(still)
              asm.label(moves)
            end

            # Whether anything moves a voice at the end of each of the player's frames (#emit_tick).
            def steps_each_frame?(memory) = wobbles?(memory) || shapes?(memory) || swells?(memory)

            # A note a voice wobbles, in a game where a note does, for each of the two square voices
            # and the wave voice (IR::Tunes::Wobble steps it): its depth and speed (Audio::Vibrato#bits'
            # low byte; no depth holds still), the frames still to wait, the frames the swing it is in
            # has left, 1 while that swing is the one above, the steps it moves the pitch by (below
            # nought for the swing below), and the note's own pitch, low byte first. Eight bytes a
            # voice, so a voice's are found by a shift.
            WOBBLES = "rt music wobbles"
            WOBBLE_BYTES = 8
            WOBBLE_VOICES = 3
            WOBBLE_WAIT = 1
            WOBBLE_LEFT = 2
            WOBBLE_RISING = 3
            WOBBLE_STEPS = 4
            WOBBLE_PITCH = 5

            def wobbles?(memory) = memory.reserved?(WOBBLES)

            def reserve_song_player(memory, banked)
              memory.reserve(NAMED, 1)
              memory.reserve(PLAYING, 1)
              memory.reserve(START, 1)
              memory.reserve(FRAME, 2)
              memory.reserve(AGAIN, 1)
              memory.reserve(SONG, 2)
              memory.reserve(NEXT, PARTS * 2)
              memory.reserve(PART, banked ? PART_BANK + 1 : PART_BANK)
              memory.reserve(HELD, HELD_VOICES)
              memory.reserve(TUNINGS, 4)
              memory.reserve(DUTIES, 2)
              memory.reserve(LEVEL_SET, 1)
              memory.reserve(NOTE_VOLUME, 1)
            end

            # +level+ is where the game keeps the music's level, or nil for a game that never sets it.
            # +songs+ is whether the game has any songs at all; +effects+ are its sound effects
            # (GBC::Music#effects), and +by_rank+ the same in the order a frame plays them. +fades+
            # is whether any note sets how it fades or swells (GBC::Music#fades?), +slides+ whether
            # any slides its pitch (GBC::Music#slides?), +rows_bent+ whether the game bends rows
            # (#line_interrupt_let_in?), and +pans+ whether any plays from one speaker
            # (GBC::Music#pans?). Whether any wobbles is whether its place was reserved (#wobbles?).
            def emit(asm, memory, level:, songs:, rows_bent: false, effects: [], by_rank: [], fades: false, slides: false, pans: false,
                     carries: false, clock_step: nil, tempo_step: nil, count_at_song_start: nil, on_tune_tempo: false,
                     timer: nil, blank: nil)
              sharing = !effects.empty?
              if timer || blank
                memory.in_game_view do
                  emit_timer_game_side(asm, memory, sharing, level, rows_bent: rows_bent && songs, blank: (timer || blank).blank,
                                                                    driver: !timer.nil?, sends_at_rows: timer ? timer.rows.any? : false)
                end
              else
                emit_game_side(asm, memory, sharing, rows_bent && songs)
              end
              return emit_no_songs(asm) unless songs

              bytes = GBC::Music.note_bytes(slides, pans, shapes?(memory), wobbles?(memory), carries, note_waves?(memory))
              tempo_step = :tune if tempo_step && on_tune_tempo
              emit_tick(asm, memory, level, sharing, clock_step, clock_step && tempo_step, (count_at_song_start if sharing && clock_step),
                        timer: !timer.nil?)
              if timer
                steps = frame_steps(memory)
                DriverTimer.emit(asm, memory, timer, level: level, effects: sharing, plays_once: tune_plays_once?(memory), steps: steps)
              elsif blank
                DriverTimer.emit(asm, memory, blank, level: level, effects: sharing, plays_once: tune_plays_once?(memory), steps: [])
              end
              emit_notes(asm, memory, level, sharing, fades, slides, pans, bytes)
              emit_wobbles(asm, memory, carries) if wobbles?(memory)
              emit_set_speakers(asm, memory) if pans
              emit_shapes(asm, memory) if shapes?(memory)
              emit_swells(asm, memory) if swells?(memory)
              player = EffectTable.in_use?(memory) ? EffectTable : Effects
              player.emit(asm, memory, effects, by_rank, slides: slides, pans: pans, fades: fades, bytes: bytes) if sharing
              EffectsAtOnce.emit(asm, memory, by_rank, timer.effects_at_once) if sharing && timer&.effects_at_once
            end

            # HL = HL × +bytes+, the bytes a note takes (GBC::Music.note_bytes), with DE its number too:
            # a doubling for each of the number's bits after its first and an adding of DE for each
            # that is set — five a note is twice, twice and add. Spends DE's number into HL.
            # A part's note played or passed: HL = the low byte of its next note's number, just
            # counted on (Z where it went round). The note after it brings the quiet ticks down.
            def emit_quiet_next_note(asm, memory, bytes)
              part = memory[PART]
              asm.jump_relative(:nz, "rt_music_part_peek")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.dec(:hl)
              asm.label("rt_music_part_peek")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:d, [:hl])
              asm.load(:a, [part + 2])
              asm.cp_a(:e)
              asm.jump_relative(:nz, "rt_music_part_peek_more")
              asm.load(:a, [part + 3])
              asm.cp_a(:d)
              asm.ret(:z) # no more notes this time round
              asm.label("rt_music_part_peek_more")
              asm.load(:h, :d)
              asm.load(:l, :e)
              emit_times_note_bytes(asm, bytes)
              asm.load(:a, [part + 4])
              asm.load(:e, :a)
              asm.load(:a, [part + 5])
              asm.load(:d, :a)
              asm.add_hl(:de)
              asm.jump("rt_music_quiet_note")
            end

            def counts_quiet_ticks?(memory) = memory.reserved?(QUIET_TICKS)

            # A tick with nothing due: one off the quiet ticks, and the song a tick on.
            def emit_quiet_tick(asm, memory)
              quiet = memory[QUIET_TICKS]
              asm.load(:hl, quiet)
              asm.load(:a, [:hli])
              asm.or_a([:hl])
              asm.jump_relative(:z, "rt_music_tick_walked")
              asm.load(:a, [quiet])
              asm.sub_a(1)
              asm.load([quiet], :a)
              asm.load(:a, [quiet + 1])
              asm.sbc_a(0)
              asm.load([quiet + 1], :a)
              asm.load(:hl, memory[FRAME])
              asm.inc([:hl])
              asm.ret(:nz)
              asm.inc(:hl)
              asm.inc([:hl])
              asm.ret
              asm.label("rt_music_tick_walked")
            end

            # rt_music_quiet_reset, before the parts are walked: the quiet ticks after this one run
            # to the song's last but one (the last takes the loop), and each part brings the number
            # down to its next note (rt_music_quiet_note).
            def emit_quiet_routines(asm, memory)
              quiet = memory[QUIET_TICKS]
              frame = memory[FRAME]
              asm.label("rt_music_quiet_reset")
              asm.call("rt_music_song") # its length first
              asm.load(:a, [:hli])
              asm.sub_a(2)
              asm.load(:e, :a)
              asm.load(:a, [:hl])
              asm.sbc_a(0)
              asm.load(:d, :a)
              asm.load(:hl, frame)
              asm.load(:a, :e)
              asm.sub_a([:hl])
              asm.load(:e, :a)
              asm.inc(:hl)
              asm.load(:a, :d)
              asm.sbc_a([:hl])
              asm.load(:d, :a)
              asm.jump_relative(:nc, "rt_music_quiet_store")
              asm.load(:de, 0)
              asm.label("rt_music_quiet_store")
              asm.load(:a, :e)
              asm.load([quiet], :a)
              asm.load(:a, :d)
              asm.load([quiet + 1], :a)
              asm.ret

              # HL = a part's next note, its frame first. A note ahead brings the quiet ticks down
              # to the ticks before it; one at or behind this tick never plays, and holds its part.
              asm.label("rt_music_quiet_note")
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.load(:e, [:hl])
              asm.load(:hl, frame)
              asm.load(:a, :d)
              asm.sub_a([:hl])
              asm.load(:d, :a)
              asm.inc(:hl)
              asm.load(:a, :e)
              asm.sbc_a([:hl])
              asm.load(:e, :d)
              asm.load(:d, :a)
              asm.ret(:c)
              asm.or_a(:e)
              asm.ret(:z)
              asm.dec(:de)
              asm.load(:hl, quiet)
              asm.load(:a, :e)
              asm.sub_a([:hl])
              asm.inc(:hl)
              asm.load(:a, :d)
              asm.sbc_a([:hl])
              asm.ret(:nc)
              asm.load(:a, :e)
              asm.load([quiet], :a)
              asm.load(:a, :d)
              asm.load([quiet + 1], :a)
              asm.ret
            end

            def emit_times_note_bytes(asm, bytes)
              bytes.to_s(2).chars.drop(1).each do |bit|
                asm.add_hl(:hl)
                asm.add_hl(:de) if bit == "1"
              end
            end

            # The slide of the note whose volume is at HL, kept for rt_voice_write: the byte after
            # the volume, in a game where a note slides. In one where a note plays from one speaker,
            # the voice's speakers set from the byte after that (rt_set_speakers): now for a note,
            # and for a rest kept in REST_SPEAKER for rt_voice_write to set once the voice is quiet.
            # Switched first, the note still sounding would be heard from the other speaker until
            # the rest's own write, a click. In one where a square note sets its shapes, the note's
            # first shape and its stepping from the byte after that (rt_shape_start). And in one
            # where a note wobbles, the voice set to wobble the note from the two after those
            # (rt_wobble_start). +from+ names the routine it is written in, for its labels. Keeps B
            # and DE.
            def emit_store_slide_speaker_vibrato(asm, memory, slides, pans, from:)
              if note_waves?(memory) # a wave note's own waveform comes first (GBC::Music.note_bytes)
                asm.inc(:hl)
                asm.load(:a, [:hl])
                asm.load([memory[NOTE_WAVE]], :a)
              end
              if slides
                asm.inc(:hl)
                asm.load(:a, [:hl])
                asm.load([memory[NOTE_SLIDE]], :a)
              end
              if pans
                asm.load(:a, :d)
                asm.and_a(:e)
                asm.inc(:a) # nought for a rest, whose tuning is every bit set
                asm.inc(:hl)
                asm.load(:a, [:hl])
                asm.jump_relative(:z, "#{from}_rest_speaker")
                asm.call("rt_set_speakers")
                asm.load(:a, NOT_A_REST)
                asm.label("#{from}_rest_speaker")
                asm.load([memory[REST_SPEAKER]], :a)
              end
              if shapes?(memory)
                asm.inc(:hl)
                asm.load(:a, [:hl])
                asm.call("rt_shape_start")
              end
              return unless wobbles?(memory)

              asm.inc(:hl)
              asm.call("rt_wobble_start")
            end

            # The wobble, in a game where a note does (Audio::Vibrato says what it is, IR::Tunes::Wobble
            # how it steps, and every backend steps it the same way).
            #
            # rt_wobble_start: the note just written to the part's voice ([PART]) is the one it
            # wobbles — HL at the note's vibrato, DE its tuning — or, saying none, it holds still. The
            # hiss has no pitch to wobble. Keeps BC and DE.
            #
            # rt_wobble_step: every wobbling voice moved on, the voices in order, at the end of the
            # interrupt's frame. Once its wait is over a voice's pitch is written every frame, its
            # note's own moved by its steps and never past the voice's ends, without starting the
            # note again — so a held note the music level started again this frame, at its own
            # pitch, is back where its wobble has it before the frame is heard. A run of the
            # cartridge reads each turn to the other side at rt_wobble_turned_N, where A holds the
            # steps it turns to (GBC::SoundLog).
            def emit_wobbles(asm, memory, carries)
              h = Console::GBCHardware
              asm.label("rt_wobble_start")
              asm.load(:a, [memory[PART]])
              asm.cp_a(WOBBLE_VOICES + 1)
              asm.ret(:nc)
              asm.push(:bc)
              asm.load(:c, [:hl]) # its depth and speed
              asm.inc(:hl)
              asm.load(:b, [:hl]) # its wait
              if carries # ...and whether it starts the swing over (GBC::Music#carries?)
                asm.inc(:hl)
                asm.push(:de)
                asm.load(:e, [:hl])
              end
              asm.dec(:a) # HL = this voice's wobble: WOBBLES + its place × WOBBLE_BYTES
              3.times { asm.add_a(:a) }
              asm.add_a(memory[WOBBLES] & 0xFF)
              asm.load(:l, :a)
              asm.load(:a, memory[WOBBLES] >> 8)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.load(:a, :b)
              asm.load([:hli], :a)
              if carries
                # A note whose vibrato carries, a rest and a note that holds still all leave the swing
                # where it was (Audio::Vibrato#carries); any other starts it over.
                asm.load(:a, :e)
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_wobble_swing_kept")
                asm.xor_a(:a)
                2.times { asm.load([:hli], :a) } # nothing left of a swing, none of them yet
                asm.jump_relative("rt_wobble_no_steps")
                asm.label("rt_wobble_swing_kept")
                2.times { asm.inc(:hl) }
                asm.label("rt_wobble_no_steps")
                asm.xor_a(:a)
                asm.load([:hli], :a)
                asm.pop(:de)
              else
                asm.xor_a(:a)
                3.times { asm.load([:hli], :a) } # nothing left of a swing, none of them yet, no steps
              end
              asm.load(:a, :e)
              asm.load([:hli], :a)
              asm.load(:a, :d)
              asm.and_a(7) # the pitch, without the fade above it
              asm.load([:hl], :a)
              asm.pop(:bc)
              asm.ret

              asm.label("rt_wobble_step")
              pitches = { 1 => [h::NR13, h::NR14], 2 => [h::NR23, h::NR24], 3 => [h::NR33, h::NR34] }
              (1..WOBBLE_VOICES).each do |voice|
                at = memory[WOBBLES] + ((voice - 1) * WOBBLE_BYTES)
                still = "rt_wobble_still_#{voice}"
                waited = "rt_wobble_waited_#{voice}"
                holding = "rt_wobble_holding_#{voice}"
                low, high = pitches.fetch(voice)
                emit_skip_voice_held_still(asm, memory, voice, still)
                asm.load(:a, [at])
                asm.load(:c, :a) # its depth and speed
                asm.and_a(0x0F)
                asm.jump_relative(:z, still)
                asm.load(:hl, at + WOBBLE_WAIT)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump_relative(:z, waited)
                asm.dec([:hl])
                asm.jump_relative(still)

                asm.label(waited)
                asm.inc(:hl) # its swing's frames left
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump_relative(:nz, holding)
                # The swing ran out: to the other side, above first, for the vibrato's speed in frames.
                asm.load(:a, :c)
                asm.swap(:a)
                asm.and_a(0x0F)
                asm.inc(:a) # the speed is kept less one
                asm.load([:hli], :a)
                asm.load(:a, [:hl])
                asm.xor_a(1)
                asm.load([:hli], :a)
                asm.load(:b, :a) # 1 for the swing above
                asm.load(:a, :c)
                asm.and_a(0x0F) # the depth
                asm.bit(0, :b)
                asm.jump_relative(:z, "rt_wobble_below_#{voice}")
                asm.inc(:a) # above: half the depth, rounded up
                asm.srl(:a)
                asm.jump_relative("rt_wobble_turned_#{voice}")
                asm.label("rt_wobble_below_#{voice}")
                asm.srl(:a) # below: the other half, under nought
                asm.cpl
                asm.inc(:a)
                asm.label("rt_wobble_turned_#{voice}")
                asm.load([:hld], :a)
                asm.dec(:hl) # back at its swing's frames left
                asm.label(holding)
                asm.dec([:hl])
                # Its pitch: the note's own plus its steps, never under nought or over the top.
                asm.inc(:hl)
                asm.inc(:hl)
                asm.load(:a, [:hli]) # the steps
                asm.load(:c, :a)
                asm.load(:b, 0)
                asm.bit(7, :a)
                asm.jump_relative(:z, "rt_wobble_up_#{voice}")
                asm.dec(:b)
                asm.label("rt_wobble_up_#{voice}")
                asm.load(:a, [:hli])
                asm.add_a(:c)
                asm.load(:e, :a)
                asm.load(:a, [:hl])
                asm.adc_a(:b)
                asm.load(:d, :a)
                asm.bit(7, :d)
                asm.jump_relative(:z, "rt_wobble_not_under_#{voice}")
                asm.load(:de, 0)
                asm.label("rt_wobble_not_under_#{voice}")
                asm.load(:a, :d)
                asm.cp_a(8)
                asm.jump_relative(:c, "rt_wobble_within_#{voice}")
                asm.load(:de, 0x07FF)
                asm.label("rt_wobble_within_#{voice}")
                asm.load(:a, :e)
                emit_sound_write(asm, memory, low)
                asm.load(:a, :d)
                emit_sound_write(asm, memory, high) # no start bit: the note carries on
                asm.label(still)
              end
              asm.ret
            end

            # Voice +voice+ steps no shapes: it went quiet, or the game's own sound took it. Nothing
            # in a game where no square note sets its shapes, nor on a voice that is not square.
            def emit_end_shapes(asm, memory, voice)
              return unless shapes?(memory) && voice <= SHAPE_VOICES

              asm.xor_a(:a)
              asm.load([memory[SHAPE_WALKS] + ((voice - 1) * SHAPE_BYTES) + SHAPE_ON], :a)
            end

            # A square note's shapes, in a game where a square note sets them.
            #
            # rt_shape_start: A = the note's shapes (Audio::Duty#bits), DE its tuning. On a square
            # voice ([PART]) the note is written in its first shape — the part's tone, which
            # rt_voice_write writes, is that for this note — and steps its shapes from here, unless it
            # is a rest. Keeps BC, DE and HL.
            #
            # rt_shape_step: every square voice holding a note given the shape of the frame it is on,
            # at the end of the interrupt's frame after the wobbles (Reference::Player#step_shapes). A
            # voice's tone is the top two bits of its NR11 or NR21, written alone, so the note is not
            # started again; written every frame, so a held note the music level started again this
            # frame, in its first shape, is back in its frame's before the frame is heard. A run of
            # the cartridge reads each change of shape at rt_shape_changed_N, where A holds the
            # shape's two bits (GBC::SoundLog).
            def emit_shapes(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_shape_start")
              asm.push(:hl)
              asm.push(:bc)
              asm.load(:c, :a) # the shapes
              asm.load(:a, [memory[PART]])
              asm.cp_a(SHAPE_VOICES + 1)
              asm.jump_relative(:nc, "rt_shape_start_done")
              asm.load(:b, :a)
              asm.load(:a, :c)
              asm.and_a(3)
              asm.rrca
              asm.rrca # the first shape, where the register keeps it
              asm.load([memory[PART] + 1], :a)
              asm.load(:a, :b) # HL = this voice's shapes: SHAPE_WALKS + its place × SHAPE_BYTES
              asm.dec(:a)
              asm.add_a(:a)
              asm.add_a(:a)
              asm.add_a(memory[SHAPE_WALKS] & 0xFF)
              asm.load(:l, :a)
              asm.load(:a, memory[SHAPE_WALKS] >> 8)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.load(:a, :c)
              asm.load([:hli], :a)
              asm.xor_a(:a)
              asm.load([:hli], :a) # its first frame
              asm.load(:a, :d) # a rest's tuning is every bit set
              asm.and_a(:e)
              asm.inc(:a)
              asm.jump_relative(:z, "rt_shape_start_rest")
              asm.load(:a, 1)
              asm.label("rt_shape_start_rest")
              asm.load([:hli], :a)
              asm.load(:a, :c)
              asm.and_a(3)
              asm.load([:hl], :a) # the shape it plays first
              asm.label("rt_shape_start_done")
              asm.pop(:bc)
              asm.pop(:hl)
              asm.ret

              asm.label("rt_shape_step")
              { 1 => h::NR11, 2 => h::NR21 }.each do |voice, register|
                at = memory[SHAPE_WALKS] + ((voice - 1) * SHAPE_BYTES)
                still = "rt_shape_still_#{voice}"
                emit_skip_voice_held_still(asm, memory, voice, still)
                asm.load(:a, [at + SHAPE_ON])
                asm.and_a(:a)
                asm.jump_relative(:z, still)
                asm.load(:a, [at + SHAPE_FRAME])
                asm.load(:c, :a)
                asm.inc(:a) # it wraps at 256, which four goes into
                asm.load([at + SHAPE_FRAME], :a)
                asm.load(:a, [at])
                asm.load(:b, :a)
                asm.load(:a, :c)
                asm.and_a(3) # the frame's place among the four
                asm.jump_relative(:z, "rt_shape_shifted_#{voice}")
                asm.label("rt_shape_shift_#{voice}")
                asm.srl(:b)
                asm.srl(:b)
                asm.dec(:a)
                asm.jump_relative(:nz, "rt_shape_shift_#{voice}")
                asm.label("rt_shape_shifted_#{voice}")
                asm.load(:a, :b)
                asm.and_a(3) # the frame's shape
                asm.load(:hl, at + SHAPE_LAST)
                asm.cp_a([:hl])
                asm.jump_relative(:z, "rt_shape_same_#{voice}")
                asm.label("rt_shape_changed_#{voice}") # reached only when the shape changes
                asm.load([:hl], :a)
                asm.label("rt_shape_same_#{voice}")
                asm.rrca
                asm.rrca
                emit_sound_write(asm, memory, register)
                asm.label(still)
              end
              asm.ret
            end

            # Which speakers a voice plays from is a pair of switches for each voice in NR51: the four
            # voices' right switches in bits 0 to 3 and their left ones in bits 4 to 7, all on since
            # power-on (Runtime::Boot).
            #
            # rt_set_speakers: A = a note's speaker (Audio::Pan.bits_of), the part's voice ([PART])
            # set to it — the left alone, the right alone, or both — and the other voices' switches
            # left as they are. Keeps BC, DE and HL.
            def emit_set_speakers(asm, memory)
              pan = VBlank::Audio::Pan
              asm.label("rt_set_speakers")
              asm.push(:bc)
              asm.load(:c, :a) # the speaker
              asm.load(:a, [memory[PART]])
              asm.load(:b, :a)
              if Clips.any?(memory) # the wave voice's speakers are a playing recording's (Runtime::Clips)
                asm.cp_a(GBC::Music::WAVE_VOICE)
                asm.jump_relative(:nz, "rt_set_speakers_free")
                Clips.emit_skip_while_recording_plays(asm, memory, "rt_set_speakers_kept")
                asm.label("rt_set_speakers_free")
              end
              asm.load(:a, 0x11) # the first voice's two switches, moved up to this voice's
              asm.label("rt_set_speakers_shift")
              asm.dec(:b)
              asm.jump_relative(:z, "rt_set_speakers_found")
              asm.add_a(:a)
              asm.jump_relative("rt_set_speakers_shift")
              asm.label("rt_set_speakers_found")
              asm.load(:b, :a) # this voice's two switches
              asm.load(:a, :c)
              asm.cp_a(pan::LEFT_BITS)
              asm.load(:a, :b)
              asm.jump_relative(:nz, "rt_set_speakers_not_left")
              asm.and_a(0xF0)
              asm.jump_relative("rt_set_speakers_chosen")
              asm.label("rt_set_speakers_not_left")
              asm.load(:a, :c)
              asm.cp_a(pan::RIGHT_BITS)
              asm.load(:a, :b)
              asm.jump_relative(:nz, "rt_set_speakers_chosen")
              asm.and_a(0x0F)
              asm.label("rt_set_speakers_chosen")
              asm.load(:c, :a) # the switches it is on
              asm.load_high(:a, Console::GBCHardware::NR51)
              asm.or_a(:b)
              asm.xor_a(:b) # this voice's switches off
              asm.or_a(:c)
              emit_sound_write(asm, memory, Console::GBCHardware::NR51)
              asm.label("rt_set_speakers_kept") if Clips.any?(memory)
              asm.pop(:bc)
              asm.ret
            end

            # Voice +voice+ quiet: its volume nothing, and a square or noise voice started again so
            # that it takes it — and, in a game where a note wobbles, wobbling nothing.
            def emit_silence(asm, memory, voice)
              if wobbles?(memory) && voice <= WOBBLE_VOICES
                asm.xor_a(:a)
                asm.load([memory[WOBBLES] + ((voice - 1) * WOBBLE_BYTES)], :a)
              end
              emit_end_shapes(asm, memory, voice)
              emit_end_swell(asm, memory, voice)
              h = Console::GBCHardware
              volume, start = { 1 => [h::NR12, h::NR14], 2 => [h::NR22, h::NR24], 3 => [h::NR30, nil],
                                4 => [h::NR42, h::NR44] }.fetch(voice)
              return emit_wave_quiet(asm, memory) if voice == GBC::Music::WAVE_VOICE

              asm.xor_a(:a)
              emit_sound_write(asm, memory, volume)
              return unless start

              asm.load(:a, 0x80)
              emit_sound_write(asm, memory, start)
            end

            # The wave voice off — but not while a recording plays on it (Runtime::Clips), which is
            # the recording's to end. Keeps every register but A and the flags.
            def emit_wave_quiet(asm, memory)
              past = "rt_wave_quiet_past_#{asm.here}" # emitted in several places, each its own
              Clips.emit_skip_while_recording_plays(asm, memory, past) if Clips.any?(memory)
              asm.xor_a(:a)
              emit_sound_write(asm, memory, Console::GBCHardware::NR30)
              asm.label(past)
            end

            # What a wake does to the voices once its notes are written, in order.
            def frame_steps(memory)
              [("rt_swell_step" if swells?(memory)), ("rt_wobble_step" if wobbles?(memory)),
               ("rt_shape_step" if shapes?(memory))].compact
            end

            # On a driver's timer, a tune just taken up: the wake's counts know it started, and no
            # tick of it has been walked.
            def emit_timer_song_taken_up(asm, memory)
              asm.load(:a, 1)
              asm.load([memory[DriverTimer::STARTED]], :a)
              asm.xor_a(:a)
              asm.load([memory[DriverTimer::WALKED]], :a)
              asm.load([memory[DriverTimer::WALKED] + 1], :a)
            end

            # The game's side on a driver's timer: what it names goes on the program's list
            # (Runtime::DriverTimer), and the apply routines are what a wake does with it, with the
            # number named in E. A tune named `now: true` has the whole list acted on first
            # and takes its first tick here (Reference::SoundProgram#play_here).
            def emit_timer_game_side(asm, memory, sharing, level, rows_bent: false, blank: false, driver: false, sends_at_rows: false)
              timer = DriverTimer
              sent = memory[timer::NAMED_SENT]
              %w[rt_music_play rt_music_play_now].each do |name|
                asm.label(name)
                asm.load_hl_sp(2)
                asm.load(:a, [:hl])
                asm.inc(:a)
                if name == "rt_music_play"
                  # A song already sent is not sent again, save at a row: a call made after it
                  # can change the song before the row comes, which the row then changes back.
                  if sends_at_rows
                    asm.load(:b, :a)
                    asm.load(:a, [memory[timer::ROW]])
                    asm.and_a(:a)
                    asm.load(:a, :b)
                    asm.jump_relative(:nz, "rt_music_play_unsent")
                  end
                  asm.load(:hl, sent)
                  asm.cp_a([:hl])
                  asm.ret(:z)
                  asm.label("rt_music_play_unsent") if sends_at_rows
                end
                asm.load(:c, :a)
                if name == "rt_music_play_now" && DriverTimer.stamps_calls?(memory)
                  emit_timer_song_call(asm, memory, sent)
                  next
                end
                if blank && name == "rt_music_play_now"
                  # The whole of it runs with only the display's interrupt let in, as the first
                  # frame does: the list is not touched by the blank's interrupt, and a bent row is
                  # not held up by the list's work, which is why this is not a di around the send
                  # alone.
                  asm.di
                  Clips.emit_timer_let_in_around(asm, memory) do
                    emit_line_interrupt_let_in(asm, memory, rows_bent) do
                      asm.push(:bc)
                      asm.call("rt_timer_drain_all") # which makes room for it
                      asm.pop(:bc)
                      asm.load(:b, timer::SONG)
                      # Listed as it is: rt_timer_send would return with interrupts off where rows
                      # are bent, for all that follows.
                      asm.call("rt_timer_send_listed")
                      asm.jump_relative(:nz, "rt_music_play_now_full")
                      asm.load(:a, :c)
                      asm.load([sent], :a)
                      asm.label("rt_music_play_now_full")
                      asm.call("rt_timer_drain_all")
                      asm.load(:a, [memory[START]])
                      asm.and_a(:a)
                      asm.jump_relative(:z, tune_plays_once?(memory) ? "rt_music_play_now_named" : "rt_music_play_now_done")
                      emit_first_frame_here(asm, memory, sharing, driver)
                      if tune_plays_once?(memory)
                        asm.jump_relative("rt_music_play_now_done")
                        # Naming the tune that ended quiets it here, where the interpreter's player
                        # looks at an ended tune as the call runs it
                        # (Reference::Player#switch_to_wanted_song), not at the next wake.
                        asm.label("rt_music_play_now_named")
                        asm.load(:a, [memory[ENDED]])
                        asm.load(:hl, memory[NAMED])
                        asm.cp_a([:hl])
                        asm.jump_relative(:nz, "rt_music_play_now_done")
                        asm.call("rt_music_end")
                      end
                      asm.label("rt_music_play_now_done")
                    end
                  end
                  asm.reti
                  next
                end
                asm.di
                unless name == "rt_music_play" # which makes room for it
                  asm.push(:bc)
                  asm.call("rt_timer_drain_all")
                  asm.pop(:bc)
                end
                asm.load(:b, timer::SONG)
                asm.call("rt_timer_send")
                asm.jump_relative(:nz, "#{name}_full")
                asm.load(:a, :c)
                asm.load([sent], :a)
                asm.label("#{name}_full")
                if name == "rt_music_play"
                  asm.reti
                else
                  asm.call("rt_timer_drain_all")
                  asm.load(:a, [memory[START]])
                  asm.and_a(:a)
                  asm.jump_relative(:z, "rt_music_play_now_done")
                  asm.call("rt_music_switch")
                  asm.call("rt_music_end") if tune_plays_once?(memory)
                  asm.call("rt_music_tune_rank") if sharing
                  asm.call("rt_timer_note_walked")
                  asm.call("rt_music_song_frame")
                  asm.label("rt_music_play_now_done")
                  asm.reti
                end
              end

              memory.in_sound_view do # a wake's
                asm.label("rt_music_play_apply")
                asm.load(:hl, memory[NAMED])
                asm.load(:a, :e)
                asm.cp_a([:hl])
                asm.ret(:z)
                asm.load([:hl], :a)
                asm.load(:a, 1)
                asm.load([memory[START]], :a)
                asm.ret
              end

              asm.label("rt_music_stop")
              asm.load(:c, 0)
              asm.load(:b, timer::STOP)
              asm.di
              asm.call("rt_timer_send")
              asm.jump_relative(:nz, "rt_music_stop_full")
              asm.xor_a(:a)
              asm.load([sent], :a)
              asm.label("rt_music_stop_full")
              asm.reti
              memory.in_sound_view do # a wake's
                asm.label("rt_music_stop_apply")
                asm.xor_a(:a)
                asm.load([memory[NAMED]], :a)
                asm.load([memory[START]], :a)
                asm.call("rt_music_quiet")
                asm.xor_a(:a)
                asm.load([memory[PLAYING]], :a)
                asm.load([memory[ENDED]], :a) if tune_plays_once?(memory) # quiet already
                asm.ret

                asm.label("rt_music_hold_apply")
                asm.load(:a, :e)
                asm.load([memory[TUNE_HELD]], :a) if holds?(memory)
                asm.ret
              end
              if holds?(memory)
                { "rt_music_hold_tune" => 1, "rt_music_release_tune" => 0 }.each do |name, held|
                  asm.label(name)
                  asm.load(:c, held)
                  asm.load(:b, timer::HOLD)
                  asm.di
                  asm.call("rt_timer_send")
                  asm.reti
                end
              end
              # Effects, with routines of their own or played from their rows, define it.
              return if sharing

              asm.label("rt_sfx_ask_apply")
              asm.ret
            end

            # The rest of rt_music_play_now where calls are stamped (DriverTimer#emit_call_made), C
            # the tune and one: it goes on the list, with the volume before it, and is heard from
            # the moment of the call. A wake starts it, as it does a tune named plainly.
            def emit_timer_song_call(asm, memory, sent)
              DriverTimer.emit_call(asm, memory) do
                asm.call("rt_timer_call_level")
                asm.load(:b, DriverTimer::SONG)
                asm.call(DriverTimer.call_send_of(memory))
                asm.jump_relative(:nz, "rt_music_play_now_full")
                # The call is heard among the rows by its moment (DriverTimer#emit_call_publish),
                # so no song is taken as the last heard: the next one named is sent, whichever it
                # is.
                asm.xor_a(:a)
                asm.load([sent], :a)
                asm.call("rt_timer_call_made")
                asm.label("rt_music_play_now_full")
              end
            end

            # rt_music_play(song): start it at the next frame, unless it is the one named
            # already, which carries on. rt_music_stop(): no tune, and the voices quiet.
            def emit_game_side(asm, memory, sharing, rows_bent)
              asm.label("rt_music_play")
              asm.load_hl_sp(2)
              asm.load(:a, [:hl])
              asm.inc(:a)
              asm.load(:hl, memory[NAMED])
              asm.cp_a([:hl])
              asm.ret(:z)
              asm.di # the player must not read the two halves of this
              asm.load([:hl], :a)
              asm.load(:a, 1)
              asm.load([memory[START]], :a)
              asm.reti

              # rt_music_play_now(song): the same, and a tune that is starting takes its first frame
              # here, where the game names it (`now: true`,
              # Reference::Player#start_song_here): the player is run once now, with the frame's
              # interrupt held off, as it would run at the frame. The sound effects are not moved
              # on: they had this frame already.
              asm.label("rt_music_play_now")
              asm.load_hl_sp(2)
              asm.load(:e, [:hl])
              asm.push(:de)
              asm.call("rt_music_play")
              asm.pop(:de)
              asm.load(:a, [memory[START]])
              asm.and_a(:a)
              asm.ret(:z)
              asm.di
              Clips.emit_timer_let_in_around(asm, memory) do
                emit_line_interrupt_let_in(asm, memory, rows_bent) { emit_first_frame_here(asm, memory, sharing, false) }
              end
              asm.ei
              asm.ret

              emit_stop_and_hold(asm, memory)
            end

            # A tune's first frame, played by rt_music_play_now.
            def emit_first_frame_here(asm, memory, sharing, driver)
              if sharing || driver # a driver's rt_music_tick plays nothing: its wake does
                asm.call("rt_music_switch")
                asm.call("rt_music_end") if tune_plays_once?(memory)
                asm.call("rt_music_tune_rank") if sharing
                asm.call("rt_music_song_frame")
              else
                asm.call(steps_each_frame?(memory) ? "rt_music_tick_body" : "rt_music_tick") # no wobble or shape moves here
              end
            end

            def emit_stop_and_hold(asm, memory)
              asm.label("rt_music_stop")
              asm.di
              asm.xor_a(:a)
              asm.load([memory[NAMED]], :a)
              asm.load([memory[START]], :a)
              Clips.emit_timer_let_in_around(asm, memory) { asm.call("rt_music_quiet") }
              asm.xor_a(:a)
              asm.load([memory[PLAYING]], :a)
              asm.load([memory[ENDED]], :a) if tune_plays_once?(memory) # quiet already
              asm.reti
              return unless holds?(memory)

              # rt_music_hold_tune, rt_music_release_tune: it stays where it is, or carries on.
              asm.label("rt_music_hold_tune")
              asm.load(:a, 1)
              asm.load([memory[TUNE_HELD]], :a)
              asm.ret
              asm.label("rt_music_release_tune")
              asm.xor_a(:a)
              asm.load([memory[TUNE_HELD]], :a)
              asm.ret
            end

            # rt_music_end: a tune that ended on the frame before (ENDED, and still PLAYING) goes quiet,
            # and nothing is playing; ENDED stays, so the game naming it again changes nothing. Run once
            # the player has caught up with what the game named, as
            # Reference::Player#switch_to_wanted_song looks at an ended tune: another tune taken up, or
            # a stop, has cleared ENDED already.
            # Must keep every register but A, HL and the flags, and those rt_music_quiet spends: the
            # tick reads what it needs again after the call.
            def emit_end(asm, memory)
              asm.label("rt_music_end")
              asm.load(:a, [memory[ENDED]])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:hl, memory[PLAYING])
              asm.cp_a([:hl])
              asm.ret(:nz) # quieted already
              asm.xor_a(:a)
              asm.load([:hl], :a)
              asm.jump("rt_music_quiet")
            end

            # The sound effects' timer moved on a frame: +step+'s low 16 bits added to its count
            # (EFFECT_CLOCK), and EFFECT_TICKED the ticks, the step's whole counts and the carry; A
            # holds them too, and the zero flag is set for a frame with no tick.
            def emit_step_effect_clock(asm, memory, step)
              asm.load(:a, [memory[EFFECT_CLOCK]])
              asm.load(:l, :a)
              asm.load(:a, [memory[EFFECT_CLOCK] + 1])
              asm.load(:h, :a)
              asm.load(:de, step & 0xFFFF)
              asm.add_hl(:de)
              asm.load(:a, :l)
              asm.load([memory[EFFECT_CLOCK]], :a)
              asm.load(:a, :h)
              asm.load([memory[EFFECT_CLOCK] + 1], :a)
              asm.load(:a, step >> 16)
              asm.adc_a(0)
              asm.load([memory[EFFECT_TICKED]], :a)
              asm.and_a(:a)
            end

            # One side of the tune's effects played to start what was asked for, at once, as a sound
            # driver strikes an effect's first note the moment it is told (EFFECTS_STARTING,
            # Effects#emit_frame).
            def emit_starting_side(asm, memory, side)
              asm.load(:a, 1)
              asm.load([memory[EFFECTS_STARTING]], :a)
              asm.call("rt_sfx_#{side}")
              asm.xor_a(:a)
              asm.load([memory[EFFECTS_STARTING]], :a)
            end

            # Each later tick of a frame the effects' timer ticks more than once on, after the first's
            # rt_sfx_below: both passes again (IR::Tunes, "Several ticks in one frame").
            def emit_later_ticks(asm, memory)
              asm.label("rt_sfx_later_tick")
              asm.load(:hl, memory[EFFECT_TICKED])
              asm.dec([:hl])
              asm.ret(:z)
              asm.call("rt_sfx_above")
              asm.call("rt_sfx_below")
              asm.jump("rt_sfx_later_tick")
            end

            # With the tempo counted on a driver's own interrupt (IR::Tunes.effect_tempo_step),
            # after the clock has moved on: each of the frame's interrupts (EFFECT_TICKED) in turn
            # adds the tempo's step to its count until one comes round, the frame's first tick.
            # EFFECT_TICKED is left the interrupts from that one on, nought for a frame with no
            # tick. An effect started this frame moves on with that tick unless it is on the first
            # interrupt, the one it started on (STARTED_MOVE_ON).
            def emit_find_first_tick(asm, memory, tempo_step)
              asm.xor_a(:a)
              asm.load([memory[STARTED_MOVE_ON]], :a)
              asm.label("rt_sfx_interrupt")
              asm.load(:a, [memory[EFFECT_TICKED]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_sfx_interrupts_found")
              emit_step_effect_tempo(asm, memory, tempo_step)
              asm.jump_relative(:c, "rt_sfx_interrupts_found")
              asm.load(:hl, memory[EFFECT_TICKED])
              asm.dec([:hl])
              asm.load(:a, 1)
              asm.load([memory[STARTED_MOVE_ON]], :a)
              asm.jump_relative("rt_sfx_interrupt")
              asm.label("rt_sfx_interrupts_found")
            end

            # The tempo's count moved on an interrupt (EFFECT_TEMPO), the carry set where it comes round: a
            # tick. Uses A, DE and HL. Where it adds something of its own until it next comes round
            # (TEMPO_NOW), a call to the routine that does (#emit_tempo_step_routine).
            def emit_step_effect_tempo(asm, memory, step)
              return asm.call("rt_sfx_tempo_step") if memory.reserved?(TEMPO_NOW)

              emit_add_effect_tempo(asm, memory, step)
            end

            # ...that routine: it adds TEMPO_NOW until the count comes round, then puts it back to nought;
            # otherwise the effects' own step, or on the tune's tempo (+step+ :tune) the playing song's
            # (music_tune_tempo_steps, nought for none). The carry is set where it came round.
            def emit_tempo_step_routine(asm, memory, step)
              asm.label("rt_sfx_tempo_step")
              asm.load(:a, [memory[TEMPO_NOW]])
              asm.load(:e, :a)
              asm.load(:a, [memory[TEMPO_NOW] + 1])
              asm.load(:d, :a)
              asm.or_a(:e)
              asm.jump_relative(:nz, "rt_sfx_tempo_now")
              if step == :tune
                asm.load(:a, [memory[PLAYING]])
                asm.add_a(:a)
                asm.load(:l, :a)
                asm.load(:h, 0)
                asm.load(:de, "music_tune_tempo_steps")
                asm.add_hl(:de)
                asm.load(:a, [:hli])
                asm.load(:e, :a)
                asm.load(:d, [:hl])
              elsif step >= IR::Tunes::CLOCK_MODULUS
                # A tick on every interrupt: the count comes back to where it was, with the carry set.
                asm.scf
                asm.ret
              else
                asm.load(:de, step)
              end
              asm.label("rt_sfx_tempo_now")
              emit_add_effect_tempo(asm, memory, nil)
              asm.ret(:nc)
              asm.xor_a(:a)
              asm.load([memory[TEMPO_NOW]], :a)
              asm.load([memory[TEMPO_NOW] + 1], :a)
              asm.scf
              asm.ret
            end

            # ...the add itself: +step+ into the count, or DE where +step+ is nil. A step of a whole count (the
            # effects tick as often as the interrupt comes) leaves the count as it is, and sets the carry.
            def emit_add_effect_tempo(asm, memory, step)
              return asm.scf if step && step >= IR::Tunes::CLOCK_MODULUS # a whole count: a tick on every interrupt

              asm.load(:a, [memory[EFFECT_TEMPO]])
              asm.load(:l, :a)
              asm.load(:a, [memory[EFFECT_TEMPO] + 1])
              asm.load(:h, :a)
              asm.load(:de, step) if step
              asm.add_hl(:de)
              asm.load(:a, :l)
              asm.load([memory[EFFECT_TEMPO]], :a)
              asm.load(:a, :h)
              asm.load([memory[EFFECT_TEMPO] + 1], :a)
            end

            # ...and each interrupt after the first tick's, after its rt_sfx_below: the tempo moved on, and
            # where it comes round, both passes again with an effect started this frame moving on too.
            def emit_later_interrupts(asm, memory, tempo_step)
              asm.load(:a, 1)
              asm.load([memory[STARTED_MOVE_ON]], :a)
              asm.label("rt_sfx_later_interrupt")
              asm.load(:hl, memory[EFFECT_TICKED])
              asm.dec([:hl])
              asm.ret(:z)
              emit_step_effect_tempo(asm, memory, tempo_step)
              asm.jump_relative(:nc, "rt_sfx_later_interrupt")
              asm.call("rt_sfx_above")
              asm.call("rt_sfx_below")
              asm.jump("rt_sfx_later_interrupt")
            end

            # A tune starting sets the effects' tick count where a driver's song start does
            # (IR::Tunes.effect_count_at_song_start): the tempo's count on a driver's interrupt, the timer's own
            # otherwise. A is the tune's number again after.
            def emit_tick_count_at_song_start(asm, memory, count)
              [EFFECT_TEMPO, TEMPO_NOW].each do |name| # ...and counted at it until it comes round
                asm.load(:a, count & 0xFF)
                asm.load([memory[name]], :a)
                asm.load(:a, count >> 8)
                asm.load([memory[name] + 1], :a)
              end
              asm.load(:a, [memory[NAMED]])
            end

            def emit_no_songs(asm)
              asm.label("rt_music_tick")
              asm.label("rt_music_quiet")
              asm.ret
            end

            # A game with sound effects plays a frame as the interpreter does (Reference::Player#advance):
            # the tune caught up with, the effects that outrank it, its parts, and the other effects.
            def emit_tick(asm, memory, level, sharing, clock_step = nil, tempo_step = nil, count_at_song_start = nil, timer: false)
              h = Console::GBCHardware
              asm.label("rt_music_tick")
              asm.ret if timer # the player runs from the driver's timer (Runtime::DriverTimer)
              # Once the frame's notes are all written: where a swelling note is held under the music
              # volume, every square voice holding one (rt_swell_step); then, in a game where a note
              # wobbles, every wobbling voice moves on (rt_wobble_step), and then, where a note steps
              # its shapes, every square voice that does (rt_shape_step) — those two putting a note
              # struck again back at its frame's pitch and shape. The steps below end in many places
              # to reach them.
              steps = frame_steps(memory)
              unless steps.empty? || timer
                asm.call("rt_music_tick_body")
                steps[0...-1].each { |step| asm.call(step) }
                asm.jump(steps.last)
                asm.label("rt_music_tick_body")
              end
              if timer
                asm.label("rt_music_switch")
              elsif sharing
                asm.call("rt_music_switch")
                asm.call("rt_music_end") if tune_plays_once?(memory)
                asm.call("rt_music_tune_rank")
                if clock_step
                  emit_step_effect_clock(asm, memory, clock_step)
                  emit_find_first_tick(asm, memory, tempo_step) if tempo_step
                  emit_starting_side(asm, memory, "above")
                  asm.load(:a, [memory[EFFECT_TICKED]])
                  asm.and_a(:a)
                  asm.call(:nz, "rt_sfx_above")
                  asm.call("rt_music_song_frame")
                  emit_starting_side(asm, memory, "below")
                  asm.load(:a, [memory[EFFECT_TICKED]])
                  asm.and_a(:a)
                  asm.ret(:z)
                else
                  asm.call("rt_sfx_above")
                  asm.call("rt_music_song_frame")
                end
                if clock_step && IR::Tunes.most_ticks_a_frame(clock_step) > 1
                  asm.call("rt_sfx_below")
                  tempo_step ? emit_later_interrupts(asm, memory, tempo_step) : emit_later_ticks(asm, memory)
                else
                  asm.jump("rt_sfx_below")
                end
                emit_tempo_step_routine(asm, memory, tempo_step) if tempo_step && memory.reserved?(TEMPO_NOW)
                asm.label("rt_music_switch")
              end
              asm.load(:a, [memory[START]])
              asm.and_a(:a)
              if sharing || timer
                asm.ret(:z)
              else
                asm.jump_relative(:z, "rt_music_tick_playing")
              end
              asm.xor_a(:a)
              asm.load([memory[START]], :a)
              # The tune named last is the one playing — another named and then this one again in a
              # pass — so it carries on, as Reference::Player#switch_to_wanted_song has it. A stop
              # leaves nothing playing, so a tune named after one starts over. A tune that has ended
              # (ENDED) and is named last stays ended, quiet.
              asm.load(:a, [memory[NAMED]])
              if tune_plays_once?(memory)
                asm.load(:hl, memory[ENDED])
                asm.cp_a([:hl])
                if sharing || timer
                  asm.ret(:z)
                else
                  asm.jump_relative(:z, "rt_music_tick_playing")
                end
              end
              asm.load(:hl, memory[PLAYING])
              asm.cp_a([:hl])
              if sharing || timer
                asm.ret(:z)
              else
                asm.jump_relative(:z, "rt_music_tick_playing")
              end
              if holds?(memory) # another tune lets a held one go
                asm.xor_a(:a)
                asm.load([memory[TUNE_HELD]], :a)
              end
              asm.call("rt_music_quiet")
              asm.load(:a, [memory[NAMED]])
              asm.load([memory[PLAYING]], :a)
              asm.and_a(:a)
              asm.ret(:z)
              emit_tick_count_at_song_start(asm, memory, count_at_song_start) if count_at_song_start
              asm.dec(:a) # where the tune is: music_songs + 2 × its number
              asm.add_a(:a)
              asm.load(:l, :a)
              asm.load(:h, 0)
              asm.load(:de, "music_songs")
              asm.add_hl(:de)
              if entries_in_banks?(memory)
                emit_entry_copy(asm, memory)
              else
                asm.load(:a, [:hli])
                asm.load([memory[SONG]], :a)
                asm.load(:a, [:hl])
                asm.load([memory[SONG] + 1], :a)
              end
              asm.load(:hl, memory[FRAME])
              asm.xor_a(:a)
              asm.load([:hli], :a)
              asm.load([:hl], :a)
              asm.call("rt_music_from_the_top")
              emit_timer_song_taken_up(asm, memory) if timer
              asm.load(:a, 0)
              emit_sound_write(asm, memory, h::NR10) # no sweep on the first square voice
              # With sound effects or recordings, each wave note puts its own waveform in
              # (rt_music_note_wave_on), since writing one now would quiet what is sounding there.
              if sharing
                asm.ret
              elsif !reloads_wave?(memory)
                asm.call("rt_music_waveform")
              end
              asm.ret if timer && !sharing
              asm.label("rt_music_tick_playing")
              asm.call("rt_music_end") if tune_plays_once?(memory) && !sharing # with effects, called before the rank is read
              asm.label("rt_music_song_frame")
              asm.load(:a, [memory[PLAYING]])
              asm.and_a(:a)
              asm.ret(:z)
              # A new level reaches the notes already sounding before any new note is played, which
              # is the order the interpreter does it in (Reference::Player#play_song_frame).
              asm.call("rt_music_relevel") if level
              # ...and a wave note a recording had the voice from, before any new note takes it.
              asm.call("rt_music_wave_back") if wave_back?(memory)
              # A tune held stays on this frame, and no note of it starts.
              if holds?(memory)
                asm.load(:a, [memory[TUNE_HELD]])
                asm.and_a(:a)
                asm.ret(:nz)
              end
              if counts_quiet_ticks?(memory)
                emit_quiet_tick(asm, memory)
                asm.call("rt_music_quiet_reset")
              end
              # Every part: each note whose frame this is.
              asm.call("rt_music_song")
              asm.inc(:hl)
              asm.inc(:hl)
              asm.inc(:hl)
              asm.inc(:hl)
              asm.inc(:hl)
              asm.load(:b, [:hl]) # how many parts
              asm.inc(:hl)
              asm.load(:c, 0)
              asm.label("rt_music_tick_part")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_music_tick_parts_done")
              asm.push(:bc)
              asm.push(:hl)
              emit_part_bank_in_view(asm, memory) if banked?(memory)
              asm.call("rt_music_part")
              if banked?(memory) # the game's bank back in view
                asm.load(:a, [memory[BANK_NOTED]])
                asm.select_rom_bank_unnoted
              end
              asm.pop(:hl)
              asm.load(:de, GBC::Music.part_entry_bytes(banked?(memory)))
              asm.add_hl(:de)
              asm.pop(:bc)
              asm.inc(:c)
              asm.dec(:b)
              asm.jump_relative("rt_music_tick_part")
              asm.label("rt_music_tick_parts_done")
              # The next frame; at the end, round to the loop point, or for a tune that ends, quiet on
              # the frame after (ENDED).
              asm.load(:hl, memory[FRAME])
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_music_tick_counted")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.label("rt_music_tick_counted")
              asm.call("rt_music_song")
              asm.load(:a, [memory[FRAME]])
              asm.cp_a([:hl])
              asm.ret(:nz)
              asm.inc(:hl)
              asm.load(:a, [memory[FRAME] + 1])
              asm.cp_a([:hl])
              asm.ret(:nz)
              asm.inc(:hl)
              asm.load(:e, [:hl])
              asm.inc(:hl)
              asm.load(:d, [:hl])
              asm.inc(:hl)
              asm.load(:a, [:hl])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_music_tick_round")
              if tune_plays_once?(memory) # a tune that plays once: over, and quiet on the next frame (ENDED)
                asm.load(:a, [memory[PLAYING]])
                asm.load([memory[ENDED]], :a)
              else
                # No tune here plays once (GBC::Music#tune_plays_once?), so this is never reached. It stays so a
                # game without one builds the bytes it always did.
                asm.call("rt_music_quiet")
                asm.xor_a(:a)
                asm.load([memory[PLAYING]], :a)
              end
              asm.ret
              asm.label("rt_music_tick_round")
              asm.load(:a, :e)
              asm.load([memory[FRAME]], :a)
              asm.load(:a, :d)
              asm.load([memory[FRAME] + 1], :a)
              asm.load(:a, 1)
              asm.load([memory[AGAIN]], :a)
              asm.jump("rt_music_next_cleared")

              emit_end(asm, memory) if tune_plays_once?(memory)

              # HL = the playing tune's place in the music table.
              asm.label("rt_music_song")
              asm.load(:a, [memory[SONG]])
              asm.load(:l, :a)
              asm.load(:a, [memory[SONG] + 1])
              asm.load(:h, :a)
              asm.ret

              asm.label("rt_music_from_the_top")
              asm.xor_a(:a)
              asm.load([memory[AGAIN]], :a)
              asm.load([memory[ENDED]], :a) if tune_plays_once?(memory)
              asm.label("rt_music_next_cleared")
              asm.xor_a(:a)
              asm.load(:hl, memory[NEXT])
              (PARTS * 2).times { asm.load([:hli], :a) }
              if counts_quiet_ticks?(memory) # the walk that looped counted for the old place
                asm.load([memory[QUIET_TICKS]], :a)
                asm.load([memory[QUIET_TICKS] + 1], :a)
              end
              asm.ret

              emit_quiet_routines(asm, memory) if counts_quiet_ticks?(memory)

              # The wave part's waveform into the wave voice, with the voice off while it is written.
              asm.label("rt_music_waveform")
              asm.call("rt_music_song")
              5.times { asm.inc(:hl) }
              asm.load(:b, [:hl])
              asm.inc(:hl)
              asm.label("rt_music_waveform_part")
              asm.load(:a, :b)
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:a, [:hli])
              asm.cp_a(GBC::Music::WAVE_VOICE)
              asm.jump_relative(:z, "rt_music_waveform_found")
              asm.load(:de, GBC::Music.part_entry_bytes(banked?(memory)) - 1)
              asm.add_hl(:de)
              asm.dec(:b)
              asm.jump_relative("rt_music_waveform_part")
              asm.label("rt_music_waveform_found")
              asm.load(:a, [:hl]) # its waveform: music_waves + 16 × its number
              asm.swap(:a)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "music_waves")
              asm.add_hl(:de)
              asm.xor_a(:a)
              emit_sound_write(asm, memory, h::NR30)
              asm.load(:c, h::WAVE_RAM & 0xFF)
              asm.label("rt_music_waveform_byte")
              asm.load(:a, [:hli])
              emit_sound_write(asm, memory, [:c])
              asm.inc(:c)
              asm.load(:a, :c)
              asm.cp_a((h::WAVE_RAM + 16) & 0xFF)
              asm.jump_relative(:nz, "rt_music_waveform_byte")
              asm.ret

              # Every voice the tune plays on, quiet, and holding nothing. A voice a sound effect holds
              # is the effect's, and is left alone (Reference::Player#silence_song). So is a recording
              # playing on the wave voice (Runtime::Clips), whose voice is quieted last (#emit_wave_quiet).
              asm.label("rt_music_quiet")
              return emit_quiet_beside_effects(asm, memory) if sharing

              clips = Clips.any?(memory)
              asm.xor_a(:a)
              ([h::NR12, h::NR22, h::NR30, h::NR42] - (clips ? [h::NR30] : [])).each do |register|
                emit_sound_write(asm, memory, register)
              end
              HELD_VOICES.times { |i| asm.load([memory[HELD] + i], :a) }
              if wobbles?(memory)
                WOBBLE_VOICES.times { |i| asm.load([memory[WOBBLES] + (i * WOBBLE_BYTES)], :a) }
              end
              if shapes?(memory)
                SHAPE_VOICES.times { |i| asm.load([memory[SHAPE_WALKS] + (i * SHAPE_BYTES) + SHAPE_ON], :a) }
              end
              swell_voices(memory).each { |voice| asm.load([swell_at(memory, voice)], :a) } if swells?(memory)
              asm.load(:a, 0x80)
              [h::NR14, h::NR24, h::NR44].each { |register| emit_sound_write(asm, memory, register) }
              emit_wave_quiet(asm, memory) if clips
              asm.ret
            end

            def emit_quiet_beside_effects(asm, memory)
              (1..4).each do |voice|
                holder = memory[Effects::HOLDERS] + voice - 1
                asm.load(:a, [holder])
                asm.load(:e, :a)
                asm.load(:d, 0)
                asm.load(:hl, "music_rank_effects")
                asm.add_hl(:de)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.jump_relative(:nz, "rt_music_quiet_kept_#{voice}")
                asm.load([holder], :a)
                asm.load([memory[HELD] + voice - 1], :a) if voice <= HELD_VOICES
                emit_silence(asm, memory, voice)
                asm.label("rt_music_quiet_kept_#{voice}")
              end
              asm.ret
            end

            # The starting song's entry copied out of its bank (ENTRY_COPY), with HL at its place in
            # the table of songs, and SONG naming the copy.
            #
            # The cartridge shows the processor one bank of 16K at 0x4000 to 0x7FFF at a time, and
            # which one is a number written to the cartridge's memory bank controller (an MBC5, or an
            # MBC3 on a cartridge with a clock): a write to 0x2000 picks the bank. Nothing can read that
            # number back, which is why the runtime notes it as it writes it. The table of songs is in
            # one of the banks, so it is put in view for the copy. A game with songs runs the player
            # from its wait for the frame, with the frame's interrupt held off (Frame counts music as
            # owed), so the game is stopped at a known place. The bank put in view is still not noted
            # (SM83#select_rom_bank_unnoted), and the bank the game noted last is put back after it,
            # so the copy leaves the game reading its own code or table wherever the player is run
            # from.
            def emit_entry_copy(asm, memory)
              asm.load_bank_of(:a, "music_songs")
              asm.select_rom_bank_unnoted
              asm.load(:a, [:hli])
              asm.load(:h, [:hl])
              asm.load(:l, :a)
              asm.load(:de, memory[ENTRY_COPY])
              asm.load(:b, GBC::Music::ENTRY_MOST)
              asm.call("rt_copy_b")
              asm.load(:a, [memory[BANK_NOTED]])
              asm.select_rom_bank_unnoted
              asm.load(:a, memory[ENTRY_COPY] & 0xFF)
              asm.load([memory[SONG]], :a)
              asm.load(:a, memory[ENTRY_COPY] >> 8)
              asm.load([memory[SONG] + 1], :a)
            end

            # The bank the part at HL keeps its notes in (the last byte of its entry,
            # GBC::Music#emit_song) put in view, and kept at PART_BANK, without noting it: the bank
            # noted stays the game's code's, for the player to put back. Keeps BC and HL.
            def emit_part_bank_in_view(asm, memory)
              asm.push(:hl)
              asm.load(:de, GBC::Music::ENTRY_BANK)
              asm.add_hl(:de)
              asm.load(:a, [:hl])
              asm.load([memory[PART] + PART_BANK], :a)
              asm.select_rom_bank_unnoted
              asm.pop(:hl)
            end

            # One part (HL = its entry, C = its number): each of its notes whose frame has come. With
            # sound effects, a note whose voice a higher rank holds is passed over, unplayed. With
            # +fades+, a note's fade comes out of its tuning's top four bits (GBC::Music::FADE_SHIFT)
            # and goes under its volume. With +slides+, a note on the first square voice writes its
            # slide (the byte after its volume) to the voice's sweep register before it starts.
            def emit_notes(asm, memory, level, sharing, fades, slides, pans, bytes)
              h = Console::GBCHardware
              part = memory[PART]
              asm.label("rt_music_part")
              asm.load(:a, [:hli])
              asm.load([part], :a) # the voice
              asm.load(:a, [:hli])
              asm.load([part + 1], :a) # the tone
              asm.load(:a, [memory[AGAIN]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_music_part_pass")
              asm.inc(:hl)
              asm.inc(:hl)
              asm.label("rt_music_part_pass")
              asm.load(:a, [:hli])
              asm.load([part + 2], :a) # how many notes this time round
              asm.load(:a, [:hld])
              asm.load([part + 3], :a)
              4.times { asm.inc(:hl) }
              asm.load(:a, [:hli])
              asm.load([part + 4], :a) # where they are
              asm.load(:a, [:hl])
              asm.load([part + 5], :a)
              asm.load(:a, :c) # HL = this part's next note's number
              asm.add_a(:a)
              asm.add_a(memory[NEXT] & 0xFF)
              asm.load(:l, :a)
              asm.load(:a, memory[NEXT] >> 8)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.label("rt_music_part_note")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hld])
              asm.load(:d, :a) # DE = the next note's number
              asm.load(:a, [part + 2])
              asm.cp_a(:e)
              asm.jump_relative(:nz, "rt_music_part_more")
              asm.load(:a, [part + 3])
              asm.cp_a(:d)
              asm.ret(:z) # no more notes this time round
              asm.label("rt_music_part_more")
              asm.push(:hl)
              asm.load(:h, :d) # HL = where the notes are + the number × a note's bytes
              asm.load(:l, :e)
              emit_times_note_bytes(asm, bytes)
              asm.load(:a, [part + 4])
              asm.load(:e, :a)
              asm.load(:a, [part + 5])
              asm.load(:d, :a)
              asm.add_hl(:de)
              # Its frame not come yet: done for this frame.
              quiet = counts_quiet_ticks?(memory)
              asm.load(:a, [memory[FRAME]])
              asm.cp_a([:hl])
              quiet ? asm.jump(:nz, "rt_music_part_later") : asm.jump_relative(:nz, "rt_music_part_later")
              asm.inc(:hl)
              asm.load(:a, [memory[FRAME] + 1])
              asm.cp_a([:hl])
              quiet ? asm.jump(:nz, "rt_music_part_later_high") : asm.jump_relative(:nz, "rt_music_part_later")
              asm.inc(:hl)
              if sharing
                asm.load(:a, [memory[Effects::TUNE_RANK]])
                asm.load(:c, :a)
                asm.call("rt_claim")
                asm.jump_relative(:c, "rt_music_part_passed")
              end
              # A run of the cartridge tells a note by its place, and two banks have notes at one
              # address, so A holds the note's bank as it arrives (GBC::SoundLog).
              asm.load(:a, [part + PART_BANK]) if banked?(memory)
              asm.call("rt_music_note")
              # One note on, and the part done for this frame: a part plays one note a frame, as the
              # interpreter's does (Reference::Player#play_song_frame), so a second note written on
              # the same frame never plays, and holds back the rest of the part.
              asm.label("rt_music_part_passed")
              asm.pop(:hl)
              asm.inc([:hl])
              if quiet
                emit_quiet_next_note(asm, memory, bytes)
              else
                asm.ret(:nz)
                asm.inc(:hl)
                asm.inc([:hl])
                asm.ret
              end
              if quiet
                asm.label("rt_music_part_later_high")
                asm.dec(:hl)
              end
              asm.label("rt_music_part_later")
              asm.call("rt_music_quiet_note") if quiet
              asm.pop(:hl)
              asm.ret

              # The note at HL — its tuning, then its volume — on the part's voice.
              asm.label("rt_music_note")
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.load(:b, [:hl]) # its volume, times the music's level over 16
              emit_store_slide_speaker_vibrato(asm, memory, slides, pans, from: "rt_music_note")
              asm.load(:a, :b)
              asm.load([memory[NOTE_VOLUME]], :a)
              if level
                asm.call("rt_music_level")
                asm.call("rt_music_scale")
                asm.load(:b, :a)
              end
              # B = the volume the voice is told, DE = its tuning. A run of the cartridge reads the
              # note's loudness here (GBC::SoundLog).
              asm.label("rt_music_note_voice")
              asm.call("rt_music_hold")
              # rt_voice_write: B = the volume, DE = the tuning, onto the part's voice ([PART]); and a
              # rest's speakers after it (REST_SPEAKER).
              asm.label("rt_voice_write")
              if pans
                asm.call("rt_voice_write_now")
                asm.load(:a, [memory[REST_SPEAKER]])
                asm.cp_a(NOT_A_REST)
                asm.ret(:z)
                asm.jump("rt_set_speakers")
                asm.label("rt_voice_write_now")
              end
              asm.load(:a, [part])
              asm.cp_a(GBC::Music::WAVE_VOICE)
              asm.jump_relative(:z, "rt_music_note_wave")
              asm.cp_a(GBC::Music::NOISE_VOICE)
              asm.jump_relative(:z, "rt_music_note_noise")
              # A square voice: its duty, its volume, its period, and start — and on the first, in a
              # game where a note slides, how this one slides, before it starts.
              if slides
                asm.cp_a(1)
                asm.jump_relative(:nz, "rt_music_note_unslid")
                asm.load(:a, [memory[NOTE_SLIDE]])
                emit_sound_write(asm, memory, h::NR10)
                asm.load(:a, 1)
                asm.label("rt_music_note_unslid")
              end
              asm.cp_a(1)
              asm.load(:c, h::NR11 & 0xFF)
              asm.jump_relative(:z, "rt_music_note_square")
              asm.load(:c, h::NR21 & 0xFF)
              asm.label("rt_music_note_square")
              asm.load(:a, [part + 1])
              emit_sound_write(asm, memory, [:c])
              asm.inc(:c)
              rest_or_volume(asm, "square", fades)
              emit_sound_write(asm, memory, [:c])
              asm.inc(:c)
              asm.load(:a, :e)
              emit_sound_write(asm, memory, [:c])
              asm.inc(:c)
              asm.load(:a, :d)
              asm.and_a(7)
              asm.or_a(0x80)
              emit_sound_write(asm, memory, [:c])
              asm.ret

              asm.label("rt_music_note_wave")
              Clips.emit_return_while_recording_plays(asm, memory) if Clips.any?(memory)
              asm.load(:a, :d)
              asm.and_a(:e)
              asm.inc(:a)
              asm.jump_relative(:nz, "rt_music_note_wave_on")
              emit_sound_write(asm, memory, h::NR30) # a rest: the voice off
              asm.ret
              asm.label("rt_music_note_wave_on")
              if reloads_wave?(memory)
                emit_note_waveform(asm, memory, part, "rt_music_note_wave_own")
                asm.load(:hl, memory[WAVE_LOADED])
                asm.cp_a([:hl])
                asm.call(:nz, "rt_music_wave_load")
              end
              # B = the volume, DE = the tuning, the waveform in: the voice on, and the note started.
              asm.label("rt_music_note_wave_sound")
              asm.load(:a, 0x80)
              emit_sound_write(asm, memory, h::NR30)
              asm.load(:a, :b)
              asm.load(:hl, "rt_music_wave_levels")
              asm.add_a(:l)
              asm.load(:l, :a)
              asm.load(:a, :h)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.load(:a, [:hl])
              emit_sound_write(asm, memory, h::NR32)
              asm.load(:a, :e)
              emit_sound_write(asm, memory, h::NR33)
              asm.load(:a, :d)
              asm.and_a(7)
              asm.or_a(0x80)
              emit_sound_write(asm, memory, h::NR34)
              asm.ret

              asm.label("rt_music_note_noise")
              rest_or_volume(asm, "noise", fades)
              asm.load(:c, :a)
              if fades
                # A hit that sets how it fades has it under its volume already; one that sets
                # nothing rings out as its part sets. NOISE_HAS_FADE is bit 3 of the tuning's high byte.
                # (A rest has every bit of its tuning set, so it takes this way too, at no volume:
                # silent either way.)
                asm.bit(3, :d)
                asm.jump_relative(:nz, "rt_music_noise_has_fade")
              end
              asm.load(:a, [part + 1])
              asm.and_a(7) # the fade
              asm.or_a(:c)
              if fades
                asm.jump_relative("rt_music_noise_fade_set")
                asm.label("rt_music_noise_has_fade")
                asm.load(:a, :c)
                asm.label("rt_music_noise_fade_set")
              end
              emit_sound_write(asm, memory, h::NR42)
              asm.load(:b, :a) if noise_swells?(memory)
              asm.load(:a, [part + 1])
              asm.and_a(0x80) # the metallic hiss
              asm.rrca
              asm.rrca
              asm.rrca
              asm.rrca
              asm.or_a(:e)
              emit_sound_write(asm, memory, h::NR43)
              asm.load([memory[SWELL_NOISE_TONE]], :a) if noise_swells?(memory)
              asm.load(:a, 0x80)
              emit_sound_write(asm, memory, h::NR44)
              emit_start_noise_swell(asm, memory) if noise_swells?(memory)
              asm.ret

              emit_wave_load(asm, memory) if reloads_wave?(memory)
              emit_wave_back(asm, memory, level, sharing) if wave_back?(memory)
              emit_hold(asm, memory, part, fades, slides)
              memory.in_either_view { emit_relevel(asm, memory, level, fades) } if level # the game and a wake

              # The volume a voice is told, in its top four bits: none for a rest.
              asm.label("rt_music_wave_levels")
              asm.data_bytes((0..15).map { |volume| WAVE_LEVEL_CODES.fetch(VBlank::Audio::Sound.wave_level(volume)) })
            end

            # The wave voice's loudness for each of Audio::Sound's levels, as its register has it;
            # the Advance's three-quarters, which the Color does not have, is full.
            WAVE_LEVEL_CODES = { mute: 0x00, quarter: 0x60, half: 0x40, three_quarter: 0x20, full: 0x20 }.freeze

            # rt_music_wave_load: A = a waveform's number, 1 up, into the wave voice, with the voice off
            # while it is written. HL = WAVE_LOADED. Keeps B and DE.
            def emit_wave_load(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_music_wave_load")
              asm.load([:hl], :a)
              asm.dec(:a)
              asm.swap(:a) # music_waves + 16 × its number
              asm.push(:de)
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.load(:hl, "music_waves")
              asm.add_hl(:de)
              asm.pop(:de)
              asm.xor_a(:a)
              emit_sound_write(asm, memory, h::NR30)
              asm.load(:c, h::WAVE_RAM & 0xFF)
              asm.label("rt_music_wave_load_byte")
              asm.load(:a, [:hli])
              emit_sound_write(asm, memory, [:c])
              asm.inc(:c)
              asm.load(:a, :c)
              asm.cp_a((h::WAVE_RAM + 16) & 0xFF)
              asm.jump_relative(:nz, "rt_music_wave_load_byte")
              asm.ret
            end

            # rt_music_wave_back: the wave note a song is holding, sounded again once a recording that
            # had the voice is over (WAVE_BACK) — its waveform put back, at the music's level now, at
            # its own pitch — as a game of the Color's puts its wave table back at a clip's end. Not
            # while another recording has started, nor when a sound effect holds the voice, nor for
            # a rest or a note that fades by itself (HELD keeps nothing for those).
            def emit_wave_back(asm, memory, level, sharing)
              asm.label("rt_music_wave_back")
              asm.load(:a, [memory[WAVE_BACK]])
              asm.and_a(:a)
              asm.ret(:z)
              asm.xor_a(:a)
              asm.load([memory[WAVE_BACK]], :a)
              Clips.emit_return_while_recording_plays(asm, memory)
              if sharing
                asm.load(:a, [memory[Effects::HOLDERS] + GBC::Music::WAVE_VOICE - 1])
                asm.load(:e, :a)
                asm.load(:d, 0)
                asm.load(:hl, "music_rank_effects")
                asm.add_hl(:de)
                asm.load(:a, [:hl])
                asm.and_a(:a)
                asm.ret(:nz)
              end
              asm.load(:a, [memory[HELD] + GBC::Music::WAVE_VOICE - 1])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:b, :a)
              if level
                asm.call("rt_music_level")
                asm.call("rt_music_scale")
                asm.load(:b, :a)
              end
              asm.load(:a, [memory[WAVE_TUNING]])
              asm.load(:e, :a)
              asm.load(:a, [memory[WAVE_TUNING] + 1])
              asm.load(:d, :a)
              asm.load(:a, [memory[WAVE_SHAPE]])
              asm.inc(:a)
              asm.load(:hl, memory[WAVE_LOADED])
              asm.call("rt_music_wave_load")
              asm.jump("rt_music_note_wave_sound")
            end

            # rt_music_hold: the note being played (DE its tuning, NOTE_VOLUME its volume) is what its
            # voice holds now, a rest holding nothing. Keeps B and DE.
            #
            # With +fades+, a note that fades or swells by itself holds nothing either: it is left to
            # it, as a drum hit is (IR::Tunes.changes_by_itself?). The step its voice counts by is bits
            # 4 to 6 of its tuning's high byte (GBC::Music::FADE_SHIFT). With +slides+, so is a note
            # that slides: one whose slide (NOTE_SLIDE) is not nought.
            def emit_hold(asm, memory, part, fades, slides)
              asm.label("rt_music_hold")
              asm.load(:a, :d)
              asm.and_a(:e)
              asm.inc(:a) # nought for a rest
              asm.load(:a, [memory[NOTE_VOLUME]])
              asm.jump_relative(:nz, "rt_music_hold_volume")
              asm.xor_a(:a)
              asm.label("rt_music_hold_volume")
              asm.load(:c, :a)
              if fades
                asm.load(:a, :d)
                asm.and_a(0x70)
                asm.jump_relative(:z, "rt_music_hold_counted")
                asm.load(:c, 0)
                asm.label("rt_music_hold_counted")
              end
              if slides
                asm.load(:a, [memory[NOTE_SLIDE]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_music_hold_unslid")
                asm.load(:c, 0)
                asm.label("rt_music_hold_unslid")
              end
              asm.load(:a, [part])
              (1..HELD_VOICES).each do |voice|
                asm.cp_a(voice)
                # A swell's start makes the voices' parts long enough to need a long jump.
                swells?(memory) ? asm.jump(:z, "rt_music_hold_#{voice}") : asm.jump_relative(:z, "rt_music_hold_#{voice}")
              end
              asm.ret
              (1..HELD_VOICES).each do |voice|
                asm.label("rt_music_hold_#{voice}")
                asm.load(:a, :c)
                asm.load([memory[HELD] + voice - 1], :a)
                if voice < GBC::Music::WAVE_VOICE
                  asm.load(:a, :e)
                  asm.load([memory[TUNINGS] + ((voice - 1) * 2)], :a)
                  asm.load(:a, :d)
                  asm.load([memory[TUNINGS] + ((voice - 1) * 2) + 1], :a)
                  asm.load(:a, [part + 1])
                  asm.load([memory[DUTIES] + voice - 1], :a)
                  emit_start_swell(asm, memory, voice) if swells?(memory)
                elsif wave_back?(memory)
                  asm.load(:a, :e)
                  asm.load([memory[WAVE_TUNING]], :a)
                  asm.load(:a, :d)
                  asm.load([memory[WAVE_TUNING] + 1], :a)
                  if note_waves?(memory)
                    emit_note_waveform(asm, memory, part, "rt_music_hold_wave_own")
                    asm.dec(:a)
                  else
                    asm.load(:a, [part + 1])
                  end
                  asm.load([memory[WAVE_SHAPE]], :a)
                end
                asm.ret
              end
            end

            # The note being played on square voice +voice+ (DE its tuning, B the volume the voice is
            # told) counted from here when it swells by itself, so it is held under the music volume
            # (#emit_swells): its fade is the top four bits of its tuning's high byte, 8 of them up
            # and the step under it (GBC::Music::FADE_SHIFT). A rest, or a note that does not swell,
            # holds no swell. Keeps B and DE.
            def emit_start_swell(asm, memory, voice)
              at = swell_at(memory, voice)
              none = "rt_swell_none_#{voice}"
              said = "rt_swell_said_#{voice}"
              asm.load(:a, :d)
              asm.and_a(:e)
              asm.inc(:a) # nought for a rest
              asm.jump_relative(:z, none)
              asm.bit(7, :d)
              asm.jump_relative(:z, none)
              if memory.reserved?(NOTE_SLIDE) # a note that slides is left alone: striking it again starts its slide over
                asm.load(:a, [memory[NOTE_SLIDE]])
                asm.and_a(:a)
                asm.jump_relative(:nz, none)
              end
              asm.load(:a, :d)
              asm.and_a(0x70)
              asm.jump_relative(:z, none)
              asm.swap(:a)
              asm.load([at + SWELL_STEP], :a)
              asm.load(:a, :b)
              asm.load([at + SWELL_VOLUME], :a)
              asm.xor_a(:a)
              asm.load([at + SWELL_COUNTED], :a)
              asm.load([at + SWELL_COUNTED + 1], :a)
              asm.inc(:a)
              asm.load([at + SWELL_SWELLING], :a)
              asm.jump_relative(said)
              asm.label(none)
              asm.xor_a(:a)
              asm.label(said)
              asm.load([at], :a)
            end

            # The hit just struck on the noise voice (DE its tuning, B what its volume register was
            # told) counted from here when it swells by itself: its volume is B's top four bits, and
            # its fade the bottom four, 8 of them up and the step under it. A rest holds no swell.
            def emit_start_noise_swell(asm, memory)
              at = swell_at(memory, GBC::Music::NOISE_VOICE)
              asm.load(:a, :d)
              asm.and_a(:e)
              asm.inc(:a) # nought for a rest
              asm.jump_relative(:z, "rt_swell_none_noise")
              asm.bit(3, :b)
              asm.jump_relative(:z, "rt_swell_none_noise")
              asm.load(:a, :b)
              asm.and_a(7)
              asm.jump_relative(:z, "rt_swell_none_noise")
              asm.load([at + SWELL_STEP], :a)
              asm.load(:a, :b)
              asm.swap(:a)
              asm.and_a(0xF)
              asm.load([at + SWELL_VOLUME], :a)
              asm.xor_a(:a)
              asm.load([at + SWELL_COUNTED], :a)
              asm.load([at + SWELL_COUNTED + 1], :a)
              asm.inc(:a)
              asm.load([at + SWELL_SWELLING], :a)
              asm.jump_relative("rt_swell_said_noise")
              asm.label("rt_swell_none_noise")
              asm.xor_a(:a)
              asm.label("rt_swell_said_noise")
              asm.load([at], :a)
            end

            # A song's swelling note held under the music volume, in a game that has one
            # (IR::Tunes::Swell says how it is counted, and every backend counts it alike).
            #
            # rt_swell_step: every voice holding one, at the end of the interrupt's frame before
            # the wobbles and the shapes (Reference::Player#step_swells). The loudest the music volume lets a note
            # be is 15 times the level the held notes were set at, over 16. A swell that has reached
            # it is struck again there, holding, and one held below it is struck again where it was,
            # swelling on; then a swelling one is counted on a frame — a little over one 64th of a
            # second, 274 256ths of one. A run of the cartridge reads each strike at
            # rt_swell_struck_holding_N, where B holds the volume, and at rt_swell_struck_swelling_N,
            # where C holds the fade
            # as well (GBC::SoundLog).
            def emit_swells(asm, memory)
              h = Console::GBCHardware
              loudest = IR::Tunes::LOUDEST
              asm.label("rt_swell_step")
              asm.load(:a, [memory[LEVEL_SET]])
              asm.xor_a(IR::Tunes::FULL_LEVEL)
              asm.load(:c, :a)
              asm.load(:b, loudest)
              asm.call("rt_music_scale")
              asm.load(:d, :a) # the ceiling
              voices = { 1 => [h::NR11, h::NR12, h::NR13, h::NR14], 2 => [h::NR21, h::NR22, h::NR23, h::NR24],
                         GBC::Music::NOISE_VOICE => [nil, h::NR42, nil, h::NR44] }
              voices.slice(*swell_voices(memory)).each do |voice, registers|
                at = swell_at(memory, voice)
                past = "rt_swell_past_#{voice}"
                held = "rt_swell_kept_#{voice}"
                hold = "rt_swell_hold_#{voice}"
                count = "rt_swell_count_#{voice}"
                climb = "rt_swell_climb_#{voice}"
                asm.load(:a, [at])
                asm.and_a(:a)
                asm.jump(:z, past)
                asm.load(:a, [at + SWELL_SWELLING])
                asm.and_a(:a)
                asm.jump(:z, held)
                asm.load(:a, :d) # swelling: held at the ceiling once it is there, unless that is full
                asm.cp_a(loudest)
                asm.jump(:nc, count)
                asm.load(:a, [at + SWELL_VOLUME])
                asm.cp_a(:d)
                asm.jump(:c, count)
                asm.label(hold)
                asm.load(:a, :d)
                asm.load([at + SWELL_VOLUME], :a)
                asm.xor_a(:a)
                asm.load([at + SWELL_COUNTED], :a)
                asm.load([at + SWELL_COUNTED + 1], :a)
                asm.load([at + SWELL_SWELLING], :a)
                asm.load(:b, :d)
                asm.load(:c, 0)
                asm.label("rt_swell_struck_holding_#{voice}")
                emit_strike_swell(asm, memory, voice, registers)
                asm.jump(past)
                asm.label(held) # held: struck lower as the music falls, swelling on as it comes back
                asm.load(:a, [at + SWELL_VOLUME])
                asm.cp_a(:d)
                asm.jump(:z, past)
                asm.jump(:nc, hold)
                asm.load(:b, :a)
                asm.xor_a(:a)
                asm.load([at + SWELL_COUNTED], :a)
                asm.load([at + SWELL_COUNTED + 1], :a)
                asm.inc(:a)
                asm.load([at + SWELL_SWELLING], :a)
                asm.load(:a, [at + SWELL_STEP])
                asm.or_a(8)
                asm.load(:c, :a)
                asm.label("rt_swell_struck_swelling_#{voice}")
                emit_strike_swell(asm, memory, voice, registers)
                asm.label(count)
                asm.load(:a, [at + SWELL_VOLUME])
                asm.cp_a(loudest)
                asm.jump_relative(:nc, past)
                asm.load(:hl, at + SWELL_COUNTED)
                asm.load(:a, [:hl])
                asm.add_a(IR::Tunes::COUNTED_A_FRAME & 0xFF)
                asm.load([:hli], :a)
                asm.load(:a, [:hl])
                asm.adc_a(IR::Tunes::COUNTED_A_FRAME >> 8)
                asm.load([:hl], :a)
                asm.load(:a, [at + SWELL_STEP])
                asm.load(:e, :a)
                asm.label(climb) # a step is the step's 64ths × 256: its high byte alone
                asm.load(:a, [at + SWELL_COUNTED + 1])
                asm.cp_a(:e)
                asm.jump_relative(:c, past)
                asm.sub_a(:e)
                asm.load([at + SWELL_COUNTED + 1], :a)
                asm.load(:a, [at + SWELL_VOLUME])
                asm.inc(:a)
                asm.load([at + SWELL_VOLUME], :a)
                asm.cp_a(loudest)
                asm.jump_relative(:c, climb)
                asm.label(past)
              end
              asm.ret
            end

            # Voice +voice+ (its +registers+) struck again with the note it holds: a square voice's
            # duty and tuning as kept for a new music level (#emit_hold), or the noise voice's hiss, at
            # volume B with fade C under it. Keeps D.
            def emit_strike_swell(asm, memory, voice, registers)
              duty, volume, low, high = registers
              return emit_strike_noise_swell(asm, memory, volume, high) if duty.nil?

              asm.load(:a, [memory[DUTIES] + voice - 1])
              emit_sound_write(asm, memory, duty)
              emit_swell_volume(asm, memory, volume)
              asm.load(:a, [memory[TUNINGS] + ((voice - 1) * 2)])
              emit_sound_write(asm, memory, low)
              asm.load(:a, [memory[TUNINGS] + ((voice - 1) * 2) + 1])
              asm.and_a(7)
              asm.or_a(0x80)
              emit_sound_write(asm, memory, high)
            end

            def emit_strike_noise_swell(asm, memory, volume, start)
              emit_swell_volume(asm, memory, volume)
              asm.load(:a, [memory[SWELL_NOISE_TONE]])
              emit_sound_write(asm, memory, Console::GBCHardware::NR43)
              asm.load(:a, 0x80)
              emit_sound_write(asm, memory, start)
            end

            def emit_swell_volume(asm, memory, volume)
              asm.load(:a, :b)
              asm.swap(:a)
              asm.and_a(0xF0)
              asm.or_a(:c)
              emit_sound_write(asm, memory, volume)
            end

            # The music level moved: every voice holding a note takes the new level, as
            # Reference::Player#apply_music_volume does. A square voice takes a volume only as a note
            # starts, so its note is started again at the new volume; the wave voice takes one while
            # it plays. A run of the cartridge reads each voice's new loudness at
            # rt_music_relevel_voice_N (GBC::SoundLog).
            #
            # rt_music_level: C = the level the game keeps, below nought taken as nought and above 16
            # as 16. rt_music_scale: A = the volume B times the level C, over 16; keeps BC.
            def emit_relevel(asm, memory, level, fades)
              h = Console::GBCHardware
              if DriverTimer.requests?(memory) # the level the program last heard, and apart from it the game's
                asm.label("rt_music_level")
                asm.load(:a, [memory[DriverTimer::LEVEL]])
                asm.load(:c, :a)
                asm.ret
                asm.label("rt_music_level_of_game")
              else
                asm.label("rt_music_level")
              end
              asm.load(:a, [level + 3])
              asm.bit(7, :a)
              asm.load(:c, 0)
              asm.ret(:nz)
              asm.load(:hl, level + 1)
              asm.or_a([:hl])
              asm.inc(:hl)
              asm.or_a([:hl])
              asm.load(:c, IR::Tunes::FULL_LEVEL)
              asm.ret(:nz)
              asm.load(:a, [level])
              asm.cp_a(IR::Tunes::FULL_LEVEL)
              asm.ret(:nc)
              asm.load(:c, :a)
              asm.ret

              asm.label("rt_music_scale")
              asm.push(:bc)
              asm.xor_a(:a)
              asm.inc(:c)
              asm.jump_relative("rt_music_scale_next")
              asm.label("rt_music_scale_add")
              asm.add_a(:b)
              asm.label("rt_music_scale_next")
              asm.dec(:c)
              asm.jump_relative(:nz, "rt_music_scale_add")
              asm.swap(:a)
              asm.and_a(0x0F)
              asm.pop(:bc)
              asm.ret

              asm.label("rt_music_relevel")
              asm.call("rt_music_level")
              asm.load(:a, [memory[LEVEL_SET]])
              asm.xor_a(IR::Tunes::FULL_LEVEL)
              asm.cp_a(:c)
              asm.ret(:z)
              asm.load(:a, :c)
              asm.xor_a(IR::Tunes::FULL_LEVEL)
              asm.load([memory[LEVEL_SET]], :a)
              squares = { 1 => [h::NR11, h::NR12, h::NR13, h::NR14], 2 => [h::NR21, h::NR22, h::NR23, h::NR24] }
              # On a timer that does not wake once a frame, a wake need not step the shapes and
              # wobbles again, so the strike carries the duty and the pitch they have the note at.
              as_heard = memory.reserved?(DriverTimer::SHAPE_COUNT) && (shapes?(memory) || wobbles?(memory))
              (1..HELD_VOICES).each do |voice|
                asm.load(:a, [memory[HELD] + voice - 1])
                asm.and_a(:a)
                past = "rt_music_relevel_past_#{voice}"
                as_heard ? asm.jump(:z, past) : asm.jump_relative(:z, past)
                asm.load(:b, :a)
                asm.call("rt_music_scale")
                asm.load(:b, :a)
                asm.label("rt_music_relevel_voice_#{voice}")
                if (registers = squares[voice])
                  duty, volume, low, high = registers
                  asm.load(:a, [memory[DUTIES] + voice - 1])
                  emit_current_duty(asm, memory, voice) if as_heard && shapes?(memory)
                  emit_sound_write(asm, memory, duty)
                  asm.load(:a, :b)
                  asm.swap(:a)
                  asm.and_a(0xF0)
                  # The held note's fade, out of the top of its tuning as a new note's is.
                  emit_fade_under_volume(asm, [memory[TUNINGS] + ((voice - 1) * 2) + 1]) if fades
                  emit_sound_write(asm, memory, volume)
                  if as_heard && wobbles?(memory)
                    emit_strike_wobbled_pitch(asm, memory, voice, low, high)
                  else
                    asm.load(:a, [memory[TUNINGS] + ((voice - 1) * 2)])
                    emit_sound_write(asm, memory, low)
                    asm.load(:a, [memory[TUNINGS] + ((voice - 1) * 2) + 1])
                    asm.and_a(7)
                    asm.or_a(0x80)
                    emit_sound_write(asm, memory, high)
                  end
                else
                  # ...but not under a recording, whose voice it is while it plays (Runtime::Clips).
                  Clips.emit_skip_while_recording_plays(asm, memory, "rt_music_relevel_past_#{voice}") if Clips.any?(memory)
                  asm.load(:a, :b)
                  asm.load(:hl, "rt_music_wave_levels")
                  asm.add_a(:l)
                  asm.load(:l, :a)
                  asm.load(:a, :h)
                  asm.adc_a(0)
                  asm.load(:h, :a)
                  asm.load(:a, [:hl])
                  emit_sound_write(asm, memory, h::NR32)
                end
                asm.label("rt_music_relevel_past_#{voice}")
              end
              asm.ret
            end

            # A = the duty register's value of square +voice+ as its shapes have it: the shape
            # played last, or A as it was for a note of one shape.
            def emit_current_duty(asm, memory, voice)
              at = memory[SHAPE_WALKS] + ((voice - 1) * SHAPE_BYTES)
              own = "rt_music_relevel_own_duty_#{voice}"
              asm.push(:bc)
              asm.load(:c, :a)
              asm.load(:a, [at + SHAPE_ON])
              asm.and_a(:a)
              asm.load(:a, :c) # a load leaves the flags
              asm.jump_relative(:z, own)
              asm.load(:a, [at + SHAPE_LAST])
              asm.rrca
              asm.rrca
              asm.label(own)
              asm.pop(:bc)
            end

            # Square +voice+ started again at the pitch it is heard at: its wobble's, once the wait
            # is over, and else the note's own. Keeps BC and DE.
            def emit_strike_wobbled_pitch(asm, memory, voice, low, high)
              at = memory[WOBBLES] + ((voice - 1) * WOBBLE_BYTES)
              label = ->(what) { "rt_music_relevel_#{what}_#{voice}" }
              asm.push(:bc)
              asm.push(:de)
              asm.load(:a, [memory[TUNINGS] + ((voice - 1) * 2)])
              asm.load(:e, :a)
              asm.load(:a, [memory[TUNINGS] + ((voice - 1) * 2) + 1])
              asm.load(:d, :a)
              asm.load(:a, [at])
              asm.and_a(0x0F) # its depth: nought holds still
              asm.jump_relative(:z, label.call("pitched"))
              asm.load(:a, [at + WOBBLE_WAIT])
              asm.and_a(:a)
              asm.jump_relative(:nz, label.call("pitched"))
              asm.load(:a, [at + WOBBLE_STEPS])
              asm.load(:c, :a)
              asm.load(:b, 0)
              asm.bit(7, :a)
              asm.jump_relative(:z, label.call("up"))
              asm.dec(:b)
              asm.label(label.call("up"))
              asm.load(:a, [at + WOBBLE_PITCH])
              asm.add_a(:c)
              asm.load(:e, :a)
              asm.load(:a, [at + WOBBLE_PITCH + 1])
              asm.adc_a(:b)
              asm.load(:d, :a)
              asm.bit(7, :d)
              asm.jump_relative(:z, label.call("not_under"))
              asm.load(:de, 0)
              asm.label(label.call("not_under"))
              asm.load(:a, :d)
              asm.cp_a(8)
              asm.jump_relative(:c, label.call("pitched"))
              asm.load(:de, 0x07FF)
              asm.label(label.call("pitched"))
              asm.load(:a, :e)
              emit_sound_write(asm, memory, low)
              asm.load(:a, :d)
              asm.and_a(7)
              asm.or_a(0x80)
              emit_sound_write(asm, memory, high)
              asm.pop(:de)
              asm.pop(:bc)
            end

            # A = the volume in A's top four bits with a note's fade under it: the top four bits of
            # its tuning's high byte (GBC::Music::FADE_SHIFT), read from +from+ — D, or where a held
            # note's tuning is kept. B is spent.
            def emit_fade_under_volume(asm, from)
              asm.load(:b, :a)
              asm.load(:a, from)
              asm.swap(:a)
              asm.and_a(0x0F)
              asm.or_a(:b)
            end

            # A = the volume (B) in the top four bits, or nought for a rest (DE = REST). With
            # +fades+, the note's fade under it, out of the top of its tuning (D); B is spent.
            def rest_or_volume(asm, voice, fades)
              asm.load(:a, :d)
              asm.and_a(:e)
              asm.inc(:a)
              asm.jump_relative(:z, "rt_music_#{voice}_rest")
              asm.load(:a, :b)
              asm.swap(:a)
              asm.and_a(0xF0)
              emit_fade_under_volume(asm, :d) if fades
              asm.jump_relative("rt_music_#{voice}_said")
              asm.label("rt_music_#{voice}_rest")
              asm.xor_a(:a)
              asm.label("rt_music_#{voice}_said")
            end
          end
        end
      end
    end
  end
end
