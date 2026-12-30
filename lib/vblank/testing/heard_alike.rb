# frozen_string_literal: true

module VBlank
  module Testing
    # One game's heard sound held to another's, in a test: a port's cartridge beside the original it
    # is made from, the same presses on both in the same emulator. It is the one assertion for what
    # comes out of the speakers, over Playthroughs::HeardComparison, as PlaysAlike is for the picture:
    #
    #   class TitleTuneTest < Minitest::Test
    #     include VBlank::Testing::HeardAlike
    #
    #     def test_the_title_tune_is_heard_as_the_originals_is
    #       assert_heard_alike ours, ORIGINAL.copy.path, to_the_end_of_the_tune
    #     end
    #   end
    #
    # +first+ and +second+ are cartridges (built ones, or files by their path: an original on any
    # console whose emulator hands its sound over), and +presses+ a tape or a VBlank.playthrough,
    # whose script is played on the first and the presses it made on the second. The two sounds are
    # held to each other the one standard way (Diagnostics::SoundMatch): lined up, then every note's
    # start and end, loudness, pitch and tone compared. Nothing is given for a tolerance. A game
    # gives only what its two cartridges differ by by their make, each with its reason beside it:
    #
    #   gain_db:           how much louder the second is than the first by its make, in decibels:
    #                      only for two cartridges of different consoles; one emulator plays both alike
    #   max_lag_seconds:   how far apart the two may start; a quarter of a frame unless a game gives
    #                      another, with its reason in `max_lag_reason:` (a sentence)
    #   pops:              a few moments, in seconds, each with what makes the click there
    #                      (`{ 1.34 => "the bass voice is switched off" }`)
    #   harmonics_to_hz:   where the tone is read up to, for a voice made a sample at a time
    #   not_judged:        voices that play recordings of which nothing is long enough to read a pitch from, each with
    #                      why (`{ sample_a: "its one sound is a click" }`); without it such a voice is a difference
    #   lead_ins:          a playthrough for each to play first, not counted (optional)
    #   each_speaker: false  compare the speakers mixed alone, for two that place their sound
    #                      differently on purpose (each speaker is compared too unless set)
    #   hearing:           the voices heard on each side, the first cartridge's and then the
    #                      second's, by the names the console's reader gives them
    #                      (`hearing: [[:square2], [:square1]]`), for one sound held to the
    #                      original's on whichever voice each plays it, while the rest differs;
    #                      a side can be :sound_effects, that cartridge's effects alone on
    #                      whichever voices its player put them each frame
    #                      (`hearing: [:sound_effects, [:voice0]]`)
    #   starting_after:    a frame of the tape, or the name of one of its moments, to play both
    #                      to unheard and compare from the frame after (optional), with
    #   snapshots:         a Playthroughs::SnapshotCache that keeps each console on that frame,
    #                      so a moment deep in a tape costs the frames heard. Give a tape,
    #                      not a playthrough
    #   wav:               a path to write both sounds to, for a person to hear (optional), with
    #   wav_layout:        :in_turn (the first, then the second) or :side_by_side (the first on
    #                      the left speaker, the second on the right); :in_turn if left out
    #
    # A failure says where the two first differ and how, and every difference after it; a difference
    # on one speaker alone, naming the speaker; and, on a console whose emulator plays a voice
    # alone, which voices differ played alone (Playthroughs::HeardComparison).
    #
    # It plays both in the emulator, so the game's test group needs the emulator gems.
    #
    # A game whose original is not a cartridge holds its sound to a recording instead, a .wav file, with
    # #assert_sounds_like.
    module HeardAlike
      def assert_heard_alike(first, second, presses, message = nil, wav: nil, wav_layout: :in_turn, **settings)
        compared = Playthroughs::HeardComparison.play(presses, first, second, **settings)
        compared.write_wav(wav, layout: wav_layout) if wav
        assert compared.alike?, (compared.alike? ? nil : [message, HeardAlike.difference_message(compared)].compact.join("\n"))
      end

      # Ours held to a recording, for a game whose original is not a cartridge: the original's music
      # rendered to a .wav file by an accurate emulator of its sound chip, say. Compared as
      # #assert_heard_alike compares two cartridges, by Diagnostics::SoundMatch, and by the bands of
      # the whole mix as well, since no voice of a recording can be heard alone:
      #
      #   assert_sounds_like ours, "reference/title.wav", to_the_end_of_the_song,
      #                      gain_db: 6.0   # the reference is rendered that much louder than ours
      #
      # +ours+ and +reference+ are each a cartridge (built, or a file by its path) played on +presses+
      # from power-on, a .wav file by its path, or a Diagnostics::SoundRecording. Each is heard from its
      # first sound (SoundRecording#from_first_sound), at any sample rate. +gain_db:+ is how much
      # louder the reference is than ours by its make, the one thing a game gives. +lead_in:+ is a
      # playthrough a cartridge plays first, not heard; +wav:+ and +wav_layout:+ write both, as
      # #assert_heard_alike's do. A failure says each kind of difference where it is first, in
      # seconds from the first sound.
      def assert_sounds_like(ours, reference, presses = nil, message = nil, lead_in: nil, wav: nil, wav_layout: :in_turn,
                             gain_db: 0.0, **others)
        HeardAlike.refuse_recording_tolerances!(others)
        heard = HeardAlike.recording_of(ours, presses, lead_in: lead_in)
        expected = HeardAlike.recording_of(reference, presses, lead_in: lead_in, frame_seconds: heard.frame_seconds)
        Diagnostics::SoundRecording.write_pair(wav, heard, expected, layout: wav_layout) if wav
        match = Diagnostics::SoundMatch.compare(heard.from_first_sound, expected.from_first_sound, gain_db: gain_db, spectrum: true)
        assert match.match?, (match.match? ? nil : [message, HeardAlike.recording_difference_message(match)].compact.join("\n"))
      end

      # +given+ as a SoundRecording: one already, a .wav file read, or a cartridge played on +presses+.
      def self.recording_of(given, presses, lead_in:, frame_seconds: nil)
        return given if given.is_a?(Diagnostics::SoundRecording)
        if given.is_a?(String) && File.extname(given).casecmp?(".wav")
          return Diagnostics::SoundRecording.read_wav(given, frame_seconds: frame_seconds || Console.described(:gba).frame_seconds)
        end

        unless presses
          raise ArgumentError, "A cartridge is heard as it plays presses, and none were given. To fix this, give a tape or " \
                               "a playthrough after the two sounds: `assert_sounds_like ours, \"title.wav\", listen, ...`."
        end
        played = presses.play(given, lead_in: lead_in)
        Diagnostics::SoundRecording.heard_in(played.game, frames: played.frames)
      end

      # A setting #assert_sounds_like does not take, refused. The tolerances it once took are each a
      # number of SoundMatch's now.
      def self.refuse_recording_tolerances!(others)
        return if others.empty?

        names = others.keys.map { |setting| "`#{setting}:`" }.join(", ")
        raise ArgumentError, "`assert_sounds_like` was given #{names}, which it does not take. The two sounds are compared " \
                             "one standard way (Diagnostics::SoundMatch), and no setting makes it allow more difference. " \
                             "To fix this, remove them. Where the reference is louder than yours by its make, say how much " \
                             "with `gain_db:`."
      end

      # The words of a failure of #assert_sounds_like: for each kind of difference, where it is
      # first and how many there are, then what was not compared.
      def self.recording_difference_message(match)
        kinds = match.differences.group_by(&:kind).values.map do |found|
          first = from_first_sound_times(found.first)
          "At #{format('%.3f', first.at)} s from the first sound, #{Diagnostics::SoundMatch.describe(first)}. " \
            "#{found.size} #{found.size == 1 ? 'difference is' : 'differences are'} of this kind."
        end
        unread = match.not_compared.map { |stretch| stretch.with(at: since_first_sound(stretch.at)).words }
        ["Ours is the first and the reference the second.", *kinds, *unread].join("\n")
      end

      # +difference+ with its moments counted from each recording's first sound.
      def self.from_first_sound_times(difference)
        moved = difference.with(at: since_first_sound(difference.at))
        return moved unless %i[onset offset].include?(difference.kind)

        moved.with(expected: since_first_sound(difference.expected), got: since_first_sound(difference.got))
      end

      def self.since_first_sound(seconds) = [seconds - Diagnostics::SoundRecording::LEAD_SECONDS, 0.0].max

      # The words of a failure of #assert_heard_alike (Playthroughs::HeardReport).
      def self.difference_message(compared) = Playthroughs::HeardReport.difference_message(compared)

      private_class_method :from_first_sound_times, :since_first_sound
    end
  end
end
