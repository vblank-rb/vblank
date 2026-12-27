# frozen_string_literal: true

module VBlank
  module IR
    module Guardrails
      module Checks
        # An error about a song or a sound effect with more parts of one kind than the console
        # has voices to play them:
        #
        # > <The song> has <number> parts that <play the square wave>. <A song> can have
        # > <number> of them at most, because <the console has 2 square-wave voices>. <Where
        # > a part can go.> To fix this, use fewer parts that <play the square wave>.
        #
        # The kinds of part are those that play the square wave, the wave voice, the noise voice
        # (each with "the console has <number> ... voice" as the reason), and those that play an
        # instrument ("the console can play only <number> at once"). Where a part can go names
        # each other kind with room for a part, such as:
        #
        # > One part can play the wave voice, with `plays: :wave`. That voice costs no mixer
        # > voice.
        #
        # > One part can play the noise voice, with `plays: :noise`. That voice plays the
        # > drums, and it costs no mixer voice.
        #
        # > One part can play the square wave. To do that, remove `plays:` from it.
        #
        # Every part of a song plays at the same time, so each needs a voice of its own. A part
        # with no voice would not be heard, so the build stops. Move a part to a kind of voice
        # with room, or remove a part.
        #
        #--
        # A song with more parts than there are voices to play them.
        #
        # The console has four voices of its own: two that play a square wave, one that loops a
        # short waveform, and one that makes a hiss. A part that plays an instrument goes through
        # recordings instead, and how many of those sound at once is the console's
        # (Console::Description#recordings_at_once). A song needs a voice for every part at the
        # same moment, since they all play together — so past any of those numbers, some part
        # of it would simply not be heard.
        #
        # Checked here, on the finished program, rather than where the notes are written,
        # because a song reaches the IR two ways — a `song` block, and a Score handed over in a
        # `songs` list — and both have to meet the same limits.
        #++
        class SongTooManyParts
          NAME = :song_too_many_parts
          PLAIN_NAME = "a song with more parts than there are voices to play them"
          TOPIC = :sound

          # Each voice a part can play on: how many of that kind a song may have, and what the
          # message calls it. Kept together so a message and a limit cannot drift apart.
          LIMITS = Ractor.make_shareable({
            square: [Audio::Music::MAX_SQUARE_PARTS, "play the square wave",
                     "the console has %<limit>d square-wave voices"],
            wave: [Audio::Music::MAX_WAVE_PARTS, "play the wave voice",
                   "the console has %<limit>d wave voice"],
            noise: [Audio::Music::MAX_NOISE_PARTS, "play the noise voice",
                    "the console has %<limit>d noise voice"],
            recorded: [nil, "play an instrument", "the console can play only %<limit>d at once"],
            fm: [nil, "play an FM instrument", "the console has %<limit>d FM voices"],
          })

          # The most parts of +kind+ a song can have on the console +program+ is for.
          def limit_of(program, kind)
            return program.described_console.recordings_at_once if kind == :recorded
            return program.described_console.fm_voices if kind == :fm

            LIMITS.fetch(kind).first
          end

          def detect(program)
            program.walk.select { |node| node.kind == :song }.flat_map do |song|
              counts = LIMITS.keys.to_h { |kind| [kind, Tunes.parts_on(song, kind)] }
              LIMITS.keys.filter_map do |kind|
                next if counts.fetch(kind) <= limit_of(program, kind)
                # A console with no FM chip refuses the part by the answers it gives (Console::Questions).
                next if kind == :fm && limit_of(program, kind).zero?

                message = message(program, song, kind, counts)
                Finding.new(check: NAME, severity: :error, message: message, node: song)
              end
            end
          end

          private

          def message(program, song, kind, counts)
            _, does, because = LIMITS.fetch(kind)
            limit = limit_of(program, kind)
            one = SongWords.effect?(program, song) ? "A sound effect" : "A song"
            "#{SongWords.song_capitalized(program, song)} has #{counts.fetch(kind)} parts that " \
              "#{does}. #{one} can have #{limit} of them at most, because " \
              "#{format(because, limit: limit)}. #{fix_hints(program, song, kind, counts)}"
          end

          # Where the parts that do not fit can go, one voice with room per sentence. The point
          # of naming them all is that the two the console plays itself cost no mixer voice,
          # which is the thing an author has no way to know and the reason to reach for them.
          def fix_hints(program, song, kind, counts)
            room = LIMITS.keys.reject { |other| other == kind }
                         .select { |other| counts.fetch(other) < limit_of(program, other) }
            last = "To fix this, use fewer parts that #{LIMITS.fetch(kind)[1]}."
            return last if room.empty?

            "#{room.map { |other| move_part_hint(program, song, other) }.join(' ')} #{last}"
          end

          def move_part_hint(program, song, kind)
            case kind
            when :square then "One part can play the square wave. To do that, remove `plays:` from it."
            when :wave then "One part can play the wave voice, with `plays: :wave`. That voice costs " \
                            "no mixer voice."
            when :noise then "One part can play the noise voice, with `plays: :noise`. That voice plays " \
                             "the drums, and it costs no mixer voice."
            when :fm then "A part can play an FM instrument, with `plays:` and an `FMInstrument`."
            else "One part can play an instrument: #{instrument_example(program, song)}."
            end
          end

          def instrument_example(program, song)
            return "`Score::Part.new(plays: :strings, notes: ...)`" if SongWords.score?(program, song)

            "`voice :strings, plays: :strings do ... end`"
          end
        end
      end
    end
  end
end
