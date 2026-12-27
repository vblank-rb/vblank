# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBA
        # Sound: each op lowered to a short list of sound-register writes — and the music
        # player, which runs in the screen's interrupt rather than where a tune is named.
        #
        # Reads two prepare-pass results handed in at construction — the defined-sound
        # and song tables, filled by collect_definitions before any code is emitted —
        # and a handful of live collaborators for what a vblank does besides waiting:
        # stepping the frame counter, snapshotting input, flipping a buffered page, and
        # feeding a bending background's tables. `uses_pressed`/`any_buffered` are
        # program facts settled elsewhere in the same lowering, read through a callable
        # since they aren't known yet when this object is built.
        class Audio
          # The statements this part writes (Lowering#statements_written_by), each by its own method.
          STATEMENT_KINDS = %i[
            wait_vblank enable_sound beep noise wave stop_wave play_song stop_music hold_music play_from_list
            play_sound_effect sound_clock
          ].freeze

          def emit_statement(node)
            case node.kind
            when :wait_vblank then emit_wait_vblank(node)
            when :enable_sound then emit_enable_sound(node)
            when :beep then emit_beep(node)
            when :noise then emit_noise(node)
            when :wave then emit_wave(node)
            when :stop_wave then emit_stop_wave(node)
            when :play_song then emit_play_song(node)
            when :stop_music then emit_stop_music(node)
            when :hold_music then emit_hold_music(node)
            when :sound_clock then emit_sound_clock(node)
            when :play_from_list then emit_play_from_list(node)
            when :play_sound_effect then emit_play_sound_effect(node)
            else raise LoweringError, "no writer here for #{node.kind.inspect}"
            end
          end

          include Console::Hardware

          # Every tune the player can play, by name, in the order it numbers them from 1 (MUSIC_PLAYING
          # holds that number, nought for none): the songs named on their own first, then each list's
          # songs together and in the list's order. Together is what makes picking from a list one
          # addition: song +which+ of a list is the list's first number plus +which+. A reader of the
          # cartridge turns the number back into the name with it.
          def self.tunes_in_order(program)
            listed = IR::Tunes.lists_played(program).values.flatten
            (IR::Tunes.played_songs(program).map(&:name) - listed) + listed
          end

          #
          # Each op resolves to a short list of sound-register writes via the shared
          # Sound module, so the ROM and the interpreter play the same thing. A write
          # is just "put this 16-bit value at this register address."

          # +bookkeeping+ is a checked build's count of the passes (PassBookkeeping), nil for a
          # cartridge for a player.
          def initialize(emitter:, primitives:, lowering:, mixer:, memory:, sounds:, songs:, frames:, expressions:,
                          raster:, placement:, clock_chip:, mix_waits_for_gap:, uses_pressed:, any_buffered:, end_of_pass:,
                          holds_frame_count:, boundary_calls:, bookkeeping: nil)
            @bookkeeping = bookkeeping
            @emitter = emitter
            @primitives = primitives
            @lowering = lowering # works out a song's number when the game names it by one
            @mixer = mixer # where a recorded part's notes are played
            @recorded_note_routines = Set.new # the routines a recorded part called to start a note
            @memory = memory # where the sound effects keep how far each one has got
            @defined_sounds = sounds
            @songs = songs
            @frames = frames
            @expressions = expressions
            @raster = raster
            @boundary_calls = boundary_calls # Handlers and bends run as the game wakes (FrameBoundaryCalls)
            @placement = placement # calls a routine of the cartridge from wherever the code is
            @clock_chip = clock_chip
            @mix_waits_for_gap = mix_waits_for_gap
            @uses_pressed = uses_pressed
            @holds_frame_count = holds_frame_count # whether the game reads the count of frames (Frames::HELD)
            @any_buffered = any_buffered
            @end_of_pass = end_of_pass # what has to happen before the console sleeps (see #emit_wait_vblank)
            @song_numbers = {} # tune name -> the number the player knows it by (see #prepare_music)
            @lanes = []        # the hardware the player drives (see Lane)
            @effects = []      # every sound effect, highest rank first (see #prepare_sound_effects)
          end

          # The screen's drawing, which the wait at the end of a pass flips the page of and ends the
          # held-off first picture with. Made after this, so it is handed over once it exists.
          attr_writer :drawing

          def emit_register_writes(writes)
            writes.each do |address, value|
              next @emitter.write_reg16(address, value) unless listing?

              @emitter.emit(ASM.load_immediate(ACC, value))
              emit_listed_write(address)
            end
          end

          # GameBoySound's writes, at the Advance's addresses.
          def emit_chip_writes(writes) = emit_register_writes(SoundRegisters.at_addresses(writes))

          # Power on the audio hardware — keeping whatever sends the recorded sound to the
          # speakers, since switching sound ON must never switch part of it off. The mixer names
          # what that is, and names nothing for a program with no recording in it.
          #
          # SOUNDCNT_H is the Advance's alone, and it is written whole. Its low bits are the Game
          # Boy voices' volume, which this verb sets, and its high bits route the recordings, which
          # are the mixer's. Written with the low bits alone, a program that switches sound on after
          # the mixer came up switches every recording off, silently, since the Game Boy voices of
          # the same tune keep playing.
          #
          # The main volume the game named is the level both speakers are set to, the share in
          # SOUNDCNT_H's low bits and channel A's bit (GBA::MainVolume); a main volume of nothing
          # leaves the sound switched off, and writes nothing else, since the chip takes nothing then.
          def emit_enable_sound(_node = nil)
            main_volume = @mixer.main_volume
            emit_chip_writes(GameBoySound.enable(speaker_level: main_volume.speaker_level, powered: main_volume.powered))
            return unless main_volume.powered

            @emitter.write_reg16(REG_SOUNDCNT_H, @mixer.psg_share | @mixer.direct_sound_routing)
          end

          # A one-off sound effect on channel 2. Resolve the beep to concrete musical
          # values (a defined-sound name, a preset, or a raw frequency), then write
          # the channel-2 registers.
          def emit_beep(node)
            effect = VBlank::Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay,
                                                       volume: node.volume, defined: @defined_sounds)
            emit_own_sound(:square, [:beep, effect]) { emit_beep_writes(effect) }
          end

          private def emit_own_sound(voice, sound, &writes)
            return yield unless @own_sounds

            @own_sounds.emit_ask(voice, sound, &writes)
          end

          private def emit_beep_writes(effect)
            emit_stop_wobble(Lane.new(:square, BEEP_CHANNEL))
            emit_end_shapes(Lane.new(:square, BEEP_CHANNEL))
            emit_end_swell(Lane.new(:square, BEEP_CHANNEL))
            emit_drop_listed_voice(BEEP_CHANNEL)
            emit_speakers_both(BEEP_CHANNEL)
            emit_chip_writes(GameBoySound.beep_writes(**effect.to_h))
          end

          # The square voice a `beep` plays on: the song's second square part's.
          BEEP_CHANNEL = 2

          # A one-off percussion / explosion hit on channel 4 (the noise voice).
          # Resolve the hit to concrete musical values (a preset name plus any
          # overrides), then write the channel-4 registers.
          def emit_noise(node)
            hit = VBlank::Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay,
                                                     volume: node.volume, metallic: node.metallic)
            emit_own_sound(:noise, [:noise, hit]) { emit_noise_writes(hit) }
          end

          private def emit_noise_writes(hit)
            emit_drop_listed_voice(NOISE_CHANNEL)
            emit_speakers_both(NOISE_CHANNEL)
            emit_chip_writes(GameBoySound.noise_hit_writes(**hit))
          end

          # Play a sustained wavetable tone on channel 3. Resolve the shape to its
          # sample table, then write the wave-RAM upload and channel-3 control.
          def emit_wave(node)
            emit_own_sound(:wave, [:wave, node.shape, node.frequency, node.volume]) { emit_wave_writes(node) }
          end

          private def emit_wave_writes(node)
            samples = VBlank::Audio::Sound.wavetable(node.shape)
            emit_stop_wobble(Lane.new(:wave, WAVE_CHANNEL))
            emit_drop_listed_voice(WAVE_CHANNEL)
            emit_speakers_both(WAVE_CHANNEL)
            emit_chip_writes(GameBoySound.wave_start_writes(samples, frequency: node.frequency, volume: node.volume))
            emit_forget_waveform
          end

          # Silence the wave voice.
          def emit_stop_wave(_node = nil)
            emit_own_sound(:wave, [:stop_wave]) { emit_stop_wave_writes }
          end

          private def emit_stop_wave_writes
            emit_stop_wobble(Lane.new(:wave, WAVE_CHANNEL))
            emit_drop_listed_voice(WAVE_CHANNEL)
            emit_chip_writes(GameBoySound.wave_stop)
            emit_forget_waveform
          end

          # The game's own `wave` puts a waveform of its own in wave RAM, and `stop_wave` switches
          # the voice off: either way, no player's waveform is there to be sounded, so the next note
          # on the voice loads its own (see WAVE_LOADED). The store goes after the writes, so a
          # player running in between loads once more than it needs to rather than once too few.
          def emit_forget_waveform
            return unless loads_wave_by_note?

            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, WAVE_LOADED)
          end

          # The two square-wave channels a tune's plain parts play on, in order. The score names
          # parts, not channels — this mapping is the console's business and lives here.
          MUSIC_CHANNELS = [1, 2].freeze

          # The music player's state, in the console's quick memory. The game writes the first
          # and nothing else; the rest belong to the player, which runs in the screen's
          # interrupt. That split is what makes sharing them safe — see #emit_music_tick.
          MUSIC_WANTED = :__music_wanted   # The tune the game named, by number (0 = none)
          MUSIC_PLAYING = :__music_playing # The tune the player is on (.tunes_in_order)
          MUSIC_FRAME = :__music_frame     # How far into it, in frames
          # How many times the game has called stop_music, and how many of those the player has
          # acted on. Counted rather than only set, so a stop and a play in one frame still
          # reach the player as a stop — which is how a tune starts over from its first note.
          MUSIC_STOPS = :__music_stops
          MUSIC_STOPS_SEEN = :__music_stops_seen
          # A tune that played once and reached its end, by number (0 = none). Belongs to the
          # player alone, like everything here but wanted (see #emit_keep_ended_tune_silent).
          MUSIC_ENDED = :__music_ended
          # 1 while the game holds the tune where it is (Reference::Player#hold). The game writes it
          # and so does the player, which lets go of a hold as the tune changes: one whole word
          # either way, so neither sees half of the other's.
          MUSIC_HELD = :__music_held

          # Each lane's next event, as a byte offset into the score.
          def self.music_cursor(lane) = :"__music_cursor_#{lane}"

          # The music volume the notes sounding now were started at, so the player can tell when
          # the game has moved it (see IR::Tunes::LEVEL). Belongs to the player alone.
          MUSIC_LEVEL_APPLIED = :__music_level_applied

          # On a driver's timer that does not wake once a frame: where the count of the shapes'
          # frames stands, and the frames of this wake still to step (#emit_wake_shape_frames).
          SHAPE_COUNT = :__shape_count
          SHAPE_FRAMES = :__shape_frames
          SHAPE_FRAME_BITS = 16 # a frame on the count is this many bits (Audio::ShapeClock::FRAME)

          # The note a square lane is holding — the two register values of its row, as one word —
          # kept for a game that moves the music volume, because a square voice takes its volume
          # only as a note starts, and the only way to make a held note quieter is to start it
          # again. A rest is kept as its values too, and its volume of 0 is what shows there is
          # nothing to start again.
          def self.music_note(lane) = :"__music_note_#{lane}"

          # Every tune the game plays, in one piece of cartridge data. See #score_blob.
          MUSIC_SCORE = :__music_score

          # The lanes a tune is played on: the hardware the player drives, fixed for the whole
          # game. The two square-wave channels, then one voice of the mixer for each part that
          # plays a recording — as many as the most any one tune has — and then the wave voice
          # and the noise voice, one each, for the games that use them. A song's parts are handed
          # to lanes when it is built, each kind to its own lanes in order. So the code for a lane
          # only ever does one kind of thing, and the player never has to ask, as it runs, what
          # kind of part it is playing.
          #
          # The two console voices go last on purpose: a game that uses neither emits not one
          # instruction for them, and adding them moved no lane a game already had.
          Lane = Data.define(:kind, :index) # :square/:wave/:noise and its channel, or :recorded and its mixer lane

          # One event on a lane the console plays itself — square, wave or noise: [frame (u32),
          # the note's two register values (u16 each)]. All three are two register writes, so
          # all three read the same row and the player copies two halfwords whichever it is.
          SQUARE_ROW = 8

          # ...and in a game where a note wobbles or plays from one speaker, a word more after them:
          # the note's vibrato in its low half (Audio::Vibrato#bits, nought for a note that holds
          # still), which no register takes and the player keeps for the frames after
          # (#emit_start_wobble), and its speaker above (Audio::Pan.bits_of, nought for both; see
          # #emit_set_speakers).
          #
          # A square note that steps its shapes keeps them above that (Audio::Duty#bits), with
          # SHAPES_STEP set beside them (see #emit_start_shapes).
          #
          # In a game where a vibrato carries its swing on (Audio::Vibrato#carries), KEEPS_SWING is set
          # above the shapes on a row whose note leaves the swing where it was: a note whose vibrato
          # carries, a rest, and a note that holds still.
          WOBBLE_AT = SQUARE_ROW
          PAN_SHIFT = 16
          SHAPES_SHIFT = 18
          SHAPES_STEP = 1 << 8
          KEEPS_SWING = 1 << 27
          def note_word? = @wobbles || @pans || @shape_steps
          def console_row_bytes = note_word? ? SQUARE_ROW + 4 : SQUARE_ROW

          # ...and in a game where a wave note names a waveform of its own, a wave row has a word more
          # after those: where its note's waveform is in the score, its own or its part's (see
          # #emit_load_waveform). Only the wave lanes' rows grow.
          def wave_row_at = console_row_bytes

          # Where a console row's pitch value is (after its frame and its control value), its
          # eleven bits, and the most they can be.
          ROW_PITCH_AT = 6
          PITCH_BITS = 11
          PITCH_MOST = (1 << PITCH_BITS) - 1

          # The wave voice's channel number, and the noise voice's, in the console's own count.
          # There is one of each, so a lane's index is the channel rather than a number among
          # several.
          WAVE_CHANNEL = 3
          NOISE_CHANNEL = 4

          # The lanes the console plays itself, and how many of each a song may have.
          CONSOLE_LANES = { wave: WAVE_CHANNEL, noise: NOISE_CHANNEL }.freeze

          # One event on a recorded lane: [frame (u32), step (u32 — how fast to read the
          # recording, 0 for a rest), instrument (u16), loudness (u16)]. The instrument is a
          # number into the score's own table of recordings, so a part can change instrument
          # from one note to the next.
          RECORDED_ROW = 12
          # In the instrument's halfword, on a note that glides (`glides: true`): it bends the note
          # sounding to the row's step rather than striking, and the rest of the row is not read.
          GLIDES = 0x8000
          # ...and beside it, on a glide that names no volume of its own: the note keeps its loudness. The
          # row's loudness is its part's even so, for a music volume to scale the note to as the
          # interpreter's does (Reference::Player#record_note_volume).
          GLIDE_KEEPS_LOUDNESS = 0x4000

          # One entry in that table: where the recording is in the cartridge, how long it is, the
          # four numbers that shape a note on it (0 for a note that starts and stops dead), and
          # how far back a held note goes when it reaches the end (0 for one that runs out).
          #
          # The shape is here and not on the note, which is what makes it free: a note already
          # carries the number of the recording it plays, so two notes on the same recording
          # shaped differently are simply two entries and the note's own number picks between
          # them. Putting the four numbers on every note instead would have grown every recorded
          # lane of every tune by a third, whether it shaped anything or not.
          INSTRUMENT_SHIFT = 4
          INSTRUMENT_BYTES = 1 << INSTRUMENT_SHIFT
          INSTRUMENT_LENGTH = 4
          INSTRUMENT_ENVELOPE = 8
          INSTRUMENT_HELD_BY = 12

          # A frame no tune ever reaches. Each part ends in a row that waits for it, so a part
          # that has run out stays quiet until the tune comes round again.
          NEVER = 0xFFFF_FFFF

          # Where things sit in a tune's directory entry: its length, which lanes it uses, where
          # its loop table is (0 when it loops from its start), where its waveform is (0 when it
          # has no part on the wave voice), then each lane's first event.
          ENTRY_LANES_USED = 4
          ENTRY_LOOP = 8
          # What a tune that plays once has where its loop table would be: it does not come round
          # at all. Everything in the score starts on a whole word, so no table is ever at 1.
          ENTRY_PLAYS_ONCE = 1
          ENTRY_WAVE = 12
          ENTRY_STARTS = 16

          # A waveform, packed for wave RAM: eight halfwords the voice loops as one cycle.
          WAVE_HALFWORDS = 8
          WAVE_BYTES = WAVE_HALFWORDS * 2

          # Sound effects, played once over the tune.
          #
          # Each has a place in a table in memory: whether it is waiting to start (written by the
          # game), sounding, or neither; how far into it the player is; and each of its lanes' next
          # event. The player walks the table once a frame while any effect has something to do
          # (EFFECTS_BUSY), and an effect that is not sounding costs a load and a compare. The table
          # is in RANK ORDER, highest first (IR::Tunes.effects_by_rank), and the tune's parts are
          # played at their own rank's place among the effects — so whoever writes a voice first on
          # a frame keeps it, and a note never has to be written and then covered.
          #
          # An effect's lanes are the voices it shares with the tune: the two square voices, the wave
          # voice and the noise voice, whichever of them any effect uses. Who holds each such voice
          # is a rank in a variable of its own (IR::Tunes.song_rank), and a note is written only when
          # nobody holding the voice outranks it.
          #
          # Then one recorded lane for each part that plays a recording, as many as the most any
          # effect has. Those share the mixer's voices rather than one voice each, so who gives way
          # is the mixer's to decide, by the rank each voice's mark carries (Mixer.ranked_owner).
          #
          # In a game with groups (IR::Tunes.priority_of) two more states record what the game decided
          # when it asked: an effect stopped by another of its group is stopping, and one of a group
          # asked for again while it sounds is RESTARTING — its voices are let go before it starts.
          EFFECT_STATE = 0    # 0, EFFECT_ASKED, EFFECT_SOUNDING, EFFECT_STOPPING or EFFECT_RESTARTING
          EFFECT_FRAME = 4    # How far into the effect, in frames
          EFFECT_CURSORS = 8  # Each lane's next event, as a byte offset into the score
          EFFECT_ASKED = 1
          EFFECT_SOUNDING = 2
          EFFECT_STOPPING = 3
          EFFECT_RESTARTING = 4

          # Who each effect stops, for a game with groups: one entry a table place, in table order
          # — where its group's list starts in this same data, how many are in it, and its priority,
          # each a halfword, and a fourth left empty so an entry is a shift of its place — and then
          # each group's list of table places, a halfword each.
          SOUND_EFFECT_GROUPS = :__sound_effect_groups
          GROUP_ENTRY_SHIFT = 3
          GROUP_LIST = 0
          GROUP_COUNT = 2
          GROUP_PRIORITY = 4
          GROUP_MEMBER_BYTES = 2

          # An effect's entry in the score: its length in frames, its rank, and where each of its
          # lanes' events start — and in a game whose effects play the wave voice, where its
          # waveform is (see #effect_wave_at).
          EFFECT_LENGTH = 0
          EFFECT_RANK = 4
          EFFECT_STARTS = 8

          # Which waveform is in wave RAM, for a game whose effects play the wave voice: where it is
          # in the score, or 0 before any. There is room there for one waveform, and the tune and
          # an effect can each want theirs, so a note on the wave voice — not a rest — loads its own
          # first if this shows another is there (UPLOAD_WAVE), which is on the frames it changes
          # and no others. The tune's waveform waits in MUSIC_WAVE from the frame the tune starts,
          # rather than being loaded then over an effect that may hold the voice.
          WAVE_LOADED = :__wave_loaded
          MUSIC_WAVE = :__music_wave
          UPLOAD_WAVE = :__upload_wave

          # The registers a waveform is copied with: where it is, where it goes, the walk along it
          # and how many halfwords are left.
          WAVE_COPY_REGS = [7, 8, 9, 10].freeze

          # The routine the tick calls to play a run of the table (#emit_sound_effects_routine), and
          # the way into it that sets where the run stops.
          SOUND_EFFECTS = :__sound_effects
          SOUND_EFFECTS_TO = :__sound_effects_to
          # ...and the routine that run hands each effect with something to do this frame
          # (#emit_sound_effect_step_routine), kept in the cartridge.
          SOUND_EFFECT_STEP = :__sound_effect_step

          # The tune's rank, kept when it starts, for its parts to compare with a voice's holder.
          MUSIC_RANK = :__music_rank

          # Whether any effect has something to do: not 0 from the moment the game asks for one
          # until a frame's walk finds every effect quiet again. Most frames of most games sound
          # no effect at all, and on those the walk is skipped, rather than reading every
          # effect's place in the table to find each one quiet. The game writes it, with an
          # effect's state, while the screen's interrupt is held off, so the interrupt never sees
          # one written without the other; the interrupt clears it before it walks, and every
          # effect still sounding after its frame writes it again.
          EFFECTS_BUSY = :__effects_busy

          # The sound effects' timer, in a game whose effects are on one (IR::Tunes.effect_clock_step):
          # its count, 16 bits, and how many ticks the frame playing now has, which the walks of its
          # later ticks count down (#emit_later_ticks). Each side of the tune is walked twice
          # (#emit_effects_walk): what was asked for starts at once, and then every effect sounding
          # moves on the frame's tick. EFFECTS_MOVE_ON is nought while an effect sounding is left as it
          # is: the first walk, and the second on a frame with no tick.
          EFFECT_CLOCK = :__effect_clock
          EFFECT_TICKED = :__effect_ticked
          EFFECTS_MOVE_ON = :__effects_move_on

          # Where the effects' tempo is counted on a driver's own interrupt (IR::Tunes.effect_tempo_step),
          # the clock above is the interrupt's and EFFECT_TICKED the frame's interrupts. EFFECT_TEMPO is the
          # tempo's count, 16 bits; STARTED_MOVE_ON is not nought while an effect started this frame moves
          # on with the tick playing now, one not on the frame's first interrupt; and START_LINE is the
          # line the first walk's writes are due on, the first interrupt's (#emit_find_first_tick).
          EFFECT_TEMPO = :__effect_tempo
          STARTED_MOVE_ON = :__started_move_on
          START_LINE = :__effects_start_line
          # ...and where a song's start sets the count, or the effects count at the tune's tempo, what it adds
          # until it next comes round after a song's start, nought for the tempo (#emit_step_effect_tempo); and
          # the table of what it adds while each song plays, a word a song by its number, nought for none.
          TEMPO_NOW = :__effects_tempo_now
          TUNE_TEMPO_STEPS = :__tune_tempo_steps
          # ...and, on the tune's tempo, the number of the tune this frame plays, worked out before the tune's
          # switch, since here the clock moves on before it (#emit_tick_count_at_song_start).
          TUNE_NOW = :__effects_tune_now

          # Who holds the console voice numbered +channel+: a rank, or 0 for nobody.
          def self.voice_rank(channel) = :"__voice_rank_#{channel}"

          # The effects, highest rank first; which of the console's voices they use; and where
          # each is in the table. Nothing at all for a game with none.
          # +names+ is every effect the program's lists name (IR::Tunes.effects).
          def prepare_sound_effects(program, names)
            ranked = IR::Tunes.effects_by_rank(names.map { |name| @songs.fetch(name) })
            @effects = ranked.map(&:first)
            @effect_ranks = ranked.to_h
            @effect_lists = {}
            @effect_waves = false
            @effects_keep_voices = @effects.any? { |name| @songs.fetch(name).keeps_voices }
            @effect_tempo_step = @effect_count_at_song_start = @tune_tempo_steps = nil
            return @effect_clock_step = nil unless plays_sound_effects?

            # Read off the program only in a game with effects: a walk of the whole program each.
            # On a sound driver's timer the whole program wakes on it (DriverTimer), and none of
            # what counts a timer's ticks inside a frame is written.
            @effect_clock_step = nil
            return prepare_effect_table(program) if @driver_rate

            @effect_clock_step = IR::Tunes.effect_clock_step(program, program.described_console)
            @effect_tempo_step = @effect_clock_step && IR::Tunes.effect_tempo_step(program)
            @effect_count_at_song_start = @effect_tempo_step && IR::Tunes.effect_count_at_song_start(program)
            @tune_tempo_steps = @effect_tempo_step && IR::Tunes.tune_tempo_steps_by_name(program)
            prepare_effect_table(program)
          end

          def prepare_effect_table(program)
            slots = @effects.each_with_index.to_h
            program.walk.each do |node|
              @effect_lists[node.name] = node.effects.map { |name| slots.fetch(name) } if node.kind == :sound_effect_list
            end
            @effect_lanes = Audio.effect_lanes(@effects.map { |name| @songs.fetch(name) })
            @effect_waves = @effect_lanes.any? { |lane| lane.kind == :wave }
            if @effect_lanes.any? { |lane| lane.kind == :recorded }
              # The routine an effect's recorded note calls lives inside the screen's interrupt,
              # which is written before the routine the effects' notes are played from (see
              # #emit_sound_effect_step_routine) — so it is asked for here, not as that is written.
              @recorded_note_routines << START_RECORDED_NOTE
              @mixer.ranks_voices!(@effects.flat_map do |name|
                Array.new(IR::Tunes.recorded_parts(@songs.fetch(name))) do |lane|
                  [Mixer.ranked_owner(@effect_ranks.fetch(name), lane), [name, lane]]
                end
              end.to_h)
              @mixer.cuts_effect_notes! if IR::Tunes.effects_cut_notes?(program)
            end
            @effect_slot_bytes = Audio.effect_slot_bytes(@effect_lanes)
            @effect_table = @memory.alloc_roomy(@effects.size * @effect_slot_bytes, Memory::Purpose.framework("the sound effects' table"))
          end

          # The lanes the sound effects play on, given their song nodes: as many square lanes as
          # the effect with the most square parts, the wave and hiss lanes where any effect has a
          # part on them, and as many recorded lanes as the effect with the most recorded parts.
          def self.effect_lanes(effect_songs)
            squares = effect_songs.map { |song| IR::Tunes.parts_on(song, :square) }.max
            recorded = effect_songs.map { |song| IR::Tunes.recorded_parts(song) }.max
            lanes = MUSIC_CHANNELS.first(squares).map { |channel| Lane.new(:square, channel) }
            CONSOLE_LANES.each do |kind, channel|
              lanes << Lane.new(kind, channel) if effect_songs.any? { |song| IR::Tunes.parts_on(song, kind).positive? }
            end
            lanes + Array.new(recorded) { |lane| Lane.new(:recorded, lane) }
          end

          # An effect's place in the table, for +lanes+: a power of two, so a place is a shift of its number.
          def self.effect_slot_bytes(lanes) = 1 << (EFFECT_CURSORS + (4 * lanes.size) - 1).bit_length

          # The sound effects' song nodes, in the order the program declares them.
          def self.effect_songs(program)
            songs = program.walk.select { |node| node.kind == :song }.to_h { |node| [node.name, node] }
            IR::Tunes.effects(program).map { |name| songs.fetch(name) }
          end

          # How much of the roomy memory the sound effects' table will take, read off the program
          # before it is lowered, for the build's memory check (Roomy.reserved_by_build): an entry for
          # each effect, as #prepare_sound_effects claims it, or nought for a game with none. Given
          # the effects' song nodes (#effect_songs).
          def self.effect_table_bytes(songs)
            return 0 if songs.empty?

            Memory.whole_words(songs.size * effect_slot_bytes(effect_lanes(songs)))
          end

          # How much of the roomy memory the list of requests will take, for the same check: nought
          # for a game that plays no tune and no sound effect.
          def self.request_list_bytes(program, effect_songs)
            return SoundRequests::BYTES if effect_songs.any? || IR::Tunes.played_songs(program).any?

            0
          end

          # Whether a sound effect's recorded part ranks the mixer's voices (Mixer#ranks_voices!).
          def self.effects_rank_voices?(program) = effect_songs(program).any? { |song| IR::Tunes.recorded_parts(song).positive? }

          def effect_slots_blob(list) = :"__sound_effect_slots_#{list}"

          # Does an effect share the console voice this tune lane plays on? A recorded lane shares
          # the mixer instead, whose voices mark for themselves who holds them.
          def shared_lane?(lane) = plays_sound_effects? && lane.kind != :recorded && @effect_lanes.include?(lane)

          # A part with nothing in it, for a lane being silenced when a tune changes. Silence is
          # a rest, and a rest names no pitch — so a part's tone, its fade and its rattle are all
          # unread, and a part that sets nothing answers every one of them.
          SILENCE = Ractor.make_shareable(VBlank::Audio::Music::Part.new(events: []))

          # Number the tunes the program plays, pick the lanes they need, and keep the mixer
          # voices their recorded parts will use. A tune that is written but never played costs
          # nothing. The score itself waits for #register_audio_blobs, because a recorded note's step
          # depends on the rate the mixer settles on.
          #
          # The program is walked once for what this asks of it, and the songs it plays are worked
          # out once (IR::Tunes.played_songs and .playable_songs each walk it again, and the
          # questions below ask them a dozen times). A program that declares no song, and names
          # no list of songs or of effects, plays nothing: then neither is asked at all, and what
          # this sets is what any game with no tune gets.
          def prepare_music(program)
            asked = program.walk.select { |node| MUSIC_ASK_KINDS.include?(node.kind) || level_set?(node) }
            asked.each do |node|
              next unless node.kind == :play_song

              @songs.key?(node.name) || raise(LoweringError, "play_song for undefined song #{node.name.inspect}")
            end
            plays_nothing = @songs.empty? && asked.none? { |node| SONG_LIST_KINDS.include?(node.kind) }
            played = plays_nothing ? [] : IR::Tunes.played_songs(program)
            playable = plays_nothing ? [] : IR::Tunes.playable_songs(program)
            plays_nothing ? clear_song_numbers : assign_song_numbers!(program)
            @recorded_note_routines.clear
            @counts_stops = asked.any? { |node| node.kind == :stop_music }
            # ...and one that never holds its music checks for it nowhere (see #emit_hold_music).
            @holds_music = asked.any? { |node| node.kind == :hold_music }
            @starts_songs_here = asked.any? { |node| %i[play_song play_from_list].include?(node.kind) && node.at_call }
            @starts_effects_here = asked.any? { |node| node.kind == :play_sound_effect && node.at_call }
            # A game that never moves the music volume plays every note exactly as it was written,
            # and none of the working-out for one is emitted.
            @scales = asked.any? { |node| level_set?(node) }
            # ...and one whose square notes never fade, swell or slide by themselves holds every one
            # of them for it (IR::Tunes.changes_by_itself?), with no test of each.
            @fades = played.any? do |song|
              song.voices.any? { |part| part.events.any? { |event| IR::Tunes.changes_by_itself?(part, event) } }
            end
            # ...and one where no note slides its pitch, a song's or a sound effect's, writes nothing
            # but 0 to the first square voice's slide (see #emit_slide).
            # ...and one where no note wobbles keeps its rows at their size and steps nothing (see
            # #emit_step_wobbles).
            @wobbles = playable.any? do |song|
              song.voices.any? { |part| part.events.any? { |event| VBlank::Audio::Vibrato.moves?(IR::Tunes.said_vibrato(part, event)) } }
            end
            # ...and one where a vibrato carries its swing on marks in each row whether the note keeps
            # the swing (KEEPS_SWING; see #emit_start_wobble).
            @carries = @wobbles && playable.any? do |song|
              song.voices.any? { |part| part.events.any? { |event| IR::Tunes.said_vibrato(part, event)&.carries } }
            end
            # ...and one where every note plays from both speakers never writes which (see
            # #emit_set_speakers).
            @pans = playable.any? do |song|
              song.voices.any? { |part| part.events.any? { |event| IR::Tunes.note_side(part, event) } }
            end
            # ...and one where no square note steps its shapes steps none (see #emit_step_shapes).
            @shape_steps = playable.any? do |song|
              song.voices.any? { |part| part.events.any? { |event| IR::Tunes.said_duty(part, event)&.steps? } }
            end
            @slides = playable.any? do |song|
              song.voices.any? { |part| part.events.any? { |event| VBlank::Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event)) } }
            end
            # ...and one where no note swells up from volume 0 holds a voice by its volume alone (see
            # #emit_take_voice).
            @swells_from_nothing = playable.any? do |song|
              song.voices.any? do |part|
                part.events.any? do |event|
                  IR::Tunes.said_fade(part, event)&.swells_by_itself? && (event[3] || part.volume).zero?
                end
              end
            end
            # ...and one that moves the music volume with no song's note that swells by itself
            # holds none under it (see #emit_step_swells).
            @swells = @scales && !plays_nothing ? IR::Tunes.swelling_voice_kinds(program) : []
            @loops = played.any? { |song| IR::Tunes.loop_frame(song).positive? }
            # A game whose every tune comes round emits nothing for one that ends.
            @any_plays_once = played.any? { |song| IR::Tunes.plays_once?(song) }
            recorded = plays_nothing ? 0 : IR::Tunes.most_recorded_parts(program)
            if recorded > VBlank::Audio::Sound::MIXER_VOICES # refused before this by Guardrails::Checks::SongTooManyParts
              raise LoweringError, "a song has #{recorded} recorded parts, and the mixer has #{VBlank::Audio::Sound::MIXER_VOICES} voices"
            end

            # The wave and noise lanes are added only for a game that has a part on them, so a
            # game that uses neither emits nothing for them at all.
            console = CONSOLE_LANES.select { |kind, _| played.any? { |song| IR::Tunes.parts_on(song, kind).positive? } }
            @lanes = MUSIC_CHANNELS.map { |channel| Lane.new(:square, channel) } +
                     Array.new(recorded) { |lane| Lane.new(:recorded, lane) } +
                     console.map { |kind, channel| Lane.new(kind, channel) }
            @waves = console.key?(:wave)
            # A game where a wave note names a waveform of its own keeps where it is on each wave row,
            # and each note puts its waveform in as it starts (see WAVE_LOADED).
            @note_waves = IR::Tunes.notes_name_waves?(playable)
            prepare_driver_facts(program)
            prepare_sound_effects(program, plays_nothing ? [] : IR::Tunes.effects(program))
            prepare_requests
            # One directory entry: the tune's length in frames, which lanes it uses, where it
            # loops from, and where each lane's events start — and, in a game with sound effects,
            # the tune's rank — rounded up to a power of two, so finding a tune's entry is a shift
            # of its number rather than a multiply.
            @entry_rank = ENTRY_STARTS + (4 * @lanes.size)
            @entry_shift = (@entry_rank + (plays_sound_effects? ? 4 : 0) - 1).bit_length
            @mixer.songs_have_recorded_parts! if recorded.positive?
            @mixer.music_follows_level! if recorded.positive? && @scales
            # A game whose recorded notes glide (`glides: true`) marks each such row and finds the
            # voice its part's note sounds on, to bend it (#emit_glide); any other game emits none of it.
            @glides = (recorded.positive? || Array(@effect_lanes).any? { |lane| lane.kind == :recorded }) &&
                      IR::Backends::SongTable.glides?(program)
            @mixer.music_glides! if @glides
          end

          # What a game whose sound driver names a timer says about how its program wakes, read off
          # the program before the player is prepared.
          DriverFacts = Data.define(:song_steps, :effect_step, :on_song_tempo, :count_at_song_start,
                                    :starts_on_tick, :silent_stops_ticks, :keeps_last_request) do
            # Can a wake make more than one tick due? Only a tempo faster than the wakes can, and a
            # game with none keeps the one walk a wake and pays nothing for the loop
            # (#emit_wake_ticks).
            def multiple_ticks_per_wake?
              effect_step > IR::Tunes::CLOCK_MODULUS ||
                song_steps.each_value.any? do |stretches|
                  stretches.any? { |_, step| step > IR::Tunes::CLOCK_MODULUS }
                end
            end
          end

          def prepare_driver_facts(program)
            @driver = @driver_facts = @driver_program = nil
            @driver_rate = @songs.each_value.find(&:interrupt_rate)&.interrupt_rate
            return unless @driver_rate

            songs = program.walk.select { |node| node.kind == :song }.to_h { |node| [node.name, node] }
            steps = @song_numbers.to_h { |name, number| [number, IR::Tunes.song_wake_steps(songs.fetch(name), @driver_rate)] }
            @driver_program = program
            @driver_facts = DriverFacts.new(
              song_steps: steps, effect_step: IR::Tunes.effect_tempo_step(program) || IR::Tunes::CLOCK_MODULUS,
              on_song_tempo: IR::Tunes.effects_on_tune_tempo?(program),
              count_at_song_start: IR::Tunes.effect_count_at_song_start(program),
              starts_on_tick: IR::Tunes.effects_start_on_tick?(program),
              silent_stops_ticks: IR::Tunes.silent_music_stops_ticks?(program),
              keeps_last_request: IR::Tunes.keeps_last_request?(program)
            )
          end

          # Give a game whose sound driver names a timer its clock: a hardware timer nothing else
          # has (DriverTimer, which raises the wakes), asked for once the game's own timers and the
          # mixer's have theirs. Where every wake falls on a blank no timer is claimed, and the
          # blank plays them (DriverBlankClock). A handler of the game's on a timer lets the
          # screen's interrupt and the clock's in while it runs (GBA#emit_nested_timer_handler),
          # so it needs no timer of its own to count frames. Where none is left, the clock is the
          # display's line match (DriverLineClock). +mixes+ answers whether the mix of recordings
          # shares it, and +splits_blank+ whether the blank's work waits for a wake due on it.
          def prepare_driver_clock(timers:, mixes:, splits_blank:)
            return unless @driver_facts && needs_sound_player?

            parts = { program: @driver_program, emitter: @emitter, primitives: @primitives, placement: @placement,
                      splits_blank: splits_blank }
            if DriverBlankClock.covers?(@driver_program)
              @driver = DriverBlankClock.new(program: @driver_program, emitter: @emitter,
                                             primitives: @primitives)
            elsif timers.spare_count >= 1
              @driver = DriverTimer.new(timer: timers.claim_spare, **parts)
            else
              @driver = DriverLineClock.new(mixes: mixes, **parts)
            end
            @requests.clock = @driver
          end

          # The statements that make the game's own sound (Reference#exec_beep and the others).
          OWN_SOUND_KINDS = %i[beep noise wave stop_wave].freeze

          # A game on a driver's timer holds its own sounds to the end of the pass (OwnSounds). One
          # with no timer writes them where it makes them, and so does one that never waits for a
          # blank, which has no blank to strike them at.
          def prepare_own_sounds(program, blanks:)
            held = @driver && blanks && program.walk.any? { |node| OWN_SOUND_KINDS.include?(node.kind) }
            @own_sounds = (OwnSounds.new(emitter: @emitter, primitives: @primitives, placement: @placement,
                                         handlers_wait: -> { @boundary_calls.handlers_wait? }) if held)
          end

          def emit_own_sound_interrupt_routine = @own_sounds&.emit_interrupt_routine

          attr_reader :driver

          def driver_on_line_match? = @driver.is_a?(DriverLineClock)
          def driver_on_timer? = !@driver.nil? && !driver_on_line_match? && !driver_on_blank?
          def driver_on_blank? = @driver.is_a?(DriverBlankClock)

          def emit_driver_timer_interrupt = @driver.emit_interrupt(wake: -> { emit_driver_wake })

          def emit_driver_line_match(mix:, rest:, waits_for_gap:)
            @driver.emit_interrupt(wake: -> { emit_driver_wake }, mix: mix, rest: rest, waits_for_gap: waits_for_gap)
          end

          # The list the game's requests wait in, for a game that plays anything (SoundRequests).
          def prepare_requests
            @requests = nil
            return unless needs_sound_player?

            ask = method_of_effect_requests
            @requests = SoundRequests.new(emitter: @emitter, primitives: @primitives, placement: @placement,
                                          memory: @memory, scales: @scales,
                                          keeps_last: @driver_facts&.keeps_last_request || false, &ask)
          end

          def method_of_effect_requests
            return unless plays_sound_effects?

            -> { emit_act_on_effect_request }
          end

          # What a game with a sound program does besides playing: its requests' routines, kept in
          # the cartridge, the variables set as it starts, a pass's requests published, and the
          # published ones picked up in the screen's interrupt.
          def emit_request_routines
            @requests&.emit_routines(asked_in_waiting_handlers: counts_waiting_handlers?)
            @own_sounds&.emit_routines(starts_here: @starts_songs_here || @starts_effects_here)
            @driver&.emit_routines
          end

          def emit_request_setup
            emit_game_waiting(0)
            emit_waiting_handlers_under_way(0) if counts_waiting_handlers?
            emit_loop_begun_is(0)
            @requests&.emit_setup
            @own_sounds&.emit_setup
            @driver&.emit_setup
            emit_setup_kept_step
            emit_setup_shape_count
          end

          # The sound program's part of the screen's interrupt: the program's frame on the blank
          # clock; on a driver whose wakes fall on blanks, the wakes due on this one; and on a
          # driver's timer only the blank counted.
          def emit_sound_blank
            emit_publish_while_waiting
            return emit_driver_blank if @driver

            emit_pick_up_requests
            emit_music_tick
          end
          # The game's wait has come back.
          def emit_sound_pass_begun = emit_game_waiting(0)

          # The blank on a driver's clock. Where every wake falls on a blank none can be left
          # over from before it, so the game's own sounds are struck and the wakes played after.
          private def emit_driver_blank
            if driver_on_blank?
              @own_sounds&.emit_strike_published # before the wake due on this blank
              @driver.emit_blank { emit_driver_wake }
            else
              @driver.emit_blank
              @own_sounds&.emit_strike_at_blank(@driver) # before the blank's mix and its wake hear the voices
            end
          end

          def emit_own_sounds_after_wake = (@own_sounds&.emit_strike_after_wake unless driver_on_blank?)

          # A game that stops in the middle of a pass ends it there for its own sounds, as a halt
          # does: they are struck at the next blank.
          def emit_own_sounds_pass_ended = @own_sounds&.emit_publish

          # How many timers' handlers that wait are under way: while one is, what the game asks of
          # the sound is asked from the blank just gone, as the interpreter runs such a handler
          # before the pass its blank starts. Zeroed round an interrupt's handler, whose asks are
          # held for its pass's end, whatever it has interrupted.
          IN_WAITING_HANDLER = :__sound_in_waiting_handler

          # The block, which runs a timer's handler in its interrupt.
          def emit_interrupt_handler_run
            return yield unless counts_waiting_handlers?

            @primitives.load_var(ACC, IN_WAITING_HANDLER)
            @emitter.emit(ASM.push(ACC))
            emit_waiting_handlers_under_way(0)
            yield
            @emitter.emit(ASM.pop(ACC))
            @primitives.store_var(ACC, IN_WAITING_HANDLER)
          end

          # The block, which runs the timers' handlers that wait, marked where it runs (GBA::WakeMoments).
          def emit_waiting_handlers_run
            return yield unless counts_waiting_handlers?

            emit_count_waiting_handlers(1)
            @emitter.mark(:waiting_handlers)
            yield
            @emitter.mark(:waiting_handlers_returns)
            emit_count_waiting_handlers(-1)
          end

          # Does the game keep IN_WAITING_HANDLER: a handler of its waits, and something it can ask
          # for is held for a pass's end. The old sound's requests are not: its clock has no way to
          # hear one from a blank already gone.
          private def counts_waiting_handlers?
            (@own_sounds || (@requests && @driver)) && @boundary_calls.handlers_wait?
          end

          private def emit_waiting_handlers_under_way(number)
            @emitter.emit(ASM.load_immediate(ACC, number))
            @primitives.store_var(ACC, IN_WAITING_HANDLER)
          end

          private def emit_count_waiting_handlers(change)
            @primitives.load_var(ACC, IN_WAITING_HANDLER)
            @emitter.emit(change.positive? ? ASM.add_imm(ACC, ACC, change) : ASM.sub_imm(ACC, ACC, -change))
            @primitives.store_var(ACC, IN_WAITING_HANDLER)
          end

          # The pass is over, and what it asked of the sound may be picked up: written where the
          # game waits, ahead of the sleep.
          def emit_requests_published
            emit_publish_asked
            emit_game_waiting(1)
          end

          # The game stops: what it asked for is published, and nothing a handler asks after is.
          def emit_requests_published_at_stop
            emit_publish_asked
            emit_game_waiting(0)
          end

          # A game with a timer's handler can ask for sounds while it sleeps; no other can.
          def prepare_sleep_publishing(program)
            @handlers_run_in_sleep = IR::Nodes::OnTimer.of(program).any?
            return unless @requests && driver_on_blank?

            @requests.stamps = @handlers_run_in_sleep || IR::Tunes.requests_at_rows?(program)
          end

          # 1 while the game sleeps at the end of a pass. A timer's handler runs through the sleep,
          # and what it asks then is part of that pass, so the blank that ends it publishes it too.
          GAME_WAITING = :__sound_game_waiting
          private_constant :GAME_WAITING

          private def emit_publish_asked
            @requests&.emit_pass_ended
            @own_sounds&.emit_publish
          end

          private def emit_publish_while_waiting
            return unless publishes_in_sleep?

            awake = @emitter.gensym
            @primitives.load_var(ACC, GAME_WAITING)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, awake, cond: :eq)
            emit_publish_asked
            @emitter.place_label(awake)
          end

          private def publishes_in_sleep? = @handlers_run_in_sleep && (@requests || @own_sounds)

          private def emit_game_waiting(waiting)
            return unless publishes_in_sleep?

            @emitter.emit(ASM.load_immediate(ACC, waiting))
            @primitives.store_var(ACC, GAME_WAITING)
          end
          def emit_pick_up_requests = @requests&.emit_pick_up_published

          # What #prepare_music reads off the program in its one walk: what plays a tune or an
          # effect, stops or holds the music, and the lists that name songs or effects.
          MUSIC_ASK_KINDS = %i[play_song play_from_list play_sound_effect stop_music hold_music
                               song_list sound_effect_list].to_set.freeze

          # The kinds that name a song by its name, so a game with one plays something, or is
          # refused for naming a song it does not have.
          SONG_LIST_KINDS = %i[play_from_list song_list sound_effect_list].freeze

          # Does +node+ set the music volume?
          def level_set?(node) = node.kind == :set && node.var == IR::Tunes::LEVEL

          # A game that plays nothing numbers no tune (see #assign_song_numbers!).
          def clear_song_numbers
            @song_numbers = {}
            @list_bases = {}
            @list_sizes = {}
          end

          # Put every tune the program plays in the cartridge, as one score.
          def register_audio_blobs
            @emitter.data_blobs[MUSIC_SCORE] = score_blob if needs_sound_player?
            @emitter.data_blobs[MUSIC_WAVE_LEVELS] = wave_levels_blob if needs_sound_player? && @scales && @waves
            @effect_lists.each { |name, slots| @emitter.data_blobs[effect_slots_blob(name)] = slots.pack("v*") }
            @emitter.data_blobs[TUNE_TEMPO_STEPS] = tune_tempo_steps_blob if @tune_tempo_steps
            @emitter.data_blobs[SOUND_EFFECT_GROUPS] = groups_blob if grouped?
          end

          # Does any sound effect belong to a group?
          def grouped? = plays_sound_effects? && @effects.any? { |name| group_of(name) }

          # The group of the sound effect named +name+, or nil.
          def group_of(name) = @songs.fetch(name).group

          # See SOUND_EFFECT_GROUPS.
          def groups_blob
            groups = @effects.each_index.group_by { |slot| group_of(@effects[slot]) }
            groups.delete(nil)
            starts = {}
            at = @effects.size << GROUP_ENTRY_SHIFT
            groups.each do |group, members|
              starts[group] = at
              at += members.size * GROUP_MEMBER_BYTES
            end
            entries = @effects.map do |name|
              group = group_of(name)
              count = group ? groups.fetch(group).size : 0
              priority = IR::Tunes.priority_of(@effect_ranks.fetch(name))
              [starts.fetch(group, 0), count, priority, 0].pack("vvvv")
            end
            entries.join + groups.values.map { |members| members.pack("v*") }.join
          end

          # Does the program play any tune or sound effect (so the player goes in the screen's
          # interrupt)?
          def needs_sound_player? = !@song_numbers.empty? || plays_sound_effects?

          def plays_sound_effects? = !@effects.empty?

          # Start sound effect +which+ of a list: a request added to the list the sound program
          # picks up (SoundRequests), naming the effect's place in the table. Asked for while it
          # sounds, the player starts it again.
          #
          # The table is in rank order, not the list's (see #prepare_sound_effects), so a number
          # the game works out is turned into a place in the table by a small table of its own,
          # and one naming no effect in the list plays nothing.
          def emit_play_sound_effect(node)
            slots = @effect_lists.fetch(node.name)
            fixed = @primitives.const_int(node.which)
            if fixed
              return unless fixed.between?(0, slots.size - 1)

              @requests.emit_send_at(SoundRequests::EFFECT, slots[fixed], node.sent_after_rows)
              return unless node.at_call

              return emit_start_at_call do
                emit_drain_to_start_here
                @emitter.emit(ASM.load_immediate(ACC, @effect_table + (slots[fixed] * @effect_slot_bytes)))
                emit_call_start_effect_here
              end
            end

            none = @emitter.gensym
            @lowering.value(node.which)                       # ACC = which
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :lt)
            @emitter.emit(ASM.load_immediate(TMP, slots.size))
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, none, cond: :ge)     # past the last effect
            @emitter.emit_load_data_address(TMP, effect_slots_blob(node.name))
            @emitter.emit(ASM.lsl_imm(ACC, ACC, 1))
            @emitter.emit(ASM.add_reg(TMP, TMP, ACC))
            @emitter.emit(ASM.load_halfword(ACC, TMP))        # its place in the table
            @emitter.emit(ASM.push(ACC)) if node.at_call
            @requests.emit_send_worked_out_at(SoundRequests::EFFECT, node.sent_after_rows)
            if node.at_call
              @emitter.emit(ASM.pop(ACC))
              emit_start_at_call do
                @emitter.emit(ASM.push(ACC))
                emit_drain_to_start_here
                @emitter.emit(ASM.pop(ACC))
                emit_effect_slot_address(ACC, ACC, table: TMP)
                emit_call_start_effect_here
              end
            end
            @emitter.place_label(none)
          end

          # A request for the effect whose place in the table is in r1, acted on: its state and
          # EFFECTS_BUSY, for the player's next walk. In a game with groups its group is decided
          # here, against what is asked for and sounding as the request is picked up.
          def emit_act_on_effect_request
            return emit_ask_in_group if grouped?

            emit_effect_slot_address(TMP, TMP, table: ADDR)
            @emitter.emit(ASM.load_immediate(ACC, EFFECT_ASKED))
            @emitter.emit(ASM.str_offset(ACC, TMP, EFFECT_STATE))
            @primitives.store_var(ACC, EFFECTS_BUSY)
          end

          # On a driver the blank wakes, 1 from the game loop's start. The driver's clock starts
          # as the loop's first pass ends, so a sound started before the loop would be moved on by
          # no wake until then. One asked there waits for the first wake, as one with no
          # `now:` does.
          LOOP_BEGUN = :__sound_loop_begun

          def emit_loop_begun = emit_loop_begun_is(1)

          private def emit_loop_begun_is(value)
            return unless calls_wait_for_loop?

            @emitter.emit(ASM.load_immediate(ACC, value))
            @primitives.store_var(ACC, LOOP_BEGUN)
          end

          private def calls_wait_for_loop? = driver_on_blank? && (@starts_songs_here || @starts_effects_here)

          # The block's start of a sound at its call. On a driver the blank wakes it is passed over
          # before the game loop, and the blank's interrupt is held off until the sound has
          # started: a wake between the drain and the start would pick the sound up itself and
          # move it on a wake late. Uses TMP and ADDR.
          private def emit_start_at_call
            return yield unless calls_wait_for_loop?

            before = @emitter.gensym
            @primitives.load_var(TMP, LOOP_BEGUN)
            @emitter.emit(ASM.cmp_imm(TMP, 0))
            @emitter.emit_branch(:bcond, before, cond: :eq)
            @requests.emit_with_interrupts_held_off { yield }
            @emitter.place_label(before)
          end

          # Everything the pass asked of its sound so far, acted on where the game starts a sound
          # (`now: true`). On a driver's clock the game's own sounds are held for the
          # pass's end (OwnSounds), so those asked before the call are struck first.
          def emit_drain_to_start_here
            @own_sounds&.emit_strike_asked
            @requests.emit_drain_to_start_here
          end

          # Is any sound effect asked for `now: true` (START_EFFECT_HERE)?
          def starts_effects_here? = @starts_effects_here

          # The routine an effect asked for `now: true` calls, emitted beside the screen's
          # interrupt; the address of its place in the table in ACC.
          START_EFFECT_HERE = :__start_effect_here

          def emit_call_start_effect_here = @placement.emit_call_irq_routine(START_EFFECT_HERE)

          # Each routine some recorded part called to start a note (see #emit_recorded_note),
          # emitted once inside the screen's interrupt, after everything that calls them.
          def emit_called_recorded_note_routines
            @recorded_note_routines.each { |routine| emit_start_recorded_note_routine(routine) }
          end

          # Start an effect where the game asks for it, rather than in the next frame's interrupt:
          # the table walked as a frame walks it, in rank order, playing only the effect asked for
          # — from its first frame, so the next frame's interrupt plays its second — and every
          # effect a group is cutting off, which lets go of its voices before an effect it outranks
          # can ask for them. Nothing sounding is moved on, since it had this frame already, and
          # the tune is not touched. Each of those effects is a run of the table one place long
          # (#emit_sound_effects_routine), which hands back the next place.
          #
          # Nothing at all unless the effect is still waiting to start. One a group decided not to
          # play is not, and neither is one the screen's interrupt started in the moment between
          # the game asking and this holding it off — which has had its first frame already, and
          # would otherwise have its second here.
          def emit_start_effect_here_routine
            e = @emitter
            asked = 6
            walk = e.gensym
            run = e.gensym
            out = e.gensym
            emit_routine_called_by_game(START_EFFECT_HERE) do
              e.emit(ASM.mov_reg(asked, ACC))
              e.emit(ASM.ldr_offset(ACC, asked, EFFECT_STATE))
              waiting = e.gensym
              e.emit(ASM.cmp_imm(ACC, EFFECT_ASKED))
              e.emit_branch(:bcond, waiting, cond: :eq)
              if grouped?
                e.emit(ASM.cmp_imm(ACC, EFFECT_RESTARTING))
                e.emit_branch(:bcond, waiting, cond: :eq)
              end
              e.emit_branch(:b, out)
              e.place_label(waiting)
              emit_count_call_as_effect_tick
              e.emit_load_data_address(2, MUSIC_SCORE)
              e.emit(ASM.load_immediate(EFFECT_OUTRANKS, 0))
              emit_point_at_first_effect
              e.place_label(walk)
              e.emit(ASM.load_immediate(ACC, effect_table_end))
              e.emit(ASM.cmp_reg(EFFECT_SLOT, ACC))
              e.emit_branch(:bcond, out, cond: :hs)
              e.emit(ASM.cmp_reg(EFFECT_SLOT, asked))
              e.emit_branch(:bcond, run, cond: :eq)
              if grouped?
                e.emit(ASM.ldr_offset(ACC, EFFECT_SLOT, EFFECT_STATE))
                e.emit(ASM.cmp_imm(ACC, EFFECT_STOPPING))
                e.emit_branch(:bcond, run, cond: :eq)
              end
              e.emit(ASM.add_imm(EFFECT_SLOT, EFFECT_SLOT, @effect_slot_bytes))
              e.emit(ASM.add_imm(EFFECT_ENTRY, EFFECT_ENTRY, effect_entry_bytes))
              e.emit_branch(:b, walk)
              e.place_label(run)
              e.emit(ASM.add_imm(EFFECTS_END, EFFECT_SLOT, @effect_slot_bytes))
              e.emit_branch(:bl, SOUND_EFFECTS_TO)
              e.emit_branch(:b, walk)
              e.place_label(out)
            end
          end

          # A driver whose effects start on a tick of theirs holds one asked for until a wake that
          # is one (#emit_skip_effect_until_its_wake). The call starts it all the same, so it
          # counts as that tick here; the next wake counts its own.
          def emit_count_call_as_effect_tick
            return unless @driver && @driver_facts.starts_on_tick

            @emitter.emit(ASM.load_immediate(ACC, 1))
            @primitives.store_var(ACC, DriverTimer::EFFECT_TICK)
          end

          # What a routine the game's own code calls gives back: everything the game may hold
          # across a statement. r0-r3 and r12 are every statement's own, as they are across any
          # call.
          GAME_CALL_KEEPS = [4, 5, 6, 7, 8, 9, 10, 11, 14].freeze

          # A routine beside the player that the game calls, at +label+, whose body the block emits:
          # the game's registers kept, and the screen's interrupt held off throughout so it never
          # sees the player half changed. The interrupts' master switch is kept on the stack rather
          # than in a register, since every low register is the player's in the body. ACC still
          # holds what the game handed over when the body starts.
          def emit_routine_called_by_game(label)
            e = @emitter
            e.place_label(label)
            e.mark(:here)
            e.emit(ASM.push(*GAME_CALL_KEEPS))
            e.emit(ASM.load_immediate(TMP, REG_IME))
            e.emit(ASM.load_halfword(ADDR, TMP))
            e.emit(ASM.push(ADDR))
            e.emit(ASM.load_immediate(ADDR, 0))
            e.emit(ASM.store_halfword(ADDR, TMP))
            yield
            e.emit(ASM.pop(ACC))
            e.emit(ASM.load_immediate(TMP, REG_IME))
            e.emit(ASM.store_halfword(ACC, TMP))
            e.emit(ASM.pop(*GAME_CALL_KEEPS))
            e.mark(:here_returns)
            e.emit(ASM.return)
          end

          # The registers the ask in a group works in. The place asked for is handed over in
          # ASK_PLACE; the rest are kept on the stack and given back, except ACC and TMP, which
          # every statement may use, and r3, where the interrupts' master switch waits.
          ASK_LIST = 0     # The group's list, walked
          ASK_LEFT = 1     # How many of it are left
          ASK_PLACE = 2    # The place in the table asked for
          ASK_BLOB = 4     # The groups' data
          ASK_PRIORITY = 5 # The priority of the effect asked for
          ASK_TABLE = 6    # The table's start
          ASK_MEMBER = 7   # The place of the one of the group being looked at
          ASK_STATE = 8    # That one's state
          ASK_KEEPS = [ASK_BLOB, ASK_PRIORITY, ASK_TABLE, ASK_MEMBER, ASK_STATE].freeze

          # Ask for the effect at the place in r1, deciding its group as the request is picked up
          # (IR::Tunes.priority_of). Each of the group is looked at in turn:
          #
          #   * none of them sounding or asked for: this one is asked for;
          #   * this one itself: asked for again while it sounds, it is restarting; already asked
          #     for, it stays so;
          #   * another: of higher priority than this one, this one is not played; otherwise that one
          #     is stopping and this one is asked for, or RESTARTING if it was itself stopping, since
          #     then it still holds voices to let go of.
          #
          # A group has one sounding or asked for at most, which is what lets the walk stop at the
          # first it finds. An effect in no group has an empty list, and is simply asked for.
          def emit_ask_in_group
            e = @emitter
            found = e.gensym
            ask = e.gensym
            done = e.gensym
            e.emit(ASM.mov_reg(ASK_PLACE, TMP))
            e.emit(ASM.push(*ASK_KEEPS))
            emit_load_group_entry(ask)
            emit_find_in_group(found)
            e.emit_branch(:b, ask)                                    # none of them: ask
            e.place_label(found)
            emit_resolve_group_conflict(done)
            e.place_label(ask)
            emit_effect_slot_address(ADDR, ASK_PLACE)
            e.emit(ASM.ldr_offset(ASK_STATE, ADDR, EFFECT_STATE))
            e.emit(ASM.cmp_imm(ASK_STATE, EFFECT_STOPPING))
            e.emit(ASM.mov_imm_cond(:eq, ASK_STATE, EFFECT_RESTARTING))
            e.emit(ASM.mov_imm_cond(:ne, ASK_STATE, EFFECT_ASKED))
            e.emit(ASM.str_offset(ASK_STATE, ADDR, EFFECT_STATE))
            e.place_label(done)
            # Every way here may have written a state, and one that wrote none costs a walk.
            e.emit(ASM.load_immediate(ASK_STATE, EFFECT_ASKED))
            @primitives.store_var(ASK_STATE, EFFECTS_BUSY)
            e.emit(ASM.pop(*ASK_KEEPS))
          end

          # The asked-for effect's entry: its group's list and how many are in it, and its priority —
          # and on to +ask+ when it has no group.
          def emit_load_group_entry(ask)
            e = @emitter
            e.emit_load_data_address(ASK_BLOB, SOUND_EFFECT_GROUPS)
            e.emit(ASM.lsl_imm(ADDR, ASK_PLACE, GROUP_ENTRY_SHIFT))
            e.emit(ASM.add_reg(ADDR, ASK_BLOB, ADDR))
            e.emit(ASM.load_halfword_offset(ASK_LIST, ADDR, GROUP_LIST))
            e.emit(ASM.add_reg(ASK_LIST, ASK_BLOB, ASK_LIST))
            e.emit(ASM.load_halfword_offset(ASK_LEFT, ADDR, GROUP_COUNT))
            e.emit(ASM.load_halfword_offset(ASK_PRIORITY, ADDR, GROUP_PRIORITY))
            e.emit(ASM.load_immediate(ASK_TABLE, @effect_table))
            e.emit(ASM.cmp_imm(ASK_LEFT, 0))
            e.emit_branch(:bcond, ask, cond: :eq)
          end

          # Walk the group for the one sounding or asked for, and on to +found+ with its place in
          # ASK_MEMBER, its address in ADDR and its state in ASK_STATE. Falls through when none is.
          def emit_find_in_group(found)
            e = @emitter
            scan = e.gensym
            e.place_label(scan)
            e.emit(ASM.load_halfword(ASK_MEMBER, ASK_LIST))
            e.emit(ASM.add_imm(ASK_LIST, ASK_LIST, GROUP_MEMBER_BYTES))
            emit_effect_slot_address(ADDR, ASK_MEMBER)
            e.emit(ASM.ldr_offset(ASK_STATE, ADDR, EFFECT_STATE))
            [EFFECT_ASKED, EFFECT_SOUNDING, EFFECT_RESTARTING].each do |current|
              e.emit(ASM.cmp_imm(ASK_STATE, current))
              e.emit_branch(:bcond, found, cond: :eq)
            end
            e.emit(ASM.subs_imm(ASK_LEFT, ASK_LEFT, 1))
            e.emit_branch(:bcond, scan, cond: :ne)
          end

          # The group's one is found. Itself, it restarts if it is sounding and is left as it is
          # otherwise; another, it is stopping unless it outranks the one asked for, and then this
          # one is not played. Both of those go on to +done+; stopping the other falls through, to
          # ask for this one.
          def emit_resolve_group_conflict(done)
            e = @emitter
            other = e.gensym
            e.emit(ASM.cmp_reg(ASK_MEMBER, ASK_PLACE))
            e.emit_branch(:bcond, other, cond: :ne)
            e.emit(ASM.cmp_imm(ASK_STATE, EFFECT_SOUNDING))
            e.emit_branch(:bcond, done, cond: :ne)
            e.emit(ASM.load_immediate(ASK_STATE, EFFECT_RESTARTING))
            e.emit(ASM.str_offset(ASK_STATE, ADDR, EFFECT_STATE))
            e.emit_branch(:b, done)

            e.place_label(other)
            e.emit(ASM.lsl_imm(ASK_STATE, ASK_MEMBER, GROUP_ENTRY_SHIFT))
            e.emit(ASM.add_reg(ASK_STATE, ASK_BLOB, ASK_STATE))
            e.emit(ASM.load_halfword_offset(ASK_STATE, ASK_STATE, GROUP_PRIORITY))
            e.emit(ASM.cmp_reg(ASK_PRIORITY, ASK_STATE))
            e.emit_branch(:bcond, done, cond: :lo)                      # it outranks this one
            e.emit(ASM.load_immediate(ASK_STATE, EFFECT_STOPPING))
            e.emit(ASM.str_offset(ASK_STATE, ADDR, EFFECT_STATE))
          end

          # +reg+ = the address of the table place whose number is in +number+ (the table's start
          # in ASK_TABLE, or with +table+ given, loaded into that register first).
          def emit_effect_slot_address(reg, number, table: nil)
            @emitter.emit(ASM.load_immediate(table, @effect_table)) if table
            @emitter.emit(ASM.lsl_imm(reg, number, @effect_slot_bytes.bit_length - 1))
            @emitter.emit(ASM.add_reg(reg, table || ASK_TABLE, reg))
          end

          # Name the tune playing now: a request that names its number, which the player in the
          # screen's interrupt picks up at the blank that ends the pass. Written every frame or
          # once, from a branch or from two, it is the same number and so the same tune.
          def emit_play_song(node)
            number = @song_numbers.fetch(node.name) do
              raise LoweringError, "play_song for undefined song #{node.name.inspect}"
            end
            done = @emitter.gensym
            emit_branch_if_song_already_named(node, done) { @emitter.emit(ASM.load_immediate(ACC, number)) }
            @requests.emit_send_at(SoundRequests::SONG, number, node.sent_after_rows)
            emit_call_start_song_here if node.at_call
            @emitter.place_label(done)
          end

          # A tune asked for `now:` that is already the one named and playing, with no
          # request waiting, no stop since and its end not reached, has nothing to start: go to
          # +label+, past the request and the start. A game may name its tune every pass. The block
          # puts the tune's number in ACC, where it is not there already. Uses TMP and ADDR.
          def emit_branch_if_song_already_named(node, label)
            return unless node.at_call && !node.sent_after_rows

            ask = @emitter.gensym
            yield
            @primitives.load_var(TMP, SoundRequests::ASKED)
            @emitter.emit(ASM.cmp_imm(TMP, 0))
            @emitter.emit_branch(:bcond, ask, cond: :ne)
            [MUSIC_WANTED, MUSIC_PLAYING].each do |name|
              @primitives.load_var(TMP, name)
              @emitter.emit(ASM.cmp_reg(TMP, ACC))
              @emitter.emit_branch(:bcond, ask, cond: :ne)
            end
            if @any_plays_once # one that has ended: the start keeps it silent, here and now
              @primitives.load_var(TMP, MUSIC_ENDED)
              @emitter.emit(ASM.cmp_reg(TMP, ACC))
              @emitter.emit_branch(:bcond, ask, cond: :eq)
            end
            if @counts_stops
              @primitives.load_var(TMP, MUSIC_STOPS)
              @primitives.load_var(ADDR, MUSIC_STOPS_SEEN)
              @emitter.emit(ASM.cmp_reg(TMP, ADDR))
              @emitter.emit_branch(:bcond, ask, cond: :ne)
            end
            @emitter.emit_branch(:b, label)
            @emitter.place_label(ask)
          end

          # `now: true`: everything asked for is acted on, and the tune just named starts
          # here (see #emit_start_song_here_routine).
          def emit_call_start_song_here
            emit_start_at_call do
              emit_drain_to_start_here
              @placement.emit_call_irq_routine(START_SONG_HERE)
            end
          end

          # Name song +which+ of a list as the tune playing now: the list's first number plus
          # +which+, in the same request `play_song` makes. A number the game works out is
          # checked first, and one naming no song in the list leaves the music as it is — the
          # same as `show_map` given a number naming no map.
          def emit_play_from_list(node)
            base = @list_bases[node.name] or return # a list with no songs names none
            count = @list_sizes.fetch(node.name)
            fixed = @primitives.const_int(node.which)
            if fixed
              return unless fixed.between?(0, count - 1)

              done = @emitter.gensym
              emit_branch_if_song_already_named(node, done) { @emitter.emit(ASM.load_immediate(ACC, base + fixed)) }
              @requests.emit_send_at(SoundRequests::SONG, base + fixed, node.sent_after_rows)
              emit_call_start_song_here if node.at_call
              @emitter.place_label(done)
              return
            end

            none = @emitter.gensym
            @lowering.value(node.which)                       # ACC = which
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :lt)
            @emitter.emit(ASM.load_immediate(TMP, count))
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, none, cond: :ge)     # past the last song
            @primitives.emit_add_const(ACC, ACC, base, TMP)
            emit_branch_if_song_already_named(node, none) {}
            @requests.emit_send_worked_out_at(SoundRequests::SONG, node.sent_after_rows)
            emit_call_start_song_here if node.at_call
            @emitter.place_label(none)
          end

          # No tune — the player silences whatever it was playing. With no tune anywhere in the
          # program there is nothing to silence, and nothing to write. A stop is counted as it is
          # picked up, so a stop and a play in one pass still reach the player as a stop.
          def emit_stop_music(_node = nil)
            @requests&.emit_send(SoundRequests::STOP)
          end

          # The tune stays where it is, or carries on: a request like the rest.
          def emit_hold_music(node)
            @requests&.emit_send(SoundRequests::HOLD, node.held ? 1 : 0)
          end
#
# A change of the sound driver's clock writes nothing for the Advance. A game that makes one is
# refused before anything is lowered (Guardrails::Checks::SoundDriverNotMadeYet), so this
          # is reached only in a routine nothing calls.
          def emit_sound_clock(_node); end

          # One frame of the music player, emitted inside the screen's own interrupt.
          #
          # That is where it has to be, for the reason the mixer's refill is there too. A tempo
          # is a fact about the clock on the wall. Stepped once per pass of the game loop, a tune
          # played at half speed in a game whose pass took two frames, and a branch that skipped
          # the step stopped it dead. The interrupt comes once for every frame the display
          # really shows, whatever the game is doing.
          #
          # First it catches up with the game. A different tune than the one playing silences
          # the parts of the old one and starts the new one from its first frame; no tune at all
          # just silences. The same tune changes nothing.
          #
          # Then each lane looks at the one event its cursor points at: due on this frame, the note
          # is played and the cursor steps on; otherwise nothing. So a frame costs one check per
          # lane, and a long tune costs what a short one does. A square lane's note is two
          # register values copied out; a recorded lane's is a voice of the mixer filled in —
          # which recording, how fast to read it, how loud. The frame moves on, and at the tune's
          # length it goes back to 0 with every cursor back at its lane's first event — the tune
          # loops — or, for a tune with an introduction, back to its loop frame (#emit_loop_back).
          # A tune that plays once does neither: it is noted as ended, and the next frame's
          # catching-up silences it (#emit_keep_ended_tune_silent).
          #
          # Safe to share with the game because the game only ever writes wanted, with a single
          # store, and this only ever reads it. Everything else here belongs to the player alone
          # — except the mixer's voices, which the game's sounds share, and which the game only
          # touches with interrupts held off (see Mixer#emit_take_music_voice_routine).
          #
          # Every register is free here — the console saves r0-r3 and r12 on the way in, and the
          # dispatcher r4-r11. r2 holds the score, r3 an entry or a row in it, r4 the tune asked
          # for and then a cursor, r5 the frame, r6 the tune playing, r7-r9 a mixer voice, its
          # part's mark and its recording; r0/r1 carry each write.
          #
          # In a game with sound effects, the effects that outrank the tune are played just before
          # its parts and the rest just after, and with no tune playing all of them are.
          def emit_music_tick = emit_music_frame(in_interrupt: true)

          # Is any tune named `now: true`, so the game starts it itself (START_SONG_HERE)?
          def starts_songs_here? = @starts_songs_here

          # The routine a tune named `now: true` calls, emitted beside the screen's interrupt.
          START_SONG_HERE = :__start_song_here

          # Start a tune where the game names it, rather than in the next frame's interrupt: the
          # interrupt's own catching up and its first frame of the tune, with the screen's
          # interrupt held off so it never sees the tune half started. The next frame's interrupt
          # then finds the tune it is on already named, and plays its second frame — so a tune is
          # on its first frame on the frame the game names it, which is when a cartridge whose
          # sound engine runs after its game's logic has it.
          #
          # The sound effects are not moved on: they had this frame in the interrupt already. A
          # tune already playing is left as it is.
          def emit_start_song_here_routine
            emit_routine_called_by_game(START_SONG_HERE) { emit_music_frame(in_interrupt: false) }
          end

          # One frame of the player (see #emit_music_tick). Out of the interrupt — starting a tune
          # where the game names it — it plays a frame of the tune only when it changed the tune,
          # and plays no sound effect.
          def emit_music_frame(in_interrupt:)
            base, at, value, frame, playing = TUNE_REGS
            effects = in_interrupt && plays_sound_effects?
            changed = @emitter.gensym
            play = @emitter.gensym
            done = @emitter.gensym
            finished = @emitter.gensym

            emit_tick_count_at_song_start if effects && (@effect_count_at_song_start || @tune_tempo_steps)
            @strikes.emit_frame_begun(EFFECT_CLOCK) if effects && striking?
            emit_step_effect_clock(value, frame) if effects && @effect_clock_step
            emit_find_first_tick if effects && @effect_tempo_step
            @primitives.load_var(value, MUSIC_WANTED)
            @primitives.load_var(playing, MUSIC_PLAYING)
            if @any_plays_once
              emit_keep_ended_tune_silent(base: base, at: at, wanted: value, scratch: frame, playing: playing,
                                          done: done)
            end
            @emitter.emit(ASM.cmp_reg(value, playing))
            @emitter.emit_branch(:bcond, changed, cond: :ne)
            emit_branch_on_unseen_stop(changed) # ...or the same tune, stopped and named again since last frame

            # The same tune as last frame — or still none. Taken up where the game names it, the
            # same tune has had this frame already.
            if in_interrupt
              @emitter.emit(ASM.cmp_imm(playing, 0))
              @emitter.emit_branch(:bcond, done, cond: :eq)
              @emitter.emit_load_data_address(base, MUSIC_SCORE)
              @primitives.load_var(frame, MUSIC_FRAME)
              @emitter.emit_branch(:b, play)
            else
              @emitter.emit_branch(:b, done)
            end

            # A different tune, or none, or a stop. Silence the one playing, then start the new one.
            @emitter.place_label(changed)
            if @starts_songs_here
              @emitter.emit_branch(:bl, TUNE_START)
              @emitter.emit(ASM.cmp_imm(playing, 0))
              @emitter.emit_branch(:bcond, done, cond: :eq)
            else
              emit_tune_start(no_tune: done)
            end
            unless in_interrupt # the interrupt's music frame set it before its clock moved on
              @driver ? emit_driver_call_began_song : emit_tick_count_set
            end

            @emitter.place_label(play)
            if effects # ...the effects that outrank the tune
              @primitives.load_var(EFFECT_OUTRANKS, MUSIC_RANK)
              emit_point_at_busy_effects
              @emitter.emit(ASM.push(frame))
              emit_effects_walk
              @emitter.emit(ASM.pop(frame))
              @emitter.emit(ASM.push(EFFECT_SLOT, EFFECT_ENTRY)) # where they stopped
            end
            emit_tune_step(TUNE_FRAME) { emit_tune_frame }
            if effects # ...and the rest, carrying on from where the first run stopped
              @emitter.emit(ASM.pop(EFFECT_SLOT, EFFECT_ENTRY))
              @emitter.emit_load_data_address(base, MUSIC_SCORE)
              @emitter.emit(ASM.load_immediate(EFFECT_OUTRANKS, 0))
              emit_effects_walk
              @emitter.emit_branch(:b, finished)
            end
            @emitter.place_label(done)
            if effects # no tune: every effect
              @emitter.emit_load_data_address(base, MUSIC_SCORE)
              @emitter.emit(ASM.load_immediate(EFFECT_OUTRANKS, 0))
              emit_point_at_busy_effects
              emit_effects_walk
            end
            @emitter.place_label(finished)
            emit_later_ticks if effects
            emit_step_swells if in_interrupt && @swells.any?
            emit_step_wobbles if in_interrupt && @wobbles
            emit_step_shapes if in_interrupt && @shape_steps
            @strikes.emit_frame_ended if effects && striking?
          end

          # One wake of the program on a driver's timer, emitted inside the interrupt the timer
          # raises, in the interpreter's order (Reference::Player#timer_wake): what is due picked
          # up, the tune taken up, the two tempo counts stepped, then the effects above the tune,
          # the tune where this wake is one of its ticks, and the effects below it.
          def emit_driver_wake
            @driver.emit_next_period
            emit_pick_up_requests
            emit_wake_song_switch
            emit_wake_counts
            emit_wake_ticks
            emit_wake_shape_frames
            @driver.emit_move_on
          end

          # The swells, wobbles and stepped shapes a wake ends with, once for each frame due on it
          # (Reference::Player#advance_shape_count): once, with no count kept, where a wake is a
          # frame (Audio::ShapeClock).
          def emit_wake_shape_frames
            step = shape_step
            return emit_step_note_shapes unless step

            e = @emitter
            again = e.gensym
            done = e.gensym
            @primitives.load_var(ACC, SHAPE_COUNT)
            e.emit(ASM.load_immediate(TMP, step))
            e.emit(ASM.add_reg(ACC, ACC, TMP))
            e.emit(ASM.lsr_imm(TMP, ACC, SHAPE_FRAME_BITS))
            @primitives.store_var(TMP, SHAPE_FRAMES)
            e.emit(ASM.lsl_imm(ACC, ACC, SHAPE_FRAME_BITS))
            e.emit(ASM.lsr_imm(ACC, ACC, SHAPE_FRAME_BITS))
            @primitives.store_var(ACC, SHAPE_COUNT)
            e.place_label(again)
            @primitives.load_var(ACC, SHAPE_FRAMES)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, done, cond: :eq)
            e.emit(ASM.sub_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, SHAPE_FRAMES)
            emit_step_note_shapes
            e.emit_branch(:b, again)
            e.place_label(done)
          end

          def emit_step_note_shapes
            emit_step_swells if @swells.any?
            emit_step_wobbles if @wobbles
            emit_step_shapes if @shape_steps
          end

          # What a wake adds to the count of the shapes' frames (Audio::ShapeClock), or nil where
          # the game has no shape to step or a wake is a frame.
          def shape_step
            return unless @driver && (@swells.any? || @wobbles || @shape_steps)

            @driver_program.described_console.sound_shape_step(@driver_rate)
          end

          def emit_setup_shape_count
            return unless shape_step

            @emitter.emit(ASM.load_immediate(ACC, VBlank::Audio::ShapeClock::START))
            @primitives.store_var(ACC, SHAPE_COUNT)
          end

          # The wake's ticks, each walked in turn (Reference::Player#timer_wake): SONG_TICK and
          # EFFECT_TICK hold how many ticks of each came round (#emit_step_tempo_count), and each
          # walk of the player takes one off each that is not nought, so a tick walks while the
          # count it leaves is not nought. A wake with no tick of either walks once, for the
          # effects asked for and the music volume.
          def emit_wake_ticks
            return emit_wake_player unless @driver_facts.multiple_ticks_per_wake?

            e = @emitter
            again = e.gensym
            e.place_label(again)
            emit_wake_player
            [DriverTimer::SONG_TICK, DriverTimer::EFFECT_TICK].each do |count|
              left = e.gensym
              @primitives.load_var(ACC, count)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, left, cond: :eq)
              e.emit(ASM.sub_imm(ACC, ACC, 1))
              @primitives.store_var(ACC, count)
              e.place_label(left)
            end
            @primitives.load_var(ACC, DriverTimer::SONG_TICK)
            @primitives.load_var(TMP, DriverTimer::EFFECT_TICK)
            e.emit(ASM.orr_reg(ACC, ACC, TMP))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, again, cond: :ne)
          end

          def emit_wake_song_switch
            e = @emitter
            base, at, value, frame, playing = TUNE_REGS
            changed = e.gensym
            done = e.gensym
            @primitives.load_var(value, MUSIC_WANTED)
            @primitives.load_var(playing, MUSIC_PLAYING)
            if @any_plays_once
              emit_keep_ended_tune_silent(base: base, at: at, wanted: value, scratch: frame, playing: playing,
                                          done: done)
            end
            e.emit(ASM.cmp_reg(value, playing))
            e.emit_branch(:bcond, changed, cond: :ne)
            emit_branch_on_unseen_stop(changed)
            e.emit_branch(:b, done)
            e.place_label(changed)
            emit_tune_start(no_tune: done)
            @primitives.store_var(frame, MUSIC_FRAME)
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, DriverTimer::WALKED)
            if (count = @driver_facts.count_at_song_start)
              e.emit(ASM.load_immediate(ACC, count))
              names = if @driver_facts.on_song_tempo
                        [DriverTimer::SONG_COUNT, DriverTimer::SONG_SHARE]
                      else
                        [DriverTimer::EFFECT_COUNT, DriverTimer::EFFECT_SHARE]
                      end
              names.each { |name| @primitives.store_var(ACC, name) }
            end
            e.place_label(done)
          end

          def emit_wake_counts
            e = @emitter
            counted = e.gensym
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, DriverTimer::SONG_TICK)
            @primitives.store_var(ACC, DriverTimer::EFFECT_TICK)
            if @driver_facts.silent_stops_ticks && @scales
              @primitives.load_var(ACC, SoundRequests::LEVEL_HEARD)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, counted, cond: :eq)
            end
            emit_song_wake_step
            emit_keep_song_step if @driver_facts.on_song_tempo
            emit_step_tempo_count(DriverTimer::SONG_COUNT, DriverTimer::SONG_SHARE, DriverTimer::SONG_TICK)
            if @driver_facts.on_song_tempo
              @primitives.load_var(ACC, DriverTimer::SONG_TICK)
              @primitives.store_var(ACC, DriverTimer::EFFECT_TICK)
            elsif plays_sound_effects? # only an effect asks whether this wake is a tick of theirs
              e.emit(ASM.load_immediate(2, @driver_facts.effect_step))
              emit_step_tempo_count(DriverTimer::EFFECT_COUNT, DriverTimer::EFFECT_SHARE, DriverTimer::EFFECT_TICK)
            end
            e.place_label(counted)
          end

          # No song has played yet, in the one game that keeps the last one's step.
          def emit_setup_kept_step
            return unless @driver && @driver_facts.on_song_tempo

            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, DriverTimer::KEPT_STEP)
          end

          # With one count for songs and effects (`effects_tempo: :song`), r2 = the playing song's
          # step, kept for the wakes where none plays, or else the one kept: the last song's, and
          # the effects' own before any (Reference::Player#step_shared_count).
          def emit_keep_song_step
            e = @emitter
            playing = e.gensym
            stepped = e.gensym
            @primitives.load_var(ACC, MUSIC_PLAYING)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, playing, cond: :ne)
            @primitives.load_var(ACC, DriverTimer::KEPT_STEP)
            e.emit(ASM.mov_reg(2, ACC))
            e.emit(ASM.cmp_imm(2, 0))
            e.emit_branch(:bcond, stepped, cond: :ne)
            e.emit(ASM.load_immediate(2, @driver_facts.effect_step))
            e.emit_branch(:b, stepped)
            e.place_label(playing)
            @primitives.store_var(2, DriverTimer::KEPT_STEP)
            e.place_label(stepped)
          end

          # r2 = what the playing song's count adds a wake, at the tempo of the tick it walked
          # last, nought for no song.
          def emit_song_wake_step
            e = @emitter
            found = e.gensym
            @primitives.load_var(ACC, MUSIC_PLAYING)
            @primitives.load_var(3, DriverTimer::WALKED)
            e.emit(ASM.load_immediate(2, 0))
            @driver_facts.song_steps.each do |number, stretches|
              other = e.gensym
              e.emit(ASM.load_immediate(TMP, number))
              e.emit(ASM.cmp_reg(ACC, TMP))
              e.emit_branch(:bcond, other, cond: :ne)
              e.emit(ASM.load_immediate(2, stretches.first.last))
              stretches.drop(1).each do |tick, step|
                e.emit(ASM.load_immediate(TMP, tick))
                e.emit(ASM.cmp_reg(3, TMP))
                e.emit_branch(:bcond, found, cond: :lt)
                e.emit(ASM.load_immediate(2, step))
              end
              e.emit_branch(:b, found)
              e.place_label(other)
            end
            e.place_label(found)
          end

          # The count at +count+ moved on r2, or on +share+ where a song's start set one, and +tick+
          # set where it came round, which spends the share (Reference::Player::TempoCount).
          def emit_step_tempo_count(count, share, tick)
            e = @emitter
            add = e.gensym
            stepped = e.gensym
            @primitives.load_var(ACC, share)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, add, cond: :eq)
            e.emit(ASM.mov_reg(2, ACC))
            e.place_label(add)
            e.emit(ASM.cmp_imm(2, 0))
            e.emit_branch(:bcond, stepped, cond: :eq)
            @primitives.load_var(ACC, count)
            e.emit(ASM.add_reg(ACC, ACC, 2))
            e.emit(ASM.lsr_imm(3, ACC, 16))
            e.emit(ASM.lsl_imm(ACC, ACC, 16))
            e.emit(ASM.lsr_imm(ACC, ACC, 16))
            @primitives.store_var(ACC, count)
            e.emit(ASM.cmp_imm(3, 0))
            e.emit_branch(:bcond, stepped, cond: :eq)
            @primitives.store_var(3, tick)
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, share)
            e.place_label(stepped)
          end

          def emit_wake_player
            e = @emitter
            base, _at, _value, frame, playing = TUNE_REGS
            effects = plays_sound_effects?
            no_tick = e.gensym
            song_done = e.gensym
            if effects
              all = e.gensym
              e.emit(ASM.load_immediate(EFFECT_OUTRANKS, 0))
              @primitives.load_var(ACC, MUSIC_PLAYING)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, all, cond: :eq)
              @primitives.load_var(EFFECT_OUTRANKS, MUSIC_RANK)
              e.place_label(all)
              e.emit_load_data_address(base, MUSIC_SCORE)
              emit_point_at_busy_effects
              e.emit_branch(:bl, SOUND_EFFECTS)
              e.emit(ASM.push(EFFECT_SLOT, EFFECT_ENTRY))
            end
            @primitives.load_var(playing, MUSIC_PLAYING)
            e.emit(ASM.cmp_imm(playing, 0))
            e.emit_branch(:bcond, song_done, cond: :eq)
            @primitives.load_var(ACC, DriverTimer::SONG_TICK)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, no_tick, cond: :eq)
            @primitives.load_var(frame, MUSIC_FRAME)
            walk = e.gensym
            emit_branch_while_held(walk) if @holds_music
            @primitives.store_var(frame, DriverTimer::WALKED)
            e.place_label(walk)
            e.emit_load_data_address(base, MUSIC_SCORE)
            emit_tune_step(TUNE_FRAME) { emit_tune_frame }
            e.emit_branch(:b, song_done)
            e.place_label(no_tick)
            if @scales
              e.emit_load_data_address(base, MUSIC_SCORE)
              emit_apply_music_volume_change
            end
            e.place_label(song_done)
            return unless effects

            e.emit(ASM.pop(EFFECT_SLOT, EFFECT_ENTRY))
            e.emit_load_data_address(base, MUSIC_SCORE)
            e.emit(ASM.load_immediate(EFFECT_OUTRANKS, 0))
            e.emit_branch(:bl, SOUND_EFFECTS)
          end

          # The sound effects struck inside the frame, in a game whose effects are on a timer and
          # where an alarm is free for them (EffectStrikes); nil otherwise. Taken once the game's own
          # timers and the mixer's have theirs. +line_free+ answers whether the display's line match
          # is free, asked once the build knows.
          def prepare_effect_strikes(timers:, line_free:)
            @strikes = nil
            return unless effects_on_timer?

            @strikes = EffectStrikes.new(emitter: @emitter, primitives: @primitives, memory: @memory,
                                         step: @effect_clock_step, line_free: line_free,
                                         timer: timers.claim_spare)
          end

          attr_reader :strikes

          # Where the player keeps what it is playing, for a reader of the running cartridge
          # (Cartridge::BuildRecord::SoundPlayer); nil for a game that plays no song or effect.
          # +addresses+ is where each variable landed.
          def sound_player_record(addresses)
            return unless needs_sound_player?

            states = @effects.each_with_index.to_h do |name, slot|
              [@effect_table + (slot * @effect_slot_bytes) + EFFECT_STATE, name]
            end
            VBlank::Cartridge::BuildRecord::SoundPlayer.new(
              effect_states: states, asked_states: [EFFECT_ASKED, EFFECT_RESTARTING], sounding_state: EFFECT_SOUNDING,
              song_playing: addresses[MUSIC_PLAYING], song_wanted: addresses[MUSIC_WANTED], songs: @song_numbers.invert,
              started_here: addresses[SoundRequests::STARTED_HERE]
            )
          end

          # Are the game's sound effects on a timer (IR::Tunes.effect_clock_step)?
          def effects_on_timer? = plays_sound_effects? && !@effect_clock_step.nil?

          # Are the effects' notes struck inside the frame?
          def striking? = @strikes&.striking? || false

          # The strike list's routines, inside the screen's interrupt with the effects' walk.
          def emit_strike_routines
            upload = @effect_waves && lambda do
              upload_wave_in_interrupt? ? @emitter.emit_branch(:bl, UPLOAD_WAVE) : @placement.emit_call_cold_routine(UPLOAD_WAVE)
            end
            @strikes.emit_routines(score: MUSIC_SCORE, emit_upload_wave: upload)
          end

          # Is the sound effects' step being written with its register writes listed, not done?
          def listing? = @listing

          # The halfword in ACC put on the strike list for the sound register at +address+.
          def emit_listed_write(address)
            @emitter.emit(ASM.load_immediate(TMP, address))
            emit_call_interrupt_routine(EffectStrikes::PUT)
          end

          # The sound effects' timer moved on a frame (EFFECT_CLOCK), in two free registers: the step
          # added to the count, EFFECT_TICKED the ticks that took it past the count's 16 bits, and
          # the count kept to those 16 bits.
          def emit_step_effect_clock(count, ticks)
            @primitives.load_var(count, EFFECT_CLOCK)
            @emitter.emit(ASM.load_immediate(ticks, @effect_clock_step))
            @emitter.emit(ASM.add_reg(count, count, ticks))
            @emitter.emit(ASM.lsr_imm(ticks, count, 16))
            @emitter.emit(ASM.lsl_imm(count, count, 16))
            @emitter.emit(ASM.lsr_imm(count, count, 16))
            @primitives.store_var(count, EFFECT_CLOCK)
            @primitives.store_var(ticks, EFFECT_TICKED)
          end

          # A walk of the effects from EFFECT_SLOT, r2 the score (SOUND_EFFECTS). With the effects on a
          # timer it is two walks of the same run, as Reference::Player#play_effects_first_pass plays
          # them: the first starts what was asked for at once, as a sound driver strikes an effect's
          # first note the moment it is told, and leaves every effect sounding as it is
          # (EFFECTS_MOVE_ON nought); the second moves those on the frame's tick, where it has one.
          # Struck inside the frame, the first walk's writes are due at once and the second's on the
          # tick's line. The list is written in the order it was made, so the first walk below the tune,
          # listed after the tick's walk above it, is written at that tick where the walk above listed
          # something for it. Leaves EFFECT_SLOT and EFFECT_ENTRY where the second walk stopped.
          def emit_effects_walk
            return @emitter.emit_branch(:bl, SOUND_EFFECTS) unless @effect_clock_step

            @emitter.emit(ASM.push(EFFECT_SLOT, EFFECT_ENTRY, EFFECT_OUTRANKS))
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, EFFECTS_MOVE_ON)
            @primitives.load_var(ACC, START_LINE) if striking? && @effect_tempo_step
            @primitives.store_var(ACC, EffectStrikes::DUE_LINE) if striking?
            @emitter.emit_branch(:bl, SOUND_EFFECTS)
            @emitter.emit(ASM.pop(EFFECT_SLOT, EFFECT_ENTRY, EFFECT_OUTRANKS))
            @primitives.load_var(ACC, EFFECT_TICKED)
            @primitives.store_var(ACC, EFFECTS_MOVE_ON)
            if striking?
              @strikes.emit_due_line # spends r0 to r3: the score is put back in r2
              @emitter.emit_load_data_address(TUNE_REGS.first, MUSIC_SCORE)
            end
            @emitter.emit_branch(:bl, SOUND_EFFECTS)
          end

          # Each later tick of a frame the effects' timer ticks more than once on: a walk of every
          # effect, highest rank first, after the tune (IR::Tunes, "Several ticks in one frame").
          # Emitted only where a frame can hold more than one.
          def emit_later_ticks
            return unless @effect_clock_step && IR::Tunes.most_ticks_a_frame(@effect_clock_step) > 1
            return emit_later_interrupts if @effect_tempo_step

            again = @emitter.gensym
            over = @emitter.gensym
            @emitter.place_label(again)
            @primitives.load_var(ACC, EFFECT_TICKED)
            @emitter.emit(ASM.cmp_imm(ACC, 1))
            @emitter.emit_branch(:bcond, over, cond: :ls)
            @emitter.emit(ASM.sub_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, EFFECT_TICKED)
            @strikes.emit_next_tick if striking?
            @emitter.emit_load_data_address(TUNE_REGS.first, MUSIC_SCORE)
            @emitter.emit(ASM.load_immediate(EFFECT_OUTRANKS, 0))
            emit_point_at_busy_effects
            @emitter.emit_branch(:bl, SOUND_EFFECTS)
            @emitter.emit_branch(:b, again)
            @emitter.place_label(over)
          end

          # TUNE_TEMPO_STEPS: what the tempo count adds while each song plays (IR::Tunes.tune_tempo_steps), a
          # word for each number the player knows a tune by, nought for none.
          def tune_tempo_steps_blob
            by_number = @song_numbers.invert
            Array.new((by_number.keys.max || 0) + 1) { |number| @tune_tempo_steps.fetch(by_number[number], 0) }.pack("V*")
          end

          # A tune that starts this frame sets the effects' tick count where a driver's song start does
          # (IR::Tunes.effect_count_at_song_start), inline, before the clock moves on, as the
          # interpreter takes up the tune first (Reference::Player#switch_to_wanted_song): the same
          # question the tune's switch asks below, asked early, since here the clock moves on before it.
          # A tune starts where one is named, and it is another than the one playing or a stop came since,
          # and it is not the one that played once and ended, still named with no stop since. Uses r0 and r1.
          def emit_tick_count_at_song_start
            e = @emitter
            starts = e.gensym
            stays = e.gensym
            live = e.gensym
            # On the tune's tempo, TUNE_NOW is the tune this frame plays, as the switch leaves it: nought where
            # the one that played once stays quiet, the one named otherwise.
            if @tune_tempo_steps
              e.emit(ASM.load_immediate(ACC, 0))
              @primitives.store_var(ACC, TUNE_NOW)
            end
            if @any_plays_once
              @primitives.load_var(TMP, MUSIC_ENDED)
              e.emit(ASM.cmp_imm(TMP, 0))
              e.emit_branch(:bcond, live, cond: :eq)
              @primitives.load_var(ACC, MUSIC_WANTED)
              e.emit(ASM.cmp_reg(ACC, TMP))
              e.emit_branch(:bcond, live, cond: :ne)
              emit_branch_on_unseen_stop(live)
              e.emit_branch(:b, stays) # the tune that ended stays quiet
              e.place_label(live)
            end
            @primitives.load_var(ACC, MUSIC_WANTED)
            @primitives.store_var(ACC, TUNE_NOW) if @tune_tempo_steps # the tune this frame plays
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, stays, cond: :eq)
            @primitives.load_var(TMP, MUSIC_PLAYING)
            e.emit(ASM.cmp_reg(ACC, TMP))
            e.emit_branch(:bcond, starts, cond: :ne)
            emit_branch_on_unseen_stop(starts)
            e.emit_branch(:b, stays)
            e.place_label(starts)
            emit_tick_count_set
            e.place_label(stays)
          end

          # ...the store itself, in a game that names where a song's start sets the count: also
          # where a tune is started where the game asks (`now:`,
          # Reference::Player#start_song_here). Uses r0.
          def emit_tick_count_set
            return unless @effect_count_at_song_start

            @emitter.emit(ASM.load_immediate(ACC, @effect_count_at_song_start))
            @primitives.store_var(ACC, EFFECT_TEMPO)
            @primitives.store_var(ACC, TEMPO_NOW) # ...and counted at it until it comes round
          end

          # With the tempo counted on a driver's own interrupt (IR::Tunes.effect_tempo_step), inline after
          # the clock has moved on: each of the frame's interrupts (EFFECT_TICKED) in turn adds the tempo's
          # step to its count until one comes round, the frame's first tick. EFFECT_TICKED is left the
          # interrupts from that one on, nought for a frame with no tick. An effect started this frame
          # moves on with that tick unless it is on the first interrupt, the one it started on
          # (STARTED_MOVE_ON). Struck inside the frame, the first walk is due on the first interrupt's line
          # (START_LINE, the blank's where the frame has none) and the tick's walk on its own. Uses r0 to r3.
          def emit_find_first_tick
            e = @emitter
            loop = e.gensym
            found = e.gensym
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, STARTED_MOVE_ON)
            if striking?
              @primitives.store_var(ACC, START_LINE)
              @primitives.load_var(TMP, EFFECT_TICKED)
              e.emit(ASM.cmp_imm(TMP, 0))
              e.emit_branch(:bcond, found, cond: :eq) # no interrupt: due at once, and no tick
              @primitives.load_var(ACC, EffectStrikes::DUE_LINE)
              @primitives.store_var(ACC, START_LINE)
            end
            e.place_label(loop)
            @primitives.load_var(TMP, EFFECT_TICKED)
            e.emit(ASM.cmp_imm(TMP, 0))
            e.emit_branch(:bcond, found, cond: :eq)
            emit_step_effect_tempo
            e.emit_branch(:bcond, found, cond: :ne)
            @primitives.load_var(TMP, EFFECT_TICKED)
            e.emit(ASM.sub_imm(TMP, TMP, 1))
            @primitives.store_var(TMP, EFFECT_TICKED)
            e.emit(ASM.load_immediate(ACC, 1))
            @primitives.store_var(ACC, STARTED_MOVE_ON)
            @strikes.emit_next_tick if striking?
            e.emit_branch(:b, loop)
            e.place_label(found)
          end

          # The tempo's count moved on an interrupt (EFFECT_TEMPO), inline: ACC not nought, and the flags
          # not equal, where it came round, a tick. It adds the effects' own step, or on the tune's tempo the
          # song playing's (TUNE_TEMPO_STEPS); and where a song's start set what it adds until it comes round
          # (TEMPO_NOW), that, put back to nought as it does. Uses r0, r1 and r2.
          def emit_step_effect_tempo
            return emit_step_effect_tempo_varying if @effect_count_at_song_start || @tune_tempo_steps

            @primitives.load_var(ACC, EFFECT_TEMPO)
            @emitter.emit(ASM.load_immediate(TMP, @effect_tempo_step))
            @emitter.emit(ASM.add_reg(ACC, ACC, TMP))
            @emitter.emit(ASM.lsl_imm(TMP, ACC, 16))
            @emitter.emit(ASM.lsr_imm(TMP, TMP, 16))
            @primitives.store_var(TMP, EFFECT_TEMPO)
            @emitter.emit(ASM.lsr_imm(ACC, ACC, 16))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
          end

          # ...that step, in a game that keeps TEMPO_NOW. TUNE_NOW indexes TUNE_TEMPO_STEPS, a word a tune.
          def emit_step_effect_tempo_varying
            e = @emitter
            stepped = e.gensym
            kept = e.gensym
            @primitives.load_var(TMP, TEMPO_NOW)
            e.emit(ASM.cmp_imm(TMP, 0))
            e.emit_branch(:bcond, stepped, cond: :ne)
            if @tune_tempo_steps
              @primitives.load_var(ACC, TUNE_NOW)
              e.emit_load_data_address(2, TUNE_TEMPO_STEPS)
              e.emit(ASM.ldr_reg_lsl(TMP, 2, ACC, 2))
            else
              e.emit(ASM.load_immediate(TMP, @effect_tempo_step))
            end
            e.place_label(stepped)
            @primitives.load_var(ACC, EFFECT_TEMPO)
            e.emit(ASM.add_reg(ACC, ACC, TMP))
            e.emit(ASM.lsl_imm(TMP, ACC, 16))
            e.emit(ASM.lsr_imm(TMP, TMP, 16))
            @primitives.store_var(TMP, EFFECT_TEMPO)
            e.emit(ASM.lsr_imm(ACC, ACC, 16))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, kept, cond: :eq)
            e.emit(ASM.load_immediate(TMP, 0))
            @primitives.store_var(TMP, TEMPO_NOW)
            e.emit(ASM.cmp_imm(ACC, 0)) # the flags again: not equal, a tick
            e.place_label(kept)
          end

          # ...and each interrupt after the first tick's, after the tune: the tempo moved on, and where it
          # comes round, a walk of every effect, an effect started this frame moving on too; struck inside
          # the frame, each on its interrupt's line.
          def emit_later_interrupts
            e = @emitter
            again = e.gensym
            over = e.gensym
            e.emit(ASM.load_immediate(ACC, 1))
            @primitives.store_var(ACC, STARTED_MOVE_ON)
            e.place_label(again)
            @primitives.load_var(ACC, EFFECT_TICKED)
            e.emit(ASM.cmp_imm(ACC, 1))
            e.emit_branch(:bcond, over, cond: :ls)
            e.emit(ASM.sub_imm(ACC, ACC, 1))
            @primitives.store_var(ACC, EFFECT_TICKED)
            @strikes.emit_next_tick if striking?
            emit_step_effect_tempo
            e.emit_branch(:bcond, again, cond: :eq)
            e.emit_load_data_address(TUNE_REGS.first, MUSIC_SCORE)
            e.emit(ASM.load_immediate(EFFECT_OUTRANKS, 0))
            emit_point_at_busy_effects
            e.emit_branch(:bl, SOUND_EFFECTS)
            e.emit_branch(:b, again)
            e.place_label(over)
          end

          # The registers a frame of the player works in: the score, an entry or a row in it, the
          # tune asked for (and then a cursor), how far into the tune, and the tune playing.
          TUNE_REGS = [2, 3, 4, 5, 6].freeze

          # The player's big steps as routines, for a game that starts a tune where it names it
          # (START_SONG_HERE) as well as in the interrupt. Both places take the same steps, and
          # written out in each they were the player twice over: a tune on many lanes is well over
          # a kilobyte of them, and the routine the interrupt runs is weighed for the quick memory
          # with all of it in. Written once and called from both, they cost a call each. A game
          # that never sets `now:` writes them in the interrupt's frame as before.
          TUNE_START = :__tune_start
          TUNE_FRAME = :__tune_frame
          # ...and the silencing both the start and an ended tune take, a few instructions a lane.
          TUNE_SILENCE = :__tune_silence

          def emit_tune_routines
            base, at, _value, scratch, playing = TUNE_REGS
            emit_tune_routine(TUNE_START) { |out| emit_tune_start(no_tune: out) }
            emit_tune_routine(TUNE_FRAME) { emit_tune_frame }
            emit_tune_routine(TUNE_SILENCE) { emit_silence_tune(base, at, scratch, playing) }
          end

          # One of those routines at +label+: its return address kept, since its steps call the
          # mixer's routines, and the block handed the label its steps leave by.
          def emit_tune_routine(label)
            out = @emitter.gensym
            @emitter.place_label(label)
            @emitter.emit(ASM.push(Mixer::LR))
            yield out
            @emitter.place_label(out)
            @emitter.emit(ASM.pop(PC))
          end

          # One of the player's big steps: a call to its routine in a game that has them, and the
          # steps the block writes, right here, in one that does not.
          def emit_tune_step(label)
            @starts_songs_here ? @emitter.emit_branch(:bl, label) : yield
          end

          # A different tune, or none, or a stop: silence the one playing and start the new one from
          # its first frame, with the score in the first of TUNE_REGS and the new tune in the last.
          # On to +no_tune+ when there is no tune now; falls through with the frame at 0 otherwise.
          def emit_tune_start(no_tune:)
            base, at, value, frame, playing = TUNE_REGS
            if @counts_stops
              @primitives.load_var(ACC, MUSIC_STOPS)
              @primitives.store_var(ACC, MUSIC_STOPS_SEEN)
            end
            if @holds_music
              @emitter.emit(ASM.load_immediate(ACC, 0))
              @primitives.store_var(ACC, MUSIC_HELD)
            end
            @emitter.emit_load_data_address(base, MUSIC_SCORE)
            emit_tune_step(TUNE_SILENCE) { emit_silence_tune(base, at, frame, playing) }
            @emitter.emit(ASM.mov_reg(playing, value))
            @primitives.store_var(playing, MUSIC_PLAYING)
            @emitter.emit(ASM.cmp_imm(playing, 0))
            @emitter.emit_branch(:bcond, no_tune, cond: :eq)
            @emitter.emit(ASM.load_immediate(frame, 0))
            emit_rewind_lanes(base, at, playing)
            # Where a wave note names a waveform, each wave row names its note's, which the note puts in.
            if @waves && @effect_waves && !@note_waves
              emit_entry_address(at, base, playing)
              @emitter.emit(ASM.ldr_offset(ACC, at, ENTRY_WAVE))
              @primitives.store_var(ACC, MUSIC_WAVE)
            elsif @waves && !@note_waves
              emit_upload_wavetable(base, at, playing)
            end
            return unless plays_sound_effects?

            emit_entry_address(at, base, playing)
            @emitter.emit(ASM.ldr_offset(ACC, at, @entry_rank))
            @primitives.store_var(ACC, MUSIC_RANK)
          end

          # One frame of the tune playing: each lane plays its next event if it is due, and the
          # frame moves on — round to the loop frame or the top at the tune's end, or no further
          # for a tune that plays once.
          def emit_tune_frame
            base, at, value, frame, playing = TUNE_REGS
            emit_apply_music_volume_change if @scales
            held = @emitter.gensym
            emit_branch_while_held(held) if @holds_music
            @lanes.each_with_index { |lane, number| emit_play_lane(lane, number, base, at, value, frame) }

            onward = @emitter.gensym
            @emitter.emit(ASM.add_imm(frame, frame, 1))
            emit_entry_address(at, base, playing)
            @emitter.emit(ASM.ldr(ACC, at))                 # the tune's length
            @emitter.emit(ASM.cmp_reg(frame, ACC))
            @emitter.emit_branch(:bcond, onward, cond: :lt) # not at the end yet
            emit_store_ended_tune(at, playing, onward) if @any_plays_once
            emit_loop_back(base, at, frame, onward) if @loops
            @emitter.emit(ASM.load_immediate(frame, 0))     # round again from the top
            emit_rewind_lanes(base, at, playing)
            @emitter.place_label(onward)
            @primitives.store_var(frame, MUSIC_FRAME)
            @emitter.place_label(held)
          end

          # Go to +label+ while the game holds the tune.
          def emit_branch_while_held(label)
            @primitives.load_var(ACC, MUSIC_HELD)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, label, cond: :ne)
          end

          # A voice holding the held tune's note moves no further: on to +still+ while the tune is held,
          # unless a sound effect holds this voice, whose note keeps moving (Reference::Player#held_still?).
          def emit_skip_voice_held_still(lane, still)
            return unless @holds_music

            moves = @emitter.gensym
            @primitives.load_var(ACC, MUSIC_HELD)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, moves, cond: :eq)
            if shared_lane?(lane)
              # A sound effect's rank has order bits and the tune's has none (IR::Tunes.effect_rank).
              @primitives.load_var(ACC, self.class.voice_rank(lane.index))
              @emitter.emit(ASM.lsl_imm(ACC, ACC, 32 - IR::Tunes::RANK_SHIFT))
              @emitter.emit(ASM.cmp_imm(ACC, 0))
              @emitter.emit_branch(:bcond, moves, cond: :ne)
            end
            @emitter.emit_branch(:b, still)
            @emitter.place_label(moves)
          end

          # The registers the effects routine takes and gives back: where in the table it starts and
          # the effect's entry in the score, both handed back where it stopped, and a rank — it
          # plays the effects that outrank that one, and stops at the first that does not.
          EFFECT_SLOT = 7
          EFFECT_ENTRY = 8
          EFFECT_OUTRANKS = 11
          # ...and, entered at SOUND_EFFECTS_TO, the place the run stops before.
          EFFECTS_END = 3

          def emit_point_at_first_effect
            @emitter.emit(ASM.load_immediate(EFFECT_SLOT, @effect_table))
            @primitives.emit_add_const(EFFECT_ENTRY, 2, @effects_at, ACC)
          end

          # ...and for the frame's walk: at the end of the table when no effect has anything to do
          # (EFFECTS_BUSY), so each run of it stops on its first compare; otherwise at the first,
          # with EFFECTS_BUSY cleared for the walk to set again. Keeps r2.
          def emit_point_at_busy_effects
            quiet = @emitter.gensym
            onward = @emitter.gensym
            emit_point_at_first_effect
            @primitives.load_var(ACC, EFFECTS_BUSY)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, quiet, cond: :eq)
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, EFFECTS_BUSY)
            @emitter.emit_branch(:b, onward)
            @emitter.place_label(quiet)
            @emitter.emit(ASM.load_immediate(EFFECT_SLOT, effect_table_end))
            @emitter.place_label(onward)
          end

          def effect_table_end = @effect_table + (@effects.size * @effect_slot_bytes)

          # Play a run of the sound effects table, from EFFECT_SLOT until an effect that does not
          # outrank EFFECT_OUTRANKS or the end of the table; r2 holds the score. Emitted once, inside
          # the screen's interrupt, and called from it. Entered at SOUND_EFFECTS_TO instead, the run
          # stops before the place in EFFECTS_END — which is how START_EFFECT_HERE plays one effect.
          #
          # This is only the walk: a load and a compare for an effect that is not sounding, which is
          # nearly every effect on nearly every frame. One that has something to do this frame is
          # handed to SOUND_EFFECT_STEP (#emit_sound_effect_step_routine), which is kept in the
          # cartridge. That routine is written out again for every voice the effects use between
          # them, so inside this one it grew the day an effect used a voice no other did, and this
          # routine is the one weighed first for the console's quick memory — every byte it gains
          # is a byte a routine the game runs every frame no longer has. Out here, what it costs is
          # a call on the frames an effect sounds, run from the cartridge.
          #
          # Uses r0, r1, r3-r5, r9, r10 and r12.
          def emit_sound_effects_routine
            e = @emitter
            slot, entry, outranks = EFFECT_SLOT, EFFECT_ENTRY, EFFECT_OUTRANKS
            table_end, rank = EFFECTS_END, 9
            walk = e.gensym
            out = e.gensym
            onward = e.gensym
            e.place_label(SOUND_EFFECTS)
            e.emit(ASM.load_immediate(table_end, effect_table_end))
            e.place_label(SOUND_EFFECTS_TO)
            e.emit(ASM.push(Mixer::LR))
            e.place_label(walk)
            e.emit(ASM.cmp_reg(slot, table_end))
            e.emit_branch(:bcond, out, cond: :hs)
            e.emit(ASM.ldr_offset(rank, entry, EFFECT_RANK))
            e.emit(ASM.cmp_reg(rank, outranks))
            e.emit_branch(:bcond, out, cond: :le)              # not above the tune
            e.emit(ASM.ldr_offset(ACC, slot, EFFECT_STATE))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, onward, cond: :eq)           # neither asked for nor sounding
            @placement.emit_call_cold_routine(SOUND_EFFECT_STEP)
            e.emit(ASM.ldr_offset(ACC, slot, EFFECT_STATE))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, onward, cond: :eq)           # done with this frame
            @primitives.store_var(ACC, EFFECTS_BUSY)           # still going: walk it next frame
            e.place_label(onward)
            e.emit(ASM.add_imm(slot, slot, @effect_slot_bytes))
            e.emit(ASM.add_imm(entry, entry, effect_entry_bytes))
            e.emit_branch(:b, walk)
            e.place_label(out)
            e.emit(ASM.pop(PC))
            # The routine that puts a waveform in place, which a song's wave lane calls as well as
            # an effect's — so in a game with one, it stays in here with the song's.
            emit_upload_wave_routine if upload_wave_in_interrupt?
          end

          # Does the routine that puts a waveform in place sit inside the screen's interrupt? In a
          # game whose songs play the wave voice, yes, beside the song's lane that calls it. In one
          # where only effects do, it sits with the effects' step, the one place that calls it.
          def upload_wave_in_interrupt? = loads_wave_by_note? && @waves

          # Does each wave note put its waveform in as it starts (WAVE_LOADED), rather than the tune
          # as it starts? In a game whose effects play the wave voice, or whose wave notes name
          # waveforms of their own.
          def loads_wave_by_note? = @effect_waves || @note_waves

          # The routine that puts a waveform in place, in a game with no sound effects whose wave
          # notes name waveforms of their own: the song's wave lane is the one place that calls it.
          # (With sound effects it is written beside their routine, #emit_sound_effects_routine.)
          def emit_note_wave_routine
            emit_upload_wave_routine if @note_waves && @waves && !plays_sound_effects?
          end

          # The frame of one effect that has something to do, handed over by the walk above with
          # its place in the table in EFFECT_SLOT, its entry in EFFECT_ENTRY and its rank in r9.
          # Always in the cartridge, so the code for every voice the effects use costs the quick
          # memory nothing. Bracketed by its name and the same name with _end, so a profile names
          # the time spent in it (GBA#lowered_routine_addresses).
          #
          # Asked for, the effect starts from its first frame; sounding and at its end, it lets go
          # of every voice it still holds, silencing each; and sounding, each of its lanes plays its
          # next event if that is due — on the voice only if nobody holding it outranks the effect,
          # and then holding it while the note sounds and letting it go for a rest. A tune's note it
          # takes the voice from is no longer held by the tune, so a music volume moving later does
          # not start it again.
          #
          # Gives back every register the walk holds. It calls the mixer's voice routines, the
          # routines that start a recorded note and, in a game whose songs play the wave voice, the
          # one that puts a waveform in place, which sit inside the screen's interrupt — in the
          # quick memory, as often as not, too far for a plain jump — so those calls are made the
          # way any call across the two is. Where only effects play the wave voice, that routine
          # is kept here (#upload_wave_in_interrupt?).
          def emit_sound_effect_step_routine
            e = @emitter
            onward = e.gensym
            e.place_label(SOUND_EFFECT_STEP)
            e.emit(ASM.push(Mixer::LR))
            @listing = striking?
            calling_interrupt_routines_from_cartridge { emit_sound_effect_step_body(onward) }
            @listing = false
            e.place_label(onward)
            e.emit(ASM.pop(PC))
            emit_upload_wave_routine if @effect_waves && !upload_wave_in_interrupt?
            e.place_label(DerivedNames.routine_end(SOUND_EFFECT_STEP))
          end

          # The routines inside the screen's interrupt, called from the block's code, which is
          # in the cartridge: Placement#emit_call_irq_routine makes each call a plain jump or one
          # through a register, by where the interrupt's routine landed.
          def calling_interrupt_routines_from_cartridge(&)
            @call_interrupt_routine = ->(label) { @placement.emit_call_irq_routine(label) }
            @mixer.calling_voice_routines_through(@call_interrupt_routine, &)
          ensure
            @call_interrupt_routine = nil
          end

          # A song the game started at its call, on a driver's clock: its first tick is walked, and
          # no wake took it up. The count is put half a step on, so each later tick comes on the
          # wake nearest its moment, as a game with no driver lays its frames, and whatever an
          # earlier song left in the count does not move it. A driver that names where a song's
          # start sets the effects' own count sets it here as a wake's start does. Uses r0 and TMP.
          def emit_driver_call_began_song
            e = @emitter
            e.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, DriverTimer::WALKED)
            done = e.gensym
            @driver_facts.song_steps.each do |number, stretches|
              other = e.gensym
              @primitives.load_var(ACC, MUSIC_PLAYING)
              e.emit(ASM.load_immediate(TMP, number))
              e.emit(ASM.cmp_reg(ACC, TMP))
              e.emit_branch(:bcond, other, cond: :ne)
              e.emit(ASM.load_immediate(ACC, IR::Tunes.call_start_count(stretches.first.last)))
              @primitives.store_var(ACC, DriverTimer::SONG_COUNT)
              e.emit(ASM.load_immediate(ACC, 0))
              @primitives.store_var(ACC, DriverTimer::SONG_SHARE)
              e.emit_branch(:b, done)
              e.place_label(other)
            end
            e.place_label(done)
            count = @driver_facts.count_at_song_start
            return unless count && !@driver_facts.on_song_tempo

            e.emit(ASM.load_immediate(ACC, count))
            [DriverTimer::EFFECT_COUNT, DriverTimer::EFFECT_SHARE].each { |name| @primitives.store_var(ACC, name) }
          end

          def emit_call_interrupt_routine(label)
            @call_interrupt_routine ? @call_interrupt_routine.call(label) : @emitter.emit_branch(:bl, label)
          end

          # The body of SOUND_EFFECT_STEP, leaving by +onward+.
          def emit_sound_effect_step_body(onward)
            e = @emitter
            slot, entry = EFFECT_SLOT, EFFECT_ENTRY
            base, cursor, frame, rank, row = 2, 4, 5, 9, 10
            sounding = e.gensym
            play = e.gensym
            stop = e.gensym
            emit_skip_effect_until_its_wake(onward) if @driver
            e.emit(ASM.ldr_offset(ACC, slot, EFFECT_STATE))
            e.emit(ASM.cmp_imm(ACC, EFFECT_SOUNDING))
            e.emit_branch(:bcond, sounding, cond: :eq)
            if grouped?
              start = e.gensym
              e.emit(ASM.cmp_imm(ACC, EFFECT_ASKED))
              e.emit_branch(:bcond, start, cond: :eq)
              e.emit(ASM.cmp_imm(ACC, EFFECT_STOPPING))
              e.emit_branch(:bcond, stop, cond: :eq)           # cut off by another of its group
              e.emit(ASM.cmp_imm(ACC, EFFECT_RESTARTING))
              e.emit_branch(:bcond, onward, cond: :ne)         # none of those: nothing to do
              emit_release_effect_voices(rank)                      # asked for again: it stops first
              emit_leave_restart_for_tick(onward) if @driver_facts&.starts_on_tick
              e.place_label(start)
            else
              e.emit(ASM.cmp_imm(ACC, EFFECT_ASKED))
              e.emit_branch(:bcond, onward, cond: :ne)         # neither: nothing to do
            end

            e.emit(ASM.load_immediate(ACC, EFFECT_SOUNDING))  # asked for: from its first frame
            e.emit(ASM.str_offset(ACC, slot, EFFECT_STATE))
            e.emit(ASM.load_immediate(frame, 0))
            @effect_lanes.each_index do |number|
              e.emit(ASM.ldr_offset(ACC, entry, EFFECT_STARTS + (4 * number)))
              e.emit(ASM.str_offset(ACC, slot, EFFECT_CURSORS + (4 * number)))
            end
            e.emit_branch(:b, play)

            e.place_label(sounding)
            emit_effect_left_while_starting(frame, slot, onward) if @effect_clock_step
            e.emit(ASM.ldr_offset(frame, slot, EFFECT_FRAME))
            e.emit(ASM.ldr_offset(ACC, entry, EFFECT_LENGTH))
            e.emit(ASM.cmp_reg(frame, ACC))
            e.emit_branch(:bcond, play, cond: :lt)
            e.place_label(stop)
            e.emit(ASM.load_immediate(ACC, 0))                # at its end
            e.emit(ASM.str_offset(ACC, slot, EFFECT_STATE))
            emit_release_effect_voices(rank)
            e.emit_branch(:b, onward)

            e.place_label(play)
            @effect_lanes.each_with_index do |lane, number|
              skip = e.gensym
              e.emit(ASM.ldr_offset(cursor, slot, EFFECT_CURSORS + (4 * number)))
              e.emit(ASM.add_reg(row, base, cursor))
              e.emit(ASM.ldr(ACC, row))
              e.emit(ASM.cmp_reg(ACC, frame))
              e.emit_branch(:bcond, skip, cond: :ne)           # not due
              e.emit(ASM.add_imm(cursor, cursor, row_bytes(lane)))
              e.emit(ASM.str_offset(cursor, slot, EFFECT_CURSORS + (4 * number)))
              if lane.kind == :recorded
                emit_effect_recorded_note(lane, rank, row)
              else
                emit_take_voice(lane: lane, rank: rank, row: row, dropped: skip)
                emit_keep_voice(lane, rank, entry) if @effects_keep_voices
                if lane.kind == :wave
                  e.emit(ASM.ldr_offset(ACC, @note_waves ? row : entry, @note_waves ? wave_row_at : effect_wave_at))
                  emit_load_waveform(row)
                end
                emit_console_note(lane, row)
                emit_start_wobble(lane, row)
                emit_start_shapes(lane, row)
                emit_end_swell(lane)
                song_lane = @lanes.index(lane)
                emit_clear_held_note(song_lane) if song_lane && holds_notes?(lane)
                emit_set_speakers(lane, row)
              end
              e.place_label(skip)
            end
            e.emit(ASM.add_imm(frame, frame, 1))
            if @effect_clock_step # started by this walk: marked, for the tick's walks to leave
              started = e.gensym
              @primitives.load_var(ACC, EFFECTS_MOVE_ON)
              e.emit(ASM.cmp_imm(ACC, 0))
              e.emit_branch(:bcond, started, cond: :ne)
              e.emit(ASM.orr_imm(frame, frame, JUST_STARTED))
              e.place_label(started)
            end
            e.emit(ASM.str_offset(frame, slot, EFFECT_FRAME))
          end

          # On a driver's timer, inline at the top of an effect's step: an effect sounding moves on
          # only on a tick of the effects', and in a game whose effects start on a tick, one asked
          # for waits for one. One cut off lets its voices go on any wake.
          def emit_skip_effect_until_its_wake(onward)
            e = @emitter
            now = e.gensym
            e.emit(ASM.ldr_offset(ACC, EFFECT_SLOT, EFFECT_STATE))
            e.emit(ASM.cmp_imm(ACC, EFFECT_SOUNDING))
            if @driver_facts.starts_on_tick
              held = e.gensym
              e.emit_branch(:bcond, held, cond: :eq)
              e.emit(ASM.cmp_imm(ACC, EFFECT_ASKED))
              e.emit_branch(:bcond, now, cond: :ne)
              e.place_label(held)
            else
              e.emit_branch(:bcond, now, cond: :ne)
            end
            @primitives.load_var(ACC, DriverTimer::EFFECT_TICK)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, onward, cond: :eq)
            e.place_label(now)
          end

          # An effect asked for again while it sounded has let its voices go: where this wake is
          # no tick, it waits for one as one asked for.
          def emit_leave_restart_for_tick(onward)
            e = @emitter
            ticks = e.gensym
            @primitives.load_var(ACC, DriverTimer::EFFECT_TICK)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, ticks, cond: :ne)
            e.emit(ASM.load_immediate(ACC, EFFECT_ASKED))
            e.emit(ASM.str_offset(ACC, EFFECT_SLOT, EFFECT_STATE))
            e.emit_branch(:b, onward)
            e.place_label(ticks)
          end

          # A bit of EFFECT_FRAME, with the effects on a timer, on an effect started by this frame's first
          # walk (#emit_effects_walk): the tick's walks of that frame leave it, so a tick falling in the
          # frame it starts on, too soon after its start, never moves it on, and its first note lasts
          # past the frame (Reference::Player#play_effects_first_pass). The next frame's first walk takes
          # the bit off. Kept in the frame rather than the state, which the game reads as it asks.
          JUST_STARTED = 0x4000_0000

          # Inline, for an effect sounding, with the effects on a timer: on to +onward+ in the first walk
          # of a frame (EFFECTS_MOVE_ON nought), taking JUST_STARTED off where it is on; on to
          # +onward+ in a tick's walk for one that has it. +frame+ is free.
          def emit_effect_left_while_starting(frame, slot, onward)
            e = @emitter
            ticking = e.gensym
            @primitives.load_var(ACC, EFFECTS_MOVE_ON)
            e.emit(ASM.ldr_offset(frame, slot, EFFECT_FRAME))
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, ticking, cond: :ne)
            e.emit(ASM.bic_imm(frame, frame, JUST_STARTED))
            e.emit(ASM.str_offset(frame, slot, EFFECT_FRAME))
            e.emit_branch(:b, onward)
            e.place_label(ticking)
            e.emit(ASM.tst_imm(frame, JUST_STARTED))
            return e.emit_branch(:bcond, onward, cond: :ne) unless @effect_tempo_step

            # On a driver's interrupt, a tick on a later interrupt than the first moves it on.
            moving = e.gensym
            e.emit_branch(:bcond, moving, cond: :eq)
            @primitives.load_var(ACC, STARTED_MOVE_ON)
            e.emit(ASM.cmp_imm(ACC, 0))
            e.emit_branch(:bcond, onward, cond: :eq)
            e.emit(ASM.bic_imm(frame, frame, JUST_STARTED))
            e.emit(ASM.str_offset(frame, slot, EFFECT_FRAME))
            e.place_label(moving)
          end

          # Where an effect's waveform sits in its entry, after where its lanes start — and how
          # long an entry is.
          def effect_wave_at = EFFECT_STARTS + (4 * @effect_lanes.size)
          def effect_keeps_at = effect_wave_at + (effect_names_waveform? ? 4 : 0)
          def effect_entry_bytes = effect_keeps_at + (@effects_keep_voices ? 4 : 0)

          # Does an effect's entry name its waveform? In a game whose effects play the wave voice, unless
          # its wave notes name waveforms, when each wave row names its own (#row_waveform).
          def effect_names_waveform? = @effect_waves && !@note_waves

          # The row at +row+ is about to be written to the wave voice, with its waveform in ACC: a
          # note loads that waveform first if it is not the one there, and a rest loads nothing. A
          # note starts the voice and a rest does not, so the bit that starts it marks which.
          def emit_load_waveform(row)
            rest = @emitter.gensym
            @emitter.emit(ASM.load_halfword_offset(TMP, row, ROW_PITCH_AT))
            @emitter.emit(ASM.tst_imm(TMP, 0x8000))
            @emitter.emit_branch(:bcond, rest, cond: :eq)
            if listing?
              emit_listed_write(EffectStrikes::IO_START + EffectStrikes::WAVEFORM)
            elsif upload_wave_in_interrupt?
              emit_call_interrupt_routine(UPLOAD_WAVE)
            else
              @emitter.emit_branch(:bl, UPLOAD_WAVE)
            end
            @emitter.place_label(rest)
          end

          # Load the waveform at offset ACC in the score (r2) into wave RAM, unless it is there
          # already (WAVE_LOADED). Keeps every register but r0, r1 and r12.
          def emit_upload_wave_routine
            e = @emitter
            loaded = e.gensym
            e.place_label(UPLOAD_WAVE)
            @primitives.load_var(TMP, WAVE_LOADED)
            e.emit(ASM.cmp_reg(ACC, TMP))
            e.emit_branch(:bcond, loaded, cond: :eq)
            @primitives.store_var(ACC, WAVE_LOADED)
            e.emit(ASM.push(*WAVE_COPY_REGS))
            e.emit(ASM.add_reg(WAVE_COPY_REGS.first, 2, ACC))
            emit_copy_waveform(WAVE_COPY_REGS.first)
            e.emit(ASM.pop(*WAVE_COPY_REGS))
            e.place_label(loaded)
            e.emit(ASM.return)
          end

          # Every voice the effect of rank +rank+ still holds goes quiet and is free: a console voice
          # whose holder is still that rank, and its recorded lanes' mixer voices.
          def emit_release_effect_voices(rank)
            @effect_lanes.each do |lane|
              next emit_effect_voice_off(lane, rank) if lane.kind == :recorded

              kept = @emitter.gensym
              @primitives.load_var(ACC, self.class.voice_rank(lane.index))
              @emitter.emit(ASM.cmp_reg(ACC, rank))
              @emitter.emit_branch(:bcond, kept, cond: :ne)    # not its voice any more
              emit_free_voice(lane)
              @emitter.place_label(kept)
            end
          end

          # The registers an effect's step keeps across a call into the mixer, which uses most
          # of them: the score, the table's end, the cursor, the frame, the slot, the entry, the
          # rank, the row and the rank it plays down to — the numbers #emit_sound_effects_routine
          # and #emit_sound_effect_step_body name at their tops.
          EFFECT_KEEPS = [2, 3, 4, 5, EFFECT_SLOT, EFFECT_ENTRY, 9, 10, EFFECT_OUTRANKS].freeze

          # The program counter: the routine's return address, kept on the stack, is popped
          # straight into it to return.
          PC = 15

          # An effect's note on a recorded lane, in the row at +row+: played the way a song's is
          # (#emit_recorded_note), on a voice whose mark carries the effect's rank in +rank+.
          def emit_effect_recorded_note(lane, rank, row)
            mark, at = 8, 3
            @emitter.emit(ASM.push(*EFFECT_KEEPS))
            @emitter.emit(ASM.mov_reg(at, row))
            @emitter.emit(ASM.mov_reg(mark, rank))
            @mixer.emit_ranked_mark(mark, lane.index)
            emit_recorded_note(lane: lane.index)
            @emitter.emit(ASM.pop(*EFFECT_KEEPS))
          end

          # At an effect's end, its recorded lane lets go of the voice it still has, if it has one —
          # a note with a shape falling away rather than stopping, the same as at a rest.
          def emit_effect_voice_off(lane, rank)
            @emitter.emit(ASM.push(EFFECT_SLOT, EFFECT_ENTRY))
            @emitter.emit(ASM.mov_reg(8, rank))
            @mixer.emit_ranked_mark(8, lane.index)
            @mixer.emit_music_voice_off
            @emitter.emit(ASM.pop(EFFECT_SLOT, EFFECT_ENTRY))
          end

          # +reg+ = the mark a voice of the tune's recorded lane +lane+ carries, for the mixer's
          # voice routines: its own number, and in a game whose sound effects play recordings,
          # the lane alone, with no rank.
          #
          # The rank is put on in the routine, not here. A mark there is the tune's rank above
          # the lane, and the rank is a variable, so working it out took a read and three
          # instructions — at every place a recorded part starts a note, rests or goes quiet,
          # written out again for every recorded part of every tune, so the routine that answers
          # the display grew with the number of recorded parts the day one sound effect played a
          # recording. The routine works it out once (Mixer#emit_rank_song_mark), and a mark
          # with no rank is how it knows to: every rank sits above the lane's bits.
          def emit_song_mark(reg, lane)
            @emitter.emit(ASM.load_immediate(reg, @mixer.ranks_song_marks? ? lane : Mixer.music_owner(lane)))
          end

          # May the note in +row+, of rank +rank+, sound on +lane+'s VOICE? When whoever holds the
          # voice outranks it, on to +dropped+. Otherwise it holds the voice while it sounds
          # (IR::Tunes.note_sounds?), and a rest — a row whose volume is 0 — lets it go. On a square
          # or the noise voice a note at volume 0 that swells up sounds too: its control sets the
          # voice counts its volume up (bit 11) by a step above nought (bits 8 to 10), which is bits
          # 8 to 11 together above 0x800.
          def emit_take_voice(lane:, rank:, row:, dropped:)
            holder = self.class.voice_rank(lane.index)
            @primitives.load_var(ACC, holder)
            @emitter.emit(ASM.cmp_reg(ACC, rank))
            @emitter.emit_branch(:bcond, dropped, cond: :gt)
            @emitter.emit(ASM.load_halfword_offset(ACC, row, 4))
            @emitter.emit(ASM.tst_imm(ACC, 0xF000))
            @emitter.emit(ASM.mov_reg(TMP, rank)) unless rank == TMP
            if @swells_from_nothing && %i[square noise].include?(lane.kind)
              sounding = @emitter.gensym
              @emitter.emit_branch(:bcond, sounding, cond: :ne)
              @emitter.emit(ASM.and_imm(ACC, ACC, 0xF00))
              @emitter.emit(ASM.cmp_imm(ACC, 0x800))
              @emitter.emit(ASM.mov_imm_cond(:ls, TMP, 0))
              @emitter.place_label(sounding)
            else
              @emitter.emit(ASM.mov_imm_cond(:eq, TMP, 0))
            end
            @primitives.store_var(TMP, holder)
          end

          # An effect that asks for it holds +lane+'s voice through a rest or a silent note, until it
          # ends: its entry's word marks it, and #emit_take_voice has just found that it may.
          def emit_keep_voice(lane, rank, entry)
            lets_go = @emitter.gensym
            @emitter.emit(ASM.ldr_offset(ACC, entry, effect_keeps_at))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, lets_go, cond: :eq)
            @primitives.store_var(rank, self.class.voice_rank(lane.index))
            @emitter.place_label(lets_go)
          end

          # Silence +lane+'s voice, and nobody holds it.
          def emit_free_voice(lane)
            emit_register_writes(console_note(lane, SILENCE, 0, 0))
            emit_stop_wobble(lane)
            emit_end_shapes(lane)
            emit_end_swell(lane)
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, self.class.voice_rank(lane.index))
          end

          # Wait for the vertical blank — the brief pause between drawn frames, the safe
          # moment to change what's on screen. Rather than spin reading the scanline
          # counter, we ask the BIOS to sleep the CPU until the next VBlank interrupt
          # (VBlankIntrWait). The interrupt itself was armed once at boot (emit_irq_setup),
          # so this is a single instruction; the CPU draws no power while it waits.
          def emit_wait_vblank(_node = nil)
            # What the pass has left to finish goes first, in time the console would otherwise
            # spend asleep (see the end_of_pass the lowering hands over).
            @end_of_pass.call
            # ...the light's rows among it, so the gap is left for what has to be written there
            # (see Raster#emit_stage_light_rows).
            @raster.emit_light_rows_at_pass_end if @raster.light_rows_routine?
            emit_requests_published
            @bookkeeping&.emit_pass_ended
            # ...the colours it worked out, copied now where the gap is on, and otherwise by the next one's interrupt.
            @placement.emit_palette_pass_ended
            # ...unless the pass ran late and its screen asks to show its page at once.
            shown_late = @emitter.gensym
            @drawing.emit_skip_wait_for_late_page(shown_late)
            @emitter.note_pass_wait(:begun) # the wait itself, which a page shown late skips
            @emitter.emit(ASM.swi(SWI_VBLANK_INTR_WAIT << 16))
            @emitter.place_label(shown_late)
            @emitter.note_pass_wait(:woke)
            @placement.emit_palette_pass_begun
            emit_sound_pass_begun
            # The gap's writes start, and the mix at the first line waits for them (see
            # Mixer::GAP_WRITES_RUNNING).
            @mixer.emit_gap_writes_started if @mix_waits_for_gap.call
            @bookkeeping&.emit_frames_taken
            @driver&.emit_pass_started

            # How many frames the pass that just ended really took. First thing after the wait,
            # because everything below is entitled to ask — and it is the difference between two
            # marks, so it has to be taken before anything else moves either of them. A timer's
            # handler that waits reads the last pass's marks and presses, so those are pushed first
            # (see FrameBoundaryCalls#emit_push_last_pass_reads).
            @boundary_calls.emit_push_last_pass_reads
            @frames.emit_frame_step

            # The next slice of mixed sound, and the tune's next frame, were both done by the
            # screen's own interrupt, which is what just woke us — not here. See the vblank
            # handler in #emit_irq_handler: sound is played by a clock the game does not own, so
            # it cannot be moved on once per pass of a loop whose length the game decides.

            # A new pass begins now, so it takes the button presses the screen's interrupt
            # collected since the last one (see Expressions#emit_latch_presses).
            @expressions.emit_latch_presses if @uses_pressed.call

            # The picture was held off while the game set up, and nothing is being drawn now, so
            # it goes on here — see Drawing#initial_forced_blank_bit.
            @drawing.emit_end_forced_blank

            # This is the safe moment to swap pages when a buffered scene is live:
            # show the frame just drawn and hand the program the other page. Which mode
            # is live can change frame to frame, so the flip is decided at run time.
            @drawing.emit_flip_if_buffered if @any_buffered.call

            # This is the safe moment to point the copier back at the top of the table it
            # just walked down, ready for the frame that starts when we leave. It goes
            # before the table is refilled, and not after: stopping and restarting the
            # engine is only harmless while nothing is being drawn, and a heavy fill can run
            # on past the end of this gap.
            @raster.emit_rearm_row_bend_copiers if @raster.copies_row_bends?

            # Nothing is being drawn now, so this is where a frame is settled: work out
            # where every row of a bending background sits, from the game's variables as
            # they stand — the same ones the sprites are about to be placed from, so the
            # bend and everything standing on it show the same frame. (Nothing here when no
            # background bends, or when a program with no frame runs its block per line.)
            #
            # A timer's handler that waits runs first, as the interpreter runs the timers' handlers
            # before it works the bends out (Reference#advance_frame). Each saves the state of the
            # routines it can call while the game is inside them (see FrameBoundaryCalls).
            emit_waiting_handlers_run { @boundary_calls.emit_waiting_handlers }
            # After the handlers, which see the count the last pass saw, and before anything the
            # game's own steps work out here.
            @frames.emit_hold_count if @holds_frame_count.call
            @boundary_calls.with_bend_state_saved { @raster.emit_fill_row_bend_tables } if @raster.row_bend_tables?

            # The cartridge's clock is to be read again by the pass to come, if it asks (see ClockChip).
            @clock_chip.emit_mark_copy_old
            @bookkeeping&.emit_pass_shown
          end

          # The recording of each instrument the music's notes name, in the order of its table of
          # them: a song's or an effect's voice keeps its instrument's place there (Mixer::VoiceTable).
          # Empty for a game whose music plays no recording.
          def instrument_names = (@sounding_numbers || {}).keys.map(&:name)

          private

          # The number each tune is known by — its place in .tunes_in_order, from 1.
          def assign_song_numbers!(program)
            lists = IR::Tunes.lists_played(program).reject { |_, songs| songs.empty? }
            listed = lists.values.flatten
            if listed.uniq.size < listed.size
              raise LoweringError, "a song is in more than one song list, and each song can be in one"
            end
            (listed - @songs.keys).each do |name|
              raise LoweringError, "a song list names #{name.inspect}, which is not a song"
            end
            @song_numbers = Audio.tunes_in_order(program).each.with_index(1).to_h
            @list_bases = lists.transform_values { |songs| @song_numbers.fetch(songs.first) }
            @list_sizes = lists.transform_values(&:size)
          end

          # +at+ = where tune number +playing+'s directory entry sits.
          def emit_entry_address(at, base, playing)
            @emitter.emit(ASM.lsl_imm(at, playing, @entry_shift))
            @emitter.emit(ASM.add_reg(at, base, at))
          end

          # Point every lane's cursor at its first event.
          def emit_rewind_lanes(base, at, playing)
            emit_entry_address(at, base, playing)
            @lanes.each_index do |number|
              @emitter.emit(ASM.ldr_offset(ACC, at, ENTRY_STARTS + (4 * number)))
              @primitives.store_var(ACC, self.class.music_cursor(number))
            end
          end

          # A tune that played once and ended, looked at before the player catches up with the game
          # (IR::Tunes.plays_once? has the rule every backend keeps).
          #
          # While the game still names that tune and has not asked to stop, nothing plays. The first
          # such frame is the one after the tune's last, and that is where its parts go quiet —
          # the same silencing a change of tune does — and the player is left on no tune, so a
          # sound the game makes later on one of those voices is never silenced a second time.
          #
          # Anything else the game asked for forgets the end and falls through, where it is caught up
          # with as usual: another tune, no tune, or a stop and the same tune named again, which
          # starts it from its first note.
          #
          # It costs a game with such a tune a load and a compare each frame, and a game with
          # none of them nothing.
          def emit_keep_ended_tune_silent(base:, at:, wanted:, scratch:, playing:, done:)
            none = @emitter.gensym
            forget = @emitter.gensym
            @primitives.load_var(ACC, MUSIC_ENDED)
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq)
            @emitter.emit(ASM.cmp_reg(wanted, ACC))
            @emitter.emit_branch(:bcond, forget, cond: :ne)
            emit_branch_on_unseen_stop(forget)

            @emitter.emit(ASM.cmp_imm(playing, 0))
            @emitter.emit_branch(:bcond, done, cond: :eq) # silenced on an earlier frame
            @emitter.emit_load_data_address(base, MUSIC_SCORE)
            emit_tune_step(TUNE_SILENCE) { emit_silence_tune(base, at, scratch, playing) }
            @emitter.emit(ASM.load_immediate(playing, 0))
            @primitives.store_var(playing, MUSIC_PLAYING)
            @emitter.emit_branch(:b, done)

            @emitter.place_label(forget)
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, MUSIC_ENDED)
            @emitter.place_label(none)
          end

          # Go to +label+ when the game has called stop_music since the player last acted on one.
          # Nothing, in a game that never calls it.
          def emit_branch_on_unseen_stop(label)
            return unless @counts_stops

            @primitives.load_var(ACC, MUSIC_STOPS)
            @primitives.load_var(TMP, MUSIC_STOPS_SEEN)
            @emitter.emit(ASM.cmp_reg(ACC, TMP))
            @emitter.emit_branch(:bcond, label, cond: :ne)
          end

          # At the end of a tune that plays once: note which tune ended and go no further. Its
          # last frame's notes are left sounding for that frame, as a tune that comes round
          # leaves them. +at+ holds the tune's directory entry.
          def emit_store_ended_tune(at, playing, onward)
            round = @emitter.gensym
            @emitter.emit(ASM.ldr_offset(ACC, at, ENTRY_LOOP))
            @emitter.emit(ASM.cmp_imm(ACC, ENTRY_PLAYS_ONCE))
            @emitter.emit_branch(:bcond, round, cond: :ne)
            @primitives.store_var(playing, MUSIC_ENDED)
            @emitter.emit_branch(:b, onward)
            @emitter.place_label(round)
          end

          # At the end of a tune that loops from a point: back to its loop frame, with each lane
          # at the event it carries on from (see IR::Tunes#loop_passes). Both come out of the tune's
          # loop table, so the player does nothing here that it does not do going back to the top
          # — and a tune that loops from its start has no table, and falls through to that.
          # +at+ holds the tune's directory entry.
          def emit_loop_back(base, at, frame, onward)
            top = @emitter.gensym
            @emitter.emit(ASM.ldr_offset(ACC, at, ENTRY_LOOP))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, top, cond: :eq)   # no table: it loops from its start
            @emitter.emit(ASM.add_reg(at, base, ACC))
            @emitter.emit(ASM.ldr(frame, at))              # the frame it goes back to
            @lanes.each_index do |number|
              @emitter.emit(ASM.ldr_offset(ACC, at, 4 + (4 * number)))
              @primitives.store_var(ACC, self.class.music_cursor(number))
            end
            @emitter.emit_branch(:b, onward)
            @emitter.place_label(top)
          end

          # Put the new tune's waveform in wave RAM, on the frame the tune changes and nowhere
          # else.
          #
          # The wave voice loops a short waveform — that is what makes it rounder than a square
          # wave — and the waveform belongs to the part, so it changes only when the tune does.
          # Uploaded here, a note on that voice costs the same two register writes a square note
          # does; uploaded per note it would cost this every frame the part played one. A tune
          # with no part on the wave voice has no waveform, and nothing is written.
          #
          # Both banks get it, which is the console's own trap: wave RAM is two banks, the voice
          # loops one and the CPU can reach the other, so a table written to the bank being
          # played is not heard. Writing both means whichever it loops, it loops this one.
          # +at+ holds the tune's directory entry. Uses r7-r10 and ACC/TMP, all free here.
          #
          # A game whose sound effects play the wave voice does not do this, since an effect may
          # hold the voice as the tune changes: see WAVE_LOADED.
          def emit_upload_wavetable(base, at, playing)
            none = @emitter.gensym
            emit_entry_address(at, base, playing)
            @emitter.emit(ASM.ldr_offset(ACC, at, ENTRY_WAVE))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, none, cond: :eq) # this tune plays no waveform
            @emitter.emit(ASM.add_reg(WAVE_COPY_REGS.first, base, ACC))
            emit_copy_waveform(WAVE_COPY_REGS.first)
            @emitter.place_label(none)
          end

          # Copy the waveform at the address in +source+ into both banks of wave RAM, and switch the
          # voice on. Uses the other WAVE_COPY_REGS and ACC/TMP.
          def emit_copy_waveform(source)
            _, dest, walk, left = WAVE_COPY_REGS
            WAVE_BANKS.each do |bank|
              copy = @emitter.gensym
              @emitter.write_reg16(REG_SOUND3CNT_L, bank) # the CPU reaches this bank
              @emitter.emit(ASM.mov_reg(walk, source))
              @emitter.emit(ASM.load_immediate(dest, REG_WAVE_RAM))
              @emitter.emit(ASM.load_immediate(left, WAVE_HALFWORDS))
              @emitter.place_label(copy)
              @emitter.emit(ASM.load_halfword(ACC, walk))
              @emitter.emit(ASM.store_halfword(ACC, dest))
              @emitter.emit(ASM.add_imm(walk, walk, 2))
              @emitter.emit(ASM.add_imm(dest, dest, 2))
              @emitter.emit(ASM.subs_imm(left, left, 1))
              @emitter.emit_branch(:bcond, copy, cond: :ne)
            end
            @emitter.write_reg16(REG_SOUND3CNT_L, WAVE_ON)
          end

          # Which bank of wave RAM the CPU reaches, and the value that switches the voice on
          # over one 32-sample bank.
          WAVE_BANKS = [0x0000, 0x0040].freeze
          WAVE_ON = 0x0080

          # Silence every lane tune number +playing+ uses, and nothing when no tune is playing.
          # Only its own lanes: the second square channel is also the one sound effects play on,
          # and a one-part tune ending must not cut a beep off.
          def emit_silence_tune(base, at, lanes_used, playing)
            quiet = @emitter.gensym
            @emitter.emit(ASM.cmp_imm(playing, 0))
            @emitter.emit_branch(:bcond, quiet, cond: :eq)
            emit_entry_address(at, base, playing)
            @emitter.emit(ASM.ldr_offset(lanes_used, at, ENTRY_LANES_USED)) # one bit for each lane it uses
            @lanes.each_with_index do |lane, number|
              unused = @emitter.gensym
              @emitter.emit(ASM.tst_imm(lanes_used, 1 << number))
              @emitter.emit_branch(:bcond, unused, cond: :eq)
              emit_silence_lane(lane, number)
              @emitter.place_label(unused)
            end
            @emitter.place_label(quiet)
          end

          # A lane the console plays goes quiet with a rest on its own channel — which is the
          # rest row that lane would have played, so nothing new is decided here. A recorded
          # lane goes quiet by switching off the mixer voice carrying its mark, if it still has
          # one.
          def emit_silence_lane(lane, number)
            if lane.kind == :recorded
              emit_clear_held_note(number) if holds_notes?(lane)
              emit_song_mark(8, lane.index)
              @mixer.emit_music_voice_off
            elsif !shared_lane?(lane)
              emit_register_writes(console_note(lane, SILENCE, 0, 0))
              emit_stop_wobble(lane)
              emit_end_shapes(lane)
              emit_end_swell(lane)
              emit_clear_held_note(number) if holds_notes?(lane)
            else
              # A voice a sound effect holds is the effect's, and is left alone: its rank's bottom
              # half is not 0 (IR::Tunes.song_rank).
              emit_clear_held_note(number) if holds_notes?(lane)
              kept = @emitter.gensym
              @primitives.load_var(ACC, self.class.voice_rank(lane.index))
              @emitter.emit(ASM.lsl_imm(ACC, ACC, IR::Tunes::RANK_SHIFT))
              @emitter.emit(ASM.cmp_imm(ACC, 0))
              @emitter.emit_branch(:bcond, kept, cond: :ne)
              emit_free_voice(lane)
              @emitter.place_label(kept)
            end
          end

          # The registers the music volume is worked out in, all free in the player's interrupt:
          # the level, a lane's held note, and two to work its register values out in.
          LEVEL_REG = 11
          NOTE_REG = 7
          WORK_REG = 8
          WRITE_REG = 9

          # Whether a lane keeps the note it is holding, for setting it to a new volume. The noise
          # voice does not: a drum hit rings and fades by itself, and striking it again at a new
          # volume would be a second hit, so a new level waits for the next one.
          #
          # A recorded lane keeps its note's loudness (0..IR::Tunes::MIX_FULL) rather than register
          # values, and 0 for a rest.
          def holds_notes?(lane) = @scales && %i[square wave recorded].include?(lane.kind)

          # The wave voice's volumes, looked up by a volume of 0..15: it has five, and a note sets
          # the one nearest (Sound.wave_level). A table rather than arithmetic, since
          # nearest-of-five is a divide.
          MUSIC_WAVE_LEVELS = :__music_wave_levels

          def wave_levels_blob
            (0..15).map { |volume| GameBoySound::WAVE_VOLUMES.fetch(VBlank::Audio::Sound.wave_level(volume)) }
                   .pack("v*")
          end

          # Where a wave row keeps its written volume, in a game that moves the music volume. The
          # register value names one of five volumes, and sixteen do not come back out of five —
          # so the 0..15 rides along in four bits of the same value that the voice does not read.
          WAVE_VOLUME_SHIFT = 8

          # A held note that is really sounding: its written volume is not 0. Where those four
          # bits sit is the one thing that differs between the two voices.
          def sounding_mask(lane) = lane.kind == :wave ? 0xF << WAVE_VOLUME_SHIFT : 0xF000

          # The note in NOTE_REG is what lane +number+ holds now — unless it is a square note that
          # fades, swells or slides by itself, which is left to it as a drum hit is
          # (IR::Tunes.changes_by_itself?): the step the voice counts by is in bits 8 to 10, a slide's
          # shift (never 0 in a slide) in bits 0 to 2 (#packed_with_slide), and a held note of nothing is
          # no note.
          def emit_hold_note(lane, number)
            unless @fades && lane.kind == :square
              return @primitives.store_var(NOTE_REG, self.class.music_note(number))
            end

            @emitter.emit(ASM.mov_reg(ACC, NOTE_REG))
            @emitter.emit(ASM.tst_imm(ACC, 0x0700))
            @emitter.emit(ASM.mov_imm_cond(:ne, ACC, 0))
            if slides_on?(lane)
              @emitter.emit(ASM.tst_imm(ACC, SLIDE_SHIFT_BITS))
              @emitter.emit(ASM.mov_imm_cond(:ne, ACC, 0))
            end
            @primitives.store_var(ACC, self.class.music_note(number))
          end

          def emit_clear_held_note(number)
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, self.class.music_note(number))
          end

          # The game has moved the music volume since the player last looked: every lane holding a
          # note sets it to the new level — a square lane by starting it again, the wave voice
          # and a recorded part's mixer voice while they play — before any lane plays this
          # frame's notes, which is the order the interpreter does it in. A drum hit is left to
          # ring (see #holds_notes?).
          def emit_apply_music_volume_change
            same = @emitter.gensym
            @primitives.load_var(LEVEL_REG, SoundRequests::LEVEL_HEARD)
            @primitives.load_var(ACC, MUSIC_LEVEL_APPLIED)
            @emitter.emit(ASM.cmp_reg(LEVEL_REG, ACC))
            @emitter.emit_branch(:bcond, same, cond: :eq)
            @primitives.store_var(LEVEL_REG, MUSIC_LEVEL_APPLIED)
            @lanes.each_with_index do |lane, number|
              next unless holds_notes?(lane)
              next emit_rescale_recorded_note(lane, number) if lane.kind == :recorded

              resting = @emitter.gensym
              @primitives.load_var(NOTE_REG, self.class.music_note(number))
              @emitter.emit(ASM.tst_imm(NOTE_REG, sounding_mask(lane))) # 0: a rest, or nothing yet
              @emitter.emit_branch(:bcond, resting, cond: :eq)
              emit_scaled_note(lane, starts: lane.kind == :square, as_heard: !shape_step.nil?)
              @emitter.place_label(resting)
            end
            @emitter.place_label(same)
          end

          # Start the note in NOTE_REG on a square lane at the level in LEVEL_REG. The word holds
          # the row's two register values, the control low and the pitch high; the control's top
          # four bits are the volume, which comes out as that volume times the level over
          # IR::Tunes::FULL_LEVEL (a multiply and a shift, IR::Tunes.scaled_volume) and goes back
          # in over the same four bits. The pitch is written last, because its top bit is what
          # starts the note — and starting it is what makes the voice take the new volume.
          #
          # The console's own documentation says a square voice loads its volume when a note
          # starts, and Nintendo's sound engine agrees: it writes the volume and then starts the
          # note again, every time it moves one. The emulator the tests run on takes a new volume
          # at once without that, so nothing there can tell the difference — the start is here
          # for the console.
          #
          # The wave voice is the other shape of the same thing. Its written volume is the four
          # bits WAVE_VOLUME_SHIFT keeps it in, the level scales it the same way, and what goes to
          # the register is the nearest of the voice's five volumes, out of a table — with the
          # bits below them kept, so the written volume is still there next time. It takes a new
          # volume while it plays, so a held note is not started again (+starts:+ false); a new
          # note is, the same as always.
          #
          # +as_heard+ strikes a square's held note at the duty and the pitch its shapes and wobble
          # have it at, not those it was written with: for a strike on a wake that need not step
          # them again (#emit_wake_shape_frames).
          def emit_scaled_note(lane, starts: true, as_heard: false)
            regs = music_voice_regs(lane)
            if slides_on?(lane)
              @emitter.emit(ASM.mov_reg(ACC, NOTE_REG))
              emit_slide
            else
              emit_clear_sweep(regs)
            end
            wave = lane.kind == :wave
            @emitter.emit(ASM.lsr_imm(WORK_REG, NOTE_REG, wave ? WAVE_VOLUME_SHIFT : 12))
            @emitter.emit(ASM.and_imm(WORK_REG, WORK_REG, 0xF))      # the written volume
            emit_scaled_loudness(WORK_REG)                           # ...times the level, over sixteen
            wave ? emit_nearest_wave_volume : emit_square_volume
            emit_current_duty(lane) if as_heard && shapes_on?(lane)
            @emitter.emit(ASM.load_immediate(TMP, regs[:reg_a]))
            @emitter.emit(ASM.store_halfword(WRITE_REG, TMP))
            return unless starts

            @emitter.emit(ASM.lsr_imm(WRITE_REG, NOTE_REG, 16))
            emit_current_pitch(lane) if as_heard && wobbles_on?(lane) && lane.kind == :square
            @emitter.emit(ASM.load_immediate(TMP, regs[:reg_b]))
            @emitter.emit(ASM.store_halfword(WRITE_REG, TMP))
          end

          # The duty in WRITE_REG, a square's control value, made the one the note's shapes gave it
          # last: that of the frame before the next. A note on its first frame, or of one shape,
          # keeps the one it was written with.
          def emit_current_duty(lane)
            var = ->(what) { self.class.shapes_var(lane.index, what) }
            written = @emitter.gensym
            @primitives.load_var(WORK_REG, var.call(:bits))
            @emitter.emit(ASM.tst_imm(WORK_REG, SHAPES_STEP))
            @emitter.emit_branch(:bcond, written, cond: :eq)
            @primitives.load_var(ACC, var.call(:frame))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, written, cond: :eq)
            @emitter.emit(ASM.sub_imm(ACC, ACC, 1))
            emit_duty_of_frame
            @emitter.emit(ASM.bic_imm(WRITE_REG, WRITE_REG, 3 << 6))
            @emitter.emit(ASM.orr_reg_lsl(WRITE_REG, WRITE_REG, WORK_REG, 0))
            @emitter.place_label(written)
          end

          # WORK_REG, a note's shapes, made the duty of the frame in ACC, where it sits in a
          # square's control register.
          def emit_duty_of_frame
            @emitter.emit(ASM.and_imm(TMP, ACC, VBlank::Audio::Duty::FRAMES - 1))
            @emitter.emit(ASM.add_reg(TMP, TMP, TMP)) # two bits a frame
            @emitter.emit(ASM.mov_reg_lsr_reg(WORK_REG, WORK_REG, TMP))
            @emitter.emit(ASM.and_imm(WORK_REG, WORK_REG, 3))
            @emitter.emit(ASM.lsl_imm(WORK_REG, WORK_REG, 6))
          end

          # The pitch in WRITE_REG, a square's pitch value, made the one its wobble has it at, once
          # the wobble's wait is over.
          def emit_current_pitch(lane)
            var = ->(what) { self.class.wobble_var(lane.index, what) }
            written = @emitter.gensym
            @primitives.load_var(WORK_REG, var.call(:vibrato))
            @emitter.emit(ASM.and_imm(ACC, WORK_REG, VBlank::Audio::Vibrato::FOUR_BITS))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, written, cond: :eq)
            @primitives.load_var(ACC, var.call(:wait))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, written, cond: :ne)
            emit_moved_pitch(lane, scratch: WORK_REG)
            @emitter.emit(ASM.lsr_imm(WRITE_REG, WRITE_REG, PITCH_BITS)) # the pitch is the low bits
            @emitter.emit(ASM.lsl_imm(WRITE_REG, WRITE_REG, PITCH_BITS))
            @emitter.emit(ASM.orr_reg_lsl(WRITE_REG, WRITE_REG, TMP, 0))
            @emitter.place_label(written)
          end

          # TMP = the pitch of the note on +lane+'s voice moved by its wobble's steps, never past
          # the voice's ends. +scratch+ is lost.
          def emit_moved_pitch(lane, scratch:)
            var = ->(what) { self.class.wobble_var(lane.index, what) }
            @primitives.load_var(TMP, var.call(:pitch))
            @primitives.load_var(scratch, var.call(:steps))
            @emitter.emit(ASM.add_reg(TMP, TMP, scratch))
            @emitter.emit(ASM.cmp_imm(TMP, 0))
            @emitter.emit(ASM.mov_imm_cond(:lt, TMP, 0))
            @emitter.emit(ASM.load_immediate(scratch, PITCH_MOST))
            @emitter.emit(ASM.cmp_reg(TMP, scratch))
            @emitter.emit(ASM.mov_reg_cond(:gt, TMP, scratch))
          end

          # A recorded part's note at the new level: the mixer voice sounding it, if it still has
          # one, gets the note's loudness times the level. The mixer reads a voice's loudness as
          # it mixes, so nothing is started again.
          #
          # In a game where any note has a shape the mixer reads the voice's GAIN instead, which
          # the shape pass works out each frame for a shaped note. A note with no shape has no
          # shape to work it out, so its gain is set here too, the way it was set as the note
          # started (see #emit_note_shape) — or it would play on at the old volume.
          def emit_rescale_recorded_note(lane, number)
            resting = @emitter.gensym
            @primitives.load_var(WRITE_REG, self.class.music_note(number))
            @emitter.emit(ASM.cmp_imm(WRITE_REG, 0))
            @emitter.emit_branch(:bcond, resting, cond: :eq)          # a rest, or nothing yet
            emit_song_mark(WORK_REG, lane.index)
            @mixer.emit_find_music_voice                              # r7 = its voice, or 0
            @emitter.emit(ASM.cmp_imm(NOTE_REG, 0))
            @emitter.emit_branch(:bcond, resting, cond: :eq)          # it ran out, or is falling away
            emit_scaled_loudness(WRITE_REG)
            @emitter.emit(ASM.str_offset(WRITE_REG, NOTE_REG, Mixer::SLOT_VOL))
            @mixer.emit_store_gain_unless_shaped(NOTE_REG, WRITE_REG, TMP) if @mixer.shapes_notes?
            @emitter.place_label(resting)
          end

          # +reg+ = the loudness in it times the music volume, over sixteen. The level is read
          # again here rather than trusted to still be in its register, because finding a note a
          # voice uses that register too.
          def emit_scaled_loudness(reg)
            @primitives.load_var(LEVEL_REG, SoundRequests::LEVEL_HEARD)
            @emitter.emit(ASM.mul(reg, LEVEL_REG, reg))
            @emitter.emit(ASM.lsr_imm(reg, reg, IR::Tunes::LEVEL_SHIFT))
          end

          # WRITE_REG = the square control in NOTE_REG with the volume in WORK_REG over its top
          # four bits.
          def emit_square_volume
            @emitter.emit(ASM.lsl_imm(WRITE_REG, NOTE_REG, 20))
            @emitter.emit(ASM.lsr_imm(WRITE_REG, WRITE_REG, 20))
            @emitter.emit(ASM.orr_reg_lsl(WRITE_REG, WRITE_REG, WORK_REG, 12))
          end

          # WRITE_REG = the wave control in NOTE_REG with its top three bits — the voice's volume —
          # replaced by the nearest of the five to the volume in WORK_REG.
          def emit_nearest_wave_volume
            @emitter.emit_load_data_address(WRITE_REG, MUSIC_WAVE_LEVELS)
            @emitter.emit(ASM.lsl_imm(WORK_REG, WORK_REG, 1))
            @emitter.emit(ASM.add_reg(WRITE_REG, WRITE_REG, WORK_REG))
            @emitter.emit(ASM.load_halfword(WORK_REG, WRITE_REG))
            @emitter.emit(ASM.lsl_imm(WRITE_REG, NOTE_REG, 19))
            @emitter.emit(ASM.lsr_imm(WRITE_REG, WRITE_REG, 19))
            @emitter.emit(ASM.orr_reg(WRITE_REG, WRITE_REG, WORK_REG))
          end

          # Play one lane's next event, if it is due on this frame.
          def emit_play_lane(lane, number, base, at, cursor, frame)
            skip = @emitter.gensym
            @primitives.load_var(cursor, self.class.music_cursor(number))
            @emitter.emit(ASM.add_reg(at, base, cursor))      # the row it points at
            @emitter.emit(ASM.ldr(ACC, at))                   # the frame it is due
            @emitter.emit(ASM.cmp_reg(ACC, frame))
            @emitter.emit_branch(:bcond, skip, cond: :ne)     # not yet — leave the lane alone

            if shared_lane?(lane)
              # A sound effect holding the voice with a higher rank: the part carries on in time,
              # silent here, and is heard again from its next note once the voice is free.
              dropped = @emitter.gensym
              @primitives.load_var(TMP, MUSIC_RANK)
              emit_take_voice(lane: lane, rank: TMP, row: at, dropped: dropped)
              heard = @emitter.gensym
              @emitter.emit_branch(:b, heard)
              @emitter.place_label(dropped)
              @emitter.emit(ASM.add_imm(cursor, cursor, row_bytes(lane)))
              @primitives.store_var(cursor, self.class.music_cursor(number))
              @emitter.emit_branch(:b, skip)
              @emitter.place_label(heard)
            end
            if lane.kind == :wave && @note_waves
              @emitter.emit(ASM.ldr_offset(ACC, at, wave_row_at))
              emit_load_waveform(at)
            elsif lane.kind == :wave && @effect_waves
              @primitives.load_var(ACC, MUSIC_WAVE)
              emit_load_waveform(at)
            end

            if lane.kind == :recorded
              emit_recorded_note(lane: lane.index, number: number)
              @emitter.emit(ASM.add_imm(cursor, cursor, RECORDED_ROW))
            elsif @scales
              @emitter.emit(ASM.ldr_offset(NOTE_REG, at, 4))           # both register values
              emit_hold_note(lane, number) if holds_notes?(lane)
              emit_scaled_note(lane)
              emit_start_swell(lane)
              emit_start_wobble(lane, at)
              emit_start_shapes(lane, at)
              emit_set_speakers(lane, at)
              @emitter.emit(ASM.add_imm(cursor, cursor, row_bytes(lane)))
            else
              emit_console_note(lane, at)
              emit_start_wobble(lane, at)
              emit_start_shapes(lane, at)
              emit_set_speakers(lane, at)
              @emitter.emit(ASM.add_imm(cursor, cursor, row_bytes(lane)))
            end
            @primitives.store_var(cursor, self.class.music_cursor(number))
            @emitter.place_label(skip)
          end

          # Copy the row's two register values onto whichever voice the console plays itself.
          # The row was worked out at build time, so this is the same handful of instructions
          # for a square note, a wave note and a drum hit alike.
          def emit_console_note(lane, at)
            regs = music_voice_regs(lane)
            if slides_on?(lane)
              @emitter.emit(ASM.ldr_offset(ACC, at, 4)) # both register values
              emit_slide
            else
              emit_clear_sweep(regs)
            end
            [[4, regs[:reg_a]], [6, regs[:reg_b]]].each do |offset, addr|
              @emitter.emit(ASM.load_halfword_offset(ACC, at, offset))
              emit_voice_write(addr)
            end
          end

          # The halfword in ACC written to the voice's register at +address+: listed in a tick's pass;
          # for the tune's note in a game that strikes, after what the list holds of the voice
          # (EffectStrikes::AFTER_VOICE); otherwise now.
          def emit_voice_write(address)
            return emit_listed_write(address) if listing?

            @emitter.emit(ASM.load_immediate(TMP, address))
            if striking?
              emit_call_interrupt_routine(EffectStrikes::AFTER_VOICE)
            else
              @emitter.emit(ASM.store_halfword(ACC, TMP))
            end
          end

          # Channel 1's sweep, cleared before each note it plays so the trigger lands last.
          def emit_clear_sweep(regs)
            regs[:const].each do |addr, value|
              @emitter.emit(ASM.load_immediate(ACC, value))
              emit_voice_write(addr)
            end
          end

          # Whether this lane's notes can slide: the first square voice, in a game where one does.
          def slides_on?(lane) = @slides && lane.kind == :square && lane.index == 1

          # A wobbling note, as the player keeps it between frames, by the voice it is on: its
          # vibrato (Audio::Vibrato#bits, nought when the voice holds still), its own pitch value,
          # and where its wobble is (IR::Tunes::Wobble — the frames still to wait, the frames the
          # swing it is in has left, whether that swing is the one above, and the steps it moves).
          def self.wobble_var(channel, what) = :"__wobble_#{what}_#{channel}"

          # Whether this lane's notes can wobble: a square voice or the wave voice, in a game where
          # a note does.
          def wobbles_on?(lane) = @wobbles && %i[square wave].include?(lane.kind)

          # The note in the row at +row+, just written to +lane+'s voice, is the one the voice
          # wobbles now — or, saying no vibrato, holds still. Starting, it has moved nothing.
          def emit_start_wobble(lane, row)
            return unless wobbles_on?(lane)

            var = ->(what) { self.class.wobble_var(lane.index, what) }
            @emitter.emit(ASM.ldr_offset(ACC, row, WOBBLE_AT))
            if @pans || @shape_steps || @carries # the speaker and the shapes above it are not the wobble's
              @emitter.emit(ASM.lsl_imm(ACC, ACC, 32 - PAN_SHIFT))
              @emitter.emit(ASM.lsr_imm(ACC, ACC, 32 - PAN_SHIFT))
            end
            @primitives.store_var(ACC, var.call(:vibrato))
            @emitter.emit(ASM.lsr_imm(ACC, ACC, VBlank::Audio::Vibrato::AFTER_AT))
            @primitives.store_var(ACC, var.call(:wait))
            @emitter.emit(ASM.load_halfword_offset(TMP, row, ROW_PITCH_AT))
            @emitter.emit(ASM.lsl_imm(TMP, TMP, 32 - PITCH_BITS))
            @emitter.emit(ASM.lsr_imm(TMP, TMP, 32 - PITCH_BITS)) # the pitch, without the start bit
            @primitives.store_var(TMP, var.call(:pitch))
            @emitter.emit(ASM.load_immediate(ACC, 0))
            return %i[left rising steps].each { |what| @primitives.store_var(ACC, var.call(what)) } unless @carries

            kept = @emitter.gensym
            @primitives.store_var(ACC, var.call(:steps))
            @emitter.emit(ASM.ldr_offset(TMP, row, WOBBLE_AT))
            @emitter.emit(ASM.tst_imm(TMP, KEEPS_SWING))
            @emitter.emit_branch(:bcond, kept, cond: :ne)
            %i[left rising].each { |what| @primitives.store_var(ACC, var.call(what)) }
            @emitter.place_label(kept)
          end

          # A square note's shapes, as the player keeps them between frames, by the voice it is on: its
          # shapes with SHAPES_STEP beside them (nothing when the note has one shape), and the frame
          # of the note it is on.
          def self.shapes_var(channel, what) = :"__shapes_#{what}_#{channel}"

          # Whether this lane's notes can step their shapes: a square voice, in a game where one does.
          def shapes_on?(lane) = @shape_steps && lane.kind == :square

          # The note in the row at +row+, just written to +lane+'s voice, steps its shapes from here —
          # or, a rest or a note of one shape, steps nothing. Its first frame's shape is in the
          # control value the note was written with.
          def emit_start_shapes(lane, row)
            return unless shapes_on?(lane)

            @emitter.emit(ASM.ldr_offset(ACC, row, WOBBLE_AT))
            @emitter.emit(ASM.lsr_imm(ACC, ACC, SHAPES_SHIFT))
            @emitter.emit(ASM.bic_imm(ACC, ACC, KEEPS_SWING >> SHAPES_SHIFT)) if @carries # not the shapes'
            @primitives.store_var(ACC, self.class.shapes_var(lane.index, :bits))
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, self.class.shapes_var(lane.index, :frame))
          end

          # +lane+'s voice went quiet, or the game's own sound takes it: it steps no shapes.
          def emit_end_shapes(lane)
            return unless shapes_on?(lane)

            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, self.class.shapes_var(lane.index, :bits))
          end

          # Every square note that steps its shapes given the shape of the frame it is on, at the end
          # of the interrupt's frame after the wobbles, the voices in order (Reference::Player#step_shapes).
          # A voice's tone is the two duty bits of its control register's low byte, which is written
          # alone, so neither the voice's loudness nor its note is touched, and the note is not started
          # again. A held note sounded again at a new music volume is struck in its frame's shape
          # already, where a wake need not step this (#emit_scaled_note).
          def emit_step_shapes
            channels = (@lanes + (@effect_lanes || [])).select { |lane| shapes_on?(lane) }.uniq.sort_by(&:index)
            channels.each do |lane|
              var = ->(what) { self.class.shapes_var(lane.index, what) }
              still = @emitter.gensym
              emit_skip_voice_held_still(lane, still)
              @primitives.load_var(WORK_REG, var.call(:bits))
              @emitter.emit(ASM.tst_imm(WORK_REG, SHAPES_STEP))
              @emitter.emit_branch(:bcond, still, cond: :eq)
              @primitives.load_var(ACC, var.call(:frame))
              emit_duty_of_frame
              if striking? # onto a listed strike of the voice's control, if there is one
                @emitter.emit(ASM.push(ACC))
                @emitter.emit(ASM.mov_reg(ACC, WORK_REG))
                @emitter.emit(ASM.load_immediate(TMP, music_voice_regs(lane)[:reg_a]))
                @emitter.emit_branch(:bl, EffectStrikes::FOLD_SHAPE)
                @emitter.emit(ASM.pop(ACC))
              else
                @emitter.emit(ASM.load_immediate(TMP, music_voice_regs(lane)[:reg_a]))
                @emitter.emit(ASM.strb(WORK_REG, TMP))
              end
              @emitter.emit(ASM.add_imm(ACC, ACC, 1))
              @primitives.store_var(ACC, var.call(:frame))
              @emitter.place_label(still)
            end
          end

          # A song's swelling note held under the music volume, as the player keeps it between frames,
          # by the voice it is on (IR::Tunes::Swell says how it is counted): the 64ths of a
          # second each step lasts (nothing when the voice holds none), how loud the voice has it
          # now, the 256ths of a 64th counted toward its next step, whether it is still swelling, and
          # the note's two register values, to strike it again with.
          def self.swell_var(channel, what) = :"__swell_#{what}_#{channel}"

          # Whether this lane's notes can be held under the music volume: a voice of a kind that has a
          # song's note that swells by itself, in a game that moves the music volume.
          def swells_on?(lane) = @swells&.include?(lane.kind)

          # The song's note in NOTE_REG, just written to +lane+'s voice at the music volume, counted
          # from here when it swells by itself — its fade's four bits, 8 of them up and the step under
          # it, are bits 8 to 11 of its control value — or, a rest or a note that does not swell,
          # holding no swell.
          def emit_start_swell(lane)
            return unless swells_on?(lane)

            var = ->(what) { self.class.swell_var(lane.index, what) }
            @emitter.emit(ASM.lsr_imm(ACC, NOTE_REG, 8))
            @emitter.emit(ASM.and_imm(ACC, ACC, 0xF))
            @emitter.emit(ASM.cmp_imm(ACC, 9)) # up, and a step of at least one
            @emitter.emit(ASM.mov_imm_cond(:lt, ACC, 0))
            @emitter.emit(ASM.and_imm(ACC, ACC, 7))
            if slides_on?(lane) # a note that slides is left alone: striking it again starts its slide over
              @emitter.emit(ASM.tst_imm(NOTE_REG, SLIDE_SHIFT_BITS))
              @emitter.emit(ASM.mov_imm_cond(:ne, ACC, 0))
            end
            @primitives.store_var(ACC, var.call(:step))
            @primitives.store_var(NOTE_REG, var.call(:note))
            @emitter.emit(ASM.lsr_imm(ACC, NOTE_REG, 12))
            @emitter.emit(ASM.and_imm(ACC, ACC, 0xF))
            emit_scaled_loudness(ACC)
            @primitives.store_var(ACC, var.call(:volume))
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, var.call(:counted))
            @emitter.emit(ASM.load_immediate(ACC, 1))
            @primitives.store_var(ACC, var.call(:swelling))
          end

          # +lane+'s voice went quiet, or another sound takes it: it holds no swell.
          def emit_end_swell(lane)
            return unless swells_on?(lane)

            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, self.class.swell_var(lane.index, :step))
          end

          # Every swelling note held under the music volume, at the end of the interrupt's frame before
          # the wobbles and the shapes, which put a note struck again back at its frame's pitch and
          # shape, the voices in order (Reference::Player#step_swells). The loudest the music
          # volume lets a note be is 15 times the level the held notes were set at, over sixteen. A
          # swell that has reached it is struck again there, holding, and one held below it is
          # struck again where it was, swelling on; then a swelling one is counted on a frame — a
          # little over one 64th of a second, 274 256ths of one.
          SWELL_VOLUME_REG = 4
          SWELL_CEILING_REG = 5
          SWELL_STEP_REG = 6

          def emit_step_swells
            loudest = IR::Tunes::LOUDEST
            volume, ceiling, step = SWELL_VOLUME_REG, SWELL_CEILING_REG, SWELL_STEP_REG
            @primitives.load_var(LEVEL_REG, MUSIC_LEVEL_APPLIED)
            @emitter.emit(ASM.load_immediate(TMP, loudest))
            @emitter.emit(ASM.mul(ceiling, LEVEL_REG, TMP))
            @emitter.emit(ASM.lsr_imm(ceiling, ceiling, IR::Tunes::LEVEL_SHIFT))
            swell_lanes.each do |lane|
              var = ->(what) { self.class.swell_var(lane.index, what) }
              past, held, hold, count, climb, climbed = Array.new(6) { @emitter.gensym }
              @primitives.load_var(step, var.call(:step))
              @emitter.emit(ASM.cmp_imm(step, 0))
              @emitter.emit_branch(:bcond, past, cond: :eq)
              @primitives.load_var(volume, var.call(:volume))
              @primitives.load_var(ACC, var.call(:swelling))
              @emitter.emit(ASM.cmp_imm(ACC, 0))
              @emitter.emit_branch(:bcond, held, cond: :eq)
              @emitter.emit(ASM.cmp_imm(ceiling, loudest)) # swelling: held at the ceiling once there, unless that is full
              @emitter.emit_branch(:bcond, count, cond: :ge)
              @emitter.emit(ASM.cmp_reg(volume, ceiling))
              @emitter.emit_branch(:bcond, count, cond: :lt)
              @emitter.place_label(hold)
              @emitter.emit(ASM.mov_reg(volume, ceiling))
              @primitives.store_var(volume, var.call(:volume))
              @emitter.emit(ASM.load_immediate(ACC, 0))
              @primitives.store_var(ACC, var.call(:counted))
              @primitives.store_var(ACC, var.call(:swelling))
              emit_strike_swell(lane, fade: 0)
              @emitter.emit_branch(:b, past)
              @emitter.place_label(held) # held: struck lower as the music falls, swelling on as it comes back
              @emitter.emit(ASM.cmp_reg(volume, ceiling))
              @emitter.emit_branch(:bcond, past, cond: :eq)
              @emitter.emit_branch(:bcond, hold, cond: :gt)
              @emitter.emit(ASM.load_immediate(ACC, 0))
              @primitives.store_var(ACC, var.call(:counted))
              @emitter.emit(ASM.load_immediate(ACC, 1))
              @primitives.store_var(ACC, var.call(:swelling))
              emit_strike_swell(lane, fade: :swelling)
              @emitter.place_label(count)
              @emitter.emit(ASM.cmp_imm(volume, loudest))
              @emitter.emit_branch(:bcond, past, cond: :ge)
              @primitives.load_var(WORK_REG, var.call(:counted))
              @emitter.emit(ASM.load_immediate(TMP, IR::Tunes::COUNTED_A_FRAME))
              @emitter.emit(ASM.add_reg(WORK_REG, WORK_REG, TMP))
              @emitter.emit(ASM.lsl_imm(TMP, step, 8)) # a step is its 64ths × 256
              @emitter.place_label(climb)
              @emitter.emit(ASM.cmp_reg(WORK_REG, TMP))
              @emitter.emit_branch(:bcond, climbed, cond: :lt)
              @emitter.emit(ASM.sub_reg(WORK_REG, WORK_REG, TMP))
              @emitter.emit(ASM.add_imm(volume, volume, 1))
              @emitter.emit(ASM.cmp_imm(volume, loudest))
              @emitter.emit_branch(:bcond, climb, cond: :lt)
              @emitter.place_label(climbed)
              @primitives.store_var(WORK_REG, var.call(:counted))
              @primitives.store_var(volume, var.call(:volume))
              @emitter.place_label(past)
            end
          end

          def swell_lanes
            lanes = MUSIC_CHANNELS.map { |channel| Lane.new(:square, channel) } + [Lane.new(:noise, NOISE_CHANNEL)]
            lanes.select { |lane| swells_on?(lane) }
          end

          # +lane+'s voice struck again with the note it holds, at the volume in SWELL_VOLUME_REG: its
          # tone and the low bits of its control as the note had them, with no fade under it, or with
          # a swell of its step (in SWELL_STEP_REG) for +fade+ :swelling; then its pitch, whose top bit
          # starts the note.
          def emit_strike_swell(lane, fade:)
            regs = music_voice_regs(lane)
            @primitives.load_var(NOTE_REG, self.class.swell_var(lane.index, :note))
            @emitter.emit(ASM.and_imm(WRITE_REG, NOTE_REG, 0xFF))
            @emitter.emit(ASM.orr_reg_lsl(WRITE_REG, WRITE_REG, SWELL_VOLUME_REG, 12))
            if fade == :swelling
              @emitter.emit(ASM.orr_reg_lsl(WRITE_REG, WRITE_REG, SWELL_STEP_REG, 8))
              @emitter.emit(ASM.orr_imm(WRITE_REG, WRITE_REG, 0x800))
            end
            @emitter.emit(ASM.load_immediate(TMP, regs[:reg_a]))
            @emitter.emit(ASM.store_halfword(WRITE_REG, TMP))
            @emitter.emit(ASM.lsr_imm(WRITE_REG, NOTE_REG, 16))
            @emitter.emit(ASM.load_immediate(TMP, regs[:reg_b]))
            @emitter.emit(ASM.store_halfword(WRITE_REG, TMP))
          end

          # Which speakers a voice plays from is a pair of switches for each voice in SOUNDCNT_L: the
          # four voices' right switches in bits 8 to 11 and their left ones in bits 12 to 15, all on
          # since sound was switched on. Two switches per voice, for the left and the right.
          def speaker_bits(channel) = 0x1100 << (channel - 1)
          def right_speaker_bit(channel) = 0x100 << (channel - 1)
          def left_speaker_bit(channel) = 0x1000 << (channel - 1)

          # The note in the row at +row+, just written to +lane+'s voice, sets the voice's switches
          # to its speaker: the left alone, the right alone, or both. The other voices' switches are
          # left as they are. Emitted last for the note, since it uses +row+'s register and does not
          # keep it.
          def emit_set_speakers(lane, row)
            return unless @pans

            channel = lane.index
            @emitter.emit(ASM.ldr_offset(ACC, row, WOBBLE_AT))
            @emitter.emit(ASM.lsr_imm(ACC, ACC, PAN_SHIFT))
            @emitter.emit(ASM.and_imm(ACC, ACC, 3)) if @shape_steps # the speaker, without the shapes above it
            return emit_listed_speakers(channel, row) if listing?
            return emit_folded_speakers(channel, row) if striking?

            @emitter.emit(ASM.load_immediate(TMP, REG_SOUNDCNT_L))
            @emitter.emit(ASM.load_halfword(row, TMP))
            @emitter.emit(ASM.bic_imm(row, row, speaker_bits(channel)))
            @emitter.emit(ASM.cmp_imm(ACC, VBlank::Audio::Pan::RIGHT_BITS))
            @emitter.emit(ASM.add_imm_cond(:ne, row, row, left_speaker_bit(channel)))
            @emitter.emit(ASM.cmp_imm(ACC, VBlank::Audio::Pan::LEFT_BITS))
            @emitter.emit(ASM.add_imm_cond(:ne, row, row, right_speaker_bit(channel)))
            @emitter.emit(ASM.store_halfword(row, TMP))
          end

          # ...outside a tick's pass in a game whose effects are struck inside the frame, with the speaker in
          # ACC: the same switches folded into a listed speaker write of the voice, if there is one
          # (EffectStrikes::FOLD_SPEAKERS), so the strike does not undo them.
          def emit_folded_speakers(channel, row)
            emit_speaker_switches(channel, row)
            @emitter.emit(ASM.push(EffectStrikes::LR)) # the routine the note is written in returns by it
            @emitter.emit_branch(:bl, EffectStrikes::FOLD_SPEAKERS)
            @emitter.emit(ASM.pop(EffectStrikes::LR))
          end

          # ACC = the voice's two switches to clear above the ones to set, for the speaker in ACC. Uses +row+.
          def emit_speaker_switches(channel, row)
            @emitter.emit(ASM.load_immediate(row, 0))
            @emitter.emit(ASM.cmp_imm(ACC, VBlank::Audio::Pan::RIGHT_BITS))
            @emitter.emit(ASM.add_imm_cond(:ne, row, row, left_speaker_bit(channel)))
            @emitter.emit(ASM.cmp_imm(ACC, VBlank::Audio::Pan::LEFT_BITS))
            @emitter.emit(ASM.add_imm_cond(:ne, row, row, right_speaker_bit(channel)))
            @emitter.emit(ASM.orr_imm(ACC, row, speaker_bits(channel) << 16))
          end

          # ...listed, with the speaker in ACC: the voice's two switches to clear above the ones to
          # set, so the strike leaves every other voice's switches as they are then
          # (EffectStrikes::SPEAKERS).
          def emit_listed_speakers(channel, row)
            emit_speaker_switches(channel, row)
            emit_listed_write(REG_SOUNDCNT_L)
          end

          # The game's own sound on +channel+ plays from both speakers, whichever a song's note left
          # its voice at. The screen's interrupt, where the player sets a voice's switches, is held
          # off while they are read and written, so it cannot set one between the two and have it
          # undone.
          SAVED_IME = 2 # A statement's own register, as every low one is (see GAME_CALL_KEEPS)

          def emit_speakers_both(channel)
            return unless @pans

            emit_interrupts_held do
              @emitter.emit(ASM.load_immediate(TMP, REG_SOUNDCNT_L))
              @emitter.emit(ASM.load_halfword(ACC, TMP))
              @emitter.emit(ASM.orr_imm(ACC, ACC, speaker_bits(channel)))
              @emitter.emit(ASM.store_halfword(ACC, TMP))
            end
          end

          # The game's own sound on +channel+, in a game whose effects are struck inside the frame:
          # every listed write of the voice still to come dropped (EffectStrikes::DROP_VOICE), so the
          # game's sound, written at once after it, is what the voice keeps (IR::Tunes, "The game's
          # own sound against a listed strike"). Every interrupt is held off meanwhile, so the list
          # holds still.
          def emit_drop_listed_voice(channel)
            return unless striking?

            emit_interrupts_held do
              @emitter.emit(ASM.load_immediate(ACC, EffectStrikes.voice_registers_at(channel)))
              @emitter.emit(ASM.load_immediate(TMP, speaker_bits(channel)))
              @placement.emit_call_irq_routine(EffectStrikes::DROP_VOICE)
            end
          end

          # The block's code with every interrupt held off, IME kept in SAVED_IME meanwhile.
          def emit_interrupts_held
            @emitter.emit(ASM.load_immediate(TMP, REG_IME))
            @emitter.emit(ASM.load_halfword(SAVED_IME, TMP))
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @emitter.emit(ASM.store_halfword(ACC, TMP))
            yield
            @emitter.emit(ASM.load_immediate(TMP, REG_IME))
            @emitter.emit(ASM.store_halfword(SAVED_IME, TMP))
          end

          # +lane+'s voice went quiet, or the game's own sound takes it: it wobbles nothing. The game's
          # sound marks it so before it writes the voice, so a frame of the player in between writes the
          # song's pitch under the game's and not over it.
          def emit_stop_wobble(lane)
            return unless wobbles_on?(lane)

            @emitter.emit(ASM.load_immediate(ACC, 0))
            @primitives.store_var(ACC, self.class.wobble_var(lane.index, :vibrato))
          end

          # Every wobbling voice moved on, at the end of the interrupt's frame, once every note due on
          # it has been written — the voices in order, as IR::Tunes::Wobble steps them. Once its wait
          # is over a voice's pitch is written every frame, its own pitch and the steps it is moved
          # by, never past the voice's ends, and without starting the note again. A held note the
          # music volume starts again is struck where its wobble has it (#emit_scaled_note).
          def emit_step_wobbles
            vibrato = VBlank::Audio::Vibrato
            channels = (@lanes + (@effect_lanes || [])).select { |lane| wobbles_on?(lane) }.uniq.sort_by(&:index)
            channels.each do |lane|
              var = ->(what) { self.class.wobble_var(lane.index, what) }
              still = @emitter.gensym
              waited = @emitter.gensym
              holding = @emitter.gensym
              emit_skip_voice_held_still(lane, still)
              @primitives.load_var(WORK_REG, var.call(:vibrato))
              @emitter.emit(ASM.and_imm(ACC, WORK_REG, vibrato::FOUR_BITS))   # its depth: nought holds still
              @emitter.emit(ASM.cmp_imm(ACC, 0))
              @emitter.emit_branch(:bcond, still, cond: :eq)
              @primitives.load_var(ACC, var.call(:wait))
              @emitter.emit(ASM.cmp_imm(ACC, 0))
              @emitter.emit_branch(:bcond, waited, cond: :eq)
              @emitter.emit(ASM.sub_imm(ACC, ACC, 1))
              @primitives.store_var(ACC, var.call(:wait))
              @emitter.emit_branch(:b, still)

              @emitter.place_label(waited)
              @primitives.load_var(ACC, var.call(:left))
              @emitter.emit(ASM.cmp_imm(ACC, 0))
              @emitter.emit_branch(:bcond, holding, cond: :ne)
              # The swing ran out: to the other side, above first, for the vibrato's speed in frames.
              @primitives.load_var(TMP, var.call(:rising))
              @emitter.emit(ASM.eor_imm(TMP, TMP, 1))
              @primitives.store_var(TMP, var.call(:rising))
              @emitter.emit(ASM.lsr_imm(ACC, WORK_REG, vibrato::SPEED_AT))
              @emitter.emit(ASM.and_imm(ACC, ACC, vibrato::FOUR_BITS))
              @emitter.emit(ASM.add_imm(ACC, ACC, 1)) # the speed is kept less one
              @emitter.emit(ASM.and_imm(WRITE_REG, WORK_REG, vibrato::FOUR_BITS))
              @emitter.emit(ASM.cmp_imm(TMP, 0))
              @emitter.emit(ASM.add_imm_cond(:ne, WRITE_REG, WRITE_REG, 1)) # above: half the depth, rounded up
              @emitter.emit(ASM.lsr_imm(WRITE_REG, WRITE_REG, 1))
              @emitter.emit(ASM.rsb_imm_cond(:eq, WRITE_REG, WRITE_REG, 0)) # below: the other half
              @primitives.store_var(WRITE_REG, var.call(:steps))
              @emitter.place_label(holding)
              @emitter.emit(ASM.sub_imm(ACC, ACC, 1))
              @primitives.store_var(ACC, var.call(:left))

              emit_moved_pitch(lane, scratch: WRITE_REG)
              if striking? # onto a listed strike of the voice's pitch, if there is one
                @emitter.emit(ASM.mov_reg(ACC, TMP))
                @emitter.emit(ASM.load_immediate(TMP, music_voice_regs(lane)[:reg_b]))
                @emitter.emit_branch(:bl, EffectStrikes::FOLD_PITCH)
              else
                @emitter.emit(ASM.load_immediate(WRITE_REG, music_voice_regs(lane)[:reg_b]))
                @emitter.emit(ASM.store_halfword(TMP, WRITE_REG))
              end
              @emitter.place_label(still)
            end
          end

          # CHANNEL 1'S SLIDE, out of the row's two values in ACC (the control low, the pitch high):
          # the six bits under the control and the one at the pitch's bit 11 (#packed_with_slide), back
          # together, and written before the note so the trigger lands last. A note that sets no
          # slide has none of those bits, and writes 0 as every note did before.
          def emit_slide
            @emitter.emit(ASM.and_imm(TMP, ACC, SLIDE_LOW_BITS))
            @emitter.emit(ASM.lsr_imm(ACC, ACC, 16 + SLIDE_PITCH_BIT)) # the pitch is the high half
            @emitter.emit(ASM.and_imm(ACC, ACC, 1)) # the one bit
            @emitter.emit(ASM.orr_reg_lsl(TMP, TMP, ACC, SLIDE_LOW_WIDTH))
            if listing?
              @emitter.emit(ASM.mov_reg(ACC, TMP))
              return emit_listed_write(REG_SOUND1CNT_L)
            end

            @emitter.emit(ASM.load_immediate(ACC, REG_SOUND1CNT_L))
            @emitter.emit(ASM.store_halfword(TMP, ACC))
          end

          # Start the row's note on a mixer voice — from the top of the recording the row names, at
          # the row's step and loudness — or switch the part's voice off for a rest. Which voice is
          # the mixer's to decide (Mixer#emit_take_music_voice_routine): the part's own, a free one, or
          # one of the game's. The voice's sounding word goes last, and it is the part's mark. In a
          # game whose sound effects play recordings there may be no voice to have, and then the
          # note is written to a slot nothing mixes (Mixer#unmixed_slot_address), so it is not played
          # and nothing here has to test for it.
          #
          # A tune's lane is +number+, and in a game that moves the music volume, the loudness the
          # row gives is kept for the lane (see #holds_notes?) and the voice gets it times the
          # level. With no +number+ the note is a sound effect's, whose mark is already in r8 and
          # whose volume is its own.
          #
          # The note itself is one routine, called from here (#emit_start_recorded_note_routine): it
          # is the same three dozen instructions for every recorded part of every song and for the
          # sound effects, and written out at each it was most of what a recorded part cost the
          # routine that answers the display. The score is in r2 and the row in r3 for both callers.
          def emit_recorded_note(lane:, number: nil)
            mark, at = 8, 3
            rest = @emitter.gensym
            sounded = @emitter.gensym
            follows_level = @scales && number # an effect keeps its own volume
            emit_song_mark(mark, lane) if number
            @emitter.emit(ASM.ldr_offset(ACC, at, 4))                         # how fast to read it
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit_branch(:bcond, rest, cond: :eq)                     # 0 is a rest
            if @glides
              struck = @emitter.gensym
              @emitter.emit(ASM.load_halfword_offset(ACC, at, 8))
              @emitter.emit(ASM.tst_imm(ACC, GLIDES))
              @emitter.emit_branch(:bcond, struck, cond: :eq)                 # a note struck
              emit_glide(at, sounded, follows_level ? number : nil)
              @emitter.place_label(struck)
            end
            if follows_level
              @emitter.emit(ASM.load_halfword_offset(ACC, at, 10))            # how loud, kept for the lane
              @primitives.store_var(ACC, self.class.music_note(number))
            end
            routine = follows_level ? START_RECORDED_NOTE_SCALED : START_RECORDED_NOTE
            @recorded_note_routines << routine
            emit_call_interrupt_routine(routine)
            @emitter.emit_branch(:b, sounded)
            @emitter.place_label(rest)
            emit_clear_held_note(number) if follows_level
            @mixer.emit_music_voice_off
            @emitter.place_label(sounded)
          end

          # A note that glides bends the one sounding: the voice the part's note sounds on (its mark
          # in r8), if it still has one, reads on from where it has got to at the row's step, and
          # plays at the row's loudness. Its place in the recording and its shape go on as they
          # were, so the mix hears the new pitch and loudness from its next sample. A part whose
          # note has run out, or is falling away, has nothing to bend, and the glide sounds nothing
          # (Reference::Mixer#glide_music_note). A tune's lane +number+, in a game that moves the
          # music volume, keeps the loudness for the volume to scale, as a struck note does. Then
          # on to +done+.
          def emit_glide(at, done, number)
            @mixer.emit_find_music_voice                                      # r7 = its voice, or 0
            @emitter.emit(ASM.cmp_imm(NOTE_REG, 0))
            @emitter.emit_branch(:bcond, done, cond: :eq)
            @emitter.emit(ASM.ldr_offset(ACC, at, 4))
            @emitter.emit(ASM.str_offset(ACC, NOTE_REG, Mixer::SLOT_STEP))
            @emitter.emit(ASM.load_halfword_offset(ACC, at, 10))              # how loud
            @primitives.store_var(ACC, self.class.music_note(number)) if number
            @emitter.emit(ASM.load_halfword_offset(TMP, at, 8))
            @emitter.emit(ASM.tst_imm(TMP, GLIDE_KEEPS_LOUDNESS))
            @emitter.emit_branch(:bcond, done, cond: :ne)                    # the note's own loudness goes on
            emit_scaled_loudness(ACC) if number
            @emitter.emit(ASM.str_offset(ACC, NOTE_REG, Mixer::SLOT_VOL))
            @mixer.emit_store_gain_unless_shaped(NOTE_REG, ACC, TMP) if @mixer.shapes_notes?
            @emitter.emit_branch(:b, done)
          end

          # The routines that start a recorded note, the second scaling its loudness by the music
          # volume (a song's part, in a game that moves the music volume).
          START_RECORDED_NOTE = :__start_recorded_note
          START_RECORDED_NOTE_SCALED = :__start_recorded_note_scaled

          # Start the row's note on a mixer voice: the score in r2, the row in r3, the part's mark
          # in r8. Changes r0, r1, r7, r9, r10, r11 and r12, and hands r8 back with the part's rank
          # put on it (Mixer#emit_take_music_voice); keeps its return address on the stack, since
          # finding the note a voice is a call of its own.
          def emit_start_recorded_note_routine(routine)
            voice, mark, recording, base, at = 7, 8, 9, 2, 3
            @emitter.place_label(routine)
            @emitter.emit(ASM.push(Mixer::LR))
            @mixer.emit_take_music_voice                                      # r7 = the voice it gets
            @emitter.emit(ASM.ldr_offset(ACC, at, 4))
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_STEP))
            @emitter.emit(ASM.load_halfword_offset(ACC, at, 10))              # how loud
            emit_scaled_loudness(ACC) if routine == START_RECORDED_NOTE_SCALED
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_VOL))
            @emitter.emit(ASM.load_halfword_offset(ACC, at, 8))               # which recording...
            @emitter.emit(ASM.add_reg_lsl(recording, base, ACC, INSTRUMENT_SHIFT))
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_NAME))       # ...by number (Mixer::VoiceTable)
            @primitives.emit_add_const(recording, recording, @instruments_at, ACC) # ...its table entry
            @emitter.emit(ASM.ldr(ACC, recording))                            # where it is
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_SRC))
            @emitter.emit(ASM.ldr_offset(ACC, recording, INSTRUMENT_LENGTH))  # how long it is
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_LEN))
            # A note can outlast its recording, and this is what stops it ending there: a
            # recording that holds gives how far back to read when it reaches the end, so the body
            # of the note goes round for as long as the note lasts. One that does not hold gives 0
            # here, and runs out as it always did.
            @emitter.emit(ASM.ldr_offset(ACC, recording, INSTRUMENT_HELD_BY))
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_LOOP))
            @emitter.emit(ASM.load_immediate(ACC, 0))
            [Mixer::SLOT_POS, Mixer::SLOT_FRAC].each do |field|
              @emitter.emit(ASM.str_offset(ACC, voice, field))                # from the top, once
            end
            emit_note_shape(voice, recording) if @mixer.shapes_notes?
            @emitter.emit(ASM.str_offset(mark, voice, Mixer::SLOT_ACTIVE))      # the part's now
            @emitter.emit(ASM.pop(PC))
          end

          # Where the note starts in its own shape, read off the recording's table entry.
          #
          # The four numbers are a fact about the entry, which the note names by a number it
          # already carries — so which shape this note has is not known until the row is read,
          # and the two cases are told apart here rather than at build time. A note with no shape
          # is full from its first frame and its gain moves again only with the music volume (see
          # #emit_rescale_recorded_note); a shaped one starts at
          # nothing and the pass before the mix climbs it, in this same frame.
          #
          # The compare's flags carry down through the two stores after it: an LDR, an STR and a
          # plain MOV all leave the flags alone, so one compare answers both questions.
          def emit_note_shape(voice, recording)
            @emitter.emit(ASM.load_immediate(TMP, Mixer::PHASE_CLIMBING))
            @emitter.emit(ASM.str_offset(TMP, voice, Mixer::SLOT_PHASE))
            @emitter.emit(ASM.ldr_offset(ACC, recording, INSTRUMENT_ENVELOPE))
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_ENV))
            @emitter.emit(ASM.cmp_imm(ACC, 0))
            @emitter.emit(ASM.mov_imm_cond(:eq, ACC, VBlank::Audio::Envelope::FULL))
            @emitter.emit(ASM.mov_imm_cond(:ne, ACC, 0))
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_LEVEL))
            @emitter.emit(ASM.ldr_offset(ACC, voice, Mixer::SLOT_VOL))
            @emitter.emit(ASM.mov_imm_cond(:ne, ACC, 0))     # a shaped note is silent until it climbs
            @emitter.emit(ASM.lsl_imm(ACC, ACC, Mixer::LOUDNESS_TO_GAIN))
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_GAIN))
            @emitter.emit(ASM.load_immediate(ACC, 0))
            @emitter.emit(ASM.str_offset(ACC, voice, Mixer::SLOT_RAMP)) # and it does not slide
          end

          # Every tune the program plays, as one piece of data:
          #
          #   * a directory, one entry per tune (entry 0 is the "no tune" number and is never read):
          #     its length in frames, one bit for each lane it uses, where its loop table is, and
          #     where each lane's events start;
          #   * the table of recordings its notes can name: where each one is and how long;
          #   * then the events themselves, lane by lane — and, for a tune that loops from a point,
          #     its loop table: the frame it goes back to, and where each lane carries on from.
          #     That is nearly always part way into the lane's own events. A lane holding a note
          #     across the loop point carries on from a copy of its later events instead, headed
          #     by the held note (see IR::Tunes#loop_passes), so only such a lane costs more room.
          #
          # Where things start is a byte offset into this same data, so nothing in it needs to know
          # where the cartridge puts it — except the recordings, which are data of their own, and
          # whose addresses are filled in once everything has a place (Emit#link_data). A lane a
          # tune does not use points at a row that waits for NEVER.
          def score_blob
            entry_bytes = 1 << @entry_shift
            soundings = (@song_numbers.keys + @effects).flat_map { |name| IR::Tunes.soundings(@songs.fetch(name)) }.uniq
            @sounding_numbers = soundings.each_with_index.to_h
            @instruments_at = (@song_numbers.size + 1) * entry_bytes
            waves_at = @instruments_at + (soundings.size * INSTRUMENT_BYTES)
            # One copy of each waveform the played tunes and the sound effects use, whichever of
            # them use it.
            shapes = (@song_numbers.keys + @effects).flat_map { |name| wave_shapes(@songs.fetch(name)) }.uniq
            wave_at = shapes.each_with_index.to_h { |shape, i| [shape, waves_at + (i * WAVE_BYTES)] }
            @wave_at = wave_at
            events_at = waves_at + (shapes.size * WAVE_BYTES)

            directory = ("\0" * entry_bytes).b
            table = soundings.each_with_index.map do |sounding, number|
              @emitter.link_data(MUSIC_SCORE, @instruments_at + (number * INSTRUMENT_BYTES), @mixer.recording_blob(sounding.name))
              info = @mixer.sample_info(sounding.name)
              # A part or a note that sets nothing about the shape takes whatever the recording
              # itself was declared with, which is where music decoded from elsewhere keeps it.
              shape = sounding.envelope || info.envelope
              shape = nil if shape&.plain?
              [0, info.length, shape ? shape.packed : 0, info.loop_length].pack("VVVV")
            end.join
            table += shapes.map { |shape| GameBoySound.wavetable_halfwords(shape).pack("v*") }.join
            events = [NEVER, 0, 0, 0].pack("VVvv") # a row any lane can wait on
            @song_numbers.each_key do |name|
              song = @songs.fetch(name)
              passes = IR::Tunes.loop_passes(song)
              starts = Array.new(@lanes.size, events_at)
              again = starts.dup
              used = 0
              lanes_for(name, song).each_with_index do |(part, number), index|
                lane = @lanes[number]
                pass = passes[index]
                starts[number] = events_at + events.bytesize
                used |= 1 << number
                events << lane_rows(lane, part, pass.first)
                again[number] = if pass.first.last(pass.again.size) == pass.again
                                  starts[number] + ((pass.first.size - pass.again.size) * row_bytes(lane))
                                else
                                  (events_at + events.bytesize).tap { events << lane_rows(lane, part, pass.again) }
                                end
              end
              loop_at = 0
              if IR::Tunes.plays_once?(song)
                loop_at = ENTRY_PLAYS_ONCE
              elsif IR::Tunes.loop_frame(song).positive?
                loop_at = events_at + events.bytesize
                events << [IR::Tunes.loop_frame(song), *again].pack("V*")
              end
              rank = plays_sound_effects? ? [IR::Tunes.song_rank(song)] : []
              directory << [song.total_frames, used, loop_at, waveform_at(song, wave_at),
                            *starts, *rank].pack("V*").ljust(entry_bytes, "\0")
            end
            score = directory + table + events
            score + effects_blob(at: score.bytesize, never: events_at, wave_at: wave_at)
          end

          # Every sound effect, after the tunes: an entry for each, in rank order — its length, its
          # rank, where each lane's events start and, in a game whose effects play the wave voice,
          # where its waveform is in +wave_at+ (0 for one that plays none) — and then the events
          # themselves. A lane an effect does not use waits on the row at +never+. Sets where the
          # entries start, for the tick to walk them.
          def effects_blob(at:, never:, wave_at:)
            @effects_at = at
            return "".b unless plays_sound_effects?

            rows = "".b
            rows_at = at + (@effects.size * effect_entry_bytes)
            entries = @effects.each_with_index.map do |name, order|
              song = @songs.fetch(name)
              starts = Array.new(@effect_lanes.size, never)
              effect_lanes_for(song).each do |part, number|
                starts[number] = rows_at + rows.bytesize
                rows << lane_rows(@effect_lanes[number], part, part.events)
              end
              wave = effect_names_waveform? ? [waveform_at(song, wave_at)] : []
              keeps = @effects_keep_voices ? [song.keeps_voices ? 1 : 0] : []
              [song.total_frames, @effect_ranks.fetch(name), *starts, *wave, *keeps].pack("V*")
            end
            entries.join + rows
          end

          # Which effect lane each of an effect's parts plays on: its square parts the square
          # voices in order, its wave and noise parts those voices, and its recorded parts the
          # recorded lanes in order.
          def effect_lanes_for(song)
            squares = 0
            recorded = 0
            song.voices.map do |part|
              kind = IR::Tunes.part_kind(part)
              lane = case kind
                     when :wave, :noise then Lane.new(kind, CONSOLE_LANES.fetch(kind))
                     when :recorded then Lane.new(:recorded, recorded).tap { recorded += 1 }
                     else Lane.new(:square, MUSIC_CHANNELS.fetch(squares).tap { squares += 1 })
                     end
              [part, @effect_lanes.index(lane)]
            end
          end

          # The waveforms a song's part on the wave voice plays, its own first and then any its notes
          # name (IR::Tunes.waves_of). There is one wave voice, so there is at most one such part —
          # Checks::SongTooManyParts refuses a song with two.
          def wave_shapes(song) = song.voices.flat_map { |part| IR::Tunes.waves_of(part) }.uniq

          # Where in the score that waveform is, given where each one is in +wave_at+ — or 0 for a
          # song or effect with no part on the wave voice.
          def waveform_at(song, wave_at)
            shape = wave_shapes(song).first
            shape ? wave_at.fetch(shape) : 0
          end

          def row_bytes(lane)
            return RECORDED_ROW if lane.kind == :recorded

            @note_waves && lane.kind == :wave ? wave_row_at + 4 : console_row_bytes
          end

          # Which lane each of a song's parts plays on: each kind takes its own lanes in the
          # order the parts are written. Refused before this by Checks::SongTooManyParts, so a
          # part with no lane left is a lowering error rather than anything an author sees.
          def lanes_for(name, song)
            taken = Hash.new(0)
            song.voices.map do |part|
              kind = IR::Tunes.part_kind(part)
              number = @lanes.each_index.select { |i| @lanes[i].kind == kind }[taken[kind]]
              unless number
                raise LoweringError, "song #{name.inspect} has more parts on the #{kind} voice " \
                                     "than this console can play"
              end

              taken[kind] += 1
              [part, number]
            end
          end

          # A part's events on its lane, each worked out here so the player only copies it, and
          # a row after the last that waits for NEVER. An event may name its own instrument and
          # loudness; one that does not plays the part's.
          def lane_rows(lane, part, events)
            if lane.kind == :recorded
              rows = events.map do |event|
                frame, frequency, instrument, volume, envelope = event
                heard = loudness(volume || part.volume)
                if frequency.positive? && heard.positive? && IR::Tunes.glides?(event)
                  # The step reads the recording the part's note sounds on, and the loudness is the
                  # glide's own, or the note's kept where it names none (#emit_glide).
                  step = @mixer.step_at(@mixer.sample_info(IR::Tunes.struck_instrument(part, event)), frequency)
                  keeps = event[3].nil? ? GLIDE_KEEPS_LOUDNESS : 0
                  next [frame, step, GLIDES | keeps, heard].pack("VVvv")
                end

                sounding = IR::Tunes::Sounding.new(name: instrument || part.instrument,
                                                   envelope: envelope || part.envelope)
                # A note at volume 0 sounds nothing, so it is a rest: it takes no voice.
                step = frequency.zero? || heard.zero? ? 0 : @mixer.step_at(@mixer.sample_info(sounding.name), frequency)
                [frame, step, @sounding_numbers.fetch(sounding), heard].pack("VVvv")
              end
              rows.join + [NEVER, 0, 0, 0].pack("VVvv")
            else
              regs = music_voice_regs(lane)
              rows = events.map do |event|
                frame, frequency, _instrument, volume = event
                shapes = IR::Tunes.said_duty(part, event) if frequency.positive? && lane.kind == :square
                writes = console_note(lane, part, frequency, volume || part.volume, fade: IR::Tunes.said_fade(part, event),
                                                                                   clock: IR::Tunes.said_noise_clock(event),
                                                                                   duty: shapes&.at(0),
                                                                                   metallic: IR::Tunes.said_metallic(part, event))
                control = note_reg_value(writes, regs[:reg_a])
                control |= (volume || part.volume) << WAVE_VOLUME_SHIFT if keeps_wave_volume?(lane, frequency)
                pitch = note_reg_value(writes, regs[:reg_b])
                slide = IR::Tunes.said_slide(part, event) if frequency.positive?
                control, pitch = packed_with_slide(control, pitch, slide) if slide
                row = [frame, control, pitch].pack("Vvv")
                if note_word?
                  wobble = IR::Tunes.said_vibrato(part, event) if frequency.positive?
                  side = frequency.positive? ? VBlank::Audio::Pan.bits_of(IR::Tunes.note_side(part, event)) : 0
                  stepping = shapes&.steps? ? (shapes.bits | SHAPES_STEP) << SHAPES_SHIFT : 0
                  moves = VBlank::Audio::Vibrato.moves?(wobble)
                  keeps = @carries && (!moves || wobble.carries) ? KEEPS_SWING : 0
                  row += [(moves ? wobble.bits : 0) | (side << PAN_SHIFT) | stepping | keeps].pack("V")
                end
                row + row_waveform(lane, part, event)
              end
              rows.join + [NEVER, 0, 0].pack("Vvv") + (note_word? ? [0].pack("V") : "") + row_waveform(lane, nil, nil)
            end
          end

          # A wave row's last word, in a game where a wave note names a waveform of its own: where
          # the note's waveform is in the score (#wave_row_at), and nothing on a row waiting for NEVER.
          # Nothing on any other lane's rows, or in any other game.
          def row_waveform(lane, part, event)
            return "".b unless @note_waves && lane.kind == :wave

            [part ? @wave_at.fetch(IR::Tunes.said_wave(part, event)) : 0].pack("V")
          end

          # Where a row keeps its note's slide: the slide register's seven bits ride in bits of the
          # row's two values that their own registers never read, so a row stays eight bytes and a
          # song with no slide is the bytes it always was. The control's low six bits are a note
          # length, read only by a voice told to stop at it, which a song's never are; they keep the
          # slide's low six. Bit 11 of the pitch is past the eleven a pitch has, and keeps the
          # seventh. #emit_slide puts them back together.
          SLIDE_LOW_WIDTH = 6
          SLIDE_LOW_BITS = (1 << SLIDE_LOW_WIDTH) - 1
          SLIDE_PITCH_BIT = 11
          # The slide's shift is its lowest three bits, and a slide never shifts by nought.
          SLIDE_SHIFT_BITS = VBlank::Audio::PitchSlide::THREE_BITS

          def packed_with_slide(control, pitch, slide)
            [control | (slide.bits & SLIDE_LOW_BITS), pitch | ((slide.bits >> SLIDE_LOW_WIDTH) << SLIDE_PITCH_BIT)]
          end

          # Whether this row carries its written volume alongside the register value (see
          # WAVE_VOLUME_SHIFT) — a note, not a rest, on the wave voice, in a game that moves the
          # music volume. Every other game's rows are exactly what they were.
          def keeps_wave_volume?(lane, frequency) = @scales && lane.kind == :wave && frequency.positive?

          # One note on a voice the console plays itself, as its two register values. Each kind
          # answers the pair its own way — a square voice by pitch and tone, the wave voice by a
          # sample rate, the noise voice by which rung of its clock ladder sits nearest the note
          # — and the player copies whichever pair it finds, knowing none of that. A square or noise
          # note's +fade+ (IR::Tunes.said_fade) is in its control value, which the voice counts by
          # itself, and so is a square note's +duty+ — its own first shape, or its part's.
          # A drum hit rattles as +metallic+ says (IR::Tunes.said_metallic), its part's unless given.
          def console_note(lane, part, frequency, volume, fade: nil, duty: nil, clock: nil, metallic: part.metallic)
            SoundRegisters.at_addresses(case lane.kind
            when :square
              GameBoySound.channel_note(lane.index, frequency: frequency, duty: duty || part.duty,
                                                                       volume: volume, fade: fade || VBlank::Audio::NoteFade::HOLD)
            when :wave
              GameBoySound.wave_note(frequency: frequency, volume: volume)
            else
              GameBoySound.noise_note(frequency: frequency, volume: volume,
                                          decay: part.decay, metallic: metallic, fade: fade, clock: clock)
                                        end)
          end

          # A part's volume, 0..15 like the square voices', as the mix's 0..512.
          def loudness(volume) = IR::Tunes.mix_loudness(volume)

          # Which two sound registers carry a music note's varying values on a given lane — the
          # control (tone and loudness) and the pitch-and-trigger. Channel 1 also clears its
          # sweep register (const 0), written before the note so the trigger lands last.
          #
          # Every lane the console plays itself comes down to this pair, which is what lets one
          # piece of player code drive all four voices.
          def music_voice_regs(lane)
            case lane.index
            when 1 then { const: [[REG_SOUND1CNT_L, 0]], reg_a: REG_SOUND1CNT_H, reg_b: REG_SOUND1CNT_X }
            when 2 then { const: [],                     reg_a: REG_SOUND2CNT_L, reg_b: REG_SOUND2CNT_H }
            when WAVE_CHANNEL then { const: [], reg_a: REG_SOUND3CNT_H, reg_b: REG_SOUND3CNT_X }
            when NOISE_CHANNEL then { const: [], reg_a: REG_SOUND4CNT_L, reg_b: REG_SOUND4CNT_H }
            else raise LoweringError, "no music voice on channel #{lane.index}"
            end
          end

          # The value a note writes to a given sound register (0 if it doesn't touch it).
          def note_reg_value(writes, reg)
            found = writes.find { |addr, _| addr == reg }
            found ? found.last : 0
          end
        end
      end
    end
  end
end
