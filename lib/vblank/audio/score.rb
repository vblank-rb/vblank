# frozen_string_literal: true

module VBlank
  module Audio
    # A piece of music as data — for a game whose music already exists as numbers rather than as
    # something to write out by hand: decoded out of another game's cartridge, read from a file,
    # made up by a program. A `song do ... end` block is for writing a tune; a Score is for handing
    # one over. `songs :music, [score, ...]` takes a list of them and plays them by number.
    #
    #   note = VBlank::Audio::Score::Note
    #   melody = VBlank::Audio::Score::Part.new(plays: :flute, notes: [
    #     note.new(at: 0,  key: 72, length: 22),   # key 72 is the C above middle C
    #     note.new(at: 24, key: 76, length: 22),
    #   ])
    #   VBlank::Audio::Score.new(parts: [melody], tempo: 150)
    #
    # Time is counted in ticks, the way sequenced music is stored everywhere: a beat is
    # +ticks_per_beat+ of them, and the tempo is how many beats a minute. The framework turns
    # ticks into frames once, when the game is built — so a decoder hands over what its format
    # holds and never does the sum. The tempo can change as the song goes:
    # `tempo: [[0, 120], [960, 140]]` is 120 from the start and 140 from tick 960.
    #
    # A part is one line of music: a note at a time, each lasting until the next one starts or
    # its own +length+ runs out. It plays the square wave, or the recording its +plays:+ names.
    #
    # A note has a +key+ — a MIDI note number (60 is middle C) or a note name like :C4 — or no
    # key at all, which is a rest. It can also name its own +instrument+ and +volume+, for music
    # that changes instrument or loudness from one note to the next. What a part cannot do is
    # change from a square wave to a recording halfway through: it plays one or the other. A note
    # on the noise voice can give `hz:` instead of a key, for a hiss faster than any key reaches.
    #
    # A song with an introduction sets where its loop starts: `loop_from: 384` plays the first 384
    # ticks once, then everything from there to the end over and over. Without it, the whole song
    # repeats.
    #
    # A song that ends sets `plays_once: true`: at its end its parts go quiet and it is not heard
    # again until the game stops the music and names it, or names another song first. Music
    # decoded off a cartridge knows which kind each song is, since a track there ends either with
    # a mark that sends it back or with one that stops it. A sound effect plays once whatever
    # this sets.
    #
    # PRIORITY decides who sounds when a sound effect and the song, or two sound effects, want
    # the same one of the console's voices at once: the higher number takes it (see
    # IR::Tunes.song_rank). A cartridge's own sound engine carries one on every sequence, so a decoder
    # hands it straight over.
    #
    # A group sets which sound effects cut each other off: effects with the same +group+ play one at
    # a time, the way a character has one voice. Asked for while another of its group sounds, an
    # effect of at least that priority stops it and starts; one of lower priority is not played. A
    # cartridge's engine plays each effect on one of a few players, and the player is the group.
    #
    # Low notes the original played the same way. The square-wave voice cannot go below 64 Hz, just
    # under C2, and plays a lower note at 64 Hz; the build warns about such a note, because in music
    # written by hand it is a mistake. A cartridge's own sound engine does the same before the
    # console sees the note, so music decoded off one plays exactly what the original did, and
    # `low_notes_intended: true` marks that: the warning is left out for this Score alone. The sound
    # does not change — the note is played at the bottom either way.
    #
    # A sound effect that keeps its voices. A rest or a note at volume 0 gives its voice to the song
    # at once. `keeps_voices: true` on an effect's Score holds each voice it has taken through such a
    # silence until the effect ends, the way a cartridge's own sound engine can, so a song note
    # falling in that silence is lost. It means nothing for a song.
    #
    # A sound effect on a timer. A cartridge's own sound engine often counts an effect's ticks on a
    # timer of its sound chip's, not in frames, so a tick that is not a whole number of frames falls
    # part way through one, and the frames between its notes are not all alike. `on_timer: true` on
    # an effect's Score plays it that way: its ticks are a timer's, at the rate its tempo and
    # +ticks_per_beat+ set, running from power-on. The effect starts at once on the frame after it is
    # asked for, as a sound driver strikes an effect's first note the moment it is told, and each
    # later note sounds on the frame its tick of the timer falls in, counted from there; a timer
    # faster than the frames gives a frame several ticks (IR::Tunes, "Several ticks in one frame").
    # The timer runs at one rate, and a game's effects are all on it or none is
    # (Builder#sound_effects), since a cartridge's engine has the one timer.
    #
    # A part's next recorded note on the voice of the one before. A recorded note with a shape
    # normally falls away on its own voice while the part's next note takes another, so the two
    # overlap and no wave stops dead. A cartridge's own sound driver keys each note of a part on the
    # same voice, which cuts the note before it short. `cuts_own_notes: true` on an effect's Score does
    # the same: each recorded note of a part takes the voice of the part's note before it, sounding or
    # falling away, so its notes never overlap (Reference::Mixer#start_music_note). A game's effects
    # all cut their notes or none does (Builder#sound_effects); a song's Score refuses it.
    #
    # A note's end as a quick fade. A cartridge's sound driver often ends a note by switching its
    # voice to a short fall of a set length, a few milliseconds, rather than letting it go into the
    # voice's own release. `note_fade_out: 0.004` on a Score says each of its notes falls to silence
    # that many seconds after it ends, at most a frame: the players move a note's level once a frame,
    # so every one but a console that falls inside the frame takes the frame after the note's end,
    # with no release of its own (#parts_without_release); a shape the recording was declared with keeps its
    # release, so give the shape on the part or the note. A Super Nintendo note shaped by the chip's own
    # bytes falls at the chip's nearest linear rate.
    #
    # A loop that keeps its fraction of a frame. A tune's loop is seldom a whole number of frames, and
    # laid out in whole frames each time round would lose the fraction, so a long tune comes in earlier
    # every time. `exact_loop: true` puts time round n on the start of the loop plus n times its exact
    # length in frames, rounded once, and each note of it is struck on the frame its own exact time rounds to in that time
    # round, so a note keeps its time as well as the round. Of two notes of the loop less than a frame apart, only
    # the later is kept. A loop that is a whole number of frames builds as without it. Only
    # the interpreter and the Sega Genesis (as a cartridge, or built as C, JavaScript or Ruby) play it; any other
    # console refuses a game that sets it, for
    # a loop with a fraction (IR::Guardrails, ExactLoopNotMadeYet).
    #
    # A song that sound effects take voices from. `effects_take_voices: true` on a song's Score means a voice
    # a sound effect has sounded on stays silent for the song, though its other parts and its timing go on,
    # until a song starts again. It is set for every song by the sound driver
    # (SoundDriver's +effects_take_voices_from_song+), which is where a game names it. Only the interpreter
    # and the Sega Genesis (as a cartridge, or built as C, JavaScript or Ruby) play it (IR::Guardrails,
    # EffectsTakeVoicesNotMadeYet).
    #
    # The tempo count on a driver's interrupt. A driver's tempo count, which a tick falls out of as it comes
    # round (`interrupts_per_second:`), runs from power-on and no effect moves it, so which interrupt each
    # tick lands on depends on where it stands. Many a driver sets it again when a song starts:
    # `tick_count_at_song_start:` is the share of a tick it is set to, from 0 up to 1 (a byte of $FF is
    # 255/256r), and it is counted at that same share each interrupt until it next comes round, the tempo
    # such a driver sets beside it, so a song's first tick comes at once. From that tick on it counts at
    # the tempo again. Many a driver also runs its effects off the music's own tempo count:
    # `on_tune_tempo: true` counts them at the tempo of the song playing (its ticks a second over the
    # interrupt's, Audio::Score's tempo and +ticks_per_beat+ for a song), and not at all while none plays.
    # A port reads both from the driver it is made from (IR::Tunes.effect_count_at_song_start).
    #
    # The interrupt a sound driver counts its tempo on. Many a cartridge's sound driver runs on an
    # interrupt of its own, a fixed number of times a second, and adds its tempo up on each one: a tick
    # falls on the interrupt where the sum comes round, so every note it strikes lands on that
    # interrupt's grid. `interrupts_per_second:` beside `on_timer: true` says how often the original's
    # comes, a number a port reads from its driver (a timer's rate, or its divider worked out): the
    # effect's ticks then fall only on that grid, its first note on the first interrupt of the frame it
    # starts on, and its next note on a tick at a later interrupt, never the one it started on. It is
    # no lower than the tick rate, since the tempo is counted on it: at the same rate every interrupt
    # is a tick. Every effect of a game names the same one or none (IR::Tunes.effect_tempo_step).
    #
    # A song whose length is in the player's data pack. A port reading its original's songs as the
    # game starts gives `length:` and `loop_from:` as numbers of the pack (`pack[:song].number(0)`,
    # Builder::PackScores), which no build can read until the player's copy is unpacked. +longest+
    # is then the most ticks the song can last, the one number such a build must know: it holds room
    # for that many. Any other Score leaves it out, and one that gives it plays as without it. A
    # `loop_from:` of the pack with every bit set is no loop (IR::StartFile.no_loop?): the song
    # plays once, as with `plays_once: true`.
    Score = Data.define(:parts, :tempo, :ticks_per_beat, :length, :loop_from, :plays_once, :priority, :group,
                        :low_notes_intended, :keeps_voices, :longest, :on_timer, :interrupts_per_second,
                        :cuts_own_notes, :note_fade_out, :tick_count_at_song_start, :on_tune_tempo, :exact_loop,
                        :effects_take_voices)

    class Score
      # Frames a second, the rate the music is played at — the same round figure a song block's
      # note lengths are worked out from, so the two agree about how long a beat is.
      FRAME_RATE = 60

      # The highest priority there is. A byte, which is what a cartridge carries.
      MOST_PRIORITY = 255

      # +length+ is where the song comes round again, in ticks. Left out, it is where the last
      # note ends — and a note with no length of its own counts as a beat long for that, since
      # it lasts until the next note and the last one has none after it. +loop_from+ is the tick
      # it comes round to; left out, that is its start. A song that +plays_once+ does not come
      # round, and +length+ is where it ends.
      def initialize(parts:, tempo: 120, ticks_per_beat: 24, length: nil, loop_from: nil, plays_once: false,
                     priority: 0, group: nil, low_notes_intended: false, keeps_voices: false, longest: nil,
                     on_timer: false, interrupts_per_second: nil, cuts_own_notes: false,
                     note_fade_out: nil, tick_count_at_song_start: nil, on_tune_tempo: false, exact_loop: false,
                     effects_take_voices: false)
        super
      end

      # The tempo a Score's ticks are turned into frames by when the game is built, laid out +frame_rate+
      # frames a second: its own at FRAME_RATE, or for one `on_timer:`, one tick a frame (FRAME_RATE ticks
      # a second), since its ticks are counted on the timer as it plays (IR::Tunes.effect_clock_step). A
      # song on a sound driver's own interrupt is laid out at the frames a second of the driver's clock
      # holds (IR::Tunes.driver_song_frame_rate): its tempo is moved by as much, and Timing, which counts
      # FRAME_RATE frames a second, puts each tick on the frame that clock gives.
      def frame_timing(frame_rate = FRAME_RATE)
        return with(tempo: FRAME_RATE * 60, ticks_per_beat: 1) if on_timer
        return self if frame_rate == FRAME_RATE

        scale = Rational(FRAME_RATE) / frame_rate
        with(tempo: tempo.is_a?(Array) ? tempo.map { |at, bpm| [at, bpm * scale] } : tempo * scale)
      end

      # How many times a second the Score ticks at its tempo, or nil for one whose tempo changes: what a song
      # counts a driver's effects at, `on_tune_tempo:` (IR::Tunes.tune_tempo_step).
      def tick_rate = (Rational(tempo) * ticks_per_beat / 60 unless tempo.is_a?(Array))

      # How many times a second the timer of a Score `on_timer:` ticks, or nil for one that is not.
      def timer_rate
        return unless on_timer

        Rational(tempo.is_a?(Array) ? tempo.first.last : tempo) * ticks_per_beat / 60
      end

      # The parts, with +note_fade_out+, with no release in the shape each note or part gives, since the
      # note falls away within a frame of its end. A shape a recording was declared with keeps its
      # release. A chip's own bytes (SNESEnvelope) are already played elsewhere with none, and fade on
      # their console as the setting says (IR::Backends::SNES::Runtime::Recordings, "fading out").
      def parts_without_release
        return parts unless note_fade_out

        parts.map do |part|
          part.with(envelope: Score.without_release(part.envelope, "a part"),
                    notes: part.notes.map { |note| note.with(envelope: Score.without_release(note.envelope, "a note")) })
        end
      end

      # +envelope+ as written, with a release of nought; nil and a chip's own bytes as they are.
      def self.without_release(envelope, where)
        return envelope if envelope.nil? || envelope.is_a?(SNESEnvelope)

        Envelope.of(envelope, where).with(release: 0)
      end

      # The score as the plain data every backend replays: each part's events as [frame,
      # frequency in Hz, instrument, volume] — a frequency of 0 a rest, and a nil instrument or
      # volume meaning the part's own — the song's length in frames, its priority and group, and
      # the frame it loops from when it has an introduction. Its frames are laid out +frame_rate+ a
      # second (#frame_timing).
      def to_song(frame_rate: FRAME_RATE)
        Checks.score!(self)
        frames = Timing.new(frame_timing(frame_rate))
        ticks = length || (parts_loop_on_their_own? ? parts.map(&:length).max : last_tick)
        total = [frames.at(ticks), 1].max
        loop_start = exact_loop && !plays_once && !parts_loop_on_their_own? ? frames.exactly_at(loop_from || 0) : nil
        song = { voices: parts_without_release.each_with_index.map { |part, n| part.to_voice(frames, total, "Part #{n} of a Score", loop_start: loop_start, exact: exact_loop) },
                 total_frames: total,
                 priority: priority, group: group, low_notes_intended: low_notes_intended,
                 plays_once: plays_once, keeps_voices: keeps_voices }
        song[:timer_rate] = timer_rate if on_timer
        song[:interrupt_rate] = Rational(interrupts_per_second) if interrupts_per_second
        song[:cuts_own_notes] = true if cuts_own_notes
        song[:note_fade_out] = Rational(note_fade_out) if note_fade_out
        song[:tick_count_at_song_start] = Rational(tick_count_at_song_start) if tick_count_at_song_start
        song[:on_tune_tempo] = true if on_tune_tempo
        song[:effects_take_voices] = true if effects_take_voices
        song[:tick_rate] = tick_rate if tick_rate
        song.merge!(exact_loop_of(frames, ticks)) if exact_loop && !plays_once && !parts_loop_on_their_own?
        return song if parts_loop_on_their_own? || !loop_from

        Checks.loop_from!(loop_from, ticks) { frames.at(loop_from) < total }
        song.merge(loop_frame: frames.at(loop_from))
      end

      # Whether the parts come round each on its own (Part's `length:`), and so the song does not as a whole.
      def parts_loop_on_their_own? = parts.any?(&:loops_on_its_own?)

      # Where the loop starts and how long it is, as exact frames (not rounded), for a Score with
      # `exact_loop: true`: what a player needs to put each later time round on the start of the loop plus
      # n times its length, rounded once (IR::Tunes.exact_loop).
      private def exact_loop_of(frames, ticks)
        from = frames.exactly_at(loop_from || 0)
        { loop_start: from, loop_length: frames.exactly_at(ticks) - from }
      end

      # Whether the song can come round to +tick+: one before its end, counted in ticks and in the
      # frames they fall on, as #to_song asks of `loop_from:`. Builder::PackScores asks it of a loop
      # point read from the pack, which it holds rather than refuses.
      def comes_round_to?(tick, frame_rate: FRAME_RATE)
        frames = Timing.new(frame_timing(frame_rate))
        ticks = length || last_tick
        tick < ticks && frames.at(tick) < [frames.at(ticks), 1].max
      end

      private def last_tick
        parts.flat_map(&:notes).map { |note| note.at + (note.length || ticks_per_beat) }.max || 0
      end

      Part = Data.define(:notes, :plays, :volume, :duty, :decay, :swell, :metallic, :envelope, :slide_up,
                         :slide_down, :vibrato, :pan, :transpose, :pitch_offset, :length, :loop_from)

      class Part
        # +decay+ is how fast each note fades out, and +swell+ how fast it swells in, as a `song`
        # block's part sets them (Music::VoiceContext#decay): a speed, or the step itself, 0 to 7.
        # A part on the noise voice (`plays: :noise`) that sets nothing rings out :fast; a square
        # part that sets nothing holds each note until the next. +metallic+ is the noise voice's
        # alone: whether a hit rattles or thuds.
        #
        # +slide_up+ and +slide_down+ are how each note slides its pitch, as a song block's part
        # sets them (Music::VoiceContext#slide_up), and only the song's first square part can.
        # +vibrato+ is how each note wobbles its pitch, :none or { depth:, speed:, after: } with the
        # wait in frames (Audio::Vibrato.said), and the square parts and the wave part can. +pan+ is
        # where each note sits between the speakers, :left, :right, :center or a shade from -1.0 to
        # 1.0 (Audio::Pan.said), and any part can. +duty+ is a square part's shape, or a list of two
        # or four that each note steps through a frame at a time (Audio::Duty.said). +transpose+
        # moves every note by whole semitones and +pitch_offset+ by the voice's own pitch steps after
        # that (Audio::PitchShift); any part can be transposed, and a square part or the wave part
        # offset.
        #
        # +envelope+ shapes how each of this part's notes starts and ends — read only by a part
        # that plays a recording, since the console's own voices shape their own. A part that sets
        # nothing takes whatever the instrument it plays was declared with. It is a Hash of times,
        # an Envelope, or the Super Nintendo sound chip's own bytes (an SNESEnvelope): that
        # console's build writes the bytes to the note's voice, and every other build plays the
        # nearest Envelope, so one instrument serves every shape a game plays it with.
        #
        # A part that loops on its own. A cartridge's sound driver often loops each part of a tune by
        # itself, every part at its own length, where a Score's parts all come round together at the
        # song's length. `length: 3072` is the tick this part comes round at, and `loop_from: 384` the
        # tick it comes round to (0 when left out). The part then plays on its own clock from the first
        # frame of the song, whatever the other parts do, and a tune of parts of different lengths is not
        # played out until their loops line up, which can be thousands of ticks. A song's parts all loop on
        # their own or none does, and then the Score itself has no `length:`, `loop_from:` or
        # `plays_once:`, since nothing of it comes round as a whole. Only the interpreter and the Sega
        # Genesis (as a cartridge, or built as C, JavaScript or Ruby) play it; any other console refuses a
        # game that sets it (IR::Guardrails, PartLoopNotMadeYet).
        def initialize(notes:, plays: nil, volume: 12, duty: :half, decay: nil, swell: nil, metallic: false,
                       envelope: nil, slide_up: nil, slide_down: nil, vibrato: nil, pan: nil, transpose: nil,
                       pitch_offset: nil, length: nil, loop_from: nil)
          super
        end

        # Whether this part comes round on its own (`length:`).
        def loops_on_its_own? = !length.nil?

        # This part as the resolved data the IR carries. Which of the console's voices it plays on
        # is worked out by the same reader a `song` block's parts use, so the two ways a song
        # reaches the IR cannot disagree about it (see Music::Part.playing). A drum's `decay` is its
        # +decay+, as it always was; only a swell is a fade of its own there. +who+ names the part
        # in a friendly error, as the start of a sentence; what its voice cannot do is refused by
        # the part it makes (Music::Part#initialize).
        def to_voice(frames, total, who, loop_start: nil, exact: false)
          drum = plays == :noise
          one, duties = Duty.of_part(duty, where: who)
          own_loop = own_loop_in(frames, exact: exact)
          loop_start = loop_start_in(frames) if own_loop&.exact
          events, places = Events.for_part_placed(self, frames, own_loop ? own_loop.end_frame : total, who, loop_start)
          Music::Part.playing(plays, who: who, events: events, places: places, duty: one, duties: duties,
                                     shift: PitchShift.said(transpose: transpose, pitch_offset: pitch_offset, where: who),
                                     volume: volume, decay: (drum && decay) || :fast, metallic: metallic,
                                     envelope: SNESEnvelope.nearest_shape(envelope, "a part"),
                                     chip_envelope: SNESEnvelope.chip_envelope_of(envelope),
                                     fade: NoteFade.for_part(NoteFade.said(decay: decay, swell: swell, where: who),
                                                             drum: drum),
                                     slide: PitchSlide.said(up: slide_up, down: slide_down, where: who),
                                     vibrato: Vibrato.said(vibrato, where: who), pan: Pan.said(pan, where: who),
                                     own_loop: own_loop)
        end

        # The frames this part comes round at and to (Music::PartLoop), or nil for a part with no loop of its own.
        def own_loop_in(frames, exact: false)
          return unless loops_on_its_own?

          Music::PartLoop.new(end_frame: frames.at(length), from_frame: frames.at(loop_from || 0), exact: (exact_loop_in(frames) if exact))
        end

        # Where this part's loop starts, in exact frames.
        def loop_start_in(frames) = frames.exactly_at(loop_from || 0)

        private def exact_loop_in(frames)
          start = loop_start_in(frames)
          IR::Tunes.exact_loop_between(frames.exactly_at(length) - start, start, frames.at(loop_from || 0))
        end
      end

      # A note of a Score. +volume+ (0-15) is its loudness instead of its part's, +decay+ or
      # +swell+ how it fades out or swells in instead of how its part's notes do, and +slide_up+ or
      # +slide_down+ how it slides its pitch, +vibrato+ how it wobbles, +pan+ the speaker it plays
      # from, and +duty+ its shape or the shapes it steps through (see Part).
      Note = Data.define(:at, :key, :length, :instrument, :volume, :envelope, :hz, :decay, :swell, :slide_up,
                         :slide_down, :vibrato, :pan, :duty, :pitch_number, :noise_clock, :glides, :metallic, :wave, :fall, :attenuation)

      class Note
        # A note on a square voice or the wave voice can give +pitch_number+ in place of a key: the
        # number the voice itself is tuned by, 0 to 2047, where each step up makes a wave a tick of
        # the voice's clock shorter (the same steps a part's `pitch_offset` counts). Another Game Boy
        # game's music engine keeps a table of these, and its notes are often a step away from the
        # pitch a key comes to, so a song converted from it gives the number to sound the same.
        #
        # A note on a square voice can give +hz+ in place of a key too, for a pitch between keys: a retail
        # sound driver that tunes its notes a little sharp is played at its own pitch. A console plays the
        # pitch nearest it that its own square can make (the Genesis's PSG, its period 3,579,545 / (32 * hz)
        # rounded), and a part's `transpose` moves it as it moves a key.
        #
        # A note on the noise voice can give +hz+ in place of a key: how many times a second its
        # hiss steps. A key cannot name most of them. The voice steps up to 524,288 times a second,
        # and the highest MIDI key is 12,543 Hz — so a drum that wants a thin, fast hiss, which is
        # most drums another game's sound engine plays, has no key to ask for it with. The voice
        # still plays the rung of its ladder nearest the rate (Sound.noise_rung), as it does for a
        # key.
        #
        # ...OR +noise_clock+, the voice's own setting: [divider, halvings], the divider 0 to 7 and
        # how many times it is halved 0 to 13 (Sound.noise_rung_hz). Several settings step at one
        # rate — [1, 1] and [0, 2] both 131,072 times a second — and sound the same; a console that
        # is told the setting itself is told this one, as the game the song came from told it.
        #
        # A note on a recording can give +hz+ in place of a key too, for a pitch no key reaches: the
        # recording's own note, as a frequency, reads it at the rate it was recorded. And it can set
        # +glides: true+: it does not strike. The note sounding on its part carries on from where
        # it has got to, fading as it was, at this pitch from here, and at this note's +volume+ and
        # +pan+ where it names them; else the note keeps its own. If the part has no note sounding by then,
        # nothing sounds.
        #
        # A note on the noise voice can say whether it rattles, `metallic: true` or `false`, in place
        # of its part's +metallic+: the short, metallic hiss or the full one. Another Game Boy game's
        # sound engine sets that bit for each drum hit it strikes, so a converted drum part has some
        # hits that rattle and some that do not.
        #
        # A note on the wave voice can name its own +wave+, in place of the one its part plays: a
        # shape (:sine, :triangle, :sawtooth, or :wave for the middle one) or 32 steps of 0 to 15,
        # as a part's `plays:` takes them. The voice holds one waveform, so the note puts its own in
        # as it starts, on the notes where the waveform changes.
        def initialize(at:, key: nil, length: nil, instrument: nil, volume: nil, envelope: nil, hz: nil,
                       decay: nil, swell: nil, slide_up: nil, slide_down: nil, vibrato: nil, pan: nil, duty: nil,
                       pitch_number: nil, noise_clock: nil, glides: nil, metallic: nil, wave: nil, fall: nil, attenuation: nil)
          super
        end

        # A note on a square or noise voice can +fall+ in loudness by a set number of attenuation steps every
        # so many ticks, `fall: { steps: 4, every: 16, after: 16 }` (Audio::NoteFall), as a retail sound
        # driver lets a note decay or release. It is one note where a drop at each tick would be one for each.
        # It is in place of a +decay+ or +swell+ and not beside one.
        #
        # The waveform this note names for itself (a shape or 32 steps, as Music.resolve_plays gives a
        # part's), or nil to play its part's.
        def own_wave = wave && Music.resolve_plays(wave)[:wave]

        # How this note fades or swells, when it sets one (an Audio::NoteFade), or nil. +part+ names its
        # part, for a friendly error.
        def fade(part) = NoteFade.said(decay: decay, swell: swell, where: "The note at tick #{at} of #{part.downcase}")

        # A note on a square or noise voice can name the +attenuation+ it starts at, 0 (the loudest) to 15 (silent), in
        # the chip's own 2 decibel steps, `attenuation: 8`, where a +volume+ has 16 linear levels that skip some of
        # the chip's. A console whose volume is linear plays the nearest volume (NoteFall::NEAREST_VOLUME), and the
        # sound log's volume is that. It is in place of +volume+ and not beside it, and a +fall+ drops from it.
        #
        # How this note falls, or starts at an attenuation (an Audio::NoteFall, its times in 256ths of a frame by +timing+),
        # when it sets either, or nil.
        def falling(timing, part)
          return nil unless fall || attenuation

          where = "The note at tick \#{at} of \#{part.downcase}"
          return NoteFall.attenuating(attenuation) unless fall

          NoteFall.in_frames(fall, at: at, timing: timing, where: where).with(attenuation: attenuation)
        end

        # The volume the note sounds at where it names one of its own: its +volume+, or the one nearest its attenuation.
        def sounding_volume = volume || (NoteFall::NEAREST_VOLUME.fetch(attenuation) if attenuation)

        # How this note slides its pitch, when it sets one (an Audio::PitchSlide), or nil.
        def slide(part)
          PitchSlide.said(up: slide_up, down: slide_down, where: "The note at tick #{at} of #{part.downcase}")
        end

        # How this note wobbles its pitch, when it sets one (an Audio::Vibrato), or nil.
        def wobble(part) = Vibrato.said(vibrato, where: "The note at tick #{at} of #{part.downcase}")

        # The speaker this note plays from, when it sets one (an Audio::Pan), or nil.
        def side(part) = Pan.said(pan, where: "The note at tick #{at} of #{part.downcase}")

        # This note's shape, or the shapes it steps through, when it sets them (an Audio::Duty), or nil.
        def shape(part) = Duty.said(duty, where: "The note at tick #{at} of #{part.downcase}")

        # How high the note is, in Hz — 0 for a rest. A note that gives +hz+ is that; a MIDI note
        # number is tuned the usual way, from A above middle C (number 69) at 440 Hz. A pitch number
        # is the frequency the voice of +kind+ plays it at, which every backend turns back into
        # exactly that number.
        def frequency(kind = :square)
          return hz if hz
          return PitchShift.frequency_of(pitch_number, kind) if pitch_number
          return Sound.noise_rung_hz(*noise_clock) if noise_clock

          case key
          when nil then 0
          when Symbol then Music::NOTE_FREQUENCIES.fetch(key)
          else 440.0 * (2**((key - 69) / 12.0))
          end
        end

        # The instrument this note names for itself, by name, or nil to play the part's own.
        def instrument_name
          instrument.respond_to?(:name) && !instrument.is_a?(Symbol) ? instrument.name : instrument
        end
      end

      # Ticks into frames, from the tempo map. Each note's frame is worked out from the start of
      # the song with exact fractions and rounded once, so rounding never builds up over a long
      # song the way adding up rounded note lengths would.
      class Timing
        def initialize(score)
          @per_beat = score.ticks_per_beat
          @changes = score.tempo.is_a?(Array) ? score.tempo.sort_by(&:first) : [[0, score.tempo]]
        end

        def at(tick) = exactly_at(tick).round

        # The frame +tick+ falls on, not yet rounded: a Rational.
        def exactly_at(tick)
          seconds = 0r
          from, bpm = @changes.first
          @changes.drop(1).each do |change_at, next_bpm|
            break if change_at > tick

            seconds += Rational(change_at - from) * 60 / (@per_beat * bpm.to_r)
            from = change_at
            bpm = next_bpm
          end
          seconds += Rational(tick - from) * 60 / (@per_beat * bpm.to_r)
          seconds * FRAME_RATE
        end
      end

      # A part's events, as the player walks them: one event on a frame, in order. A note with a
      # length ends in a rest where the length runs out, unless the next note has already begun.
      # Two events that round onto one frame keep the later — the player takes one event a frame,
      # and the earlier would last no time at all — and nothing is kept past the song's end.
      module Events
        module_function

        # Notes on one tick keep the order they were given in, so which of them is kept is the
        # same wherever the part's events are worked out (a build that reads its notes as the
        # game starts works them out again in each runtime).
        def for_part(part, frames, total, who) = for_part_placed(part, frames, total, who, nil).first

        # ...and, for a part of a song with `exact_loop: true` (+loop_start+ is where its loop starts, in exact
        # frames), the fraction of a frame each event of the loop falls past its frame (Music::Part#places).
        # Two events of the loop less than a frame apart are one frame in some times round and two in others, so
        # only the later is kept.
        def for_part_placed(part, frames, total, who, loop_start)
          notes = part.notes.each_with_index.sort_by { |note, place| [note.at, place] }.map(&:first)
          kind = Music.kind_played(Music.resolve_plays(part.plays))
          exact_times = {}
          events = notes.each_with_index.flat_map do |note, n|
            said = Music.without_trailing_nils([note.fade(who), note.slide(who), note.wobble(who), note.side(who),
                                                note.shape(who), note.noise_clock, note.glides || nil,
                                                SNESEnvelope.chip_envelope_of(note.envelope), note.metallic,
                                                note.own_wave, note.falling(frames, who)])
            on = [frames.at(note.at), note.frequency(kind), note.instrument_name, note.sounding_volume,
                  SNESEnvelope.nearest_shape(note.envelope, "a note"), *said]
            exact_times[on.object_id] = frames.exactly_at(note.at) if loop_start
            next [on] unless note.length

            ends = note.at + note.length
            following = notes[n + 1]
            next [on] if following && following.at <= ends

            rest = [frames.at(ends), 0, nil, nil, nil]
            exact_times[rest.object_id] = frames.exactly_at(ends) if loop_start
            [on, rest]
          end
          kept = events.each_with_object({}) { |event, by_frame| by_frame[event.first] = event }
                       .values.select { |event| event.first < total }.sort_by(&:first)
          return [kept, nil] unless loop_start

          placed(kept, exact_times, loop_start)
        end

        # +events+ without the earlier of two of the loop less than a frame apart in exact time, and the fraction
        # of a frame each event of the loop falls past its frame, by that frame. Whole frames go with the event's
        # own frame; an event that falls before the loop's exact start, though its frame is in the loop, holds its
        # frame.
        def placed(events, exact_times, loop_start)
          loop_events = events.select { |event| exact_times.fetch(event.object_id) >= loop_start }
          closeby = loop_events.each_cons(2).filter_map do |event, following|
            event if exact_times.fetch(following.object_id) - exact_times.fetch(event.object_id) < 1
          end
          events -= closeby
          places = events.each_with_object({}) do |event, by_frame|
            at = exact_times.fetch(event.object_id) - loop_start
            next if at.negative?

            fraction = ((at - at.floor) * IR::Tunes::PLACE_STEPS).round.clamp(0, IR::Tunes::PLACE_STEPS - 1)
            by_frame[event.first] = fraction if fraction.positive?
          end
          [events, places]
        end
      end

      # What a score has to be, said plainly and early — a game hands these over from its own
      # decoder, and a mistake in one names the note it is in, rather than coming out as a wrong
      # sound or a crash somewhere deep in the build. What a song has to be — how many parts, how
      # low a square-wave note — is the same for a Score and a song block, so it is checked on the
      # finished program instead (IR::Guardrails).
      module Checks
        module_function

        def score!(score)
          if !score.parts.is_a?(Array) || score.parts.empty?
            raise ArgumentError, "A Score needs at least one part. Give them in `parts:`."
          end
          unless score.ticks_per_beat.is_a?(Integer) && score.ticks_per_beat.positive?
            raise ArgumentError, "ticks_per_beat: must be a whole number more than 0. " \
                                 "You gave #{score.ticks_per_beat.inspect}."
          end
          tempo!(score.tempo)
          priority!(score.priority)
          unless score.group.nil? || score.group.is_a?(Symbol)
            raise ArgumentError, "A Score has the group #{score.group.inspect}. A group is a name, like :voice. " \
                                 "Give `group:` a name, or remove it."
          end
          true_or_false!(:low_notes_intended, score.low_notes_intended)
          unless score.longest.nil? || (score.longest.is_a?(Integer) && score.longest.positive?)
            raise ArgumentError, "A Score has `longest: #{score.longest.inspect}`. It is the most ticks the song can " \
                                 "last, a whole number more than 0."
          end
          plays_once!(score)
          on_timer!(score)
          interrupts!(score)
          true_or_false!(:cuts_own_notes, score.cuts_own_notes)
          true_or_false!(:exact_loop, score.exact_loop)
          true_or_false!(:effects_take_voices, score.effects_take_voices)
          part_loops!(score)
          note_fade_out!(score)
          tick_counts!(score)
          score.parts.each_with_index { |part, number| part!(part, number) }
        end

        # Parts that loop on their own: every part does or none does, each comes round to a tick before its end
        # that falls on an earlier frame, and the Score has no loop of its own to compete with them.
        def part_loops!(score)
          looping, plain = score.parts.each_index.partition { |number| score.parts[number].is_a?(Part) && score.parts[number].loops_on_its_own? }
          misplaced = score.parts.each_with_index.select { |part, _| part.is_a?(Part) && !part.loops_on_its_own? && part.loop_from }
          unless misplaced.empty?
            raise ArgumentError, "Part #{misplaced.first.last} gives `loop_from:` and not `length:`. A part comes round at " \
                                 "its `length:`. Add `length:` to the part, or remove `loop_from:`."
          end
          return if looping.empty?

          unless plain.empty?
            raise ArgumentError, "Part #{looping.first} gives `length:`, which loops it on its own, and part #{plain.first} does " \
                                 "not. Every part of a song loops on its own or none does. Give part #{plain.first} a `length:`, " \
                                 "or take `length:` off part #{looping.first}."
          end
          if score.length || score.loop_from || score.plays_once
            raise ArgumentError, "A Score has parts that loop on their own (`length:` on a part), and `length:`, `loop_from:` or " \
                                 "`plays_once:` of its own. The song as a whole does not come round, so each " \
                                 "part sets its own loop. To fix this, remove those from the Score."
          end
          score.parts.each_with_index { |part, number| part_loop!(score, part, number) }
        end

        # One part's loop: its length is a whole number of ticks more than 0, and it comes round to an earlier frame.
        def part_loop!(score, part, number)
          unless part.length.is_a?(Integer) && part.length.positive?
            raise ArgumentError, "Part #{number} has `length: #{part.length.inspect}`. It is the tick the part comes round " \
                                 "at, a whole number more than 0."
          end
          from = part.loop_from || 0
          unless from.is_a?(Integer) && from >= 0
            raise ArgumentError, "Part #{number} has `loop_from: #{part.loop_from.inspect}`. It is the tick the part comes " \
                                 "round to, a whole number 0 or more."
          end
          frames = Timing.new(score.frame_timing)
          return if from < part.length && frames.at(from) < [frames.at(part.length), 1].max

          raise ArgumentError, "Part #{number} loops from tick #{from}, and it is #{part.length} ticks long. The loop must " \
                               "start before the end. Give `loop_from:` a tick less than #{part.length}."
        end

        # A timer ticks at one rate, so a Score on one keeps one tempo.
        def on_timer!(score)
          true_or_false!(:on_timer, score.on_timer)
          return unless score.on_timer && score.tempo.is_a?(Array) && score.tempo.map(&:last).uniq.size > 1

          raise ArgumentError, "A Score has `on_timer: true` and a tempo that changes. A timer ticks at one " \
                               "rate. Give `tempo:` one number, or remove `on_timer:`."
        end

        # The tick count's settings are a share of a tick, from nought up to one, on a timer.
        def tick_counts!(score)
          true_or_false!(:on_tune_tempo, score.on_tune_tempo)
          share = score.tick_count_at_song_start
          { tick_count_at_song_start: share, on_tune_tempo: score.on_tune_tempo || nil }.each do |name, given|
            next if given.nil? || score.interrupts_per_second

            raise ArgumentError, "A Score has `#{name}:` and not `interrupts_per_second:`. It is the tempo count on a " \
                                 "driver's interrupt. Add `interrupts_per_second:`, or remove `#{name}:`."
          end
          return if share.nil? || (share.is_a?(Numeric) && share >= 0 && share < 1)

          raise ArgumentError, "A Score has `tick_count_at_song_start: #{share.inspect}`. It is how far the count is to " \
                               "its next tick, a share of a tick from 0 up to 1 (255/256r is a count of $FF out of $100)."
        end

        # A note's fade at its end lasts at most a frame: the players move a note's level once a frame.
        def note_fade_out!(score)
          fade = score.note_fade_out
          return if fade.nil? || (fade.is_a?(Numeric) && fade.positive? && fade <= Rational(1, FRAME_RATE))

          raise ArgumentError, "A Score has `note_fade_out: #{fade.inspect}`. It is how long a note takes to fall " \
                               "to silence at its end, in seconds, more than 0 and at most a frame (1/#{FRAME_RATE}). " \
                               "For a longer fall, give the notes an `envelope:` with a `release:`."
        end

        # A driver counts its tempo on its interrupt, so the interrupt is on a timer and comes more often than
        # the ticks. One that ticks on every interrupt is the timer with no interrupt named.
        def interrupts!(score)
          rate = score.interrupts_per_second
          return if rate.nil?

          unless score.on_timer
            raise ArgumentError, "A Score has `interrupts_per_second:` and not `on_timer: true`. The interrupt is " \
                                 "the timer's. Add `on_timer: true`, or remove `interrupts_per_second:`."
          end
          unless rate.is_a?(Numeric) && rate.positive?
            raise ArgumentError, "A Score has `interrupts_per_second: #{rate.inspect}`. It must be a number above nought."
          end
          return if Rational(rate) >= score.timer_rate

          raise ArgumentError, "A Score ticks #{IR::Tunes.timer_rate_words(score.timer_rate)}, and its interrupt comes " \
                               "#{IR::Tunes.timer_rate_words(Rational(rate))}. The Score counts its tempo on the interrupt, so " \
                               "it cannot tick more often than the interrupt comes. Give `interrupts_per_second:` a rate that " \
                               "is not lower than the tick rate. Or remove it, for a timer that ticks on every interrupt."
        end

        # A song either comes round or ends, so one that plays once has no place to come round to.
        def plays_once!(score)
          true_or_false!(:plays_once, score.plays_once)
          return unless score.plays_once && score.loop_from

          raise ArgumentError, "A Score has `plays_once: true` and `loop_from:`. A song that plays once " \
                               "ends, and does not loop. Remove one of them."
        end

        # A word a Score sets with true or false.
        def true_or_false!(word, said)
          return if [true, false].include?(said)

          raise ArgumentError, "A Score has #{word}: #{said.inspect}. It must be true or false. " \
                               "Give `#{word}:` true or false, or remove it."
        end

        def priority!(priority)
          return if priority.is_a?(Integer) && priority.between?(0, MOST_PRIORITY)

          raise ArgumentError, "A Score has the priority #{priority.inspect}. A priority is a whole number " \
                               "from 0 to #{MOST_PRIORITY}. Give `priority:` a number in that range, or " \
                               "remove it for 0."
        end

        # The loop starts somewhere inside the song: at a tick from 0 up to its last one — and
        # far enough before the end that it lands on an earlier frame than the end does, which the
        # block is asked once the tick is known to be a number.
        def loop_from!(loop_from, ticks)
          unless loop_from.is_a?(Integer) && loop_from >= 0
            raise ArgumentError, "loop_from: is the tick where the loop starts, a whole number 0 or more. " \
                                 "You gave #{loop_from.inspect}."
          end
          return if loop_from < ticks && yield

          raise ArgumentError, "The Score loops from tick #{loop_from}, and it is #{ticks} ticks long. The " \
                               "loop must start before the end. Give a tick less than #{ticks}."
        end

        def tempo!(tempo)
          changes = tempo.is_a?(Array) ? tempo : [[0, tempo]]
          unless changes.map(&:first).min&.zero?
            raise ArgumentError, "A tempo map must start at tick 0. Give `tempo: [[0, bpm], ...]`."
          end
          changes.each do |at, bpm|
            next if bpm.is_a?(Numeric) && bpm.positive?

            raise ArgumentError, "A tempo is beats a minute, more than 0. The tempo at tick #{at} " \
                                 "is #{bpm.inspect}."
          end
        end

        def part!(part, number)
          raise ArgumentError, "Part #{number} is not a Score::Part." unless part.is_a?(Part)
          raise ArgumentError, "Part #{number} needs its notes in `notes:`." unless part.notes.is_a?(Array)

          voice = Music.resolve_plays(part.plays)
          volume!(part.volume, "Part #{number}", recording?(voice))

          if part.transpose.to_i != 0 && part.notes.any? { |note| note.is_a?(Note) && note.noise_clock }
            raise ArgumentError, "Part #{number} says `transpose` and has a note with a `noise_clock`. A noise clock " \
                                 "is the voice's own setting, and a transpose cannot move it. To fix this, remove " \
                                 "`transpose` from the part, or give those notes `hz:`."
          end
          part.notes.each_with_index do |note, index|
            note!(note, "Note #{index} of part #{number}", voice)
            next unless note.instrument && !part.plays

            raise ArgumentError, "Note #{index} of part #{number} plays #{note.instrument_name.inspect}, " \
                                 "but part #{number} plays the square wave. Give the part an instrument " \
                                 "with `plays:`. Then a note can change it."
          end
        end

        # +voice+ is what the note's part plays, as Music.resolve_plays answers it.
        def note!(note, where, voice)
          raise ArgumentError, "#{where} is not a Score::Note." unless note.is_a?(Note)
          unless note.at.is_a?(Integer) && note.at >= 0
            raise ArgumentError, "#{where} starts at tick #{note.at.inspect}. A tick is a whole number, 0 or more."
          end
          unless note.length.nil? || (note.length.is_a?(Integer) && note.length.positive?)
            raise ArgumentError, "#{where} is #{note.length.inspect} ticks long. A length is a whole number " \
                                 "more than 0, or nothing for a note that lasts until the next one."
          end
          key!(note.key, where)
          refuse_bad_hz!(note, where, voice) if note.hz
          refuse_bad_glide!(note, where, voice) unless note.glides.nil?
          pitch_number!(note, where, voice) unless note.pitch_number.nil?
          noise_clock!(note, where, voice) unless note.noise_clock.nil?
          refuse_bad_metallic!(note, where, voice) unless note.metallic.nil?
          refuse_bad_wave!(note, where, voice) unless note.wave.nil?
          refuse_bad_fall!(note, where, voice) unless note.fall.nil?
          refuse_bad_attenuation!(note, where, voice) unless note.attenuation.nil?
          volume!(note.volume, where, recording?(voice)) if note.volume
        end

        # A note that says +metallic+ is on the noise voice, and says true or false.
        def refuse_bad_metallic!(note, where, voice)
          unless noise?(voice)
            raise ArgumentError, "#{where} gives `metallic:`. Only a note on the noise voice (`plays: :noise`) can " \
                                 "rattle. Remove `metallic:` from the note."
          end
          return if [true, false].include?(note.metallic)

          raise ArgumentError, "#{where} has `metallic: #{note.metallic.inspect}`. It must be true or false. Give it true or " \
                               "false, or remove it."
        end

        # A note that names an attenuation is on a square or the noise voice, names a number the chip has, and gives no volume.
        def refuse_bad_attenuation!(note, where, voice)
          unless noise?(voice) || !(voice.key?(:instrument) || voice.key?(:wave) || voice.key?(:fm))
            raise ArgumentError, "#{where} gives `attenuation:`. Only a note on the square and noise voices can name one. " \
                                 "Remove `attenuation:` from the note."
          end
          NoteFall.check_attenuation!(note.attenuation, where: where)
          return if note.volume.nil?

          raise ArgumentError, "#{where} gives `attenuation:` and `volume:`. A note names one level or the other, not both. " \
                               "To fix this, remove one of them."
        end

        # A note that falls is on a square or the noise voice, says its fall in full, and has no fade of its own.
        def refuse_bad_fall!(note, where, voice)
          unless noise?(voice) || !(voice.key?(:instrument) || voice.key?(:wave) || voice.key?(:fm))
            raise ArgumentError, "#{where} gives `fall:`. Only a note on the square and noise voices can fall. " \
                                 "Remove `fall:` from the note."
          end
          NoteFall.check!(note.fall, where: where)
          return if note.decay.nil? && note.swell.nil?

          raise ArgumentError, "#{where} gives `fall:` and `decay:` or `swell:`. A note falls by one or fades by the " \
                               "other, not both. To fix this, remove one of them."
        end

        # A note that names a +wave+ is on the wave voice, and names a waveform that voice has.
        def refuse_bad_wave!(note, where, voice)
          unless voice.key?(:wave)
            raise ArgumentError, "#{where} gives `wave:`. Only a note on the wave voice (`plays: :wave`) has a " \
                                 "waveform. Remove `wave:` from the note."
          end
          # 32 steps refuse a wrong length or step in their own words.
          Sound.wave_steps!(note.wave) if note.wave.is_a?(Array)
          return if note.wave.is_a?(Array) || Music::WAVE_SHAPES.include?(note.wave) || note.wave == :wave

          raise ArgumentError, "#{where} has `wave: #{note.wave.inspect}`. A wave is a shape " \
                               "(#{Music::WAVE_SHAPES.map(&:inspect).join(', ')}) or #{Sound::WAVE_SAMPLES} steps of 0 to " \
                               "#{Sound::WAVE_STEP_MAX}. Give one of those."
        end

        # Does a part play a recording, rather than one of the console's own voices?
        def recording?(voice) = voice.key?(:instrument)

        # Does a part play the console's noise voice?
        def noise?(voice) = voice.key?(:noise)

        # Does a part play a square voice: no recording, noise, waveform or FM instrument?
        def square?(voice) = voice.empty?

        # The fastest the noise voice steps, with its thousands marked, as a message prints it.
        NOISE_CLOCK_HZ_TEXT = Ractor.make_shareable(Sound::NOISE_CLOCK_HZ.digits.each_slice(3).map(&:join)
                                                                         .join(",").reverse)

        # A note that sets +glides+ plays a recording and has a pitch to glide to. It changes what
        # the note sounding plays as it sounds: its pitch, and its loudness and side (its own
        # `volume:` and `pan:`; where it names none, the note keeps its own). The recording and its shape are
        # the note's, so an instrument or a shape here would have nothing to act on.
        def refuse_bad_glide!(note, where, voice)
          unless [true, false].include?(note.glides)
            raise ArgumentError, "#{where} has `glides: #{note.glides.inspect}`. It must be true or false."
          end
          return unless note.glides

          unless recording?(voice) && (note.key || note.hz)
            raise ArgumentError, "#{where} has `glides: true`. Only a note of a part that plays a recording can glide. " \
                                 "It must have a `key:` or `hz:` to glide to."
          end
          return unless note.instrument || note.envelope

          raise ArgumentError, "#{where} has `glides: true` and its own instrument or envelope. A note that " \
                               "glides carries on the note that sounds, so it keeps that note's recording and " \
                               "shape. Remove them, or remove `glides: true` to strike a new note."
        end

        # A note that gives +hz+ is on the noise voice, a square voice or a recording, gives no key as
        # well, and names a rate in range.
        def refuse_bad_hz!(note, where, voice)
          square = square?(voice)
          unless noise?(voice) || recording?(voice) || square
            raise ArgumentError, "#{where} gives its pitch with `hz:`. Only a part on the noise voice " \
                                 "(`plays: :noise`), a square part or a part that plays a recording can do that. Give the " \
                                 "note a MIDI note number with `key:`, or play the part on one of those voices."
          end
          if note.key
            raise ArgumentError, "#{where} has both a key and `hz:`. A note has one pitch. Remove one of them."
          end
          most = square ? Sound::SQUARE_CLOCK_HZ : Sound::NOISE_CLOCK_HZ
          return if note.hz.is_a?(Numeric) && note.hz.real? && note.hz.positive? && note.hz <= most

          meaning = if noise?(voice) then "On the noise voice, `hz:` is how many times a second the hiss steps"
                    elsif square then "On a square part, `hz:` is the pitch of the note"
                    else "On a recording, `hz:` is the pitch of the note"
                    end
          limit = square ? "131,072" : NOISE_CLOCK_HZ_TEXT
          raise ArgumentError, "#{where} has `hz: #{note.hz.inspect}`. #{meaning}: a number more than 0, and " \
                               "#{limit} or less. Give a number in that range."
        end

        # A note that gives +pitch_number+ plays a square part or the wave part, gives no key as
        # well, and names a number the voice is tuned by.
        def pitch_number!(note, where, voice)
          if recording?(voice) || noise?(voice)
            raise ArgumentError, "#{where} gives a `pitch_number`, but its part plays " \
                                 "#{noise?(voice) ? 'the noise voice' : 'a recording'}. Only a square part or the wave " \
                                 "part is tuned by a pitch number. Give the note a `key:` instead."
          end
          if note.key || note.hz
            raise ArgumentError, "#{where} has both a `pitch_number` and a key. A note has one pitch. Remove one of them."
          end
          return if note.pitch_number.is_a?(Integer) && note.pitch_number.between?(0, Sound::SQUARE_LONGEST_WAVE - 1)

          raise ArgumentError, "#{where} has `pitch_number: #{note.pitch_number.inspect}`. A pitch number is a whole " \
                               "number from 0 to #{Sound::SQUARE_LONGEST_WAVE - 1}. Give a number in that range."
        end

        # A note that gives +noise_clock+ is on the noise voice, gives no other pitch, and names a
        # setting the voice has.
        def noise_clock!(note, where, voice)
          unless noise?(voice)
            raise ArgumentError, "#{where} gives a `noise_clock`. Only a part on the noise voice (`plays: :noise`) " \
                                 "can do that. Give the note a `key:` instead."
          end
          if note.key || note.hz
            raise ArgumentError, "#{where} has both a `noise_clock` and a key or `hz:`. A note has one pitch. " \
                                 "Remove one of them."
          end
          divider, halvings, *rest = note.noise_clock if note.noise_clock.is_a?(Array)
          return if rest&.empty? && Sound::NOISE_DIVIDERS.include?(divider) && Sound::NOISE_HALVINGS.include?(halvings)

          raise ArgumentError, "#{where} has `noise_clock: #{note.noise_clock.inspect}`. A noise clock is " \
                               "[divider, halvings]: a divider 0 to 7, and halvings 0 to 13. Give two numbers in those ranges."
        end

        # A loudness is 0 (silent) to 15 (the loudest), the same scale a song block's `volume` is.
        # A note that plays a recording can hold a fraction, since the mixer has 512 steps where a
        # console voice has 16.
        def volume!(volume, where, recorded)
          unless volume.is_a?(Numeric) && volume.real? && volume.between?(0, 15)
            raise ArgumentError, "#{where} has the volume #{volume.inspect}. A volume is 0 to 15."
          end
          return if volume.is_a?(Integer) || recorded

          raise ArgumentError, "#{where} has the volume #{volume.inspect}. It plays one of the console's " \
                               "own voices. There, a volume is a whole number, 0 to 15. Only a part " \
                               "that plays a recording can have a volume with a fraction."
        end

        def key!(key, where)
          case key
          when nil then nil
          when Symbol
            return if Music::NOTE_FREQUENCIES.key?(key)

            raise ArgumentError, "#{where} has the key #{key.inspect}, which is not a note. " \
                                 "Use a note like :C4, or a MIDI note number."
          when Integer
            raise ArgumentError, "#{where} has the key #{key}. A MIDI note number is 0 to 127." unless key.between?(0, 127)
          else
            raise ArgumentError, "#{where} has the key #{key.inspect}. Use a MIDI note number " \
                                 "(60 is middle C) or a note like :C4."
          end
        end
      end
    end
  end
end
