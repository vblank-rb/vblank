# frozen_string_literal: true

module VBlank
  class Builder
    # Sound effects
    #
    # `beep`, `noise` and `wave` make a sound. A
    # `beep` is a short, plain tone such as a paddle hit or a pickup. A `noise` is a drum or a
    # crash, made from hiss instead of a pitched tone. A `wave` is a held tone with a richer
    # sound. `define_sound` names a beep you want to use again.
    #
    # ```ruby sound=play frames=240
    # VBlank.game "SOUND", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   enable_sound
    #   define_sound :coin, frequency: 988,
    #                       duty: :quarter
    #   frame = 0
    #   game_loop do
    #     frame += 1
    #     # a plain beep
    #     beep 440, decay: :slow if frame == 10
    #     # a jump: a low note, then a high one
    #     beep 330 if frame == 70
    #     beep 660 if frame == 75
    #     # a coin: two bright notes
    #     beep :coin if frame == 130
    #     if frame == 135
    #       beep 1319, duty: :quarter,
    #                  decay: :slow
    #     end
    #     # a hit, made from hiss
    #     noise :hit if frame == 190
    #   end
    # end
    # ```
    #
    # ```ruby
    # enable_sound
    # define_sound :paddle_hit, frequency: 880, duty: :quarter, decay: :fast
    # beep :paddle_hit if ball.overlaps?(paddle)
    # noise :explosion
    # ```
    #
    # A game that plays a sound has its sound switched on for it. `enable_sound` is for a game
    # that wants to set how it is played. Songs are in their own verbs, `song` and `play_song`.
    #--
    # The sound-effect verbs: turn the audio hardware on, name reusable presets, and fire one-off
    # beeps on the square-wave channel. Music (songs) is its own concern. A concern of Builder,
    # mixed in so enable_sound/define_sound/beep are flat DSL verbs.
    #++
    module Sound
      # The rates `enable_sound mix_rate:` takes, in samples a second.
      MIX_RATES_HZ = (1000..65_536)  # :nodoc:

      # Turns the sound on, and sets how it is played. Write it once, at the top of the game.
      #
      # A game that plays a beep, a noise, a wave, a song or a recording does not need it: its
      # sound is on from the start. Write it to name one of the two settings below, and write it at
      # the top of the game or not at all. A sound a game plays above the line can be silent on
      # some consoles, and the build warns of it.
      #
      # ```ruby
      # enable_sound
      # enable_sound main_volume: 0.5
      # ```
      #
      # * `mix_rate:` - how many samples a second the recordings are mixed at, from 1000 to
      #   65536. A game that names it gets that rate, or the nearest one the console keeps. Left
      #   out, the mix runs at the rate most recordings were made at.
      # * `main_volume:` - how loud everything the game plays is, songs and effects alike: a whole
      #   number from 0 to `MAIN_VOLUME_LOUDEST`, or a share of it from 0.0 to 1.0. Left out, the
      #   chip plays at its loudest. A console whose sound chip has no main volume ignores it.
      #--
      # A port whose recordings' rates come from its data pack names the rate its original mixed
      # at (most Advance games set one in their sound driver), since a build that reads the pack
      # as the game starts cannot work one out from rates it does not know. See
      # IR::Mixing.requested_rate. A sound chip with a main volume scales its whole mix by it,
      # after each voice's own volume, as a port's original sound driver sets it once. The program
      # keeps it as the whole number (IR::Nodes::Program#main_volume).
      #++
      def enable_sound(mix_rate: nil, main_volume: nil)
        raise ArgumentError, "enable_sound is already on. Call enable_sound one time only." if @sound_enabled && !@sound_on_by_itself
        unless mix_rate.nil? || (mix_rate.is_a?(Integer) && mix_rate.between?(MIX_RATES_HZ.first, MIX_RATES_HZ.last))
          raise ArgumentError, "`enable_sound mix_rate: #{mix_rate.inspect}` is not a rate the sound can be mixed at. " \
                               "Give a whole number of samples a second from #{MIX_RATES_HZ.first} to #{MIX_RATES_HZ.last}."
        end

        @program.mix_rate = mix_rate if mix_rate
        @program.main_volume = main_volume_steps(main_volume) unless main_volume.nil?
        @sound_on_by_itself = false
        return if @sound_enabled

        @sound_enabled = true
        record(Build.enable_sound)
      end

      # The most `enable_sound main_volume:` takes as a whole number: the loudest of the sound
      # chip's main volume steps, where a share of 1.0 lands.
      MAIN_VOLUME_LOUDEST = VBlank::Audio::Sound::MAIN_VOLUME_LOUDEST

      # +main_volume+ as the whole number of steps the program keeps: a whole number as it is, a
      # share of the loudest rounded to the nearest step.
      private def main_volume_steps(main_volume)
        case main_volume
        when Integer then return main_volume if main_volume.between?(0, MAIN_VOLUME_LOUDEST)
        when Float, Rational then return (main_volume * MAIN_VOLUME_LOUDEST).round if main_volume.between?(0, 1)
        end

        raise ArgumentError, "`enable_sound main_volume: #{main_volume.inspect}` is not a main volume. " \
                             "Give a whole number from 0 to #{MAIN_VOLUME_LOUDEST}, or a share from 0.0 to 1.0."
      end

      # What a block given to a verb that takes data makes, or nil where there is none. The block is
      # the data in place of an argument, run only where sound is built (a build with sound left out
      # never calls it, Builder::SilentSound), so work that only makes sound data, such as rendering
      # a chip's music to samples, costs a silent build nothing. Data given too is refused: one of
      # the two would be dropped without a word.
      private def data_made_by_block(verb, name, data_block, given:)
        return nil if data_block.nil?

        unless given.all?(&:nil?)
          raise ArgumentError, "#{verb} :#{name} is given its data and a block. Give it one of them."
        end

        made = data_block.call
        if made.nil?
          raise ArgumentError, "The block given to #{verb} :#{name} gave nil. Make the block return the data."
        end

        made
      end

      # A list of songs or sound effects handed over as data turns the sound on as it is declared:
      # a game that names them plainly means to hear them. At power-on, since a list can be
      # declared in a scene.
      private def turn_sound_on
        return if @sound_enabled

        @sound_enabled = true
        @sound_on_by_itself = true
        at_boot(Build.enable_sound)
      end

      # The statements that play a sound.
      SOUND_PLAYING_KINDS = Ractor.make_shareable(%i[beep noise wave play_song play_sample play_from_list play_sound_effect])

      # A line that plays a sound and was written before the game's `enable_sound`, both as
      # statements of the program (Guardrails::Checks::SoundBeforeEnableSound).
      SoundBeforeEnable = Data.define(:play, :enable)

      # The sounds the run reaches that were written before the `enable_sound` it reaches, one for
      # each line that plays. Known once the program is finished. A warning asks, not a game.
      def sounds_before_enable_sound = @sounds_before_enable_sound || [] # :nodoc:

      # Keeps +node+ where it plays a sound and no `enable_sound` is written yet.
      private def note_early_sound_play(node)
        @early_sound_plays << node if !@sound_enabled && SOUND_PLAYING_KINDS.include?(node.kind)
      end

      # Switches the sound on at power-on for a game that plays one and has no `enable_sound`
      # where it runs. Without that, what a game hears differs by console: the Advance plays a
      # recording with its sound never switched on, and the Super Nintendo, the Genesis and the
      # PlayStation do not.
      #
      # Only what a run can reach counts (IR::Reach). A play in a routine nothing calls switches
      # nothing on, and neither does an `enable_sound` there. An `enable_sound` a run does reach,
      # even late in play, is left to switch the sound on where the game wrote it.
      private def switch_sound_on_for_reached_plays
        written = statements_a_run_reaches
        return pair_early_sound_plays(written) if (written + @boot_inits).any? { |node| node.kind == :enable_sound }
        return unless (written + @boot_inits).any? { |node| SOUND_PLAYING_KINDS.include?(node.kind) }

        at_boot(Build.enable_sound)
      end

      # Pairs each early play that is among +reached+ with the game's `enable_sound` there. None
      # where the sound is on from the start anyway, as a list of songs or effects has it: an
      # early play is heard then.
      private def pair_early_sound_plays(reached)
        return if @boot_inits.any? { |node| node.kind == :enable_sound }

        enable = reached.find { |node| node.kind == :enable_sound }
        in_program = Set.new.compare_by_identity.merge(reached)
        early = @early_sound_plays.select { |play| in_program.include?(play) }.uniq(&:source)
        @sounds_before_enable_sound = early.map { |play| SoundBeforeEnable.new(play: play, enable: enable) }
      end

      # The program's statements, those of every routine a run can call, and those a timer's
      # handler and a bend hold, which stand from power-on.
      private def statements_a_run_reaches
        handlers = @program.walk.select { |node| %i[on_timer scroll_rows].include?(node.kind) }
        funcs = @program.walk.select { |node| node.kind == :func }.to_h { |node| [node.name, node] }
        called = IR::Reach.routines(@program, also: handlers).map { |name| funcs.fetch(name) }
        IR::Reach.statements_from(@program, *handlers, *called)
      end

      # Gives a name to a beep, so that `beep` can play it by name.
      #
      # ```ruby
      # define_sound :paddle_hit, frequency: 880, duty: :quarter, decay: :fast
      # define_sound :wall_bounce, frequency: 440
      # beep :wall_bounce
      # ```
      #
      # * `name` - the sound's name, as a symbol.
      # * `frequency:` - the pitch in hertz. 64 to 2048 is the useful range.
      # * `duty:` - the tone's shape: `:eighth`, `:quarter`, `:half` or `:three_quarter`.
      # * `decay:` - how fast it fades: `:fast`, `:medium`, `:slow` or `:none`.
      # * `volume:` - how loud it starts, from 0 to 15.
      #
      # Returns the name.
      def define_sound(name, frequency:, duty: :half, decay: :fast, volume: 15)
        refuse_no_pitch!(:define_sound, frequency)
        refuse_part_volume!(:define_sound, volume)
        record(Build.define_sound(name, frequency: frequency, duty: duty, decay: decay, volume: volume))
        name
      end

      # Plays a short tone, such as a paddle hit or a pickup.
      #
      # Name a sound made with `define_sound`, or give a pitch in hertz.
      #
      # ```ruby
      # beep :high
      # beep :paddle_hit     # a sound from define_sound
      # beep 880
      # beep 440, duty: :quarter, decay: :slow
      # ```
      #
      # It takes no `now:`. It sounds at this line, except where the game's sound runs on a sound
      # driver: there some consoles hold it to the end of the pass, and the PlayStation always
      # does (`sound.md` has the list).
      #
      # * `tone` - a sound's name, or its pitch in hertz.
      # * `duty:` - the tone's shape: `:eighth`, `:quarter`, `:half` (the default) or `:three_quarter`.
      # * `decay:` - how fast it fades: `:fast` (the default), `:medium`, `:slow` or `:none`.
      # * `volume:` - how loud it starts, from 0 to 15. The default is 15.
      #--
      # A beep plays on sound channel 2 (square wave, no sweep).
      #++
      def beep(tone, duty: nil, decay: nil, volume: nil)
        refuse_no_pitch!(:beep, tone)
        refuse_part_volume!(:beep, volume)
        use_default_sound_driver
        record(Build.beep(tone, duty: duty, decay: decay, volume: volume))
      end

      # Plays a drum or an explosion: a hit made from hiss instead of a pitched tone.
      #
      # ```ruby
      # noise :explosion
      # noise :hat
      # noise pitch: :low, decay: :slow, volume: 15
      # ```
      #
      # It takes no `now:`. It sounds at this line, except where the game's sound runs on a sound
      # driver: there some consoles hold it to the end of the pass, and the PlayStation always
      # does (`sound.md` has the list).
      #
      # * `preset` - a built-in sound: `:hit`, `:kick`, `:snare`, `:hat`, `:explosion` or `:zap`.
      #   Leave it out for a plain hit.
      # * `pitch:` - how high the hiss sits: `:low`, `:mid` or `:high`.
      # * `decay:` - how fast it fades: `:fast`, `:medium`, `:slow` or `:none`.
      # * `volume:` - how loud it starts, from 0 to 15.
      # * `metallic:` - `true` for a tighter, more tonal rattle, as in a snare or a hat.
      #--
      # Plays on the noise voice (channel 4).
      #++
      def noise(preset = nil, pitch: nil, decay: nil, volume: nil, metallic: nil)
        DSL::Condition.refuse_as_option!(:noise, :metallic, metallic)
        refuse_part_volume!(:noise, volume)
        refuse_no_noise_pitch!(pitch)

        use_default_sound_driver
        record(Build.noise(preset, pitch: pitch, decay: decay, volume: volume, metallic: metallic))
      end

      # Plays a held tone with a chosen sound quality, richer than a beep.
      #
      # The tone holds until you call `wave` again or `stop_wave`. It does not fade.
      #
      # ```ruby
      # wave :triangle, :C4
      # wave :sine, 440, volume: :half
      # PULSE_50 = [15] * 16 + [0] * 16
      # wave PULSE_50, :C4
      # ```
      #
      # It takes no `now:`. It sounds at this line, except where the game's sound runs on a sound
      # driver: there some consoles hold it to the end of the pass, and the PlayStation always
      # does (`sound.md` has the list).
      #
      # * `shape` - the sound quality: `:sine`, `:triangle`, `:sawtooth` or `:square`, or a
      #   waveform of your own as 32 steps from 0 to 15.
      # * `pitch` - a note name such as `:C4` or `:Fs4`, or a pitch in hertz.
      # * `volume:` - `:full` (the default), `:three_quarter`, `:half`, `:quarter` or `:mute`.
      #--
      # Plays on the wave voice (channel 3).
      #++
      def wave(shape, pitch, volume: :full)
        use_default_sound_driver
        # ...checked here so a bad waveform is said at the line that wrote it. Spelled out
        # because a bare `Sound` inside this concern is the concern itself.
        VBlank::Audio::Sound.wave_steps!(shape) if shape.is_a?(Array)
        record(Build.wave(shape: shape, frequency: note_frequency(pitch), volume: volume))
      end

      # Stops the tone that `wave` is holding. It takes no `now:`, and stops when `wave` would
      # start.
      def stop_wave
        record(Build.stop_wave)
      end

      private

      # A pitch written as a number is a whole number above 0: no wave lasts for ever, or less
      # than no time. A number of the game's is whole too.
      def refuse_no_pitch!(verb, hz)
        fraction = hz.is_a?(DSL::Value) && hz.fraction?
        return unless fraction || (hz.is_a?(Numeric) && !(hz.is_a?(Integer) && hz.positive?))

        given = fraction ? "a number that holds a fraction. To fix this, use `.to_i` on it" : hz
        raise ArgumentError, "`#{verb}` needs a pitch that is a whole number of hertz above 0. You gave #{given}."
      end

      # A `noise` hit sits at one of three named pitches: a number or text is none of them.
      def refuse_no_noise_pitch!(pitch)
        return unless pitch.is_a?(Numeric) || pitch.is_a?(String)

        raise ArgumentError, "`noise` needs a `pitch:` of :low, :mid or :high. You gave #{Messages::PlainWords.words_for_given(pitch)}."
      end

      def refuse_part_volume!(verb, volume)
        return unless volume.is_a?(Float)

        raise ArgumentError, "`#{verb}` needs a `volume:` that is a whole number from 0 to 15. You gave #{volume}."
      end

      # A note name (:C4) or a raw frequency in Hz to a positive frequency.
      def note_frequency(pitch)
        case pitch
        when Symbol
          VBlank::Audio::Music::NOTE_FREQUENCIES.fetch(pitch) do
            raise ArgumentError, "The note :#{pitch} is not known. " \
              "Available notes: #{VBlank::Audio::Music::NOTE_FREQUENCIES.keys.first(12).join(', ')}, ..."
          end
        when Integer
          raise ArgumentError, "The frequency must be positive. You gave #{pitch}." unless pitch.positive?

          pitch
        else
          given = Messages::PlainWords.words_for_given(pitch)
          raise ArgumentError, "The wave pitch must be a note name (:C4) or a frequency (440). You gave #{given}."
        end
      end
    end
  end
end
