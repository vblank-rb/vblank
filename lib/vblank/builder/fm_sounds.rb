# frozen_string_literal: true

module VBlank
  class Builder
    # What `instrument` does with `fm:`, a concern of Builder. The built-in sounds and the settings
    # are told on `instrument` (SampledAudio), since this module has no verb of its own, and the
    # sound itself is Audio::TwoOperatorSound.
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
