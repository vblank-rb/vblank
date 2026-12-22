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
      # rendered to a .wav file by an accurate emulator of its sound chip, say. Compared as a person
      # hears it, not sample for sample (Diagnostics::RecordingComparison):
      #
      #   assert_sounds_like ours, "reference/title.wav", to_the_end_of_the_song,
      #                      quiet_below_db: 40,          # 40 dB down is near silence
      #                      loudness_db_apart: 3,        # the ear hears 3 dB as a small step
      #                      mel_db_apart: 6,             # the 8-bit mix rounds every band a little
      #                      noise_floor_db_apart: 24,    # 8 bits with dither hiss that much over 16
      #                      rolloff_hz_apart: 2000       # 22,050 a second carries less of the top
      #
      # +ours+ and +reference+ are each a cartridge (built, or a file by its path) played on +presses+
      # from power-on, a .wav file by its path, or a Diagnostics::SoundRecording. Each is heard from its
      # first sound. Every tolerance is the game's to give, with its reason (RecordingTolerances).
      # +lead_in+ is a playthrough a cartridge plays first, not heard; +wav:+ and +wav_layout:+ write
      # both, as #assert_heard_alike's do. A failure names every measure out at once, where each first
      # is out in seconds and frames from the first sound, and what was measured of both.
      def assert_sounds_like(ours, reference, presses = nil, message = nil, lead_in: nil, wav: nil, wav_layout: :in_turn,
                             **tolerances)
        heard = HeardAlike.recording_of(ours, presses, lead_in: lead_in)
        expected = HeardAlike.recording_of(reference, presses, lead_in: lead_in, frame_seconds: heard.frame_seconds)
        compared = Diagnostics::RecordingComparison.between(heard, expected, **tolerances)
        Diagnostics::SoundRecording.write_pair(wav, heard, expected, layout: wav_layout) if wav
        assert compared.alike?,
               (compared.alike? ? nil : [message, HeardAlike.recording_difference_message(compared)].compact.join("\n"))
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

      # The words of a failure of #assert_sounds_like: a line for each measure out, then what was
      # measured of both.
      def self.recording_difference_message(compared)
        lines = compared.differences.map { |difference| recording_measure_words(difference) }
        lines << recording_measures_words(compared.measures) if compared.measures
        lines.join("\n")
      end

      def self.recording_measure_words(difference)
        one, other = difference.measured
        where = difference.seconds && "It is first out #{format('%.2f', difference.seconds)} s from the first sound, " \
                                      "on frame #{difference.frame}#{over_words(difference)}."
        words = case difference.what
                when :never_heard
                  "#{one ? 'The reference' : 'Ours'} is never heard, so there is nothing to compare."
                when :gain
                  "The whole sound is #{decibel_words(one.abs)} #{one.positive? ? 'quieter' : 'louder'} than the reference."
                when :loudness
                  "The loudness differs: #{decibel_words(one)} on ours and #{decibel_words(other)} on the reference, once their loud " \
                    "moments are matched."
                when :tone
                  "The tone differs: the mel-spectrum distance is #{format('%.1f', one)} dB."
                when :noise_floor
                  "Ours has more noise in the quiet: #{decibel_words(one)} on ours and #{decibel_words(other)} on the reference."
                when :muffled
                  "Ours is muffled: its high sounds stop at #{one.round} Hz and the reference's at #{other.round} Hz, " \
                    "on average."
                end
        [words, where].compact.join(" ")
      end

      def self.over_words(difference) = difference.moments_over ? ", one of #{difference.moments_over} moments out" : ""

      def self.recording_measures_words(measures)
        floors = measures.noise_floors_db&.map { |level| decibel_words(level) }&.join(" and ") || "not measured, no quiet moment"
        rolloffs = measures.rolloffs_hz&.map(&:round)&.join(" Hz and ")
        "Measured, ours then the reference: #{format('%.1f', measures.seconds[0])} s and " \
          "#{format('%.1f', measures.seconds[1])} s long from the first sound; the reference #{decibel_words(measures.gain_db)} " \
          "louder; noise floors #{floors}; high sounds stop at #{rolloffs || '-'} Hz; dynamic ranges " \
          "#{measures.dynamic_ranges_db.map { |range| format('%.1f dB', range) }.join(' and ')}; the worst tone " \
          "distance #{format('%.1f', measures.worst_mel_db || 0)} dB over #{measures.moments_compared} moments."
      end

      def self.decibel_words(level) = format("%.1f dB", level)

      # The words of a failure of #assert_heard_alike (Playthroughs::HeardReport).
      def self.difference_message(compared) = Playthroughs::HeardReport.difference_message(compared)

      private_class_method :recording_measure_words, :over_words, :recording_measures_words, :decibel_words
    end
  end
end
