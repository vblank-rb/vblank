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
        # The wake is a sum, each part at its dearest: the mark and every word of asks decided, the
        # voices worked out with every effect looked at, every voice written, each effect walked at
        # the dearest of its frames (its start, any later step, or its end), and the song's frame. A
        # game can ask its effects in any order on any pass, so in some wake each can be at its
        # dearest at once; the sum takes them all there. Two facts of the walk
        # (Reference::Player#blank_wake, #claim_channel) keep it from counting what cannot happen
        # together, and each holds whatever was asked: each voice keys at most one note a wake, the
        # highest ranked that takes it, so a note heard is counted once a voice (HEARD) and every
        # other event as one that loses its voice; and each voice is let go of at most once a wake,
        # by its holder, so a voice given back is counted once a voice too (RELEASE).
        #
        # The key-on's sum takes the same care, and says how in "What the voices' work can cost",
        # below.
        #
        # ### The cycles
        #
        # Each figure but STEPS and WAKE_CYCLES's margin is the program's cost of one step,
        # measured in bsnes with marks written to an unused DSP register at the wake's steps and
        # rounded up; test_snes_sound_program_cost.rb holds the key-on's sum to bsnes's latest
        # key-on for its dearest shapes.
        class EffectWakeCost
          FRAME_CYCLES = 17_040   # The SPC700's cycles between two blanks (1.024 MHz over about 60 frames a second)
          WAKE_CYCLES = 16_800    # The most a wake may take: ended before the next blank's first word, with room to spare
          CYCLES_A_SAMPLE = 32    # The SPC700's cycles a sample of the DSP's (1.024 MHz over 32,000 samples a second)

          MARK = 70          # From the blank's first word to the wake
          TURN = 110         # Each word of asks taken in before the mark
          DECIDE = 40        # Deciding the asks taken in, with nothing in them
          DECIDE_WORD = 120  # ...each word taken in
          DECIDE_GROUP = 260 # ...each group asked, weighed against its pending one
          VOICES = 1_200     # The voices worked out with no effect to look at, the song's parts looked at
          SCAN_WORD = 100    # ...each word of effects looked through
          LOOK = 300         # ...each effect looked at
          LOOK_EVENT = 80    # ...each of its events taking its voice
          WRITE = 320        # Each voice's note written, its registers and its key-on
          WALK = 60          # Each effect walked by in the wake
          START = 420        # An effect's start: its state, its log entry, its first step
          STEP = 300         # A later step of one
          EVENT = 110        # Each event of a step, as one that loses its voice
          HEARD = 260        # A note or rest heard, its voice taken and its log entry, once a voice
          ENDED = 200        # An effect's end or cut
          RELEASE = 180      # A voice let go of and logged, once a voice
          SONG = 400         # The song's frame, its parts aside
          SONG_PART = 600    # Each part of the song, its event heard
          STEPS = 1_000      # The voices' wobbles and shapes stepped at the end of a wake; no measurement yet

          KEY_ON_CYCLES = 149 * CYCLES_A_SAMPLE # The design's budget: every key-on within 149 samples of its blank's first word

          # The key-on's sum, in the order the wake does them: from the blank's first word to the
          # asks decided, the voices worked out, and every voice written.
          KEY_MARK = 100          # From the blank's first word to the wake
          KEY_TURN = 110          # ...each word of asks taken in before the mark
          KEY_DECIDE = 40         # Deciding the asks taken in, with nothing in them
          KEY_DECIDE_WORD = 150   # ...each word taken in
          KEY_DECIDE_GROUP = 150  # ...each group asked, weighed against its pending one
          KEY_CUT = 150           # ...and that pending one cut off
          KEY_VOICES = 200        # The voices' work begun, the song held or not
          KEY_SONG_PART = 400     # ...each part of the song, its commands read and its event looked at
          KEY_SCAN_WORD = 100     # Each word of effects looked through
          KEY_PASS = 50           # ...each effect marked in a word looked through, weighed against the voices unsettled
          KEY_UNSETTLED = 70      # The voices unsettled worked out again at an effect's rank, or below it
          KEY_LOOK = 110          # An effect looked at
          KEY_LOOK_EVENT = 140    # ...each event of its step taking its voice
          KEY_RELEASE = 110       # ...the voices it holds let go of, at its end or cut off
          KEY_SONG_CLAIM = 100    # Each part of the song taking its voice
          KEY_WRITES = 160        # The voices written, each looked at
          KEY_WRITE = 340         # ...each voice the game plays on, its note's registers and its key-on

          PASSED_OVER = :vblank_snes_effect_bound_passed_over # Thread-local, as tests run side by side: the bound passed over (::passing_over)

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

          def self.of(program)
            songs = IR::Tunes.declared_songs(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            new(songs, lists)
          end

          def initialize(songs, lists)
            plan = EffectPlan.new(songs, lists)
            effect_names = lists.flat_map(&:effects)
            effect_songs = plan.effects.map { |effect| songs.fetch(effect.song_number - 1) }
            words = (plan.effects.size + 7) / 8
            groups = effect_songs.filter_map(&:group).uniq.size
            tunes = songs.reject { |song| effect_names.include?(song.name) }
            steps = songs.any? { |song| song.voices.any? { |part| part.events.any? { |event| stepping_event?(part, event) } } }
            voices = DSPWrites::CHANNEL_VOICES.size
            song_parts = tunes.map { |song| song.voices.size }.max || 0
            @wake = MARK + (words * (TURN + DECIDE_WORD + SCAN_WORD)) + DECIDE + (groups * DECIDE_GROUP) + VOICES +
                    (voices * (WRITE + HEARD + RELEASE)) + effect_songs.sum { |song| dearest(song) } +
                    SONG + (song_parts * SONG_PART) + (steps ? STEPS : 0)
            @key_on_parts = key_on_steps(effect_songs, words, groups, song_parts, voices_played(songs), voices_played(effect_songs))
          end

          # The dearest wake's cycles.
          attr_reader :wake

          # The latest key-on's cycles from its blank's first word, in the order the wake comes to
          # them: the mark and its turns, the asks decided, the voices' work begun with the song's
          # parts looked at, the effects looked through, and the voices written.
          attr_reader :key_on_parts

          def key_on = @key_on_parts.sum

          def fits? = @wake <= WAKE_CYCLES && key_on <= KEY_ON_CYCLES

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
          #   this kind but the last has fewer events than the voices effects play on. There are at
          #   most as many as those voices.
          # - It lets go of the voices the effect holds, at its end or cut off (and an effect of a
          #   group cut off and asked again plays its first step too). Each voice has one holder,
          #   so there are at most as many as the voices effects play on.
          # - It plays only rests: at most one for each effect with a rest.
          #
          # The dearest of each kind are counted. A word of effects is looked through one by one
          # only for a look, or where a voice is found held above, and is otherwise passed over
          # whole. +voices+ are those the game plays on, and +effect_voices+ those its effects play
          # on.
          def key_on_steps(effect_songs, words, groups, song_parts, voices, effect_voices)
            resting = effect_songs.select { |song| song.voices.any? { |part| part.events.any? { |event| !event[1].to_i.positive? } } }
            stepped = effect_songs.map { |song| KEY_LOOK + (most_events(song) * KEY_LOOK_EVENT) }.sort.reverse
            fewer = effect_songs.map { |song| KEY_LOOK + ([most_events(song), effect_voices - 1].min * KEY_LOOK_EVENT) }.sort.reverse
            keyed = (stepped.first || 0) + fewer.first([[effect_voices, effect_songs.size].min - 1, 0].max).sum
            released = effect_songs.map { |song| KEY_LOOK + KEY_RELEASE + (song.group ? most_events(song) * KEY_LOOK_EVENT : 0) }
                                   .max([effect_voices, effect_songs.size].min).sum
            rested = resting.sum { |song| KEY_LOOK + (most_events(song) * KEY_LOOK_EVENT) }
            looks = [effect_songs.size, (2 * effect_voices) + resting.size].min
            looked = keyed + released + rested
            passed = [effect_songs.size, 8 * [words, (2 * effect_voices) + resting.size].min].min
            [KEY_MARK + (words * KEY_TURN),
             KEY_DECIDE + (words * KEY_DECIDE_WORD) + (groups * (KEY_DECIDE_GROUP + KEY_CUT)),
             KEY_VOICES + (song_parts * KEY_SONG_PART),
             (words * KEY_SCAN_WORD) + (passed * KEY_PASS) + ((effect_voices + (2 * looks) + 1) * KEY_UNSETTLED) + looked +
               (song_parts * KEY_SONG_CLAIM),
             KEY_WRITES + (voices * KEY_WRITE)]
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

          # An effect of +song+ at its dearest: looked at, walked by, and its start, its dearest later
          # step or its end, each event as one that loses its voice.
          def dearest(song)
            frames = song.voices.flat_map { |part| part.events.map(&:first) }.tally
            most = frames.values.max || 0
            LOOK + (most * LOOK_EVENT) + WALK + [START + ((frames[0] || 0) * EVENT), STEP + (most * EVENT), ENDED].max
          end
        end
      end
    end
  end
end
