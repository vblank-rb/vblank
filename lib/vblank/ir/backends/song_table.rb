# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      # A game's songs and sound effects, as a table the console's player reads, worked out while the
      # program is built, for the two consoles whose players read this one table: SNES::Music and
      # Genesis::Music, each a subclass. Each console's player is its own (its Runtime::Music).
      #
      # Everything a note does is worked out here, in Ruby: the writes to the sound chips it means
      # (a subclass's #song_writes) and the entries of the interpreter's sound log it is
      # (Reference::Player#play_song_frame and #play_effect_frame), as groups of commands — a chip
      # write, a few bits set, or an entry into the cartridge's sound log. The player on the console
      # only walks each part's notes a frame at a time, settles who sounds on a voice two players
      # want, and hands each note's groups to the chips, so it plays a note exactly as the lowering
      # plays a beep.
      #
      # What a subclass supplies: songs, what a cartridge too full calls the songs; RECORDED_PARTS and
      # PARTS; LoweringError, its console's; #song_writes, its chip writes; #sound_command, one of
      # them as a command of a group; #music_assembler; #recording_volume, a recorded note's volume
      # as its chip wants it; #not_made_yet_error; and #console_title.
      #
      # Who sounds on a voice. The interpreter settles it by a rank of 24 bits (IR::Tunes.song_rank,
      # IR::Tunes.effect_rank); the player keeps instead each rank's place among every rank the game
      # can have, the lowest first (#rank_place), as the Color's does. The order is the same, so
      # every comparison comes out the same, and rank 0 — nobody, or a song of no priority — is
      # place 0.
      #
      # The table, all of it 16-bit words, every place in it counted from its start:
      #
      #   0..10         where the songs, the song lists, the effects, the effects in the order a
      #                 frame plays them, which ranks are an effect's, and the effect lists are
      #   the groups    [command, first number, second number] each, nought after the last
      #   the lists     for each song list where it is; each how many songs and each one's number
      #   the songs     a word for each song, numbered in the order declared: where its record is
      #   a record      its length in frames, the frame it comes round from, 1 if it plays once,
      #                 how many parts, where its group logging [:stop_music] is, the voices its
      #                 parts play on (a bit each), and its rank's place; then for each part where
      #                 its first time round's notes are and how many, and the same for every time
      #                 after (IR::Tunes.loop_passes), where its loudness groups are, whether its
      #                 voice holds a note, its channel (#part_layout), and where its own loop's
      #                 two words are, nought for a part that has none (PART_LOOP); in a table where a part keeps the
      #                 fraction of a frame its loop has, three words more
      #   a note        its frame, where its two groups are, its volume as written, and whether it
      #                 makes a sound (Reference::Player#sounds?)
      #   the effects   a word for each, numbered in the order declared: where its record is;
      #                 then the numbers in rank order; then a word for each rank's place, 1 when
      #                 it is an effect's; then for each effect list where it is, and each how many
      #                 effects and each one's number
      #   an effect     its rank's place, its group (counted from 1, nought for none), its
      #                 priority, its length in frames, how many parts, where its group logging
      #                 [:sound_effect ...] is; then for each part where its notes are, how many,
      #                 where its group letting the voice go at its end is, and its channel
      class SongTable
        # What the songs are to the author, for a cartridge too full for them.
        SONGS_WHAT = "the game's songs and sound effects"
        SONGS_FIX = "make its songs shorter, or use fewer of them"

        # Where the table's first words are.
        SONGS_AT = 0
        LISTS_AT = 2
        EFFECTS_AT = 4
        BY_RANK_AT = 6
        RANK_KINDS_AT = 8
        EFFECT_LISTS_AT = 10
        HEADER_WORDS = 6

        # Where each number is, in bytes: in a song's record, then in each part's entry after it
        # (where its notes are, and how many), in a note, and how long a group's command is.
        LENGTH = 0
        LOOP_FRAME = 2
        PLAYS_ONCE = 4
        PART_COUNT = 6
        STOP_LOG = 8
        VOICES = 10
        RANK = 12
        RECORD_BYTES = 14
        NOTES_AT = 0
        NOTE_COUNT = 2
        AGAIN = 4 # The same two for every time round after the first
        LOUDNESS_GROUPS = 8 # Where the places of the part's loudness groups are, one for each of VOLUMES
        HOLDS = 10 # 1 when its voice holds a note for a new level to reach
        CHANNEL = 12
        # Where a part that loops on its own (Audio::Music::PartLoop) has its record: the frame it comes round at, and
        # the frame it comes round to, two words. Nought for a part that follows the song's own loop.
        PART_LOOP = 14
        PART_BYTES = 16
        NOTE_FRAME = 0
        NOTE_HEAD = 2
        NOTE_TAIL = 4
        NOTE_VOLUME = 6
        RINGS_ALONE = 0x100 # In a note's volume word: it fades by itself, and is not held for a new level
        SLIDES = 0x200 # It slides, so its NOTE_WOBBLE word is where its slide's record is
        PLAIN_VOLUME = RINGS_ALONE - 1 # What of the word is the volume
        # ...and which instrument of its part an FM note plays, 0 for the part's own and 1 on for the others in the order they
        # are named, so a held note strikes again with the operators of its own instrument (#fm_variants_of).
        FM_VARIANT_SHIFT = 12
        FM_VARIANT_BITS = 0x7000
        MOST_FM_VARIANTS = (FM_VARIANT_BITS >> FM_VARIANT_SHIFT) + 1
        # ...and which of the part's lists of loudness groups a note from one speaker takes, kept
        # with its volume, so a held note strikes again on its own side.
        LEFT_ONLY = 0x400
        RIGHT_ONLY = 0x800
        NOTE_SOUNDS = 8 # ...in its low bit; its place in a loop that keeps its fraction of a frame (NOTE_PLACE_AT) above
        NOTE_PLACE_AT = 8
        NOTE_RECORDING = 10 # A recorded part's note: its row of "recording_plays", one up; nought for a rest
        GLIDES = 0x8000 # In that word: it carries on the note sounding, rather than striking
        NOTE_SWELL = 10 # The same word, on a console voice: where its swell's record is, nought for none
        NOTE_WOBBLE = 12 # Where its wobble's record is, nought for a note that holds its pitch
        NOTE_SHAPES = 14 # Where its shapes' record is, nought for a note that holds its shape
        NOTE_BYTES = 16
        # A note's first five words, up to and including the one that says whether it sounds. A console whose player
        # reads nothing past them (#note_bytes) keeps its notes this long.
        NOTE_SHORT_BYTES = 10
        # A wobble's record (#wobble_record), in bytes: the frames it waits, the frames each swing
        # holds, and the groups that take the voice above and below the note's pitch and log it.
        WOBBLE_WAITS = 0
        WOBBLE_SPEED = 2
        WOBBLE_UP = 4
        WOBBLE_DOWN = 6
        WOBBLE_CARRIES = 8 # 1 when a note takes up the swing where the voice's last one left it
        # A swell's record (#swell_record), in bytes: how much the count must reach for a step of
        # loudness, and where each of three lists of groups is, one for each of VOLUMES.
        SWELL_STEP = 0
        SWELL_STARTS = 2
        SWELL_HOLDS = 34
        SWELL_ONWARDS = 66
        SWELL_CLIMBS = 98 # A console that climbs a swell itself keeps one more list, the writes of each loudness it climbs to
        SLIDE_END = 0xFFFF # Ends a slide's record (#slide_record)
        LEVEL_VOLUMES = (IR::Tunes::FULL_LEVEL + 1) * 2 # A recorded note's voice volumes, after its log groups (#recorded_level_record)
        SLIDING_CHANNEL = 1 # The one voice that slides, a song's first square part
        # A song part's note is a kind and a few parts of its own (#kind_notes?). A kind is what
        # notes of one pitch and loudness share: the words of a note from NOTE_HEAD on, in the order
        # of the note's own words, so a kind's word is the note's word at NOTE_HEAD more than its
        # offset in the kind (#kind_words). Kinds are in the table from KINDS_AT, right after its
        # first words, each one
        # #kind_bytes long. A note's own parts are where SongTable.kind_entry says: the frame is first,
        # and a player finds each of the others at the offset the entry gives it.
        KINDS_AT = HEADER_WORDS * 2
        KindEntry = Data.define(:frame_at, :end_at, :kind_at, :place_at, :end_place_at, :bytes, :narrow)

        # Where a note's end comes in the note a player reads, whose words are a note's
        # (#note_words): after
        # +base+ bytes (note_base_bytes), and its place a word after that. A kind is the note's words from
        # NOTE_HEAD to +base+.
        def self.note_end_at(base) = base
        def self.note_end_place_at(base) = base + 2
        def self.kind_length(base) = base - NOTE_HEAD

        # What a narrow note's duration byte holds for a note that is not followed by a rest of its
        # own, and the most it can hold for one that is.
        NARROW_NEVER_ENDS = 0xFF
        NARROW_LONGEST = 0xFE
        NARROW_KINDS = 0x100

        # Where the parts of a song part's note are, when notes are kept as kinds. +ends+ is a game
        # whose notes keep the frame their rest comes on (note_ends_in?), +places+ one that keeps
        # the place of a note past its frame (note_places_in_table?). A part is nil where a note
        # does not have it. The frame is a word at the start. In a wide note every other part is a
        # word (the frame of its rest, the kind's number and the places, which sit in the high
        # byte). In a narrow note (+narrow+, which #narrow_notes? says a table can have) each is a
        # byte: how many frames after the note its rest comes (NARROW_NEVER_ENDS for none), the
        # kind's number, and the places. The builder (#kind_note_words) and a player read this one
        # table.
        def self.kind_entry(ends:, places:, narrow:)
          unit = narrow ? 1 : 2
          end_at = ends ? 2 : nil
          kind_at = 2 + (ends ? unit : 0)
          place_at = places ? kind_at + unit : nil
          end_place_at = places && ends ? kind_at + (2 * unit) : nil
          used = [end_at, kind_at, place_at, end_place_at].compact.max + unit
          KindEntry.new(frame_at: 0, end_at: end_at, kind_at: kind_at, place_at: place_at, end_place_at: end_place_at,
                        bytes: used + (used.odd? ? 1 : 0), narrow: narrow)
        end

        COMMAND_FIRST = 2
        COMMAND_SECOND = 4
        COMMAND_BYTES = 6

        # ...and in an effect's record, and each of its parts' entries (where its notes are and how
        # many, and CHANNEL, as a song's part has them).
        EFFECT_RANK = 0
        EFFECT_GROUP = 2
        EFFECT_PRIORITY = 4
        EFFECT_LENGTH = 6
        EFFECT_PART_COUNT = 8
        EFFECT_START_LOG = 10
        EFFECT_RECORD_BYTES = 12
        EFFECT_RELEASE = 4

        # The most parts a song has on the voices the Advance plays itself. A subclass adds the
        # parts that play recordings (RECORDED_PARTS, PARTS).
        CONSOLE_PARTS = 4

        # The most parts of a song that play an FM instrument (Audio::FMInstrument): none, for a console with no FM
        # chip. A console that has one says how many voices it has.
        FM_PARTS = 0

        # A recorded part's channel: past the console voices' channels, this and its place among the
        # song's recorded parts. Its notes are played in Runtime::Recordings' places, the part's own
        # number there (owner) the place among them one up.
        RECORDED_CHANNEL = 0x10
        def self.recorded?(channel) = channel >= RECORDED_CHANNEL

        # The volumes a voice the Advance plays itself has, and so the loudnesses a level can take a
        # note to (IR::Tunes.scaled_volume).
        VOLUMES = (0..15).freeze

        # The commands of a group besides the chips' own (a console's Runtime::Sound): the
        # group's end, and an entry into the sound log.
        GROUP_END = 0
        GROUP_LOG = 4
        # A group's command that runs another group, whose place is its first number, then goes on
        # with its own (#group_calls?). A console whose player walks a group that way keeps what
        # several notes share, an instrument's registers for one, once.
        GROUP_CALL = 10
        # A group's command that keeps the number of the instrument a note loads, for a voice a
        # play borrows from the songs (IR::ChipSounds), to load again as the voice goes back.
        GROUP_KEEP = 12

        # What a tune stopping logs. The interpreter logs [:stop_music] whichever tune it was
        # (Reference::Player#silence_song), and which voices the stop lets go of depends on the
        # tune. A tune whose every voice an effect holds logs no note to tell it by, so the
        # cartridge logs each tune's stop as an entry of its own, [:stop_music, name], which reads
        # back as the interpreter's [:stop_music] (Music.interpreter_entry, for HeadlessRun's log)
        # and tells the checked run which tune stopped (HeadlessRun#audio_as_logged).
        def self.stop_entry(name) = [:stop_music, name]

        # A cartridge's log entry in the interpreter's words: a stop without its tune.
        def self.interpreter_entry(entry) = entry.first == :stop_music ? [:stop_music] : entry

        # Whether +program+ sets how loud its music plays (`music_volume`, or a fade), and so logs and
        # writes each note's loudness (Reference::Player#play_song_frame with a level): whether a run
        # can reach its music volume, which is then one of the variables the lowering keeps.
        def self.follows_level?(program) = IR::Reach.variables(program).include?(IR::Tunes::LEVEL)

        # Whether any note of +program+'s songs wobbles its pitch, and so the player needs to.
        # Whether any song of +program+ keeps the fraction of a frame its loop has (IR::Tunes.exact_loop).
        def self.exact_loops?(program) = IR::Tunes.declared_songs(program).any? { |song| IR::Tunes.exact_loop(song) }

        # Whether any part of +program+'s songs loops on its own and keeps the fraction of a frame its loop has (PART_LOOP's
        # three words more, and the part's notes' places).
        def self.part_exact_loops?(program) = IR::Tunes.declared_songs(program).any? { |song| IR::Tunes.part_exact_loops?(song) }

        # Whether any song of +program+ has parts that loop each on its own (IR::Tunes.part_loops?).
        def self.part_loops?(program) = IR::Tunes.declared_songs(program).any? { |song| IR::Tunes.part_loops?(song) }

        # Whether the game's driver has a sound effect take a voice from the song for good
        # (Audio::SoundDriver's +effects_take_voices_from_song+).
        def self.effects_take_voices?(program) = IR::Tunes.declared_songs(program).any?(&:effects_take_voices)

        # Whether any note of +program+'s songs falls by a set number of steps a tick (Audio::NoteFall).
        def self.falls?(program) = any_note?(program) { |_part, event| !IR::Tunes.said_fall(event).nil? }

        def self.fm_parts?(program) = IR::Tunes.declared_songs(program).any? { |song| song.voices.any? { |part| IR::Tunes.part_kind(part) == :fm } }
        def self.wobbles?(program) = any_note?(program) { |part, event| Audio::Vibrato.moves?(IR::Tunes.said_vibrato(part, event)) }

        # Whether any note of +program+'s songs steps through shapes.
        def self.steps_shapes?(program) = any_note?(program) { |part, event| IR::Tunes.said_duty(part, event)&.steps? }

        # Whether a note of +program+'s songs swells under a music volume, and so the player
        # counts along with the sound chip to stop it there (Runtime::Music's rt_music_swells).
        def self.swells_under_level?(program)
          follows_level?(program) && any_note?(program) { |part, event| swells_on_console_voice?(part, event) }
        end

        # Whether any note of +program+'s songs swells by itself on a console voice.
        def self.swells?(program) = any_note?(program) { |part, event| swells_on_console_voice?(part, event) }

        # Whether +event+ of +part+ is a square note or drum hit that swells by itself.
        def self.swells_on_console_voice?(part, event)
          event[1].positive? && IR::Tunes.said_fade(part, event)&.swells_by_itself? &&
            %i[square noise].include?(IR::Tunes.part_kind(part))
        end

        # Whether a note of a song's recorded part plays a recording with a hold point
        # (`holds_from:`), which goes back to the hold at its end (Reference::Mixer#mix_voice).
        def self.recording_holds?(program)
          declared = program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
          any_note?(program) do |part, event|
            next false unless IR::Tunes.part_kind(part) == :recorded

            node = declared[event[2] || part.instrument]
            node && Assets::Sample.of(node).loop_length.positive?
          end
        end

        # Whether any note of +program+'s songs carries on the one sounding, and so its player can.
        def self.glides?(program) = any_note?(program) { |_part, event| IR::Tunes.glides?(event) }

        # Whether any note of +program+'s songs slides its pitch, and so the player walks its pitches.
        def self.slides?(program) = IR::Tunes.slides?(program)

        # Whether a note of an FM part slides its pitch, which gives each FM voice a cursor through its slide's record.
        def self.fm_slides?(program)
          program.walk.select { |node| node.kind == :song }.any? do |song|
            song.voices.any? do |part|
              IR::Tunes.part_kind(part) == :fm && part.events.any? { |event| event[1].positive? && Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event)) }
            end
          end
        end

        # Whether an FM part of a song of +program+ names another instrument for some notes in a game that follows the music
        # volume, so a note's loudness must be worked out for the operators of the instrument it plays (#fm_variants_of).
        def self.fm_variants?(program)
          follows_level?(program) && program.walk.select { |node| node.kind == :song }.any? do |song|
            song.voices.any? { |part| IR::Tunes.part_kind(part) == :fm && part.events.any? { |event| event[2] && event[2] != part.fm } }
          end
        end

        # Whether a note from one speaker must stay there as the music volume moves, and so a part
        # keeps its loudness groups for each side.
        def self.sides_under_level?(program)
          follows_level?(program) && any_note?(program) { |part, event| IR::Tunes.note_side(part, event) }
        end

        def self.any_note?(program)
          program.walk.select { |node| node.kind == :song }.any? do |song|
            song.voices.any? { |part| part.events.any? { |event| event[1].positive? && yield(part, event) } }
          end
        end

        def initialize(program)
          @songs = IR::Tunes.declared_songs(program)
          @lists = program.walk.select { |node| node.kind == :song_list }.uniq(&:name)
          @effect_lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
          @effect_names = IR::Tunes.effects(program).uniq
          @first_fm_channel = IR::Tunes.first_fm_channel(program)
          @follows_level = self.class.follows_level?(program)
          @fm_variants = self.class.fm_variants?(program)
          @note_ends = note_ends_in?(program)
        end

        # The number list +name+ is picked from by, counted from nought.
        def list_number(name)
          @lists.index { |list| list.name == name } or raise self.class::LoweringError, "the song list #{name.inspect} is not declared"
        end

        # The number effect list +name+ is picked from by, counted from nought.
        def effect_list_number(name)
          @effect_lists.index { |list| list.name == name } or
            raise self.class::LoweringError, "the sound effect list #{name.inspect} is not declared"
        end

        # The number +name+ is played by, counted from 1: nought is no tune.
        def number(name)
          (@songs.index { |song| song.name == name } or raise self.class::LoweringError, "the song #{name.inspect} is not declared") + 1
        end

        # Whether the game has sound effects, whose player shares the voices with the tune's.
        def effects? = !@effect_names.empty?

        # How many sound effects the game has.
        def effect_count = @effect_names.size

        # The sound effects' names (#song_writes' Voicing).
        def effect_names = @effect_names.dup

        # The places in the rank order (#ranks) that are sound effects' ranks rather than a song's or
        # nobody's: what the table's rank kinds mark 1 (RANK_KINDS_AT). A player keeps who holds a
        # voice as a place, so a reader tells an effect's voice from the tune's by these.
        def effect_rank_places = ranks.each_index.reject { |place| (ranks[place] & IR::Tunes::ORDER_MASK).zero? }

        # Each song's parts, effects' included, by [the song's name, its channel] (#song_writes' Voicing).
        def parts
          @songs.each_with_object({}) do |song, held|
            channels_of(song).each { |part, channel| held[[song.name, channel]] = part }
          end
        end

        # Whether any song has a part that plays a recording.
        def recorded_parts? = @songs.any? { |song| song.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded } }

        # The table, as words. +voicing+ is the game's (#song_writes' Voicing), and the block gives
        # the number the cartridge's sound log keeps an entry as. +recordings+ (the lowering) gives
        # the row of "recording_plays" a recorded part's note plays (Lowering::Sound#recorded_note_row),
        # for its recording, its pitch, its volume as written and its shape (the note's or the part's).
        #
        # Songs' notes apart (+notes_apart+), for a console that keeps them out of the table because
        # the table would not fit where its player reads it (SNES::SongBanks). Each song part's two
        # lists of notes then go one after another in #apart_note_words instead of after the song's
        # record, and the part's entry names where each list starts there as a note's number, counted
        # from nought, not as a place in the table. A sound effect's notes stay in the table. The
        # rest of the table is laid out as it always is, so a console that never asks is unchanged.
        def words(voicing, recordings: nil, notes_apart: false, &number_of)
          @recordings = recordings
          @apart_notes = notes_apart ? [] : nil
          @songs.each { |song| refuse_parts!(song) }
          @part_exact = @songs.any? { |song| IR::Tunes.part_exact_loops?(song) }
          @groups = [] # every group's commands, each once, in the order first met
          @wobble_records = [] # every wobble's record, each once
          @shape_records = [] # every note's shapes' record, each once
          @swell_records = [] # every swell's record, each once
          @slide_records = [] # every slide's record, each once
          @level_records = [] # every recorded note's loudnesses by level, each once
          # A tune stopping logs its own stop (Music.stop_entry); the voices it lets go of are worked
          # out as it stops, since a sound effect may hold some of them (Runtime::Music's rt_music_quiet).
          tunes = @songs.map do |song|
            stop_log = keep_group([[GROUP_LOG, yield(self.class.stop_entry(song.name)), 0]])
            [song, stop_log, channels_of(song).map { |part, channel| part_layout(song, part, channel, voicing, &number_of) }]
          end
          effects = @effect_names.map { |name| effect_layout(song_named(name), voicing, &number_of) }
          @kinds = kind_notes? ? kinds_of(tunes) : []
          @kind_numbers = @kinds.each_with_index.to_h
          @narrow_notes = kind_notes? && narrow_notes_fit?(tunes)

          table = Array.new(HEADER_WORDS + (@kinds.size * kind_bytes / 2), 0)
          places = {}
          @groups.each do |commands|
            places[commands] = table.size * 2
            table.concat(commands.flat_map { |command, first, second| [command, command == GROUP_CALL ? places.fetch(first) : first, second] }, [GROUP_END])
          end
          @wobble_records.each do |record|
            wait, speed, up, down, carries = record
            places[record] = table.size * 2
            table.concat([wait, speed, places.fetch(up), places.fetch(down), carries])
          end
          @shape_records.each do |groups|
            places[groups] = table.size * 2
            table.concat(groups.map { |commands| commands ? places.fetch(commands) : 0 })
          end
          @swell_records.each do |record|
            places[record] = table.size * 2
            table.concat([record.first, *record.drop(1).map { |commands| places.fetch(commands) }])
          end
          @slide_records.each do |record|
            places[record] = table.size * 2
            table.concat(record.map { |commands| commands ? places.fetch(commands) : 0 } << SLIDE_END)
          end
          @level_records.each do |record|
            places[record] = table.size * 2
            logs, volumes = record.partition { |word| word.is_a?(Array) }
            table.concat([*logs.map { |commands| places.fetch(commands) }, *volumes])
          end
          @kinds.each_with_index { |kind, number| table[HEADER_WORDS + (number * kind_bytes / 2), kind_bytes / 2] = kind_words(kind, places) }
          lay_out_lists(table, LISTS_AT, @lists.map { |list| list.songs.map { |name| number(name) } })
          table[SONGS_AT / 2] = table.size * 2
          lay_out_records(table, tunes) { |tune| song_words(tune, places) }
          table[EFFECTS_AT / 2] = table.size * 2
          lay_out_records(table, effects) { |effect| effect_words(effect, places) }
          table[BY_RANK_AT / 2] = table.size * 2
          table.concat([effects.size, *effects.each_index.sort_by { |e| -effects[e][:rank] }])
          table[RANK_KINDS_AT / 2] = table.size * 2
          table.concat(ranks.each_index.map { |place| effect_rank_places.include?(place) ? 1 : 0 })
          lay_out_lists(table, EFFECT_LISTS_AT, @effect_lists.map { |list| list.effects.map { |name| @effect_names.index(name) } })
          refuse_table_too_long!(table)
          table
        end

        # The song parts' notes, as words, from the last #words told +notes_apart+, each note
        # NOTE_BYTES long and numbered by its place among them.
        def apart_note_words = @apart_notes.dup

        # Whether the game sets its music volume (Music.follows_level?).
        def follows_level? = @follows_level

        # Whether a note fades or moves by itself, so a new music volume is not set on it again, and
        # waits for the next note (Reference::Player: a note that changes by itself is not held).
        def rings_alone?(part, event) = IR::Tunes.changes_by_itself?(part, event)

        # Whether the notes can each be a few bytes (SongTable.kind_entry): there are no more kinds
        # than a byte counts and every note's rest comes within what a byte holds. Known once the
        # table's kinds are.
        def narrow_notes? = @narrow_notes

        # The section the table is kept in, labelled "music_data".
        def section(words)
          asm = music_assembler
          asm.label("music_data")
          asm.data_words(words)
          asm.section
        end

        private

        # A console whose table has a limit of its own says so here.
        def refuse_table_too_long!(_table) = nil

        # What a swell's start does at +volume+ besides logging it. A chip that climbs by itself needs
        # nothing, as the voice must stay at its full volume to be heard climbing.
        def swell_start_commands(_channel, _volume) = []

        # Whether a swell is counted by the player when the game follows no music volume. A chip that climbs a swell by
        # itself needs it counted only to be held under the music volume; a chip that cannot climbs by the player's count.
        def counts_swells_without_level? = false

        # The groups of writes that take a climbing voice to each loudness (VOLUMES), for a console whose player
        # climbs a swell itself (SWELL_CLIMBS). The default has none.
        def swell_climb_groups(_channel) = []

        # A table of +lists+ (each a list of numbers) at the end of +table+, its place in the
        # header's word +at+: a word for each list, where it is; then each, its length and numbers.
        def lay_out_lists(table, at, lists)
          table[at / 2] = table.size * 2
          index = table.size
          table.concat(Array.new(lists.size, 0))
          lists.each_with_index do |numbers, i|
            table[index + i] = table.size * 2
            table.concat([numbers.size, *numbers])
          end
        end

        # A word for each of +records+, where it is, and then each one's words, as the block gives
        # them for a record starting at the place it is given.
        def lay_out_records(table, records)
          index = table.size
          table.concat(Array.new(records.size, 0))
          records.each_with_index do |record, i|
            table[index + i] = table.size * 2
            table.concat(yield(record).call(table.size))
          end
        end

        # The words a song's record holds past its head for a loop that keeps its fraction of a frame: none
        # unless a subclass's player plays one.
        def loop_words(_song) = []

        # A tune's record and what follows it, as a function of the word it starts at.
        #
        # A part's list for every time after the first is where the song comes round to, the end of its first
        # list. Where its notes are the same as that end's, the part's entry names them there and the table holds
        # them once, so a song that loops from near its start costs its notes once, not twice.
        def song_words(tune, places)
          song, stop_log, parts = tune
          lambda do |start|
            head = [song.total_frames, IR::Tunes.loop_frame(song), IR::Tunes.plays_once?(song) ? 1 : 0, parts.size,
                    places.fetch(stop_log),
                    parts.sum { |part| self.class.recorded?(part[:channel]) ? 0 : 1 << song_writes::CHANNEL_VOICES.fetch(part[:channel]) },
                    rank_place(IR::Tunes.song_rank(song)), *loop_words(song)]
            entries = Array.new(parts.size * PART_BYTES / 2, 0)
            tail = []
            at = start + head.size + entries.size
            parts.each_with_index do |part, p|
              entry = p * PART_BYTES / 2
              first_notes = nil # the first list's notes' words, and where they are, for the later lists to share
              part[:lists].each_with_index do |notes, which|
                entries[entry + (which * 2) + 1] = notes.size
                if @apart_notes
                  entries[entry + (which * 2)] = @apart_notes.size * 2 / NOTE_BYTES
                  notes.each { |note| @apart_notes.concat(note_words(note, places)) }
                else
                  words = notes.map { |note| song_note_words(note, places) }
                  shared = first_notes && first_notes.first.last(words.size) == words ? first_notes.last + ((first_notes.first.size - words.size) * song_note_bytes) : nil
                  entries[entry + (which * 2)] = shared || (at + tail.size) * 2
                  first_notes = [words, (at + tail.size) * 2] if which.zero?
                  tail.concat(words.flatten) unless shared
                end
              end
              if part[:loudness]
                entries[entry + (LOUDNESS_GROUPS / 2)] = (at + tail.size) * 2
                tail.concat(part[:loudness].map { |commands| places.fetch(commands) })
              end
              if part[:own_loop] # its record, after the notes: where it comes round at and to
                entries[entry + (PART_LOOP / 2)] = (at + tail.size) * 2
                tail.concat([part[:own_loop].end_frame, part[:own_loop].from_frame])
                tail.concat(part_exact_words(part[:own_loop].exact)) if @part_exact
              end
              entries[entry + (HOLDS / 2)] = part[:holds] ? 1 : 0
              if part[:rest] # past the holds bit, where the part's one rest is
                entries[entry + (HOLDS / 2)] |= (at + tail.size) * 2
                tail.concat(song_note_words(part[:rest], places))
              end
              entries[entry + (CHANNEL / 2)] = part[:channel]
            end
            head + entries + tail
          end
        end

        # What a part's loop record holds past where it comes round at and to, in a table where any part keeps the fraction of
        # a frame its loop has: the loop's whole frames, its fraction in 65536ths, and where that count stands as the first time
        # round ends (IR::Tunes::ExactLoop), all nought for a part whose loop is a whole number of frames.
        def part_exact_words(exact) = exact ? [exact.whole, exact.fraction, exact.first_fraction] : [0, 0, 0]

        # An effect's record and what follows it, as a function of the word it starts at.
        def effect_words(effect, places)
          lambda do |start|
            parts = effect[:parts]
            head = [rank_place(effect[:rank]), effect[:group], effect[:priority], effect[:length], parts.size,
                    places.fetch(effect[:start_log])]
            entries = Array.new(parts.size * PART_BYTES / 2, 0)
            tail = []
            at = start + head.size + entries.size
            parts.each_with_index do |part, p|
              entry = p * PART_BYTES / 2
              entries[entry + (NOTES_AT / 2)] = (at + tail.size) * 2
              entries[entry + (NOTE_COUNT / 2)] = part[:notes].size
              entries[entry + (EFFECT_RELEASE / 2)] = places.fetch(part[:release])
              entries[entry + (CHANNEL / 2)] = part[:channel]
              part[:notes].each { |note| tail.concat(note_words(note, places)) }
            end
            head + entries + tail
          end
        end

        # Whether a song part's notes are kept as kinds, each note being its frame, the frame its
        # rest comes on and which kind it is, and what notes share kept once in the kind. A subclass
        # whose player copies the kind of a note that is due into the note it reads says so.
        def kind_notes? = false

        # A song part's note as the table holds it: #note_words, or its entry when notes are kept as
        # kinds.
        def song_note_words(note, places) = kind_notes? ? kind_note_words(note) : note_words(note, places)

        def kind_entry = self.class.kind_entry(ends: @note_ends, places: note_places_in_table?, narrow: @narrow_notes)

        # How long that is in bytes.
        def song_note_bytes = kind_notes? ? kind_entry.bytes : note_bytes

        # How long a kind is: the words of a note but its frame.
        def kind_bytes = self.class.kind_length(note_base_bytes)

        # The kinds of +tunes+' notes (and each part's one rest), each once in the order first met.
        def kinds_of(tunes)
          tunes.flat_map do |_song, _stop, parts|
            parts.flat_map { |part| [*part[:lists].flatten(1), *[part[:rest]].compact].map { |note| kind_of(note) } }
          end.uniq
        end

        # A note as the layout of a part has it, by what each is.
        NoteParts = Data.define(:frame, :head, :tail, :written, :sounds, :recording, :wobble, :shapes, :swell, :slide,
                                :place, :end_frame, :end_place)

        def note_parts(note) = NoteParts.new(*note.values_at(0..12))

        # What a note shares with the others of its kind: the parts of #note_words that are not its
        # frame, its place or its rest.
        def kind_of(note)
          parts = note_parts(note)
          [parts.head, parts.tail, parts.written, parts.sounds ? 1 : 0, parts.recording, parts.wobble, parts.shapes, parts.swell, parts.slide]
        end

        # A kind's words, as #note_words has them for a note, but for its frame and its place.
        def kind_words(kind, places)
          head, tail, written, sounds, recording, wobble, shapes, swell, slide = kind
          pitches = slide || wobble
          [places.fetch(head), places.fetch(tail), written, sounds, swell ? places.fetch(swell) : recording || 0,
           pitches ? places.fetch(pitches) : 0, shapes ? places.fetch(shapes) : 0].first(kind_bytes / 2)
        end

        # Whether +kinds+ and the notes of +tunes+ fit in a narrow note.
        def narrow_notes_fit?(tunes)
          return false if @kinds.size > NARROW_KINDS

          tunes.all? do |_song, _stop, parts|
            parts.all? do |part|
              [*part[:lists].flatten(1), *[part[:rest]].compact].all? do |note|
                parts = note_parts(note)
                !parts.end_frame || (parts.end_frame - parts.frame).between?(0, NARROW_LONGEST)
              end
            end
          end
        end

        # The words of a note kept as a kind, where SongTable.kind_entry says each part is: each as
        # field, [where it is in bytes, its value, how many bytes], which #entry_words lays out.
        def kind_note_words(note)
          entry = kind_entry
          parts = note_parts(note)
          unit = entry.narrow ? 1 : 2
          place = ->(value) { entry.narrow ? value.to_i : value.to_i << 8 }
          fields = [[entry.frame_at, parts.frame, 2], [entry.kind_at, @kind_numbers.fetch(kind_of(note)), unit]]
          if entry.end_at
            end_value = entry.narrow ? (parts.end_frame ? parts.end_frame - parts.frame : NARROW_NEVER_ENDS) : (parts.end_frame || NOTE_NEVER_ENDS)
            fields << [entry.end_at, end_value, unit]
          end
          fields << [entry.place_at, place.call(parts.place), unit] if entry.place_at
          fields << [entry.end_place_at, place.call(parts.end_place), unit] if entry.end_place_at
          entry_words(fields, entry.bytes)
        end

        # +fields+ ([where, value, how many bytes]) laid out in +bytes+ bytes as words, in the byte order of
        # the console's own words. A subclass that keeps notes as kinds says how.
        def entry_words(_fields, _bytes) = raise(NotImplementedError, "#{self.class} keeps no notes as kinds")

        # A note's words: its frame, its two groups' places, its volume as written, whether it sounds.
        def note_words(note, places)
          frame, head, tail, written, sounds, recording, wobble, shapes, swell, slide, place, off_frame, off_place = note
          pitches = slide || wobble
          words = [frame, places.fetch(head), places.fetch(tail), written, (sounds ? 1 : 0) | (place.to_i << 8), swell ? places.fetch(swell) : recording || 0,
                   pitches ? places.fetch(pitches) : 0, shapes ? places.fetch(shapes) : 0].first(note_base_bytes / 2)
          return words unless @note_ends

          words << (off_frame || NOTE_NEVER_ENDS)
          words << (off_place.to_i << 8) if note_places_in_table?
          words
        end

        # The frame a note's rest comes on is kept as a word of the note itself where its part has its rests dropped
        # (Genesis::Music.note_ends?), and this word means it has none: the note sounds until the next one.
        NOTE_NEVER_ENDS = 0xFFFF

        # How long each note is in bytes. NOTE_BYTES, unless a subclass's player never reads a note's swell, recording,
        # wobble or shapes words, and so keeps none (NOTE_SHORT_BYTES). A console that keeps notes apart
        # (+notes_apart+) always has NOTE_BYTES.
        def note_bytes = NOTE_BYTES

        # How long a note is before the words that say where its rest comes (Genesis::Music.note_ends?).
        def note_base_bytes = note_bytes

        # Whether the table drops each song part's rests, a note instead saying the frame its rest would have come on
        # (NOTE_NEVER_ENDS for none), and a part keeping its one rest once beside its notes. A subclass whose player
        # ends a note at that frame says so.
        def note_ends_in?(_program) = false

        # Whether a note's word that says whether it sounds holds its place past its frame, and so its rest's place is kept too.
        def note_places_in_table? = false

        # +part+'s lists of notes, as +events+ and their layouts: the rests taken out, each note before one taking its frame
        # and place, and the one rest the part keeps. Every rest of a part is the same note but for its frame and its place
        # (Music.note_ends?), so keeping one stands for all.
        def without_rests(events_of_lists, lists)
          rest = nil
          kept = lists.each_with_index.map do |layouts, which|
            notes = []
            layouts.each_with_index do |layout, i|
              if events_of_lists[which][i][1].zero?
                rest ||= layout.dup
                notes.last[11, 2] = [layout[0], layout[10].to_i]
              else
                notes << layout.dup
              end
            end
            notes
          end
          rest[0], rest[10] = 0, 0 if rest
          [kept, rest]
        end

        # What the table holds for one part: its two lists of notes, the first time round and every
        # time after, each note [its frame, its head group, its tail group, its volume as written,
        # nought for a rest, whether it sounds]; whether its voice holds a note for a new level to
        # reach (a drum hit on the noise voice rings and fades by itself, and is not held:
        # Reference::Player#record_note_volume); its channel; and, in a game that follows the music
        # volume, the group that writes and logs its loudness at each of the voices' volumes.
        #
        # A note's two groups. Its head is its [:note ...] and [:voice ...]; its tail the wave or
        # noise voice's own entry, if it is on one. In a game that follows the music volume the
        # player plays its loudness between the two, worked out from the level at the time
        # (Runtime::Music), as the interpreter logs it there — and the tail leaves out what the
        # loudness wrote (#song_writes' each_entry_writes), which any loudness writes alike.
        def part_layout(song, part, channel, voicing, &number_of)
          passes = IR::Tunes.loop_passes(song).fetch(song.voices.index(part))
          between = follows_level? ? [[:loudness, channel, 0]] : []
          lists = [passes.first, passes.again].map do |events|
            # An FM voice is not known to hold anything as a tune starts or comes round, so the first sounding note
            # of a list loads its instrument, and a later one when it names another (Reference::Player#log_fm_instrument).
            held = nil
            speakers_held = nil # What the voice's speakers register holds, since the list started: it is written once, and again where it changes
            events.map do |event|
              patch = fm_patch_of(part, event)
              sounds = patch && event_sounds?(part, event)
              loads = sounds && patch != held
              held = patch if sounds
              speakers = song_writes.fm_speakers(patch, IR::Tunes.note_side(part, event)) if sounds
              skips_speakers = sounds && speakers == speakers_held
              speakers_held = speakers if sounds
              keeps = (kept_patch_number(patch) if sounds && channel == lent_channel)
              skips_speakers = false if channel == lent_channel # loading the instrument again as it goes back resets them
              note_layout(song, part, channel, event, between, voicing, loads: loads, skips_speakers: skips_speakers, keeps: keeps, &number_of)
            end
          end
          layout = { lists: lists, holds: IR::Tunes.part_kind(part) != :noise, channel: channel, own_loop: part.own_loop }
          if @note_ends && !self.class.recorded?(channel)
            layout[:lists], layout[:rest] = without_rests([passes.first, passes.again], lists)
          end
          return layout if !follows_level? || self.class.recorded?(channel) # a recorded note's are its own (#recorded_level_record)

          sides = part.events.any? { |event| event[1].positive? && IR::Tunes.note_side(part, event) } ? [nil, :left, :right] : [nil]
          return layout.merge(loudness: loudness_lists(song, part, channel, sides, voicing, &number_of)) unless @fm_variants

          # A game with FM parts that change instrument keeps a list for each side of each instrument, four sides to each, so a note's
          # list is its instrument's number and its side's added (Runtime::Music's rt_music_loudness).
          layout.merge(loudness: fm_variants_of(part).flat_map do |instrument|
            lists = loudness_lists(song, part, channel, sides, voicing, instrument: instrument, &number_of)
            lists + (lists.first(VOLUMES.size) * (4 - sides.size))
          end)
        end

        # The loudness groups of a part for each of +sides+ and each volume, as a flat list.
        def loudness_lists(song, _part, channel, sides, voicing, instrument: nil, &number_of)
          sides.flat_map do |side|
            VOLUMES.map { |volume| loudness_group(song, channel, volume, side, voicing, instrument: instrument, &number_of) }
          end
        end

        # What writes and logs a loudness of +channel+'s part: on both sides, or on +side+ alone
        # for a note from one speaker, which is why a part with one keeps a list of these for each.
        def loudness_group(song, channel, volume, side, voicing, instrument: nil)
          entry = [:loudness, channel, volume]
          patches = IR::Tunes.fm_channel?(channel) ? { channel => instrument || fm_part_instrument(song, channel) } : {}
          return keep_group(entry_commands([entry], voicing, song.name, patches: patches) { |said| yield said }.flatten(1)) unless side

          writes = song_writes.heard_from_one_side(song_writes.loudness_at(channel, volume, voicing, song.name, *(patches.empty? ? [] : [patches])), side)
          keep_group(commands_for(writes) + [[GROUP_LOG, yield(entry), 0]])
        end

        # One note of +song+'s +part+ on +channel+ (an +event+ of its list), with +between+ its head
        # and its tail.
        def note_layout(song, part, channel, event, between, voicing, loads: false, skips_speakers: false, keeps: nil, &number_of)
          return recorded_note_layout(song, part, channel, event, between.any?, &number_of) if self.class.recorded?(channel)

          frame, frequency, _, volume = event
          volume ||= part.volume
          frame, place = IR::Tunes.exact_frame_and_place(song, part, frame)
          fade = IR::Tunes.said_fade(part, event)
          fall = IR::Tunes.said_fall(event) if frequency.positive?
          vibrato = IR::Tunes.said_vibrato(part, event) if frequency.positive?
          duty = IR::Tunes.said_duty(part, event) if frequency.positive?
          slide = IR::Tunes.said_slide(part, event) if frequency.positive?
          side = IR::Tunes.note_side(part, event)
          patch = fm_patch_of(part, event)
          head = [[:note, song.name, frequency],
                  *([[:instrument, channel, patch]] if loads),
                  IR::Tunes.voice_entry(channel, song.name, frequency, volume, fade: fade, slide: slide, vibrato: vibrato,
                                                                       side: side, duty: duty, fall: fall)]
          commands = entry_commands(head + between + wave_or_noise_entries(part, event), voicing, song.name, patches: (patch ? { channel => patch } : {}), skips_speakers: skips_speakers, &number_of)
          wobble = wobble_record(channel, frequency, vibrato, &number_of) if Audio::Vibrato.moves?(vibrato)
          shapes = shape_record(channel, frequency, duty, &number_of) if duty&.steps?
          written = frequency.zero? ? 0 : volume
          written |= RINGS_ALONE if follows_level? && rings_alone?(part, event)
          written |= side == :left ? LEFT_ONLY : RIGHT_ONLY if side && between.any? && frequency.positive? && volume.positive?
          written |= fm_variants_of(part).index(patch) << FM_VARIANT_SHIFT if patch && @fm_variants && frequency.positive?
          swell = swell_record(song, channel, fade.step, side, voicing, &number_of) if (between.any? || counts_swells_without_level?) && self.class.swells_on_console_voice?(part, event)
          if Audio::PitchSlide.moves?(slide)
            written |= SLIDES
            steps = slide_record(channel, frequency, slide, duty&.steps? ? nil : duty&.at(0) || part.duty)
          end
          head_size = loads ? 3 : 2
          head_commands = commands.take(head_size)
          head_commands[1] = shared_group_call(head_commands[1]) if loads && group_calls?
          head_commands = [[[GROUP_KEEP, keeps, 0]], *head_commands] if keeps # must stay first (Runtime::Music#emit_keep_skipped)
          [frame, keep_group(head_commands.flatten(1)), keep_group(commands.drop(head_size + between.size).flatten(1)),
           written, song.keeps_voices || song_writes.sounds?(channel, frequency, volume, fade), nil, wobble, shapes, swell, steps, place]
        end

        # Whether a group may run another (GROUP_CALL). A subclass whose player walks groups so
        # says.
        def group_calls? = false

        # +commands+ as a call of a group of their own, which every note that has them runs, unless a call would not be shorter.
        def shared_group_call(commands) = commands.size > 1 ? [[GROUP_CALL, keep_group(commands), 0]] : commands

        # A note that slides its pitch. The first square voice of the Advance and the Color slides
        # by itself, a step every so many 128ths of a second, and the sound chip here has nothing of
        # the kind. So the steps are worked out here (Audio::PitchSlide#counts_from), as a list with
        # a group for each frame of the note, nil where the frame moves nothing, and all the player
        # does is walk it (Runtime::Music's rt_music_slides). The table holds a list for each note,
        # which goes on to where the slide stops moving or the voice switches itself off, however long the
        # note is written for: the voice slides for as long as it sounds, and a held tune leaves it sounding.
        # Frames at the end that write what the frame before wrote are left off.
        # IR::Tunes::COUNTED_A_FRAME is how many 256ths of a 64th of a second a frame lasts, which is
        # that many 128ths once shifted down seven places.
        def slide_record(channel, frequency, slide, shape)
          @sliding_from = frequency
          count = song_writes.slide_count(frequency)
          ticks = ->(frame) { (frame * IR::Tunes::COUNTED_A_FRAME) >> 7 }
          counts = slide.counts_until_still(count)
          record = [slide_frame_group(channel, counts.first.nil? ? counts.shift(1) : [], count, shape)]
          (1..).each do |frame|
            break if counts.empty?

            taken = counts.shift((ticks.call(frame) / slide.every) - (ticks.call(frame - 1) / slide.every))
            record << slide_frame_group(channel, taken, count, shape)
            count = taken.compact.last || count
          end
          record.pop while record.size > 1 && (record.last.nil? || record.last == record[-2])
          @slide_records << record unless @slide_records.include?(record)
          record
        end

        # The frame's group, for the counts it moves through: the last of them, or nothing.
        def slide_frame_group(channel, taken, was, shape)
          return nil if taken.empty?
          return keep_group(slide_stop_commands(channel)) if taken.include?(nil)

          keep_group(commands_for(song_writes.slide_step(channel, taken.last, was, shape, from: @sliding_from)))
        end

        def slide_stop_commands(channel) = commands_for(song_writes.slide_stop(channel))

        # A note that swells under the music volume. The voice climbs by itself, as far as the top,
        # whatever the level is, so the player counts along with it (Runtime::Music's
        # rt_music_swells, IR::Tunes::Swell) and strikes it at the level. Worked out here, at every
        # loudness the count can be at: where it starts (#swell_start_commands); the note held there;
        # and the note climbing on from there (#song_writes' swell_strike).
        def swell_record(song, channel, step, side, voicing, &number_of)
          starts = VOLUMES.map { |volume| keep_group([*swell_start_commands(channel, volume), [GROUP_LOG, yield([:loudness, channel, volume]), 0]]) }
          holds = VOLUMES.map { |volume| swell_strike_group([:loudness, channel, volume], song, side, voicing, &number_of) }
          swelling = Audio::NoteFade.swelling(step)
          onwards = VOLUMES.map { |volume| swell_strike_group([:loudness, channel, volume, swelling], song, side, voicing, &number_of) }
          record = [step * 256, *starts, *holds, *onwards, *swell_climb_groups(channel)]
          @swell_records << record unless @swell_records.include?(record)
          record
        end

        def swell_strike_group(entry, song, side, voicing)
          writes = song_writes.swell_strike(entry, voicing, song.name)
          writes = song_writes.heard_from_one_side(writes, side) if side
          keep_group(commands_for(writes) + [[GROUP_LOG, yield(entry), 0]])
        end

        # A note that steps its shapes: a group for each of its four frames, its source written and
        # its [:duty ...] entry logged, or nil where the shape is the frame before's
        # (Reference::Player#step_shapes). Each shape is a recording of its own, and the sound
        # chip takes up a new one where the one playing comes round, a wave later at most.
        def shape_record(channel, frequency, duty)
          record = Array.new(Audio::Duty::FRAMES) do |frame|
            shape = duty.at(frame)
            next if shape == duty.at(frame - 1)

            writes = commands_for(song_writes.shape(channel, frequency, shape))
            keep_group(writes + [[GROUP_LOG, yield([:duty, channel, shape]), 0]])
          end
          @shape_records << record unless @shape_records.include?(record)
          record
        end

        # A note that wobbles its pitch: the pitch registers above and below the note's are worked
        # out here, so all the player does is count (Runtime::Music's rt_music_wobbles), and a
        # move is a group like a note's: its writes, and its [:wobble ...] entry in the sound log.
        def wobble_record(channel, frequency, vibrato)
          up, down = [vibrato.above, -vibrato.below].map do |steps|
            writes = commands_for(song_writes.wobble(channel, frequency, steps))
            keep_group(writes + [[GROUP_LOG, yield([:wobble, channel, steps]), 0]])
          end
          record = [vibrato.after, vibrato.speed, up, down, vibrato.carries ? 1 : 0]
          @wobble_records << record unless @wobble_records.include?(record)
          record
        end

        # A note of a part that plays a recording (Reference::Player#play_recorded_note): its head logs
        # [:note ...] once the note has a place (Runtime::Recordings), and nothing is written to a
        # voice of the console's own; its row of "recording_plays" (#words' +recordings+, one up), nought
        # for a note that sounds nothing — a rest, or one at a volume of nought — which gives the
        # part's place back as a rest does.
        def recorded_note_layout(song, part, channel, event, follows, &number_of)
          frame, frequency, instrument, volume, envelope = event
          volume ||= part.volume
          sounds = IR::Tunes.note_sounds?(:recorded, frequency, volume, nil)
          head = keep_group([[GROUP_LOG, yield([:note, song.name, frequency]), 0]])
          row_options = part.events.any? { |note| IR::Tunes.glides?(note) } ? { walks: true } : {}
          chip = IR::Tunes.said_chip_envelope(part, event)
          row_options = row_options.merge(chip_envelope: chip) if chip
          row_options = row_options.merge(fade_out: song.note_fade_out) if song.note_fade_out
          pan = IR::Tunes.note_pan(part, event)
          row_options = row_options.merge(pan: pan) unless VBlank::Audio::Pan.centered?(pan)
          if sounds
            if IR::Tunes.glides?(event)
              # A glide's pitch reads the recording its part's note sounds on (IR::Tunes.struck_instrument),
              # and a glide that names no volume or side of its own keeps the note's.
              instrument = IR::Tunes.struck_instrument(part, event)
              row_options = row_options.merge(keeps_loudness: true) if event[3].nil?
              row_options = row_options.merge(keeps_side: true) if event[VBlank::Audio::Music::Part::PAN_SLOT].nil?
            end
            row = @recordings.recorded_note_row(instrument || part.instrument, frequency, volume,
                                                envelope || part.envelope, **row_options) + 1
          else
            row = 0
          end
          row |= GLIDES if sounds && IR::Tunes.glides?(event)
          levels = recorded_level_record(channel, sounds ? IR::Tunes.mix_loudness(volume) : 0, &number_of) if follows
          # A recorded note's loudness is in its row and its level record, in the mixer's 512 steps,
          # so a volume with a fraction is heard as written. The note's volume word holds a whole
          # number: the volume rounded up, which keeps a quiet note's word above nought.
          [frame, head, keep_group([]), frequency.zero? ? 0 : volume.ceil, sounds, row, levels]
        end

        # A recorded note under the music volume, at every level there is: the group that logs its
        # loudness there, and the voice's volume for it. Whole numbers worked out here, so the player
        # only looks one up. The note's own NOTE_WOBBLE word marks where, a recorded note having
        # no wobble.
        def recorded_level_record(channel, loudness)
          lane = channel - RECORDED_CHANNEL
          scaled = (0..IR::Tunes::FULL_LEVEL).map { |level| IR::Tunes.scaled_volume(loudness, level) }
          logs = scaled.map { |value| keep_group([[GROUP_LOG, yield([:loudness, [:mixer, lane], value]), 0]]) }
          record = [*logs, *scaled.map { |value| recording_volume(value) }]
          @level_records << record unless @level_records.include?(record)
          record
        end

        # What the table holds for one sound effect (Reference::Player#play_effect_frame): its rank,
        # group, priority and length; the group logging that it starts; and for each part its notes,
        # played once as written, its channel, and the group letting its voice go at the effect's
        # end (Reference::Player#finish_effect).
        def effect_layout(song, voicing, &number_of)
          order = @effect_names.index(song.name)
          parts = channels_of(song).map do |part, channel|
            notes = part.events.map { |event| note_layout(song, part, channel, event, [], voicing, &number_of) }
            { notes: notes, channel: channel, release: effect_release_group(song, channel, voicing, &number_of) }
          end
          { rank: IR::Tunes.effect_rank(song, order), group: group_number(song.group), priority: song.priority || 0,
            length: song.total_frames, parts: parts,
            start_log: keep_group([[GROUP_LOG, yield([:sound_effect, song.name]), 0]]) }
        end

        # What an effect's part logs and writes as the effect ends and lets its voice go: its note
        # over, and a voice of the console's own silenced. A part that plays a recording gives its
        # place back (Runtime::Recordings), and only logs that its note is over.
        def effect_release_group(song, channel, voicing, &number_of)
          return keep_group([[GROUP_LOG, yield([:note, song.name, 0]), 0]]) if self.class.recorded?(channel)

          release = [[:note, song.name, 0], [:voice, channel, song.name, 0, 0]] + release_entries(channel)
          keep_group(entry_commands(release, voicing, song.name, &number_of).flatten(1))
        end

        # What letting go of the wave or noise voice also logs at an effect's end.
        def release_entries(channel)
          case channel
          when Reference::Player::NOISE_CHANNEL then [[:noise, nil]]
          when Reference::Player::WAVE_CHANNEL then [[:stop_wave]]
          else []
          end
        end

        # A group's number, counted from 1 in the order the effects first name it; nought for none.
        def group_number(group)
          return 0 unless group

          @effect_names.filter_map { |name| song_named(name).group }.uniq.index(group) + 1
        end

        # Every rank the game's songs and sound effects can have, and nobody's, lowest first.
        def ranks
          @ranks ||= IR::Tunes.ranks_in_order(@songs, @effect_names.map { |name| song_named(name) })
        end

        def rank_place(full) = ranks.index(full) or raise self.class::LoweringError, "the rank #{full} is not among the game's"

        def song_named(name) = @songs.find { |song| song.name == name } || raise(self.class::LoweringError, "the song #{name.inspect} is not declared")

        # The commands that make +writes+ on the console, one a write unless the console packs them.
        def commands_for(writes) = writes.map { |write| sound_command(write) }

        # Each of +entries+' commands: its chip writes, then its entry into the sound log.
        def entry_commands(entries, voicing, song, patches: {}, skips_speakers: false, &number_of)
          entry_writes(entries, voicing, song, patches: patches).map do |entry, writes|
            writes = writes.reject { |write| song_writes.speakers_write?(write) } if skips_speakers && entry.first == :voice
            commands_for(writes) + [[GROUP_LOG, yield(entry), 0]]
          end
        end

        # Each of +entries+ with its chip writes, as the console's #song_writes works them out.
        def entry_writes(entries, voicing, song, patches: {}) = song_writes.each_entry_writes(entries, voicing, song: song, **patch_options(patches))

        # +commands+ kept as a group of the table, once however often it is asked for.
        def keep_group(commands)
          @groups << commands unless @groups.include?(commands)
          commands
        end

        # What a note on the wave or noise voice also logs, as Reference::Player#log_wave_or_noise
        # says it: that voice's own entry, which is the note's writes — in the note's own waveform,
        # or rattling as the note says, where it named them.
        def wave_or_noise_entries(part, event)
          frequency = event[1]
          case IR::Tunes.part_kind(part)
          when :wave
            [frequency.zero? ? [:stop_wave] : [:wave, { shape: IR::Tunes.said_wave(part, event), frequency: frequency, volume: part.volume }]]
          when :noise
            [[:noise, frequency.zero? ? nil : { pitch: frequency, decay: part.decay, volume: part.volume,
                                                metallic: IR::Tunes.said_metallic(part, event) }]]
          else []
          end
        end

        # Each part with the channel the interpreter names its voice by (Reference::Player#console_channel):
        # the square parts 1 and 2 in the order written, the wave part 3, the noise part 4.
        def channels_of(song)
          squares = 0
          recorded = 0
          fms = 0
          song.voices.map do |part|
            channel = case IR::Tunes.part_kind(part)
                      when :square then squares += 1
                      when :fm then @first_fm_channel + (fms += 1) - 1
                      when :wave then Reference::Player::WAVE_CHANNEL
                      when :noise then Reference::Player::NOISE_CHANNEL
                      else (recorded += 1) + RECORDED_CHANNEL - 1
                      end
            [part, channel]
          end
        end

        def refuse_parts!(song)
          refuse_unmade_recorded_parts!(song)
          refuse_unmade_note_voices!(song)
          kinds = song.voices.map { |part| IR::Tunes.part_kind(part) }
          refuse_console_parts!(song)
          return if kinds.count(:square) <= 2 && kinds.count(:wave) <= 1 && kinds.count(:noise) <= 1 && kinds.count(:fm) <= self.class::FM_PARTS

          raise self.class::LoweringError, "The song #{song.name.inspect} has too many parts for one voice. A song can have two " \
                               "square parts, one wave part and one noise part. To fix this, remove the extra parts."
        end

        # What a console refuses of a song's parts besides their number, for a console that makes more than
        # the shared part of them (Genesis::Music). Nothing by default.
        def refuse_console_parts!(_song) = nil

        # +patches+ as the keyword a chip's writes take, none for a console with no FM chip, whose writes take none.
        def patch_options(patches) = patches.empty? ? {} : { patches: patches }

        # The FM channel a play borrows from the songs, or nil, and the number, from 1, an
        # instrument loaded on it is kept by. Nil for a console with no such voice.
        def lent_channel = nil
        def kept_patch_number(_patch) = nil

        # The instrument a note of an FM +part+ plays: its own, or the part's. Nil for a part on any other voice.
        def fm_patch_of(part, event) = (event[2] || part.fm if part.fm)

        # Whether +event+ of +part+ sounds (IR::Tunes.note_sounds?).
        def event_sounds?(part, event)
          IR::Tunes.note_sounds?(IR::Tunes.part_kind(part), event[1], event[3] || part.volume, IR::Tunes.said_fade(part, event))
        end

        # The instruments an FM +part+ plays: its own, then each other its notes name, in the order they first appear. A note's
        # place in the list is its variant (FM_VARIANT_BITS).
        def fm_variants_of(part)
          variants = [part.fm, *part.events.filter_map { |event| event[2] }].uniq
          return variants if variants.size <= MOST_FM_VARIANTS

          raise not_made_yet_error.new("A song part that plays an FM instrument names #{variants.size} instruments for its notes, and the game sets " \
                                       "its music volume. The #{console_title} build makes at most #{MOST_FM_VARIANTS} instruments to a part there. " \
                                       "To fix this, give the instruments a part each, or take `music_volume` out of the game.",
                                       part: "many instruments in one FM part under the music volume")
        end

        # The instrument the FM part of +song+ on +channel+ plays, when it plays one only.
        def fm_part_instrument(song, channel) = channels_of(song).find { |_, each| each == channel }.first.fm

        # A note's own waveform or rattle in a game that sets its music volume, which the build does not
        # make yet: a new music volume reaching a held note is written from the part's waveform and
        # rattle (#loudness_group), not the note's.
        def refuse_unmade_note_voices!(song)
          return unless follows_level?
          return unless song.voices.any? { |part| IR::Tunes.notes_say_metallic?(part) } || IR::Tunes.notes_name_waves?([song])

          raise not_made_yet_error.new(
            "The song #{song.name.inspect} has a note with its own `wave:` or `metallic:`, and the game sets its music volume. " \
            "The #{console_title} build does not make that yet. To fix this, give `plays:` or `metallic:` to the part and not " \
            "to its notes. Or build the game for the Game Boy Advance alone for now (`consoles: %i[gba]`).", part: "notes with a waveform or rattle of their own under a music volume"
          )
        end

        # A part that plays a recording, where the build does not make it yet: in a game that sets its
        # music volume, or more of them in a song than recordings sound at once.
        def refuse_unmade_recorded_parts!(song)
          recorded = song.voices.select { |part| IR::Tunes.part_kind(part) == :recorded }
          return if recorded.empty?

          return unless recorded.size > self.class::RECORDED_PARTS

          raise not_made_yet_error.new(
            "The song #{song.name.inspect} has more than #{self.class::RECORDED_PARTS} parts that play recordings. The #{console_title} " \
            "build does not make that yet. To fix " \
            "this, build the game for the Game Boy Advance alone for now (`consoles: %i[gba]`).", part: "a song with more recorded parts than recordings sound at once"
          )
        end
      end
    end
  end
end
