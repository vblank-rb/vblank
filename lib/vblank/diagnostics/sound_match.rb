# frozen_string_literal: true

module VBlank
  module Diagnostics
    # Whether two recordings sound the same, found the one standard way for every check in the
    # library that holds one build's sound to another's (the desktop build to the console, a port to
    # the cartridge): the two are lined up by the best match of their loudness over time, and then
    # each note's start, loudness, pitch and tone are measured and compared in windows of a fixed
    # length.
    #
    #   match = SoundMatch.compare(console_recording, desktop_recording)
    #   match.match?   # => false
    #   match.report   # => "The two recordings do not sound alike. At 1.230 s the pitch is
    #                  #     440.0 Hz in the first and 466.2 Hz in the second."
    #
    # A recording is anything that answers #samples (whole numbers, one speaker) and #rate. Nothing
    # a caller can pass widens a tolerance: the numbers are below, each with what it comes from, and
    # a test of this module (test_sound_match.rb) fails each one a step past it.
    #
    # ### A voice that plays recordings
    #
    # A recorded sound often has no one pitch for a window to read, so a recording played at a wrong
    # rate would pass the windows. With +recorded:+ each note's pitch is read from its whole course
    # as well (PitchFit), and a note more than RECORDED_CENTS under or over is a difference. That is
    # all it is judged by. Another recording is failed where the fit puts it further off than that,
    # and can pass where it does not: the comparison does not claim to know one recording from
    # another. What the game asked the sound chip for tells which was played.
    #
    # One wrong pitch can hide inside a stretch, because one shift is fitted to a whole note, or to
    # RECORDED_STRETCH_SECONDS of a long one. A wrong hit among hits that touch, so that none
    # starts out of quiet, or the quieter of two recordings sounding at once, can pass where the
    # rest of the stretch is right, and nothing lists it. Recordings over each other cannot be told
    # apart. Nor can touching hits be found by the loudness rising inside a note: hits of noise
    # raise it less than one long note of noise does by itself. Shorter stretches are read less
    # surely, so none is read. A hole of a few milliseconds in a recording is too short to change
    # the fit, and is not found by it.
    #
    # ### Lining up
    #
    # The two are not made on the same clock: a console spends frames starting up that a desktop
    # build does not. The lag is the shift at which the loudness of the two over time (the standard
    # deviation of each ENVELOPE_SECONDS of samples) agrees best, the peak of their
    # cross-correlation (Knapp and Carter, "The generalized correlation method for estimation of
    # time delay", 1976, which is also how it is found with a transform instead of a sum for every
    # shift), read between blocks on the parabola through the peak and its neighbours. A lag past
    # +max_lag_seconds+ is a difference of its own: the recordings start too far apart to be the
    # same sound.
    #
    # ### What is compared
    #
    # - ONSETS: where each note starts, from the loudness rising from silence or by ONSET_RISE_DB in
    #   one block (the rise of the energy, as in Bello and others, "A Tutorial on Onset Detection in
    #   Music Signals", 2005). Each note of one is matched with the nearest of the other within
    #   WINDOW_SECONDS and must start within ONSET_APART_SECONDS of it, after the lag is taken off.
    #   Each of the others is a missing or an extra note. So the lag moves every note alike and a
    #   single note a frame late is still one note late.
    # - Then, in windows of WINDOW_SECONDS where neither recording has a note start or is changing
    #   loudness by more than STEADY_DB: LOUDNESS (the standard deviation of the window in decibels),
    #   PITCH (YIN, FramePitch) and TONE: how the power is spread over the frequency bands of a
    #   third of an octave (each window's Hann-weighted transform, Harris, "On the use of windows for
    #   harmonic analysis with the discrete Fourier transform", 1978) for a window with a pitch, and
    #   its centroid for one without, the hiss of the noise voice.
    #   A note below about 87 Hz has no two waves in half a window, so its pitch cannot be followed
    #   through one. It is read over the whole window where it is held there (#held_low_note?), and
    #   is not compared by pitch where it moves or sounds with other notes of about its loudness.
    # - A short note can fall across the windows so that none holds it. It is then read as one
    #   stretch from its own start in each recording (NoteStretch).
    class SoundMatch
      # How far a note's start may be from the other's, after the lag: a quarter of one of the
      # Advance's frames (1/240 s), half of the nearest wrong case, a note half a frame late. Each
      # start is placed to a sample or two (Side#refined_start), so what is allowed for is the two
      # builds' own timing: every note of the native sound set starts within half of this of the
      # console's. A note a frame late, or half of one, is past it.
      ONSET_APART_SECONDS = 1 / 240.0

      # How far a note's end may be from the other's, after the lag: the same quarter of a frame.
      # Each end is placed to a sample or two (Side#refined_stop), and the native sound set's ends
      # are all within it, the volume steps that end a note falling on the sequencer's 64 Hz ticks
      # (rg_sound.c).
      OFFSET_APART_SECONDS = ONSET_APART_SECONDS

      # How many waves a note's stretch must hold for its tone to be read: a Hann window's main lobe
      # is two of its bins either side of a harmonic (Harris, 1978), so neighbouring harmonics are
      # apart where there are four waves to the stretch.
      TONE_WAVES = 4

      # The fewest samples a wave may have for its pitch to be read well enough to compare. A pitch
      # is a lag found to a fraction of a sample on a parabola (de Cheveigné and Kawahara, 2002),
      # which errs by more the fewer samples a wave has: reading sine waves, two a semitone apart
      # stop being told apart between 3.3 and 4.3 samples a wave, about 11 kHz at 48,000 a second.
      SHORTEST_COMPARED_WAVE = 4.5

      # The highest YIN figure (FramePitch.figure_at) a window may have at the pitch it reads and be
      # taken for one note held, where a pitch read whole is compared. A note alone repeats with a
      # figure far under this. Notes sounding together, read at a pitch whose harmonics they only
      # nearly are, stay over it.
      HELD_NOTE_FIGURE_LIMIT = 0.02

      # The furthest under a note's strongest harmonic its first one can be, in decibels, for the
      # note's tone to be read against it. A chip's thinnest wave has harmonics about as strong as
      # the first.
      FUNDAMENTAL_UNDER_DB = 20.0

      # The window the sound is compared in: 46 ms, 2048 samples at 44,100 a second, which holds two
      # waves of a note down to 43 Hz. Its transform has a bin every 21.5 Hz, and a semitone at 440
      # Hz is 26 Hz, so two notes a semitone apart are about a bin apart, and are told apart by
      # reading the pitch between bins (FramePitch, which does not use the transform) and the tone
      # by the bands.
      WINDOW_SECONDS = 0.046

      # The longest note, in seconds, that has no room for the windows beside one inside it, so a
      # held low note in it is judged by that window alone.
      HELD_SPAN_SECONDS = WINDOW_SECONDS * 3

      # The stretch the pitch is read over where it moves: half a window, 23 ms, which holds two
      # waves of a note down to 87 Hz.
      PITCH_WINDOW_SECONDS = WINDOW_SECONDS / 2

      # How far apart the points of the loudness envelope are, and so how finely a note's start is
      # placed.
      ENVELOPE_SECONDS = 0.005

      # How long a stretch each point of the envelope is the loudness of: long enough to hold a step
      # of the slowest hiss, 60 a second (16 ms), so that a hiss held high or low for a step is
      # still heard as a hiss, and not a quarter of that, which a block that held one step would
      # read as silence.
      ENVELOPE_LENGTH_SECONDS = 0.020

      # A note starts where the loudness rises this much in one block, or from nothing.
      ONSET_RISE_DB = 9.0

      # With +spectrum:+, a block over a held sound that is not this much louder than the blocks
      # before it has not risen itself: it is picked for the rise coming after it, which its stretch
      # of the envelope is about to reach (Side#note_spans). A held sound's loudness still wavers by
      # hundredths of a decibel to a few tenths, and a block holding the first millisecond of a note
      # that rises ONSET_RISE_DB over it is past this.
      ONSET_OWN_RISE_DB = 1.0

      # A block is silence this far under the loudest of the recording: a recording from an emulator
      # keeps a hum of its filter's drift, and a fade ends by 40 dB.
      SILENCE_DB = 50.0

      # Where a recording that begins in the middle of a note is compared from: past the console's
      # start-up frames, over which two recordings' first notes cannot be matched (MAX_LAG_SECONDS).
      MAX_START_SECONDS = 0.067

      # How far either side of the moment the envelope gives for a note's start the sample it really
      # started at is looked for: the envelope's stretch is 20 ms.
      REFINE_BEFORE_SECONDS = 0.015
      REFINE_AFTER_SECONDS = 0.015

      # A rise that has fallen by this much within CLICK_BLOCKS blocks (30 ms) is a click and not a
      # note: a note's own fall is a fade, 6 dB a frame at most (30 ms is two frames).
      CLICK_DB = 10.0
      CLICK_BLOCKS = 6

      # The loudest the click a console makes as its sound switches on can be, in decibels of full
      # scale over its first 20 ms. It is the Genesis's click as Genesis Plus GX puts it out, read
      # off a cartridge that plays nothing; the Advance's and the Super Nintendo's make none. A
      # sound over this at the start is a sound of the game's.
      CLICK_LEVEL_DB = -45.0

      # How near a moment a caller names (a pop) a click must start to be that pop: a window, 46 ms,
      # the width the moment is known to. A short note inside it is hidden by the pop; anywhere
      # else it is a note.
      POP_APART_SECONDS = WINDOW_SECONDS

      # How long an emulator's output settles after power-on, in seconds: its filter's step response
      # to the first sound, which is a fraction of the loudest note and a tenth of a second long.
      SETTLING_SECONDS = 0.1

      # A note starts after this many blocks (20 ms) of quiet, or by rising over what was there. A
      # fade out and back in, which the desktop build takes to exact silence for a moment and the
      # console's filter leaves settling, is one note.
      QUIET_BLOCKS = 4

      # A window is steady, and its pitch and tone read, where its loudness stays within this: a
      # fade steps down a fifteenth of full volume at a time, at most 6 dB at the quiet end.
      STEADY_DB = 6.0

      # Two recordings' loudness may be this far apart in a window: half of 3 dB, the smallest
      # change of level heard as a change (a sound twice the power). Where a voice is quiet a step
      # of its volume is more than this (6 against 5 of 15 is 1.6 dB, and 12 against 15 is 1.9 dB),
      # so those are differences; a step at the loud end (0.6 dB from 15 to 14) is under it.
      LOUDNESS_DB = 1.5

      # With +spectrum:+, how far under ONSET_RISE_DB a rise in one recording still answers a note's
      # start in the other: a rise is the difference of two levels, each of which two right
      # recordings read LOUDNESS_DB apart. So two right recordings cannot fall on either side of
      # the limit for a start, at whatever loudness a note is struck over another.
      ONSET_RISE_DOUBT_DB = 2 * LOUDNESS_DB

      # The least a pitch of a whole window (46 ms) is read wrongly by, in cents, at any pitch: the
      # window holds a whole number of waves of a note only by chance, and a wave's edges fall on
      # whole samples. Found by reading square waves of every pitch from 98 Hz to 1.8 kHz at every
      # offset and detune (test_sound_match.rb): the worst error at 98 Hz is 1.9 cents.
      PITCH_READING_FLOOR_CENTS = 2.2

      # How much more a pitch is read wrongly by for each hertz, in cents: a lag read to a fraction
      # of a sample is more cents of a shorter wave. The same measurement: 7.6 cents at 1.8 kHz.
      PITCH_READING_CENTS_A_HERTZ = 0.0035

      # The same two for a pitch read over half a window (23 ms), which holds half the waves: the
      # worst error found is 3.8 cents at 98 Hz and 8.8 at 1.8 kHz.
      HALF_WINDOW_READING_FLOOR_CENTS = 4.0
      HALF_WINDOW_READING_CENTS_A_HERTZ = 0.003

      # How far a note's two halves may differ in pitch for the note to be one pitch, in cents: a
      # half window is read to far less than the window is (23 ms holds one wave of 98 Hz). Only a
      # test that a note holds still, never how far two recordings may be apart.
      STEADY_PITCH_CENTS = 40.0

      # How far two readings of one pitch over a whole window, in cents, may be apart at +hertz+:
      # twice the error of reading one, since each recording is read. A note a little further than
      # that is a different pitch: 7.5 cents at 440 Hz, 5 at 98 Hz, 18 at 1760 Hz. A semitone is
      # 100.
      def self.pitch_limit_cents(hertz)
        2 * (PITCH_READING_FLOOR_CENTS + (PITCH_READING_CENTS_A_HERTZ * hertz))
      end

      # The same for pitches read over half a window, where a note moves and the pitch is followed.
      def self.pitch_track_limit_cents(hertz)
        2 * (HALF_WINDOW_READING_FLOOR_CENTS + (HALF_WINDOW_READING_CENTS_A_HERTZ * hertz))
      end

      # Where the pitch track reads the other side, as shares of ONSET_APART_SECONDS from a moment:
      # first the ends and the middle of the span, then all through it, about half a millisecond
      # apart.
      ENDS_AND_MIDDLE_OF_SPAN = [-1.0, 0.0, 1.0].freeze
      ALL_THROUGH_SPAN = (-8..8).map { |eighth| eighth / 8.0 }.freeze

      # Two notes' harmonics may be this far apart, as a root mean square over the harmonics, in
      # decibels.
      TONE_DB = 4.0

      # Harmonics are read up to this share of the sample rate unless a caller names where (a wave
      # made a sample at a time folds its harmonics from over half the rate back down, at a level
      # that depends on the rate).
      HARMONIC_TOP_SHARE = 0.4

      # A harmonic this far under the first is not read: it is held at this level on both sides, so
      # leakage of the window and the folded harmonics do not count.
      HARMONIC_FLOOR_DB = -30.0

      # A hiss is read from here up: where the console's filter has settled.
      HISS_LOW_HZ = 100.0

      # The bands a hiss is read in: one from HISS_LOW_HZ to 1 kHz, where a window holds few of the
      # bins of each, and then a third of an octave each to 16 kHz, where a hiss that steps at a
      # rate shows its top (a hiss held between its steps falls away as a sinc squared with its
      # first null at the step rate, so a rung of the voice's ladder, 14 percent, moves the power
      # near it by several decibels).
      HISS_BAND_EDGES = [HISS_LOW_HZ, *Array.new(14) { |at| 1000.0 * (2**(at / 3.0)) }].freeze

      # The bands of two hisses may be this far apart, as a root mean square over the bands, in
      # decibels: a band of a hiss holds some ten bins of the window, each as uncertain as a number
      # drawn from a noise (5.6 dB, the standard deviation of a power spectrum of noise), so a band
      # is read to 1.8 dB, the difference of two to 2.5, and twice that is 5. Where a hiss falls
      # between bands (a rung of the voice's ladder, a seventh up or down, moves its top by 14
      # percent) a band near it changes by more.
      HISS_BAND_DB = 5.0

      # Over this many windows of hiss the bands are compared as a whole too, to HISS_TOGETHER_DB:
      # the uncertainty of a band's power falls with the square root of the windows, 2.5 dB to 1 dB
      # over six, and three of those is 3. The most any one band is apart is what is read, as a rung
      # out moves a few bands near the top of the hiss and leaves the rest.
      HISS_TOGETHER = 6
      HISS_TOGETHER_DB = 3.0

      # Bands more than this under a hiss's loudest are not read.
      HISS_BAND_FLOOR_DB = 30.0

      # The bands +spectrum:+ reads, a third of an octave each from HISS_LOW_HZ up.
      SPECTRUM_BAND_EDGES = Array.new(25) { |at| HISS_LOW_HZ * (2**(at / 3.0)) }.freeze

      # The bands are read up to this share of the lower of the two sample rates: under half of it,
      # which is all that rate carries.
      SPECTRUM_TOP_SHARE = 0.45

      # A window is read by its bands where either recording is within this of its loudest there,
      # and no band is read further than this under the window's level.
      SPECTRUM_FLOOR_DB = 40.0

      # A window differs where its bands are TONE_DB apart taken together, or one of them this far
      # apart by itself: a fault in a narrow part of the sound is a small part of the average over
      # every band.
      BAND_APART_DB = 6.0

      # A band is held by itself only where it is this near the loudest band of the two windows. One
      # short window reads a band of a quiet noise several decibels high or low by chance.
      BAND_APART_RANGE_DB = 25.0

      # No band is read under this much over what rounding the samples of the coarser recording to
      # their step puts in it. The rounding of a tone gathers in its harmonics, well over an even
      # share of each band.
      ROUNDING_MARGIN_DB = 10.0

      # A note dies away, and has no edge to place its end by, where DIES_AWAY_LOOKBACK_SECONDS
      # before it falls silent it is already this far under its loudest.
      DIES_AWAY_DB = 20.0
      DIES_AWAY_LOOKBACK_SECONDS = 0.040

      # One recording is silent where the other sounds: held this long, and this far over silence.
      # Two recordings that place a note's end OFFSET_APART_SECONDS apart differ so for a block or
      # two of the envelope, which is not this long.
      SILENCE_APART_SECONDS = 0.015
      SOUND_OVER_SILENCE_DB = 6.0

      # How far the recordings may be from lined up, in seconds, unless a caller says: four of the
      # Advance's frames, three that the console spends in starting up and the desktop build does
      # not, and one for where in the frame the first note of each lands.
      MAX_LAG_SECONDS = 0.067

      # How far under or over the first's a recording's note may sound in the second, in cents. Two
      # right builds of one recording read well inside it, and a recording a quarter tone off reads
      # past it; a semitone is 100.
      RECORDED_CENTS = 25.0

      # A long note of a recording is read in stretches of this length, so a wrong one later in it
      # is found too.
      RECORDED_STRETCH_SECONDS = 0.5

      # A note of a recording is read up to where it has last been this far under the loudest of its
      # recording.
      RECORDED_TAIL_DB = 30.0

      Difference = Data.define(:at, :kind, :expected, :got)

      # A stretch of a recording's note that was not read: where it starts, how long it is
      # in seconds, and +why+ (:too_short, :noise_generator for a note a chip's noise generator
      # plays, :no_pitch or :short_tone for a sound whose pitch or tone cannot be read, or, for the
      # whole of what was heard, :console where no voice of the console has a
      # recording's pitch read, :mixed_voices where the choice of voices mixes recordings with
      # others, :several_voices where it names more than one recording voice, and :sound_effects
      # where it follows the sound effects). It is neither alike nor different.
      NotCompared = Data.define(:at, :seconds, :why) do
        def initialize(at:, seconds:, why: :too_short) = super

        def too_short? = why == :too_short

        def words
          case why
          when :power_on_click
            return "Not compared: the click as the console switches its sound on, at #{format('%.2f', at)} s."
          when :console
            return "Not compared: the pitch of the recordings. On this console the comparison reads no recording's pitch. " \
                   "To check one, listen to the two sounds (`wav:`)."
          when :several_voices
            return "Not compared: the pitch of a quieter recording. `hearing:` names more than one voice, and the pitch " \
                   "read is that of the loudest. To compare each, name one voice."
          when :mixed_voices
            return "Not compared: the pitch of the recordings. `hearing:` names a voice that plays them beside one that " \
                   "does not. To compare it, name only voices that play recordings."
          when :sound_effects
            return "Not compared: the pitch of the recordings. `hearing:` asks for :sound_effects, whose voices change " \
                   "as the game plays. To compare it, name the voices that play recordings."
          when :no_pitch
            return "Not compared: the pitch at #{format('%.3f', at)} s, for #{format('%.0f', seconds * 1000)} ms. The sound there is a " \
                   "noise, a pitch that moves, notes that sound together, or a note too high or too short to read. " \
                   "To check it, listen to both sounds (`--wav`, or `wav:` in a test)."
          when :short_tone
            return "Not compared: the tone at #{format('%.3f', at)} s. The sound there is too short (#{format('%.0f', seconds * 1000)} ms). " \
                   "To check it, listen to both sounds (`--wav`, or `wav:` in a test)."
          end

          "Not compared: the sound at #{format('%.3f', at)} s is #{reason_words} (#{format('%.0f', seconds * 1000)} ms)."
        end

        private def reason_words
          return "too short to read a pitch from" if too_short?

          "from the chip's noise generator, which plays no recording"
        end
      end

      # A pitch read over a stretch, and how far it moves between the stretch's two halves.
      PitchReading = Data.define(:hertz, :moving_cents)
      private_constant :PitchReading

      # A note from its start to its end, in seconds; the end is nil where the recording ends first.
      NoteSpan = Data.define(:start, :stop)

      # What the comparison found: how far the second is after the first and every difference, in
      # order of time. +notes+ is how many notes the first has and +windows+ how many stretches were
      # compared by loudness, pitch and tone: a test that wants the comparison to have looked at
      # something says so of these. With +recorded:+, +judged+ is how many stretches of notes had
      # their pitch read and +not_compared+ the ones that had none.
      Result = Data.define(:lag_seconds, :differences, :notes, :windows, :judged, :not_compared) do
        def initialize(lag_seconds:, differences:, notes:, windows:, judged: 0, not_compared: []) = super

        def match? = differences.empty?

        # The first difference in a sentence a person can act on, and with +recorded:+ what was read
        # of the recordings; nil where the two match and there is nothing to say of them.
        def report
          words = [difference_words, *not_compared.map(&:words)]
          words.unshift("Each recording compared sounds at the same pitch.") if match? && judged.positive?
          words.compact!
          words.join(" ") unless words.empty?
        end

        private def difference_words
          first = differences.first or return nil
          what = SoundMatch.describe(first)
          more = differences.size > 1 ? " (#{differences.size - 1} more)" : ""
          "The two recordings do not sound alike. At #{format('%.3f', first.at)} s #{what}.#{more}"
        end
      end

      # +expected+ and +got+ are recordings. The first is the answer key.
      #
      # +hiss:+ says the recordings are of the noise voice's hiss, which has no pitch and is read by
      # its bands.
      #
      # +gain_db+ is how much louder the second is than the first by its make, in decibels: a
      # console's emulator and a desktop build do not play a full note at the same level, and the
      # one measured difference is allowed for, found by playing the same full note on each (a test
      # does so once). Every window's loudness is compared after it.
      #
      # +silent_below_db+ is for two recordings of a voice a game never plays, whose chip still pops
      # as its sound is switched on (Pan Docs, "Audio details": a DAC that is disabled fades, and
      # the
      # change of DC offset "still creates a pop"), and the pop is a note to the comparison where it
      # is the loudest thing in the recording. Where every block of both, after the first
      # SETTLING_SECONDS (the power-on settling), is under that level in decibels from full scale,
      # the two are silent and alike. A note over it on either side is compared as ever.
      # Without it, two recordings with no note are a :never_heard difference: nothing was
      # compared.
      #
      # +recorded:+ says the recordings are of a voice that plays recordings, heard alone. Each note's pitch is then
      # read from its whole course too (#compare_recorded_pitch).
      #
      # +generated:+ is, for each recording, the stretches [from, to] in seconds on its own clock in
      # which the voice heard played a chip's noise generator. A generator's hiss is no recording,
      # and two right builds find it at different places in its course, so a note that sounds in
      # such a stretch has no pitch read and is listed as not compared.
      #
      # +spectrum:+ says the two recordings are whole mixes with no voice to hear alone, as a
      # cartridge beside a .wav file of its original. Every window where neither has a note start or
      # end is then read twice more. A window one of them has sound all through and the other none
      # is a difference of loudness: a voice held through the other's rest, or hiss in it. And where
      # either has sound that is not quiet, the power in bands of a third of an octave is compared,
      # to TONE_DB: a quiet voice under a loud one moves neither the loudness nor the pitch read.
      # Two mixes also place a note's start and end less surely than two voices heard alone, so with
      # it a rise one recording has a little under the limit for a start answers the other's start
      # (ONSET_RISE_DOUBT_DB), a block picked before a note has risen over a held sound is no start
      # (ONSET_OWN_RISE_DB), and two notes that die away are held to how they fall where they stop
      # apart. Without it none of these is done.
      #
      # +power_on_click:+ says both recordings start as a console switches its sound on. Where each
      # has a click at its very start, no louder than CLICK_LEVEL_DB, the two are that click: it is
      # a pop at moment 0, and is listed as not compared.
      def self.compare(expected, got, max_lag_seconds: MAX_LAG_SECONDS, gain_db: 0.0, hiss: false,
                      pops: [], harmonics_to_hz: nil, silent_below_db: nil, recorded: false, generated: [[], []],
                      power_on_click: false, spectrum: false)
        allowances = Allowances.new(gain_db, hiss, pops, harmonics_to_hz, silent_below_db, recorded, generated, power_on_click,
                                    spectrum)
        new(expected, got, max_lag_seconds, allowances).result
      end

      # How loud a stretch of +recording+ is, in decibels from full scale: the standard deviation of
      # its samples from +from+ to +to+ seconds, which takes off the drift of an emulator's filter.
      # For the one full note a test plays on both builds to find the gain between them.
      def self.loudness_db(recording, from:, to:)
        Side.new(recording).window(from, to - from).level_db
      end

      def self.describe(difference)
        case difference.kind
        when :lag then "the second starts #{format('%.3f', difference.got)} s after the first, more than the #{format('%.3f', difference.expected)} s they may"
        when :never_heard then "neither has a note, so nothing was compared"
        when :missing_note then "the first has a note the second does not"
        when :extra_note then "the second has a note the first does not"
        when :offset then "a note ends #{format('%.1f', difference.expected * 1000)} ms in the first and #{format('%.1f', difference.got * 1000)} ms in the second, after lining up"
        when :onset then "a note starts #{format('%.1f', difference.expected * 1000)} ms in the first and #{format('%.1f', difference.got * 1000)} ms in the second, after lining up"
        when :loudness then "the loudness is #{format('%.1f', difference.expected)} dB in the first and #{format('%.1f', difference.got)} dB in the second"
        when :transposed then "the second plays this sound #{difference.got.abs.round} cents #{difference.got.positive? ? 'under' : 'over'} the first"
        when :pitch then "the pitch is #{format('%.1f', difference.expected)} Hz in the first and #{format('%.1f', difference.got)} Hz in the second"
        when :tone then "the tone differs by #{format('%.1f', difference.got)} (#{format('%.1f', difference.expected)} allowed)"
        else difference.kind.to_s
        end
      end

      attr_reader :result

      def initialize(expected, got, max_lag_seconds, allowances)
        @sides = [expected, got].map { |recording| Side.new(recording, about_zero: allowances.hiss, own_rise: allowances.spectrum) }
        @spectrum = allowances.spectrum
        @gain_db = allowances.gain_db
        @hiss = allowances.hiss
        @harmonics_to_hz = allowances.harmonics_to_hz
        @windows = 0
        @judged = 0
        @not_compared = []
        @note_pairs = []
        @windows_at = [] # where each window compared starts, on the first's clock
        @generated = allowances.generated
        return (@result = silent_result) if allowances.silent_below_db && @sides.all? { |side| side.quiet_after_settling?(allowances.silent_below_db) }
        # The loudness over time lines the two up roughly (within a few blocks of the most they
        # may be apart), and the notes' starts then place the lag to a sample. A rough lag past the
        # most is not a difference where the notes' starts bring it within: two sounds of different
        # loudness shift the rough one by blocks. A refinement that goes past the most is not
        # believed, since the note it moved to may not be the same note.
        rough = lag_seconds(max_lag_seconds) || 0.0
        pops = allowances.pops
        if allowances.power_on_click && @sides.all?(&:click_at_start?)
          pops += [0.0]
          @not_compared << NotCompared.new(at: 0.0, seconds: CLICK_BLOCKS * ENVELOPE_SECONDS, why: :power_on_click)
        end
        @sides[0].pops_at(pops.map { |moment| moment - rough })
        @sides[1].pops_at(pops)
        refined = lag_by_notes(rough)
        @lag = refined.abs <= max_lag_seconds ? refined : rough
        differences = []
        if @lag.abs > max_lag_seconds
          differences << Difference.new(at: 0.0, kind: :lag, expected: max_lag_seconds, got: @lag)
          @lag = 0.0
          @sides[0].pops_at(pops)
        end
        differences.concat(compare_onsets)
        differences.concat(compare_windows)
        differences.concat(compare_notes_without_window)
        differences.concat(compare_recorded_pitch) if allowances.recorded
        differences.concat(compare_spectrum, compare_silences) if allowances.spectrum
        differences << never_heard if @sides[0].onsets.empty? && differences.none? { |found| found.kind == :extra_note }
        @result = Result.new(lag_seconds: @lag, differences: differences.sort_by(&:at), notes: @sides[0].onsets.size,
                             windows: @windows, judged: @judged, not_compared: @not_compared)
      end

      private

      # Two silences with no +silent_below_db+: nothing was compared, which is not alike.
      def never_heard = Difference.new(at: 0.0, kind: :never_heard, expected: nil, got: nil)

      # What two recordings that are both silent (+silent_below_db+) match as: nothing heard,
      # nothing different.
      def silent_result = Result.new(lag_seconds: 0.0, differences: [], notes: 0, windows: 0)

      # How far into the second a moment of the first is: the shift of best match of the loudness
      # envelopes, in seconds, or nil where either is silent.
      def lag_seconds(max_lag_seconds)
        envelopes = @sides.map(&:envelope)
        return nil if envelopes.any? { |envelope| envelope.none?(&:positive?) }

        reach = (max_lag_seconds / ENVELOPE_SECONDS).ceil + 2
        scores = correlation(envelopes[0], envelopes[1], reach)
        best = scores.each_index.max_by { |at| scores[at] }
        shift = best - reach
        shift += parabola_offset(scores, best)
        -shift * ENVELOPE_SECONDS
      end

      # For each shift from -reach to +reach, the first's envelope against the second's moved back
      # by that much, added up: the transform of the two multiplied, turned back (FastFourier).
      def correlation(first, second, reach)
        size = 1 << Math.log2(first.size + second.size + (2 * reach)).ceil
        order = FastFourier.order(size)
        pad = ->(values) { values + Array.new(size - values.size, 0.0) }
        a = FastFourier.transform(pad.call(first), order)
        b = FastFourier.transform(pad.call(second), order)
        real = Array.new(size) { |at| (a[0][at] * b[0][at]) + (a[1][at] * b[1][at]) }
        imaginary = Array.new(size) { |at| (a[0][at] * b[1][at]) - (a[1][at] * b[0][at]) }
        by_shift = FastFourier.transform(real, order, imaginary, inverse: true).first
        # by_shift[k] is the sum of first[i] * second[i - k] ... a second later by +s is shift -s
        # here
        Array.new((2 * reach) + 1) { |at| by_shift[-(at - reach) % size] }
      end

      # How far between +at+ and its neighbours the top of the parabola through the three is, in
      # places.
      def parabola_offset(scores, at)
        return 0.0 if at.zero? || at == scores.size - 1

        before, middle, after = scores[at - 1], scores[at], scores[at + 1]
        bend = before - (2 * middle) + after
        bend.zero? ? 0.0 : 0.5 * (before - after) / bend
      end

      # The lag moved to where the middle one of the notes' starts lines up. The loudness over time
      # lines the recordings up as a whole, which a note placed a frame late among a few on time
      # pulls along with it; the middle note is not pulled. With fewer than three notes matched, the
      # first note's, since two cannot say which of them is late.
      def lag_by_notes(lag)
        wanted = @sides[0].onsets
        heard = @sides[1].onsets
        apart = wanted.filter_map do |at|
          near = heard.min_by { |other| (other - lag - at).abs }
          (near - lag - at) if near && (near - lag - at).abs <= WINDOW_SECONDS
        end
        return lag if apart.empty?

        # Three or more: the middle one. Fewer: the first, since the loudness over time of one note
        # or two lines up on the whole of the note, and where its tail is longer in one recording (a
        # quiet tail on the PlayStation's chip, 95 ms) it is pulled off the note's start.
        lag + (apart.size >= 3 ? apart.sort[apart.size / 2] : apart.first)
      end

      # Each side's note starts in seconds on its own clock; the second's are brought back by the
      # lag.
      def compare_onsets
        # Only the stretch both recordings hold: a note that starts in the last window of one has no
        # sound after it in the other to be matched with.
        covered = [@sides[0].seconds, @sides[1].seconds - @lag].min - WINDOW_SECONDS
        # ...and not the first the recordings hold where either is already sounding as it begins:
        # its note started before it, so the note starts at its very beginning are not starts.
        from = @sides.any?(&:sounding_at_start?) ? MAX_START_SECONDS : -Float::INFINITY
        wanted = @sides[0].note_spans.select { |span| span.start <= covered && span.start >= from }
        # The second's notes on the first's clock, and the same on its own, to be read from it: a
        # moment moved by the lag and back again can round off a sample.
        moved = @sides[1].note_spans.map { |span| NoteSpan.new(start: span.start - @lag, stop: span.stop && span.stop - @lag) }
        kept = moved.zip(@sides[1].note_spans).select { |span, _| span.start <= covered && span.start >= from }
        heard, own = kept.map(&:first), kept.map(&:last)
        if @spectrum
          clear = wanted.reject { |span| rise_in_doubt?(span.start, @sides[0], @sides[1], lag: @lag) }
          answered = own.each_index.reject { |index| rise_in_doubt?(own[index].start, @sides[1], @sides[0], lag: -@lag) }
          wanted, heard, own = clear, heard.values_at(*answered), own.values_at(*answered)
        end
        taken = {}
        differences = []
        wanted.each do |span|
          at = span.start
          near = heard.each_index.reject { |index| taken[index] }.min_by { |index| (heard[index].start - at).abs }
          if near.nil? || (heard[near].start - at).abs > WINDOW_SECONDS
            differences << Difference.new(at: at, kind: :missing_note, expected: at, got: nil)
            next
          end

          taken[near] = true
          @note_pairs << [span, own[near]]
          other = heard[near]
          differences << Difference.new(at: at, kind: :onset, expected: at, got: other.start) if (other.start - at).abs > ONSET_APART_SECONDS
          differences.concat(compare_note_ends(span, own[near], other))
        end
        heard.each_index.reject { |index| taken[index] }.each do |index|
          differences << Difference.new(at: heard[index].start, kind: :extra_note, expected: nil, got: heard[index].start)
        end
        differences
      end

      # Whether the start at +at+ of side +mine+ is a rise that +other+, +lag+ seconds later on its
      # own clock, has too but a little under the limit: +other+ has no start there, and does have a
      # rise within ONSET_RISE_DOUBT_DB of one.
      def rise_in_doubt?(at, mine, other, lag:)
        there = at + lag
        other.onsets.none? { |start| (start - there).abs <= ONSET_APART_SECONDS } &&
          other.doubtful_onsets.any? { |start| (start - there).abs <= ONSET_APART_SECONDS }
      end

      # The ends of two matched notes: +second+ in its own recording's time, +heard+ the same note
      # in the first's. A note is held to the moment it stops. With +spectrum:+, two that die away
      # and stop apart are held to how they fall instead (#compare_dying_notes): the moment such a
      # note reaches silence moves by milliseconds with a part of a decibel.
      def compare_note_ends(span, second, heard)
        return [] unless span.stop && heard.stop
        return [] if (heard.stop - span.stop).abs <= OFFSET_APART_SECONDS
        return compare_dying_notes(span, second) if both_die_away?(span, second)

        [Difference.new(at: span.stop, kind: :offset, expected: span.stop, got: heard.stop)]
      end

      # Whether, with +spectrum:+, the two notes each die away.
      def both_die_away?(span, second) = @spectrum && @sides[0].dies_away?(span) && @sides[1].dies_away?(second)

      # Two notes that each die away, block by block from their starts, down to RECORDED_TAIL_DB
      # under the first recording's loudest: the level all the way down, and so the rate of the fall
      # and where it ends. The two may differ by LOUDNESS_DB, and by what the fall covers in
      # ONSET_APART_SECONDS, which is how far apart their starts may be placed.
      def compare_dying_notes(span, second)
        floor = [@sides[0].loudest_db - RECORDED_TAIL_DB, @sides[0].rounding_db, @sides[1].rounding_db - @gain_db].max
        last = nil
        blocks = ([span.stop - span.start, second.stop - second.start].max / ENVELOPE_SECONDS).floor
        (0..blocks).each do |block|
          after = block * ENVELOPE_SECONDS
          levels = [@sides[0].level_at(span.start + after), @sides[1].level_at(second.start + after) - @gain_db]
          levels = levels.map { |level| [level, floor].max }
          fall = last ? levels.zip(last).map { |now, before| (now - before).abs / ENVELOPE_SECONDS }.max : nil
          last = levels
          next if fall.nil? || (levels[1] - levels[0]).abs <= LOUDNESS_DB + (fall * ONSET_APART_SECONDS)

          return [Difference.new(at: span.start + after, kind: :loudness, expected: levels[0], got: levels[1])]
        end
        []
      end

      # The pitch of each note of a recording, against the same note of the other (PitchFit): parted
      # at the notes' starts, each running to the next start. The windows of compare_windows read a
      # pitch only where there is one, and a recorded voice or a drum often has none, so a recording
      # played at a wrong rate would pass them.
      def compare_recorded_pitch
        [*sounding_at_start_pair, *@note_pairs].flat_map do |first, second|
          next list_generated(first) if [first, second].each_with_index.any? { |span, side| generated?(side, span) }

          notes = [@sides[0].note_samples(first), @sides[1].note_samples(second)]
          seconds = notes.zip(@sides).map { |samples, side| samples.size.fdiv(side.rate) }
          count = [(seconds.min / RECORDED_STRETCH_SECONDS).floor, 1].max
          Array.new(count) { |at| compare_stretch(first.start, notes, at, count) }.compact
        end
      end

      # A recording sounding as either begins has no start of its note, and compare_onsets drops
      # the starts in the first MAX_START_SECONDS then. So it is read as one stretch: from the start
      # of what both hold to each one's first note start after those.
      def sounding_at_start_pair
        return [] if @sides.none?(&:recording_at_start?)

        froms = [[0.0, -@lag].max, [0.0, @lag].max]
        spans = @sides.zip(froms).map do |side, from|
          later = side.onsets.find { |at| at > MAX_START_SECONDS }
          NoteSpan.new(start: from, stop: later || side.seconds)
        end
        [spans]
      end

      # Whether the generator plays on side +side+ at any moment of the note +span+ starts.
      def generated?(side, span)
        stop = @sides[side].note_end(span)
        @generated[side].any? { |from, to| from < stop && to > span.start }
      end

      # The note +span+ of the first, listed as one the generator plays; nothing else to say of it.
      def list_generated(span)
        @not_compared << NotCompared.new(at: span.start, seconds: @sides[0].note_end(span) - span.start, why: :noise_generator)
        []
      end

      # Stretch +at+ of +count+ of a note, the last running to each recording's end of it.
      def compare_stretch(start, notes, at, count)
        parts = notes.zip(@sides).map do |samples, side|
          length = (RECORDED_STRETCH_SECONDS * side.rate).round
          at == count - 1 ? samples.drop(at * length) : samples[at * length, length]
        end
        moment = start + (at * RECORDED_STRETCH_SECONDS)
        cents = PitchFit.cents(parts[0], @sides[0].rate, parts[1], @sides[1].rate)
        if cents.nil?
          @not_compared << NotCompared.new(at: moment, seconds: parts[0].size.fdiv(@sides[0].rate))
          return nil
        end

        @judged += 1
        Difference.new(at: moment, kind: :transposed, expected: RECORDED_CENTS, got: cents) if cents.abs > RECORDED_CENTS
      end

      # Loudness, pitch and tone in each window where both are sounding and neither has a note start
      # in it. Where both are steady the pitch and tone are read; where the loudness moves (a decay)
      # or the pitch does (a slide, a change of note in the window) the loudness or the track of the
      # pitch is compared instead, so no stretch of a note goes unheard.
      def compare_windows
        differences = []
        hisses = []
        stop = [@sides[0].seconds, @sides[1].seconds - @lag].min - WINDOW_SECONDS
        at = 0.0
        while at <= stop
          windows = [@sides[0].window(at), @sides[1].window(at + @lag)]
          from = at
          at += WINDOW_SECONDS
          next unless windows.all?(&:sounding?) && windows.none?(&:note_starts?)

          @windows += 1
          @windows_at << from
          list_unread_pitch(from, WINDOW_SECONDS, *windows) unless note_ends_in_window?(from)
          if windows.all?(&:steady?)
            differences.concat(compare_window(from, *windows))
            hisses << [from, *windows] if windows.all? { |window| window.character == :hiss }
          else
            differences.concat(compare_decay(from, *windows))
          end
        end
        differences.concat(compare_hisses_together(hisses))
        differences
      end

      # Each window read as part of a whole mix (+spectrum:+): sound that only one of the two has,
      # and the bands of each window where either has sound. The windows are laid from each note's
      # start in each recording (#note_stretches), so a note's start or end is in the same place of
      # both windows, and every stretch is read however short the notes are.
      def compare_spectrum
        top = @sides.map(&:rate).min * SPECTRUM_TOP_SHARE
        edges = SPECTRUM_BAND_EDGES.take_while { |hertz| hertz < top } + [top]
        note_stretches.flat_map { |stretch| window_starts(*stretch) }.filter_map do |one, two, seconds|
          windows = [@sides[0].window(one, seconds), @sides[1].window(two, seconds)]
          next Difference.new(at: one, kind: :loudness, expected: windows[0].level_db, got: windows[1].level_db) if sound_in_one_alone?(*windows)
          next if windows.none?(&:loud?)

          compare_bands(one, windows, edges)
        end
      end

      # The bands of two windows against each other, together (TONE_DB) and each by itself
      # (BAND_APART_DB).
      def compare_bands(at, windows, edges)
        floors = band_floors(edges, windows)
        gaps = windows[0].band_gaps(windows[1], edges, @gain_db, floors)
        return if gaps.empty?

        together = Math.sqrt(gaps.sum { |gap| gap * gap } / gaps.size)
        return Difference.new(at: at, kind: :tone, expected: TONE_DB, got: together) if together > TONE_DB

        near = windows.zip([0.0, @gain_db]).map { |window, gain| window.band_levels(edges).max - gain }.max - BAND_APART_RANGE_DB
        apart = windows[0].band_gaps(windows[1], edges, @gain_db, floors.map { |floor| [floor, near].max }).map(&:abs).max
        return unless apart

        Difference.new(at: at, kind: :tone, expected: BAND_APART_DB, got: apart) if apart > BAND_APART_DB
      end

      # How quiet each band of two windows is still read, in decibels of the first's full scale (the
      # second's level with the known gain taken off): SPECTRUM_FLOOR_DB under the louder window,
      # and never near what rounding the samples of the coarser recording to their step puts in the
      # band (ROUNDING_MARGIN_DB).
      def band_floors(edges, windows)
        under_window = [windows[0].level_db, windows[1].level_db - @gain_db].max - SPECTRUM_FLOOR_DB
        gains = [1.0, 10**(@gain_db / 10.0)]
        edges.each_cons(2).map do |low, high|
          rounding = @sides.zip(gains).map { |side, gain| side.rounding_power * (high - low) / (side.rate / 2.0) / gain }.max
          rounding.positive? ? [under_window, (10 * Math.log10(rounding)) + ROUNDING_MARGIN_DB].max : under_window
        end
      end

      # A stretch cut into windows of WINDOW_SECONDS, each half over the one before and the last
      # drawn back to end with the stretch, so every part of it is near the middle of one: a window
      # is read weighted to its middle, and hears little of a click at its edge.
      def window_starts(one, two, seconds)
        size = [WINDOW_SECONDS, seconds].min
        Array.new(((seconds - size) / (size / 2)).ceil + 1) do |index|
          offset = [index * size / 2, seconds - size].min
          [one + offset, two + offset, size]
        end
      end

      # A run of SILENCE_APART_SECONDS through which one recording is silent and the other sounds
      # well over silence: a voice held on after the other's last, or missing from a rest. A note's
      # end is placed where its loudness drops, which the end of a quiet voice held past a loud
      # one does not move. Read from each note's start in each recording (#note_stretches), so two
      # recordings that run a little apart are not read across each other's edges.
      def compare_silences
        # Each in its own recording's decibels: the other's rounding moved by the known gain.
        floors = [[@sides[0].silence_level, @sides[0].rounding_db, @sides[1].rounding_db - @gain_db].max,
                  [@sides[1].silence_level, @sides[1].rounding_db, @sides[0].rounding_db + @gain_db].max]
        length = (SILENCE_APART_SECONDS / ENVELOPE_SECONDS).round
        note_stretches.flat_map do |one, two, seconds|
          levels = Array.new((seconds / ENVELOPE_SECONDS).floor) do |block|
            [@sides[0].level_at(one + (block * ENVELOPE_SECONDS)), @sides[1].level_at(two + (block * ENVELOPE_SECONDS))]
          end
          apart = levels.map { |first, second| silent_against?(first, second, floors) || silent_against?(second, first, floors.reverse) }
          apart.each_cons(length).with_index.filter_map do |held, block|
            next unless held.all? && (block.zero? || !apart[block - 1])

            Difference.new(at: one + (block * ENVELOPE_SECONDS), kind: :loudness, expected: levels[block][0], got: levels[block][1])
          end
        end
      end

      # Whether a block at +level+ is silent where the other recording's, at +other+, sounds well
      # over its own silence.
      def silent_against?(level, other, floors) = level <= floors[0] && other >= floors[1] + SOUND_OVER_SILENCE_DB

      # [from in the first, from in the second, seconds] of each stretch: from each matched note's
      # start to just short of the next one's, and from the start both hold to the first note's.
      def note_stretches
        anchors = @note_pairs.map { |first, second| [first.start, second.start] }.sort
        anchors.unshift([[0.0, -@lag].max, [0.0, @lag].max])
        anchors.each_with_index.filter_map do |(one, two), index|
          after = anchors[index + 1]
          ends = after ? after.map { |start| start - ONSET_APART_SECONDS } : @sides.map(&:seconds)
          seconds = [ends[0] - one, ends[1] - two].min
          [one, two, seconds] if seconds >= ENVELOPE_LENGTH_SECONDS
        end
      end

      # Whether one window has sound all through it and the other none at all.
      def sound_in_one_alone?(first, second)
        (first.sounding? && second.silent?) || (second.sounding? && first.silent?)
      end

      # A window is compared only where its whole length is sounding, which the tail a note leaves
      # in an emulator's filter does too. So a short note can be read by no window, or only by ones
      # holding some of it and some of its tail. Each note of the first with no compared window
      # lying wholly inside it is read as one stretch from its own start in each recording: as long
      # as the shorter of the two notes, and no longer than a window.
      def compare_notes_without_window
        @note_pairs.flat_map do |spans|
          from = spans.first.start
          upto = @sides[0].note_end(spans.first)
          next [] if @windows_at.any? { |at| at >= from - ONSET_APART_SECONDS && at + WINDOW_SECONDS <= upto }

          compare_note_stretches(spans)
        end
      end

      # Whether the note sounding at +at+ on the first's clock has ended before a window from there
      # does: what is left of the window is silence or the note's tail, which has no pitch of its
      # own to be listed.
      def note_ends_in_window?(at)
        span = @sides[0].note_span_at(at)
        !span&.stop.nil? && span.stop < at + WINDOW_SECONDS
      end

      def compare_note_stretches(spans)
        length = @sides.zip(spans).map { |side, span| side.stretch_seconds(span) }.min
        at = spans.first.start
        return list_not_compared(at, length, :too_short) if length < ENVELOPE_SECONDS

        @windows += 1
        stretches = @sides.zip(spans).map { |side, span| NoteStretch.new(side, span.start, length) }
        list_unread_pitch(at, length, *stretches)
        compare_stretch_loudness(at, *stretches) + compare_stretch_pitch(at, length, *stretches)
      end

      # The loudness of two stretches, to the same limit as two windows: where the level moves in
      # the stretch, the fall per second times ONSET_APART_SECONDS is added, as in compare_decay.
      def compare_stretch_loudness(at, first, second)
        levels = @hiss ? hiss_levels(first, second) : [first.level_db, second.level_db, @gain_db]
        allowed = LOUDNESS_DB + ([first, second].map(&:fall_db_per_second).max * ONSET_APART_SECONDS)
        return [] if (levels[1] - levels[0] - levels[2]).abs <= allowed

        [Difference.new(at: at, kind: :loudness, expected: levels[0], got: levels[1])]
      end

      # The pitch of two stretches, to what each can be read wrongly by at its length
      # (NoteStretch#reading_error_cents), then their tone. A sure pitch (Window#sure?) on one side
      # and none on the other is a difference; with neither sure there is nothing to compare
      # (list_unread_pitch).
      def compare_stretch_pitch(at, length, first, second)
        # Two readings neither of which is sure are no pitch: a short hit of noise reads so.
        pitches = [first, second].any?(&:sure?) ? [first.hertz, second.hertz] : [nil, nil]
        return compare_stretch_hisses(at, length, first, second) if @hiss && pitches.none?
        return [] if pitches.none?
        return [Difference.new(at: at, kind: :pitch, expected: pitches[0] || 0.0, got: pitches[1] || 0.0)] if pitches.any?(&:nil?)

        limit = [first, second].sum { |stretch| stretch.reading_error_cents(pitches[0]) }
        off = (1200 * Math.log2(pitches[1] / pitches[0])).abs > limit
        found = off ? [Difference.new(at: at, kind: :pitch, expected: pitches[0], got: pitches[1])] : []
        found + compare_stretch_tone(at, length, first, second)
      end

      # The harmonics are apart in a stretch of TONE_WAVES waves or more. A shorter one's tone is
      # not read, and that is listed.
      def compare_stretch_tone(at, length, first, second)
        return list_not_compared(at, length, :short_tone) if [first, second].any? { |stretch| stretch.waves < TONE_WAVES }

        compare_harmonics(at, first, second)
      end

      # A hiss's bands are read over a window's length: fewer of its steps are a different draw of
      # the noise each.
      def compare_stretch_hisses(at, length, first, second)
        return list_not_compared(at, length, :short_tone) if length < WINDOW_SECONDS

        compare_hiss_bands(at, first, second)
      end

      # A window or stretch whose pitch is not compared, or not well, is listed: where neither side
      # has one to read (a noise, when +hiss:+ does not say it is one), or where a wave is under
      # SHORTEST_COMPARED_WAVE samples. One line for each run of them.
      def list_unread_pitch(at, seconds, first, second)
        return if @hiss
        return unless [first, second].all?(&:unpitched?) || [first, second].any?(&:wave_too_short?)

        list_no_pitch(at, seconds)
      end

      # +seconds+ of sound at +at+ listed as compared by no pitch, joined to the line before where
      # the two touch.
      def list_no_pitch(at, seconds)
        last = @not_compared.last
        joined = last && last.why == :no_pitch && at.between?(last.at, last.at + last.seconds + ENVELOPE_SECONDS)
        @not_compared.pop if joined
        from = joined ? last.at : at
        @not_compared << NotCompared.new(at: from, seconds: at + seconds - from, why: :no_pitch)
      end

      # +seconds+ of sound at +at+ listed as not compared, and no difference.
      def list_not_compared(at, seconds, why)
        @not_compared << NotCompared.new(at: at, seconds: seconds, why: why)
        []
      end

      # The loudness of two windows where it moves. Each build puts a step of a fade where it
      # does to within ONSET_APART_SECONDS, and where the level falls that moves a window's loudness
      # by the fall per second times that much, which is added to the allowed difference.
      def compare_decay(at, first, second)
        return [] if @hiss

        slope = [first, second].map(&:level_range_db).max / WINDOW_SECONDS
        allowed = LOUDNESS_DB + (slope * ONSET_APART_SECONDS)
        found = []
        found << Difference.new(at: at, kind: :loudness, expected: first.level_db, got: second.level_db) if (second.level_db - first.level_db - @gain_db).abs > allowed
        low = held_low_note?(first, second)
        found.concat(low ? compare_whole_pitches(at, first, second) : compare_pitch_track(at, first, second))
        found
      end

      # The hisses of the whole recording, together: a window of a hiss is as uncertain as a number
      # drawn from a noise, and a hiss a rung out moves each band by less than that, but over
      # HISS_TOGETHER windows the uncertainty is down by their square root and the rung is not.
      def compare_hisses_together(hisses)
        return [] if hisses.size < HISS_TOGETHER || !@hiss

        offsets = hiss_offsets
        sums = hisses.map { |_, first, second| [first.hiss_band_powers, second.hiss_band_powers] }.transpose.map { |side| side.transpose.map(&:sum) }
        decibels = ->(power) { power.positive? ? 10 * Math.log10(power) : -200.0 }
        ours = sums[0].map(&decibels)
        theirs = sums[1].each_with_index.map { |power, band| decibels.call(power) - offsets[band] }
        top = [ours.max, theirs.max].max - HISS_BAND_FLOOR_DB
        read = ours.each_index.select { |at| ours[at] > top || theirs[at] > top }
        distance = read.map { |at| ([ours[at], top].max - [theirs[at], top].max).abs }.max.to_f
        distance > HISS_TOGETHER_DB ? [Difference.new(at: hisses.first.first, kind: :tone, expected: HISS_TOGETHER_DB, got: distance)] : []
      end

      def compare_window(at, first, second)
        found = []
        levels = @hiss ? hiss_levels(first, second) : [first.level_db, second.level_db, @gain_db]
        if (levels[1] - levels[0] - levels[2]).abs > LOUDNESS_DB
          found << Difference.new(at: at, kind: :loudness, expected: levels[0], got: levels[1])
        end
        found.concat(compare_character(at, first, second))
        found
      end

      # What the two sound like, where each is a note, or each a hiss (read only where a caller says
      # the recordings are of a hiss, +hiss:+: a window with no pitch is otherwise as likely a note
      # too low for a window to hold its waves): a note against a hiss is
      # a difference, and a window where the pitch moves (a slide, a wobble, a note changing in it)
      # has no pitch to compare.
      def compare_character(at, first, second)
        kinds = [first.character, second.character]
        return compare_low_window(at, first, second) if held_low_note?(first, second)
        return compare_pitch_track(at, first, second) if kinds.include?(:moving)
        return compare_pitch_track(at, first, second) if kinds == %i[note note] && !(first.pitch_holds_beside? && second.pitch_holds_beside?)
        return (@hiss ? compare_hiss_bands(at, first, second) : []) if kinds == %i[hiss hiss]
        return [Difference.new(at: at, kind: :pitch, expected: first.hertz || 0.0, got: second.hertz || 0.0)] if kinds.uniq.size == 2

        cents = 1200 * Math.log2(second.hertz / first.hertz)
        found = []
        allowed = SoundMatch.pitch_limit_cents(first.hertz) + ([first, second].map(&:swing_cents).max * ONSET_APART_SECONDS / WINDOW_SECONDS)
        found << Difference.new(at: at, kind: :pitch, expected: first.hertz, got: second.hertz) if cents.abs > allowed
        found.concat(compare_tone(at, first, second))
      end

      # Whether the two windows are compared by the pitch of the whole window, which is how a note
      # too low to be followed through it is read. One of them must hold such a note, held. The
      # other must hold one pitch too, or not repeat at that note's pitch at all. Every other window
      # with a low reading is one that moves, or notes together, and its pitch is followed.
      def held_low_note?(first, second)
        return false if @hiss

        [[first, second], [second, first]].any? do |low, other|
          low.below_half_window? && low.holds_one_pitch? && (other.holds_one_pitch? || !other.repeats_at?(low.hertz))
        end
      end

      # The pitch of two windows where one holds such a note: each is read over its whole window,
      # and held to the limit of a whole window's reading. A pitch on one side only is a difference.
      def compare_whole_pitches(at, first, second)
        pitches = [first.hertz, second.hertz]
        alike = pitches.none?(&:nil?) && (1200 * Math.log2(pitches[1] / pitches[0])).abs <= SoundMatch.pitch_limit_cents(pitches[0])
        alike ? [] : [Difference.new(at: at, kind: :pitch, expected: pitches[0] || 0.0, got: pitches[1] || 0.0)]
      end

      # A window of such a note: its pitch read whole, and its tone where both sides have a note at
      # that pitch to read the harmonics of (Window#fundamental_heard?).
      def compare_low_window(at, first, second)
        found = compare_whole_pitches(at, first, second)
        return found unless [first, second].all? { |window| window.fundamental_heard?(@harmonics_to_hz) }

        found + compare_tone(at, first, second)
      end

      # The pitch over a window where it moves, point by point on a grid of ENVELOPE_SECONDS: each
      # point of one must be within pitch_track_limit_cents of a point of the other no further than
      # ONSET_APART_SECONDS from it in time, and the same from the other's side. A slide that has
      # another rate or a note that changes a frame early or late leaves a point that no point of
      # the other is near enough to. A window where no point has a reading of the other to be held
      # to is compared by no pitch, and is listed.
      #
      # The other side is read at the moment and at each end of that span. Where those do not hold
      # the pitch, it is read all through the span: a step can pass between two of the three, and a
      # window that holds a step can read no pitch at all.
      def compare_pitch_track(at, first, second)
        found = []
        compared = false
        [[0, 1], [1, 0]].each do |one, other|
          sides = [@sides[0], @sides[1]]
          shifts = [0.0, @lag]
          points = pitch_points(sides[one], at + shifts[one])
          points.each do |moment, hertz|
            there = moment - shifts[one] + shifts[other]
            readings = pitch_readings_near(sides[other], there, ENDS_AND_MIDDLE_OF_SPAN)
            near = readings.map(&:hertz)
            moved = [*readings.map(&:moving_cents), sides[one].pitch_reading_at(moment).moving_cents].max
            next if near.empty?

            compared = true
            next if pitch_within_span?(hertz, near, moved)
            next if pitch_within_span?(hertz, pitch_readings_near(sides[other], there, ALL_THROUGH_SPAN).map(&:hertz), moved)

            expected, got = one.zero? ? [hertz, near.first] : [near.first, hertz]
            found << Difference.new(at: moment - shifts[one], kind: :pitch, expected: expected, got: got)
          end
        end
        list_no_pitch(at, WINDOW_SECONDS) unless compared || @hiss || note_ends_in_window?(at)
        found.sort_by(&:at).first(1)
      end

      # The pitches +side+ reads at each of +shares+ of ONSET_APART_SECONDS from +moment+.
      def pitch_readings_near(side, moment, shares)
        shares.filter_map { |share| side.pitch_reading_at(moment + (share * ONSET_APART_SECONDS)) }
      end

      # Whether +hertz+ is within the pitch limit of a pitch the other side passes through over its
      # +near+ readings, which are its pitch at the moment, and a little before and after it. A
      # pitch that moves in steps (a wobble) is read on each side from windows that straddle a step
      # by a little more or less, and reads between the two pitches the step is between; so every
      # pitch between the lowest and highest reading is one the other side held.
      #
      # A window that holds a pitch moving by +moving_cents+ between its halves is read that much
      # differently for each half window (PITCH_WINDOW_SECONDS / 2) it is moved by, and the two
      # recordings' windows may be placed ONSET_APART_SECONDS apart, so the limit is that much
      # wider.
      def pitch_within_span?(hertz, near, moving_cents)
        low, high = near.minmax
        reading_apart = moving_cents * ONSET_APART_SECONDS / (PITCH_WINDOW_SECONDS / 2)
        slack = 2**((SoundMatch.pitch_track_limit_cents(hertz) + reading_apart) / 1200.0)
        hertz.between?(low / slack, high * slack)
      end

      # The moments within a window from +at+ that a pitch is read at, with the pitch there where
      # the side has one.
      def pitch_points(side, at)
        count = ((WINDOW_SECONDS - PITCH_WINDOW_SECONDS) / ENVELOPE_SECONDS).floor + 1
        Array.new(count) { |step| at + (step * ENVELOPE_SECONDS) }.filter_map do |moment|
          hertz = side.pitch_at(moment)
          [moment, hertz] if hertz
        end
      end

      # The tone, where it holds through both windows. One that changes inside a window (a note
      # whose shape steps each frame) has no tone of the window to compare, and the two builds put
      # the step at the same moment only to within their onsets, so a window that the step falls
      # inside of in one recording and just beside in the other cannot be compared: a tone that
      # changes is held by the pitch, the loudness and the starts of the notes.
      def compare_tone(at, first, second)
        return [] unless [first, second].all? { |window| window.tone_holds?(@harmonics_to_hz) }

        compare_harmonics(at, first, second)
      end

      def compare_harmonics(at, first, second)
        distance = first.harmonic_distance(second, @harmonics_to_hz)
        distance > TONE_DB ? [Difference.new(at: at, kind: :tone, expected: TONE_DB, got: distance)] : []
      end

      # The two hisses' loudness over the bands, and what the second is expected to differ by.
      def hiss_levels(first, second)
        decibels = ->(powers) { 10 * Math.log10([powers.sum, 1e-20].max) }
        corrected = second.hiss_band_powers.each_with_index.map { |power, band| power / (10**(hiss_offsets[band] / 10.0)) }
        [decibels.call(first.hiss_band_powers), decibels.call(corrected), 0.0]
      end

      # What the second's hiss is expected to be over the first's in each band, in decibels: the one
      # gain, the same in every band (the console's output is flat across them, as the desktop's is
      # through the emulator's resampler, EmulatorBlip).
      def hiss_offsets = Array.new(HISS_BAND_EDGES.size - 1, @gain_db)

      def compare_hiss_bands(at, first, second)
        distance = first.hiss_band_distance(second, hiss_offsets)
        distance > HISS_BAND_DB ? [Difference.new(at: at, kind: :tone, expected: HISS_BAND_DB, got: distance)] : []
      end

      # What a caller that knows the console says differs between its two recordings by the make of
      # what played them and not by the sound (SoundMatch.compare says each). Nothing here is
      # assumed.
      Allowances = Data.define(:gain_db, :hiss, :pops, :harmonics_to_hz, :silent_below_db, :recorded, :generated,
                               :power_on_click, :spectrum)
      private_constant :Allowances

      # One recording, read: its envelope, its note starts and the windows of it.
      class Side
        def initialize(recording, about_zero: false, own_rise: false)
          @pops = []
          @own_rise = own_rise
          @about_zero = about_zero
          @rate = recording.rate
          @samples = recording.samples.map { |sample| sample / 32_768.0 }
          @hop = (@rate * ENVELOPE_SECONDS).round
          @length = (@rate * ENVELOPE_LENGTH_SECONDS).round
        end

        def seconds = @samples.size.fdiv(@rate)

        # The stretches of this recording matched for a pitch, so that each is matched once
        # (FramePitch.hertz_of).
        def matches = @matches ||= {}

        # The mean square of what rounding the samples to their step leaves out, spread evenly over
        # the recording's frequencies: a twelfth of the step's square.
        def rounding_power
          @rounding_power ||= rounding_db > -200.0 ? (4 * (10**(rounding_db / 10.0))) / 12 : 0.0
        end

        # The level, in decibels of full scale, of the most that rounding the samples to their step
        # can be out: half a step. The step is the power of two every sample is a whole number of:
        # 256 in a recording of eight bits read as sixteen, and one in a recording of sixteen,
        # whose rounding is nothing.
        def rounding_db
          @rounding_db ||= begin
            bits = @samples.reduce(0) { |found, sample| found | (sample * 32_768).to_i }
            step = bits & -bits
            step > 1 ? decibels(step / 2 / 32_768.0) : -200.0
          end
        end

        # The level of the envelope point whose stretch is centred nearest +moment+.
        def level_at(moment)
          at = (((moment * @rate) - (@length / 2.0)) / @hop).round
          decibels(envelope[at.clamp(0, envelope.size - 1)] || 0.0)
        end

        # Whether the note +span+ starts falls silent by dying away, rather than stopping.
        def dies_away?(span)
          last = span.stop - DIES_AWAY_LOOKBACK_SECONDS
          return false if last <= span.start + ENVELOPE_LENGTH_SECONDS

          peak = block_levels(span.start, span.stop).max
          !peak.nil? && level_at(last) <= peak - DIES_AWAY_DB
        end

        # Whether every block of the recording after SETTLING_SECONDS is under +level_db+.
        def quiet_after_settling?(level_db)
          first = (SETTLING_SECONDS / ENVELOPE_SECONDS).ceil
          envelope.drop(first).all? { |value| decibels(value) < level_db }
        end

        # Whether the recording begins with sound in it: its first note started before it did.
        def sounding_at_start?
          first = @samples.first(@hop)
          return false if first.size < @hop || envelope.none?(&:positive?) # A silent recording holds no sound

          mean = first.sum / first.size
          decibels(Math.sqrt(first.sum { |sample| (sample - mean)**2 } / first.size)) > silence_level
        end

        # The note last started by +at+, or nil before the first. A start within
        # ONSET_APART_SECONDS after +at+ counts, as the two recordings can differ by that.
        def note_span_at(at) = note_spans.reverse_each.find { |note| note.start <= at + ONSET_APART_SECONDS }

        # Where the note +span+ starts ends: where it falls silent, or the next note starts, or the
        # recording ends.
        def note_end(span) = span.stop || note_spans.find { |other| other.start > span.start }&.start || seconds

        # How much of the note +span+ starts is read as one stretch, in seconds: all of it up to a
        # window, stopping short of a next note by what that one may be early in the other
        # recording.
        def stretch_seconds(span)
          length = note_end(span) - span.start - (span.stop ? 0.0 : ONSET_APART_SECONDS)
          length.clamp(0.0, WINDOW_SECONDS)
        end

        # Whether the recording begins with a sound that dies away at once, no louder than the click
        # of a console's sound switching on.
        def click_at_start?
          levels = envelope.map { |value| decibels(value) }
          sounding_at_start? && levels.first < CLICK_LEVEL_DB && (levels[CLICK_BLOCKS] || levels.first) < levels.first - CLICK_DB
        end

        # Whether the recording begins with sound in it that is not the click of a pop.
        def recording_at_start? = sounding_at_start? && !pop?(envelope.map { |value| decibels(value) }, 0)

        # The samples of the note +span+ starts: to where it falls silent or the next note starts,
        # and no further than where it was last within RECORDED_TAIL_DB of the recording's loudest.
        def note_samples(span)
          part = samples_between(span.start, note_end(span))
          least = (envelope.max || 0.0) * (10**(-RECORDED_TAIL_DB / 20.0))
          last = part.each_slice(@hop).with_index.reduce(0) do |found, (block, at)|
            Math.sqrt(block.sum { |sample| sample * sample } / block.size) > least ? at + 1 : found
          end
          part.first(last * @hop)
        end

        # The loudness at each point: the standard deviation of the ENVELOPE_LENGTH_SECONDS of
        # samples from there, which takes off the drift of an emulator's filter. The point's moment
        # is the middle of its stretch (#moment_of).
        def envelope
          @envelope ||= begin
            sums = [0.0]
            squares = [0.0]
            @samples.each do |sample|
              sums << (sums.last + sample)
              squares << (squares.last + (sample * sample))
            end
            count = @samples.size >= @length ? ((@samples.size - @length) / @hop) + 1 : 0
            Array.new(count) do |at|
              first = at * @hop
              last = first + @length
              mean = (sums[last] - sums[first]) / @length
              variance = ((squares[last] - squares[first]) / @length) - (@about_zero ? 0.0 : mean * mean)
              variance.positive? ? Math.sqrt(variance) : 0.0
            end
          end
        end

        # Where a note started to within a sample or two, near +moment+ seconds: the first sample
        # that is a tenth of the way to the loudest swing of the next few milliseconds from where
        # the voice stood before it. A note's moment is only known to a block of the envelope, which
        # is a third of a frame.
        def refined_start(moment)
          from = [((moment - REFINE_BEFORE_SECONDS) * @rate).round, 0].max
          to = [((moment + REFINE_AFTER_SECONDS) * @rate).round, @samples.size].min
          before = @samples[[from - (0.005 * @rate).round, 0].max...from]
          rest = before.empty? ? 0.0 : before.sum / before.size
          swing = (from...to).map { |at| (@samples[at] - rest).abs }.max.to_f
          return moment if swing.zero?

          # A note that starts over the tail of another starts where it is well over the tail.
          tail = before.map { |sample| (sample - rest).abs }.max.to_f
          level = [swing * 0.1, tail * 2].max
          found = (from...to).find { |at| (@samples[at] - rest).abs >= level }
          (found || from).fdiv(@rate)
        end

        # Where a note ended to within a sample or two, near +moment+ seconds (where the envelope
        # first reads silence, which is after the tail the emulator's filter leaves): the last
        # sample where the sound jumps by a tenth of the biggest jump of the note's last stretch.
        # A jump and not a level, since the tail after a note is a level sinking slowly and has
        # no jumps in it; the mirror of #refined_start.
        def refined_stop(moment)
          to = [((moment + REFINE_AFTER_SECONDS) * @rate).round, @samples.size].min
          from = [((moment - ENVELOPE_LENGTH_SECONDS - REFINE_BEFORE_SECONDS - WINDOW_SECONDS) * @rate).round, 1].max
          jumps = (from...to).map { |at| (@samples[at] - @samples[at - 1]).abs }
          biggest = jumps.max.to_f
          return moment if biggest.zero?

          found = jumps.rindex { |jump| jump >= biggest * 0.1 }
          (from + found + 1).fdiv(@rate)
        end

        # Where in its stretch a note that first shows in it started, from the stretch's middle:
        # within the last point's share of it, so in the middle of that.
        def onset_offset = (ENVELOPE_LENGTH_SECONDS - ENVELOPE_SECONDS) / 2

        # The moment, in seconds, the stretch of envelope point +at+ is in the middle of.
        def moment_of(at) = ((at * @hop) + (@length / 2.0)) / @rate

        # Where each note starts, in seconds: a block that is sounding where the one before it was
        # not, or that is ONSET_RISE_DB louder than it.
        def onsets = note_spans.map(&:start)

        # Each note's start and end in seconds. A note ends where the loudness has fallen to silence
        # and stays there for QUIET_BLOCKS blocks, or never, if the next note starts before then
        # (its end is the next one's start) or the recording stops while it is sounding (stop is
        # nil). The end is placed to a block of the envelope, ENVELOPE_SECONDS.
        def note_spans
          @note_spans ||= envelope.none?(&:positive?) ? [] : begin
            levels = envelope.map { |value| decibels(value) }
            floor = (levels.max || 0) - SILENCE_DB
            started = start_blocks(levels, floor, ONSET_RISE_DB)
            started.each_with_index.map do |at, index|
              quiet = quiet_from(levels, at, floor)
              stop = quiet if quiet && (started[index + 1].nil? || quiet < started[index + 1])
              NoteSpan.new(start: start_of(at), stop: stop && refined_stop((stop * @hop).fdiv(@rate)))
            end
          end
        end

        # Where a note starts in seconds where its rise is ONSET_RISE_DOUBT_DB under the limit for
        # one, or over it (SoundMatch#rise_in_doubt?).
        def doubtful_onsets
          @doubtful_onsets ||= envelope.none?(&:positive?) ? [] : begin
            levels = envelope.map { |value| decibels(value) }
            floor = (levels.max || 0) - SILENCE_DB
            start_blocks(levels, floor, ONSET_RISE_DB - ONSET_RISE_DOUBT_DB).map { |at| start_of(at) }
          end
        end

        # The blocks of the envelope where a note starts, rising +rise_db+ over what was there.
        def start_blocks(levels, floor, rise_db)
          started = levels.each_index.select do |at|
            before = (levels[[at - QUIET_BLOCKS, 0].max...at].max if at.positive?) || floor
            after = levels[at, QUIET_BLOCKS].max # the stretch of the envelope the note's first sound is spread over
            # A hiss's steps rise and fall by themselves, so a note of a hiss starts only out of
            # quiet.
            # The rise is in the block itself: a block no louder than the ones before it only sees
            # one coming, over the tail of the note before, which is still sinking.
            rises = levels[at] > floor && levels[at] > before && (before <= floor || (!@about_zero && after - before >= rise_db))
            rises && (@about_zero || !pop?(levels, at))
          end
          started = without_blocks_before_their_rise(levels, started, floor) if @own_rise
          # A note's first block is often half empty, so the next block is louder by as much
          # again.
          started.reject { |at| started.include?(at - 1) }
        end

        def start_of(at) = refined_start(moment_of(at) + onset_offset)

        # +started+ without each block over a held sound that has not risen itself
        # (ONSET_OWN_RISE_DB) where a later block of the same rise is picked too, so the note starts
        # once, at that one. Over a held sound a waver of a hundredth of a decibel otherwise picks
        # such a block in one recording and not in the other, and one note is heard as two.
        def without_blocks_before_their_rise(levels, started, floor)
          started.reject do |at|
            before = levels[[at - QUIET_BLOCKS, 0].max...at].max
            next false if before.nil? || before <= floor || levels[at] - before >= ONSET_OWN_RISE_DB

            started.any? { |later| later > at && later - at < QUIET_BLOCKS }
          end
        end

        # The first block from +at+ that begins QUIET_BLOCKS blocks of silence, or nil where the
        # recording ends while it is still sounding.
        def quiet_from(levels, at, floor)
          (at + 1...levels.size).find { |block| levels[block, QUIET_BLOCKS].all? { |level| level <= floor } }
        end

        # Where, in seconds on this recording's clock, a pop is known to fall (SoundMatch.compare,
        # +pops+, given on the second's clock). Set before the notes are read.
        def pops_at(moments)
          @pops = moments
          @note_spans = nil
          @doubtful_onsets = nil
        end

        # A pop: the click of a voice switched off with its volume run down (a DAC that falls to
        # its middle). It is a rise that dies away at once (within CLICK_BLOCKS blocks) that falls
        # within POP_APART_SECONDS of a moment a caller named. Anywhere else it is a note.
        def pop?(levels, at)
          return false if @pops.none? { |moment| (moment_of(at) + onset_offset - moment).abs <= POP_APART_SECONDS }

          (levels[at + CLICK_BLOCKS] || levels[at]) < levels[at] - CLICK_DB
        end

        def window(at, length = WINDOW_SECONDS) = Window.new(self, at, length)

        # The levels of the envelope points whose moments are from +from+ to +to+ seconds.
        def block_levels(from, to)
          first = [((from * @rate) - (@length / 2.0)).fdiv(@hop).ceil, 0].max
          last = ((to * @rate) - (@length / 2.0)).fdiv(@hop).floor
          envelope[first..last].to_a.map { |value| decibels(value) }
        end

        # The pitch of the PITCH_WINDOW_SECONDS from +moment+, in hertz, or nil where there is none
        # (YIN, FramePitch), read from every other sample as Window#hertz is. Nil too where the
        # stretch is not one pitch: its two halves must each read the same pitch as the whole, to
        # within STEADY_PITCH_CENTS, since a stretch that has a change in it reads as a pitch that
        # is
        # neither.
        def pitch_at(moment) = pitch_reading_at(moment)&.hertz

        # The pitch at +moment+ and how far, in cents, it moves between the two halves of its
        # stretch.
        def pitch_reading_at(moment)
          @pitches ||= {}
          first = (moment * @rate).round
          @pitches.fetch(first) do
            length = (PITCH_WINDOW_SECONDS * @rate).round
            part = first.negative? ? nil : @samples[first, length]
            @pitches[first] = part.nil? || part.size < length ? nil : one_pitch_of(part)
          end
        end

        def one_pitch_of(part)
          read = ->(stretch) do
            mean = stretch.sum / stretch.size
            FramePitch.hertz_of(stretch.map { |sample| sample - mean }, rate: @rate.to_f, matches: matches)
          end
          whole = read.call(part)
          return nil if whole.nil?

          halves = [part.first(part.size / 2), part.last(part.size / 2)].map { |stretch| read.call(stretch) }
          return nil if halves.any?(&:nil?) || halves.any? { |half| (1200 * Math.log2(half / whole)).abs > STEADY_PITCH_CENTS }

          PitchReading.new(hertz: whole, moving_cents: (1200 * Math.log2(halves[1] / halves[0])).abs)
        end

        # The loudest point of the envelope, in decibels.
        def loudest_db = @loudest_db ||= decibels(envelope.max || 0.0)

        def samples_between(from, to) = @samples[(from * @rate).round...(to * @rate).round] || []
        attr_reader :rate

        # Never under the figure decibels gives a silent block, so that no window of a silent
        # recording is sounding.
        def silence_level = @silence_level ||= [(envelope.map { |value| decibels(value) }.max || 0) - SILENCE_DB, decibels(0.0)].max

        # Whether a note starts in the window, or within ONSET_APART_SECONDS before it: the other
        # recording's note may start that much later, and its window is then still a note settling
        # in.
        def has_onset_between?(from, to)
          onsets.any? { |at| at >= from - ONSET_APART_SECONDS - ENVELOPE_SECONDS && at < to + ENVELOPE_SECONDS }
        end

        private

        def spread(values)
          return 0.0 if values.empty?

          mean = values.sum / values.size
          Math.sqrt(values.sum { |value| (value - mean)**2 } / values.size)
        end

        def decibels(value) = value.positive? ? 20 * Math.log10(value) : -200.0
      end
      private_constant :Side

      # One window of one recording at a moment: whether it is steady, how loud, its pitch and its
      # tone.
      class Window
        def initialize(side, at, length, samples = nil)
          @side = side
          @at = at
          @to = at + length
          @samples = samples
        end

        def steady?
          levels = @side.block_levels(@at, @to)
          return false if levels.empty? || @side.has_onset_between?(@at, @to)

          levels.max - levels.min <= STEADY_DB
        end

        # Whether a note starts in the window or just before it.
        def note_starts? = @side.has_onset_between?(@at, @to)

        # How far the loudness moves within the window, in decibels.
        def level_range_db
          levels = @side.block_levels(@at, @to)
          levels.empty? ? 0.0 : levels.max - levels.min
        end

        # Whether the window has sound that is not far under its recording's loudest.
        def loud? = level_db > @side.loudest_db - SPECTRUM_FLOOR_DB

        def sounding?
          levels = @side.block_levels(@at, @to)
          !levels.empty? && levels.min > @side.silence_level
        end

        # Whether no part of the window has sound.
        def silent?
          levels = @side.block_levels(@at, @to)
          !levels.empty? && levels.max <= @side.silence_level
        end

        def samples = (@samples ||= centred(@side.samples_between(@at, @to)))

        def level_db
          @level_db ||= begin
            power = samples.sum { |value| value * value } / samples.size
            power.positive? ? 10 * Math.log10(power) : -200.0
          end
        end

        def hertz
          return @hertz if defined?(@hertz)

          @hertz = pitch_of(samples, room_before)
        end

        # Whether the window's pitch is too low to be read in half of it. A pitch is found where the
        # sound matches itself a wave later, which takes two waves (de Cheveigné and Kawahara, 2002,
        # the YIN paper). Half the window is matched over its own first half, so the longest wave it
        # finds is two samples short of a quarter of the window: about 87 Hz. Below that the whole
        # window is read, which holds two waves of a note down to 43 Hz (WINDOW_SECONDS).
        def below_half_window? = !hertz.nil? && hertz < @side.rate.to_f / ((samples.size / 4) - 2)

        # Whether one note is held in and around the window: it repeats nearly exactly at the pitch
        # it reads (HELD_NOTE_FIGURE_LIMIT), and the windows half a window earlier and later read
        # that pitch too. A window a note changes, wobbles or slides in fails one or the other, and
        # so do notes together read at a pitch far under them, or a noise read by chance. A window
        # in a short note (HELD_SPAN_SECONDS) has no windows beside it to be read, and repeats or
        # does not.
        def holds_one_pitch?
          return @holds_one_pitch if defined?(@holds_one_pitch)

          @holds_one_pitch = !hertz.nil? && repeats_at?(hertz, HELD_NOTE_FIGURE_LIMIT) && (in_short_note? || read_alike_beside?)
        end

        # Whether the window matches itself a wave of +pitch+ later, to +limit+.
        def repeats_at?(pitch, limit = FramePitch::PITCHED_FIGURE_LIMIT)
          figure = FramePitch.figure_at(samples, pitch, rate: @side.rate.to_f, before: room_before, matches: @side.matches)
          !figure.nil? && figure <= limit
        end

        # Whether there is sound at the pitch read itself. Two notes together can repeat at a pitch
        # neither is at, whose harmonics then measure nothing against its empty first one.
        def fundamental_heard?(top_hz) = !hertz.nil? && harmonics_db(hertz, top_hz).max <= FUNDAMENTAL_UNDER_DB

        # Whether no pitch is read from the window at all.
        def unpitched? = hertz.nil? && !halves_pitched?

        # Whether the pitch read has too short a wave to be read well.
        def wave_too_short? = !hertz.nil? && hertz * SHORTEST_COMPARED_WAVE > @side.rate

        # :note where the window has one pitch, :hiss where it has none, :moving where it has one
        # that does not hold through it.
        def character
          return(halves_pitched? ? :moving : :hiss) if hertz.nil?

          one_pitch? ? :note : :moving
        end

        # The pitch read over every stretch of PITCH_WINDOW_SECONDS from ONSET_APART_SECONDS before
        # the window to the same after it, nil where a stretch has no one pitch (a step falls in
        # it).
        def pitches_beside
          from = @at - ONSET_APART_SECONDS
          steps = ((WINDOW_SECONDS + (2 * ONSET_APART_SECONDS) - PITCH_WINDOW_SECONDS) / ENVELOPE_SECONDS).floor + 1
          @pitches_beside ||= Array.new(steps) { |step| @side.pitch_at([from + (step * ENVELOPE_SECONDS), 0.0].max) }
        end

        # Whether the pitch holds still in and just beside the window: a note that wobbles, a step
        # at
        # a time, has a step in or at the edge of the window in one recording where the other, which
        # may place it ONSET_APART_SECONDS apart, has it just outside, and the two read differently
        # though they are alike. Such a window is compared by following the pitch
        # (compare_pitch_track).
        # A note too low for a stretch to hold two of its waves has no reading anywhere in or beside
        # the window, and is read over the whole window as ever.
        def pitch_holds_beside?
          pitches_beside.none?(&:nil?) || pitches_beside.all?(&:nil?)
        end

        # How far the pitch swings in and just beside the window, in cents, where it holds still
        # there: the highest and lowest reading. Two readings of one steady pitch differ by no more
        # than that and the reading error.
        def swing_cents
          pitches = pitches_beside.compact
          pitches.size < 2 ? 0.0 : 1200 * Math.log2(pitches.max / pitches.min)
        end

        # Whether the pitch holds through the window: the two halves of it have the same pitch, to
        # within STEADY_PITCH_CENTS. A note that slides or wobbles, or that changes where the
        # window falls,
        # has no one pitch to compare.
        def one_pitch?
          return @one_pitch if defined?(@one_pitch)

          pitches = half_pitches
          @one_pitch = pitches.none?(&:nil?) && (1200 * Math.log2(pitches[1] / pitches[0])).abs <= STEADY_PITCH_CENTS
        end

        # Whether each half of the window has a pitch of its own, as where a note changes inside it.
        def halves_pitched? = half_pitches.none?(&:nil?)

        def half_pitches
          @half_pitches ||= begin
            half = samples.size / 2
            [samples[0, half], samples[half, half]].map { |part| pitch_of(part, []) }
          end
        end

        # How far apart the shape of two windows' notes is, which is how the power is shared among
        # the note's harmonics (the multiples of its pitch, from the first up to HARMONIC_TOP_HZ):
        # each harmonic's power under the first's, in decibels, held at HARMONIC_FLOOR_DB where it
        # is lower, and the root mean square of the two windows' differences over the harmonics
        # either has above that.
        def harmonic_distance(other, top_hz)
          ours, theirs = harmonics_db(hertz, top_hz), other.harmonics_db(other.hertz, top_hz)
          theirs = theirs.first(ours.size)
          ours = ours.first(theirs.size)
          read = ours.each_index.select { |at| ours[at] > HARMONIC_FLOOR_DB || theirs[at] > HARMONIC_FLOOR_DB }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| (ours[at] - theirs[at])**2 } / read.size)
        end

        # The harmonics of this window and +other+'s measured at the one +fundamental+, as
        # harmonic_distance reads them.
        def harmonic_distance_with(other, fundamental, top_hz)
          ours, theirs = harmonics_db(fundamental, top_hz), other.harmonics_db(fundamental, top_hz)
          read = ours.each_index.select { |at| ours[at] > HARMONIC_FLOOR_DB || theirs[at] > HARMONIC_FLOOR_DB }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| (ours[at] - theirs[at])**2 } / read.size)
        end

        # Whether the harmonics are the same in the two halves of the window, to within TONE_DB.
        def tone_holds?(top_hz)
          @tone_holds ||= {}
          @tone_holds.fetch(top_hz) do
            half = samples.size / 2
            halves = [samples[0, half], samples[half, half]].map { |part| Window.new(@side, @at, WINDOW_SECONDS / 2, part) }
            @tone_holds[top_hz] = halves[0].harmonic_distance_with(halves[1], hertz, top_hz) <= TONE_DB
          end
        end

        # The power of each harmonic of +fundamental+ under the first, in decibels: its
        # Hann-weighted transform at that frequency alone (a sum over the window, not a whole
        # transform).
        def harmonics_db(fundamental, top_hz)
          @harmonics ||= {}
          @harmonics[[fundamental, top_hz]] ||= begin
            count = [((top_hz || (@side.rate * HARMONIC_TOP_SHARE)) / fundamental).floor, 1].max
            refuse_tone_below_second_harmonic!(top_hz, fundamental) if top_hz && count < 2
            powers = (1..count).map { |harmonic| power_at(harmonic * fundamental) }
            first = powers.first
            powers.map { |power| first.positive? && power.positive? ? [10 * Math.log10(power / first), HARMONIC_FLOOR_DB].max : HARMONIC_FLOOR_DB }
          end
        end

        # Reading the tone up to +top_hz+ compares a note's first harmonic with itself, which is
        # always alike, so a caller that names a top under the note's second harmonic would have
        # the tone check off without knowing.
        def refuse_tone_below_second_harmonic!(top_hz, fundamental)
          raise ArgumentError, "`harmonics_to_hz:` is #{top_hz.round} Hz, and a note of #{fundamental.round(1)} Hz has its " \
                               "second harmonic at #{(2 * fundamental).round(1)} Hz. With that, the tone of the note is " \
                               "compared with itself and nothing is checked. To fix this, give a `harmonics_to_hz:` over " \
                               "twice the highest note, or remove it."
        end

        # The power in each of the HISS_BAND_EDGES bands of a hiss.
        def hiss_band_powers
          @hiss_band_powers ||= HISS_BAND_EDGES.each_cons(2).map do |low, high|
            2 * (bin_of(low)...[bin_of(high), spectrum.size].min).sum { |bin| spectrum[bin] }
          end
        end

        def hiss_band_distance(other, offsets) = band_distance(hiss_band_powers, other.hiss_band_powers, offsets)

        # The level of each band, in decibels of full scale.
        def band_levels(edges)
          @band_levels ||= band_powers(edges).map { |power| power.positive? ? 10 * Math.log10(power) : -200.0 }
        end

        # How far each band of this window is over +other+'s less +gain_db+, in decibels, over the
        # bands either window has over its floor. A band under its floor is held at it.
        def band_gaps(other, edges, gain_db, floors)
          ours = band_levels(edges)
          theirs = other.band_levels(edges).map { |level| level - gain_db }
          ours.each_index.filter_map do |band|
            next unless ours[band] > floors[band] || theirs[band] > floors[band]

            [ours[band], floors[band]].max - [theirs[band], floors[band]].max
          end
        end

        # The power in each band between +edges+. The window is padded to four times the next power
        # of two over it, so a low band holds several of the transform's bins at either of two
        # sample rates and reads the same at both.
        def band_powers(edges)
          padded = size * 4
          weighted = Array.new(padded, 0.0)
          samples.each_index { |at| weighted[at] = samples[at] * hann[at] }
          real, imaginary = FastFourier.transform(weighted, FastFourier.order(padded))
          scale = 2.0 / (padded * hann.sum { |weight| weight * weight })
          edges.each_cons(2).map do |low, high|
            bins = (low * padded / @side.rate).ceil...(high * padded / @side.rate).ceil
            bins.sum { |bin| (real[bin]**2) + (imaginary[bin]**2) } * scale
          end
        end

        private

        # The root mean square, over the bands either has within HISS_BAND_FLOOR_DB of its loudest,
        # of how far the second's band is from the first's less +offsets+ (what the second is
        # expected to be over the first in each), in decibels. A band under that is held at it.
        def band_distance(first_powers, second_powers, offsets)
          decibels = ->(power) { power.positive? ? 10 * Math.log10(power) : -200.0 }
          ours = first_powers.map(&decibels)
          theirs = second_powers.each_with_index.map { |power, band| decibels.call(power) - offsets[band] }
          top = [ours.max, theirs.max].max - HISS_BAND_FLOOR_DB
          read = ours.each_index.select { |at| ours[at] > top || theirs[at] > top }
          return 0.0 if read.empty?

          Math.sqrt(read.sum { |at| ([ours[at], top].max - [theirs[at], top].max)**2 } / read.size)
        end

        # The pitch of +part+ (FramePitch), read from every sample: reading from every other one
        # (each
        # the average of two) halves the work and doubles the error in cents at a high note.
        def pitch_of(part, before, limit: FramePitch::PITCHED_FIGURE_LIMIT)
          FramePitch.hertz_of(part, rate: @side.rate.to_f, before: before, limit: limit, matches: @side.matches)
        end

        def read_alike_beside?
          [-WINDOW_SECONDS / 2, WINDOW_SECONDS / 2].all? do |apart|
            at = @at + apart
            next false if at.negative? || at + WINDOW_SECONDS > @side.seconds

            beside = @side.window(at).hertz
            !beside.nil? && (1200 * Math.log2(beside / hertz)).abs <= SoundMatch.pitch_limit_cents(hertz)
          end
        end

        # Whether the window lies in a note that ends within HELD_SPAN_SECONDS of its start.
        def in_short_note?
          span = @side.note_span_at(@at)
          !span&.stop.nil? && span.stop - span.start < HELD_SPAN_SECONDS
        end

        # The samples before the window, which a long wave is matched back into.
        def room_before = centred(@side.samples_between(@at - (WINDOW_SECONDS / 2), @at))

        def centred(values)
          return values if values.empty?

          mean = values.sum / values.size
          values.map { |value| value - mean }
        end

        # The transform's size: the next power of two over the window, the window padded with
        # nought.
        def size = @size ||= 1 << Math.log2(samples.size).ceil

        def hann = (@hann ||= Array.new(samples.size) { |at| 0.5 - (0.5 * Math.cos(2 * Math::PI * at / (samples.size - 1))) })

        # The power of the window at one frequency: the Hann-weighted sum of the samples against a
        # sine and a cosine of it, squared.
        def power_at(hertz)
          turn = 2 * Math::PI * hertz / @side.rate
          real = imaginary = 0.0
          samples.each_with_index do |sample, at|
            weighted = sample * hann[at]
            real += weighted * Math.cos(turn * at)
            imaginary += weighted * Math.sin(turn * at)
          end
          (real * real) + (imaginary * imaginary)
        end

        def bin_of(hz) = (hz * size / @side.rate).round

        # The power in each bin, as a share of the window's mean square: the same for a recording
        # whatever its rate, so the bands of two recordings' windows are comparable.
        def spectrum
          @spectrum ||= begin
            length = samples.size
            hann = Array.new(length) { |at| 0.5 - (0.5 * Math.cos(2 * Math::PI * at / (length - 1))) }
            weighted = Array.new(size, 0.0)
            samples.each_index { |at| weighted[at] = samples[at] * hann[at] }
            real, imaginary = FastFourier.transform(weighted, FastFourier.order(size))
            scale = 1.0 / (size * hann.sum { |weight| weight * weight })
            Array.new((size / 2) + 1) { |bin| ((real[bin]**2) + (imaginary[bin]**2)) * scale }
          end
        end
      end
      private_constant :Window

      # The start of one note of one recording, read where no window lies in it. It reads less
      # exactly the shorter it is.
      class NoteStretch < Window
        # The pitch read over the stretch alone: what is before a note is no part of it.
        def hertz
          return @hertz if defined?(@hertz)

          @hertz = pitch_of(samples, [])
        end

        def sure?
          return @sure if defined?(@sure)

          @sure = !pitch_of(samples, [], limit: FramePitch::YIN_THRESHOLD).nil?
        end

        # A stretch is read whole, so it has a pitch of its own or none.
        def unpitched? = !sure?

        # How many whole waves of its pitch the stretch holds.
        def waves = hertz ? (samples.size * hertz / @side.rate).floor : 0

        # The loudness over the whole waves the stretch holds: part of a wave more reads louder or
        # quieter by where the stretch is cut.
        def level_db = @level_db ||= power_db(whole_waves(samples))

        # How fast the loudness moves from the first half of the stretch to the second, in decibels
        # a second.
        def fall_db_per_second
          half = samples.size / 2
          levels = [samples[0, half], samples[half, half]].map { |part| power_db(whole_waves(part)) }
          (levels[1] - levels[0]).abs * @side.rate / half
        end

        # How far, in cents, a pitch of +hertz+ read from this stretch may be out: the error of a
        # whole window's reading, and what the stretch's length and its fade add. A wave's edges
        # fall on whole samples, and the pitch is found by matching the stretch against itself over
        # half of it (de Cheveigné and Kawahara, 2002, the YIN paper), so an edge one sample out in
        # that half is a period out by 2 parts in the stretch's count of samples.
        def reading_error_cents(hertz)
          PITCH_READING_FLOOR_CENTS + (PITCH_READING_CENTS_A_HERTZ * hertz) + (1200 * Math.log2(1 + (2.0 / samples.size))) +
            (1200 * Math.log2(1 + fade_error_waves(hertz)))
        end

        # How far out a fade can put the wave found, as a part of the wave. The match of the stretch
        # against itself is best where the difference stops falling, and where the loudness falls by
        # a part +g+ a sample that point moves. For a sine wave of +t+ samples, matched over half of
        # the +n+ samples, it moves at most g * t * t / (2 * pi * pi * (n - t / pi)) of a wave, by
        # where in the wave the stretch is cut: from the sum of the wave times its slope over the
        # half, which is half the change of its square, against the sum of its slope squared. A
        # triangle wave moves no further. Square and saw waves are placed by their edges, which a
        # fade does not move.
        def fade_error_waves(hertz)
          fall = fall_db_per_second * Math.log(10) / 20 / @side.rate
          wave = @side.rate / hertz
          fall * wave * wave / (2 * Math::PI * Math::PI * (samples.size - (wave / Math::PI)))
        end

        private

        def whole_waves(part)
          count = hertz ? (part.size * hertz / @side.rate).floor : 0
          count.positive? ? centred(part.first((count * @side.rate / hertz).round)) : centred(part)
        end

        def power_db(part)
          power = part.sum { |value| value * value } / part.size
          power.positive? ? 10 * Math.log10(power) : -200.0
        end
      end
      private_constant :NoteStretch
    end
  end
end
