# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        # What a sound is, on a Genesis's two sound chips. The console plays a game's sounds on the PSG, a
        # small chip with three square voices and a noise voice, and on the YM2612, a chip of six FM voices.
        # This module gives which writes each of the interpreter's sound-log entries means; the lowering
        # makes them (Lowering::Sound), the player sends them (Runtime::Music), and the checked run reads
        # the chips after every pass and holds them to what the log up to then says (#after), so a write
        # that never arrived, or arrived wrong, shows up in the chip itself.
        #
        # The square voices. The game's two square voices are the PSG's first two. A PSG voice is a length
        # of wave, ten bits of it counted in 32 ticks of the chip's clock, and a loudness. It has no width of
        # wave (every square is half up and half down), no speaker of its own and no way to fade, so the
        # width and the speaker a game names are not heard. Fades are the runtime's (Runtime::Sound): a
        # voice's loudness is kept in work RAM and moved a step at a time, as the Advance's voice moves
        # its own.
        #
        # Loudness. A game's volume runs up in even steps, and the PSG's loudness down in steps of 2
        # decibels each, so a volume is written as the step nearest it (ATTENUATION).
        #
        # NOISE. The PSG's fourth voice hisses, or for a metallic hit rattles, and either can be stepped by
        # its third square voice, whose own sound stays off, so a hit can be at any pitch and not only the
        # noise voice's three.
        #
        # The wave voice. A Genesis has no voice that plays 32 steps of a game's own, so the first FM voice
        # plays each waveform as a tone: its four operators each make a sine wave, at one, two, three and
        # four times the note's pitch, each as loud as that part of the waveform is (#operator_levels).
        # FM voices read loudness as how far down each operator is.
        #
        # The FM voices. A song's part that plays an FM instrument (Audio::FMInstrument) plays on one of the
        # chip's six voices, the first part on the first voice and the others in the order written
        # (IR::Tunes::FM_CHANNEL). The chip's registers are those of plutiedev.com/ym2612-registers, a voice's
        # at its number's offset (0 to 2 in the first part of the chip, 3 to 5 in the second, at $100 and up).
        # An [:instrument ...] entry writes the instrument: its operators' settings and the algorithm. The
        # note's own [:voice ...] entry then writes the loudness (an FM voice has no volume of its own, so each
        # operator that is heard, a carrier, is taken down by the note's volume: #fm_carrier_levels), the
        # speakers, the pitch, and keys the voice on. A rest, or a note too quiet to hear, keys it off.
        #
        # A game that plays a wave, or a recording (which the chip's sixth voice plays), has a voice fewer for
        # its FM parts for each, and a song with more FM parts than are left is refused (Genesis::Music).
        #
        # Writes are:
        #   [:tone, voice, length]         a PSG voice's length of wave
        #   [:noise_setting, bits]         the noise voice's setting (NOISE_CLOCKED_BY_TONE with its bit for a hiss)
        #   [:fm, register, value]         a register of the FM chip, the second part's at $100 and up
        #   [:loud, voice, volume, step]   a PSG voice set to +volume+, then moved a step every +step+ 64ths of
        #                                  a second (up when +step+ is above nought, down when it is below). A fifth
        #                                  element says how the Z80's player counts the steps: :per_wake for a note a
        #                                  music volume holds, OWN_WAKE for the game's own sound's
        #   [:attenuate, voice, volume, attenuation]
        #                                  a PSG voice set to the chip's own +attenuation+ (a Score::Note's `attenuation:`), +volume+
        #                                  being the nearest linear one that the runtime keeps for it
        #   [:fall, voice, steps, every]   a PSG voice, after a [:loud ...], dropping +steps+ steps of attenuation every
        #                                  +every+ 256ths of a frame (Audio::NoteFall)
        #   [:fall_after, voice, wait]     ...its first drop coming +wait+ 256ths of a frame in, with Audio::NoteFall::FIRST_WAIT_BIAS added, so a wait is never negative
        #   [:level, voice, volume]        a PSG voice set to +volume+, going on as it was
        #   [:silence, voices]             the voices whose bits are set stopped
        module ChipWrites
          # The game's voices, by the bit each has in a tune's voices and the number the runtime keeps a
          # PSG voice's loudness by. The wave voice is no PSG voice: its bit is the third, the place the
          # PSG's third voice would have, which plays no sound of its own here.
          BEEP_VOICE = 1
          # What a [:loud ...] of the game's own sound (`beep`, `noise`) says in its fifth place:
          # the Z80's player steps its fade once a wake, from the wake after the one that struck
          # it, where a song's note fades by its song's ticks (Runtime::ClockPlayer, OWN_FADING).
          # The 68000's player counts both by the frame.
          OWN_WAKE = :own_wake
          WAVE_VOICE = 2
          NOISE_VOICE = 3
          NOISE_CLOCK_VOICE = 2 # The PSG voice that steps the noise voice

          SQUARE_VOICES = { 1 => 0, 2 => 1 }.freeze

          # The channels an FM part's voices are in the log (IR::Tunes::FM_CHANNEL), by the bit each has in a
          # tune's voices, after the four voices above.
          FM_VOICES = IR::Tunes::FM_VOICES
          FM_CHANNELS = (IR::Tunes::FM_CHANNEL...(IR::Tunes::FM_CHANNEL + FM_VOICES)).freeze
          FM_FIRST_VOICE = 4
          CHANNEL_VOICES = SQUARE_VOICES.merge(3 => WAVE_VOICE, 4 => NOISE_VOICE)
                                        .merge(FM_CHANNELS.to_h { |channel| [channel, FM_FIRST_VOICE + channel - IR::Tunes::FM_CHANNEL] }).freeze

          # What the noise voice's setting holds: the third voice's length of wave steps it, and the top bit
          # makes it a hiss rather than a rattle.
          NOISE_CLOCKED_BY_TONE = 3
          HISS = 4

          PSG_CLOCK = 3_579_545
          PSG_TOP = 1023 # The longest wave its ten bits hold

          # The loudest a volume can be written, and each volume's step down from that.
          SILENT = 15
          ATTENUATION = Ractor.make_shareable(Array.new(16) do |volume|
            volume.zero? ? SILENT : (-10 * Math.log10(volume / 15.0)).round
          end)

          # The FM chip's clock, as a note's pitch is worked out from it: a voice counts by its frequency
          # number, up to eleven bits, at one of eight octaves (#fm_pitch).
          FM_RATE = 53_267.0
          FM_TOP = 2047

          # Its registers: the whole chip's, and a voice's, here the first voice's.
          KEY = 0x28
          DAC_ON = 0x2B
          DAC_SAMPLE = 0x2A
          KEY_ON = 0xF0
          KEY_OFF = 0x00
          OPERATOR_SETTINGS = 0x30 # The pitch multiple, and the detune above it
          OPERATOR_LEVEL = 0x40 # How far down it is
          OPERATOR_ATTACK = 0x50
          OPERATOR_DECAY = 0x60
          OPERATOR_SUSTAIN = 0x70
          OPERATOR_RELEASE = 0x80
          OPERATOR_SHAPE = 0x90
          SECOND_PART = 0x100 # The registers of the chip's voices 4 to 6 are these plus the voice's offset in the part
          LOWEST_FM_VOICE_OF_SECOND_PART = 3
          FREQUENCY_LOW = 0xA0
          FREQUENCY_HIGH = 0xA4
          LFO = 0x22 # Bit 3 starts the chip's slow wave, bits 0 to 2 are its speed
          LFO_ON = 0x08
          ALGORITHM = 0xB0
          SPEAKERS = 0xB4
          BOTH_SPEAKERS = 0xC0
          LEFT_SPEAKER = 0x80
          RIGHT_SPEAKER = 0x40
          FOUR_SINES = 7 # The algorithm that adds the four operators, none changing another
          FASTEST_ATTACK = 31
          FASTEST_RELEASE = 0x0F
          # The chip keeps its operators in the order first, third, second, fourth.
          OPERATOR_PLACES = [0, 8, 4, 12].freeze
          QUIETEST = 127
          # What the wave voice is taken down by so a waveform at the top is about as loud as a square,
          # and a step of the chip's in decibels.
          WAVE_FLOOR = 10
          DECIBELS_A_STEP = 0.75

          # +plays+ are the names of the sounds played by name on a voice borrowed from the songs, which a
          # tune stopping leaves sounding (IR::ChipSounds).
          #
          # A song's parts, as on the Super Nintendo (DSPWrites), give what a log entry does not: +parts+,
          # each song's parts by [the song's name, its channel] (a sound effect's among them), and
          # +effects+, the names of the songs that are sound effects.
          Voicing = Data.define(:parts, :effects, :plays) do
            def initialize(parts: {}, effects: [], plays: []) = super

            # The voices +song+'s parts play on, a bit each. A part that plays a recording plays in
            # Runtime::Recordings' place, which the tune lets go of itself.
            def song_voices(song)
              parts.keys.sum do |name, channel|
                name == song && !Genesis::Music.recorded?(channel) ? 1 << CHANNEL_VOICES.fetch(channel) : 0
              end
            end

            # Whether a song's FM part plays on the wave voice, the first voice of the FM chip: in a
            # game that plays no wave (IR::Tunes.first_fm_channel).
            def fm_part_on_wave_voice? = parts.keys.any? { |_, channel| channel == IR::Tunes::FM_CHANNEL }
          end

          NO_VOICING = Voicing.new

          module_function

          # The writes one sound-log entry means.
          # +patches+ is the instrument each FM voice holds, by channel, as the log's [:instrument ...] entries so far
          # left it, for the entries that write a voice's loudness and key it.
          def for_entry(entry, voicing = NO_VOICING, song: nil, effect_voices: 0, patches: {})
            case entry.first
            when :enabled then []
            when :beep then beep(entry.last)
            when :noise then entry.last ? noise(entry.last) : [[:silence, 1 << NOISE_VOICE]]
            when :wave then wave(entry.last)
            when :stop_wave then voicing.fm_part_on_wave_voice? ? [] : [[:silence, 1 << WAVE_VOICE]] # nothing plays on the wave voice to stop
            when :note, :sound_effect, :sample, :stop_sample, :wobble, :duty then [] # a recording is Runtime::Recordings', and a wobble's or a shape's note #each_entry_writes's to know
            when :instrument then fm_instrument(entry[1], entry[2])
            when :voice then song_note(*entry[1, 4], fade: entry[FADE_OF_VOICE_ENTRY], fall: entry[FALL_OF_VOICE_ENTRY], patches: patches)
            when :stop_music then tune_stopped(voicing.song_voices(entry.fetch(1)) & ~effect_voices)
            when :loudness then entry[1].is_a?(Array) ? [] : loudness_at(entry[1], entry[2], voicing, song, patches)
            else raise ArgumentError, "the Genesis build does not play #{entry.first.inspect} yet"
            end
          end

          # Whether a song's or an effect's note on +channel+ makes a sound (Reference::Player#sounds?).
          def sounds?(channel, frequency, volume, fade = nil)
            return false unless frequency.positive?
            return true if fade&.swells_by_itself?
            return false unless volume.positive?

            CHANNEL_VOICES.fetch(channel) != WAVE_VOICE || VBlank::Audio::Sound.wave_level(volume) != :mute
          end

          # The music volume reaching +song+'s note on +channel+, now at +volume+: a PSG voice's loudness,
          # or how far down the wave voice's four operators are.
          def loudness_at(channel, volume, voicing, song, patches = {})
            part = voicing.parts.fetch([song, channel]) { raise ArgumentError, "no part of #{song.inspect} on #{channel}" }
            return fm_carrier_levels(channel, patches.fetch(channel) { part.fm }, volume) if fm_channel?(channel)

            voice = CHANNEL_VOICES.fetch(channel)
            return wave_levels(part.wave, VBlank::Audio::Sound.wave_level(volume)) if voice == WAVE_VOICE

            [[:level, voice, volume]]
          end

          # A song's note on a square voice, or the voice stopped for a rest; on the wave or noise voice
          # nothing, since the entry after it is the note. +fade+ is an Audio::NoteFade the note named.
          def song_note(channel, _song, frequency, volume, fade: nil, fall: nil, patches: {})
            return fm_note(channel, patches[channel], frequency, volume) if fm_channel?(channel)

            voice = SQUARE_VOICES[channel] or return []
            return [[:silence, 1 << voice]] unless sounds?(channel, frequency, volume, fade)

            return [[:tone, voice, tone_length(frequency)], [:loud, voice, volume, signed_step(fade)]] unless fall

            [[:tone, voice, tone_length(frequency)], *struck_for_fall(voice, volume, fall), *fall_writes(voice, fall)]
          end

          # The voice set to +volume+, or to the attenuation +fall+ names, going no further by itself.
          def struck_for_fall(voice, volume, fall)
            [fall.attenuation ? [:attenuate, voice, volume, fall.attenuation] : [:loud, voice, volume, 0]]
          end

          # The writes of a note that falls: the voice dropping by the fall's steps every so often, the first drop
          # after its wait. The voice's attenuation is the runtime's to keep, so the chip's register is not the
          # log's to answer for while it falls.
          def fall_writes(voice, fall)
            return [] unless fall.steps.positive?

            [[:fall, voice, fall.steps, fall.every], [:fall_after, voice, fall.after + Audio::NoteFall::FIRST_WAIT_BIAS]]
          end

          # A note wobbling: the voice on +channel+ playing a +frequency+ Hz note +steps+ of the Advance's
          # pitch number from it (Audio::Vibrato). The note is not started again.
          def wobble(channel, frequency, steps)
            voice = CHANNEL_VOICES.fetch(channel)
            pitch_clock = voice == WAVE_VOICE ? 65_536.0 : 131_072.0
            moved = pitch_clock / ((pitch_clock / frequency) - steps)
            return fm_frequency(moved, fm_voice(channel)) if fm_channel?(channel)
            return fm_frequency(moved) if voice == WAVE_VOICE
            return [] if voice == NOISE_VOICE

            [[:tone, voice, tone_length(moved)]]
          end

          # A square note stepping its shape: nothing to write, since a PSG voice has only the one.
          def shape(_channel, _frequency, _shape) = []

          # A note sliding: the voice on +channel+ taken to the pitch of +count+ (Audio::PitchSlide).
          def slide_step(channel, count, _was, _shape, from:)
            _ = from
            return fm_frequency(slide_frequency(count), fm_voice(channel)) if fm_channel?(channel)

            [[:tone, CHANNEL_VOICES.fetch(channel), tone_length(slide_frequency(count))]]
          end

          SQUARE_CLOCK = 131_072.0

          # The Hz of a voice's pitch count, and the pitch count of a +frequency+ Hz note.
          def slide_frequency(count) = SQUARE_CLOCK / (VBlank::Audio::PitchSlide::COUNT_TOP - count)
          def slide_count(frequency) = VBlank::Audio::PitchSlide::COUNT_TOP - (SQUARE_CLOCK / frequency).round

          # The table's record of a note of +frequency+ Hz that slides: one word for each frame from
          # the strike, the voice's length of wave (1 to PSG_TOP) where the frame moves it, nought
          # where it moves nothing, SLIDE_SILENCE where the voice switches itself off. Frames at the
          # end that write what the frame before wrote are left off, and the voice holds what it has
          # after the last. The interpreter logs a slide only as the voice entry's slide, never a
          # pitch a frame, so these words are what a player's tone is held to.
          def slide_words(frequency, slide)
            words = IR::Tunes.slide_counts_by_frame(slide, slide_count(frequency)).map do |taken|
              if taken.empty? then 0
              elsif taken.include?(nil) then SLIDE_SILENCE
              else tone_length(slide_frequency(taken.last))
              end
            end
            words.pop while words.size > 1 && words.last != SLIDE_SILENCE && (words.last.zero? || words.last == words[-2])
            words
          end

          # A square voice whose last note slides: the position in the log of the entry that struck
          # it
          # (+entry+), the note's +frequency+ and its +slide+, and the attenuation it was struck at
          # (+volume+, nil where the note also fades or falls and the voice's loudness is not held).
          SlidingVoice = Data.define(:entry, :frequency, :slide, :volume) do
            # What the voice holds +frames+ frames after the strike: its length of wave, or :silent
            # where the slide ran off the top. -1 is before the first frame's word is read.
            def tone_after(frames)
              tone = ChipWrites.tone_length(frequency)
              ChipWrites.slide_words(frequency, slide).first(frames + 1).each do |word|
                return :silent if word == SLIDE_SILENCE

                tone = word if word.positive?
              end
              tone
            end
          end

          # An FM voice whose last note slides: the position in the log of the entry that struck it
          # (+entry+), its +channel+, the tune or effect playing it (+who+), and the note's
          # +frequency+ and +slide+.
          SlidingFMVoice = Data.define(:entry, :channel, :who, :frequency, :slide) do
            # What the voice's frequency registers hold once +frames+ frames of the slide have been
            # stepped, as [:fm, register, value] writes: the pitch of the last count written,
            # which a voice switched off by running off the top keeps.
            def writes_after(frames)
              counted = IR::Tunes.slide_counts_by_frame(slide, ChipWrites.slide_count(frequency)).first(frames)
              last = counted.take_while { |taken| !taken.include?(nil) }.flatten.last
              return ChipWrites.fm_frequency(frequency, ChipWrites.fm_voice(channel)) unless last

              ChipWrites.slide_step(channel, last, nil, nil, from: frequency)
            end

            # The frame after the strike's whose word keys the voice off, as the slide runs off the
            # top (.slide_stop), or nil where it never does.
            def frames_to_run_off
              IR::Tunes.slide_counts_by_frame(slide, ChipWrites.slide_count(frequency)).index { |taken| taken.include?(nil) }
            end
          end

          # The position in the sound log +entries+ of the last one that writes the FM chip's key
          # register, or nil.
          def last_key_write(entries, voicing)
            each_entry_writes(entries, voicing).with_index.reduce(nil) do |last, ((_, writes), position)|
              writes.any? { |write| write.first == :fm && write[1] == KEY } ? position : last
            end
          end

          # The FM voices whose last note slides after the sound log +entries+: those a later
          # note or their tune's stop has not taken over.
          def sliding_fm_after(entries)
            entries.each_with_index.with_object({}) do |(entry, position), sliding|
              case entry.first
              when :stop_music then sliding.delete_if { |_, voice| voice.who == entry[1] }
              when :voice
                _, channel, who, frequency, volume = entry
                next unless fm_channel?(channel)

                sliding.delete(channel)
                slide = entry[SLIDE_OF_VOICE_ENTRY]
                next unless sounds?(channel, frequency, volume) && VBlank::Audio::PitchSlide.moves?(slide)

                sliding[channel] = SlidingFMVoice.new(entry: position, channel: channel, who: who, frequency: frequency, slide: slide)
              end
            end.values
          end

          # The PSG voices whose last note slides after the sound log +entries+, by voice: those a
          # later tone or silence has not taken over. #after leaves their registers out, since where
          # a slide has got to depends on the frames since its note. A loudness entry after the
          # note's own (the note struck under a music volume) sets the loudness it holds.
          def sliding_after(entries, voicing = NO_VOICING)
            sliding = {}
            each_entry_writes(entries, voicing).with_index do |(entry, writes), position|
              writes.each do |write|
                voice = write[1]
                case write.first
                when :tone then sliding.delete(voice)
                when :silence then [0, 1, NOISE_VOICE].each { |each| sliding.delete(each) if voice[each] == 1 }
                when :level
                  sliding[voice] = sliding[voice].with(volume: ATTENUATION.fetch(write[2])) if sliding[voice]&.volume
                end
              end
              next unless entry.first == :voice && entry[1] == Music::SLIDING_CHANNEL && VBlank::Audio::PitchSlide.moves?(entry[SLIDE_OF_VOICE_ENTRY])

              tone = writes.find { |write| write.first == :tone } or next
              loud = writes.find { |write| write.first == :loud }
              steady = loud && loud[3].zero? && writes.none? { |write| %i[fall attenuate].include?(write.first) }
              sliding[tone[1]] = SlidingVoice.new(entry: position, frequency: entry[3], slide: entry[SLIDE_OF_VOICE_ENTRY],
                                                  volume: (ATTENUATION.fetch(loud[2]) if steady))
            end
            sliding
          end

          # Ends a slide's record in the Z80's table, and marks the voice switched off.
          SLIDE_END = 0xFFFF
          SLIDE_SILENCE = 0xFFFE

          # A slide run off the top (Audio::PitchSlide): a square voice is silenced, and an FM
          # voice's key goes off, as at a rest, so its instrument's release still sounds.
          def slide_stop(channel)
            return [[:fm, KEY, key_code(fm_voice(channel))]] if fm_channel?(channel)

            [[:silence, 1 << CHANNEL_VOICES.fetch(channel)]]
          end

          # Where a [:voice ...] entry holds its fade, its slide and its side (IR::Tunes.voice_entry).
          FADE_OF_VOICE_ENTRY = 5
          SLIDE_OF_VOICE_ENTRY = 6
          SIDE_OF_VOICE_ENTRY = 8
          FALL_OF_VOICE_ENTRY = 10

          # A swelling note struck at the music volume, where the player's count puts it
          # (Reference::Player#step_swells): an +entry+ of [:loudness, channel, volume], with the swell
          # after it if it climbs on. Here the climbing is the runtime's already, so it is told where the
          # note is and how it goes on.
          def swell_strike(entry, _voicing, _song)
            _, channel, volume, swelling = entry
            [[:loud, CHANNEL_VOICES.fetch(channel), volume, swelling ? swelling.step : 0, :per_wake]]
          end

          # A note from one speaker: only an FM voice has speakers. +side+ is :left or :right.
          def heard_from_one_side(writes, side)
            writes.map do |write|
              next write unless speakers_write?(write)

              [:fm, write[1], (write[2] & 0x3F) | (side == :left ? LEFT_SPEAKER : RIGHT_SPEAKER)]
            end
          end

          # Whether +write+ sets a voice's speakers ($B4, $B5 or $B6, in either half of the chip).
          def speakers_write?(write) = write.first == :fm && (write[1] & 0xFF).between?(SPEAKERS, SPEAKERS + 2)

          # What a note on +instrument+ writes to its voice's speakers register: the speakers it is heard from (+side+,
          # :left, :right or nil for both) and the depths the instrument gives the chip's slow wave.
          def fm_speakers(instrument, side = nil)
            heard = { left: LEFT_SPEAKER, right: RIGHT_SPEAKER }.fetch(side, BOTH_SPEAKERS)
            heard | (instrument.amplitude_depth << 4) | instrument.pitch_depth
          end

          # Whether +channel+ is an FM part's voice (IR::Tunes::FM_CHANNEL on), and which of the chip's six
          # voices it is, from 0.
          def fm_channel?(channel) = IR::Tunes.fm_channel?(channel)
          def fm_voice(channel) = channel - IR::Tunes::FM_CHANNEL

          # The register +base+ (one of the chip's per-voice registers) of FM voice +voice+ (0 to 5), at the
          # operator place +place+ where it has one: the second part of the chip is $100 up.
          def fm_register(base, voice, place = 0)
            base + place + (voice % 3) + (voice < LOWEST_FM_VOICE_OF_SECOND_PART ? 0 : SECOND_PART)
          end

          # What register $28 takes for FM voice +voice+: its number as the chip counts them (0 to 2, then 4 to 6).
          def key_code(voice) = voice < LOWEST_FM_VOICE_OF_SECOND_PART ? voice : voice + 1

          # The writes that load +instrument+ (an Audio::FMInstrument) into the voice on +channel+: the voice
          # keyed off, each operator's six settings and its envelope, and the algorithm and feedback. The levels
          # of the operators that are heard are left to the note (#fm_carrier_levels), which sets them for its
          # volume.
          def fm_instrument(channel, instrument)
            voice = fm_voice(channel)
            heard = instrument.carriers
            writes = [[:fm, KEY, key_code(voice)]]
            instrument.operators.each_with_index do |operator, i|
              place = OPERATOR_PLACES[i]
              at = ->(base) { fm_register(base, voice, place) }
              writes << [:fm, at.call(OPERATOR_SETTINGS), (operator.detune << 4) | operator.multiple]
              writes << [:fm, at.call(OPERATOR_LEVEL), operator.total_level] unless heard.include?(i + 1)
              writes << [:fm, at.call(OPERATOR_ATTACK), (operator.rate_scaling << 6) | operator.attack]
              writes << [:fm, at.call(OPERATOR_DECAY), (operator.amplitude_modulation ? 0x80 : 0) | operator.decay]
              writes << [:fm, at.call(OPERATOR_SUSTAIN), operator.sustain_rate]
              writes << [:fm, at.call(OPERATOR_RELEASE), (operator.sustain_level << 4) | operator.release]
              writes << [:fm, at.call(OPERATOR_SHAPE), operator.ssg_eg]
            end
            writes << [:fm, LFO, LFO_ON | instrument.lfo_speed] unless instrument.lfo_speed.nil?
            writes << [:fm, fm_register(ALGORITHM, voice), (instrument.feedback << 3) | instrument.algorithm]
          end

          # How far down +volume+ (0 to 15) takes an operator, in the chip's steps of 0.75 decibel: none for the
          # loudest.
          def fm_volume_down(volume) = volume >= 15 ? 0 : (-20 * Math.log10(volume / 15.0) / DECIBELS_A_STEP).round

          # The levels of +instrument+'s operators that are heard, each its own level taken down by +volume+.
          def fm_carrier_levels(channel, instrument, volume)
            voice = fm_voice(channel)
            down = volume.zero? ? QUIETEST : fm_volume_down(volume)
            instrument.carriers.map do |number|
              [:fm, fm_register(OPERATOR_LEVEL, voice, OPERATOR_PLACES[number - 1]), (instrument.operators[number - 1].total_level + down).clamp(0, QUIETEST)]
            end
          end

          # A song's note on an FM voice holding +instrument+: a rest, or a note too quiet to hear, keys the
          # voice off; a note sets its levels, both speakers and its pitch, and keys the voice on, off first so
          # a note that follows another starts again.
          def fm_note(channel, instrument, frequency, volume)
            voice = fm_voice(channel)
            return [[:fm, KEY, key_code(voice)]] unless sounds?(channel, frequency, volume)

            [[:fm, KEY, key_code(voice)], *fm_carrier_levels(channel, instrument, volume),
             [:fm, fm_register(SPEAKERS, voice), fm_speakers(instrument)], *fm_frequency(frequency, voice),
             [:fm, KEY, KEY_ON | key_code(voice)]]
          end

          # What a tune stopping writes: its PSG voices and the wave voice silenced (+voices+, a bit each), and
          # each FM voice keyed off, the lowest first.
          def tune_stopped(voices)
            keys_off = FM_CHANNELS.select { |channel| voices[CHANNEL_VOICES.fetch(channel)] == 1 }.map { |channel| [:fm, KEY, key_code(fm_voice(channel))] }
            [[:silence, voices & 0xF], *keys_off]
          end

          # A beep: its voice's length of wave and its loudness.
          def beep(effect)
            step = VBlank::Audio::Sound::FADE_STEP_SIXTY_FOURTHS.fetch(effect.decay)
            [[:tone, BEEP_VOICE, tone_length(effect.frequency)], [:loud, BEEP_VOICE, effect.volume, -step, OWN_WAKE]]
          end

          # A noise hit (Audio::Sound.resolve_noise's hash, or a song's noise note, whose pitch is a
          # frequency): the third voice's length of wave stepping it, the setting, and its loudness.
          def noise(hit)
            step = VBlank::Audio::Sound::FADE_STEP_SIXTY_FOURTHS.fetch(hit[:decay])
            setting = NOISE_CLOCKED_BY_TONE | (hit[:metallic] ? 0 : HISS)
            [[:tone, NOISE_CLOCK_VOICE, noise_length(hit[:pitch])], [:noise_setting, setting],
             [:loud, NOISE_VOICE, hit[:volume], -step]]
          end

          # How many times a second the Advance steps its noise for +pitch+: a hit's word (:high, :mid,
          # :low), or a song note's frequency, at the rung nearest it (Audio::Sound.noise_rung).
          def noise_clock(pitch)
            sound = VBlank::Audio::Sound
            return sound.noise_rung_hz(0, sound::NOISE_HIT_HALVINGS.fetch(pitch)) if pitch.is_a?(Symbol)

            sound.noise_rung_hz(*sound.noise_rung(pitch))
          end

          def noise_length(pitch) = (PSG_CLOCK / (32.0 * noise_clock(pitch))).round.clamp(1, PSG_TOP)

          # A PSG voice's length of wave for a +frequency+ Hz note, held to what it holds.
          def tone_length(frequency) = (PSG_CLOCK / (32.0 * frequency)).round.clamp(1, PSG_TOP)

          # A fade as the runtime's step: above nought for a swell, below for a fade, nought for none.
          def signed_step(fade)
            return 0 unless fade

            fade.swells? ? fade.step : -fade.step
          end

          # The wave voice playing +params+ ({shape:, frequency:, volume:}, as the interpreter logs a wave):
          # stopped, set to the waveform's tone, and started.
          def wave(params)
            changes = wave_changes(params)
            [changes.first, *wave_voice_setup, *changes.drop(1)]
          end

          # What a wave sets on the wave voice that is the same for every wave: each operator's
          # multiple, attack, decay, sustain, release and shape, the algorithm and the speakers.
          # Where the Z80 plays the songs these are written once as the game starts
          # (Runtime::Wakes#emit_start), since nothing else writes the voice's registers beside a
          # wave, and each wave then sends only #wave_changes.
          def wave_voice_setup
            settings = OPERATOR_PLACES.each_with_index.flat_map do |place, operator|
              [[OPERATOR_SETTINGS, operator + 1], [OPERATOR_ATTACK, FASTEST_ATTACK], [OPERATOR_DECAY, 0], [OPERATOR_SUSTAIN, 0],
               [OPERATOR_RELEASE, FASTEST_RELEASE], [OPERATOR_SHAPE, 0]].map { |register, value| [:fm, register + place, value] }
            end
            [*settings, [:fm, ALGORITHM, FOUR_SINES], [:fm, SPEAKERS, BOTH_SPEAKERS]]
          end

          # What differs from one wave to the next: the voice keyed off, the four operators'
          # levels and the pitch set, and the voice keyed on.
          def wave_changes(params)
            volume = params[:volume]
            level = volume.is_a?(Symbol) ? volume : VBlank::Audio::Sound.wave_level(volume)
            [[:fm, KEY, KEY_OFF], *wave_levels(params[:shape], level), *fm_frequency(params[:frequency]), [:fm, KEY, KEY_ON]]
          end

          # How far down each of the wave voice's operators is for the waveform +shape+ at +level+
          # (Audio::Sound::WAVE_LEVEL_STEPS).
          def wave_levels(shape, level)
            down = level_down(level)
            operator_levels(shape).zip(OPERATOR_PLACES).map do |operator_down, place|
              [:fm, OPERATOR_LEVEL + place, (operator_down + down + WAVE_FLOOR).clamp(0, QUIETEST)]
            end
          end

          # The chip's steps down a quarter, a half and three quarters of full are, none for full, and
          # the whole way for :mute.
          def level_down(level)
            quarters = VBlank::Audio::Sound.wave_level_quarters(level)
            return QUIETEST if quarters.zero?

            (-20 * Math.log10(quarters / 4.0) / DECIBELS_A_STEP).round
          end

          # How far down each of four sines at the first four multiples of the note is, for the 32 steps
          # of +shape+: each is as loud as that multiple is in the waveform (a Fourier series, cut off at
          # the fourth), the loudest at nought.
          def operator_levels(shape)
            steps = VBlank::Audio::Sound.wavetable(shape)
            sizes = (1..4).map do |multiple|
              along = steps.each_with_index.sum { |step, i| step * Math.cos(2 * Math::PI * multiple * i / steps.size) }
              across = steps.each_with_index.sum { |step, i| step * Math.sin(2 * Math::PI * multiple * i / steps.size) }
              Math.hypot(along, across)
            end
            loudest = sizes.max
            sizes.map do |size|
              next QUIETEST if loudest.zero? || size < loudest / 1000.0

              (-20 * Math.log10(size / loudest) / DECIBELS_A_STEP).round.clamp(0, QUIETEST)
            end
          end

          # The FM chip's two pitch registers for a +frequency+ Hz note, the high one first, since the
          # low one is what the chip takes them up on.
          def fm_frequency(frequency, voice = 0)
            block, number = fm_pitch(frequency)
            [[:fm, fm_register(FREQUENCY_HIGH, voice), (block << 3) | (number >> 8)], [:fm, fm_register(FREQUENCY_LOW, voice), number & 0xFF]]
          end

          # The octave and frequency number of a +frequency+ Hz note: the lowest octave that holds it,
          # which keeps the most bits of the pitch.
          def fm_pitch(frequency) = Audio::YM2612Envelope.pitch(frequency)

          # The writes a run of the log means, in order, with what one entry says of the next, as
          # DSPWrites works them out: the tune a held note's [:loudness ...] reaches is the one whose
          # note was logged last; a song's note on the wave or noise voice plays at the note's own
          # volume, which its [:voice ...] entry carries; and that note's [:loudness ...], logged before
          # the voice's own entry, stands over it, so the note starts at the music volume.
          def writes(entries, voicing = NO_VOICING, song: nil)
            each_entry_writes(entries, voicing, song: song).flat_map { |_, writes| writes }
          end

          # Each of +entries+ with the writes it means.
          # +patches+ is the instrument each FM voice holds when +entries+ begin, by channel, for a run of the
          # log that does not start where the voice was loaded.
          def each_entry_writes(entries, voicing = NO_VOICING, song: nil, patches: {})
            return enum_for(:each_entry_writes, entries, voicing, song: song, patches: patches) unless block_given?

            patches = patches.dup
            note_volume = nil
            loudness = [] # what a new note's loudness has just written
            voice_logged = nil # the channel, where the entry before was its [:voice ...]
            last_entry = nil
            effect_voices = 0 # the voices a sound effect holds, a bit each
            play_voices = 0 # ...and those a play struck last
            side = nil # the speaker the note just logged plays from
            fade = nil # the fade it named
            fall = nil # the fall it named
            sounding = {} # what each channel's last note is, for a wobble of it
            rising = {} # whether each channel's last note is a song's that swells
            sides = {} # the speaker each channel's last note plays from
            entries.each do |entry|
              patches[entry[1]] = entry[2] if entry.first == :instrument
              if entry.first == :voice
                sounding[entry[1]] = entry[3]
                rising[entry[1]] = swelling_note?(entry, voicing)
                sides[entry[1]] = entry[SIDE_OF_VOICE_ENTRY]
              end
              if entry.first == :loudness && rising[entry[1]]
                # A swell's own start only sets where it starts: the voice climbs by itself from there.
                strike = voice_logged == entry[1] ? loudness_at(entry[1], entry[2], voicing, song) : swell_strike(entry, voicing, song)
                yield entry, strike
                loudness = []
                voice_logged = nil
                next
              end
              if entry.first == :wobble
                yield entry, wobble(entry[1], sounding.fetch(entry[1]), entry[2])
                next
              end
              if entry.first == :duty
                yield entry, []
                next
              end

              song = entry[1] if entry.first == :note && !voicing.effects.include?(entry[1])
              effect_voices = held_by_effects(effect_voices, entry, voicing) if entry.first == :voice
              play_voices = struck_by_plays(play_voices, entry, voicing) if entry.first == :voice
              played = note_volume && wave_or_noise_note?(entry) ? [entry.first, entry.last.merge(volume: note_volume)] : entry
              note_volume = entry[4] if entry.first == :voice && !SQUARE_VOICES.key?(entry[1]) && !fm_channel?(entry[1])
              note_volume = nil unless %i[voice loudness].include?(entry.first)
              if entry.first == :voice
                side = entry[SIDE_OF_VOICE_ENTRY]
                fade = entry[FADE_OF_VOICE_ENTRY]
                fall = entry[FALL_OF_VOICE_ENTRY]
              end
              writes = for_entry(played, voicing, song: song, effect_voices: effect_voices | play_voices, patches: patches)
              writes = under_loudness(writes, loudness) if voice_own_entry?(entry)
              if noise_note?(entry) && !song_noise_note?(last_entry)
                writes = own_fades(writes) # a `noise` of the game's own, with the fade it names itself
              elsif (fall || fade) && noise_note?(entry)
                writes = fall ? with_fall(writes, fall) : with_fade(writes, fade)
              end
              writes = heard_from_one_side(writes, side) if side && (voice_own_entry?(entry) || fm_voice_entry?(entry))
              loudness = entry.first == :loudness && voice_logged == entry[1] ? writes : []
              voice_logged = entry.first == :voice ? entry[1] : nil
              last_entry = entry
              yield entry, writes
            end
          end

          # +held+, the voices a play struck last, after a voice entry: a play's note takes its voice,
          # a song's note takes it back.
          def struck_by_plays(held, entry, voicing)
            _, channel, who, frequency, volume = entry
            return held unless !voicing.plays.empty? && fm_channel?(channel) && frequency.positive? && volume.positive?

            bit = 1 << CHANNEL_VOICES.fetch(channel)
            voicing.plays.include?(who) ? held | bit : held & ~bit
          end

          # A voice's own entry after its note's loudness: the operators' levels stay as the loudness
          # wrote them, and a PSG voice starts at the loudness's volume.
          def under_loudness(writes, loudness)
            levels = loudness.select { |write| write.first == :fm }.map { |write| write[1] }
            volume = loudness.find { |write| write.first == :level }&.last
            writes.reject { |write| write.first == :fm && levels.include?(write[1]) }.map do |write|
              write.first == :loud && volume ? [:loud, write[1], volume, write[3]] : write
            end
          end

          # Whether +entry+, the one before a [:noise ...] one, is of a song's drum, which that
          # entry is the note of, and not the game's own `noise`: the drum's voice entry, or its
          # [:loudness ...] under a music volume, which comes between.
          def song_noise_note?(entry) = !entry.nil? && %i[voice loudness].include?(entry.first) && CHANNEL_VOICES[entry[1]] == NOISE_VOICE

          # The game's own sound's loudness writes marked as its own (OWN_WAKE).
          def own_fades(writes) = writes.map { |write| write.first == :loud ? [*write.first(4), OWN_WAKE] : write }

          # A drum's fade, given in the [:voice ...] before it, in place of the part's.
          def with_fade(writes, fade)
            writes.map { |write| write.first == :loud ? [:loud, write[1], write[2], signed_step(fade)] : write }
          end

          # A drum's fall, given in the [:voice ...] before it, in place of its fade.
          def with_fall(writes, fall)
            writes.flat_map do |write|
              write.first == :loud ? [*struck_for_fall(write[1], write[2], fall), *fall_writes(write[1], fall)] : [write]
            end
          end

          # Whether a [:voice ...] +entry+ is a song's note the player holds at the music volume.
          def swelling_note?(entry, voicing)
            _, channel, who, frequency, _, fade = entry
            frequency.positive? && fade&.swells_by_itself? && CHANNEL_VOICES.fetch(channel) != WAVE_VOICE && !voicing.effects.include?(who)
          end

          # A [:noise ...] entry that plays a note: a drum's fade is given in the [:voice ...] before it.
          def noise_note?(entry) = entry.first == :noise && entry.last.is_a?(Hash)

          # +voices+, the voices sound effects hold, after a [:voice ...] +entry+ (DSPWrites.held_by_effects).
          def held_by_effects(voices, entry, voicing)
            _, channel, who, frequency, volume, fade = entry
            bit = 1 << CHANNEL_VOICES.fetch(channel)
            voicing.effects.include?(who) && sounds?(channel, frequency, volume, fade) ? voices | bit : voices & ~bit
          end

          # A [:wave ...] or [:noise ...] entry that plays a note, not a rest.
          def wave_or_noise_note?(entry) = %i[wave noise].include?(entry.first) && entry.last.is_a?(Hash)

          # The wave or noise voice's own entry, which a song's note there logs after its loudness.
          def fm_voice_entry?(entry) = !entry.nil? && entry.first == :voice && fm_channel?(entry[1])

          def voice_own_entry?(entry) = !entry.nil? && %i[wave stop_wave noise].include?(entry.first)

          # Which tune a stop stopped, the cartridge's to name and held to the log where the log says it too
          # (DSPWrites.misnamed_stop): the index in +entries+ of the first stop that names another tune.
          def misnamed_stop(entries, voicing = NO_VOICING)
            heard = nil
            entries.each_with_index do |entry, i|
              case entry.first
              when :note then heard = entry[1] unless voicing.effects.include?(entry[1])
              when :stop_music
                return i if heard && entry[1] != heard

                heard = nil
              end
            end
            nil
          end

          # The register of the square chip a data byte of +byte+ goes to, +latched+ the one the
          # byte before it went to: a byte with its top bit set names one.
          def latched_after(latched, byte) = byte.anybits?(0x80) ? (byte >> 4) & 7 : latched

          # One write of Core#take_sound_writes made to the registers +psg+ and +fm+ (as
          # Core#psg_registers and #fm_registers give them), +latched+ the square chip's register
          # of the byte before. Answers the register now latched. The FM chip's registers are
          # named by each write; the square chip's byte is a whole loudness, or a tone's low four
          # bits with its register, or the tone's upper six.
          def apply_write(psg, fm, latched, chip, register, value)
            return latched.tap { fm.setbyte(register, value) } if chip == :fm

            latched = latched_after(latched, value)
            psg[latched] = if latched.odd? then value & 0x0F
                           elsif latched == PSG_NOISE_SETTING_REGISTER then value & 0x07
                           elsif value.anybits?(0x80) then (psg[latched] & 0x3F0) | (value & 0x0F)
                           else (psg[latched] & 0x00F) | ((value & 0x3F) << 4)
                           end
            latched
          end

          # The PSG's register that holds each voice's loudness, and each voice's length of wave.
          def psg_volume_register(voice) = (voice * 2) + 1
          def psg_tone_register(voice) = voice * 2
          PSG_NOISE_SETTING_REGISTER = 6

          # What the chips hold after the sound log +entries+, as [:psg, register] or
          # [:fm, register] and the value. Nothing reaches a chip until the sound is switched on
          # (Runtime::Sound). A voice that is moving its own loudness has none to answer for, nor a
          # note that slides its pitch: the log does not say where they have got to.
          def after(entries, voicing = NO_VOICING)
            held = {}
            moving = {}
            enabled = false
            each_entry_writes(entries, voicing) do |entry, writes|
              enabled ||= entry.first == :enabled
              next unless enabled

              writes.each { |write| hold_write(held, moving, write) }
            end
            held.except(*slide_registers(entries))
          end

          # A PSG voice that is falling (its last loudness write was a fall's, Audio::NoteFall): the
          # position in the log of the entry that struck it (+entry+), the +fall+ it named and the
          # attenuation it was struck at (+start+).
          FallingVoice = Data.define(:entry, :fall, :start)

          # The PSG voices still falling after the sound log +entries+, by voice: those a later
          # loudness write or silence has not taken over. #after leaves their loudness out, since
          # where a fall has got to depends on the time since its note, and a run that knows the
          # time asks the fall (Audio::NoteFall#attenuation_at).
          def falling_after(entries, voicing = NO_VOICING)
            struck = {}
            struck_volume = {} # the volume each voice's note was struck at, before the music volume
            falling = {}
            fall = nil # the last [:voice ...] entry's fall, which a noise hit after it takes
            each_entry_writes(entries, voicing).with_index do |(entry, writes), position|
              fall = entry[FALL_OF_VOICE_ENTRY] if entry.first == :voice
              writes.each do |write|
                voice = write[1]
                case write.first
                when :loud
                  struck[voice] = ATTENUATION.fetch(write[2])
                  struck_volume[voice] = write[2]
                  falling.delete(voice)
                when :attenuate
                  struck[voice] = write[3]
                  struck_volume[voice] = write[2]
                  falling.delete(voice)
                when :level
                  falling[voice] = falling_at_level(falling[voice], write[2], struck_volume[voice]) if falling.key?(voice)
                when :fall then falling[voice] = FallingVoice.new(entry: position, fall: fall, start: struck.fetch(voice))
                when :silence then [0, 1, NOISE_VOICE].each { |each| falling.delete(each) if voice[each] == 1 }
                end
              end
            end
            falling
          end

          # A falling voice after the music volume has set the note's loudness to +volume+: the
          # fall counts from the attenuation of that volume, as the interpreter's [:loudness ...]
          # says. Where the volume is the one the note was struck at (+struck_volume+) the music
          # volume left it, and a note that named its own attenuation keeps that.
          def falling_at_level(falling, volume, struck_volume)
            return falling if volume == struck_volume

            falling.with(start: ATTENUATION.fetch(volume))
          end

          # A PSG voice that fades or swells by itself (its last loudness write was a [:loud ...]
          # with a step above or below nought): the position in the log of the entry that struck it
          # (+entry+), the +volume+ it was struck at and the +step+ it counts by, below nought where
          # it fades and
          # above where it climbs (#signed_step).
          FadingVoice = Data.define(:entry, :volume, :step, :per_wake, :own) do
            # The volume the voice has +ticks+ song ticks after its note, by the interpreter's own
            # count: the swell it holds under the music volume (IR::Tunes::Swell) for a note that
            # climbs, and the same
            # count downward (IR::Tunes.faded_volume) for one that fades. The interpreter logs
            # a fade only as the voice entry's Audio::NoteFade, never a loudness a frame, so
            # this is held to the shared model, not to a per-frame answer, until the
            # interpreter steps fades and slides each frame for every console.
            def volume_after(ticks)
              return IR::Tunes.faded_volume(volume, -step, ticks) if step.negative?

              swell = IR::Tunes::Swell.starting(step, volume)
              ticks.times { swell = swell.stepped }
              swell.volume
            end

            # The volume of a swell the music volume holds (+per_wake+), +wakes+ wakes after the
            # wake
            # that struck it: counted every wake, the strike's own included
            # (Reference::Player#step_swells).
            def volume_after_wakes(wakes) = volume_after(wakes + 1)
          end

          # The PSG voices still fading after the sound log +entries+, by voice: those a later
          # loudness write, a fall or a silence has not taken over. #after leaves their loudness
          # out, since where a fade has got to depends on the time since its note, and a run that
          # knows the time asks IR::Tunes.faded_volume, or IR::Tunes::Swell for a voice that climbs.
          def fading_after(entries, voicing = NO_VOICING)
            fading = {}
            each_entry_writes(entries, voicing).with_index do |(_entry, writes), position|
              writes.each do |write|
                voice = write[1]
                case write.first
                when :loud
                  fading.delete(voice)
                  fading[voice] = FadingVoice.new(entry: position, volume: write[2], step: write[3], per_wake: write[4] == :per_wake, own: write[4] == OWN_WAKE) unless write[3].zero?
                when :attenuate, :fall then fading.delete(voice)
                # The music volume sets a note that fades to its volume at the level, and it fades
                # from there.
                when :level then fading[voice] = fading[voice].with(volume: write[2], per_wake: fading[voice].step.positive?) if fading.key?(voice)
                when :silence then [0, 1, NOISE_VOICE].each { |each| fading.delete(each) if voice[each] == 1 }
                end
              end
            end
            fading
          end

          def hold_write(held, moving, write)
            case write.first
            when :tone then held[[:psg, psg_tone_register(write[1])]] = write[2]
            when :noise_setting then held[[:psg, PSG_NOISE_SETTING_REGISTER]] = write[1]
            when :fm then held[[:fm, write[1]]] = write[2]
            when :loud then hold_loudness(held, moving, write[1], write[2], !write[3].zero?)
            when :attenuate then hold_attenuation(held, moving, write[1], write[3])
            when :fall then hold_loudness(held, moving, write[1], 0, true)
            when :level then hold_loudness(held, moving, write[1], write[2], moving[write[1]])
            when :silence then hold_silence(held, moving, write[1])
            end
          end

          def hold_loudness(held, moving, voice, volume, moves)
            moving[voice] = moves
            key = [:psg, psg_volume_register(voice)]
            moves ? held.delete(key) : held[key] = ATTENUATION.fetch(volume)
          end

          def hold_attenuation(held, moving, voice, attenuation)
            moving[voice] = false
            held[[:psg, psg_volume_register(voice)]] = attenuation
          end

          def hold_silence(held, moving, voices)
            [0, 1, NOISE_VOICE].each { |voice| hold_loudness(held, moving, voice, 0, false) if voices[voice] == 1 }
            held[[:fm, KEY]] = KEY_OFF if voices[WAVE_VOICE] == 1
          end

          # What the log cannot answer for. A slide logs nothing as it moves, so while the last note of a
          # channel slides, its voice's pitch has no expected value. A run that knows the wakes
          # since the
          # note (the Z80's checked run) asks the shared model instead (#sliding_after).
          def slide_registers(entries)
            entries.select { |entry| entry.first == :voice && entry[3].positive? }.group_by { |entry| entry[1] }.flat_map do |channel, notes|
              next [] unless VBlank::Audio::PitchSlide.moves?(notes.last[SLIDE_OF_VOICE_ENTRY])
              next [] unless fm_channel?(channel) || channel == Music::SLIDING_CHANNEL

              voice = CHANNEL_VOICES.fetch(channel)
              next [[:fm, fm_register(FREQUENCY_HIGH, fm_voice(channel))], [:fm, fm_register(FREQUENCY_LOW, fm_voice(channel))]] if fm_channel?(channel)

              [[:psg, psg_tone_register(voice)], [:psg, psg_volume_register(voice)]]
            end
          end
        end
      end
    end
  end
end
