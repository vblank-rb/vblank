# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # A warning about a note on a square-wave part that is lower than the square-wave voice
        # can play:
        #
        # > <The part> of <the song> plays a note at <number> Hz (MIDI key <number>). The
        # > square-wave voice cannot play a note lower than <number> Hz. It plays this note at
        # > <number> Hz, so you hear a different note. The lowest note that the voice plays
        # > correctly is :<note> (MIDI key <number>). To fix this, play <this note> one or more
        # > octaves higher. Or write `plays: :wave` on this part. The wave voice goes one octave
        # > lower. Or use `plays:` to give the part an instrument. An instrument can play lower
        # > notes. If this music came from another cartridge, that cartridge also played these
        # > notes at <number> Hz. For that music, write `low_notes_intended: true` on its Score.
        # > The build then does not give this warning.
        #
        # When the part has several such notes, the message also says "This part has <number>
        # notes that are too low."
        #
        # In a game built for a computer, the lowest note of a square-wave voice is 64 Hz. This is
        # the same for every console. Where the console's cartridge has a different lowest note, or
        # none, the message is about the computer version:
        #
        # > <The part> of <the song> plays a note at <number> Hz (MIDI key <number>). The computer
        # > version of this game cannot play a square-wave note lower than 64 Hz. It plays this
        # > note at 64 Hz, so you hear a different note there. The lowest note that it plays
        # > correctly is :C2 (MIDI key 36). <The console's build> checks its notes separately. To
        # > change only the computer version, use `built_for_computer?` to give it a higher note.
        # > If the note comes from a Score and is correct as it is, write
        # > `low_notes_intended: true` on the Score. The build then does not give this warning.
        #
        # The note still sounds, but at the lowest pitch the voice has, so the tune is wrong and
        # nothing else shows it. A song block's note names never go that low; a pitch written
        # in Hz, or a MIDI key in a Score, can. Play the note an octave or more higher, or move
        # the part to the wave voice or an instrument.
        #
        #--
        # A note on a square-wave part that is lower than the square-wave voice can play.
        #
        # A sound chip can tune a square-wave voice with a number that has a bottom, which the
        # console sets (Console::Description#lowest_square_hz; one with none is not asked). On the
        # Game Boys it is 64 Hz — between the B and the C two octaves below middle C. A build for a
        # computer has the bottom of the computer's own sound code, 64 Hz too, whichever console
        # the game is for (IR::Nodes::Program#described_build). A lower note is played AT the
        # bottom: it still sounds, it is just a different note, and nothing about the music shows
        # it. A song block's note names start at C2 and never reach it, but a pitch written in
        # Hz can, and a Score's MIDI keys go all the way down to 0.
        #
        # A part that plays an instrument has no such bottom — a recording is simply read more
        # slowly — which is one of the two ways out the message offers.
        #
        # Music decoded off a cartridge is left alone when its Score sets `low_notes_intended: true`:
        # the cartridge's own sound engine played those notes at the bottom too, so every way out
        # would make it less like the original.
        #++
        class SquareNoteTooLow
          NAME = :square_note_too_low
          PLAIN_NAME = "a square-wave note lower than the voice can play"
          TOPIC = :sound

          def detect(program)
            lowest = program.described_build.lowest_square_hz or return []

            program.walk.select { |node| node.kind == :song && !node.low_notes_intended }.flat_map do |song|
              song.voices.each_with_index.filter_map do |part, index|
                # Only the square voices have this bottom. A recording is read more slowly, and
                # the wave voice tunes by a sample rate, so it reaches an octave further down.
                next unless Tunes.part_kind(part) == :square

                low = part.events.map { |event| event[1] }.select { |hz| hz.positive? && hz < lowest }
                next if low.empty?

                Finding.new(check: NAME, severity: :warning, message: message(program, song, index, low, lowest), node: song)
              end
            end
          end

          private

          def message(program, song, index, low, floor)
            # A bottom that is not the console's own is the computer's, and the cartridge's words
            # about the console's voice and its games would be untrue of it.
            return computer_message(program, song, index, low, floor) if program.described_console.lowest_square_hz != floor

            count = several_notes_sentence(low)
            notes = low.size == 1 ? "this note" : "these notes"
            "#{note_heard_sentence(program, song, index, low)} The square-wave voice cannot play a note lower " \
              "than #{floor} Hz. It plays this note at #{floor} Hz, so you hear a different note.#{count} " \
              "The lowest note that the voice plays correctly is :#{note_name(lowest_key(floor))} (MIDI key " \
              "#{lowest_key(floor)}). To fix this, play #{notes} one or more octaves higher. Or write `plays: :wave` " \
              "on this part. The wave voice goes one octave lower. Or use `plays:` to give the part an instrument. " \
              "An instrument can play lower notes. If this music came from another cartridge, that cartridge also " \
              "played these notes at #{floor} Hz. For that music, write `low_notes_intended: true` on its " \
              "Score. The build then does not give this warning."
          end

          def computer_message(program, song, index, low, floor)
            build = program.described_console.build_name.sub(/\A./, &:upcase)
            higher = low.size == 1 ? "a higher note" : "higher notes"
            "#{note_heard_sentence(program, song, index, low)} The computer version of this game cannot play a " \
              "square-wave note lower than #{floor} Hz. It plays this note at #{floor} Hz, so you hear a different " \
              "note there.#{several_notes_sentence(low)} The lowest note that it plays correctly is " \
              ":#{note_name(lowest_key(floor))} (MIDI key #{lowest_key(floor)}). #{build} checks its notes " \
              "separately. To change only the computer version, use `built_for_computer?` to give it #{higher}. " \
              "If the note comes from a Score and is correct as it is, write `low_notes_intended: true` on the " \
              "Score. The build then does not give this warning."
          end

          # Which part plays the lowest of the notes +low+, and how low.
          def note_heard_sentence(program, song, index, low)
            part = SongWords.part_phrase(program, song, index)
            "#{part.sub(/\A./, &:upcase)} of #{SongWords.song_phrase(program, song)} plays a note at " \
              "#{low.min.round} Hz (MIDI key #{midi_key(low.min)})."
          end

          def several_notes_sentence(low) = low.size == 1 ? "" : " This part has #{low.size} notes that are too low."

          def midi_key(hz) = (69 + (12 * Math.log2(hz / 440.0))).round

          # The lowest MIDI key the square wave plays in tune above +floor+: key 36, :C2, on 64 Hz.
          def lowest_key(floor) = (69 + (12 * Math.log2(floor / 440.0))).ceil

          def note_name(key) = "#{%w[C Cs D Ds E F Fs G Gs A As B][key % 12]}#{(key / 12) - 1}"
        end
      end
    end
  end
end
