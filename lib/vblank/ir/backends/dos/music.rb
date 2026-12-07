# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        # A game's songs and sound effects, as a PC's player would read them: the table is SongTable's, and
        # what is the PC's is here. A chip write is a write to one register of the AdLib's chip (ChipWrites),
        # as the command [COMMAND_OPL_WRITE, register, value], and every place in the table is a word.
        #
        # What the AdLib can sound is a plain note on each of nine voices: the beep's, then one for each of a
        # song's two square parts and its wave part, each a sine wave that dies away by the chip's own decay
        # rate. So what this build refuses, naming the song, is what the chip cannot be asked for in the
        # same terms: a noise part (FM cannot make noise), a note that wobbles, slides, steps its shape,
        # swells, glides or comes from one speaker, a recorded part (the Sound Blaster's), and a game that
        # sets its music volume. Each is a part of this build still to make, and says so.
        class Music < SongTable
          # One write to a register of the AdLib: the register, then what goes in it.
          COMMAND_OPL_WRITE = 1

          RECORDED_PARTS = 0
          PARTS = CONSOLE_PARTS

          LoweringError = DOS::LoweringError

          # The table as the bytes the program keeps, a word each, low byte first.
          def section(words) = words.pack("v*")

          private

          def song_writes = ChipWrites
          def sound_command(write) = [COMMAND_OPL_WRITE, write.register, write.value]
          def music_assembler = raise(ArgumentError, "the DOS table is kept as bytes (#section)")
          def not_made_yet_error = Lowering::NotMadeYet
          def console_title = "DOS"
          def recording_volume(value) = value

          def refuse_parts!(song)
            super
            refuse_unmade_voices!(song)
          end

          def refuse_unmade_voices!(song)
            refuse!(song, "a noise part (the AdLib makes sound with sine waves, and cannot make noise)") if song.voices.any? { |part| IR::Tunes.part_kind(part) == :noise }
            refuse!(song, "a part that plays a recording (the Sound Blaster plays recordings)") if song.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded }
            refuse!(song, "a game that sets its music volume") if follows_level?
            song.voices.each do |part|
              part.events.each do |event|
                next unless event[1].positive?

                note_refusal(part, event)&.then { |what| refuse!(song, what) }
              end
            end
          end

          # What the note +event+ of +part+ asks that the AdLib is not asked for here, or nil.
          def note_refusal(part, event)
            return "a note that wobbles its pitch (`vibrato:`)" if Audio::Vibrato.moves?(IR::Tunes.said_vibrato(part, event))
            return "a note that slides its pitch" if Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event))
            return "a note that steps its shape" if IR::Tunes.said_duty(part, event)&.steps?
            return "a note that swells in loudness" if IR::Tunes.said_fade(part, event)&.swells_by_itself?
            return "a note that glides into the next" if IR::Tunes.glides?(event)

            "a note from one speaker" if IR::Tunes.note_side(part, event)
          end

          def refuse!(song, what)
            raise not_made_yet_error.new("The song #{song.name.inspect} has #{what}. The DOS build does not make that yet. " \
                                         "To fix this, take it out for now, or build the game for the Game Boy Advance alone " \
                                         "(`consoles: %i[gba]`).", part: "the sound")
          end
        end
      end
    end
  end
end
