# frozen_string_literal: true

module VBlank
  class Builder
    # Sounds with no recording
    #
    # `instrument` with `fm:` makes a sound to play notes on, and needs no `.wav` file. Give it
    # the name of a built-in sound: `:bell`, `:bass`, `:electric_piano`, `:ping`, `:organ` or
    # `:strings`. Or give a Hash of settings (Audio::TwoOperatorSound tells each one):
    #
    # ```ruby sound=play frames=480
    # VBlank.game "CHIME", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   instrument :bell, fm: :bell
    #   instrument :keys, fm: :electric_piano
    #   instrument :low, fm: :bass
    #   song :tune do
    #     tempo 112
    #     voice :melody, plays: :bell do
    #       note :E5, :quarter
    #       note :G5, :quarter
    #       note :C6, :half
    #       note :A5, :quarter
    #       note :G5, :quarter
    #       note :E5, :half
    #     end
    #     voice :chords, plays: :keys do
    #       note :E4, :whole
    #       note :C4, :whole
    #     end
    #     voice :bass, plays: :low do
    #       note :C2, :half
    #       note :G2, :half
    #       note :A2, :half
    #       note :E2, :half
    #     end
    #   end
    #   play_song :tune
    #   game_loop do
    #     wait_vblank
    #   end
    # end
    # ```
    #
    # ```ruby
    # chime = instrument :chime, fm: {
    #   overtone: 3, brightness: 6,
    #   brightness_lasts: 0.5, rings: 1.2 }
    # chime.play(:C5)
    # ```
    #
    # Those settings as a whole game, up a chord:
    #
    # ```ruby sound=play frames=240
    # VBlank.game "CHIMES", consoles: %i[gba] do
    #   chime = instrument :chime, fm: {
    #     overtone: 3, brightness: 6,
    #     brightness_lasts: 0.5, rings: 1.2 }
    #   game_loop do
    #     after(10) { chime.play(:C5) }
    #     after(30) { chime.play(:E5) }
    #     after(50) { chime.play(:G5) }
    #     after(90) { chime.play(:C6) }
    #   end
    # end
    # ```
    #
    # The times in the settings are true at the note the sound is made at, which is C4 for your
    # own settings. An octave up halves them and an octave down doubles them, as with a struck
    # string.
    #
    # The sound is made once, while the game builds, and is kept as a recording of about 11
    # kilobytes for each second of it: 4 to 18 for the built-in sounds, and about 60 for the
    # longest settings. A Super Nintendo's sound memory holds about 64 kilobytes for all of a
    # game's sounds together, and a longest sound takes 31 to 33 of them there.
    #
    # The consoles do not sound the same. A Game Boy Color plays a recording one bit at a time,
    # which is much rougher: a struck sound stays loud and then stops. It plays one recording at
    # a time, while its square and noise voices can still sound. A Game Boy Color and a Sega
    # Genesis cut off an instrument's last note as it starts a new one.
    #--
    # A concern of Builder: what `instrument` does with `fm:`. The sound itself is
    # Audio::TwoOperatorSound.
    #++
    module FMSounds
      private

      # An `fm:` sound is made by VBlank, so it has no recording of its own to set up.
      def refuse_recording_beside_fm!(name, settings, data_block)
        given = settings.compact.keys.map { |key| "#{key}:" }
        given << "a block" if data_block
        return if given.empty?

        raise ArgumentError, "instrument :#{name} has fm: and #{given.join(' and ')}. fm: makes the recording itself, " \
                             "so a recording's own settings mean nothing with it. To fix this, remove " \
                             "#{given.join(' and ')}, or remove fm:."
      end

      # The recording of an `fm:` sound, declared as `sample` declares one, with the settings it
      # was made from kept beside it.
      def declare_fm_sound(name, fm, envelope)
        use_default_sound_driver
        refuse_unusable_recording_name!(name)
        sound = VBlank::Audio::TwoOperatorSound.of(fm, name)
        recording = sound.recording
        record(IR::Build.sample(name, recording.bytes, recording.rate, note: recording.note,
                                                                       envelope: fm_envelope(name, sound, envelope),
                                                                       holds_from: recording.holds_from, fm: sound))
        DSL::Sample.new(self, name)
      end

      def single_recording_voice?
        !@build_options.console.nil? && @program.described_console.recordings_at_once == 1
      end

      # Whether this build's console plays a recording with a shape: it mixes recordings, and its
      # answer for the part says its build does it.
      def console_shapes_recordings?
        answers = Console.for(@build_options.console).answers
        @program.described_console.mixes_recordings && answers.part_answer(:sample, :shaped_recording).shown == :yes
      end

      # The shape a note of an `fm:` sound ends with: the game's own where it gave one, and
      # otherwise, on a console that can shape a recording, one that lets a struck sound ring out.
      # A console that cannot shape one stops a song's note where it ends.
      def fm_envelope(name, sound, envelope)
        return Audio::Envelope.of(envelope, "instrument :#{name}") if envelope
        return nil unless @build_options.console && console_shapes_recordings?

        Audio::Envelope.of({ release: sound.release_seconds }, "instrument :#{name}")
      end
    end
  end
end
