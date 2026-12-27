# frozen_string_literal: true

module VBlank
  module Effects
    module Packs
      # Music fades
      #
      # `fade_music_out` takes the music down with the lights at the end of a game, and
      # `fade_music_in` brings it back up for the next one. They are the pair to the screen fades,
      # and are called the same way. The song goes on playing, silently, while it is faded out.
      #
      # ```ruby sound=play frames=420
      # VBlank.game "FADING", consoles: %i[gba] do
      #   screen :tiled, backdrop: rgb(3, 4, 7)
      #   song :theme do
      #     tempo 120
      #     voice :lead do
      #       %i[E4 G4 C5 G4 A4 G4 E4 G4
      #          F4 A4 G4 E4 D4 E4 C4 D4]
      #         .each do |pitch|
      #           note pitch, :eighth
      #         end
      #     end
      #     voice :bass, plays: :triangle do
      #       %i[C3 G3 C3 G3 F3 A3 G3 B3]
      #         .each do |pitch|
      #           note pitch, :quarter
      #         end
      #     end
      #   end
      #   play_song :theme
      #   frame = 0
      #   game_loop do
      #     frame = (frame + 1) % 480
      #     # three seconds in, down over three
      #     # seconds; back up for the next round
      #     if frame == 180
      #       fade_music_out frames: 180
      #     end
      #     fade_music_in frames: 1 if frame == 0
      #   end
      # end
      # ```
      #
      # ```ruby
      # fade_out
      # fade_music_out
      # ```
      #--
      # Music fade — the music going down with the lights at the end of a game, and coming back
      # up for the next one.
      #
      # The pair to {ScreenFade}, and built the same way: `music_volume` is kernel, because the
      # player that sounds the notes is what has to honour it, and walking it over frames is a
      # few variables and a routine that runs each frame, written in the verbs a game is written
      # in. The level holds a fraction for the reason the screen fade's does — a whole-number
      # step would not land on the frame the author asked for.
      #
      # A faded-out song goes on playing, silently, the way a faded-out screen goes on being
      # drawn. What happens while nobody can hear it is the game's to decide: stop it, switch to
      # another song, or bring the same one back. Stopping it here instead would fight a game
      # that names its song every frame, which a jukebox does — the old tune would start over
      # the frame after it stopped.
      #++
      module MusicFade
        LEVEL = :__music_fade_level   # :nodoc: How loud, 0.0 to 100.0
        TARGET = :__music_fade_target # :nodoc: Where the ramp is heading
        STEP = :__music_fade_step     # :nodoc: How far it moves each frame
        ACTIVE = :__music_fade_active # :nodoc: 1 while the ramp is running
        ROUTINE = :__music_fade_tick  # :nodoc:

        FULL = 100.0  # :nodoc:
        DEFAULT_FRAMES = 30 # :nodoc: Half a second, the same as a screen fade — they are usually called together

        # TARGET starts below nothing, so the guardrail can tell a fade in (which writes FULL) from
        # the declaration. The value is never used: the routine runs only once a fade has set both.
        NEVER_FADED = -1.0  # :nodoc:

        # Fades the music out, over half a second unless told otherwise.
        #
        # Call it once, at the moment it begins. The framework walks the volume down every frame from
        # there, and the song carries on playing silently until `fade_music_in` brings it back. What
        # happens while nobody can hear it is the game's to decide: stop it, switch to another song,
        # or bring the same one back. Calling it again while a fade runs turns it round from where it
        # is now.
        #
        # Give the length in seconds, or in frames where it must match something counted in frames.
        #
        # ```ruby
        # fade_music_out                    # over half a second
        # fade_music_out duration: 1.5      # a slow fade for a sad ending
        # fade_music_out frames: 90         # exactly ninety frames
        # ```
        #
        # A game over, where the tune dies away:
        #
        # ```ruby sound=play frames=300
        # VBlank.game "OVER", consoles: %i[gba] do
        #   song :theme do
        #     tempo 140
        #     %i[C4 E4 G4 E4
        #        F4 A4 G4 E4].each do |pitch|
        #       note pitch, :eighth
        #     end
        #   end
        #   play_song :theme
        #   game_loop do
        #     after(100) do
        #       fade_music_out duration: 2.0
        #     end
        #   end
        # end
        # ```
        #
        # * `duration:` - how long the fade takes, in seconds.
        # * `frames:` - how long it takes, in frames, instead of `duration:`. The default is 30.
        #--
        # A faded-out song goes on playing, silently, the way a faded-out screen goes on being
        # drawn. Stopping it here instead would fight a game that names its song every frame, which
        # a jukebox does: the old tune would start over the frame after it stopped.
        #++
        def fade_music_out(frames: nil, duration: nil, sent_after_rows: nil)
          refuse_fade_at_row!(sent_after_rows)
          start_music_fade(0.0, frames, duration)
        end

        # Brings the music back up to full, after a fade out, from silence.
        #
        # With no length it comes up at the speed the music last went down, so a fade out and a fade
        # in are two words and no bookkeeping. Called while a fade out runs, it turns round from where
        # the music is. Called with the music already at full, there is nothing to do.
        #
        # Give the length in seconds, or in frames where it must match something counted in frames.
        #
        # ```ruby
        # fade_music_in                    # as fast as the last fade out went down
        # fade_music_in duration: 0.2
        # fade_music_in frames: 10         # exactly ten frames
        # ```
        #
        # A tune that goes away and snaps back:
        #
        # ```ruby sound=play frames=360
        # VBlank.game "BACK", consoles: %i[gba] do
        #   song :theme do
        #     tempo 140
        #     %i[C4 E4 G4 E4
        #        F4 A4 G4 E4].each do |pitch|
        #       note pitch, :eighth
        #     end
        #   end
        #   play_song :theme
        #   game_loop do
        #     after(60) { fade_music_out }
        #     after(180) do
        #       fade_music_in duration: 0.2
        #     end
        #   end
        # end
        # ```
        #
        # * `duration:` - how long it takes, in seconds.
        # * `frames:` - how long it takes, in frames, instead of `duration:`.
        def fade_music_in(frames: nil, duration: nil, sent_after_rows: nil)
          refuse_fade_at_row!(sent_after_rows)
          start_music_fade(FULL, frames, duration)
        end

        # The guardrails this pack brings with it, forwarded by Effects.register_pack.
        #
        # There is no "needs a game loop" check here, unlike the screen fade's: a music fade is
        # only heard through a song, and a song in a game with no frames is already told so
        # (Guardrails::Checks::SongNeedsFrames). Saying it twice would be noise.
        def self.checks = CHECKS

        # A warning about a game that fades its music out and never brings it back:
        #
        # > This game calls `fade_music_out` and never calls `fade_music_in`. A song that fades out
        # > keeps playing, but it makes no sound. Every song after it makes no sound too. To fix
        # > this, call `fade_music_in` at the place where the music must come back.
        #
        # The volume stays at nothing for every song after the fade, so the game plays on in
        # silence, which sounds the same as a game with no sound. Call
        # `fade_music_in` where the music must come back. Setting `music_volume` back up yourself
        # counts too, and the warning is not given.
        #
        #--
        # `fade_music_out` writes the target 0 and `fade_music_in` writes the full amount, and
        # nothing else writes the target at all. Turning the volume back up by hand counts too,
        # anywhere in the game: the volume is declared with one write of the full level, and the
        # fade's own routine writes it as it walks, so any other write that is not a plain 0 is
        # the game's own `music_volume` — a number, or one the game works out.
        #++
        class FadedOutNeverIn
          NAME = :music_faded_out_never_in  # :nodoc:
          PLAIN_NAME = "music faded out and never brought back"  # :nodoc:
          TOPIC = :sound  # :nodoc:

          MESSAGE =  # :nodoc:
            "This game calls `fade_music_out` and never calls `fade_music_in`. A song that " \
            "fades out keeps playing, but it makes no sound. Every song after it makes no sound " \
            "too. To fix this, call `fade_music_in` at the place where the music must come back."

          def detect(program)
            targets = writes_of(program, TARGET)
            outs = targets.select { |node| literal_value(node)&.zero? }
            return [] if outs.empty?
            return [] if targets.any? { |node| literal_value(node)&.positive? }
            return [] if turned_up_by_hand?(program)

            [IR::Guardrails::Finding.new(check: NAME, severity: :warning, message: MESSAGE, node: outs.last)]
          end

          private

          # Nodes compare by their shape, and the game's `music_volume slider` is the same shape as
          # the routine's own write — so the routine's writes are set aside by identity.
          def turned_up_by_hand?(program)
            walked = program.walk.select { |node| node.kind == :func && node.name == ROUTINE }
                            .flat_map { |func| func.walk.to_a }.to_set.compare_by_identity
            by_hand = writes_of(program, IR::Tunes::LEVEL).reject { |node| walked.include?(node) }
            by_hand.count { |node| !literal_value(node)&.zero? } > 1
          end

          # Every write, the whole tree walked — a fade in under an `else` sits beside its `if`
          # rather than under it, and a walk of statements alone would miss it.
          def writes_of(program, name) = program.walk.select { |node| node.kind == :set && node.var == name }

          # The number a write puts in, when it is one written into the program.
          def literal_value(node) = node.value.kind == :int ? node.value.value : nil
        end

        private

        # A fade moves the music's volume a frame at a time, and nothing of the sound driver's keeps time
        # with when it is asked, so a row has nothing to move (Audio::SoundDriver).
        def refuse_fade_at_row!(rows)
          return if rows.nil?

          raise ArgumentError, "A music fade has `sent_after_rows:`. A fade moves the music's volume one frame " \
                               "at a time, so the row changes nothing. Remove `sent_after_rows:`."
        end

        # Point the ramp at a new target and set it running. A fade that is not already running
        # starts from the volume the music is at now, which the game may have set by hand; one
        # that is running carries on from its own, finer, level.
        def start_music_fade(target, frames, duration)
          state = music_fade_state
          state[:level] = music_volume.to_f if state[:active] == 0
          state[:target] = target
          state[:step] = FULL / music_fade_step_count(frames, duration) if frames || duration
          state[:active] = 1
          nil
        end

        # The fade's variables and the routine that walks them, declared once however many places
        # in the game fade the music.
        #
        # The level moves first and is applied after, which is the other way round from the screen
        # fade, and for a reason on the other side of the same coin. The frame a fade is called on
        # is already the music at its old volume — the player reads the volume at the start of the
        # next frame — so a routine that applied first would spend a frame saying what was already
        # true. Moving first, the frames the author asked for are frames the volume changes on.
        def music_fade_state
          @music_fade_state ||= begin
            level = var LEVEL, FULL
            target = var TARGET, NEVER_FADED
            step = var STEP, FULL / (DEFAULT_FRAMES - 1)
            active = var ACTIVE, 0

            once_a_frame(ROUTINE) do
              if active == 1
                if level == target
                  active = 0
                else
                  level += (target - level).clamp(-step, step)
                  music_volume level.to_i
                end
              end
            end

            { level: level, target: target, step: step, active: active }
          end
        end

        # One fewer step than the frames the fade is shown over, so the level lands exactly on its
        # target on the last of them — the reckoning ScreenFade#fade_step_count makes.
        def music_fade_step_count(frames, duration)
          raise ArgumentError, "a music fade takes frames: or duration:, not both." if frames && duration

          count = duration ? music_fade_seconds(duration) : frames
          unless DSL::Whole.positive?(count)
            raise ArgumentError,
                  "a music fade needs a positive whole number of frames. You gave #{Messages::PlainWords.words_for_given(frames || duration)}."
          end

          [count - 1, 1].max.to_f
        end

        def music_fade_seconds(duration)
          unless duration.is_a?(Numeric) && duration.positive?
            raise ArgumentError,
                  "a music fade needs a positive duration in seconds. You gave #{Messages::PlainWords.words_for_given(duration)}."
          end

          (duration * Builder::ControlFlow::FRAMES_PER_SECOND).round
        end

        # Down here because the check classes it names are declared above it.
        CHECKS = Ractor.make_shareable([FadedOutNeverIn.new])  # :nodoc:
      end
    end
  end
end
