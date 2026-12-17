# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        ### What a sound is, on the AdLib's chip
        #
        # The chip is the OPL2 (Audio::OPL2). This gives the register writes each of
        # the interpreter's sound-log entries means. The lowering makes them (Lowering::Sound), and a
        # checked run holds the writes the emulator logged to them (ChipWrites.difference), so a write that
        # never arrived, or arrived to the wrong register, shows up in the chip itself.
        #
        ### The beep voice
        #
        # A game's beep is channel 0 of the chip, a pair of operators. The modulator is
        # turned right down, so what is heard is the carrier alone: a plain sine wave, which the answers
        # table says (the OPL2 has no way to make the width of a square wave). The carrier holds its
        # level for as long as its key is down and lets go at once when the key goes up, so a beep's
        # whole shape is the program's own fade (Runtime::Sound), a step of loudness every few 64ths of a
        # second, as a console's own voice fades.
        #
        # Writes are Write values: a register of the chip and what goes in it.
        module ChipWrites
          Write = Data.define(:register, :value) do
            # The write as a command of a song table's group (DOS::Music): 1, the register and the value.
            def command_words = [1, register, value]

            # The instructions that make the write, in a routine of the program.
            def emit_into(asm)
              asm.mov(:al, register)
              asm.mov(:bl, value)
              asm.call("rt_opl_write")
            end
          end

          # The kinds of NoiseCommand: the note's own volume and fade told to the voice before its hit, which strikes at them;
          # the hit struck by its step; its volume moved (the fade given up, since a note that swells climbs by the player's
          # own count); and let go.
          NOISE_STRIKE = 2
          NOISE_LEVEL = 3
          NOISE_STOP = 5
          NOISE_NOTE = 6

          NOISE_ROUTINES = { NOISE_NOTE => "rt_noise_note", NOISE_STRIKE => "rt_noise_strike", NOISE_LEVEL => "rt_noise_level",
                             NOISE_STOP => "rt_noise_stop" }.freeze

          # What a song's noise part does to the Sound Blaster's hiss (Runtime::Samples) instead of to the AdLib, which has
          # no noise voice of its own: a command of a song table's group as its kind and two numbers (DOS::Music).
          NoiseCommand = Data.define(:kind, :first, :second) do
            def command_words = [kind, first, second]

            def emit_into(asm)
              asm.mov(:ax, first)
              asm.mov(:bx, second)
              asm.call(NOISE_ROUTINES.fetch(kind))
            end
          end

          # Channel 0's operators: the registers of one operator are spaced through the chip, and the
          # channel's two are three cells apart (Audio::OPL2Track::CELLS). MODULATOR and CARRIER are channel
          # 0's; #cell gives another channel's.
          MODULATOR = 0x00
          CARRIER = 0x03
          # The cell of each channel's modulator: channels come in threes, a row of eight cells apart.
          MODULATOR_CELLS = [0, 1, 2, 8, 9, 10, 16, 17, 18].freeze
          WAVE_SELECT = 0x01 # register 1's bit 5 lets the waveform registers work
          WAVE_SELECT_ON = 0x20
          CHARACTER = 0x20
          LEVEL = 0x40
          ATTACK_DECAY = 0x60
          SUSTAIN_RELEASE = 0x80
          WAVEFORM = 0xE0
          PITCH_LOW = 0xA0
          KEY_REGISTER = 0xB0 # the key bit, the block and the top two bits of the pitch
          CONNECTION = 0xC0
          KEY_ON = 0x20
          VOICES = 9

          BEEP_CHANNEL = 0

          # The song channel of the noise part (Reference::Player::NOISE_CHANNEL).
          NOISE_CHANNEL = 4

          # The chip channel each of the interpreter's song channels plays on: the two square parts and the
          # wave part, after the beep's. The noise part's is a place in the player's tables only: it writes no register,
          # the hiss is the Sound Blaster's (NoiseCommand).
          #
          # Each song channel is the chip channel of the same number. #difference holds the writes of each chip channel
          # to the log entries of the song channel with that number (#stream_channel), the runtime keeps a voice's state
          # at its channel's place, and the beep (channel 0) is the first voice, so a map that moved a channel must change
          # those too: the check below stops the load if it ever does.
          CHANNEL_VOICES = { 1 => 1, 2 => 2, 3 => 3, 4 => 4 }.freeze
          raise "ChipWrites::CHANNEL_VOICES must map each song channel to the chip channel of the same number" unless CHANNEL_VOICES.all? { |channel, voice| channel == voice }

          # The song parts the game has, for the writes that depend on them: +parts+, each song's parts
          # by [the song's name, its channel] (a sound effect's among them), +effects+, the names of
          # the songs that are sound effects, +follows_level+, whether the game sets its music volume, and +main_volume+,
          # the main volume it switches its sound on with (nil for none), which lowers every level written.
          Voicing = Data.define(:parts, :effects, :follows_level, :main_volume) do
            def initialize(parts: {}, effects: [], follows_level: false, main_volume: nil) = super

            # Whether the note of +song+ takes its level from the music volume, which is written after it
            # (a song's notes in a game that sets it; a sound effect keeps its own).
            def level_follows?(song) = follows_level && !effects.include?(song)

            # The chip channels +song+'s parts play on, a bit each.
            def song_voices(song)
              parts.keys.sum { |name, channel| name == song ? 1 << CHANNEL_VOICES.fetch(channel) : 0 }
            end

            # The chip channels any song part plays on, to be set up as the sound is switched on.
            def channels = parts.keys.map { |_, channel| CHANNEL_VOICES.fetch(channel) }.uniq.sort.reject { |voice| voice == NOISE_CHANNEL }
          end

          NO_VOICING = Voicing.new

          # What the carrier is set to: a held tone (bit 5), at the pitch's own frequency (multiple 1).
          HELD_TONE = 0x21
          MODULATOR_CHARACTER = 0x01
          SILENT_LEVEL = 63
          FASTEST_ATTACK_NO_DECAY = 0xF0
          FULL_SUSTAIN_FASTEST_RELEASE = 0x0F

          module_function

          # The writes one sound-log entry means: the whole chip set up for [:enabled], a beep struck for
          # [:beep, effect] (an Audio::Sound::Effect).
          def for_entry(entry, voicing = NO_VOICING, effect_voices: 0, frequency: nil, silent: false)
            case entry.first
            when :enabled then enable(voicing.channels)
            when :beep then beep(entry.last, voicing.main_volume)
            when :note, :sound_effect, :duty, :wave, :stop_wave then [] # a song's note is its [:voice ...] entry's to write
            when :sample, :stop_sample, :noise then [] # a recording is the Sound Blaster's (Runtime::Samples), not the AdLib's
            when :voice then song_voice(entry, voicing)
            when :stop_music then song_stop(voicing.song_voices(entry.fetch(1)) & ~effect_voices)
            when :loudness then entry[1] == NOISE_CHANNEL ? [] : loudness_at(entry[1], entry[2], voicing.main_volume)
            when :wobble then wobble(entry[1], frequency, entry[2], voicing.main_volume, silent)
            else raise ArgumentError, "the DOS build does not play #{entry.first.inspect} yet"
            end
          end

          # A song's [:voice ...] entry: the AdLib's note, or nothing for the noise part, whose hit is its [:noise ...]
          # entry's to strike (#noise_hit).
          def song_voice(entry, voicing)
            return [] if entry[1] == NOISE_CHANNEL

            song_note(*entry[1, 4], fade: entry[FADE_OF_VOICE_ENTRY], level_follows: voicing.level_follows?(entry[2]),
                                    main_volume: voicing.main_volume)
          end

          # Where a [:voice ...] entry holds its fade (IR::Tunes.voice_entry).
          FADE_OF_VOICE_ENTRY = 5

          # The cell of operator +which+ (MODULATOR or CARRIER, channel 0's) on +channel+.
          def cell(channel, which) = which + MODULATOR_CELLS.fetch(channel)

          # Every voice's key let go, the waveform registers switched on, and the beep voice's operators set as
          # the comment atop this module says, then the same for each of the song +channels+ (chip channels).
          def enable(channels = [])
            writes = [Write.new(WAVE_SELECT, WAVE_SELECT_ON)]
            writes += Array.new(VOICES) { |voice| Write.new(KEY_REGISTER + voice, 0) }
            writes += voice_setup(BEEP_CHANNEL)
            channels.each { |channel| writes += voice_setup(channel) }
            writes
          end

          # One channel's operators set to a plain held sine: the modulator turned right down, and both with
          # the fastest attack and release.
          def voice_setup(channel)
            modulator = cell(channel, MODULATOR)
            carrier = cell(channel, CARRIER)
            [Write.new(CHARACTER + modulator, MODULATOR_CHARACTER), Write.new(CHARACTER + carrier, HELD_TONE),
             Write.new(LEVEL + modulator, SILENT_LEVEL), Write.new(LEVEL + carrier, SILENT_LEVEL),
             Write.new(ATTACK_DECAY + modulator, FASTEST_ATTACK_NO_DECAY),
             Write.new(ATTACK_DECAY + carrier, FASTEST_ATTACK_NO_DECAY),
             Write.new(SUSTAIN_RELEASE + modulator, FULL_SUSTAIN_FASTEST_RELEASE),
             Write.new(SUSTAIN_RELEASE + carrier, FULL_SUSTAIN_FASTEST_RELEASE),
             Write.new(WAVEFORM + modulator, 0), Write.new(WAVEFORM + carrier, 0),
             Write.new(CONNECTION + channel, 0)]
          end

          # The byte of the key register that holds the beep's pitch with the key up: the block, and the
          # pitch's top two bits.
          def key_up_byte(effect)
            fnum, block = VBlank::Audio::OPL2.pitch_for(effect.frequency)
            (block << 2) | (fnum >> 8)
          end

          # A beep struck: the key let go, so a beep still sounding starts again; the level; the pitch; and
          # the key down. A beep of no volume is the key let go alone.
          def beep(effect, main_volume = nil)
            fnum, = VBlank::Audio::OPL2.pitch_for(effect.frequency)
            up = key_up_byte(effect)
            writes = [Write.new(KEY_REGISTER + BEEP_CHANNEL, up)]
            return writes unless effect.volume.positive?

            writes + [Write.new(LEVEL + CARRIER, VBlank::Audio::OPL2.level_for(effect.volume, main_volume: main_volume)),
                      Write.new(PITCH_LOW + BEEP_CHANNEL, fnum & 0xFF),
                      Write.new(KEY_REGISTER + BEEP_CHANNEL, up | key_on_bit(main_volume))]
          end

          # The key bit that starts a note: none under a main volume of nothing, since the chip's lowest level
          # is still faintly heard and a console's main volume of nothing is silence.
          def key_on_bit(main_volume) = main_volume&.zero? ? 0 : KEY_ON

          # A song's note on song +channel+, or the voice let go for a rest. A note is a key let go (so a note
          # still sounding starts again), the level, the pitch, the fade's decay rate and the level it falls to, and the key down. The
          # chip fades a note itself, by its own decay rate, where a beep is faded by the program a step at a
          # time: a song's notes are many and short, and the chip's envelope does the same job with no work
          # each frame. +fade+ is an Audio::NoteFade the note named. A song that fades its notes by swelling
          # them up or slides them is refused before it gets here (Music).
          #
          # Where the music volume sets the note's level (+level_follows+), the level is written right after the note
          # (#loudness_at), so the note is struck silent. Struck at its written level it would sound at that
          # level for the few microseconds the card takes to be written again, which is a click when the music is
          # quiet.
          def song_note(channel, _song, frequency, volume, fade: nil, level_follows: false, main_volume: nil)
            voice = CHANNEL_VOICES.fetch(channel)
            return [Write.new(KEY_REGISTER + voice, 0)] unless sounds?(channel, frequency, volume, fade)

            volume = loudness_of_wave_voice(volume) if channel == WAVE_CHANNEL
            volume = 0 if level_follows
            fade = nil if fade&.swells? # the player climbs a swell (Runtime::Music), the chip's envelope holds the level

            fnum, block = VBlank::Audio::OPL2.pitch_for(frequency)
            up = (block << 2) | (fnum >> 8)
            [Write.new(KEY_REGISTER + voice, up),
             Write.new(LEVEL + cell(voice, CARRIER), VBlank::Audio::OPL2.level_for(volume, main_volume: main_volume)),
             Write.new(PITCH_LOW + voice, fnum & 0xFF),
             Write.new(ATTACK_DECAY + cell(voice, CARRIER), FASTEST_ATTACK | decay_rate(fade)),
             Write.new(SUSTAIN_RELEASE + cell(voice, CARRIER), (fade ? FADES_TO_SILENCE : FULL_SUSTAIN) | FASTEST_RELEASE),
             Write.new(KEY_REGISTER + voice, up | key_on_bit(main_volume))]
          end

          # The music volume reaching a note held on song +channel+, now at +volume+ (0 to 15, as the note's written
          # volume scaled by the level): the carrier's level alone, as the AdLib has no volume for a whole voice
          # (the AdLib programming guide's total level, registers 40h to 55h). The pitch and the envelope stay.
          def loudness_at(channel, volume, main_volume = nil)
            return [NoiseCommand.new(NOISE_LEVEL, volume, 0)] if channel == NOISE_CHANNEL

            voice = CHANNEL_VOICES.fetch(channel)
            volume = loudness_of_wave_voice(volume) if channel == WAVE_CHANNEL
            [Write.new(LEVEL + cell(voice, CARRIER), VBlank::Audio::OPL2.level_for(volume, main_volume: main_volume))]
          end

          FASTEST_ATTACK = 0xF0
          FASTEST_RELEASE = 0x0F

          # The sustain level (the high half of register 0x80) a note's decay falls to: full loudness for a
          # held note, so it stays, and the quietest step for a fading one, so it dies away and holds there
          # (YM3812 manual, the envelope generator).
          FULL_SUSTAIN = 0x00
          FADES_TO_SILENCE = 0xF0

          # The carrier's decay rate (the low half of its attack and decay register) for a note's fade:
          # nought holds the note, and a higher rate dies away sooner (YM3812 manual, the envelope generator).
          # The rates are the ones that take the loudness down about as fast as the fade's steps do: one 64th
          # of a second a step is the fastest, seven (NoteFade::SLOWEST) the slowest.
          DECAY_RATES = { 0 => 0x0, 1 => 0xC, 2 => 0xB, 3 => 0xA, 4 => 0x9, 5 => 0x8, 6 => 0x7, 7 => 0x6 }.freeze

          def decay_rate(fade) = fade ? DECAY_RATES.fetch(fade.step) : 0

          # The song channel of the wave part, which has four loudness steps and not a range (Audio::Sound.wave_level).
          WAVE_CHANNEL = 3

          # +voices+, the voices sound effects hold (a bit each), after a [:voice ...] +entry+: a sound effect's
          # note that sounds takes its voice, and any other note there lets it go. A stopped song leaves such
          # voices alone (Reference::Player#silence_song).
          def held_by_effects(voices, entry, voicing)
            _, channel, who, frequency, volume, fade = entry
            bit = 1 << CHANNEL_VOICES.fetch(channel)
            voicing.effects.include?(who) && sounds?(channel, frequency, volume, fade) ? voices | bit : voices & ~bit
          end

          # Whether a song's note makes a sound, as every backend answers it (IR::Tunes.note_sounds?).
          def sounds?(channel, frequency, volume, fade = nil)
            VBlank::IR::Tunes.note_sounds?(kind_of_channel(channel), frequency, volume, fade)
          end

          def kind_of_channel(channel)
            case channel
            when WAVE_CHANNEL then :wave
            when NOISE_CHANNEL then :noise
            else :square
            end
          end

          # A wave part's volume as the nearest of its loudness steps, in the 0 to 15 range of the others, so the
          # chip is as loud as the interpreter says that part is.
          def loudness_of_wave_voice(volume)
            quarters = VBlank::Audio::Sound.wave_level_quarters(VBlank::Audio::Sound.wave_level(volume))
            (quarters * 15 / 4.0).round
          end

          # Every one of the song voices in +voices+ (a bit each) let go.
          def song_stop(voices)
            Array.new(VOICES) { |voice| voice }.select { |voice| voices.anybits?(1 << voice) }.map { |voice| Write.new(KEY_REGISTER + voice, 0) }
          end

          # Each of +entries+ with the writes it means, as a song's notes are walked in the table (SongTable).
          # A note's writes depend on nothing before it, so each is its own.
          def each_entry_writes(entries, voicing = NO_VOICING, song: nil)
            return enum_for(:each_entry_writes, entries, voicing, song: song) unless block_given?

            entries.each { |entry| yield entry, noise_writes(entry, voicing, song) || for_entry(entry, voicing) }
          end

          # What a song's entry on the noise voice does to the hiss, or nil for any other entry.
          def noise_writes(entry, voicing, song)
            if entry.first == :noise
              noise_hit(entry.last, voicing, song)
            elsif entry.first == :loudness && entry[1] == NOISE_CHANNEL
              loudness_at(entry[1], entry[2])
            elsif entry.first == :voice && entry[1] == NOISE_CHANNEL
              [noise_note(entry[4], entry[FADE_OF_VOICE_ENTRY])]
            end
          end

          # A note of the noise part told to the voice before its hit: its volume, and how it fades or swells where the note
          # said (rg_music.c, note_fade: the note's, else its part's, which the hit carries). 0 says the note named none.
          def noise_note(volume, fade)
            code = if fade.nil? then 0
                   elsif fade.swells? then NOISE_NOTE_SWELLS | fade.step
                   else 1 + fade.step
                   end
            NoiseCommand.new(NOISE_NOTE, volume, code)
          end

          # The second number of a NOISE_NOTE command for a note that swells, over the step.
          NOISE_NOTE_SWELLS = 0x20

          # A song part's hit on the noise voice, as its [:noise, hit] entry logs it (SongTable#wave_or_noise_entries): the
          # hiss struck at the pitch's step and the hit's fade, or let go for a rest. Where the music volume sets the level
          # it was written right before, the strike keeps it (as #song_note does for the AdLib).
          def noise_hit(hit, voicing, song)
            return [NoiseCommand.new(NOISE_STOP, 0, 0)] unless hit

            sound = VBlank::Audio::Sound
            bits = (sound.noise_register_bits(hit.fetch(:metallic)) == 7 ? 1 : 0) | (fade_sixty_fourths(hit.fetch(:decay)) << 1)
            bits |= 1 << 4 if voicing.level_follows?(song)
            [NoiseCommand.new(NOISE_STRIKE, sound.noise_note_step_ticks(hit.fetch(:pitch)), bits)]
          end

          # How many 64ths of a second a hit's fade takes for each step of its volume, as a word or the number itself.
          def fade_sixty_fourths(decay) = decay.is_a?(Integer) ? decay : VBlank::Audio::Sound::FADE_STEP_SIXTY_FOURTHS.fetch(decay)

          # A note wobbling: the voice on +channel+ playing a +frequency+ Hz note +steps+ of the Advance's pitch number
          # from it (Audio::Vibrato, whose steps are counted in the pitch number the Advance's voices are tuned by:
          # 131072 Hz over the number for a square voice, 65536 for the wave voice). The note is not struck again, so
          # its key stays down: the pitch's two registers are written, and the key register with the key bit as it
          # was: down for a +silent+ note, whose volume of nothing sounds nothing, however its pitch moves.
          def wobble(channel, frequency, steps, main_volume = nil, silent = false)
            voice = CHANNEL_VOICES.fetch(channel)
            pitch_clock = channel == WAVE_CHANNEL ? 65_536.0 : 131_072.0
            moved = pitch_clock / ((pitch_clock / frequency) - steps)
            fnum, block = VBlank::Audio::OPL2.pitch_for(moved)
            [Write.new(PITCH_LOW + voice, fnum & 0xFF),
             Write.new(KEY_REGISTER + voice, (block << 2) | (fnum >> 8) | (silent ? 0 : key_on_bit(main_volume)))]
          end

          # These writes as a song table asks for them (SongTable's song_writes), for a game that switches its sound on
          # with +main_volume+: every write that sounds a note keeps that main volume. A module of its own, since the
          # table reads CHANNEL_VOICES from it and calls each of its writes by name.
          def under(main_volume, silent: false)
            writes = self
            Module.new do
              const_set(:CHANNEL_VOICES, CHANNEL_VOICES)
              define_singleton_method(:sounds?, &Ractor.shareable_proc { |channel, frequency, volume, fade = nil| writes.sounds?(channel, frequency, volume, fade) })
              define_singleton_method(:loudness_at, &Ractor.shareable_proc { |channel, volume, *| writes.loudness_at(channel, volume, main_volume) })
              define_singleton_method(:wobble, &Ractor.shareable_proc { |channel, frequency, steps| writes.wobble(channel, frequency, steps, main_volume, silent) })
              define_singleton_method(:slide_count, &Ractor.shareable_proc { |frequency| writes.slide_count(frequency) })
              define_singleton_method(:slide_step, &Ractor.shareable_proc { |channel, count, was, shape, from: nil| writes.slide_step(channel, count, was, shape, from: from, main_volume: main_volume) })
              define_singleton_method(:swell_strike, &Ractor.shareable_proc { |entry, _voicing, _song| writes.loudness_at(entry[1], entry[2], main_volume) })
              define_singleton_method(:slide_stop, &Ractor.shareable_proc { |channel| writes.slide_stop(channel) })
              define_singleton_method(:heard_from_one_side, &Ractor.shareable_proc { |lines, side| writes.heard_from_one_side(lines, side) })
              define_singleton_method(:shape, &Ractor.shareable_proc { |channel, frequency, shape| writes.shape(channel, frequency, shape) })
              define_singleton_method(:each_entry_writes, &Ractor.shareable_proc do |entries, voicing = NO_VOICING, song: nil, &block|
                writes.each_entry_writes(entries, voicing, song: song, &block)
              end)
            end
          end

          # A square note stepping its shape: the AdLib's voice has no width of pulse to step, so there is nothing to
          # write; the log says the shape stepped, which the interpreter's own steps hold it to.
          def shape(_channel, _frequency, _shape) = []

          # A song's note from one speaker: the AdLib is one speaker, so it is the same note.
          def heard_from_one_side(writes, _side) = writes

          # The pitch count the Advance's first square voice keeps a +frequency+ Hz note as, which a slide (Audio::PitchSlide)
          # counts its steps in.
          def slide_count(frequency) = VBlank::Audio::PitchSlide::COUNT_TOP - (SQUARE_CLOCK / frequency).round

          SQUARE_CLOCK = 131_072.0

          # A note sliding: the voice on +channel+ taken to the pitch of +count+ (Audio::PitchSlide), its key still down
          # (under +main_volume+, which keeps it up for a main volume of nothing), as a wobble moves it.
          def slide_step(channel, count, _was, _shape, main_volume: nil, **)
            fnum, block = VBlank::Audio::OPL2.pitch_for(SQUARE_CLOCK / (VBlank::Audio::PitchSlide::COUNT_TOP - count))
            voice = CHANNEL_VOICES.fetch(channel)
            [Write.new(PITCH_LOW + voice, fnum & 0xFF),
             Write.new(KEY_REGISTER + voice, (block << 2) | (fnum >> 8) | key_on_bit(main_volume))]
          end

          # A slide run off the top of the pitches: the voice silent at once.
          def slide_stop(channel) = [Write.new(KEY_REGISTER + CHANNEL_VOICES.fetch(channel), 0)]

          # How many 128ths of a second have passed after +frame+ frames: a frame is COUNTED_A_FRAME 256ths of a 64th of a
          # second, which shifted down seven places is that many 128ths.
          def slide_ticks(frame) = (frame * VBlank::IR::Tunes::COUNTED_A_FRAME) >> 7

          # The writes of a slide's steps after the [:voice ...] +entry+ that struck it, in the order the player makes
          # them, all the way to where the slide stops moving (what the table's record holds, SongTable#slide_record,
          # worked out again here from the entry alone). The player makes as many of them as the note, or a held tune,
          # lasts.
          def slide_writes(entry, main_volume = nil)
            _, channel, _, frequency, volume, fade, slide = entry
            return [] unless channel == SLIDING_CHANNEL && VBlank::Audio::PitchSlide.moves?(slide) && sounds?(channel, frequency, volume, fade)

            counts = slide.counts_until_still(slide_count(frequency))
            return slide_stop(channel) if counts.first.nil?

            writes = []
            (1..).each do |frame|
              break if counts.empty?

              taken = counts.shift((slide_ticks(frame) / slide.every) - (slide_ticks(frame - 1) / slide.every))
              next if taken.empty?
              return writes + slide_stop(channel) if taken.include?(nil)

              writes += slide_step(channel, taken.last, nil, nil, main_volume: main_volume)
            end
            writes
          end

          # The first square voice, the one that slides.
          SLIDING_CHANNEL = 1

          # How the beep's loudness falls: how many 64ths of a second each step takes (nought for none).
          def fade_step(effect) = VBlank::Audio::Sound::FADE_STEP_SIXTY_FOURTHS.fetch(effect.decay)

          # The writes the program makes as a beep fades from its volume to nothing: each lower level, then
          # the key let go.
          def fade_writes(effect, main_volume = nil)
            levels = (effect.volume - 1).downto(1).map { |volume| Write.new(LEVEL + CARRIER, VBlank::Audio::OPL2.level_for(volume, main_volume: main_volume)) }
            levels + [Write.new(KEY_REGISTER + BEEP_CHANNEL, key_up_byte(effect))]
          end

          # What is wrong with the writes a program made (+writes+, each [frame, register, value] as the
          # emulator logged them) for the sound-log +entries+ it logged, or nil. Each entry's own writes come
          # first, exactly; then as many of its fade as had time to happen, in order, each lower level once and
          # the key let go last. Where the run played +frames_played+ frames and a fade had time to finish before
          # the next sound or the run's end (FADE_FRAMES_MOST), the whole fade must be there: a program that
          # never fades is as wrong as one that fades wrongly. The frame each step is made in is read from the
          # log by a test of the fade.
          def difference(entries, writes, frames_played: nil, voicing: NO_VOICING)
            STREAMS.each do |stream|
              mine = writes.select { |_, register, _| stream_of(register) == stream }
              found = stream_difference(stream, entries, mine, frames_played, voicing)
              return found if found
            end
            nil
          end

          # Which part of the chip a register is in: the beep's channel (operator cells 0 and 3 and the
          # channel registers numbered 0), or the song voices'. A beep fades by steps of the program's own
          # while a song plays on, so the two streams of writes are held to the log one at a time: each is in
          # order, and neither waits for the other.
          def stream_of(register)
            if register.between?(PITCH_LOW, CONNECTION + VOICES - 1)
              stream_of_voice(register & 0x0F)
            elsif register >= CHARACTER && [CHARACTER, LEVEL, ATTACK_DECAY, SUSTAIN_RELEASE, WAVEFORM].include?(register & 0xE0)
              cell = register & 0x1F
              voice = MODULATOR_CELLS.index { |modulator| [modulator, modulator + CARRIER].include?(cell) }
              voice ? stream_of_voice(voice) : :song
            else
              :song
            end
          end

          # Each voice's writes are their own stream, since a slide or a wobble moves one voice a frame at a time
          # beside the others' notes, and the beep is the first voice's.
          def stream_of_voice(voice) = voice.zero? ? :beep : :"voice#{voice}"

          STREAMS = [:beep, :song, *(1...VOICES).map { |voice| :"voice#{voice}" }].freeze

          # One entry of the sound log, as one stream sees it: its writes in the stream, and whether it starts a note the
          # player swells (nil for an entry that starts no note on the stream's voice).
          Step = Data.define(:number, :entry, :expected, :swells_now)

          # Where the walk over a stream's writes has got to: the next write, the writes the last entry's fade took, the
          # slide steps still to come of the last note, whether the last note swells, and the loudness it has climbed to.
          Cursor = Data.define(:at, :taken, :sliding, :climbing, :floor)

          # What a stream is held to: its writes and the run they are from.
          StreamRun = Data.define(:actual, :writes, :channel, :frames_played, :voicing)

          # +difference+ for the writes of one stream, as it is held to the entries' writes of that stream. A climb or a
          # slide step can write what the next entry writes, so where the walk can go on in more than one way each is
          # tried, the fewest writes taken as unlogged first, and the first way's complaint is the one told.
          def stream_difference(stream, entries, writes, frames_played, voicing)
            run = StreamRun.new(actual: writes.map { |_, register, value| Write.new(register, value) }, writes: writes,
                                channel: stream_channel(stream), frames_played: frames_played, voicing: voicing)
            steps = stream_steps(stream, entries, voicing, run.channel)
            walk_steps(steps, 0, Cursor.new(at: 0, taken: 0, sliding: [], climbing: false, floor: -1), run)
          end

          def stream_steps(stream, entries, voicing, channel)
            each_entry_in_context(entries, voicing).each_with_index.map do |(entry, writes), number|
              expected = writes.select { |write| stream_of(write.register) == stream }
              swells_now = swelling_voice?(entry) if entry.first == :voice && entry[1] == channel
              Step.new(number: number, entry: entry, expected: expected, swells_now: swells_now)
            end
          end

          # Each of +entries+ with the writes it means as the entries before it leave the chip:
          # the voices a sound effect holds are left alone by a stopped song, and a wobble moves
          # the pitch a note was struck at.
          def each_entry_in_context(entries, voicing)
            return enum_for(:each_entry_in_context, entries, voicing) unless block_given?

            effect_voices = 0
            frequencies = {} # the pitch each channel's note was struck at, which a wobble moves from
            silent = {} # whether each channel's note is one that sounds nothing, which a wobble leaves silent
            entries.each do |entry|
              effect_voices = held_by_effects(effect_voices, entry, voicing) if entry.first == :voice
              frequencies[entry[1]] = entry[3] if entry.first == :voice
              silent[entry[1]] = !sounds?(entry[1], entry[3], entry[4], entry[FADE_OF_VOICE_ENTRY]) if entry.first == :voice
              yield entry, for_entry(entry, voicing, effect_voices: effect_voices, frequency: frequencies[entry[1]], silent: silent[entry[1]])
            end
          end

          # The complaint about the stream from entry +index+ on, or nil.
          def walk_steps(steps, index, cursor, run)
            while (step = steps[index])
              if step.expected.empty?
                cursor = cursor.with(climbing: step.swells_now) unless step.swells_now.nil?
                index += 1
                next
              end

              options = unlogged_options(cursor, step, run)
              return try_each_way(steps, index, cursor, options, run) if options.size > 1

              cursor = strike_entry(step, take_unlogged(cursor, step, options.first), run)
              return cursor if cursor.is_a?(String)

              index += 1
            end
            writes_left_over(cursor, run)
          end

          def try_each_way(steps, index, cursor, options, run)
            first_complaint = nil
            options.each do |way|
              moved = strike_entry(steps[index], take_unlogged(cursor, steps[index], way), run)
              complaint = moved.is_a?(String) ? moved : walk_steps(steps, index + 1, moved, run)
              return nil unless complaint

              first_complaint ||= complaint
            end
            first_complaint
          end

          def take_unlogged(cursor, step, way)
            slid, climbed, floor = way
            taken = cursor.with(at: cursor.at + slid + climbed, sliding: cursor.sliding.drop(slid), floor: floor)
            step.swells_now.nil? ? taken : taken.with(climbing: step.swells_now)
          end

          # The cursor after +step+'s own writes and the fade they start, or the complaint about them.
          def strike_entry(step, cursor, run)
            entry = step.entry
            expected = step.expected
            at = cursor.at
            got = run.actual[at, expected.size]
            # A fade that had only the key to let go is that write or the next strike's, which starts with it.
            if got != expected && cursor.taken.positive? && run.actual[at - 1, expected.size] == expected
              at -= 1
              got = expected
            end
            return "entry #{step.number + 1} of the sound log (#{entry.first}): the AdLib was written #{describe(got)}, not #{describe(expected)}" if got != expected

            floor = cursor.floor
            floor = run.voicing.level_follows?(entry[2]) ? -1 : entry[4] if entry.first == :voice && entry[1] == run.channel
            floor = entry[2] if entry.first == :loudness && entry[1] == run.channel
            struck_in = run.writes[at + expected.size - 1].first
            at += expected.size
            taken = fade_taken(entry, run.actual, at, run.voicing.main_volume)
            at += taken
            lost = unfinished_fade(entry, taken, struck_in, at < run.writes.size ? run.writes[at].first : run.frames_played, run.voicing.main_volume)
            return "entry #{step.number + 1} of the sound log (#{entry.first}): #{lost}" if lost

            sliding = entry.first == :loudness ? cursor.sliding : slide_writes(entry, run.voicing.main_volume)
            cursor.with(at: at, taken: taken, sliding: sliding, floor: floor)
          end

          def writes_left_over(cursor, run)
            slid, climbed, = unlogged_options(cursor, Step.new(number: nil, entry: nil, expected: [], swells_now: nil), run).last
            at = cursor.at + slid + climbed
            "the AdLib was written #{run.actual.size - at} more times than the sound log says: #{describe(run.actual.drop(at))}" if at != run.actual.size
          end

          # The most frames a fade of +volume+ steps takes, at the fastest frame rate a PC card here has (71 a
          # second), with a frame to spare at each end.
          FASTEST_FRAMES_A_SECOND = 71

          def fade_frames_most(effect) = ((effect.volume * fade_step(effect) * FASTEST_FRAMES_A_SECOND) / 64.0).ceil + 2

          # What is wrong with a fade that stopped after +taken+ writes, when it had until frame +until_frame+ (nil
          # where the run's length is not known), or nil.
          def unfinished_fade(entry, taken, struck_in, until_frame, main_volume = nil)
            return unless entry.first == :beep && fade_step(entry.last).positive? && until_frame
            return unless until_frame - struck_in > fade_frames_most(entry.last)

            whole = fade_writes(entry.last, main_volume).size
            "the beep's fade made #{taken} of its #{whole} writes in the #{until_frame - struck_in} frames it had" if taken < whole
          end

          # The song channel whose voice a stream's registers are, or nil for the stream of the whole song.
          def stream_channel(stream)
            return 0 if stream == :beep

            stream.to_s.delete_prefix("voice").to_i if stream.to_s.start_with?("voice")
          end

          # Does a [:voice ...] +entry+ start a note the player swells (Runtime::Music, rt_music_swells)?
          def swelling_voice?(entry)
            fade = entry[FADE_OF_VOICE_ENTRY]
            fade&.swells_by_itself? && entry[1] != WAVE_CHANNEL && sounds?(entry[1], entry[3], entry[4], fade)
          end

          # The loudness the next write at +at+ climbs a swelling note on +channel+ to (false for no swelling note), or
          # nil where it is not a climb: the carrier's level for a loudness above +floor+, the loudness the note has
          # reached so far. Which loudness it is is the player's count, which the log does not say (a swell is held to the
          # log only where the music volume holds it, as [:loudness] entries), so the lowest loudness that has that level is
          # taken; the frames and the levels themselves are held by the tests that count them by hand.
          def climb_to(channel, floor, actual, at, main_volume)
            return unless channel && at < actual.size

            write = actual[at]
            return unless write.register == LEVEL + cell(CHANNEL_VOICES.fetch(channel), CARRIER)

            ((floor + 1)..15).find { |volume| VBlank::Audio::OPL2.level_for(volume, main_volume: main_volume) == write.value }
          end

          # The ways the writes before +step+'s own can be the player's unlogged ones, a slide's steps and a swell's climb in
          # whatever order they came: each is [slide steps taken, climbs taken, the loudness the last climb reached], the
          # fewest taken first, and each leaves the step's own writes next (all of them, for the end of the run). A way
          # taking none is always there, to say what was wrong where no way fits.
          def unlogged_options(cursor, step, run)
            slid = climbed = 0
            floor = cursor.floor
            channel = cursor.climbing && run.channel
            options = []
            loop do
              position = cursor.at + slid + climbed
              options << [slid, climbed, floor] if step.expected.empty? || run.actual[position, step.expected.size] == step.expected
              if slid < cursor.sliding.size && run.actual[position] == cursor.sliding[slid]
                slid += 1
              elsif (reached = climb_to(channel, floor, run.actual, position, run.voicing.main_volume))
                climbed += 1
                floor = reached
              else
                break
              end
            end
            options.empty? ? [[0, 0, cursor.floor]] : options
          end

          # How many of the writes from +at+ are the fade of +entry+, as far as the fade got.
          def fade_taken(entry, actual, at, main_volume = nil)
            return 0 unless entry.first == :beep && fade_step(entry.last).positive?

            taken = 0
            fade_writes(entry.last, main_volume).each do |write|
              break unless actual[at + taken] == write

              taken += 1
            end
            taken
          end

          def describe(writes) = (writes || []).map { |write| format("%<r>02X=%<v>02X", r: write.register, v: write.value) }.join(" ")
        end
      end
    end
  end
end
