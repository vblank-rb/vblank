# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Whether the sound program (Runtime::SoundProgram) can do the dearest wake a game's sound
        # effects can ask of it, worked out before the game is built, in the SPC700's cycles
        # (#fits?). A game that does not fit stays on the console's own player
        # (Lowering::Sound.sound_program?).
        #
        # ### Two sums
        #
        # The program works out what each voice does and writes it first (SoundProgram, "Voices
        # first"), so a note keys once the asks are decided and the voices worked out, however many
        # effects the walk then passes. The key-on's sum (#key_on) is that work at its dearest: every
        # key-on within the design's budget of its blank's first word (KEY_ON_CYCLES). The wake's
        # sum (#wake) is all of it, the walk too: it must end before the next blank's first word to
        # the sound unit (WAKE_CYCLES), or that blank's mark comes late. A game fits where both do.
        #
        # ### Why no timing of asks can beat them
        #
        # The wake is a sum, each part at its dearest: the key-on's (the mark and every word of asks
        # decided, the voices worked out and written), each effect walked at the dearest of its
        # frames (its start, any later step, or its end, and for an effect of a group its end and
        # its start together, cut off and asked again), and the song's frame. A game can ask its
        # effects in any order on any pass, so in some wake each can be at its dearest at once; the
        # sum takes them all there. Facts of the walk (Reference::Player#blank_wake,
        # #claim_channel) keep it from counting what cannot happen together, and each holds whatever
        # was asked: each voice keys at most one note a wake, the highest ranked that takes it, so a
        # note heard is counted once a voice (HEARD), and once more for each effect with a rest,
        # which gives its voice back; each voice is let go of at most once a wake, by its holder
        # (RELEASE); and only an effect the voices' work looked at has a step some event of which
        # takes its voice, so only those pay for their events (EVENT). The key-on's sum takes the
        # same care, and says how in "What the voices' work can cost", below.
        #
        # ### A song switched to, and the music volume
        #
        # A wake that switches songs copies the new song's opening in before the voices' work
        # (#switch_cycles), and any pass can ask effects as it names a new song, so every game with
        # a song counts it. The song's parts due were read at the end of the wake before
        # (READ_AHEAD), so the voices' work only claims their voices (KEY_SONG_CLAIM). In a game
        # that sets the music volume a song's note is written at its level (KEY_WRITE_LEVEL). A
        # voice an effect plays on is written at the dearer of an effect's note (KEY_WRITE) and a
        # song's, any other at a song's.
        #
        # ### A game with no effects
        #
        # Such a game works its voices out first too, from its song's parts alone (SoundProgram's
        # voice_writes_planned), so the same sums hold it, with no asks, looks or effects walked.
        #
        # ### The cycles
        #
        # Each figure but WAKE_CYCLES's margin is the program's cost of one step, measured in bsnes
        # with marks written to an unused DSP register at the wake's steps and rounded up;
        # test_snes_sound_program_cost.rb holds the key-on's sum to bsnes's latest key-on for its
        # dearest shapes, and each part of the wake's sum (#wake_parts) to that phase of the wake,
        # timed by the program's phase marks (SoundProgram, "Phase marks, for measuring").
        class EffectWakeCost
          FRAME_CYCLES = 17_040   # The SPC700's cycles between two blanks (1.024 MHz over about 60 frames a second)
          WAKE_CYCLES = 16_800    # The most a wake may take: ended before the next blank's first word, with room to spare
          CYCLES_A_SAMPLE = 32    # The SPC700's cycles a sample of the DSP's (1.024 MHz over 32,000 samples a second)

          # The walk, after the key-on's work (below).
          WALK = 60          # Each effect walked by in the wake
          START = 360        # An effect's start: its state, its log entry, its first step read past
          STEP = 360         # A later step of one
          EVENT = 60         # Each event of a step some event of which takes its voice, as one that loses it
          HEARD = 470        # A note or rest heard, its voice taken and its log entry, once a voice
          ENDED = 200        # An effect's end or cut, its voices aside
          RELEASE = 200      # A voice let go of and logged, once a voice
          SONG = 400         # The song's frame, its parts aside
          SONG_PART = 600    # Each part of the song, its event heard
          STEPS = 1_600      # The voices' wobbles and shapes stepped at the end of a wake, both squares and the wave turning
          READ_AHEAD = 60        # The song's parts due at the next wake read at the end of this one (voices_songs)
          READ_AHEAD_PART = 345  # ...each part, its commands read, at a wake where it turns back to its start: its way back and its event's volume

          KEY_ON_CYCLES = 149 * CYCLES_A_SAMPLE # The design's budget: every key-on within 149 samples of its blank's first word

          # The key-on's sum, in the order the wake does them: from the blank's first word to the
          # asks decided, the voices worked out, and every voice written.
          KEY_MARK = 100          # From the blank's first word to the wake
          KEY_TURN = 110          # ...each word of asks taken in before the mark
          KEY_DECIDE = 40         # Deciding the asks taken in, with nothing in them
          KEY_DECIDE_WORD = 200   # ...each word taken in, marked for the voices' work
          KEY_FREE_WORD = 110     # ...and each holding effects of no group, the voices their first steps play on
          KEY_DECIDE_GROUP = 150  # ...each group asked, weighed against its pending one
          KEY_CUT = 200           # ...and that pending one cut off, its word marked
          KEY_SWITCH = 220        # A song switched to: the one before let go, its opening's bytes but its parts' copied
          SWITCH_LOGGED = 290     # ...and the songs stopped and started logged, after the voices are written (frame_switch_logged), at most 127 cycles an entry
          KEY_SWITCH_PART = 72    # ...each part's eight bytes of the opening, at most nine cycles a byte
          KEY_SWITCH_LEVEL = 40   # ...and its four bytes more in a game that sets the music volume, and its voice's part
          KEY_SWITCH_STEPS = 140  # ...and in a game whose notes wobble or step their shapes, every voice's stopped
          KEY_VOICES = 140        # The voices' work begun, the song held or not
          KEY_SCAN_WORD = 130     # Each word of effects marked, looked through
          KEY_PASS = 50           # ...each effect marked in a word looked through, weighed against the voices unsettled
          KEY_UNSETTLED = 70      # The voices unsettled worked out again at an effect's rank, or below it
          KEY_LOOK = 110          # An effect looked at
          KEY_LOOK_EVENT = 140    # ...each event of its step taking its voice
          KEY_RELEASE = 110       # ...the voices it holds let go of, at its end or cut off
          KEY_SONG_CLAIM = 120    # Each part of the song taking its voice
          KEY_WRITES = 160        # The voices written, each looked at
          KEY_WRITE = 320         # ...each voice an effect plays on, an effect's note's registers and its key-on, or a song's
          KEY_WRITE_SONG = 250    # ...each voice only the song plays on, its note's registers and its key-on
          KEY_WRITE_LEVEL = 150   # ...and in a game that sets the music volume, a song's note at its level
          # The bound passed over (::passing_over); fiber-local (Thread.current[]), as tests run side by side
          PASSED_OVER = :vblank_snes_effect_bound_passed_over

          # Builds made inside the block put a game on the sound program whatever its effects cost.
          # For a test alone, which plays a game over the bound on the program to measure it there or
          # to see the late wake reported.
          def self.passing_over
            before = Thread.current[PASSED_OVER]
            Thread.current[PASSED_OVER] = true
            yield
          ensure
            Thread.current[PASSED_OVER] = before
          end

          # Whether builds here pass the bound over (::passing_over).
          def self.passed_over? = Thread.current[PASSED_OVER] == true

          # The cost of +program+'s dearest wake: its songs, its effects' lists, and whether it sets
          # the music volume.
          def self.from_program(program)
            songs = IR::Tunes.declared_songs(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            new(songs, lists, levels: Music.follows_level?(program))
          end

          # +levels+ for a game that sets the music volume (Music.follows_level?).
          def initialize(songs, lists, levels: false)
            plan = EffectPlan.new(songs, lists)
            effect_names = lists.flat_map(&:effects)
            effect_songs = plan.effects.map { |effect| songs.fetch(effect.song_number - 1) }
            words = (plan.effects.size + 7) / 8
            groups = effect_songs.filter_map(&:group).uniq.size
            tunes = songs.reject { |song| effect_names.include?(song.name) }
            steps = songs.any? { |song| song.voices.any? { |part| part.events.any? { |event| stepping_event?(part, event) } } }
            song_parts = tunes.map { |song| song.voices.size }.max || 0
            voices = voices_played(songs)
            effect_voices = voices_played(effect_songs)
            free_words = plan.effects.each_with_index.select { |effect, _| effect.group.zero? }.map { |_, number| number / 8 }.uniq.size
            @key_on_parts = key_on_parts_for(effect_songs, [words, free_words], groups, [song_parts, levels, steps], voices, effect_voices)
            @wake_parts = [key_on, song_parts.zero? ? 0 : SWITCH_LOGGED, walk_cycles(effect_songs, voices, effect_voices) + SONG + (song_parts * SONG_PART),
                           steps ? STEPS : 0, READ_AHEAD + (song_parts * READ_AHEAD_PART)]
          end

          # The dearest wake's cycles, in the order the wake comes to them: the key-on's (to every
          # voice written), the switch's log entries, the walk (every effect and the song's frame),
          # the voices' wobbles and shapes stepped, and the song's parts due next read ahead. Each
          # is the dearest that phase can be at any wake.
          attr_reader :wake_parts

          def wake = @wake_parts.sum

          # The latest key-on's cycles from its blank's first word, in the order the wake comes to
          # them: the mark and its turns, the asks decided, a switch to a song, the voices' work begun,
          # the effects looked through and the song's parts claimed, and the voices written.
          attr_reader :key_on_parts

          def key_on = @key_on_parts.sum

          def fits? = wake <= WAKE_CYCLES && key_on <= KEY_ON_CYCLES

          private

          # ### What the voices' work can cost
          #
          # The program looks at an effect only where it can change a voice not yet held above its
          # rank (SoundProgram, "Voices first"), and passes over any other in a few instructions. A
          # voice once held above the rank reached stays so for every effect after it. So a look
          # is one of three kinds:
          #
          # - It keys a note on a voice not yet held, which then settles. The voices of one step
          #   are its events' own, one an event, and every one it keys settles; so another look of
          #   this kind after it needs a voice none before it had an event on, and every look of
          #   this kind but the last has fewer events than the voices effects play on. Each settles a
          #   voice of its own, one its effect plays on, so the looks of this kind are at most a
          #   matching of effects to the voices they play on (#matched): four one-note effects on
          #   one voice key that voice once between them.
          # - It lets go of the voices the effect holds, at its end or cut off (and an effect of a
          #   group cut off and asked again plays its first step too). Each voice has one holder,
          #   so these too are at most a matching of effects to their voices.
          # - It plays only rests: at most one for each effect with a rest.
          #
          # The dearest of each kind are counted, and no effect more than once. A word of effects is looked through one by one
          # only for a look, or where a voice is found held above, and is otherwise passed over
          # whole. +voices+ are those the game plays on, and +effect_voices+ those its effects play
          # on.
          def key_on_parts_for(effect_songs, (words, free_words), groups, (song_parts, levels, steps), voices, effect_voices)
            resting = resting(effect_songs)
            stepped = effect_songs.map { |song| KEY_LOOK + (most_events(song) * KEY_LOOK_EVENT) }.sort.reverse
            fewer = effect_songs.map { |song| KEY_LOOK + ([most_events(song), effect_voices - 1].min * KEY_LOOK_EVENT) }.sort.reverse
            own = effect_songs.map { |song| own_voices(song) }
            steps_looked = effect_songs.map { |song| KEY_LOOK + (most_events(song) * KEY_LOOK_EVENT) }
            releases = effect_songs.map { |song| KEY_LOOK + KEY_RELEASE + (song.group ? most_events(song) * KEY_LOOK_EVENT : 0) }
            keyed = [(stepped.first || 0) + fewer.first([[effect_voices, effect_songs.size].min - 1, 0].max).sum, matched(steps_looked, own)].min
            released = [releases.max([effect_voices, effect_songs.size].min).sum, matched(releases, own)].min
            rested = resting.sum { |song| KEY_LOOK + (most_events(song) * KEY_LOOK_EVENT) }
            rests = effect_songs.map { |song| resting.include?(song) }
            looks = [looks_at_most(effect_songs, effect_voices), (2 * matched([1] * effect_songs.size, own)) + resting.size,
                     looked_once([1] * effect_songs.size, [1] * effect_songs.size, rests, own)].min
            # An effect is looked at once a wake at most, so no more than the dearest of its looks
            # each, for as many effects as are looked at.
            each_once = effect_songs.map do |song|
              step = KEY_LOOK + (most_events(song) * KEY_LOOK_EVENT)
              [step, KEY_LOOK + KEY_RELEASE + (song.group ? step - KEY_LOOK : 0)].max
            end
            looked = [keyed + released + rested, each_once.max(looks).sum, looked_once(steps_looked, releases, rests, own)].min
            song_write = KEY_WRITE_SONG + (levels ? KEY_WRITE_LEVEL : 0)
            passed = [effect_songs.size, 8 * [words, (2 * effect_voices) + resting.size].min].min
            [KEY_MARK + (words * KEY_TURN),
             KEY_DECIDE + (words * KEY_DECIDE_WORD) + (free_words * KEY_FREE_WORD) + (groups * (KEY_DECIDE_GROUP + KEY_CUT)),
             switch_cycles(song_parts, levels, steps),
             KEY_VOICES,
             (words * KEY_SCAN_WORD) + (passed * KEY_PASS) + ((effect_voices + (2 * looks) + 1) * KEY_UNSETTLED) + looked +
               (song_parts * KEY_SONG_CLAIM),
             KEY_WRITES + (effect_voices * [KEY_WRITE, song_write].max) + ((voices - effect_voices) * song_write)]
          end

          # A wake that switches songs (Runtime::SoundProgram's frame_switch, a game's first song
          # included) lets the one before go and copies the new one's opening in before the voices'
          # work, so it is part of the key-on's wait wherever the game has a song to switch to.
          # +song_parts+ is the most parts a song has, and +steps+ whether any note wobbles or
          # steps its shape, which the switch stops on every voice.
          def switch_cycles(song_parts, levels, steps)
            return 0 if song_parts.zero?

            KEY_SWITCH + (song_parts * (KEY_SWITCH_PART + (levels ? KEY_SWITCH_LEVEL : 0))) + (steps ? KEY_SWITCH_STEPS : 0)
          end

          # The most +costs+ (one an effect, in +own+'s order) add to where each is charged to a
          # voice of its own, one of the effect's (+own+): a matching of effects to voices, worked
          # out over the sets of voices taken, as there are only four.
          def matched(costs, own)
            best = { 0 => 0 }
            costs.zip(own).each do |cost, voices|
              best.to_a.each do |taken, sum|
                voices.each do |voice|
                  next if taken[voice] == 1

                  more = taken | (1 << voice)
                  best[more] = [best.fetch(more, 0), sum + cost].max
                end
              end
            end
            best.values.max
          end

          # The most the looks of the voices' work add to, each effect looked at once at most ("What
          # the voices' work can cost"), in +own+'s order: its step (+steps+) where it keys a voice of
          # its own that no look before settled, its release (+releases+) where it lets go of a voice
          # of its own that no other look let go of, or, where it has a rest (+rests+), its step
          # playing only rests. Worked out over the sets of voices settled and let go of, as there
          # are only four.
          def looked_once(steps, releases, rests, own)
            best = { [0, 0] => 0 }
            steps.each_index do |effect|
              best.to_a.each do |(settled, freed), sum|
                looks = own[effect].flat_map do |voice|
                  [([settled | (1 << voice), freed, steps[effect]] if settled[voice].zero?),
                   ([settled, freed | (1 << voice), releases[effect]] if freed[voice].zero?)]
                end
                looks << [settled, freed, steps[effect]] if rests[effect]
                looks.compact.each { |now_settled, now_freed, cost| best[[now_settled, now_freed]] = [best.fetch([now_settled, now_freed], 0), sum + cost].max }
              end
            end
            best.values.max
          end

          # The voices +song+'s parts play on, by number (Reference::Player#console_channel): its
          # squares the first two, the wave voice and the noise voice.
          def own_voices(song)
            kinds = song.voices.map { |part| IR::Tunes.part_kind(part) }
            (0...[kinds.count(:square), 2].min).to_a + (kinds.include?(:wave) ? [2] : []) + (kinds.include?(:noise) ? [3] : [])
          end

          # How many of the chip's voices +songs+ play on: a square for each square part of the song
          # with the most, the wave voice and the noise voice where any part plays them
          # (Reference::Player#console_channel).
          def voices_played(songs)
            kinds = songs.map { |song| song.voices.map { |part| IR::Tunes.part_kind(part) } }
            squares = kinds.map { |parts| parts.count(:square) }.max || 0
            [squares, 2].min + (kinds.flatten.include?(:wave) ? 1 : 0) + (kinds.flatten.include?(:noise) ? 1 : 0)
          end

          # The most events +song+ has on one frame.
          def most_events(song) = song.voices.flat_map { |part| part.events.map(&:first) }.tally.values.max || 0

          def stepping_event?(part, event) = !IR::Tunes.said_vibrato(part, event).nil? || IR::Tunes.said_duty(part, event)&.steps?

          # The effects of +effect_songs+ with a rest.
          def resting(effect_songs) = effect_songs.select { |song| song.voices.any? { |part| part.events.any? { |event| !event[1].to_i.positive? } } }

          # The most effects the voices' work looks at ("What the voices' work can cost").
          def looks_at_most(effect_songs, effect_voices) = [effect_songs.size, (2 * effect_voices) + resting(effect_songs).size].min

          # The walk after the voices are written: every effect walked by at its dearest frame (its
          # start, a later step or its end, or for an effect of a group its end and its start in one
          # frame: cut off as it sounds and asked again, effect_frame finishes it and starts it); the
          # events of a step some event of which takes its voice, as ones that lose it, which only an
          # effect the voices' work looked at plays (the walk passes every other step's events whole,
          # SoundProgram's effect_keyed); a note or rest heard once a voice, and once more for each
          # effect with a rest, which gives its voice back; and a voice let go of once a voice.
          def walk_cycles(effect_songs, voices, effect_voices)
            stepped = effect_songs.map { |song| most_events(song) * EVENT }.max(looks_at_most(effect_songs, effect_voices)).sum
            walked = effect_songs.sum { |song| WALK + (song.group ? [START + ENDED, STEP].max : [START, STEP, ENDED].max) }
            walked + stepped +
              ((voices + resting(effect_songs).size) * HEARD) + (voices * RELEASE)
          end
        end
      end
    end
  end
end
