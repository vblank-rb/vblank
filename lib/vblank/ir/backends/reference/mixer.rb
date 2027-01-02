# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Reference
        # The voices several recorded sounds share, and the sound they make together — the same
        # software mixer the console runs, written in Ruby.
        #
        # On the console the CPU adds every sounding recording together itself, a slice of sound
        # per frame, because the sampled-audio hardware plays one stream (see GBA::Mixer). This
        # does the same arithmetic, sample by sample, and keeps each frame's slice (#slices) —
        # the very bytes the cartridge writes, held to them by a test. So it is also where that
        # arithmetic is written down in Ruby, for anything else that has to make the same sound.
        #
        # One frame's slice, as the cartridge makes it (#mix). Each sounding voice reads its
        # recording from where it got to, one sample for each sample of the slice, and adds the
        # sample times its loudness, over 512, into a running total for that place in the slice.
        # How fast it reads is its step: how many samples of the recording go by for each sample
        # of the slice, in 65536ths, so a note pitched up reads faster and one recorded at
        # another rate is read at the rate the mix runs at. The part of a sample that does not
        # make a whole one is carried, frame to frame. A voice that reaches the end of its
        # recording reads back by however far its recording holds from, or, with nothing to go
        # back to, stops there and gives its voice back. When every voice is in, each total is
        # held to what a byte holds, -128 to 127, which is the clamp: on the finished sum, so a
        # loud voice and a loud one of the other sign cancel. A frame with no voice sounding is
        # silence.
        #
        # A note with a shape slides its loudness rather than stepping it (see #step_envelopes):
        # once a frame the shape sets where the note should be by the frame's end, and the
        # loudness moves there a little with every sample. That loudness, its GAIN, keeps sixteen
        # bits of fraction, since a slow fade moves it by much less than one a sample.
        #
        # The voices are shared between the game's own sounds, a song's recorded parts and a sound
        # effect's, each taking one only while it sounds. A slot's +owner+ marks whose it is:
        # +:game+, a song's part by its lane number, or an effect's part as [effect, lane]. Who
        # gives way when they run out is a stated rule both backends keep — see #start_music_note.
        #
        # It calls nothing back. The interpreter hands it a log to write what happened into, and
        # values the IR carries are worked out before they arrive — the same bargain
        # {Framebuffer} makes. What both mixers have to work out alike, such as how fast a note
        # reads its recording, is asked of IR::Mixing, so neither is the only one that knows.
        class Mixer
          # The mix's own numbers, the ones the cartridge's mixer uses too, which is what this one
          # has to agree with byte for byte (see Sound::MIX_LEVELS for what each is).
          LOUDNESS = Audio::Sound::MIX_LEVELS
          VOL_SHIFT = Audio::Sound::VOL_SHIFT
          STEP_SHIFT = Audio::Sound::STEP_SHIFT
          GAIN_FRACTION = Audio::Sound::GAIN_FRACTION
          RAMP_SPLIT = Audio::Sound::RAMP_SPLIT
          LOUDNESS_TO_GAIN = Audio::Sound::LOUDNESS_TO_GAIN

          # One sounding voice: the sample it is playing, whose it is, the level a game's play
          # asked for, and its ticket — and where it has got to in its recording.
          #
          # A Struct and not a Data, which is the one place this codebase reaches for one: every
          # sounding voice moves on through its recording thousands of times a frame, so an
          # immutable record would mean building a new one per sample for nothing. Named fields
          # either way, so a misspelt one raises where a Hash key would have read as nil.
          #
          # +data+ is the recording, as signed samples; +position+ is the sample it reads next,
          # +fraction+ the part of a sample carried toward the next one (out of 65536), and
          # +step+ how far it moves for each sample of the slice (65536 is one). +back+ is how far
          # it reads back at the end of the recording, and 0 for one that stops there.
          # +loudness+ is out of 512, and +gain+ is the loudness the mix really multiplies by, in
          # 256ths with GAIN_FRACTION bits under it, which +ramp+ moves a little each sample while a
          # shaped note slides. A voice with no shape keeps its gain until the music volume moves
          # (see #rescale_music).
          #
          # +ticket+ marks which play started it, so the one playing longest is known when a
          # note of a song or an effect needs a voice. It is [loops?, count] so that a sound which loops sorts
          # after every one-shot — a loop never ends by itself, so it gives way last.
          # +rank+ is the rank of the song or effect whose note it is (IR::Tunes.song_rank), and
          # nil for the game's own sound, which ranks below every one of them.
          # +envelope+ and the two beside it are the shape of the note, when it has one: +level+ is
          # how far it has climbed or fallen (0 to Envelope::FULL) and +phase+ which part of the
          # note it is in. A voice with no envelope carries none of it and sounds flat out, which
          # is what every voice did before shapes existed.
          #
          # +full_data+ is the recording at sixteen bits, in a program a computer's build mixes at
          # sixteen (IR::Mixing.full_depth?), and nil in any other.
          #
          # +chip_envelope+ is the note's shape as one console's sound chip keeps it (an
          # Audio::SNESEnvelope, nil for one with none), +fade_out+ the seconds its song or effect
          # fades its notes out by (Audio::Score's +note_fade_out+, nil for none), and +pan+ where it sits
          # between the speakers (an Audio::Pan, nil for the middle). The mix reads none of them, as
          # +envelope+ is the shape it plays and its stream plays from both speakers: they are kept for
          # a checked run of the console whose chip is told them (SNES::CheckedRun, by #places).
          Voice = Struct.new(:name, :owner, :rank, :volume, :ticket, :envelope, :level, :phase,
                             :data, :full_data, :position, :fraction, :step, :back, :loudness, :gain, :ramp,
                             :chip_envelope, :fade_out, :pan,
                             keyword_init: true)

          # A recording asked for and not yet started (#start_late): the +node+ that plays it, its
          # +info+, its +entry+ in the log, and how many +blanks+ are still to go by.
          LateStart = Struct.new(:node, :info, :entry, :blanks, keyword_init: true)

          # One voice of the mix as it is read back (#places): the Voice sounding on it, nil for a free one,
          # and how the last note to leave it free did so, RAN_OUT where its recording ended by itself,
          # STOPPED where its note was ended, nil where none has, and how many notes have
          # started on it, so a reader of two moments can tell a note keyed between them.
          Place = Data.define(:voice, :ended, :starts)
          RAN_OUT = :ran_out
          STOPPED = :stopped

          # Which part of a note a voice is in. Named where the rule that moves it is
          # ({VBlank::Audio::Envelope}), so this backend and the console's own pass cannot drift apart
          # about when a note is over.
          FALLING = VBlank::Audio::Envelope::FALLING

          # ...and the frame after a note has fallen to nothing, which the console spends mixing
          # the last of the fade (GBA::Mixer::PHASE_DONE) and this backend spends holding the voice
          # so it is given back on the same frame. Which frame a voice comes free on decides which
          # voice the next note gets, so the two have to agree about it.
          DONE = :done

          # Whose a voice is, when it is not a song's.
          GAME = :game

          # The most that ever sounded at once — how much polyphony the run really used.
          attr_reader :peak

          # Every frame's slice of sound, oldest first: as many signed samples as the mix makes a
          # frame, the bytes the cartridge's mixer writes. Empty for a program that mixes no
          # recording, which has no mix.
          attr_reader :slices

          # Every frame's slice as a computer's build mixes it, oldest first. In a program with a
          # recording of sixteen bits (IR::Mixing.full_depth?), the same voices read at sixteen bits
          # and each sum held to what sixteen bits hold; in any other, #slices, which is what such a
          # build mixes then. The console's build mixes #slices whatever the program, from the 8-bit
          # samples it holds.
          def full_depth_slices = @full_depth ? @full_depth_slices : @slices

          # Called with a place and the Voice started on it, as each note or sound starts.
          attr_writer :on_voice_start

          # +log+ is the interpreter's own list of observable audio events, written into rather
          # than owned, so everything a run made a noise about stays in one place and in order.
          def initialize(log:, named_sounds:)
            @named_sounds = named_sounds
            @unmixed = [] # [place, voice, start] of each sound of the game's started since the last mix
            @late = []    # the recordings asked for and not yet started (#start_late)
            @log = log
            @slots = Array.new(Audio::Sound::MIXER_VOICES) # until the clock sets the console's own (#start_clock)
            @levels = LOUDNESS                             # ...and its loudness at each volume
            @chip_voices = [] # a chip voice -> the recording standing in for its note (#start_chip)
            @endings = {}   # a slot -> how its last note left it free (Place#ended)
            @starts = Hash.new(0) # a slot -> how many notes have started on it (Place#starts)
            @samples = {}   # name -> Assets::Sample
            @data = {}      # name -> the recording, as signed samples
            @chip_envelopes = {} # name -> the sound chip's own envelope bytes it was declared with, nil for none
            @tickets = 0    # how many sounds the game has started, for the next ticket
            @peak = 0
            @places_by_entry = {} # log index -> the place that entry starts a recording on
            @rounds = [] # the log indexes of the entries a sound made coming round
            @drops = 0      # plays and notes that found every voice busy and were dropped
            @drops_music = 0 # ...and the most voices songs and effects held at one of those moments
            @slices = []
            @full_depth_slices = []
            @full_data = {}  # name -> the recording at sixteen bits, for a mix at sixteen
            @full_depth = false
            @clock = nil
            @shapes = false
          end

          # What the mix runs at, settled once for the whole program the way the cartridge settles
          # it: the sample clock (its rate, and how many samples it plays a frame), and whether
          # any note in the program has a shape. That second one changes what the mix reads for a
          # note without one: in a program that shapes nothing, its loudness; in one that shapes
          # something, its gain, which is set as the note starts and again whenever the music
          # volume moves (see #rescale_music). Until this is set there is no mix. +voices+ is how
          # many recordings the console sounds together (Console::Description#recordings_at_once):
          # a play past that is dropped rather than stealing one already sounding.
          # +levels+ is how loud the console plays a recording at each volume
          # (Console::Description#mix_levels).
          # +full_depth+ mixes the program a second time at sixteen bits, as a computer's build
          # mixes it (#full_depth_slices).
          def start_clock(clock:, shapes:, voices:, levels:, full_depth: false)
            @clock = clock
            @shapes = shapes
            @slots = Array.new(voices)
            @levels = levels
            @full_depth = full_depth
          end

          # A `sample` declaration was reached. Gathered up front, like a func body, so playing
          # one declared later still works. +node+ is the declaration: its bytes are the recording,
          # a byte a sample, and a recording of sixteen bits has those too. What a mix at sixteen
          # reads of an 8-bit one is worked out when a voice first needs it (#full_data_of).
          def declare(node)
            @samples[node.name] = Assets::Sample.of(node)
            @data[node.name] = node.bytes.unpack("c*")
            @chip_envelopes[node.name] = node.chip_envelope
            @full_data[node.name] = IR::Mixing.full_depth_samples(node) if node.full_samples
          end

          # Recording +name+ as a mix at sixteen bits reads it (IR::Mixing.full_depth_samples).
          def full_data_of(name)
            @full_data[name] ||= @data.fetch(name).map { |level| level << IR::Mixing::FULL_DEPTH_SHIFT }
          end

          def sample_info(name)
            @samples[name] ||
              raise(ProgramError, "play_sample of undefined sample #{name.inspect}")
          end

          # --- what a test reads back ---

          # The place (voice slot) each log entry started a recording on, by the entry's index in the log: a
          # game's sample or a recorded note of a song or a sound effect. A loop reaching its end again is
          # logged too but keyed once, so it has none, and neither has a play or note that found every voice
          # busy. A cartridge that gives each place a voice of its own keys that voice for the entry, so a
          # checked run can hold the key-on register to it. Not part of the log, which every backend holds to
          # the interpreter's.
          def places_by_entry = @places_by_entry.dup

          # The log index of each entry a sound of the game's made coming round.
          def rounds = @rounds.dup

          # The names of the samples sounding right now — one entry per voice, so the same
          # sample played twice shows up twice. Lets a test see that several sounds really
          # overlap in the mix instead of cutting each other off. In the order of the voices,
          # which is the order the console keeps them in: the game's sounds and the music's
          # notes share them, so they come in whatever order they took them.
          def sounding = @slots.compact.map(&:name)

          # WHOSE each of those voices is, in the same order: +:game+, [:song, part] or
          # [effect, part], where a part is counted among the parts that play recordings.
          def owners = @slots.compact.map { |voice| song?(voice) ? [:song, voice.owner] : voice.owner }

          # The level a currently-sounding sample is playing at (its first voice), or nil if it
          # is not playing — so a test can see `play(volume:)` took effect.
          def volume_of(name)
            @slots.compact.find { |v| v.owner == GAME && v.name == name }&.volume
          end

          # What this run could not play: how many plays and notes found every voice busy and were
          # dropped, and how the music and the game were splitting the voices at the worst of
          # them. The same shape the console's own count is read back in
          # (Verifier#sound_drops), so the two backends' answers meet in one equality.
          def drops
            Diagnostics::SoundDrops::Reading.new(dropped: @drops, music_held: @drops_music, voices: @slots.length)
          end

          # --- the game's own sounds ---

          # Start a sample sounding: add a voice to the mix (samples play together, they do not
          # cut each other off), from the top of its recording. One asked to loop reads back to
          # where its recording holds from, or to its start, when it reaches the end; a one-shot
          # falls silent there. It takes the first free voice, as the console does; with none
          # free, the quietest note of a song or an effect that is falling away (see
          # #start_music_note); with none of those either, the new one is dropped.
          #
          # A sound with a shape starts it as it is played, the way a key struck on an instrument
          # sounds at once: its shape moves on once here, and its gain starts at that level. The
          # game plays in its pass, after the shapes have moved for the frame and before the frame's
          # mix, so a sound started at nothing would be mixed once at nothing: an attack of 255,
          # full at once, would be silent for a frame, and a recording shorter than a frame would
          # never be heard. A song's note does the same in its own way: the tune starts it just
          # before the shapes move, so it too has climbed once before it is first mixed.
          def start(node)
            info = sample_info(node.name)
            @log << [:sample, node.name]
            # Which of the game's own sounds this one will be, those not yet started counted.
            blanks = @frames_late&.call(@tickets + @late.size + 1)
            return start_voice(node, info, @log.size - 1) unless blanks&.positive?

            @late << LateStart.new(node: node, info: info, entry: @log.size - 1, blanks: blanks)
          end

          # The voice for the play +node+, whose entry in the log is numbered +entry+.
          private def start_voice(node, info, entry)
            free = @slots.index(nil) || quietest_releasing_slot
            started = @named_sounds.start(:sample, node.name, heard: !free.nil? && node.volume != :mute)
            return record_drop unless free

            voice = game_voice(node, info, node.loop ? (info.loop_length.positive? ? info.loop_length : info.length) : 0)
            step_shape_at_start(voice) if voice.envelope
            @slots[free] = voice
            @unmixed << [free, voice, started]
            @starts[free] += 1
            @on_voice_start&.call(free, voice)
            @places_by_entry[entry] = free
            record_peak_voices
          end

          # A sound the console's sound chip makes (IR::ChipSounds), heard here as its recording on
          # +chip_voice+, the voice of the chip that plays it: a new note there cuts off the last. It
          # takes none of the console's voices for recordings, so #sounding leaves it out, and its
          # note goes into the log as the chip's writes, by the player.
          def start_chip(node, chip_voice)
            @named_sounds.start(:sample, node.name, heard: node.volume != :mute)
            @chip_voices[chip_voice] = game_voice(node, sample_info(node.name), 0)
          end

          def stop_chip(name)
            @chip_voices.map! { |voice| voice unless name.nil? || voice&.name == name }
          end

          private def game_voice(node, info, back)
            frequency = Audio::Music::NOTE_FREQUENCIES.fetch(node.pitch || info.note || :C4)
            Voice.new(name: node.name, owner: GAME, volume: node.volume,
                      ticket: [node.loop ? 1 : 0, @tickets += 1],
                      **recording_fields(node.name, frequency, back,
                                         @levels.fetch(node.volume, @levels[:full]), info.envelope))
          end

          # A sound of the game's whose voice is stopped, or taken by a note, before any of it is
          # mixed makes no sound.
          def mark_unmixed_sounds_unheard
            @unmixed.each { |place, voice, start| start.heard = false unless @slots[place].equal?(voice) }
            @unmixed.clear
          end

          # The first step of a sound's shape, as the game plays it (see #start): the level its
          # attack gives it, and its gain there with no slide.
          def step_shape_at_start(voice)
            voice.level, voice.phase = voice.envelope.step(voice.level, voice.phase)
            voice.gain = VBlank::Audio::Envelope.whole_gain(voice.loudness, voice.level)
            voice.ramp = 0
          end

          # A voice at the top of recording +name+, read at +frequency+, going +back+ at its end,
          # at +loudness+ out of 512 and shaped by +envelope+. One with a shape starts at nothing and
          # climbs, its gain at nothing until the shape's first frame sets it; one without carries
          # no shape at all and sounds flat out from its first sample.
          def recording_fields(name, frequency, back, loudness, envelope)
            shape = envelope && !envelope.plain? ? envelope : nil
            { envelope: shape, level: shape ? 0 : VBlank::Audio::Envelope::FULL,
              phase: VBlank::Audio::Envelope::CLIMBING,
              data: @data.fetch(name), full_data: (full_data_of(name) if @full_depth), position: 0, fraction: 0, back: back,
              step: IR::Mixing.step(@samples.fetch(name), frequency, @clock.rate),
              loudness: loudness, gain: shape ? 0 : loudness << LOUDNESS_TO_GAIN, ramp: 0 }
          end

          # Stop a sample: drop its voices from the mix (or every voice of the game's, if no
          # name is given). A note the music is playing is the music's to stop.
          def stop(name)
            @slots.each_index { |slot| free_slot(slot, STOPPED) if @slots[slot]&.owner == GAME && (name.nil? || @slots[slot].name == name) }
            @late.reject! { |late| name.nil? || late.node.name == name }
            @log << [:stop_sample]
          end

          # A recording asked for from now on takes a voice only once as many blanks have gone by as
          # the block gives, nil or nought for none, told which of the game's own sounds it is: one
          # for the first the game started (Reference#start_recordings_late).
          def start_late(&frames) = @frames_late = frames

          # One blank fewer for each recording not yet started, and each with none left started.
          def count_down_late_starts
            return if @late.empty?

            @late.each { |late| late.blanks -= 1 }
            due, @late = @late.partition { |late| late.blanks.zero? }
            due.each { |late| start_voice(late.node, late.info, late.entry) }
          end

          # One frame's slice of sound (see the class's own note for what each step is): every
          # sounding voice read for a frame's worth of samples, summed, and each sum held to a
          # byte. A voice that reaches the end of its recording with nowhere to read back to
          # gives its voice back there; a game's sound that reads back logs it, so a loop shows
          # up in the audio log each time round.
          #
          # In a program mixed at sixteen bits too, each voice adds its sample at sixteen bits into
          # a second running total as it goes, by the same arithmetic, and each of those totals is
          # held to -32768 to 32767 (#full_depth_slices).
          def mix
            return unless @clock

            mark_unmixed_sounds_unheard
            totals = Array.new(@clock.samples_a_frame, 0)
            full_totals = (Array.new(@clock.samples_a_frame, 0) if @full_depth)
            @slots.each_with_index do |voice, slot|
              free_slot(slot, RAN_OUT) if voice && !mix_voice(voice, totals, full_totals)
            end
            @chip_voices.map! { |voice| voice if voice && mix_voice(voice, totals, full_totals) }
            @slices << totals.map { |total| total.clamp(-128, 127) }
            @full_depth_slices << full_totals.map { |total| total.clamp(-32_768, 32_767) } if full_totals
          end

          # One voice's frame into +totals+, and at sixteen bits into +full_totals+ when it is
          # given. False when its recording ran out partway and it stopped, which is the rest of
          # the frame left out of the totals.
          def mix_voice(voice, totals, full_totals)
            data = voice.data
            full_data = voice.full_data
            whole = voice.step >> STEP_SHIFT
            part = voice.step & ((1 << STEP_SHIFT) - 1)
            gain = @shapes ? voice.gain : voice.loudness << LOUDNESS_TO_GAIN
            totals.each_index do |at|
              totals[at] += (gain * data[voice.position]) >> (VOL_SHIFT + GAIN_FRACTION)
              full_totals[at] += (gain * full_data[voice.position]) >> (VOL_SHIFT + GAIN_FRACTION) if full_totals
              gain += voice.ramp
              voice.fraction += part
              voice.position += whole + (voice.fraction >> STEP_SHIFT)
              voice.fraction &= (1 << STEP_SHIFT) - 1
              next if voice.position < data.length
              return false if voice.back.zero?

              # As many times as it takes to be inside the recording again, as the cartridge
              # does. Once is all a step ever needs unless it is longer than the stretch a
              # recording holds over — a short hold, read high.
              voice.position -= voice.back while voice.position >= data.length
              if voice.owner == GAME
                @rounds << @log.size
                @log << [:sample, voice.name]
              end
            end
            voice.gain = gain
            true
          end

          # --- the voices the recorded parts of songs and sound effects borrow ---

          # Which voice a note of a song or a sound effect gets, by the rule the console's player
          # keeps (GBA::Mixer#emit_take_music_voice_routine). In order:
          #
          #   1. the part's own voice, if it is still sounding a note with no shape;
          #   2. the first free one;
          #   3. the quietest note falling away, whoever's it is;
          #   4. the voice of the lowest-ranked sound ranked below this note — the game's own sounds
          #      first, since they rank below every song and effect, and of those the one playing
          #      longest, a one-shot before a loop. That sound is cut short.
          #
          # With none of those the note is not played, and this answers nil. That is the part of
          # the rule a song on its own never reaches, having fewer recorded parts than there are
          # voices; it is a sound effect ranked above the song, or the song above an effect, that
          # can fill them. Another part of the same song or effect has the same rank, so is never
          # taken.
          #
          # A part's sounding note with a shape is not taken over: its note ends here, and it falls
          # away on its own voice while the new note takes another. Taking it over would stop the
          # old wave dead, which is the click the shape is there to remove.
          #
          # A part whose Score +cuts+ its own notes (Audio::Score's +cuts_own_notes+) takes its own voice
          # whatever it holds, a note with a shape or one falling away, as a cartridge's own sound driver
          # keys each note of a part on one voice: the note before stops where it is.
          #
          # +owner+ is the part (a song's lane number, or [effect, lane]) and +rank+ the rank of its
          # song or effect. +name+ is the recording and +frequency+ the note, which is how fast it
          # is read: a higher note reads it faster, so it runs out sooner — unless the recording
          # HOLDS, and then a note reads round its hold point for as long as it lasts. +loudness+
          # is out of 512. +envelope+ is the shape this note was asked for — the note's own, or its
          # part's. A note that asks for none takes whatever the recording itself was declared
          # with. +chip_envelope+, +fade_out+ and +pan+ go with the note (Voice): the chip's bytes +envelope+ was
          # given as, where it was, and the recording's own with the recording's own shape.
          def start_music_note(owner:, rank:, name:, frequency:, loudness:, envelope:, cuts: false, chip_envelope: nil, fade_out: nil, pan: nil)
            info = @samples[name] ||
                   raise(ProgramError, "a part plays #{name.inspect}, which is not declared")
            own = cuts ? owned_slot(owner) : sounding_slot(owner)
            own = nil if own && !cuts && start_release!(@slots[own])
            slot = own || @slots.index(nil) || quietest_releasing_slot || lowest_ranked_slot_below(rank) or return record_drop
            # Must: the player logs the note straight after this call, with nothing logged between, so the
            # note's entry is the next one. A log entry made between the two would put this place on it.
            @places_by_entry[@log.size] = slot
            @starts[slot] += 1
            @slots[slot] = Voice.new(name: name, owner: owner, rank: rank, fade_out: fade_out, pan: pan,
                                     chip_envelope: envelope ? chip_envelope : @chip_envelopes[name],
                                     **recording_fields(name, frequency, info.loop_length, loudness,
                                                        envelope || info.envelope))
            @on_voice_start&.call(slot, @slots[slot])
            @slots[slot] # what the player reads as the note having started
          end

          # A note that glides: the voice sounding +owner+'s note, if it still has one, reads on from
          # where it has got to at +frequency+, and plays at +loudness+ from here where the glide
          # names its own volume, set as the music volume sets one (#rescale_music); with nil it keeps
          # the loudness it had, and with +pan+ nil it stays where it sat. Its shape goes on as it was. True
          # when the part had a note sounding.
          def glide_music_note(owner, frequency, loudness = nil, pan = nil)
            slot = sounding_slot(owner) or return false
            voice = @slots[slot]
            voice.step = IR::Mixing.step(@samples.fetch(voice.name), frequency, @clock.rate)
            voice.pan = pan if pan
            rescale_music(owner, loudness) if loudness
            true
          end

          # The music volume has moved: the voice sounding +owner+'s note, if it still has one,
          # plays it at +loudness+ from now on. A note falling away is an earlier one, and is
          # left alone. True when the part had a note sounding to rescale.
          #
          # What the mix reads is the loudness itself in a program that shapes no note, so there
          # the note is heard at the new loudness from the next frame. In one that shapes a note,
          # the mix reads a gain the shape works out once a frame — and a note with no shape has
          # no shape to work it out, so its gain is set here, as it was when the note started.
          def rescale_music(owner, loudness)
            slot = sounding_slot(owner) or return false
            voice = @slots[slot]
            voice.loudness = loudness
            voice.gain = loudness << LOUDNESS_TO_GAIN unless voice.envelope
            true
          end

          # A part rests: its voice, if it still has one, goes quiet and is free for anybody. True
          # when it had one.
          #
          # A shaped note is not silenced here, only told to start falling — it goes on sounding,
          # more quietly each frame, until there is none of it left (see #step_envelopes). That
          # is the whole difference between a note that ends and a note that clicks.
          def release_music(owner)
            slot = sounding_slot(owner)
            return false unless slot

            free_slot(slot, STOPPED) unless start_release!(@slots[slot])
            true
          end

          # Every voice the song holds is let go — what changing tune, or stopping, does. The ones
          # with a shape fall away rather than stopping, same as a part's own rest, and the ones
          # already falling carry on as they were. A sound effect's voices are the effect's.
          def release_all_music
            @slots.each_with_index do |voice, slot|
              free_slot(slot, STOPPED) unless voice.nil? || !song?(voice) || releasing?(voice) || start_release!(voice)
            end
          end

          # The voice sounding a part's note now — not one of its earlier notes falling away.
          def sounding_slot(owner) = @slots.index { |v| v && v.owner == owner && !releasing?(v) }

          # ...or, where it has none, one of its notes falling away.
          def owned_slot(owner) = sounding_slot(owner) || @slots.index { |v| v&.owner == owner }

          # A note of the song's, rather than the game's or a sound effect's.
          def song?(voice) = voice.owner.is_a?(Integer)

          # A note of a song or an effect that has ended and is falling away, or has just finished
          # falling.
          def releasing?(voice) = voice.owner != GAME && [FALLING, DONE].include?(voice.phase)

          # The quietest of a song's notes falling away — the first thing to give way when a voice
          # is wanted and none is free, since it is on its way out already, and cutting the
          # quietest short is the smallest jump. The first of them, when two are as quiet, which is
          # the one the console's walk over its voices keeps.
          def quietest_releasing_slot
            @slots.each_index.select { |i| @slots[i] && releasing?(@slots[i]) }.min_by { |i| @slots[i].level }
          end

          # The lowest-ranked sound ranked below +rank+ — the game's own first, the one playing
          # longest of those, and then the lowest-ranked note of a song or an effect. The first of
          # them in the order of the voices, when two rank the same, which is the one the console's
          # walk over its voices keeps.
          def lowest_ranked_slot_below(rank)
            ranked = @slots.each_index.select { |i| rank_of(@slots[i]) < rank }
            ranked.min_by { |i| [rank_of(@slots[i]), @slots[i].ticket || [0, 0]] }
          end

          # The game's own sounds rank below every song and effect, whose ranks start at 0.
          def rank_of(voice) = voice.rank || -1

          # Tell a voice its note has ended. True when it has a shape to fall through, so the
          # caller keeps it; false when it has none and simply stops.
          def start_release!(voice)
            return false unless voice.envelope

            voice.phase = FALLING
            true
          end

          # One frame of every sounding note's shape — the counterpart of the pass the console
          # runs between the tune's frame and the mix (GBA::Mixer#emit_envelope_step). The rule
          # itself is neither backend's: it is {VBlank::Audio::Envelope}#step, so the two cannot differ
          # about how fast a note fades. A note that has fallen to nothing is over, and its voice
          # goes back on the frame after — the frame the console spends mixing the last of it.
          #
          # Then where the note's gain should be by the end of the frame, and the slide there
          # (see #slide_gain).
          def step_envelopes
            @slots.each_with_index do |voice, slot|
              next unless voice&.envelope
              next free_slot(slot, STOPPED) if voice.phase == DONE

              first = voice.phase == VBlank::Audio::Envelope::CLIMBING && voice.level.zero?
              voice.level, voice.phase = voice.envelope.step(voice.level, voice.phase)
              voice.phase = DONE if voice.level.zero? && voice.phase == FALLING
              slide_gain(voice, first)
            end
          end

          # The gain a shaped note ends the frame at, and the slide to it, one step a sample.
          #
          # The end is the loudness asked for, scaled by the level: a level is a byte and the
          # scale out of 256, so the level's own top bit is added back in, making a full 255 count
          # as 256. The product is a whole number of 256ths, the rest dropped — the loudness's
          # own half a 256th included — which is how a cartridge's own sound engine works a
          # channel's loudness out once a frame, (level x (right + left)) >> 9: so a quiet note
          # falls silent on the frame its whole loudness reaches nothing, while its level is still
          # above it, where a fraction kept would go on adding a step below nothing on every
          # sample below the middle until the level ran out. Below half a level the two are the
          # same sum. Above it they part by the top bit added back: a note held at full is the
          # loudness asked for, where the engine's comes out a step under it, so every game's full
          # notes stay as loud as they were asked. A note's first frame does not slide, it
          # starts there: a recording starts from its own beginning, so there is nothing before
          # it to be smooth with.
          #
          # The slide is the distance shared out over the frame's samples, as a multiply by the
          # share one sample gets (worked out once, as the cartridge is built), with the distance
          # shifted down before it and the product after so that it fits in 32 bits. Shared out in
          # whole steps, it lands off where it was going, so each frame's slide starts from the
          # gain rounded to the nearest whole loudness — and a note at nothing is at nothing, not
          # a little below it.
          def slide_gain(voice, first)
            target = VBlank::Audio::Envelope.whole_gain(voice.loudness, voice.level)
            voice.gain = first ? target : IR::Mixing.nearest_whole_gain(voice.gain)
            share = IR::Mixing.slide_share(@clock.samples_a_frame)
            voice.ramp = (((target - voice.gain) >> RAMP_SPLIT) * share) >> RAMP_SPLIT
          end

          # How loud a sounding voice is right now, out of {VBlank::Audio::Envelope}::FULL — its first
          # voice, or nil when it is not sounding at all. What a test reads to see a note fall
          # away instead of stopping.
          def level_of(name)
            @slots.compact.find { |v| v.name == name }&.level
          end

          # How loud each sounding voice plays, out of 512, in the order of #sounding: the loudness its play
          # or note asked for, as the music volume has moved it since (#rescale_music). Its shape's level
          # (#level_of) scales it further, frame by frame.
          def loudness_by_voice = @slots.compact.map(&:loudness)

          # Every voice of the mix, in order, as it is now (Place, a copy of the Voice sounding on it).
          def places
            @slots.each_with_index.map { |voice, slot| Place.new(voice: voice&.dup, ended: @endings[slot], starts: @starts[slot]) }
          end

          # Note how much polyphony is in use. Called wherever a voice is taken, by the game or
          # by a song, so the peak is the true one.
          def record_peak_voices = @peak = [@peak, @slots.count(&:itself)].max

          # Written beside what calls them, for reading in order, and nobody else's to call.
          private :recording_fields, :mix_voice, :slide_gain

          private

          # The voice in +slot+ is free, its note having +ended+ (Place).
          def free_slot(slot, ended)
            @slots[slot] = nil
            @endings[slot] = ended
          end

          # A sound was just lost — every voice was busy, so this play, or this note of a song or
          # an effect, is dropped rather than cutting off one it may not. Counted here so a test
          # can hold the interpreter's answer against the console's, which is measured the same
          # way (see {SoundDrops}, and GBA::Mixer#emit_count_dropped_sound for the console's half). A drop
          # means every voice was sounding, so the only thing worth writing down is how the music
          # and the game were splitting them.
          def record_drop
            @drops += 1
            @drops_music = [@drops_music, @slots.compact.count { |v| v.owner != GAME }].max
            nil
          end
        end
      end
    end
  end
end
