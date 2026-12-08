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

          # The effects' tempo count on a driver's wakes, and the share it adds until it next comes round
          # after a song's start, nought for the tempo.
          TempoCount = Data.define(:count, :share)

          def initialize(mixer:, log:)
            @mixer = mixer
            @log = log
            @songs = {}         # name -> :song node
            @lists = {}         # name -> the songs a song list holds, in order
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
            @swells = {}        # a square voice -> the song's swelling note it holds under the music volume (IR::Tunes::Swell)
            @effect_clock_step = nil # what the sound effects' timer adds a frame, nil for no timer (IR::Tunes.effect_clock_step)
            @effect_clock = 0        # ...and its count, from power-on
            @effect_tempo_step = nil # what the tempo adds on each interrupt of the driver's own, or nil (IR::Tunes.effect_tempo_step)
            @effect_tempo = 0        # ...and its count, from power-on
            @effect_count_at_song_start = nil # where a song's start sets the tempo count, or nil (#set_effect_tempo_counting)
            @tune_tempo_steps = nil  # what the tempo count adds while each song plays, by name, or nil for the effects' own
            @effect_tempo_now = 0    # ...and what it adds until it next comes round after a song's start, nought for the tempo
            @tick_on_first_interrupt = false # whether this frame's first interrupt holds a tick
            @starts_on_tick = false  # the driver keys an effect only on a tick (IR::Tunes.effects_start_on_tick?)
            @silent_stops_ticks = false # ...and skips its tick while the music is silent (IR::Tunes.silent_music_stops_ticks?)
            # This frame's wakes: its clock's count as it began, which wakes held a tick, and the music volume
            # the frame plays at (#effect_starts_on_wakes, #count_wakes).
            @frame_clock_start = 0
            @frame_ticked = []
            @frame_level = nil
            @effects_at_rows = [] # effects asked for at a row this pass: [list, which, share into the frame]
            @song_at_row = nil    # ...and the song, its share into the frame, while it is still the one named last
            @count_before_switch = TempoCount.new(count: 0, share: 0) # the tempo count and its share as a frame began, before a song's start set it
            @song_count_reset_pending = false # a song named at a row past its frame's last wake sets the count before the next frame's first
          end

          # The sound effects count their ticks on a timer that adds this a frame
          # (IR::Tunes.effect_clock_step), or on frames, for nil.
          attr_writer :effect_clock_step, :effect_tempo_step

          # How the tempo count on a driver's interrupt is counted: where a song's start sets it, in 65536ths
          # of a tick, or nil (IR::Tunes.effect_count_at_song_start), and what it adds while each song plays,
          # by the song's name, or nil where the effects keep a tempo of their own (IR::Tunes.tune_tempo_steps).
          def set_effect_tempo_counting(at_song_start:, tune_steps:)
            @effect_count_at_song_start = at_song_start
            @tune_tempo_steps = tune_steps
          end

          # The sound driver's habits that are not counts (Audio::SoundDriver): it keys an effect only on a
          # tick, and it skips its tick while the music is silent.
          def set_driver_habits(starts_on_tick:, silent_stops_ticks:)
            @starts_on_tick = starts_on_tick
            @silent_stops_ticks = silent_stops_ticks
          end

          # The name of the tune the player is on, or nil for none. It takes up what the program
          # named at the next frame, and drops a tune that played once on the frame after its end.
          attr_reader :playing

          # A `song`, `song_list` or `sound_effect_list` declaration was reached. Gathered up
          # front, like a func body, so naming one declared later still works.
          def declare(node) = @songs[node.name] = node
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
          # Asked for `this_frame: true`, it starts here rather than at the next frame: an effect of
          # a group waiting to be cut off is stopped here, and its first frame is played here, so
          # the next frame plays its second. No effect sounding, and not the tune, is moved on.
          def request_effect(list, which, this_frame: false)
            effects = @effect_lists[list] ||
                      raise(ProgramError, "play_sound_effect of undefined list #{list.inspect}")
            return unless which >= 0 && which < effects.length

            name = effects[which]
            group = group_of(name)
            current = group && @effects.find { |other| group_of(other) == group && effect_pending?(other) }
            if current
              return if priority_of(name) < priority_of(current)
              @asked.delete(current)
              @stopping << current
            end
            @asked << name
            start_effect_here(name) if this_frame
          end

          # An effect asked for at a screen row (`sent_after_rows:`), +share+ 65536ths of a wake into the frame
          # (IR::Tunes.row_share): kept until the pass ends, where the driver's next wake picks it up
          # (#take_up_requests_at_rows).
          def request_effect_at_row(list, which, share)
            @effects_at_rows << [list, which, share]
          end

          # ...and a song named at a row: named now, as `play_song` names it, and its start, if it is still the
          # one named last when the pass ends, taken up at the wake that row precedes.
          def request_song_at_row(name, share)
            request_song(name)
            @song_at_row = [name, share]
          end

          # ...a song by its place in a list. True when it named one.
          def request_song_at_row_in_list(list, which, share)
            named = request_song_at(list, which)
            @song_at_row = [@wanted, share] if named
            named
          end

          # Name the tune playing now. The player takes it up at the next frame, so this can be
          # written once or every frame, from a branch or a scene, and it is the same tune.
          def request_song(name)
            @songs[name] || raise(ProgramError, "play_song for undefined song #{name.inspect}")
            @song_at_row = nil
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

            @song_at_row = nil
            @wanted = songs[which]
            true
          end

          # A tune named `this_frame: true`, started where the game names it rather than at the
          # next frame: the catching up and the tune's first frame, here, so the next frame plays
          # its second. Sound effects are not moved on — they had this frame already. Naming the
          # tune already playing changes nothing, as it does at a frame. +level+ is the music
          # volume, as #advance is given it.
          def start_song_here(level:)
            play_song_frame(level) if switch_to_wanted_song && @playing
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
            @song_at_row = nil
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
          # In a game whose sound effects are on a timer (IR::Tunes.effect_clock_step), an effect asked
          # for starts at once, on the frame it is taken up, as a sound driver strikes an effect's
          # first note the moment it is told; from there it moves on only on the timer's ticks, each
          # tick as far as one tick, from the frame after (#play_effects_first_pass). A frame with
          # several ticks plays them in order (IR::Tunes, "Several ticks in one frame").
          def advance(level: nil)
            song_before = @playing
            @count_before_switch = TempoCount.new(count: @effect_tempo, share: @effect_tempo_now)
            switch_to_wanted_song
            @frame_level = level
            ticks = step_effect_clock(song_before)
            if @effect_tempo_step
              play_effects_on_wakes(level, effect_starts_on_wakes, ticks)
              return finish_frame
            end

            asked = @asked.uniq
            @asked.clear
            tune = @playing ? IR::Tunes.song_rank(@songs[@playing]) : -1
            above, below = ranked_effects.partition { |_, rank| rank > tune }
            play_effects_first_pass(above, asked, ticks)
            play_song_frame(level) if @playing
            play_effects_first_pass(below, asked, ticks)
            later = (above + below).reject { |name, _| @effect_clock_step && !@effect_tempo_step && asked.include?(name) }
            (ticks - 1).times { later.each { |name, rank| play_effect_frame(name, rank, []) } }
            finish_frame
          end

          # What every frame ends with: the notes that swell, wobble and step their shapes moved on.
          def finish_frame
            step_swells
            step_wobbles
            step_shapes
            @mixer.record_peak_voices
          end

          private

          # Whether the frame's first tick is too soon for an effect started on it: always, on the
          # effects' own timer; on the driver's interrupt (IR::Tunes.effect_tempo_step), where that tick
          # is on the first interrupt, the one it started on. Its later ticks are on later interrupts.
          def skips_started_effects_first_tick? = !@effect_tempo_step || @tick_on_first_interrupt

          # One side of the tune in the frame's first pass over the effects. Counted in frames, each
          # effect plays its frame, what was asked for starting. On a timer, what was asked for starts
          # at once, with what it cuts off of its group, and then, on a frame with a tick, every other
          # effect moves on that tick. One that has just started does not where the tick is too soon
          # after its start (#skips_started_effects_first_tick?): a sound driver never moves an effect
          # on in the moment it starts it. On its own timer that is every tick of the frame, so it moves
          # on from the next frame's ticks; on a driver's interrupt, only a tick on the interrupt it
          # started on.
          def play_effects_first_pass(side, asked, ticks)
            return side.each { |name, rank| play_effect_frame(name, rank, asked) } unless @effect_clock_step

            side.each { |name, rank| play_effect_frame(name, rank, asked) if asked.include?(name) || @stopping.include?(name) }
            side.each { |name, rank| play_effect_frame(name, rank, []) unless asked.include?(name) && skips_started_effects_first_tick? } if ticks.positive?
          end

          # The sound effects' timer moved on a frame: how many ticks the frame has, one on every frame
          # in a game whose effects count frames.
          def step_effect_clock(song_before = @playing)
            return 1 unless @effect_clock_step

            @frame_clock_start = @effect_clock
            @effect_clock += @effect_clock_step
            ticks = @effect_clock / IR::Tunes::CLOCK_MODULUS
            @effect_clock %= IR::Tunes::CLOCK_MODULUS
            @effect_tempo_step ? count_ticks_on_interrupts(ticks, song_before) : ticks
          end

          # With the tempo counted on the driver's own interrupt (IR::Tunes.effect_tempo_step), the frame's
          # +interrupts+ each add the tempo's step, and those whose count comes round hold a tick: how
          # many do, and whether the first is one of them.
          #
          # Each interrupt adds the tempo's step: the effects' own, or the song playing's, with nothing added
          # while none plays (+@tune_tempo_steps+); and after a song's start that set the count, the share it
          # set until the count next comes round (+@effect_tempo_now+).
          #
          # A song named at a row (`sent_after_rows:`) is picked up on the first wake past it: the wakes before
          # count as the song before it had them, and the song's start sets the count on that wake. Past the
          # frame's last wake, it sets it before the next frame's first.
          def count_ticks_on_interrupts(interrupts, song_before = @playing)
            change = song_change_wake(song_before, interrupts)
            @frame_ticked = []
            if change
              wake, saved = change
              @effect_tempo = saved.count
              @effect_tempo_now = saved.share
              @effect_tempo, @effect_tempo_now, before = count_wakes(@effect_tempo, @effect_tempo_now, [wake - 1, interrupts].min, tune_tempo(song_before))
              @frame_ticked.concat(before)
              @effect_tempo = @effect_tempo_now = @effect_count_at_song_start if @effect_count_at_song_start && @playing && wake <= interrupts
              @song_count_reset_pending = wake > interrupts
            end
            @effect_tempo, @effect_tempo_now, after = count_wakes(@effect_tempo, @effect_tempo_now, interrupts - @frame_ticked.length, tune_tempo(@playing))
            @frame_ticked.concat(after)
            @tick_on_first_interrupt = @frame_ticked.first == true
            @frame_ticked.count(true)
          end

          # Where a song named at a row this pass is picked up, and the count as it stood before the song's
          # start set it: [wake, [count, share]], or nil for a frame whose song changed with no row, or not at
          # all. A count the song's start left for the next frame is set before this frame's first.
          def song_change_wake(song_before, interrupts)
            if @song_count_reset_pending
              @song_count_reset_pending = false
              @effect_tempo = @effect_tempo_now = @effect_count_at_song_start if @effect_count_at_song_start && @playing
            end
            name, share = @song_at_row
            @song_at_row = nil
            return unless name && name == @playing && name != song_before

            [wake_after(share), @count_before_switch]
          end

          # What the tempo count adds on a wake while +song+ plays: the effects' own step, or the song's.
          def tune_tempo(song) = @tune_tempo_steps ? @tune_tempo_steps.fetch(song, 0) : @effect_tempo_step

          # The tempo count from +count+ (and +now+, its share from a song's start) over +wakes+ wakes adding
          # +tempo+: the count and share after, and which wakes held a tick. While the music is silent, a
          # driver that skips its tick then adds nothing (Audio::SoundDriver's +silent_music_stops_ticks+).
          def count_wakes(count, now, wakes, tempo)
            silent = @silent_stops_ticks && @frame_level&.zero?
            ticked = Array.new(wakes) do
              step = silent ? 0 : now.nonzero? || tempo
              count += step
              carried = count >= IR::Tunes::CLOCK_MODULUS && step.positive?
              count %= IR::Tunes::CLOCK_MODULUS
              now = 0 if carried
              carried
            end
            [count, now, ticked]
          end

          # The wake of this frame, counted from 1, that a request +share+ 65536ths of a wake into it comes
          # before (IR::Tunes.row_share): one past the frame's last when none does. The frame's first wake
          # is where its clock, from what the frame before left, first comes round.
          def wake_after(share) = ((@frame_clock_start + share) / IR::Tunes::CLOCK_MODULUS) + 1

          # The wake each sound effect asked for starts on this frame (IR::Tunes, "Requests at a row"). The
          # pass that asked ran in this frame, so a request sent at a row lands in it: the driver picks it up
          # on the first wake past the row, and an effect asked for with no row on the frame's first. A
          # driver that keys an effect only on a tick starts it on the first wake from there that holds one.
          # One whose wake is past the frame's waits for the next frame's first, as an effect asked for
          # then does. Two requests sent at rows reaching the port before one wake: the last sent is the one
          # heard.
          def effect_starts_on_wakes
            rows = @effects_at_rows
            @effects_at_rows = []
            plain = @asked.uniq
            from_rows = rows.group_by { |_, _, share| wake_after(share) }.to_h do |wake, requests|
              list, which, = requests.each_with_index.max_by { |(_, _, share), place| [share, place] }.first
              request_effect(list, which)
              [effect_named(list, which), wake]
            end
            asked = @asked.uniq
            @asked.clear
            asked.each_with_object({}) do |name, starts|
              plainly = plain.include?(name)
              start = starting_wake(plainly ? 1 : from_rows.fetch(name), plain: plainly)
              start ? starts[name] = start : @asked << name
            end
          end

          # ...the wake an effect asked for from +wake+ starts on, or nil to wait for the next frame. One asked
          # for with no row starts this frame even where the frame has no wake, as it always has.
          def starting_wake(wake, plain:)
            wakes = @frame_ticked.length
            return @frame_ticked.each_index.find { |at| at + 1 >= wake && @frame_ticked[at] }&.+(1) if @starts_on_tick
            return wake if wake <= wakes || plain && wake == 1

            nil
          end

          # The effect number +which+ of +list+ names, or nil for none.
          def effect_named(list, which)
            effects = @effect_lists.fetch(list)
            effects[which] if which >= 0 && which < effects.length
          end

          # How many of this frame's ticks come on wakes before +wake+.
          def ticks_before(wake) = @frame_ticked.first(wake - 1).count(true)

          # A frame of the sound effects on a driver's wakes. The frame's ticks are played in order, each a
          # walk of every effect: the first around the song, by rank, as a frame of one tick is, and each
          # later one after it. An effect starts just before the first tick on or after the wake it starts
          # on: with what was asked for at the frame's start where no tick comes before its wake, else just
          # before that tick's walk, or after the frame's last tick. A tick on the wake an effect starts on
          # does not move it on; every tick after does.
          def play_effects_on_wakes(level, starts, ticks)
            tune = @playing ? IR::Tunes.song_rank(@songs[@playing]) : -1
            above, below = ranked_effects.partition { |_, rank| rank > tune }
            tick_wakes = @frame_ticked.each_index.select { |at| @frame_ticked[at] }.map { |at| at + 1 }
            first = starts.select { |_, wake| ticks_before(wake).zero? }
            play_side_on_wakes(above, first, tick_wakes.first)
            play_song_frame(level) if @playing
            play_side_on_wakes(below, first, tick_wakes.first)
            (1...ticks).each do |ordinal|
              joining = starts.select { |_, wake| ticks_before(wake) == ordinal }
              ranked_effects.each { |name, rank| play_effect_frame(name, rank, [name]) if joining.key?(name) }
              ranked_effects.each { |name, rank| play_effect_frame(name, rank, []) unless joining[name] == tick_wakes[ordinal] }
            end
            last = ticks.positive? ? starts.select { |_, wake| ticks_before(wake) == ticks } : {}
            ranked_effects.each { |name, rank| play_effect_frame(name, rank, [name]) if last.key?(name) }
          end

          # One side of the tune in the frame's first walk: what starts before the first tick, and what a
          # group cuts off, and then, on a frame with a tick, every effect moved on, but one started on the
          # tick's own wake.
          def play_side_on_wakes(side, first, first_tick)
            side.each { |name, rank| play_effect_frame(name, rank, first.keys) if first.key?(name) || @stopping.include?(name) }
            return unless first_tick

            side.each { |name, rank| play_effect_frame(name, rank, []) unless first[name] == first_tick }
          end

          def play_song_frame(level)
            apply_music_volume(level) if level
            return if @held

            song = @songs[@playing]
            rank = IR::Tunes.song_rank(song)
            recorded = 0
            squares = 0
            fms = 0
            song.voices.each_with_index do |part, number|
              kind = IR::Tunes.part_kind(part)
              lane = kind == :recorded ? (recorded += 1) - 1 : nil
              channel = kind == :fm ? IR::Tunes::FM_CHANNEL + (fms += 1) - 1 : console_channel(kind) { squares += 1 }
              event = @events[number][@cursors[number]]
              offset, frequency, instrument, volume, envelope = event
              next unless due_frame(song, part, offset) == (part.own_loop ? @part_frames[number] : @frame)

              # A voice a sound effect holds with a higher rank, or a mixer with no voice this note
              # can have: the part carries on in time, silent here, and is heard again from its
              # next note once there is one.
              shared = !channel.nil?
              sounds = sounds?(kind, part, event)
              # A voice a sound effect has sounded on, under a driver whose effects keep it from the song
              # until the song starts again: the part carries on in time, silent there for good.
              if shared && song.effects_take_voices && @taken_from_song.include?(channel)
                @cursors[number] += 1
                next
              end
              heard = if shared
                        claim_channel(channel, rank, sounds: sounds)
                      elsif lane
                        # A rest is heard whether or not the part still had a voice to give back.
                        play_recorded_note(owner: lane, rank: rank, name: instrument || part.instrument,
                                           frequency: sounds ? frequency : 0, envelope: envelope || part.envelope,
                                           loudness: song_loudness(volume || part.volume, follows_level: !level.nil?),
                                           glides: IR::Tunes.glides?(event), own_loudness: !volume.nil?) ||
                          !sounds
                      else
                        true
                      end
              unless heard
                @cursors[number] += 1
                next
              end

              @log << [:note, @playing, frequency]
              log_fm_instrument(channel, part, event) if kind == :fm && sounds
              set_voice(channel, @playing, part, event) if shared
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
            return if @fm_patches[channel] == instrument

            @fm_patches[channel] = instrument
            @log << [:instrument, channel, instrument]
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
                                          fall: (fall_this_round(part, event) if frequency.positive?))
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

          # Every square note that steps its shape given the shape of the frame it is on, at the end of
          # the player's frame and the voices in order, after the wobbles (Audio::Duty says how a note
          # steps them): the note's first frame its first shape, and on. The shape is written every
          # frame, so a held note sounded again at a new music volume, in its first shape, is back in
          # its frame's before the frame is heard. Logged as [:duty, channel, shape] when it changes.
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

          # An effect asked for `this_frame: true`, started where it is asked, with every effect of
          # a group waiting to be cut off cut off here too — in rank order, the order a frame takes
          # them in, so a cut-off effect that outranks the new one has let go of its voices before
          # the new one's first frame asks for them. Itself cut off (asked again), it stops as it
          # starts.
          def start_effect_here(name)
            @asked.delete(name)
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
              if lane
                heard = play_recorded_note(owner: [name, lane], rank: rank, name: instrument || part.instrument, cuts: song.cuts_own_notes,
                                           frequency: sounds?(kind, part, event) ? frequency : 0,
                                           envelope: envelope || part.envelope,
                                           loudness: IR::Tunes.mix_loudness(volume || part.volume),
                                           glides: IR::Tunes.glides?(event), own_loudness: !volume.nil?)
                @log << [:note, name, frequency] if heard
                next
              end
              sounds = song.keeps_voices || sounds?(kind, part, event)
              next unless claim_channel(channel, rank, sounds: sounds)

              @taken_from_song << channel if sounds && !@taken_from_song.include?(channel)
              @sounding.delete(channel) # the song's note there, if it had one, is gone
              @log << [:note, name, frequency]
              set_voice(channel, name, part, event)
              log_wave_or_noise(kind, part, event) unless kind == :square
            end
            run.frame += 1
          end

          # Is this effect its group's one now: asked for — even when it is stopping first, to start
          # again — or sounding and not stopping? It is still sounding on the frame after its last,
          # until the player lets it go.
          def effect_pending?(name) = @asked.include?(name) || (@running.key?(name) && !@stopping.include?(name))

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
            @effect_tempo = @effect_tempo_now = @effect_count_at_song_start if @playing && @effect_count_at_song_start
            @frame = 0
            @song_end = @playing ? @songs[@playing].total_frames : 0
            @loop_fraction = IR::Tunes.exact_loop(@songs[@playing])&.first_fraction || 0 if @playing
            @phase = IR::Tunes.exact_loop(@songs[@playing])&.start_fraction || 0 if @playing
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
              channel = IR::Tunes::FM_CHANNEL + (fms += 1) - 1 if IR::Tunes.part_kind(part) == :fm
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
          def fall_this_round(part, event)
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
          def play_recorded_note(owner:, rank:, name:, frequency:, envelope:, loudness:, glides: false, own_loudness: false, cuts: false)
            return @mixer.release_music(owner) if frequency.zero?
            return @mixer.glide_music_note(owner, frequency, (loudness if own_loudness)) if glides

            !@mixer.start_music_note(owner: owner, rank: rank, name: name, frequency: frequency,
                                     loudness: loudness, envelope: envelope, cuts: cuts).nil?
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
