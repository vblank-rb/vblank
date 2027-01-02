# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # A game's songs and sound effects, as a PC's player would read them: the table is SongTable's, and
        # what is the PC's is here. A chip write is a write to one register of the AdLib's chip (ChipWrites),
        # as the command [COMMAND_OPL_WRITE, register, value], and every place in the table is a word.
        #
        # What the AdLib sounds is a plain note on each of nine voices: the beep's, then one for each of a
        # song's two square parts and its wave part, each a sine wave that holds at its loudness, or falls by
        # the chip's own decay rate to silence where the note fades. The beep has a voice of its own, so it
        # does not cut the song's second square part.
        #
        # What this build refuses, naming the song, is what it does not make yet (PART): a part
        # that plays a recording (the Sound Blaster will play it), and a note that glides.
        #
        # A note from one speaker plays from the card's one speaker
        # (ChipWrites.heard_from_one_side), and a note's vibrato is a wobble of its pitch registers
        # a frame at a time (Runtime::Music, "What a note can do while it holds"), and so is a slide
        # of the first square part's, one group of writes for each frame of it (Runtime::Music's
        # rt_music_slides). A note that steps its shape plays as one that holds it: the chip has no
        # width of pulse, so the steps are only logged, as the interpreter does (Answers::DOS,
        # `song`). A note that swells climbs by the player's count a loudness at a time
        # (Runtime::Music's rt_music_swells), written as the carrier's level, and is held at the
        # loudest the music volume lets a note be as on the Advance.
        #
        # ### The music volume
        #
        # The OPL2 has no volume for a whole voice, so a game that sets its music volume (`music_volume`, or a
        # fade, which walks it) has the player set each held note's carrier level again as the volume moves, and
        # as each note starts (Runtime::Music). The table holds, for each part, the writes of its carrier
        # level for every volume a note can have (SongTable, the loudness groups), and the player picks one
        # by the written volume scaled by the level (IR::Tunes.scaled_volume).
        class Music < SongTable
          # One write to a register of the AdLib: the register, then what goes in it.
          COMMAND_OPL_WRITE = 1

          # A song's noise part's hit, its volume moved and its letting go, which are the Sound Blaster's hiss's to do
          # (ChipWrites::NoiseCommand, Runtime::Samples).
          COMMAND_NOISE_STRIKE = ChipWrites::NOISE_STRIKE
          COMMAND_NOISE_LEVEL = ChipWrites::NOISE_LEVEL
          COMMAND_NOISE_STOP = ChipWrites::NOISE_STOP
          COMMAND_NOISE_NOTE = ChipWrites::NOISE_NOTE

          # The part of the build a game with a song it does not make yet waits for, for a test run to count
          # skips by.
          PART = "songs with a part that plays a recording, sound effects that keep their voices through " \
                 "rests, sound effects on a timer that follows the music, starts an effect on a tick, stops with silent music or has its count set by a song's start, songs and sound effects sent after rows, and notes that glide"

          RECORDED_PARTS = 0
          PARTS = CONSOLE_PARTS

          LoweringError = DOS::LoweringError

          # Songs' notes kept apart from their table, +at+ bytes into the art, past what a word
          # reaches (Memory#far_art). The player copies the note that is due to +copy_at+, near the
          # start of the art, and reads it there as it reads a note of the table.
          ApartNotes = Data.define(:at, :copy_at)

          # The table of words, with the writes of every note under the main volume the voicing names.
          def words(voicing, **, &)
            @song_writes = ChipWrites.under(voicing.main_volume)
            @silent_writes = ChipWrites.under(voicing.main_volume, silent: true)
            super
          end

          # The table as the bytes the program keeps, a word each, low byte first.
          def section(words) = words.pack("v*")

          private

          # The table's writes, under the main volume the game switched its sound on with, once the table is made
          # (#words gives it).
          def song_writes
            return @song_writes || ChipWrites unless @note_silent

            @silent_writes
          end

          # A note that sounds nothing (a volume of nought) keeps its key up through a vibrato, and has no slide to
          # step: its pitch is not heard, and a write of the pitch's high bits would key the voice down.
          def note_layout(song, part, channel, event, between, voicing, **, &)
            _, frequency, _, volume = event
            @note_silent = !ChipWrites.sounds?(channel, frequency, volume || part.volume, IR::Tunes.said_fade(part, event))
            super
          ensure
            @note_silent = false
          end

          def slide_record(*)
            if @note_silent
              @slide_records << [nil] unless @slide_records.include?([nil])
              return [nil]
            end

            super
          end
          def sound_command(write) = write.command_words

          # A note that swells on the noise voice starts at its volume.
          def swell_start_commands(channel, volume) = channel == ChipWrites::NOISE_CHANNEL ? [ChipWrites::NoiseCommand.new(ChipWrites::NOISE_LEVEL, volume, 0).command_words] : []
          def music_assembler = raise(ArgumentError, "the DOS table is kept as bytes (#section)")
          def not_made_yet_error = Lowering::NotMadeYet
          def console_title = "DOS"
          def recording_volume(value) = value

          # A drum hit rings and fades by itself on the Sound Blaster's hiss, so a new music volume
          # waits for the next hit (Reference::Player#record_note_volume), as for a note that fades.
          def rings_alone?(part, event) = IR::Tunes.part_kind(part) == :noise || super

          def refuse_parts!(song)
            super
            refuse_unmade_voices!(song)
          end

          # A note's own waveform or rattle under a music volume is no trouble here: the AdLib plays every part
          # as a sine wave whatever it names, so a new volume is the same write for all of them.
          def refuse_unmade_note_voices!(_song) = nil

          def refuse_unmade_voices!(song)
            refuse!(song, "a part that plays a recording") if song.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded }
            refuse!(song, "a sound effect that keeps its voices through its rests") if song.keeps_voices
            refuse!(song, "a timer that follows the music, starts effects on a tick, stops with silent music or has its count set by a song's start") if follows_music_timer?(song)
            song.voices.each do |part|
              part.events.each do |event|
                next unless event[1].positive?

                note_refusal(part, event)&.then { |what| refuse!(song, what) }
              end
            end
          end

          # A sound driver's habits with its timer that the DOS build does not play yet: the effects' tempo counted
          # at the tempo of the song playing, an effect keyed only on a tick, ticks that stop while the music is
          # silent, and a song's start that sets the tempo count (IR::Tunes, "On the driver's own interrupt").
          def follows_music_timer?(song) = song.starts_on_tick || song.on_tune_tempo || song.silent_music_stops_ticks || song.tick_count_at_song_start

          # What the note +event+ of +part+ asks that the AdLib is not asked for here, or nil.
          def note_refusal(part, event)
            return "a note that glides into the next" if IR::Tunes.glides?(event)

            nil
          end

          # The player counts a swell itself, since the AdLib's envelope does not climb a note to a level it names, and
          # it writes the carrier level for each loudness the note climbs to (Runtime::Music, rt_music_swells).
          def counts_swells_without_level? = true

          def swell_climb_groups(channel)
            VOLUMES.map { |volume| keep_group(commands_for(song_writes.loudness_at(channel, volume))) }
          end

          def refuse!(song, what)
            raise not_made_yet_error.new("The song #{song.name.inspect} has #{what}. The DOS build does not make that yet. " \
                                         "To fix this, take it out for now, or build the game for the Game Boy Advance alone " \
                                         "(`consoles: %i[gba]`).", part: PART)
          end
        end
      end
    end
  end
end
