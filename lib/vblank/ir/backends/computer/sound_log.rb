# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      module Computer
        # What a game's sound log says, as the C prints it and as a test reads it.
        #
        # The interpreter keeps a log of what it played (Reference#audio): sound switched on, a
        # beep and everything about it, a note, a voice set, the wave voice told to play or stop,
        # a hit on the noise voice, the music turned down, the music stopped. The C prints the
        # same thing a line at a time (runtime/rg_sound.c), and what it prints is numbers: which
        # beep, which song, which pitch. The rest of an entry — what a beep sounds like, a song's
        # name, the waveform a part plays — was settled when the game was built, so the C need
        # not carry it. Both sides number the game's beeps, songs, waves and hits here, the
        # lowering to write the numbers in and the run to read them back, which is what keeps the
        # two in step.
        #
        # +start_file+ is the file the program was handed as it starts (IR::StartFile), or nil: a
        # part that reads its wave from there is read back with the wave the file holds.
        class SoundLog
          def initialize(program, start_file: nil)
            @program = program
            @start_file = start_file
            defined = program.walk.select { |node| node.kind == :define_sound }.to_h { |node| [node.name, node.effect] }
            @effects = program.walk.select { |node| node.kind == :beep }.map { |node| effect_of(node, defined) }.uniq
            @defined = defined
            @songs = Tunes.declared_songs(program)
            @sound_effects = Tunes.effects(program).uniq
            @waves = program.walk.select { |node| node.kind == :wave }.map { |node| wave_of(node) }.uniq
            @hits = program.walk.select { |node| node.kind == :noise }.map { |node| hit_of(node) }.uniq
            # A part that reads its notes from the start file may play any key, so every key's pitch
            # on its voice is one of the songs' (IR::StartFile::Notes#key_events).
            # So is every noise clock's, on a part that takes one (#clock_events), and every pitch
            # number's, on a part whose records name them (#pitch_number_events).
            read_at_start = @songs.flat_map { |song| song.voices.filter_map(&:from_file) }
                                  .flat_map { |where| where.key_events + where.clock_events + where.pitch_number_events }
            @pitches = [0, *@songs.flat_map { |song| song.voices.flat_map { |part| part.events.map { |event| event[1] } } },
                        *read_at_start.map { |event| event[1] }].uniq
            # A name declared twice is the last declaration's, as the interpreter gathers them.
            @recordings = program.walk.select { |node| node.kind == :sample }.group_by(&:name).values.map(&:last)
          end

          # Every recording the game declares (its `sample` node), in the order the C numbers
          # them, and one of them by name.
          attr_reader :recordings

          def recording(name) = @recordings.find { |sample| sample.name == name }
          def recording_number(name) = @recordings.index { |sample| sample.name == name }

          # The number the C carries for a note's pitch. A pitch is in Hz and need not be whole —
          # a song handed over as MIDI note numbers is tuned from 440, so most of its notes fall
          # between two whole numbers — so the C is given which of the songs' pitches it is, and
          # the log reads it back as the pitch itself. 0 is a rest.
          def pitch_number(pitch)
            @pitches.index(pitch) or raise LoweringError, "a note's pitch #{pitch.inspect} is not among the songs' pitches"
          end

          # The pitch a printed pitch number names: one of the songs' pitches, or for a note read as
          # the game starts at a pitch between keys (Original::PackNote's hz), minus one less its hz
          # in 16ths (Computer::Sound#hz_note_rules), which no list made as the game is built holds.
          def pitch_of(number)
            return @pitches.fetch(number) unless number.negative?

            Rational(-number - 1, Original::PackNote::HZ_SIXTEENTHS)
          end

          # Every song the game has, and every different beep it makes (an Audio::Sound::Effect
          # each), in the order the C numbers them.
          attr_reader :songs, :effects

          # The number of an FM patch read from the start file is this plus where it is in the file, so two patches with the same
          # bytes can be told as one instrument as the game plays (the music players compare their bytes).
          FM_FILE_PATCH = 1 << 24

          # Every FM instrument a song's FM part plays or a note of one names, in the order met: the number the C
          # prints after "instrument" is a place in this list. The computer builds make no sound from it, only the log.
          def fm_instruments
            @fm_instruments ||= @songs.flat_map do |song|
              song.voices.select { |part| Tunes.part_kind(part) == :fm }.flat_map { |part| [part.fm, *part.events.filter_map { |event| event[2] }, *part.from_file&.instruments] }
            end.grep_v(StartFile::FMPatch).uniq
          end

          # The instrument number +number+ names, as the interpreter logs it: a patch of the start file read from it.
          def fm_instrument_named(number)
            return StartFile::FMPatch.new(at: number - FM_FILE_PATCH).instrument_in(@start_file.b) if number >= FM_FILE_PATCH

            fm_instruments.fetch(number)
          end

          def fm_instrument_number(instrument)
            return FM_FILE_PATCH + instrument.at if instrument.is_a?(StartFile::FMPatch)

            fm_instruments.index(instrument) || raise(LoweringError, "an FM instrument is not among the songs'")
          end

          # Every different thing the game tells the wave voice to play with `wave` — its
          # waveform, pitch and loudness, as the interpreter logs one — and every different hit
          # it makes with `noise`, in the order the C numbers them.
          attr_reader :waves, :hits

          # Every waveform the wave voice can be given, 32 steps each, in the order the C numbers
          # them: the ones the game's `wave`s name and its songs' parts play, once each; then one for
          # each different waveform a note names for itself (#note_waves), kept apart even where two
          # are the same steps, so the number a note carries reads back as the waveform it named;
          # then one for each wave read from the start file (#waves_from_start_file), a stand-in until
          # it is written there.
          def waveforms
            @waveforms ||= begin
              said = @waves.map { |wave| wave.fetch(:shape) }
              played = @songs.flat_map { |song| song.voices.reject(&:wave_from_file).filter_map(&:wave) }
              (said + played).map { |shape| Audio::Sound.wavetable(shape) }.uniq + note_waves.map { |shape| Audio::Sound.wavetable(shape) } +
                waves_from_start_file.map { StartFile.wave_stand_in }
            end
          end

          # Every different waveform a song's note names for itself (Tunes.own_wave), in the order met,
          # those a part reading its notes from the start file can name (StartFile::Notes#waves)
          # included; a wave read from the start file is one of #waves_from_start_file instead.
          def note_waves
            @note_waves ||= (@songs.flat_map { |song| song.voices.flat_map { |part| part.events.filter_map { |event| Tunes.own_wave(event) } } } +
                             waves_of_records).reject { |wave| wave.is_a?(StartFile::Wave) }.uniq
          end

          # Each different place in the start file a part, or a note, reads its wave from (StartFile::Wave).
          def waves_from_start_file
            @waves_from_start_file ||= (@songs.flat_map { |song| song.voices.filter_map(&:wave_from_file) } +
                                        waves_of_records.grep(StartFile::Wave)).uniq
          end

          # Every wave a part reading its notes from the start file names for its records (StartFile::Notes#waves).
          def waves_of_records = @songs.flat_map { |song| song.voices.filter_map(&:from_file) }.flat_map(&:waves)

          # The number of the first waveform a note names, and of the first written from the start file.
          def first_note_waveform = waveforms.size - waves_from_start_file.size - note_waves.size
          def first_start_file_waveform = waveforms.size - waves_from_start_file.size

          # The number the C carries for a waveform a note names for itself: a shape or 32 steps, or a
          # wave read from the start file.
          def note_waveform_number(wave)
            return first_start_file_waveform + waves_from_start_file.index(wave) if wave.is_a?(StartFile::Wave)

            first_note_waveform + note_waves.index(wave)
          end

          # The waveform a note named for itself, by the number the C printed (#note_waveform_number),
          # as the interpreter logs it: its own shape or steps, or the steps the start file holds.
          def note_wave_of(number)
            return waves_from_start_file.fetch(number - first_start_file_waveform).steps_in(@start_file.b) if number >= first_start_file_waveform

            note_waves.fetch(number - first_note_waveform)
          end

          # The number the C prints for this beep: which of the game's sounds it makes.
          def beep_number(node) = @effects.index(effect_of(node, @defined))

          def song_number(name) = @songs.index { |song| song.name == name }
          def song(name) = @songs.find { |song| song.name == name }

          # Every sound effect, by the name of the song it plays, in the order declared — which is
          # the order the C numbers them — and the number of one.
          attr_reader :sound_effects

          def effect_number(name) = @sound_effects.index(name)

          # ...and for this `wave`, and this `noise`.
          def wave_number(node) = @waves.index(wave_of(node))
          def noise_number(node) = @hits.index(hit_of(node))

          # One printed line ("sound" and what follows) read as the interpreter's log entry.
          def entry_from(line)
            kind, *numbers = line.delete_prefix("sound ").split(" ")
            numbers = numbers.map { |number| Integer(number) }
            case kind
            when "enabled" then [:enabled, *numbers] # and the main volume, where the game named one
            when "beep" then [:beep, @effects.fetch(numbers[0])]
            when "note" then [:note, @songs.fetch(numbers[0]).name, pitch_of(numbers[1])]
            when "voice"
              # A fade, a slide or a wobble of -1 is none, set before one that came after it. The
              # speaker is its bits (Audio::Pan.bits_of), and a note on both prints none.
              fade = Audio::NoteFade.from_bits(numbers[4]) if numbers[4] && numbers[4] >= 0
              slide = Audio::PitchSlide.from_bits(numbers[5]) if numbers[5] && numbers[5] >= 0
              vibrato = Audio::Vibrato.from_bits(numbers[6]) if numbers[6] && numbers[6] >= 0
              Tunes.voice_entry(numbers[0], @songs.fetch(numbers[1]).name, pitch_of(numbers[2]), numbers[3],
                                fade: fade, slide: slide, vibrato: vibrato, side: Audio::Pan.side_from_bits(numbers[7]),
                                duty: (Audio::Duty.from_bits(numbers[8]) if numbers[8] && numbers[8] >= 0),
                                fall: (Audio::NoteFall.new(steps: numbers[9], after: numbers[10], every: numbers[11], attenuation: (numbers[12] if numbers[12]&.>=(0))) if numbers[9]))
            when "instrument" then [:instrument, numbers[0], fm_instrument_named(numbers[1])]
            when "wobble" then [:wobble, numbers[0], numbers[1]]
            when "duty" then [:duty, numbers[0], Audio::Duty::NAMES.fetch(numbers[1])]
            # A swell held under the music volume and struck again swelling on says how
            # (Reference::Player#step_swells).
            when "loudness" then [:loudness, numbers[0], numbers[1], *(Audio::NoteFade.from_bits(numbers[2]) if numbers[2])]
            when "mixer_loudness" then [:loudness, [:mixer, numbers[0]], numbers[1]]
            when "stop_music" then [:stop_music]
            when "sound_effect" then [:sound_effect, @sound_effects.fetch(numbers[0])]
            when "wave" then [:wave, @waves.fetch(numbers[0])]
            when "stop_wave" then [:stop_wave]
            when "noise" then [:noise, @hits.fetch(numbers[0])]
            when "noise_rest" then [:noise, nil]
            # A note's own waveform, or its own noise bits, after its pitch where it named one.
            when "part_wave" then [:wave, wave_of_part(part_at(numbers[0], numbers[1]), pitch_of(numbers[2]), numbers[3])]
            when "part_noise" then [:noise, hit_of_part(part_at(numbers[0], numbers[1]), pitch_of(numbers[2]), numbers[3])]
            # A sound an FM chip makes, played by name (runtime_features/mix): the voice, then which
            # sound, or which play (IR::ChipSounds.rows).
            when "chip_instrument" then [:instrument, numbers[0], chip_plays.sounds.values[numbers[1]].instrument]
            when "chip_voice" then Tunes.voice_entry(numbers[0], *IR::ChipSounds.rows(@program, chip_plays).fetch(numbers[1]))
            when "chip_off" then Tunes.voice_entry(numbers[0], chip_plays.sounds.keys.fetch(numbers[1]), 0, 0)
            when "sample" then [:sample, @recordings.fetch(numbers[0]).name]
            when "stop_sample" then [:stop_sample]
            else raise ArgumentError, "the program printed a sound line nobody reads: #{line}"
            end
          end

          private

          def chip_plays = @chip_plays ||= IR::ChipSounds.of(@program, @program.described_console)

          # What a beep sounds like, worked out the interpreter's way (Reference#resolve_effect).
          def effect_of(node, defined)
            Audio::Sound.resolve_effect(node.tone, duty: node.duty, decay: node.decay, volume: node.volume, defined: defined)
          end

          # What a `wave` asks for, and what a `noise` comes to, as the interpreter logs each
          # (Reference#exec_wave and #resolve_noise).
          def wave_of(node) = { shape: node.shape, frequency: node.frequency, volume: node.volume }

          def hit_of(node)
            Audio::Sound.resolve_noise(node.preset, pitch: node.pitch, decay: node.decay, volume: node.volume,
                                                    metallic: node.metallic)
          end

          # Part number +part+ of song number +song+, counting every part the song has.
          def part_at(song, part) = @songs.fetch(song).voices.fetch(part)

          # A note of a song's part on the wave voice or the noise voice, as the interpreter's
          # player logs one (Reference::Player#log_wave_or_noise). The C prints the note's pitch;
          # the rest is the part's, its wave read from the start file where it keeps it there. A note
          # that named its own waveform prints its number (#note_wave_of), and one that said whether
          # it rattles prints its noise bits (Audio::Sound.noise_register_bits).
          def wave_of_part(part, pitch, own = nil)
            shape = if own then note_wave_of(own)
                    elsif part.wave_from_file then part.wave_from_file.steps_in(@start_file.b)
                    else part.wave
                    end
            { shape: shape, frequency: pitch, volume: part.volume }
          end

          def hit_of_part(part, pitch, bits = nil)
            metallic = bits ? bits == Audio::Sound.noise_register_bits(true) : part.metallic
            { pitch: pitch, decay: part.decay, volume: part.volume, metallic: metallic }
          end
        end
      end
    end
  end
end
