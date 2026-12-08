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

          def initialize(program)
            super
            @exact_loops = self.class.exact_loops?(program)
            # The first FM voice plays a wave (ChipWrites), and the sixth a recording, so a game with FM parts
            # that does either has two things on a voice.
            @plays_wave = program.walk.any? { |node| node.kind == :wave } || @songs.any? { |song| song.voices.any? { |part| IR::Tunes.part_kind(part) == :wave } }
            @plays_recordings = Lowering::Sound.samples?(program)
          end

          LoweringError = Genesis::LoweringError

          private

          # What the Genesis cannot do of a song's FM parts, in plain words. Each is a thing the build does not make yet,
          # or a voice two things would want.
          def refuse_console_parts!(song)
            refuse_falling_note_under_music_volume!(song)
            fms = song.voices.select { |part| IR::Tunes.part_kind(part) == :fm }
            return if fms.empty?

            refuse_fm_part_of_sound_effect!(song)
            refuse_fm_beside_wave!(song)
            refuse_six_fm_parts_beside_recordings!(song, fms)
            refuse_unmade_fm_notes!(song, fms)
          end

          # A note that falls is counted by the runtime from the volume it was struck at, and a music volume that
          # changes while it falls would have to move the count with it.
          def refuse_falling_note_under_music_volume!(song)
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

          def refuse_fm_beside_wave!(song)
            return unless @plays_wave

            raise self.class::LoweringError, "The song #{song.name.inspect} has a part that plays an FM instrument, and this game plays a wave. The " \
                                             "Genesis plays a wave on the first voice of its FM chip, and an FM part plays there too. To fix this, " \
                                             "take the wave out of the game, or the FM part out of the song."
          end

          def refuse_six_fm_parts_beside_recordings!(song, fms)
            return unless @plays_recordings && fms.size == FM_PARTS

            raise self.class::LoweringError, "The song #{song.name.inspect} has #{FM_PARTS} parts that play an FM instrument, and this game plays a " \
                                             "recording. The Genesis plays a recording on the sixth voice of its FM chip. To fix this, give the " \
                                             "song #{FM_PARTS - 1} FM parts at most, or take the recording out of the game."
          end

          # What the build does not make yet for an FM part: a note that slides its pitch, and a game that sets its
          # music volume with a part that changes instrument.
          def refuse_unmade_fm_notes!(song, fms)
            if fms.any?(&:slides?)
              raise not_made_yet_error.new("The song #{song.name.inspect} has a part that plays an FM instrument and slides its notes. The Genesis " \
                                           "build does not make that yet. To fix this, take `slide_up` and `slide_down` from the part.",
                                           part: "a slide on an FM part")
            end
            return unless follows_level? && fms.any? { |part| part.events.any? { |event| event[2] && event[2] != part.fm } }

            raise not_made_yet_error.new("The song #{song.name.inspect} has a part that plays an FM instrument and names another for some of its " \
                                         "notes, and the game sets its music volume. The Genesis build does not make that yet. To fix this, " \
                                         "give each instrument a part of its own, or take `music_volume` out of the game.",
                                         part: "the music volume on an FM part that changes instrument")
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
