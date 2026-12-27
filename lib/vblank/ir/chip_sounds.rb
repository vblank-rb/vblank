# frozen_string_literal: true

module VBlank
  module IR
    # A sound made with `fm:` played by name (`bell.play`), on a console with an FM chip: which
    # voices such plays take, and what each play does with one. The interpreter and every build read
    # it here, so all of them give a play the same voice.
    #
    # The voices are the ones no song's part plays on, without the wave's voice and, in a game that
    # also plays a recording, without the recording's. Each play takes the next of them in turn, so
    # a new play cuts off the oldest one still sounding once all are in use.
    module ChipSounds
      # One sound a game plays by name: its +instrument+ (an Audio::FMInstrument), and for one
      # that holds, its recording's length in samples, rate and note, which give how long a note
      # of it lasts.
      Sound = Data.define(:instrument, :holds, :samples, :rate, :note) do
        # How many frames a note at +frequency+ sounds before it is keyed off; nil for a struck
        # sound, which dies away by itself. A held note lasts as long as its recording would.
        def held_frames(frequency, frame_seconds)
          recording_frames(frequency, frame_seconds) if holds
        end

        # How many frames the recording of this sound lasts at +frequency+: how long a note of it
        # counts as sounding (Reference#active_samples), as on a console that plays the recording.
        def recording_frames(frequency, frame_seconds)
          seconds = samples.fdiv(rate) * Audio::Music::NOTE_FREQUENCIES.fetch(note || :C4) / frequency
          [(seconds / frame_seconds).round, 1].max
        end
      end

      # +sounds+ by the name each is played under, and +channels+, the voices they take, as the
      # sound log names them (IR::Tunes::FM_CHANNEL on).
      Plays = Data.define(:sounds, :channels) do
        def play?(name) = sounds.key?(name)
      end

      module_function

      # The volume a voice is set to, 0 to 15, for a play's `volume:` word.
      def volume(level)
        levels = Audio::Sound::MIX_LEVELS
        (levels.fetch(level, levels[:full]) * 15.0 / levels[:full]).round
      end

      # Every different play of a sound the chip makes, as [name, frequency, volume from 0 to 15],
      # in the order met: what a computer's build numbers its plays by.
      def rows(program, plays)
        program.walk.select { |node| node.kind == :play_sample && plays.play?(node.name) }
               .map { |node| [node.name, frequency(plays, node.name, node.pitch), volume(node.volume)] }.uniq
      end

      # The pitch a play of +name+ sounds at, where the line names +pitch+ or none.
      def frequency(plays, name, pitch) = Audio::Music::NOTE_FREQUENCIES.fetch(pitch || plays.sounds.fetch(name).note || :C4)

      # Whether the sample +node+ is one a chip can make: an `fm:` sound the game gave no shape of
      # its own.
      def chip?(node) = !node.fm.nil? && node.envelope.nil?

      # The chip sounds +program+ plays by name, and their voices, on +console+ (a
      # Console::Description); nil where no play takes a voice of the chip.
      def of(program, console)
        return nil unless console.fm_voices.positive?
        return nil unless Tunes.effect_interrupt_rate(program).nil? # a driver's timer plays them as recordings yet

        sounds = played(program)
        return nil if sounds.empty?

        channels = channels_for(program, sounds)
        Plays.new(sounds: sounds, channels: channels) unless channels.empty?
      end

      # The chip sounds +program+ plays by name, by name.
      def played(program)
        named = program.walk.filter_map { |node| node.name if node.kind == :play_sample }.uniq
        program.walk.select { |node| node.kind == :sample && chip?(node) && named.include?(node.name) }.to_h do |node|
          [node.name, Sound.new(instrument: node.fm.play_instrument, holds: node.fm.holds, samples: node.bytes.bytesize,
                                rate: node.rate, note: node.note)]
        end
      end

      # Whether +program+ plays a recording, other than the plays of the sounds +chip+ (by name).
      def recordings?(program, chip)
        program.walk.any? do |node|
          (node.kind == :play_sample && !chip.key?(node.name)) ||
            (node.kind == :song && node.voices.any? { |part| Tunes.part_kind(part) == :recorded })
        end
      end

      def channels_for(program, sounds)
        first = Tunes.first_fm_channel(program)
        song_parts = Tunes.declared_songs(program).map { |song| song.voices.count { |part| Tunes.part_kind(part) == :fm } }.max.to_i
        past = Tunes::FM_CHANNEL + Tunes::FM_VOICES - (recordings?(program, sounds) ? 1 : 0)
        (first + song_parts...past).to_a
      end
    end
  end
end
