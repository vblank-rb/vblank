# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # A game's songs and sound effects, as the Genesis's player reads them (Runtime::Music): the table
        # is SongTable's, and what is the Genesis's is here. A chip write is a write to one of its two
        # sound chips (ChipWrites), and every place in the table is a word.
        class Music < SongTable
          SONGS = M68000::Holding.new(what: SONGS_WHAT, fix: SONGS_FIX)

          SHAPE_FRAMES_MASK = Audio::Duty::FRAMES - 1 # A note's frame among the frames of its shapes

          # Parts that play recordings, which take turns on the one recording a Genesis sounds
          # (Runtime::Recordings).
          RECORDED_PARTS = 4
          PARTS = CONSOLE_PARTS + RECORDED_PARTS # A sound effect, the same

          # A song can also have a part for each of the FM chip's voices (Audio::FMInstrument), which the player
          # makes room for only in a game whose songs have one, so a game with none builds as it always did.
          FM_PARTS = IR::Tunes::FM_VOICES

          # How many parts a song of a game with FM parts can have, and how many voices the player keeps a note's
          # changes for.
          PARTS_WITH_FM = PARTS + FM_PARTS
          VOICES_WITH_FM = CONSOLE_PARTS + FM_PARTS

          # A game with a song that keeps the fraction of a frame its loop has (IR::Tunes.exact_loop) holds
          # three words more in each song's record, right after its head: the whole frames of the loop, its
          # fraction in 65536ths, and where that fraction stands when the first time round ends. The parts'
          # entries then start EXACT_BYTES later.
          EXACT_WHOLE = RECORD_BYTES
          EXACT_FRACTION = RECORD_BYTES + 2
          EXACT_FIRST = RECORD_BYTES + 4
          EXACT_BYTES = 6

          # A part's loop record (PART_LOOP) is, in a table where a part keeps the fraction of a frame its loop has, three words
          # longer: its whole frames, its fraction in 65536ths, and where that count stands as the first time round ends.
          PART_LOOP_WHOLE = 4
          PART_LOOP_FRACTION = 6
          PART_LOOP_FIRST = 8

          # +song_notes+ is nil where the table's size picks how notes are kept (#words), or :whole or
          # :kinds to keep them that way, for measuring one form against the other.
          def initialize(program, song_notes: nil)
            super(program)
            @song_notes = song_notes
            @exact_loops = self.class.exact_loops?(program)
            # The first FM voice plays a wave (ChipWrites), and the sixth a recording, so a game
            # that does either has one voice fewer for its FM parts.
            @plays_wave = IR::Tunes.plays_wave?(program)
            @plays_recordings = Lowering::Sound.samples?(program)
            @short_notes = self.class.short_notes?(program)
            @kind_notes = false
            @lent_channel = IR::ChipSounds.of(program, Console::GENESIS)&.borrowed_channel
            @kept_patches = []
          end

          attr_reader :lent_channel

          # The instruments the songs load on the borrowed channel, in the order of their numbers.
          attr_reader :kept_patches

          def kept_patch_number(patch)
            @kept_patches << patch unless @kept_patches.include?(patch)
            @kept_patches.index(patch) + 1
          end

          # Whether the game's notes are NOTE_SHORT_BYTES long: none of its notes swells, wobbles, slides, steps through
          # shapes or plays a recording, so the player reads nothing past a note's fifth word (Runtime::Music reserves
          # SHORT_NOTES to match).
          def self.short_notes?(program)
            !wobbles?(program) && !steps_shapes?(program) && !swells_under_level?(program) && !slides?(program) && !fm_slides?(program) &&
              !Lowering::Sound.samples?(program)
          end

          def note_base_bytes = @short_notes ? NOTE_SHORT_BYTES : NOTE_BYTES

          # A game whose song parts each keep their rests as the frame a note ends on (note_ends?) has a word more in a note, and
          # another where a song keeps its notes' places.
          def note_bytes = note_base_bytes + (@note_ends ? (note_places_in_table? ? 4 : 2) : 0)

          def note_places_in_table? = @exact_loops || @part_exact

          # A group may run another (SongTable::GROUP_CALL) where notes are kept as kinds, and
          # Runtime::Music's group walk then does.
          def group_calls? = @kind_notes

          # Songs' notes are kept as kinds (SongTable#kind_notes?), which Runtime::Music reads.
          #
          # ### Why notes are a few bytes
          # SMPS, a sound driver of many Mega Drive cartridges, keeps a song as a stream of small
          # commands: a note is a byte for its pitch and a byte for its length, and what a pitch
          # means to the chip is looked up in the driver (the SMPS pages of the Sonic Retro wiki
          # describe the format). Here the chip writes of a pitch are kept once, in a kind's groups,
          # and a note names its kind, so the song is a short entry for each note. The 68000 player
          # finds an entry by its number and copies the kind of the one that is due into the note it
          # reads.
          #
          # ### What a Z80 player would read
          # No Z80 player reads songs yet. One that did would see the table through the Z80's bank
          # window, which is 32 KB of the 68000's address space at a time and moved by writing the
          # bank register (plutiedev describes the Z80 and its bank register). A place in the table
          # is then a bank and a 15-bit offset, not a pointer to hold across banks. The table's
          # words are big-endian and the Z80 reads bytes, so a word costs a swap. The narrow
          # entry (SongTable.kind_entry) is bytes but for its frame, and finds a kind by its number
          # times its length from a fixed place, which is arithmetic inside one bank.
          def kind_notes? = @kind_notes

          # What the table came to in each form, in bytes (nil where that form was refused), what
          # the player's code for reading kinds adds to the cartridge in this game's form, and
          # whether the one built keeps its notes as kinds.
          TableChoice = Data.define(:whole_bytes, :kinds_bytes, :player_bytes, :kinds)

          attr_reader :table_choice

          # The table in the form that makes the cartridge smaller. Whole notes are built first and
          # kinds second, so that when kinds win the state left by the last build is theirs and
          # nothing is built again. Kinds are kept where their table, with the extra player code
          # (Runtime::Music.kind_player_bytes, measured from the code the player is emitted with),
          # is smaller than the whole-note table. A form the table is too long in is not chosen.
          def words(voicing, **options, &number_of)
            @kind_notes = false
            whole = table_or_refusal { super(voicing, **options, &number_of) }
            @kind_notes = true
            kinds = table_or_refusal { super(voicing, **options, &number_of) }
            player = Runtime::Music.kind_player_bytes(short: @short_notes, ends: @note_ends, places: note_places_in_table?, narrow: @narrow_notes)
            chosen = kinds.is_a?(Array) && (!whole.is_a?(Array) || (kinds.size * 2) + player < whole.size * 2)
            chosen = @song_notes == :kinds if @song_notes
            raise whole if !chosen && !whole.is_a?(Array)

            @table_choice = TableChoice.new(whole_bytes: (whole.size * 2 if whole.is_a?(Array)), kinds_bytes: (kinds.size * 2 if kinds.is_a?(Array)),
                                            player_bytes: player, kinds: chosen)
            return kinds if chosen

            @kind_notes = false
            super(voicing, **options, &number_of)
          end

          # +fields+ as the 68000 stores words: the high byte first, as ChipWrites and the assembler's data_words do.
          def entry_words(fields, bytes)
            laid = Array.new(bytes, 0)
            fields.each do |at, value, size|
              size.times { |byte| laid[at + byte] = (value >> (8 * (size - 1 - byte))) & 0xFF }
            end
            laid.each_slice(2).map { |high, low| (high << 8) | low }
          end

          # Whether the parts of every song that sound on the console's own voices keep their rests
          # as a note's own end: each list has a rest only after a sounding note, none after another
          # rest or at its start, and every rest of a part is the same but for its frame, so the
          # part keeps one rest and each note says when to play it. A part that plays a recording
          # keeps its rests as notes, as they are, and its notes say they have no rest of their own.
          def self.note_ends?(program)
            songs = IR::Tunes.declared_songs(program)
            return false unless songs.any? && songs.all? do |song|
              IR::Tunes.loop_passes(song).each_with_index.all? do |passes, number|
                recorded_part?(song, number) || rests_follow_notes?(passes)
              end
            end

            bytes_saved(program, songs) >= NOTE_ENDS_WORTH
          end

          def self.recorded_part?(song, number) = IR::Tunes.part_kind(song.voices.fetch(number)) == :recorded

          # How many bytes of table a game's songs must lose for the player's code for ending notes to pay for itself.
          NOTE_ENDS_WORTH = 400

          # What dropping the rests of +songs+ takes out of the table, less the words each remaining note gains: counted over each
          # part's two lists, without the sharing between them, which is only ever a saving.
          def self.bytes_saved(program, songs)
            base = short_notes?(program) ? NOTE_SHORT_BYTES : NOTE_BYTES
            gained = exact_loops?(program) || part_exact_loops?(program) ? 4 : 2
            songs.sum do |song|
              IR::Tunes.loop_passes(song).each_with_index.sum do |passes, number|
                next 0 if recorded_part?(song, number)

                [passes.first, passes.again].sum do |events|
                  rests = events.count { |event| event[1].zero? }
                  (rests * base) - ((events.size - rests) * gained)
                end
              end
            end
          end

          def self.rests_follow_notes?(passes)
            lists = [passes.first, passes.again]
            lists.all? do |events|
              events.each_cons(2).all? { |before, after| after[0] > before[0] && !(before[1].zero? && after[1].zero?) } &&
                (events.empty? || !events.first[1].zero?)
            end && lists.flat_map { |events| events.select { |event| event[1].zero? }.map { |rest| rest.drop(2) } }.uniq.size <= 1
          end

          def note_ends_in?(program) = self.class.note_ends?(program)

          LoweringError = Genesis::LoweringError

          private

          # What the block builds, or the refusal it ends in.
          def table_or_refusal
            yield
          rescue LoweringError => error
            error
          end

          # What the Genesis cannot do of a song's FM parts, in plain words. Each is a thing the build does not make yet,
          # or a voice two things would want.
          def refuse_console_parts!(song)
            refuse_falling_note_under_music_volume!(song)
            fms = song.voices.select { |part| IR::Tunes.part_kind(part) == :fm }
            return if fms.empty?

            refuse_fm_part_of_sound_effect!(song)
            refuse_more_fm_parts_than_voices!(song, fms)
          end

          # A note that falls is counted by the runtime from the volume it was struck at, and a music volume that
          # changes while it falls would have to move the count with it.
          def refuse_falling_note_under_music_volume!(song)
            # Where the Z80 plays the songs a fall is the Z80's to count, and it leaves a falling
            # note alone as the level moves (Runtime::ClockPlayer, SET_CHANGES).
            return if Runtime::ClockDriver.plays_songs?
            return unless follows_level? && song.voices.any? { |part| part.events.any? { |event| IR::Tunes.said_fall(event) } }

            raise not_made_yet_error.new("The song #{song.name.inspect} has a note with `fall:`, and the game sets its music volume. The Genesis " \
                                         "build does not make that yet. To fix this, take `music_volume` out of the game, or `fall:` from the note.",
                                         part: "a note that falls under the music volume")
          end

          def refuse_fm_part_of_sound_effect!(song)
            return unless @effect_names.include?(song.name)

            raise self.class::LoweringError, "The sound effect #{song.name.inspect} has a part that plays an FM instrument. Only a song can have one, " \
                                             "because a sound effect shares the voices of the songs. To fix this, move the part to a song."
          end

          def refuse_more_fm_parts_than_voices!(song, fms)
            refuse_fm_beside_wave_on_z80!(song)
            taken = []
            taken << "a wave on the first voice" if @plays_wave
            taken << "a recording on the sixth voice" if @plays_recordings
            left = FM_PARTS - taken.size
            return if fms.size <= left

            raise self.class::LoweringError, "The song #{song.name.inspect} has #{fms.size} parts that play an FM instrument, and this game plays " \
                                             "#{taken.join(' and ')} of the FM chip. That leaves #{left} voices. To fix this, give the song " \
                                             "#{left} FM parts at most, or take the #{@plays_wave ? 'wave' : 'recording'} out of the game."
          end

          # The Z80 writes a wave as it goes, and keeps the chip's first voice to itself for that.
          def refuse_fm_beside_wave_on_z80!(song)
            return unless @plays_wave && Runtime::ClockDriver.plays_songs?

            raise not_made_yet_error.new("The song #{song.name.inspect} has a part that plays an FM instrument, and this game plays a wave. The " \
                                         "Genesis's sound processor does not play the two together yet.", part: "an FM part beside a wave")
          end

          # Nought for a song that comes round on whole frames, in a game where another does not.
          def loop_words(song)
            return [] unless @exact_loops

            exact = IR::Tunes.exact_loop(song)
            exact ? [exact.whole, exact.fraction, exact.first_fraction] : [0, 0, 0]
          end

          def song_writes = ChipWrites
          def sound_command(write) = Runtime::Sound.command_for(write)
          def music_assembler = M68000.new("music", holds: SONGS)
          def not_made_yet_error = Lowering::NotMadeYet
          def console_title = "Genesis"

          def recording_volume(value) = value

          # The runtime climbs a swell here, from where the voice is set first.
          def swell_start_commands(channel, volume)
            [sound_command([:level, ChipWrites::CHANNEL_VOICES.fetch(channel), volume])]
          end

          # Every place in the table is a word, so all of it is within 64K.
          def refuse_table_too_long!(table)
            return if table.size * 2 <= 0x10000

            raise LoweringError, "This game's songs and sound effects come to more than the Genesis's song table holds. " \
                                 "To fix this, make its songs shorter, or use fewer of them."
          end
        end
      end
    end
  end
end
