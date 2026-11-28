# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Whether the sound program (Runtime::SoundProgram) can do the dearest wake a game's sound
        # effects can ask of it inside one frame, worked out before the game is built, in the SPC700's
        # cycles (#fits?). A game that does not fit stays on the console's own player
        # (Lowering::Sound.sound_program?).
        #
        # ### What is left to check
        #
        # A key-on no longer waits on the effects: the program works out what each voice does and
        # writes it first (SoundProgram, "Voices first"), so how soon a note keys is the voices' work,
        # pinned by measurement in test_snes_sound_program_cost.rb. What is left is the wake as a
        # whole: it must end before the next blank's first word to the sound unit (WAKE_CYCLES), or
        # that blank's mark comes late.
        #
        # ### Why no timing of asks can beat it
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
        # ### The cycles
        #
        # Each figure is the program's cost of one step, measured in bsnes with marks written to an
        # unused DSP register at the wake's steps, and rounded up.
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
            @wake = MARK + (words * (TURN + DECIDE_WORD + SCAN_WORD)) + DECIDE + (groups * DECIDE_GROUP) + VOICES +
                    (voices * (WRITE + HEARD + RELEASE)) + effect_songs.sum { |song| dearest(song) } +
                    SONG + ((tunes.map { |song| song.voices.size }.max || 0) * SONG_PART) + (steps ? STEPS : 0)
          end

          # The dearest wake's cycles.
          attr_reader :wake

          def fits? = @wake <= WAKE_CYCLES

          private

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
