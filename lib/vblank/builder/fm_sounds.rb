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

      # ### A part on the chip's voices
      #
      # On a console with an FM chip, a song part that plays an `fm:` sound is an FM part: four
      # operators on a voice of the chip, and no recording in the cartridge. The interpreter and
      # every build read the part that way from here on.
      #
      # A part stays a recording where an FM part cannot play what it asks for, and where the song
      # has more parts than the chip has voices left. A wave takes one voice, and a recording takes
      # another, so one part left a recording lowers the count for every song.
      def put_fm_sounds_on_chip_voices
        voices = @program.described_console.fm_voices
        return unless voices.positive?

        sounds = @program.walk.select { |node| node.kind == :sample && IR::ChipSounds.chip?(node) }.to_h { |node| [node.name, node.fm] }
        return if sounds.empty?

        effects = IR::Tunes.effects(@program)
        songs = IR::Tunes.declared_songs(@program).reject { |song| effects.include?(song.name) }
        voices -= 1 if IR::Tunes.plays_wave?(@program)
        played = IR::ChipSounds.of(@program, @program.described_console) ? IR::ChipSounds.played(@program) : {}
        voices -= 1 unless played.empty? # one voice for the plays
        fitted = songs.map { |song| fm_parts_of(song, sounds, voices) }
        fitted = songs.map { |song| fm_parts_of(song, sounds, voices - 1) } if recordings_left?(fitted, played)
        songs.zip(fitted) { |song, parts| song.voices = parts }
        chip = IR::ChipSounds.of(@program, @program.described_console)
        return unless chip

        drop_cut_stops_of_chip_plays(chip)
        drop_chord_notes_past_voices(chip)
      end

      # Stops the last note of +sample+ before a new one, keeping the statement: a sound that turns
      # out to play on the FM chip has it dropped again (#drop_cut_stops_of_chip_plays). An
      # internal hook of DSL::Instrument, not a verb.
      public def record_cut_stop(sample) # :nodoc:
        sample.stop
        (@cut_stops ||= []) << last_recorded_statement
      end

      # Keeps the statements of one `play`'s notes: a chord on the FM chip can be of more notes than
      # its plays have voices (#drop_chord_notes_past_voices). An internal hook of DSL::Instrument,
      # not a verb.
      public def record_chord(sample, statements) # :nodoc:
        (@chords ||= []) << [sample.name, statements] if statements.size > 1
      end

      # A chord of more notes than the plays have voices is heard as its first notes, one for each
      # voice, where the last ones would otherwise take the voices of the first.
      def drop_chord_notes_past_voices(chip)
        (@chords || []).each do |name, statements|
          next unless chip.play?(name)

          statements.drop(chip.channels.size).each { |note| note.parent.children.delete_if { |child| child.equal?(note) } }
        end
      end

      # A note of an `fm:` sound stops the last where one recording voice is all there is
      # (#single_recording_voice?). On the FM chip each note has a voice of its own, and which
      # plays take one is known only now that the build has every song and sound effect.
      def drop_cut_stops_of_chip_plays(chip)
        (@cut_stops || []).each do |stop|
          next unless stop.kind == :stop_sample && chip.play?(stop.name)

          stop.parent.children.delete_if { |child| child.equal?(stop) }
        end
      end

      # +song+'s parts, each that can be on one of +voices+ FM voices rewritten as an FM part.
      def fm_parts_of(song, sounds, voices)
        room = voices - song.voices.count { |part| IR::Tunes.part_kind(part) == :fm }
        song.voices.map do |part|
          next part unless room.positive? && fm_can_play?(part, sounds)

          room -= 1
          fm_part_of(part, sounds)
        end
      end

      # Whether the game still plays a recording once its songs' parts are +fitted+.
      def recordings_left?(fitted, played)
        @program.walk.any? { |node| node.kind == :play_sample && !played.key?(node.name) } ||
          IR::Tunes.effects(@program).any? { |name| holds_recorded_part?(IR::Tunes.declared_songs(@program).find { |song| song.name == name }.voices) } ||
          fitted.any? { |parts| holds_recorded_part?(parts) }
      end

      def holds_recorded_part?(parts) = parts.any? { |part| IR::Tunes.part_kind(part) == :recorded }

      # Whether an FM part can play all +part+ asks: every note on an `fm:` sound, with no shape of
      # its own, no bend, and nothing read from a data pack.
      def fm_can_play?(part, sounds)
        IR::Tunes.part_kind(part) == :recorded && sounds.key?(part.instrument) &&
          !part.envelope && !part.chip_envelope && !part.from_file &&
          part.events.all? do |event|
            _, _, instrument, _, envelope = event
            (instrument.nil? || sounds.key?(instrument)) && !envelope &&
              !event[VBlank::Audio::Music::Part::GLIDE_SLOT] && !event[VBlank::Audio::Music::Part::CHIP_ENVELOPE_SLOT]
          end
      end

      # +part+ playing the chip's instruments. An FM voice is taken down by whole volumes.
      def fm_part_of(part, sounds)
        instruments = sounds.transform_values(&:fm_instrument)
        events = part.events.map do |event|
          at, frequency, name, volume, *rest = event
          [at, frequency, name && instruments.fetch(name), volume && whole_volume(volume), *rest]
        end
        part.with(instrument: nil, fm: instruments.fetch(part.instrument), volume: whole_volume(part.volume), events: events)
      end

      def whole_volume(volume) = volume.positive? ? [volume.round, 1].max : 0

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
