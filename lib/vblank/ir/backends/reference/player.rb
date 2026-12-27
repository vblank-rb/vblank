# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Reference
        # The music player — the reference backend's counterpart to the one the console runs
        # from the screen's own interrupt (GBA::Audio#emit_music_tick).
        #
        # A song is a set of parts played together, each walking its own list of events, all
        # reading one frame counter so they stay in step. This does the same steps in the same
        # order as the console's player, because that is what makes the two agree on every note
        # — including the awkward moments, which are the end of a song and a part with no voice
        # free to sound on.
        #
        # It holds the mixer, the way GBA::Audio holds GBA::Mixer, and for the same reason: a
        # part that plays a recording sounds each note on one of the mixer's voices. A part on
        # one of the console's own voices — the square wave, the wave voice, the noise voice —
        # takes none, which is what makes those parts cheap.
        #
        # It calls nothing back into the interpreter. What it is given is a log to write into,
        # a mixer to sound recordings on, and songs; a number the IR carries is worked out
        # before it arrives (see #request_song_at).
        class Player
          # The wave and noise voices' numbers in the console's own count of its voices, which is
          # what the log names a voice by.
          WAVE_CHANNEL = 3
          NOISE_CHANNEL = 4
          # ...and the square voice a game's own `beep` plays on, the song's second square part's.
          BEEP_CHANNEL = 2

          # A sound effect sounding: how far into it, and each of its parts' next event. Both move
          # on every frame it plays.
          EffectRun = Struct.new(:frame, :cursors, keyword_init: true)

          # How a game's sound driver counts its tempo on the timer clock (#count_on_timer), read once from
          # the program: what the effects' count adds a wake (+effect_step+, in 65536ths of a tick), what a
          # song's adds while it plays (+song_steps+, by its name, a stretch of its tempo at a time), where a song's start sets the count (or
          # nil), and the driver's habits (Audio::SoundDriver): the effects ticking on the song's count, an
          # effect keyed only on a tick, and silent music stopping the ticks.
          TimerCounting = Data.define(:effect_step, :song_steps, :count_at_song_start, :effects_on_song_tempo,
                                      :starts_on_tick, :silent_stops_ticks, :effects_at_once, :shape_step) do
            # ...for +program+, whose driver wakes +wakes_a_second+ times a second. +on_blank+
            # marks a driver woken by the blank (IR::Tunes.song_wake_steps).
            def self.of(program, wakes_a_second, console:, on_blank: false)
              new(effect_step: IR::Tunes.effect_tempo_step(program) || IR::Tunes::CLOCK_MODULUS,
                  song_steps: IR::Tunes.declared_songs(program).to_h do |song|
                    [song.name, IR::Tunes.song_wake_steps(song, wakes_a_second, on_blank: on_blank)]
                  end,
                  count_at_song_start: IR::Tunes.effect_count_at_song_start(program),
                  effects_on_song_tempo: IR::Tunes.effects_on_tune_tempo?(program),
                  starts_on_tick: IR::Tunes.effects_start_on_tick?(program),
                  silent_stops_ticks: IR::Tunes.silent_music_stops_ticks?(program),
                  effects_at_once: IR::Tunes.effects_at_once(program),
                  shape_step: console.sound_shape_step(wakes_a_second))
            end
          end

          # A tempo count: where it stands, in 65536ths of a tick, and the share it adds until it next comes
          # round after a song's start set it, nought for its tempo.
          TempoCount = Data.define(:count, :share) do
            # The count after one wake adding +step+ (or its share), and how many times it came
            # round: the ticks that wake walks. A step of a whole tick or more comes round once for
            # each whole tick in it, so a tempo faster than the wakes walks several ticks on a wake.
            def stepped(step)
              added = share.nonzero? || step
              total = count + added
              ticks = added.positive? ? total / IR::Tunes::CLOCK_MODULUS : 0
              [with(count: total % IR::Tunes::CLOCK_MODULUS, share: ticks.positive? ? 0 : share), ticks]
            end
          end

          # The sounds started by name (NamedSounds), kept beside the log.
          attr_reader :named_sounds

          def initialize(mixer:, log:, named_sounds:)
            @named_sounds = named_sounds
            @first_fm_channel = IR::Tunes::FM_CHANNEL
            @mixer = mixer
            @log = log
            @songs = {}         # name -> :song node
            @lists = {}         # name -> the songs a song list holds, in order
            @effects_ticked = false
            @passes = {}        # name -> each part's events, first time round and after
            @stops = 0          # how many times the program has called stop_music...
            @stops_seen = 0     # ...and how many of those this has acted on
            @wanted = nil       # the tune the program last named (nil = none)
            @playing = nil      # ...and the one this is on, which catches up each frame
            @held = false       # the game called hold_music: the tune stays where it is (#hold)
            @ended = nil        # a tune that played once and reached its end (IR::Tunes.plays_once?)
            @frame = 0          # how far into that tune, in frames
            @song_end = 0       # the frame this time round ends on (IR::Tunes.exact_loop moves it each time round)
            @loop_fraction = 0  # where its count of the loop's fraction of a frame has got to, in 65536ths
            @phase = 0          # ...and where it stood as this time round started (IR::Tunes.due_frame)
            @walked = nil       # ...and the frame it walked last, or nil before its first
            @events = []        # the events each of its parts is walking now
            @cursors = []       # each of its parts' next event
            @part_frames = []   # for a song whose parts loop on their own (IR::Tunes.part_loops?): how far into its own loop each part is
            @part_ends = []     # ...the frame each part's time round ends on (Audio::Music::PartLoop#exact moves it each time round)
            @part_fractions = [] # ...where each part's count of its loop's fraction of a frame has got to
            @part_phases = []   # ...and where it stood as each part's time round started
            @sounding = {}      # a voice the song holds a note on -> its written volume (see #record_note_volume)
            @level = IR::Tunes::FULL_LEVEL # the music volume the notes sounding were set at
            @effect_lists = {}  # name -> the effects a sound effect list holds, in order
            @effects = []       # every sound effect, in the order declared (see IR::Tunes.effect_rank)
            @asked = []         # the effects the program asked for since the last frame
            @stopping = []      # ...and the effects of a group those cut off, stopped on that frame
            @running = {}       # an effect sounding -> how far into it, and each part's next event
            @holders = Hash.new(0) # a console voice -> the rank of whoever holds it (IR::Tunes.song_rank)
            @taken_from_song = []  # the console voices a sound effect has sounded on since the song started (Audio::SoundDriver)
            @wobbles = {}       # a console voice -> how the note it holds wobbles (IR::Tunes::Wobble)
            @swings = {}        # ...and where its last one left off, for a vibrato that carries
            @stepping_shapes = {}        # a square voice -> the shapes its note steps through, and its frame (#step_shapes)
            @fm_patches = {}    # an FM voice -> the instrument its last note loaded, forgotten as the tune starts or comes round
            @chip_patches = {}  # ...and one a play takes (IR::ChipSounds), which no tune forgets
            @chip_notes = {}    # a voice -> the note a play left sounding on it (ChipNote)
            @chip_plays = nil   # the sounds a chip makes and the voices they take (IR::ChipSounds::Plays)
            @lent_frames = nil  # the frames left before a voice borrowed from the songs goes back, nil when none is lent
            @song_patches = {}  # an FM voice -> the instrument the song last loaded, kept to load again as a lent voice goes back
            @frame_seconds = nil
            @swells = {}        # a square voice -> the song's swelling note it holds under the music volume (IR::Tunes::Swell)
            @shape_count = Audio::ShapeClock::START # ...where the count of the frames due to the shapes stands (Audio::ShapeClock)
            @timer = nil                # how the driver counts on the timer clock (TimerCounting), or nil on the blank clock
            @song_count = TempoCount.new(count: 0, share: 0)   # ...the song's tempo count there
            @effect_count = TempoCount.new(count: 0, share: 0) # ...and the effects' own
            @waiting = []               # ...and the effects picked up and waiting for a tick to start on
          end

          # Count on the timer clock, as +counting+ (TimerCounting) says, rather than once a blank.
          def count_on_timer(counting)
            @timer = counting
            @kept_step = counting.effect_step
          end

          # The name of the tune the player is on, or nil for none. It takes up what the program
          # named at the next frame, and drops a tune that played once on the frame after its end.
          attr_reader :playing

          # A `song`, `song_list` or `sound_effect_list` declaration was reached. Gathered up
          # front, like a func body, so naming one declared later still works.
          def declare(node) = @songs[node.name] = node

          # A note a play left sounding: the sound's +name+, and the frames it has left, nil for one
          # that dies away by itself.
          ChipNote = Data.define(:name, :frequency, :frames_left, :heard_left)

          # What plays of chip sounds take (IR::ChipSounds), and how long a frame is, which gives a
          # held note its length.
          def set_chip_plays(plays, frame_seconds)
            @chip_plays = plays
            @frame_seconds = frame_seconds
          end

          # The sounds the chip's voices are sounding, a play at a time in the order of the voices.
          def chip_sounding = @chip_notes.sort.filter_map { |_, note| note.name if note.heard_left.positive? }

          # Each voice of the plays loaded with the game's one sound as the sound switches on, where
          # there is only one (IR::ChipSounds::Plays#preloaded_sound).
          def preload_chip_voices
            name = @chip_plays&.preloaded_sound
            return unless name

            instrument = @chip_plays.sounds.fetch(name).instrument
            @chip_plays.channels.each do |channel|
              @chip_patches[channel] = instrument
              @log << [:instrument, channel, instrument]
            end
          end

          # A play of the chip sound +name+ on the next of its voices: the
          # voice loads the instrument unless it holds it already, and strikes the note.
          def play_chip_sound(name, volume, frequency, position)
            channel = @chip_plays.channels.fetch(position)
            sound = @chip_plays.sounds.fetch(name)
            lend_voice(channel, sound.busy_frames(frequency, @frame_seconds)) if @chip_plays.borrowed
            unless @chip_patches[channel] == sound.instrument
              @chip_patches[channel] = sound.instrument
              @log << [:instrument, channel, sound.instrument]
            end
            @log << IR::Tunes.voice_entry(channel, name, frequency, volume)
            @chip_notes[channel] = ChipNote.new(name: name, frequency: frequency,
                                                frames_left: sound.held_frames(frequency, @frame_seconds),
                                                heard_left: sound.recording_frames(frequency, @frame_seconds))
          end

          # Every note of +name+ keyed off, or of every sound where +name+ is nil.
          def stop_chip_sound(name)
            @chip_notes.keys.sort.each do |channel|
              note = @chip_notes[channel]
              next unless name.nil? || note.name == name

              shorten_loan(@chip_plays.sounds.fetch(note.name).release_frames(note.frequency, @frame_seconds))
              key_off_chip_note(channel)
            end
          end

          # The channel of a song's first FM part (IR::Tunes.first_fm_channel).
          attr_writer :first_fm_channel
          def declare_list(name, songs) = @lists[name] = songs

          def declare_effects(name, effects)
            @effect_lists[name] = effects
            @effects.concat(effects)
          end

          # START effect number +which+ of a list at the next frame — from its first note, whether
          # or not it is sounding already. A number naming no effect plays nothing.
          #
          # An effect in a group is decided here, as it is asked for, the way the console decides it
          # (IR::Tunes.priority_of): if another of its group is sounding or already asked for, an effect
          # of lower priority is not played, and one of at least that priority stops that one on
          # the next frame and starts in its place.
          #
          # Asked for `now: true`, it starts here rather than at the next frame: an effect of
          # a group waiting to be cut off is stopped here, and its first frame is played here, so
          # the next frame plays its second. No effect sounding, and not the tune, is moved on.
          #
          # Returns the name of the effect asked for, or nil where nothing was asked.
          def request_effect(list, which, at_call: false)
            effects = @effect_lists[list] ||
                      raise(ProgramError, "play_sound_effect of undefined list #{list.inspect}")
            return unless which >= 0 && which < effects.length

            name = effects[which]
            group = group_of(name)
            current = group && @effects.find { |other| group_of(other) == group && effect_pending?(other) }
            if current
              if priority_of(name) < priority_of(current)
                @named_sounds.start(:effect, name) # asked for, and never heard
                return
              end

              @asked.delete(current)
              @waiting.delete(current)
              @stopping << current
            end
            @asked << name
            start_effect_here(name) if at_call
            name
          end

          # Name the tune playing now. The player takes it up at its next wake, so this can be
          # written once or every frame, from a branch or a scene, and it is the same tune.
          def request_song(name)
            @songs[name] || raise(ProgramError, "play_song for undefined song #{name.inspect}")
            @wanted = name
          end

          # ...or name it by its place in a list. +which+ has already been worked out by
          # whoever called, because a number the game computes is the interpreter's business
          # and not this one's. A number naming no song in the list leaves the music as it is.
          # True when it named one.
          def request_song_at(list, which)
            songs = @lists[list] ||
                    raise(ProgramError, "play_from_list of undefined list #{list.inspect}")
            return false unless which >= 0 && which < songs.length

            @wanted = songs[which]
            true
          end

          # A tune named `now: true`, started where the game names it rather than at the
          # next frame: the catching up and the tune's first frame, here, so the next frame plays
          # its second. Sound effects are not moved on — they had this frame already. Naming the
          # tune already playing changes nothing, as it does at a frame. +level+ is the music
          # volume, as #blank_wake is given it.
          #
          # Where +rounds_ticks+ is true, on a driver's clock, the counts are set as
          # #set_counts_at_call says.
          def start_song_here(level:, rounds_ticks: false)
            return unless switch_to_wanted_song && @playing

            play_song_frame(level)
            set_counts_at_call if rounds_ticks && @timer
          end

          # The game's own sound took +channel+ — a `beep`, the game's `wave` or `stop_wave` — so it
          # wobbles no note of a song's, and steps no song note's shapes: the next note written there
          # sets them again.
          def game_sound_on(channel)
            stop_wobble(channel)
            @stepping_shapes.delete(channel)
            @swells.delete(channel)
          end

          # No tune. Counted as well as set, so a stop and a play in the same frame still reach
          # the player as a stop — which is how a tune starts over.
          def stop
            @wanted = nil
            @stops += 1
          end

          # The tune stays where it is, from the next frame, or carries on. Held, its frame does not
          # move and no note of it starts, and the voices it holds are left as they are: no wobble
          # moves them and no shape steps. The console counts a swell by itself, so that goes on,
          # and the music volume still reaches a note held. Whatever changes the tune lets it go.
          def hold(held) = @held = held

          # One frame of the player — the same steps, in the same order, as the console's.
          #
          # First it catches up with what the program asked for. A different tune than the one
          # playing silences the old one and starts the new one from its first frame; no tune at
          # all just silences. Asking for the tune already playing changes nothing, which is
          # what lets `play_song` be written every frame.
          #
          # Then each part plays its next note if that note is due on this frame (frequency 0 is
          # a rest), and the frame moves on, wrapping at the song's length so the tune loops —
          # back to its loop frame, where every part carries on from its list for the passes
          # after the first (IR::Tunes#loop_passes). A tune that plays once ends there instead
          # (IR::Tunes.plays_once?).
          #
          # A part that plays a recording sounds each note on a voice of the mixer, which a note
          # starts from the top and a rest stops. It is heard in the next slice the mixer makes,
          # which is the one the console makes as the next picture starts.
          #
          # +level+ is the music volume the game last set (see IR::Tunes::LEVEL), or nil for a
          # program that never sets one. A change reaches the notes already sounding before any
          # new note is played, which is the order the console does it in.
          #
          # Sound effects play around the song, highest rank first (IR::Tunes.effects_by_rank): the
          # effects that outrank the tune before its parts, the rest after. So a note that loses
          # its voice to one due on the same frame is never written at all, rather than written
          # and then covered — whoever writes a voice first on a frame is whoever keeps it.
          #
          # This is the blank clock's wake: the one a game naming no timer has at every vertical blank.
          def blank_wake(level: nil)
            switch_to_wanted_song
            asked = @asked.uniq
            @asked.clear
            tune = @playing ? IR::Tunes.song_rank(@songs[@playing]) : -1
            above, below = ranked_effects.partition { |_, rank| rank > tune }
            above.each { |name, rank| play_effect_frame(name, rank, asked) }
            play_song_frame(level) if @playing
            below.each { |name, rank| play_effect_frame(name, rank, asked) }
            finish_frame
          end

          # One wake of the timer clock, a driver's interrupt (#count_on_timer), the requests it picks up
          # already handed over. In this order, as a driver's interrupt does it:
          #
          # 1. A song picked up starts: the old one silenced, the new one at its first tick, and the song's
          #    count set where a song's start sets it.
          # 2. Each tempo count adds its step, the song's at the song playing's tempo and the effects' at
          #    theirs (or the song's, under `effects_tempo: :song`); nothing is added while the music is
          #    silent under `silent_music_stops_ticks`. A count that comes round is a tick.
          # 3. Each effect picked up starts: on this wake (`effects_start: :at_once`), or on the first
          #    effects' tick from here (`:on_next_tick`). An effect started on this wake does not also
          #    move on with its tick.
          # 4. Each tick that is due on this wake is walked in order: on a song tick the song walks one
          #    tick, between the effects that outrank it and the rest; on an effects tick every effect
          #    sounding walks one. A tempo slower than the wakes has a tick on some wakes only, and a
          #    faster one has several on every wake, as a driver that counts its tempo walks them.
          # 5. The voices step: swells, wobbles and shapes, once for each frame due on this wake
          #    (Audio::ShapeClock), which is none or several where a wake is not a frame.
          #
          # A song laid out in ticks walks one of them a tick, at the step of its tempo's stretch; a `song`
          # block, laid out in frames, walks a frame a tick, sixty times a second (IR::Tunes.song_wake_steps).
          #
          # +frame_paced+ is a wake raised by the blank in a game that changes its clock.
          def timer_wake(level: nil, frame_paced: false)
            song_ticks, effects_ticks = step_tempo_counts(level)
            @effects_ticked = effects_ticks.positive?
            starting = effects_starting(@effects_ticked)
            tune = @playing ? IR::Tunes.song_rank(@songs[@playing]) : -1
            above, below = ranked_effects.partition { |_, rank| rank > tune }
            [song_ticks, effects_ticks, 1].max.times do |tick|
              # An effect started on this wake takes the first tick as its start, then the rest.
              keyed = tick.zero? ? starting : []
              walk_effects_on_wake(above, keyed, tick < effects_ticks)
              if tick < song_ticks && @playing
                play_song_frame(level)
              elsif tick.zero? && level
                apply_music_volume(level)
              end
              walk_effects_on_wake(below, keyed, tick < effects_ticks)
            end
            finish_frame(frame_paced ? 1 : advance_shape_count)
          end

          # Whether the effects' count came round on the last timer wake (a tick).
          def effects_ticked? = @effects_ticked

          # What every wake ends with: the notes that swell, wobble and step their shapes moved on
          # +frames+ frames.
          def finish_frame(frames = 1)
            frames.times do
              step_chip_notes
              step_swells
              step_wobbles
              step_shapes
            end
            @mixer.record_peak_voices
          end

          # A frame less left to each held note a play struck, and one with none left keyed off.
          def step_chip_notes
            @chip_notes.keys.sort.each do |channel|
              note = @chip_notes[channel]
              note = @chip_notes[channel] = note.with(heard_left: note.heard_left - 1)
              next unless note.frames_left

              if note.frames_left > 1
                @chip_notes[channel] = note.with(frames_left: note.frames_left - 1)
              else
                key_off_chip_note(channel)
              end
            end
            step_loan
          end

          # The voice on +channel+ is the plays' for +frames+ frames: the song's note there stops
          # changing, and its part stays silent until the voice goes back.
          def lend_voice(channel, frames)
            stop_wobble(channel)
            @lent_frames = frames
          end

          # A lent voice goes back sooner, in +frames+, as its note is stopped.
          def shorten_loan(frames)
            @lent_frames = frames if @lent_frames && frames < @lent_frames
          end

          # A frame less of the loan, and at its end the voice is the song's again: the song's
          # instrument is loaded into it, and the next play loads its own.
          def step_loan
            return unless @lent_frames
            return @lent_frames -= 1 if @lent_frames > 1

            @lent_frames = nil
            channel = @chip_plays.borrowed_channel
            @chip_patches.delete(channel)
            @chip_notes.delete(channel) # the play is over, whether or not a song's instrument goes back in
            @log << [:instrument, channel, @song_patches[channel]] if @song_patches[channel]
          end

          def lent?(channel) = !@lent_frames.nil? && channel == @chip_plays.borrowed_channel

          def key_off_chip_note(channel)
            @log << IR::Tunes.voice_entry(channel, @chip_notes.delete(channel).name, 0, 0)
          end

          # The frames of the shapes due on this timer wake.
          def advance_shape_count
            return 1 unless @timer.shape_step

            @shape_count, frames = Audio::ShapeClock.after_wake(@shape_count, @timer.shape_step)
            frames
          end

          private

          # A song started at its call was taken up by no wake. Its count is put half a step on
          # (IR::Tunes.call_start_count), and the effects' own count where a song's start sets it.
          def set_counts_at_call
            step = @timer.song_steps.fetch(@playing).first.last
            @song_count = TempoCount.new(count: IR::Tunes.call_start_count(step), share: 0)
            at_start = @timer.count_at_song_start
            @effect_count = TempoCount.new(count: at_start, share: at_start) if at_start && !@timer.effects_on_song_tempo
          end

          # Steps 1 and 2 of a timer wake: the song picked up started, and the two counts stepped.
          # How many times the song's count came round, and the effects'.
          #
          # A song's start sets the count the effects tick on, where the driver names where
          # (`tick_count_at_song_start:`): the one count of songs and effects on the song's tempo, and the
          # effects' own on theirs. The song's own count there is left to run.
          def step_tempo_counts(level)
            started = switch_to_wanted_song && @playing
            at_start = @timer.count_at_song_start
            if started && at_start
              set = TempoCount.new(count: at_start, share: at_start)
              @timer.effects_on_song_tempo ? @song_count = set : @effect_count = set
            end
            return [0, 0] if @timer.silent_stops_ticks && level&.zero?

            return step_shared_count if @timer.effects_on_song_tempo

            @song_count, song_ticks = @song_count.stepped(@playing ? song_step : 0)

            @effect_count, effects_ticks = @effect_count.stepped(@timer.effect_step)
            [song_ticks, effects_ticks]
          end

          # The one count of songs and effects (`effects_tempo: :song`): it adds the playing song's
          # step, and keeps adding the last one while none plays, as a driver with one tempo
          # variable does. Before any song that is the effects' own step.
          def step_shared_count
            @kept_step = song_step if @playing
            @song_count, ticks = @song_count.stepped(@kept_step)
            [ticks, ticks]
          end

          # What the song playing's count adds a wake: the step of the stretch of its tempo that the tick it
          # walked last is in, since the wait after a tick is at that tick's tempo, and the first stretch's
          # before it walks one.
          def song_step
            stretches = @timer.song_steps.fetch(@playing)
            tick = @walked || 0
            (stretches.reverse_each.find { |at, _| at <= tick } || stretches.first).last
          end

          # Step 3's effects: those picked up on this wake, or, for a driver that keys an effect only on a
          # tick, those waiting when the effects' count comes round; and, for a driver that runs only so many
          # effects at once (`effects_at_once:`), no more than there is room for, the rest waiting, with the
          # ones asked since, for a wake with room.
          def effects_starting(effects_tick)
            asked = @asked.uniq
            @asked.clear
            if @timer.starts_on_tick
              @waiting = (@waiting + asked).uniq
              return [] unless effects_tick
            elsif @timer.effects_at_once
              @waiting = (@waiting + asked).uniq
            else
              return asked
            end
            starting, @waiting = within_effects_at_once(@waiting)
            starting
          end

          # +candidates+ split into those that start on this wake and those held back. An effect of a group is never held back
          # (the group cuts its effects against each other when they are asked), and nor is an effect already running, which
          # starts over and takes no room. Of the rest, of no group, as many start as there is room for beside the effects of
          # no group running, highest rank first, a rank's effects in the order they are declared. With no limit everything
          # starts, in the order given.
          def within_effects_at_once(candidates)
            limit = @timer.effects_at_once
            return [candidates, []] if limit.nil?

            grouped, free = candidates.partition { |name| group_of(name) }
            again, new = free.partition { |name| @running.key?(name) }
            order = ranked_effects.map(&:first)
            room = [limit - @running.keys.count { |name| group_of(name).nil? }, 0].max
            new = new.sort_by { |name| order.index(name) }
            [grouped + again + new.first(room), new.drop(room)]
          end

          # One side of the tune on a timer wake: each effect starting keyed, each a group cut off let go,
          # and on an effects' tick every other effect sounding walked a tick.
          def walk_effects_on_wake(side, starting, effects_tick)
            side.each do |name, rank|
              if starting.include?(name) || @stopping.include?(name)
                play_effect_frame(name, rank, starting)
              elsif effects_tick
                play_effect_frame(name, rank, [])
              end
            end
          end

          def play_song_frame(level)
            apply_music_volume(level) if level
            return if @held

            @walked = @frame
            song = @songs[@playing]
            rank = IR::Tunes.song_rank(song)
            recorded = 0
            squares = 0
            fms = 0
            song.voices.each_with_index do |part, number|
              kind = IR::Tunes.part_kind(part)
              lane = kind == :recorded ? (recorded += 1) - 1 : nil
              channel = kind == :fm ? @first_fm_channel + (fms += 1) - 1 : console_channel(kind) { squares += 1 }
              event = @events[number][@cursors[number]]
              offset, frequency, instrument, volume, envelope = event
              next unless due_frame(song, part, offset) == (part.own_loop ? @part_frames[number] : @frame)

              # A voice a sound effect holds with a higher rank, or a mixer with no voice this note
              # can have: the part carries on in time, silent here, and is heard again from its
              # next note once there is one.
              sounds = sounds?(kind, part, event)
              # A voice a play has borrowed (IR::ChipSounds): the part carries on in time, silent,
              # and what it would have loaded is kept for when the voice goes back.
              if channel && lent?(channel)
                keep_song_instrument(channel, part, event) if kind == :fm && sounds
                @cursors[number] += 1
                next
              end
              # A voice a sound effect has sounded on, under a driver whose effects keep it from the song
              # until the song starts again: the part carries on in time, silent there for good.
              if channel && song.effects_take_voices && @taken_from_song.include?(channel)
                @cursors[number] += 1
                next
              end
              heard = if channel
                        claim_channel(channel, rank, sounds: sounds)
                      elsif lane
                        # A rest is heard whether or not the part still had a voice to give back.
                        play_recorded_note(owner: lane, rank: rank, name: instrument || part.instrument,
                                           frequency: sounds ? frequency : 0, envelope: envelope || part.envelope,
                                           loudness: song_loudness(volume || part.volume, follows_level: !level.nil?),
                                           glides: IR::Tunes.glides?(event), own_loudness: !volume.nil?,
                                           chip_envelope: IR::Tunes.said_chip_envelope(part, event), fade_out: song.note_fade_out,
                                           pan: IR::Tunes.recorded_pan(part, event)) ||
                          !sounds
                      else
                        true
                      end
              # What a note that was not heard returns is nil or false, by which call decided it.
              next @cursors[number] += 1 if [nil, false].include?(heard)

              @log << [:note, @playing, frequency]
              @named_sounds.note_heard(@playing) if sounds && (level.nil? || level.positive?)
              log_fm_instrument(channel, part, event) if kind == :fm && sounds
              set_voice(channel, @playing, part, event) unless channel.nil?
              if channel && level
                written = frequency.zero? ? 0 : volume || part.volume
                if kind == :noise || IR::Tunes.changes_by_itself?(part, event)
                  @sounding.delete(channel) # rings and fades by itself (IR::Tunes.changes_by_itself?)
                  log_loudness(channel, written)
                  hold_swell_under_level(channel, part, event, written) if %i[square noise].include?(kind)
                else
                  record_note_volume(channel, written)
                end
              elsif lane && level
                record_note_volume([:mixer, lane], frequency.zero? ? 0 : IR::Tunes.mix_loudness(volume || part.volume))
              end
              # A part on the wave or noise voice: the console makes the sound itself, so no
              # mixer voice is taken — the whole point of putting a part there.
              log_wave_or_noise(kind, part, event) if %i[wave noise].include?(kind)
              @cursors[number] += 1
            end
            advance_song_frame(song)
          end

          # An FM part's sounding note, whose instrument the voice has not loaded yet: [:instrument,
          # channel, instrument], before the note's own [:voice ...]. The instrument is the note's own
          # or the part's. What the voice holds is forgotten as the tune starts and as it comes round,
          # so a note there loads its instrument whatever came before.
          def log_fm_instrument(channel, part, event)
            instrument = event[2] || part.fm
            loads = @fm_patches[channel] != instrument
            keep_song_instrument(channel, part, event)
            @log << [:instrument, channel, instrument] if loads
          end

          def keep_song_instrument(channel, part, event)
            @fm_patches[channel] = @song_patches[channel] = event[2] || part.fm
          end

# A note setting its voice, written in the log (IR::Tunes.voice_entry), and the voice wobbling it
          # from here when it asks for it — a note that does not, and a rest, leave the voice still.
          def set_voice(channel, who, part, event)
            frequency = event[1]
            vibrato = IR::Tunes.said_vibrato(part, event) if frequency.positive?
            duty = IR::Tunes.said_duty(part, event) if frequency.positive?
            @log << IR::Tunes.voice_entry(channel, who, frequency, event[3] || part.volume,
                                          fade: IR::Tunes.said_fade(part, event),
                                          slide: IR::Tunes.said_slide(part, event), vibrato: vibrato,
                                          side: IR::Tunes.note_side(part, event), duty: duty,
                                          fall: (shifted_fall(part, event) if frequency.positive?))
            if Audio::Vibrato.moves?(vibrato)
              @wobbles[channel] = IR::Tunes::Wobble.starting(vibrato, @wobbles[channel] || @swings[channel])
            else
              stop_wobble(channel)
            end
            duty&.steps? ? @stepping_shapes[channel] = [duty, 0] : @stepping_shapes.delete(channel)
            @swells.delete(channel)
          end

          # A song's square note or drum hit that swells by itself, struck at +written+ under the music volume:
          # counted from here, so it is held at the music volume (IR::Tunes::Swell). A note that slides
          # is left alone, as the music volume leaves it: striking it again would start its slide over.
          def hold_swell_under_level(channel, part, event, written)
            @swells.delete(channel)
            fade = IR::Tunes.said_fade(part, event)
            return unless event[1].positive? && fade&.swells_by_itself?
            return if Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event))

            @swells[channel] = IR::Tunes::Swell.starting(fade.step, IR::Tunes.scaled_volume(written, @level))
          end

          # Every swelling note held under the music volume, at the end of the player's frame and the
          # voices in order, before the wobbles and the shapes, which put a note struck again back at
          # its frame's pitch and shape: struck again when the music volume asks (logged as
          # [:loudness, channel, volume], with the swell after it when it swells on), then counted on
          # a frame.
          def step_swells
            ceiling = IR::Tunes.ceiling(@level)
            @swells.keys.sort.each do |channel|
              swell, strike = @swells[channel].held_under(ceiling)
              @log << [:loudness, channel, swell.volume] if strike == :hold
              @log << [:loudness, channel, swell.volume, Audio::NoteFade.swelling(swell.step)] if strike == :swell
              @swells[channel] = swell.stepped
            end
          end

          # Every square note that steps its shape given the shape of the frame it is on, at the end
          # of the player's frame and the voices in order, after the wobbles (Audio::Duty says how a
          # note steps them): the note's first frame its first shape, and on. A console that strikes
          # a held note again for a new music volume strikes it in its frame's shape. Logged as
          # [:duty, channel, shape] when it changes.
          def step_shapes
            @stepping_shapes.keys.sort.each do |channel|
              next if held_still?(channel)

              duty, frame = @stepping_shapes[channel]
              @log << [:duty, channel, duty.at(frame)] if frame.positive? && duty.at(frame) != duty.at(frame - 1)
              @stepping_shapes[channel] = [duty, frame + 1]
            end
          end

          # Every wobbling voice moved on a frame, the voices in order, once everything due on the
          # frame has played: [:wobble, channel, steps] when it moves the voice's pitch.
          # +channel+ wobbles nothing now; where its swing was is kept for a vibrato that carries.
          def stop_wobble(channel)
            stopped = @wobbles.delete(channel)
            @swings[channel] = stopped if stopped
          end

          def step_wobbles
            @wobbles.keys.sort.each do |channel|
              next if held_still?(channel)

              was = @wobbles[channel]
              now = @wobbles[channel] = was.stepped
              @log << [:wobble, channel, now.steps] unless now.steps == was.steps
            end
          end

          # Is the note on +channel+ the held tune's? A sound effect on a voice keeps moving.
          def held_still?(channel) = @held && (@holders[channel] & IR::Tunes::ORDER_MASK).zero?

          # Every sound effect with its rank, highest first.
          def ranked_effects
            @ranked_effects ||= IR::Tunes.effects_by_rank(@effects.map { |name| @songs.fetch(name) })
          end

          # An effect asked for `now: true`, started where it is asked, with every effect of
          # a group waiting to be cut off cut off here too — in rank order, the order a frame takes
          # them in, so a cut-off effect that outranks the new one has let go of its voices before
          # the new one's first frame asks for them. Itself cut off (asked again), it stops as it
          # starts.
          def start_effect_here(name)
            @asked.delete(name)
            @waiting.delete(name) # ...which is the start an earlier ask of it was waiting for
            ranked_effects.each do |effect, rank|
              if effect == name
                play_effect_frame(name, rank, [name])
              elsif @stopping.delete(effect)
                finish_effect(effect, rank)
              end
            end
          end

          # What a voice a sound effect can share was set to — the square voices, the wave voice and
          # the noise voice — is logged as [:voice, channel, who, frequency, volume] whenever the song
          # or an effect writes it, and as a frequency and volume of 0 when an effect's end silences
          # it. A tune that stops logs [:stop_music] instead. A note on the wave voice is in its own
          # part's waveform, which the [:wave] entry beside it names.
          #
          # One sound effect's frame. Asked for, it starts from its first note; at its end it lets
          # go of the voices it still holds, silencing them; and sounding, it plays whatever notes
          # are due, on the voices its rank lets it take.
          def play_effect_frame(name, rank, asked)
            song = @songs.fetch(name)
            # Cut off by another of its group, or of a group and asked for again: it stops first.
            finish_effect(name, rank) if @stopping.delete(name)
            if asked.include?(name)
              @running[name] = EffectRun.new(frame: 0, cursors: Array.new(song.voices.size, 0))
              @log << [:sound_effect, name]
              @named_sounds.start(:effect, name)
            elsif @running.key?(name) && @running[name].frame >= song.total_frames
              finish_effect(name, rank)
            end
            run = @running[name] or return

            squares = 0
            recorded = 0
            song.voices.each_with_index do |part, number|
              kind = IR::Tunes.part_kind(part)
              channel = console_channel(kind) { squares += 1 }
              lane = kind == :recorded ? (recorded += 1) - 1 : nil
              event = part.events[run.cursors[number]]
              offset, frequency, instrument, volume, envelope = event
              next unless offset == run.frame

              run.cursors[number] += 1
              unless lane.nil?
                heard = play_recorded_note(owner: [name, lane], rank: rank, name: instrument || part.instrument, cuts: song.cuts_own_notes,
                                           frequency: sounds?(kind, part, event) ? frequency : 0,
                                           envelope: envelope || part.envelope,
                                           loudness: IR::Tunes.mix_loudness(volume || part.volume),
                                           glides: IR::Tunes.glides?(event), own_loudness: !volume.nil?,
                                           chip_envelope: IR::Tunes.said_chip_envelope(part, event), fade_out: song.note_fade_out,
                                           pan: IR::Tunes.recorded_pan(part, event))
                @log << [:note, name, frequency] if heard
                @named_sounds.note_heard(name) if heard && sounds?(kind, part, event)
                next
              end
              sounds = song.keeps_voices || sounds?(kind, part, event)
              next unless claim_channel(channel, rank, sounds: sounds)

              @taken_from_song << channel if sounds && !@taken_from_song.include?(channel)
              @sounding.delete(channel) # the song's note there, if it had one, is gone
              @log << [:note, name, frequency]
              @named_sounds.note_heard(name) if sounds?(kind, part, event)
              set_voice(channel, name, part, event)
              log_wave_or_noise(kind, part, event) unless kind == :square
            end
            run.frame += 1
          end

          # Is this effect its group's one now: asked for — even when it is stopping first, to start
          # again — waiting for a tick to start on, or sounding and not stopping? It is still sounding on
          # the frame after its last, until the player lets it go.
          def effect_pending?(name) = @asked.include?(name) || @waiting.include?(name) || (@running.key?(name) && !@stopping.include?(name))

          def group_of(name) = @songs.fetch(name).group

          def priority_of(name) = IR::Tunes.priority_of(IR::Tunes.song_rank(@songs.fetch(name)))

          # An effect over: every voice it still holds goes quiet, and is free — a recorded note
          # with a shape falling away rather than stopping, as it would at a rest.
          def finish_effect(name, rank)
            @running.delete(name)
            @holders.select { |_, holder| holder == rank }.each_key do |channel|
              @holders[channel] = 0
              stop_wobble(channel)
              @stepping_shapes.delete(channel)
              @log << [:note, name, 0]
              @log << [:voice, channel, name, 0, 0]
              @log << [:noise, nil] if channel == NOISE_CHANNEL
              @log << [:stop_wave] if channel == WAVE_CHANNEL
            end
            IR::Tunes.recorded_parts(@songs.fetch(name)).times { |lane| @log << [:note, name, 0] if @mixer.release_music([name, lane]) }
          end

          # May a note of this rank sound on +channel+? Yes when nobody holding it outranks it
          # (IR::Tunes.song_rank) — and then it holds the voice while it +sounds+, where a rest or
          # a note at volume 0 lets it go.
          def claim_channel(channel, rank, sounds:)
            return false if @holders[channel] > rank

            @holders[channel] = sounds ? rank : 0
            true
          end

          # Does +part+'s note +event+ make a sound (IR::Tunes.note_sounds?)? Not a rest, and not at
          # volume 0 unless it swells up from there — nor, on the wave voice, at a volume whose
          # nearest of that voice's five is none.
          def sounds?(kind, part, event)
            _, frequency, _, volume = event
            IR::Tunes.note_sounds?(kind, frequency, volume || part.volume, IR::Tunes.said_fade(part, event))
          end

          # The tune the program asked for has changed, or it asked to stop: silence what was
          # playing and start the new one from its first frame. A voice a sound effect holds is
          # the effect's, and is left alone.
          #
          # A tune that ended (IR::Tunes.plays_once?) is looked at first. While the program still names
          # it and has not asked to stop, nothing plays: its parts go quiet on the frame after its
          # last, and it stays that way. Anything else the program asks for forgets the end, and is
          # then caught up with as usual.
          #
          # True when it changed what is playing.
          def switch_to_wanted_song
            if @ended
              if @wanted == @ended && @stops == @stops_seen
                silence_song if @playing
                @playing = nil
                return false
              end
              @ended = nil
            end
            return false if @wanted == @playing && @stops == @stops_seen

            @stops_seen = @stops
            @held = false
            @taken_from_song.clear
            silence_song if @playing
            @playing = @wanted
            @named_sounds.start(:song, @playing) if @playing
            @frame = 0
            @song_end = @playing ? @songs[@playing].total_frames : 0
            @loop_fraction = IR::Tunes.exact_loop(@songs[@playing])&.first_fraction || 0 if @playing
            @phase = IR::Tunes.exact_loop(@songs[@playing])&.start_fraction || 0 if @playing
            @walked = nil
            @events = @playing ? passes(@playing).map(&:first) : []
            @cursors = Array.new(@events.size, 0)
            @part_frames = Array.new(@events.size, 0)
            start_part_loops if @playing
            true
          end

          # The parts of a song that loops on its own each end where their own loop says, and each that keeps the fraction of
          # a frame its loop has starts its count where the first time round leaves it (IR::Tunes.exact_loop).
          def start_part_loops
            voices = @songs[@playing].voices
            @part_ends = voices.map { |part| part.own_loop&.end_frame || 0 }
            @part_fractions = voices.map { |part| part.own_loop&.exact&.first_fraction || 0 }
            @part_phases = voices.map { |part| part.own_loop&.exact&.start_fraction || 0 }
          end

          # Every voice the tune holds goes quiet and is free. Harmless when it holds none.
          def silence_song
            @log << [:stop_music]
            @wobbles.keys.each { |channel| stop_wobble(channel) if (@holders[channel] & IR::Tunes::ORDER_MASK).zero? }
            @stepping_shapes.delete_if { |channel, _| (@holders[channel] & IR::Tunes::ORDER_MASK).zero? }
            @swells.delete_if { |channel, _| (@holders[channel] & IR::Tunes::ORDER_MASK).zero? }
            @holders.each_key { |channel| @holders[channel] = 0 if (@holders[channel] & IR::Tunes::ORDER_MASK).zero? }
            @sounding.clear
            @fm_patches.clear
            @song_patches.clear
            @mixer.release_all_music
          end

          # At the song's end, back to its loop frame, with every part carrying on from the
          # list it uses for the passes after the first — or, for a song that ends, no further:
          # the next frame is the one its parts go quiet on.
          def advance_song_frame(song)
            return advance_part_frames(song) if IR::Tunes.part_loops?(song)

            @frame += 1
            return if @frame < @song_end
            return @ended = @playing if IR::Tunes.plays_once?(song)

            @frame = IR::Tunes.loop_frame(song)
            @song_end = song.total_frames
            if (exact = IR::Tunes.exact_loop(song))
              @phase = @loop_fraction
              @loop_fraction += exact.fraction
              @song_end = @frame + exact.whole + @loop_fraction / IR::Tunes::FRACTION_STEPS
              @loop_fraction %= IR::Tunes::FRACTION_STEPS
            end
            @events = passes(@playing).map(&:again)
            @cursors.fill(0)
            @fm_patches.clear
          end

          # A song whose parts loop each on its own (Audio::Music::PartLoop) has no song-wide frame to come round
          # on. Each part moves on its own frame, and at its own end goes back to the frame it loops from, with the
          # list it uses for the passes after the first. An FM part forgets the instrument its voice loaded, as a
          # song coming round does (#log_fm_instrument), but only on its own voice.
          def advance_part_frames(song)
            fms = 0
            song.voices.each_with_index do |part, number|
              channel = @first_fm_channel + (fms += 1) - 1 if IR::Tunes.part_kind(part) == :fm
              @part_frames[number] += 1
              next if @part_frames[number] < @part_ends[number]

              @part_frames[number] = part.own_loop.from_frame
              @part_ends[number] = part.own_loop.end_frame
              if (exact = part.own_loop.exact)
                @part_phases[number] = @part_fractions[number]
                @part_fractions[number] += exact.fraction
                @part_ends[number] = part.own_loop.from_frame + exact.whole + @part_fractions[number] / IR::Tunes::FRACTION_STEPS
                @part_fractions[number] %= IR::Tunes::FRACTION_STEPS
              end
              @events[number] = passes(@playing)[number].again
              @cursors[number] = 0
              @fm_patches.delete(channel)
            end
          end

          # The fall of a note struck in this time round: its first drop moved by where the loop's count stands now
          # against where it stood as the first time round started (IR::Tunes.fall_shift), so the drops land on the frames
          # of their own ticks on every time round.
          def shifted_fall(part, event)
            fall = IR::Tunes.said_fall(event)
            exact, phase = exact_and_phase(part)
            return fall unless fall && fall.steps.positive? && exact && part.places

            fall.with(after: fall.after + IR::Tunes.fall_shift(part.places.fetch(event.first, 0), exact, phase))
          end

          # The frame an event of +part+ on frame +frame+ is struck on in this time round: that frame, or one more or
          # less where the song keeps the fraction of a frame its loop has (IR::Tunes.due_frame).
          def due_frame(song, part, frame)
            exact, phase = exact_and_phase(part, song)
            return frame unless frame && exact && part.places

            IR::Tunes.due_frame(frame, part.places.fetch(frame, 0), exact, phase)
          end

          # How +part+ keeps the fraction of a frame its loop has, and where its count stood as this time round started:
          # the song's own, or the part's own where it loops on its own. Nil for neither.
          def exact_and_phase(part, song = @songs[@playing])
            return [nil, 0] unless song # a sound effect plays with no song
            return [IR::Tunes.exact_loop(song), @phase] unless part.own_loop

            [part.own_loop.exact, @part_phases[song.voices.index { |voice| voice.equal?(part) }]]
          end

          # The music volume has moved: every voice holding a note takes the new level — a square
          # voice by sounding the note again, since it takes a volume only as a note starts, and
          # the wave voice and a mixer voice simply, since they take one while they play. Either
          # way the voice is now at the new volume, which is what the log says.
          #
          # A recorded part's note is held only while its voice is still sounding it: the
          # recording may have run out, or the note be falling away after a rest, and neither of
          # those is the part's note any more.
          def apply_music_volume(level)
            return if level == @level

            @level = level
            @sounding.each do |voice, volume|
              next unless volume.positive?
              next if voice.is_a?(Integer) && lent?(voice)
              next if voice.is_a?(Array) && !@mixer.rescale_music(voice.last, IR::Tunes.scaled_volume(volume, level))

              log_loudness(voice, volume)
            end
          end

          # The console voice a part sounds on, if the console plays it itself — the square voices
          # counted from 1 in the order the parts are written (the block counts one), and the wave
          # and noise voices, of which there is one each. Nil for a part that plays a recording.
          def console_channel(kind)
            case kind
            when :square then yield
            when :wave then WAVE_CHANNEL
            when :noise then NOISE_CHANNEL
            end
          end

          # A note held on a voice, at the music volume in force: a console voice by its channel,
          # or a recorded part's mixer voice as [:mixer, lane], whose volume is a loudness out of
          # IR::Tunes::MIX_FULL. A rest is a volume of 0. A drum hit is not held: it rings and
          # fades by itself, so a new level waits for the next hit rather than striking this one
          # again.
          def record_note_volume(channel, volume)
            @sounding[channel] = volume
            log_loudness(channel, volume)
          end

          def log_loudness(channel, volume)
            @log << [:loudness, channel, IR::Tunes.scaled_volume(volume, @level)]
          end

          # A note on one of the mixer's voices: it starts from the top of recording +name+, at
          # +loudness+ out of IR::Tunes::MIX_FULL, shaped by +envelope+ (or the recording itself),
          # and a rest gives the voice back. True when the note got a voice, or the rest had one
          # to give back. A note that +glides+ strikes nothing: the part's sounding note carries on
          # at +frequency+, at +loudness+ where the glide names its own volume (+own_loudness+) and
          # at the loudness it had where it names none, and it is true when there was one. With +cuts+
          # the note takes the voice of the part's note before it (Audio::Score's +cuts_own_notes+).
          # +chip_envelope+, +fade_out+ and +pan+ go with a note struck (Mixer::Voice), and one that glides moves
          # to +pan+, or with nil stays where its part's note sat.
          def play_recorded_note(owner:, rank:, name:, frequency:, envelope:, loudness:, glides: false, own_loudness: false, cuts: false,
                                 chip_envelope: nil, fade_out: nil, pan: nil)
            return @mixer.release_music(owner) if frequency.zero?
            return @mixer.glide_music_note(owner, frequency, (loudness if own_loudness), pan) if glides

            !@mixer.start_music_note(owner: owner, rank: rank, name: name, frequency: frequency,
                                     loudness: loudness, envelope: envelope, cuts: cuts, chip_envelope: chip_envelope,
                                     fade_out: fade_out, pan: pan).nil?
          end

          # How loud a song's recorded note plays: its written volume as a mixer voice's
          # loudness, times the music volume in force when the game moves it. A sound effect's
          # note is not the music, and keeps its own.
          def song_loudness(volume, follows_level:)
            loudness = IR::Tunes.mix_loudness(volume)
            follows_level ? IR::Tunes.scaled_volume(loudness, @level) : loudness
          end

          # A song's note on the wave or noise voice. The console makes both sounds itself, so
          # there is nothing to mix and nothing to keep — the note is simply what the voice is
          # doing now, which is why a part here costs no mixer voice.
          #
          # Logged in the same shape the `wave` and `noise` verbs log a sound effect, because
          # they really are the same voice: a game that plays a hit while its drum part is
          # playing one gets whichever came last, and a test that reads the log sees exactly
          # that.
          #
          # The waveform is the note's own where it named one, and whether a hit rattles is the
          # note's own where it said (IR::Tunes.said_wave, IR::Tunes.said_metallic).
          def log_wave_or_noise(kind, part, event)
            frequency = event[1]
            if kind == :wave
              return @log << [:stop_wave] if frequency.zero?

              @log << [:wave, { shape: IR::Tunes.said_wave(part, event), frequency: frequency, volume: part.volume }]
            else
              return @log << [:noise, nil] if frequency.zero?

              @log << [:noise, { pitch: frequency, decay: part.decay,
                                 volume: part.volume, metallic: IR::Tunes.said_metallic(part, event) }]
            end
          end

          def passes(name) = @passes[name] ||= IR::Tunes.loop_passes(@songs[name])
        end
      end
    end
  end
end
