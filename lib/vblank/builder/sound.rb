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
    # define_sound :paddle_hit, frequency: 880, duty: :quarter, decay: :fast
    # beep :paddle_hit if ball.overlaps?(paddle)
    # noise :explosion
    # ```
    #
    # A game that plays a sound has its sound on: no line switches it on. How all of it is played is
    # set where the game is named, with `sound:`. It takes two settings, and a game needs neither:
    #
    # * `main_volume:` - how loud everything the game plays is, songs and effects alike: a share from
    #   0.0 to 1.0, or a whole number from 0 to 127. The Game Boy Advance and the Game Boy Color take
    #   the nearest of eight steps. The Sega Genesis has no main volume and refuses it.
    # * `mix_rate:` - how many samples a second recordings are mixed at, from 1000 to 65536.
    #
    # Either can be given by console, and a console not named plays as if nothing were set.
    #
    # ```ruby
    # VBlank.game "PONG", consoles: %i[gba genesis],
    #                     sound: { main_volume: { gba: 0.5 } } do
    #   # the game
    # end
    # ```
    #
    # Songs are in their own verbs, `song` and `play_song`.
    #--
    # The sound-effect verbs: name reusable presets and fire one-off beeps on the square-wave
    # channel, and switch the audio hardware on for a game that plays a sound. Music (songs) is its
    # own concern. A concern of Builder, mixed in so define_sound/beep are flat DSL verbs.
    #++
    module Sound
      # How the game's sound is played, as set where the game is named (Cartridge::SoundSettings),
      # kept on the program. A build that leaves the sound out keeps neither.
      private def set_sound_settings(options)
        return if options.left_out?(:sound)

        sound = options.sound.on_build(console: options.console, for_computer: options.for_computer)
        @program.mix_rate = sound.mix_rate
        @program.main_volume = sound.main_volume
      end

      # A game's sound is on whenever it plays one, and how it is played is set where the game is
      # named. A game that still writes the verb that did both is told so.
      def enable_sound(*unnamed, **settings) # :nodoc:
        raise ArgumentError, enable_sound_removed_message(unnamed, settings)
      end

      # Only a setting `sound:` takes, with a value it takes, is shown in the new form, so that
      # copying the line cannot be refused in turn.
      private def enable_sound_removed_message(unnamed, settings)
        taken = settings.select { |name, value| Cartridge::SoundSettings.takes?(name, value) }
        said = "`enable_sound` is not a verb now. Remove this line. A game that plays a sound has its sound on."
        unless taken.empty?
          written = taken.map { |name, value| "#{name}: #{value.inspect}" }.join(", ")
          said += " Its settings go where the game is named: `sound: { #{written} }`."
        end
        if !unnamed.empty? || taken.size < settings.size
          said += " Where the game is named, `sound:` takes main_volume: and mix_rate:, each a number."
        end
        said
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
        at_boot(Build.enable_sound)
      end

      # The statements that play a sound.
      SOUND_PLAYING_KINDS = Ractor.make_shareable(%i[beep noise wave play_song play_sample play_from_list play_sound_effect])

      # Switches the sound on at power-on for a game that plays one. Without that, what a game
      # hears differs by console: the Advance plays a recording with its sound never switched on,
      # and the Super Nintendo, the Genesis and the PlayStation do not.
      #
      # Only what a run can reach counts (IR::Reach): a play in a routine nothing calls switches
      # nothing on.
      private def switch_sound_on_for_reached_plays
        return unless (statements_a_run_reaches + @boot_inits).any? { |node| SOUND_PLAYING_KINDS.include?(node.kind) }

        turn_sound_on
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
      # A whole game with three named sounds:
      #
      # ```ruby sound=play frames=180
      # VBlank.game "RALLY", consoles: %i[gba] do
      #   define_sound :paddle, frequency: 440,
      #                         duty: :quarter
      #   define_sound :wall, frequency: 220
      #   define_sound :point, frequency: 1318,
      #                        decay: :slow
      #   game_loop do
      #     # paddle, wall, paddle, then a point
      #     after(10) { beep :paddle }
      #     after(35) { beep :wall }
      #     after(60) { beep :paddle }
      #     after(100) { beep :point }
      #   end
      # end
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
      # A countdown to a race:
      #
      # ```ruby sound=play frames=240
      # VBlank.game "RACE", consoles: %i[gba] do
      #   game_loop do
      #     # three low beeps, then a high one
      #     after(30) { beep 440 }
      #     after(75) { beep 440 }
      #     after(120) { beep 440 }
      #     after(165) do
      #       beep 880, duty: :quarter, decay: :slow
      #     end
      #   end
      # end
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
      # A drum beat that ends in a crash:
      #
      # ```ruby sound=play frames=300
      # VBlank.game "DRUMS", consoles: %i[gba] do
      #   step = 0
      #   game_loop do
      #     every(10) do
      #       if step < 24
      #         noise :kick if step % 4 == 0
      #         noise :snare if step % 4 == 2
      #         noise :hat if step % 2 == 1
      #       end
      #       step += 1
      #     end
      #     after(250) { noise :explosion }
      #   end
      # end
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
      # An engine that revs up, and then stops:
      #
      # ```ruby sound=play frames=300
      # VBlank.game "ENGINE", consoles: %i[gba] do
      #   game_loop do
      #     # the engine revs, gear by gear
      #     after(10) { wave :sawtooth, 70 }
      #     after(50) { wave :sawtooth, 90 }
      #     after(90) { wave :sawtooth, 120 }
      #     after(130) { wave :sawtooth, 90 }
      #     after(150) { wave :sawtooth, 130 }
      #     after(190) { wave :sawtooth, 175 }
      #     after(250) { stop_wave }
      #   end
      # end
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
