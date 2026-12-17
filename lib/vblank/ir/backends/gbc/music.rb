# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        # A game's songs, as the color's player reads them (Runtime::Music), worked out while the
        # program is built.
        #
        # Each part of a song plays on one of the console's own voices: the first two square-wave
        # parts on the two square voices, a part on the wave voice there, and a part on the hiss
        # on the noise voice. A note is when it starts, the numbers its voice is tuned by — worked
        # out by Audio::Sound, the same that tunes the Advance's voices, which are these — and how
        # loud it is. A song comes round from its loop point the way IR::Tunes says every backend
        # does: each part's notes the first time, and every time after.
        #
        # Every song the game declares is kept, played or not, and numbered in the order declared.
        class Music
          # Which voice a part plays on, by its kind: the square voices are 1 and 2.
          WAVE_VOICE = 3
          NOISE_VOICE = 4

          # A note's tuning that marks the part as resting there.
          REST = 0xFFFF

          # What the songs are to the author, for a cartridge too full for them (see Linker::TooBig).
          SONGS = SM83::Holding.new(what: "the game's songs", fix: "make its songs shorter, or use fewer of them")

          # A part's entry in a song (#emit_song): its voice, its tone, how many notes each of its two
          # lists holds and where each is — and in a game whose songs are kept in banks, at ENTRY_BANK,
          # the bank they are in.
          ENTRY_BANK = 10

          def self.part_entry_bytes(banked) = ENTRY_BANK + (banked ? 1 : 0)

          # How many bytes a note takes in a part's list: when it starts, its tuning, its volume.
          NOTE_BYTES = 5

          # ...and in a game where a note slides its pitch, one more after them: the first square
          # voice's sweep register as the note sets it (Audio::PitchSlide#bits), 0 for a note that
          # holds its pitch. Its seven bits have nowhere else to go — the tuning and the volume have
          # five spare between them, and music converted from another game uses a few dozen
          # different slides — so the byte is paid for by every note of such a game, and by no
          # other game's.
          #
          # In a game where a note plays from one speaker, one more after those: the speaker
          # (Audio::Pan.bits_of, nought for both). The volume's spare four bits could hold it, but
          # every reader of the volume would then have to take it out first.
          #
          # In a game where a square note sets its shapes, one more after that: a square note's shapes
          # (Audio::Duty#bits) — its own, or its part's one — which the player writes the first of as
          # the note starts and steps through after.
          #
          # In a game where a note wobbles, two more after those: the note's vibrato
          # (Audio::Vibrato#bits, nought for a note that holds still), its depth and speed in the
          # first and its wait in the second, which the player keeps for the frames after.
          #
          # In a game where a wave note names a waveform of its own, one more straight after the
          # volume, before all of those: the note's own waveform by number, 1 up, or nought for its
          # part's (#emit_note), which the player puts in before it starts the note.
          def self.note_bytes(slides, pans, shapes, wobbles, carries = false, waves = false)
            NOTE_BYTES + (slides ? 1 : 0) + (pans ? 1 : 0) + (shapes ? 1 : 0) + (wobbles ? 2 : 0) + (carries ? 1 : 0) +
              (waves ? 1 : 0)
          end

          # Whether any note of these lists (#notes) slides its pitch, whether any plays from one
          # speaker, whether any sets its shapes, and whether any wobbles.
          def self.slides_in?(notes) = notes.each_value.any? { |list| list.any? { |note| VBlank::Audio::PitchSlide.moves?(note.slide) } }
          def self.pans_in?(notes) = notes.each_value.any? { |list| list.any?(&:side) }
          def self.shapes_in?(notes) = notes.each_value.any? { |list| list.any?(&:duty) }
          def self.wobbles_in?(notes) = notes.each_value.any? { |list| list.any? { |note| VBlank::Audio::Vibrato.moves?(note.vibrato) } }

          # Whether any wobbling note's vibrato carries its swing on (Audio::Vibrato#carries): only then
          # does a note carry a byte saying whether it starts the swing over.
          def self.carries_in?(notes) = notes.each_value.any? { |list| list.any? { |note| note.vibrato&.carries } }

          # Whether any wave note names a waveform of its own (Note#names_wave).
          def self.waves_in?(notes) = notes.each_value.any? { |list| list.any?(&:names_wave) }

          # One note of a part as the music table holds it, with what it is to the interpreter: the
          # song's name, the part, the voice it plays on, its pitch (0 for a rest), its volume, and
          # how it fades or swells, how it slides its pitch and how it wobbles when the note or its
          # part asked for it (IR::Tunes.said_fade, IR::Tunes.said_slide, IR::Tunes.said_vibrato), and
          # the speaker it plays from when it is one (IR::Tunes.note_side), and the shapes a square
          # note names (IR::Tunes.said_duty). A wave note's waveform (IR::Tunes.said_wave) and whether
          # it is the note's own (+names_wave+), and whether a drum hit rattles (IR::Tunes.said_metallic).
          Note = Data.define(:song, :part, :voice, :pitch, :volume, :fade, :slide, :vibrato, :side, :duty, :wave, :names_wave,
                             :metallic)

          # A note's fade rides in its tuning's top four bits, which a square or noise note never
          # uses: a square voice's period is eleven bits and the hiss's clock eight. The player
          # takes them out and puts them under the note's volume, where the voice's register keeps
          # them. A noise note that names a fade also sets NOISE_HAS_FADE, since a drum that names none
          # rings out as its part sets and a fade of nothing — a hit that holds — would read the
          # same. A song that names no fade has nothing there, and is the bytes it was.
          FADE_SHIFT = 12
          NOISE_HAS_FADE = 0x0800

          # A sound effect as the Color's player reads it (Runtime::Effects): its name, its number
          # among the game's effects in the order declared, its rank as a number of a byte (#rank),
          # its group and priority, how many frames it lasts, its parts, and whether it keeps its
          # voices to its end.
          Effect = Data.define(:name, :number, :rank, :group, :priority, :total_frames, :parts, :keeps_voices)

          # A part of a sound effect: the voice it plays on, what the voice sounds like (as a song's
          # part has it, #tone_of), and the label of its notes and how many there are.
          EffectPart = Data.define(:voice, :tone, :label, :count)

          # +banked+ keeps each song's notes in the cartridge's banks rather than the part always in
          # view (#sections). +effects_in_banks+ keeps the sound effects' there too, each with a row
          # that holds what it is, and has them played from those rows (Runtime::EffectTable).
          # +entries_in_banks+ keeps the songs' entries in a bank as well, with their notes in banks
          # (#emit_song_entries).
          def initialize(program, banked: false, effects_in_banks: false, entries_in_banks: false)
            @songs = Tunes.declared_songs(program)
            @effect_names = Tunes.effects(program).uniq
            @effects_in_banks = effects_in_banks && !@effect_names.empty?
            @entries_in_banks = entries_in_banks && !@songs.empty?
            @banked = banked || @effects_in_banks || @entries_in_banks
            @driver_timer = Runtime::DriverTimer.plan_of(program, @songs)
            @blank_plan = (Runtime::DriverTimer.blank_plan_of(program) if @driver_timer.nil? && !@songs.empty?)
            # A driver's timer runs the player itself; the clock below counts an effects' timer by
            # the frame.
            @effect_clock_step = (Tunes.effect_clock_step(program, program.described_console) unless @driver_timer)
            @effect_tempo_step = @effect_clock_step && Tunes.effect_tempo_step(program)
            @effect_count_at_song_start = @effect_tempo_step && Tunes.effect_count_at_song_start(program)
            @tune_tempo_steps = @effect_tempo_step && Tunes.tune_tempo_steps(program)
            @tempo_varies = !@effect_tempo_step.nil? && Tunes.effect_tempo_varies?(program)
          end

          # What the sound effects' timer adds a frame, or nil for effects that count frames
          # (IR::Tunes.effect_clock_step).
          attr_reader :effect_clock_step

          # ...and what their tempo adds on each of a driver's interrupts, or nil where they name none
          # (IR::Tunes.effect_tempo_step).
          attr_reader :effect_tempo_step

          # Where a song's start sets the effects' tick count, or nil (IR::Tunes.effect_count_at_song_start).
          attr_reader :effect_count_at_song_start

          # ...and what it adds while each song plays, by the song's place in the music table, or nil where
          # the effects count at a tempo of their own (IR::Tunes.tune_tempo_steps).
          attr_reader :tune_tempo_steps

          # Whether the effects' tempo count adds something of its own until it next comes round: after a
          # song's start sets it, or on the tune's tempo (Runtime::Music::TEMPO_NOW).
          def counts_tempo_now? = @tempo_varies

          # How the game's sound driver counts on its timer (Runtime::DriverTimer::Plan), or nil for
          # a game whose driver names none.
          attr_reader :driver_timer

          # How a game with songs and no driver timer keeps its sound words: the same request list,
          # heard at each blank (Runtime::DriverTimer.blank_plan_of), or nil.
          attr_reader :blank_plan

          # The plan whose request list the work memory holds, of either kind.
          def request_plan = @driver_timer || @blank_plan

          def banked? = @banked
          def effects_in_banks? = @effects_in_banks
          def entries_in_banks? = @entries_in_banks

          # The most bytes a song's entry takes: how long it is, where it comes round from, whether it
          # ends, how many parts, and each part's entry, in a game whose notes are in banks.
          ENTRY_HEAD = 6
          ENTRY_MOST = ENTRY_HEAD + (Runtime::Music::PARTS * (ENTRY_BANK + 1))

          # The number +name+ is played by.
          def number(name)
            @songs.index { |song| song.name == name } or raise LoweringError, "the song #{name.inspect} is not declared"
          end

          def any? = !@songs.empty?

          # Whether any song the game plays as a tune plays once (IR::Tunes.plays_once?): only then does
          # the player keep a tune that has reached its end, to quiet it on the frame after
          # (Runtime::Music::ENDED). A sound effect that says it plays once is played by the effects'
          # player, which plays every effect once, so it asks for nothing here.
          def tune_plays_once? = @songs.any? { |song| Tunes.plays_once?(song) && !@effect_names.include?(song.name) }

          # The game's sound effects, in the order declared.
          def effects
            @effects ||= @effect_names.each_with_index.map do |name, number|
              song = song_named(name)
              parts = voices_of(song).each_with_index.map do |(part, voice), p|
                EffectPart.new(voice: voice, tone: tone_of(part, voice), label: "sfx_notes_#{number}_#{p}",
                               count: part.events.length)
              end
              Effect.new(name: name, number: number, rank: rank(Tunes.effect_rank(song, number)), group: song.group,
                         priority: song.priority || 0, total_frames: song.total_frames, parts: parts,
                         keeps_voices: song.keeps_voices == true)
            end
          end

          # The effects in the order a frame plays them, highest rank first (IR::Tunes.effects_by_rank).
          def effects_by_rank = effects.sort_by { |effect| -effect.rank }

          # Who holds a voice, as one byte. The interpreter settles who sounds on a voice two players
          # want by a rank of 24 bits (IR::Tunes.song_rank, IR::Tunes.effect_rank); the Color keeps
          # instead each rank's place among every rank the game can have, the lowest first. The
          # order is the same, so every comparison comes out the same, and rank 0 — nobody, or a
          # song of no priority — is place 0.
          def rank(full)
            ranks.index(full) or raise LoweringError, "the rank #{full} is not among the game's"
          end

          # The section the songs are kept in: a table of where each song is, then each song —
          # how long it is, where it comes round from, whether it ends, how many parts, and for
          # each part its voice, what the voice sounds like, and its two lists of notes. Then each
          # song's rank (#rank), and for each rank whether it is a sound effect's; and each sound
          # effect's notes, as it plays them once.
          #
          # Songs kept in banks. The part of the cartridge always in view holds 16384 bytes, the
          # framework's own code among them, so a game with much music cannot keep every note there.
          # One whose songs do not fit (GBC#build) keeps each part's notes in a bank of the cartridge
          # instead, a section a part, and its entry names which bank; the player puts that bank in
          # view while it reads the part (Runtime::Music). What a song is — how long, its parts —
          # and the sound effects' notes stay in view.
          #
          # Songs' entries kept in a bank too (#entries_in_banks?). What a song is still takes a few
          # dozen bytes a song in view, so a game that keeps adding songs fills that part with them.
          # Such a game keeps the table of where each song is, and every song's entry, in a section of
          # their own in the banks, and the player copies the entry of a song into work memory as the
          # song starts (Runtime::Music::ENTRY_COPY), with that bank put in view for the copy. It
          # copies ENTRY_MOST bytes whatever the song's parts, so the section ends with enough
          # bytes after the last entry for that copy to read only the section's own.
          def sections
            asm = SM83.new("music", home: :fixed, holds: SONGS)
            entries = entries_in_banks? ? SM83.new("music songs", home: :banked, holds: SONGS) : asm
            entries.label("music_songs")
            @songs.each_index { |i| entries.data_words("music_song_#{i}") }
            parts = @songs.each_with_index.map { |song, i| emit_song(entries, song, i) }
            if entries_in_banks?
              entries.data_bytes(Array.new(ENTRY_MOST, 0))
              parts.unshift(entries.section)
            end
            asm.label("music_waves")
            waveforms.each { |shape| asm.data_bytes(packed_waveform(shape)) }
            asm.data_bytes(0) # a label has to be somewhere
            if @tune_tempo_steps # what the effects' tempo count adds while each song plays, nought for none
              asm.label("music_tune_tempo_steps")
              asm.data_words(0, *@tune_tempo_steps)
            end
            emit_effects(asm) unless effects.empty?
            [asm.section, *parts.flatten, *effect_sections]
          end

          # What a row of music_sfx_index holds beside where the effect's row is: its group as a number
          # from 1, nought for none.
          def group_number(effect)
            return 0 if effect.group.nil?

            1 + effects.map(&:group).compact.uniq.index(effect.group)
          end

          # Each effect's row and notes in a section of their own in the banks, which the row names
          # the notes from (Runtime::EffectTable says what a row holds).
          def effect_sections
            return [] unless effects_in_banks?

            effects.map do |effect|
              row = SM83.new("sfx #{effect.number}", home: :banked, holds: SONGS)
              row.label("sfx_row_#{effect.number}")
              row.data_bytes(effect.keeps_voices ? 1 : 0)
              row.data_words(effect.total_frames)
              row.data_bytes(effect.parts.length)
              effect.parts.each do |part|
                row.data_bytes(part.voice, part.tone)
                row.data_words(part.count, part.label)
              end
              emit_effect_notes(row, effect)
              row.section
            end
          end

          def emit_effect_notes(asm, effect)
            song = song_named(effect.name)
            voices_of(song).zip(effect.parts) do |(part, voice), played|
              asm.label(played.label)
              part.events.each { |event| emit_note(asm, voice, part, event) }
            end
          end

          # What stays in view of the effects kept in banks: where each one's row is, with its rank,
          # group and priority.
          def emit_effect_index(asm)
            asm.label("music_sfx_index")
            effects.each do |effect|
              asm.data_words("sfx_row_#{effect.number}")
              asm.data_bank_of("sfx_row_#{effect.number}")
              asm.data_bytes(effect.rank, group_number(effect), effect.priority)
            end
            # The effects' numbers, highest rank first: what a wake with many asks walks to put
            # AWAKE in rank order at once (Runtime::EffectTable#emit_sort_awake).
            asm.label("music_sfx_by_rank")
            asm.data_bytes(effects_by_rank.map(&:number))
          end

          # Every list of notes in the section, by its label: each note, in the order the list holds
          # them, NOTE_BYTES apart.
          def notes
            lists = @songs.each_with_index.each_with_object({}) do |(song, i), held_lists|
              passes = Tunes.loop_passes(song)
              voices_of(song).each_with_index do |(part, voice), p|
                pass = passes.fetch(song.voices.index(part))
                Music.lists_kept(pass).each do |which, held|
                  held_lists["music_notes_#{i}_#{p}_#{which}"] = held.map { |event| note_of(song, part, voice, event) }
                end
              end
            end
            effects.each do |effect|
              song = song_named(effect.name)
              voices_of(song).zip(effect.parts) do |(part, voice), played|
                lists[played.label] = part.events.map { |event| note_of(song, part, voice, event) }
              end
            end
            lists
          end

          # Whether any song or sound effect sets how a note fades or swells: the player takes a
          # note's fade out of its tuning only in a game that has one to take.
          def fades?
            @songs.any? { |song| song.voices.any? { |part| part.events.any? { |event| Tunes.said_fade(part, event) } } }
          end

          # Whether any song or sound effect has a note that slides its pitch: only then does a note
          # carry a byte for it (.note_bytes), and the player write it.
          def slides?
            @slides = Music.slides_in?(notes) unless defined?(@slides)
            @slides
          end

          # ...and one that wobbles: only then does a note carry two bytes for it, and the player
          # move a voice's pitch a frame at a time.
          def wobbles?
            @wobbles = Music.wobbles_in?(notes) unless defined?(@wobbles)
            @wobbles
          end

          # ...and one that plays from one speaker: only then does a note carry a byte for it, and
          # the player set the speakers its voice plays from.
          def pans?
            @pans = Music.pans_in?(notes) unless defined?(@pans)
            @pans
          end

          # ...and one where a square note sets its shapes: only then does a note carry a byte for
          # them, and the player step a square voice's shape a frame at a time.
          def shapes?
            @shapes = Music.shapes_in?(notes) unless defined?(@shapes)
            @shapes
          end

          # ...and one where a wave note names a waveform of its own: only then does a note carry a
          # byte for it, and each wave note put its waveform in as it starts.
          def waves?
            @waves = Music.waves_in?(notes) unless defined?(@waves)
            @waves
          end

          # How many bytes a note of this game's takes (.note_bytes).
          def note_bytes = Music.note_bytes(slides?, pans?, shapes?, wobbles?, carries?, waves?)

          def carries?
            @carries = Music.carries_in?(notes) unless defined?(@carries)
            @carries
          end

          private

          def note_of(song, part, voice, event)
            _, pitch, _, volume = event
            Note.new(song: song.name, part: part, voice: voice, pitch: pitch, volume: volume || part.volume,
                     fade: (Tunes.said_fade(part, event) unless pitch.zero?),
                     slide: (Tunes.said_slide(part, event) unless pitch.zero?),
                     vibrato: (Tunes.said_vibrato(part, event) unless pitch.zero?),
                     side: (Tunes.note_side(part, event) unless pitch.zero?),
                     duty: (Tunes.said_duty(part, event) unless pitch.zero?),
                     wave: (Tunes.said_wave(part, event) if voice == WAVE_VOICE),
                     names_wave: voice == WAVE_VOICE && !pitch.zero? && !Tunes.own_wave(event).nil?,
                     metallic: (Tunes.said_metallic(part, event) if voice == NOISE_VOICE))
          end

          # A note as the table holds it: when it starts, its tuning with its fade in the top bits
          # plays from one speaker, its speaker, and where one wobbles, its vibrato — then, where a
          # vibrato carries its swing on, whether this note starts the swing over (.note_bytes).
          # plays from one speaker, its speaker, and where one wobbles, its vibrato (.note_bytes).
          def emit_note(asm, voice, part, event)
            at, pitch, _, volume = event
            asm.data_words(at, note_tuning(voice, part, event))
            asm.data_bytes(volume || part.volume)
            asm.data_bytes(own_waveform_number(voice, event)) if waves?
            asm.data_bytes(pitch.zero? ? 0 : Tunes.said_slide(part, event)&.bits || 0) if slides?
            asm.data_bytes(pitch.zero? ? 0 : VBlank::Audio::Pan.bits_of(Tunes.note_side(part, event))) if pans?
            asm.data_bytes(note_shapes(part, event)) if shapes?
            return unless wobbles?

            wobble = Tunes.said_vibrato(part, event) unless pitch.zero?
            moves = VBlank::Audio::Vibrato.moves?(wobble)
            asm.data_words(moves ? wobble.bits : 0)
            asm.data_bytes(moves && !wobble.carries ? 1 : 0) if carries? # 1: the swing starts over
          end

          # A note's shapes as its byte holds them: the ones it or its part named, or else its part's one.
          # A rest's, and every other voice's, are never read, so they are nought.
          def note_shapes(part, event)
            return 0 if event[1].zero? || Tunes.part_kind(part) != :square

            (Tunes.said_duty(part, event) || VBlank::Audio::Duty.one(part.duty)).bits
          end

          # A wave note's own waveform as its byte holds it: its number among #waveforms, 1 up, or
          # nought for its part's (a rest's too, and every other voice's).
          def own_waveform_number(voice, event)
            own = Tunes.own_wave(event) if voice == WAVE_VOICE && !event[1].zero?
            own ? waveforms.index(own) + 1 : 0
          end

          def note_tuning(voice, part, event)
            pitch = event[1]
            fade = Tunes.said_fade(part, event) unless pitch.zero?
            clock = Tunes.said_noise_clock(event)
            tuned = tuning(voice, pitch, clock) | note_rattle(voice, part, event)
            return tuned unless fade

            tuned | (fade.bits << FADE_SHIFT) | (voice == NOISE_VOICE ? NOISE_HAS_FADE : 0)
          end

          # A drum hit given its own rattle keeps it in bit 3 of its tuning's low
          # byte, which is where the noise voice's register (NR43) keeps it and which the clock's bits
          # leave free: the player writes the byte with the part's rattle ORed in, and a part any of
          # whose notes are given one has none of its own there (#tone_of). Nothing for a rest, any other voice,
          # or a part whose notes are given none, which is the bytes it always was.
          NOISE_METALLIC_BIT = 0x08

          def note_rattle(voice, part, event)
            return 0 unless voice == NOISE_VOICE && !event[1].zero? && Tunes.notes_say_metallic?(part)

            Tunes.said_metallic(part, event) ? NOISE_METALLIC_BIT : 0
          end

          # Every rank the game's songs and sound effects can have, and nobody's, lowest first.
          def ranks
            @ranks ||= Tunes.ranks_in_order(@songs, @effect_names.map { |name| song_named(name) }).tap do |all|
              if all.length > 256
                raise LoweringError, "this game's songs and sound effects have #{all.length} different ranks, and a " \
                                     "Game Boy Color build keeps 256. To fix this, use fewer sound effects."
              end
            end
          end

          def song_named(name) = @songs.find { |song| song.name == name } || raise(LoweringError, "the song #{name.inspect} is not declared")

          def emit_effects(asm)
            asm.label("music_ranks")
            asm.data_bytes(@songs.map { |song| rank(Tunes.song_rank(song)) })
            asm.label("music_rank_effects")
            asm.data_bytes(ranks.map { |full| (full & Tunes::ORDER_MASK).zero? ? 0 : 1 })
            return emit_effect_index(asm) if effects_in_banks?

            effects.each { |effect| emit_effect_notes(asm, effect) }
          end

          # Song number +i+ into +asm+: its entry, and its parts' notes after it — or, for songs kept
          # in banks, a section of each part's notes, handed back.
          def emit_song(asm, song, i)
            parts = voices_of(song)
            passes = Tunes.loop_passes(song)
            asm.label("music_song_#{i}")
            asm.data_words(song.total_frames, Tunes.loop_frame(song))
            asm.data_bytes(Tunes.plays_once?(song) ? 1 : 0, parts.length)
            parts.each_with_index do |(part, voice), p|
              pass = passes.fetch(song.voices.index(part))
              asm.data_bytes(voice, tone_of(part, voice))
              again = Music.again_shared?(pass) ? "first" : "again"
              asm.data_words(pass.first.length, pass.again.length, "music_notes_#{i}_#{p}_first", "music_notes_#{i}_#{p}_#{again}")
              asm.data_bank_of("music_notes_#{i}_#{p}_first") if banked?
            end
            parts.each_with_index.filter_map do |(part, voice), p|
              notes_asm = banked? ? SM83.new("music notes #{i} #{p}", home: :banked, holds: SONGS) : asm
              pass = passes.fetch(song.voices.index(part))
              Music.lists_kept(pass).each do |which, notes|
                notes_asm.label("music_notes_#{i}_#{p}_#{which}")
                notes.each { |event| emit_note(notes_asm, voice, part, event) }
              end
              next unless banked?

              notes_asm.data_bytes(0) if notes_asm.here.zero? # a label has to be somewhere
              notes_asm.section
            end
          end

          # A song that comes round from its start plays the same notes every time, so its list for
          # the times after the first is the first list, kept once (IR::Tunes.loop_passes).
          def self.again_shared?(pass) = pass.again == pass.first

          # The lists of notes a part's passes keep, by which pass they are: both, or the first alone
          # when the two are the same.
          def self.lists_kept(pass)
            again_shared?(pass) ? { "first" => pass.first } : { "first" => pass.first, "again" => pass.again }
          end

          # Each part of the song, with the voice it plays on.
          def voices_of(song)
            squares = 0
            song.voices.map do |part|
              voice = case Tunes.part_kind(part)
                      when :square then (squares += 1)
                      when :wave then WAVE_VOICE
                      when :noise then NOISE_VOICE
                      else refuse_part!(song, "plays a recording (`voice ..., plays:`), which a Game Boy Color cannot play")
                      end
              refuse_part!(song, "has more than two parts on the square voices") if voice == 3 && squares == 3
              [part, voice]
            end.tap do |parts|
              voices = parts.map(&:last)
              refuse_part!(song, "has two parts on one voice") unless voices.uniq.length == voices.length
            end
          end

          def refuse_part!(song, what)
            raise LoweringError, "the song #{song.name.inspect} #{what}. To fix this, write it for the square, wave and " \
                                 "noise voices, one part each (two on the square voices)."
          end

          # What a part's voice sounds like, as the player writes it: a square part's duty, as
          # its voice's register has it; a wave part's waveform, by number; a noise part's fade.
          def tone_of(part, voice)
            sound = VBlank::Audio::Sound
            case voice
            when WAVE_VOICE then waveforms.index(part.wave)
            when NOISE_VOICE then sound.fade_step(part.decay) | (part.metallic && !Tunes.notes_say_metallic?(part) ? 0x80 : 0)
            else GameBoySound.duty_bits(part.duty) << 6
            end
          end

          # The numbers a note's voice is tuned by, as its registers take them: the period of a
          # square or wave note, and the hiss's clock (and whether it is the metallic one) for a
          # noise note. REST for a rest.
          def tuning(voice, pitch, clock = nil)
            return REST if pitch.zero?

            sound = VBlank::Audio::Sound
            case voice
            when WAVE_VOICE then GameBoySound.wave_rate(pitch)
            when NOISE_VOICE
              divisor, shift = clock || sound.noise_rung(pitch)
              (shift << 4) | divisor
            else GameBoySound.frequency_value(pitch)
            end
          end

          def waveforms
            @waveforms ||= @songs.flat_map(&:voices).select { |part| Tunes.part_kind(part) == :wave }
                                 .flat_map { |part| Tunes.waves_of(part) }.uniq
          end

          # A waveform's 32 steps as the wave voice keeps them: two to a byte, the first in the
          # high four bits.
          def packed_waveform(shape)
            VBlank::Audio::Sound.wavetable(shape).each_slice(2).map { |high, low| ((high & 0xF) << 4) | (low & 0xF) }
          end
        end
      end
    end
  end
end
