# frozen_string_literal: true

module VBlank
  module Playthroughs
    # One way the two cartridges' heard sound differs: a difference SoundMatch found (+found+, a
    # Diagnostics::SoundMatch::Difference), on one speaker alone (+speaker+, :left or :right) where
    # the two speakers mixed are alike, or nil for one found in the mixed sound; or on one voice
    # played
    # alone (+voice+, :square1 say) where the two mixed are alike, a voice the mix hid.
    HeardDifference = Data.define(:found, :speaker, :voice) do
      def initialize(found:, speaker: nil, voice: nil) = super
    end

    # Two cartridges' heard sound on the same presses, in the same emulator: a port's cartridge
    # beside the original it is made from. The same mixer makes both sounds, so the two are held to
    # the one standard comparison, Diagnostics::SoundMatch: lined up, then each note's start and
    # end, loudness, pitch and tone compared in windows of a fixed length, with nothing for a game
    # to widen.
    #
    #   compared = HeardComparison.play(tape, ours, "original.sfc")
    #   compared.alike?            # => false
    #   compared.report            # => "The two recordings do not sound alike. At 1.230 s ..."
    #   compared.mixed.lag_seconds # how far the second starts after the first
    #
    # The settings are SoundMatch's, and each is the game's to give with its reason beside it, for
    # what the two cartridges differ by by their make alone: +max_lag_seconds+, +pops+ (the moments
    # a click is expected, each with what makes it) and +harmonics_to_hz+, and +gain_db+ (how much
    # louder the second is than the first) only for two cartridges of different consoles, whose
    # emulators do not mix alike. Two cartridges played by one emulator from power-on have no
    # start-up and no gain between them, so with no settings the two must start within a quarter
    # of a frame (SoundMatch::ONSET_APART_SECONDS) and be as loud.
    #
    # A setting this once took (heard_above, first_heard_frames_apart,
    # level_share_apart, ending_frames_apart, level_stretch_frames, pitch_cents_apart,
    # line_up_within_frames) is refused, naming what replaced it.
    #
    # Each speaker. The comparison is of the two speakers mixed, and where those are alike of each
    # speaker alone (+speakers+, :left and :right to a SoundMatch::Result): a sound on the wrong
    # speaker is a difference of its own, naming the speaker.
    #
    # Each voice. Where the console's emulator can play one voice alone (the Advance's and the
    # Color's four, the Genesis's six FM voices and four square and noise voices, the Super
    # Nintendo's eight), the tape is played again on both once for each voice, that voice alone, and
    # compared the same way: +voices+ is each voice's name to its own HeardComparison, so a failure
    # names the voice that differs. A voice that differs is a difference even where the two mixed
    # are alike, since a wrong note on a quiet voice under a loud right one is hidden in the mix
    # (the pitch of the mix is the loud one's). Empty where the two differ and no voice can be
    # played alone; nil where none can, or the game chose its voices (+hearing+).
    #
    # In a test this is Testing::HeardAlike#assert_heard_alike.
    #
    # Voices that play recordings. A recording played at a wrong rate is often a sound with no one
    # pitch that a window reads, so where such a voice is played alone each of its notes' pitch is
    # read from its whole course too (SoundMatch.compare, +recorded:+; the console says which voices
    # those are, Console::Kit#voices_playing_recordings). A stretch too short to read is not
    # compared, and is listed. A voice of which nothing could be read is a difference unless the
    # game names it (+not_judged:+). Where a mixer puts two recordings out of one voice at once, the
    # louder of them is what its pitch is read from.
    #
    # Chosen voices. +hearing+ is the voices heard on each side where the game chose them (the first
    # cartridge's list, then the second's), and nil where every voice was heard.
    #
    # +first+ and +second+ are what each cartridge put out, the two speakers mixed, as
    # Diagnostics::SoundRecordings, and +recordings+ the same pair for #write_wav. +mixed+ is
    # SoundMatch's answer for them. +frames_stepped+ is how many frames each cartridge's emulator
    # stepped to make its sound, the first's and then the second's (Diagnostics::Verifier#frames_played):
    # every frame of the tape from power-on, or the frames after the start where each was put there
    # from a snapshot
    # (and the few before it an emulator plays for its sound to settle,
    # Console::Kit#frames_sound_settles_after_load).
    HeardComparison = Data.define(:first, :second, :mixed, :speakers, :voices, :hearing, :frames_stepped, :differences) do
      def initialize(first:, second:, mixed:, differences:, speakers: nil, voices: nil, hearing: nil, frames_stepped: nil) = super

      def recordings = [first, second]
    end

    class HeardComparison
      SPEAKERS = %i[left right].freeze
      # What a side of +hearing+ names for a cartridge's sound effects alone, on whichever voices they are.
      SOUND_EFFECTS = :sound_effects

      # The settings SoundMatch takes, which a comparison passes on.
      MATCH_SETTINGS = %i[gain_db max_lag_seconds max_lag_reason pops harmonics_to_hz].freeze

      # How far apart in time two cartridges of one console may start unless a game says more: the
      # two are played by one emulator from power-on, so nothing in the console starts one later
      # than the other, and what is left is where in a frame each game's first note falls. A
      # quarter of a frame, as for a note's start (SoundMatch::ONSET_APART_SECONDS). A tune a frame
      # late is past it. A game whose two cartridges take different frames to reach the tune says
      # how many with `max_lag_seconds:`, or plays a lead-in (`lead_ins:`), which is not counted.
      SAME_CONSOLE_LAG_SECONDS = Diagnostics::SoundMatch::ONSET_APART_SECONDS

      # The most pops a game may name. Each hides every short note within a window of it, so a long
      # list hides the notes the comparison is there to hold.
      MOST_POPS = 4

      # What a setting this comparison once took is now. Each one let two sounds differ by more than
      # the comparison allows now, and none has a replacement that does the same.
      REMOVED_SETTINGS = {
        each_voice: "it let a game leave out playing each voice alone. Every voice is now played alone, since a wrong note " \
                    "on a quiet voice is hidden in the mix",
        heard_above: "it set how quiet a silent frame is. The silence is now read from the recording",
        first_heard_frames_apart: "it let the first sounds start that many frames apart. Every note's start is now held to a " \
                                  "quarter of a frame, after the two are lined up",
        level_share_apart: "it let the loudness differ by a share. The loudness is now held to 1.5 dB in each window",
        ending_frames_apart: "it let the endings differ. Every note's end is now held to a quarter of a frame",
        level_stretch_frames: "it averaged the loudness over frames. The loudness is now compared in each window of 46 ms",
        pitch_cents_apart: "it let the pitch differ by a number of cents. The pitch is now held to what reading it can tell " \
                           "apart (SoundMatch.pitch_limit_cents), 15 cents at 440 Hz",
        line_up_within_frames: "it moved the second sound to line up with the first. The two are now lined up by their " \
                               "loudness, as far apart as `max_lag_seconds:` allows"
      }.freeze

      # What a comparison measured of each side: both speakers mixed and each alone, and how many
      # frames its emulator stepped to make them (Verifier#frames_played).
      Side = Data.define(:mixed, :left, :right, :frames_stepped, :generated) do
        # The Side of +played+ (a played playthrough or tape: its +game+ and its +frames+), heard
        # from the frame after +starts_after+. +generated+ is where a chip's noise generator played
        # (SoundMatch.compare, +generated:+).
        def self.of(played, starts_after = 0, generated: [])
          counted = played.frames - starts_after
          by_speaker = SPEAKERS.to_h { |speaker| [speaker, Diagnostics::SoundRecording.heard_in(played.game, frames: counted, speaker: speaker)] }
          new(mixed: Diagnostics::SoundRecording.heard_in(played.game, frames: counted), **by_speaker,
              frames_stepped: played.game.frames_played, generated: generated)
        end
      end
      private_constant :Side

      # Play +presses+ (a Tape, or a Playthrough, whose script is played on +first+ and the presses
      # it made on +second+) on both cartridges from power-on, and compare what each put out.
      # +lead_ins+ is a playthrough for each cartridge to play first, not counted (Playthrough#play),
      # for two cartridges that reach the first screen by different roads. +each_speaker+ false
      # compares the speakers mixed alone, for two that are meant to place their sound differently;
      # The rest, +match+, are SoundMatch's
      # (MATCH_SETTINGS).
      #
      # +hearing+ chooses the voices heard on each side, the first cartridge's list and then the
      # second's, by the names Diagnostics::Verifier#channels gives: `hearing: [[:square1], [:square2]]`.
      # Only those are heard from power-on, so one sound is held to the original's while the rest
      # under it differs, on whichever voice each cartridge plays it. The two lists need not name the
      # same voices, or as many. Every measure is taken of what is heard; no voice is played alone
      # afterwards, since the game has chosen them.
      #
      # A side can be +:sound_effects+ in place of its list: that cartridge's sound effects alone,
      # on whichever voices its sound player put their notes, frame by frame
      # (`hearing: [:sound_effects, [:voice0]]`). It is for a build whose player moves an effect's
      # notes between voices the tune also plays on, so no list of voices hears the effect without
      # some of the tune. Each frame is heard on the voices the effects hold at its end
      # (Verifier#sound_effect_voices), read off a second console playing a frame ahead, and no
      # other (VoiceReplay#effects_side says why). The sound chip runs a little behind the
      # processor, so a frame a voice changes hands on starts with a few samples of whoever had it
      # before, inside that one frame: an effect alone is heard from the frame it starts on to the
      # frame it ends on. It needs a cartridge built here, whose build says where its player keeps
      # who holds each voice, for a console whose player moves an effect's notes between voices:
      # the Super Nintendo's. Heard so, it plays the tape twice.
      #
      # ### Starting after a frame
      #
      # +starting_after+ is a frame of the tape, by its number or by the name of one of its moments,
      # that each cartridge is played to without being heard: the sound is compared from the frame
      # after. With +snapshots+ (a SnapshotCache) each is put on that frame from a snapshot of its
      # console, made the first time and loaded every time after, the same snapshot a picture
      # comparison or a probe started there loads (Comparison, Probe). So a comparison of a moment
      # deep in a tape costs the frames it hears, for each voice played alone too (and, on a console
      # below, a few frames before the start). Without +snapshots+ each is played there from
      # power-on. A start takes a tape, not a playthrough, whose presses are known only once it has
      # played every frame from power-on.
      #
      # On the Advance and the Color the sound after a snapshot is put back is the console's own,
      # sample for sample. bsnes's and Genesis Plus GX's output does not come back at once, so on
      # the Super Nintendo and the Genesis the snapshot is of a few frames before the start, which
      # are played unheard (Console::Kit#frames_sound_settles_after_load says how many, and why).
      #
      # The recordings are of the frames after the start alone, and frames are still counted from
      # power-on. So a sound that started before the start is heard from the start: a test of a
      # sound already playing at the start says so in its +pops+ or starts earlier. A start takes no
      # lead-ins: the frames before it are not heard, so a lead-in has nothing to keep out of the
      # count.
      #
      # A voice played alone (+hearing+, each voice's replay, :sound_effects) is put on the start
      # from a snapshot of its own, of a console that heard those voices alone from power-on: what
      # an emulator has already mixed when the snapshot is taken is of the voices it heard, and from
      # a snapshot of every voice the first frame after the start would carry the others. So each
      # voice replayed costs the frames before the start once, the first time. The voices are chosen
      # before the snapshot is put back, and kept as it loads (Diagnostics::Verifier#load_state).
      #
      # The :sound_effects side opens two consoles on the start, the one heard from a snapshot that
      # heard nothing and the one a frame ahead from the mixed sound's, and the one ahead plays each
      # frame first from there as it does from power-on. An effect sounding as the start comes is
      # heard from the start, as any sound is.
      def self.play(presses, first, second, lead_ins: [nil, nil], each_speaker: true,
                    hearing: nil, starting_after: nil, snapshots: nil, not_judged: {}, **match)
        refuse_removed_settings!(match)
        refuse_unknown_settings!(match)
        match = settings_for_match(match, first, second)
        refuse_unnamed_not_judged!(not_judged)
        refuse_lead_ins_not_pair!(lead_ins)
        refuse_unusable_presses!(presses, lead_ins)
        refuse_hearing_not_pair!(hearing)
        refuse_unusable_start!(presses, starting_after, snapshots, lead_ins)
        replays = [first, second].zip(lead_ins).map do |cartridge, lead_in|
          VoiceReplay.new(cartridge, lead_in, snapshots: snapshots)
        end
        replays.zip(hearing) { |replay, voices| replay.refuse_unknown_voices!(voices) } if hearing
        from_power_on = starting_after.nil? && !(hearing && presses.is_a?(Tape))
        # A start is given a tape (refuse_unusable_start!), so it plays nothing here.
        played = presses_led_in(presses, lead_ins[0]).play(first, lead_in: lead_ins[0]) if from_power_on || presses.is_a?(Playthrough)
        tape = presses.is_a?(Tape) ? presses : played.tape
        start = start_frame_on(tape, starting_after)
        sides = if hearing || !from_power_on
                  replays.zip(hearing || [nil, nil]).map { |replay, voices| replay.side(tape, voices, start) }
                else
                  [Side.of(played), Side.of(presses_led_in(tape, lead_ins[1]).play(second, lead_in: lead_ins[1]))]
                end
        chosen = chosen_recording_voices(hearing, replays)
        settings = chosen.empty? ? match : match.merge(recorded_settings(start, lead_ins))
        compared = between(sides, settings, each_speaker: each_speaker, hiss: noise_only?(hearing)).with(hearing: hearing)
        why = why_recordings_unread(hearing, replays)
        compared = with_unread_listed(compared, sides, why) if why
        return with_unjudged(compared, chosen, not_judged) if hearing

        with_each_voice_alone(compared, replays, tape, start, match, lead_ins, not_judged)
      end

      # The first cartridge's chosen voices where every voice chosen on both sides plays recordings,
      # else none.
      def self.chosen_recording_voices(hearing, replays)
        return [] if hearing.nil?

        all_recorded = hearing.zip(replays).all? do |voices, replay|
          voices.is_a?(Array) && voices.all? { |voice| replay.voice_plays_recordings?(voice) }
        end
        all_recorded ? hearing.first : []
      end

      # Why the pitch of some recordings was not read, or nil where each was: a cartridge plays
      # recordings on a console where the comparison reads no recording's pitch, or +hearing+ chose
      # a voice that plays recordings, or a console's sound effects, beside others.
      def self.why_recordings_unread(hearing, replays)
        return :console if replays.any?(&:recordings_beyond_reading?)
        return nil unless replays.all?(&:reads_recording_pitches?)
        return nil if hearing.nil?
        return :sound_effects if hearing.include?(SOUND_EFFECTS)

        records = hearing.zip(replays).any? { |voices, replay| voices.any? { |voice| replay.voice_plays_recordings?(voice) } }
        return nil unless records
        return :mixed_voices if chosen_recording_voices(hearing, replays).empty?

        # One shift of pitch is fitted to the voices together, so only the loudest is read.
        :several_voices if hearing.any? { |voices| voices.size > 1 }
      end

      # +compared+ saying that the pitch of recordings was not compared, and +why+.
      def self.with_unread_listed(compared, sides, why)
        first = sides.first.mixed
        listed = Diagnostics::SoundMatch::NotCompared.new(at: 0.0, seconds: first.samples.size.fdiv(first.rate), why: why)
        compared.with(mixed: compared.mixed.with(not_compared: [*compared.mixed.not_compared, listed]))
      end

      # What a comparison of voices that play recordings is held to beyond the game's settings.
      # Where what is heard begins at power-on (no +starting_after+ and no +lead_ins+), the click a
      # console makes as its sound switches on is a pop there, and so no note of the voice, where
      # both cartridges make it.
      def self.recorded_settings(starting_after, lead_ins)
        { recorded: true, power_on_click: lead_ins.compact.empty? && (starting_after.nil? || starting_after.zero?) }
      end

      # +compared+, of the recording voices +voices+, with a difference of its own where no stretch of them could be
      # judged and the game did not name every one of them as such.
      def self.with_unjudged(compared, voices, not_judged)
        mixed = compared.mixed
        return compared if voices.empty? || mixed.judged.positive? || notes_on_one_side?(mixed) || !unjudged_sound?(mixed)
        return compared if voices.all? { |voice| not_judged.key?(voice) }

        at = mixed.not_compared.first&.at || 0.0
        found = Diagnostics::SoundMatch::Difference.new(at: at, kind: :not_judged, expected: nil, got: voices)
        compared.with(differences: compared.differences + [HeardDifference.new(found: found)])
      end

      # Whether one side has a note the other does not, which is difference enough: nothing of
      # it can have its pitch judged.
      def self.notes_on_one_side?(mixed)
        mixed.differences.any? { |difference| %i[missing_note extra_note].include?(difference.kind) }
      end

      # Why a stretch is listed that is no stretch of a recording left unjudged.
      NOT_OF_RECORDINGS = %i[power_on_click no_pitch short_tone].freeze
      private_constant :NOT_OF_RECORDINGS

      # Whether +mixed+, of a voice with no stretch judged, has sound that ought to have been: a
      # stretch too short to read, or sound heard with no stretch listed at all. A voice whose every
      # sound is a chip's noise generator's has nothing to judge.
      def self.unjudged_sound?(mixed)
        listed = mixed.not_compared.reject { |stretch| NOT_OF_RECORDINGS.include?(stretch.why) }
        return listed.any?(&:too_short?) if listed.any?

        heard?(mixed)
      end
      private_class_method :chosen_recording_voices, :why_recordings_unread, :with_unread_listed, :recorded_settings,
                           :with_unjudged, :notes_on_one_side?, :unjudged_sound?

      # +compared+ with each voice played alone beside it. A voice that differs is a difference
      # of the comparison too: the mix can hide it.
      def self.with_each_voice_alone(compared, replays, tape, start, match, lead_ins, not_judged)
        names = replays.first.voices
        return compared.alike? ? compared : compared.with(voices: {}) if names.empty?

        voices = names.to_h do |voice|
          alone = replays.map { |replay| replay.side(tape, [voice], start) }
          silent = silent_voice_settings(console: replays.first.cartridge.console, starting_after: start)
          recorded = replays.all? { |replay| replay.voice_plays_recordings?(voice) }
          settings = recorded ? match.merge(silent, recorded_settings(start, lead_ins)) : match.merge(silent)
          one = between(alone, settings, each_speaker: false, hiss: noise_voice?(voice))
          [voice, recorded ? with_unjudged(one, [voice], not_judged) : one]
        end
        hidden = voices.filter_map do |voice, one|
          found = one.differences.map(&:found).find { |difference| difference.kind != :never_heard }
          HeardDifference.new(found: found, voice: voice) if found && compared.alike?
        end
        compared.with(voices: voices, differences: compared.differences + hidden)
      end

      private_class_method :with_each_voice_alone

      # The level of the Color chip's switch-on pop (see Console::COLOR), asked by the
      # comparison's tests.
      COLOR_UNUSED_VOICE_DB = Console::COLOR.unused_voice_db

      # What a voice played alone is held to beyond the game's settings: on the Color, from power-on
      # (+starting_after+ nil or 0, since the first SoundMatch::SETTLING_SECONDS of a recording are
      # the chip settling only there), a voice silent on both sides but for its pop is alike
      # (SoundMatch.compare, +silent_below_db+). Asked by the tests of the comparison.
      def self.silent_voice_settings(console:, starting_after:)
        silent = Console.for(console).description.unused_voice_db
        return {} unless silent && (starting_after.nil? || starting_after.zero?)

        { silent_below_db: silent }
      end

      # The comparison of two Sides by SoundMatch's rules (+match+ are its settings), the speakers
      # mixed and, where the two are alike, each speaker alone.
      def self.between(sides, match, each_speaker:, hiss: false)
        match = match.merge(generated: sides.map(&:generated))
        mixed = compare_sound(sides.map(&:mixed), match, hiss)
        found = [never_heard(mixed)].compact + mixed.differences.map { |difference| HeardDifference.new(found: difference) }
        speakers = nil
        if each_speaker && found.empty?
          speakers = SPEAKERS.to_h { |speaker| [speaker, compare_speaker(sides.map(&speaker), match, hiss)] }
          found = speakers.flat_map do |speaker, result|
            result.differences.map { |difference| HeardDifference.new(found: difference, speaker: speaker) }
          end
        end
        new(first: sides[0].mixed, second: sides[1].mixed, mixed: mixed, speakers: speakers, differences: found,
            frames_stepped: sides.map(&:frames_stepped))
      end
      private_class_method :between

      def self.compare_sound(recordings, match, hiss) = Diagnostics::SoundMatch.compare(*recordings, hiss: hiss, **match)
      private_class_method :compare_sound

      # One speaker of the two, compared where the mix was heard: a speaker silent on both sides,
      # as of a sound panned away from it, is alike.
      def self.compare_speaker(recordings, match, hiss)
        result = compare_sound(recordings, match, hiss)
        result.with(differences: result.differences.reject { |difference| difference.kind == :never_heard })
      end
      private_class_method :compare_speaker

      # Whether +mixed+ compared a note: one of the first's, or one only the second has.
      def self.heard?(mixed) = mixed.notes.positive? || mixed.differences.any? { |difference| difference.kind == :extra_note }
      private_class_method :heard?

      # Both cartridges silent is a difference of its own: nothing was compared. (One silent is a
      # note the other does not have.) SoundMatch finds it itself, except in two silent under
      # +silent_below_db+, which it takes as alike.
      def self.never_heard(mixed)
        return if heard?(mixed) || mixed.differences.any? { |difference| difference.kind == :never_heard }

        HeardDifference.new(found: Diagnostics::SoundMatch::Difference.new(at: 0.0, kind: :never_heard, expected: nil, got: nil))
      end
      private_class_method :never_heard

      # Whether every voice chosen is a noise voice, whose hiss has no pitch.
      def self.noise_only?(hearing)
        return false if hearing.nil?

        hearing.all? { |voices| voices.is_a?(Array) && voices.all? { |voice| noise_voice?(voice) } }
      end

      def self.noise_voice?(voice) = voice.to_s.start_with?("noise")
      private_class_method :noise_only?, :noise_voice?

      def self.refuse_removed_settings!(match)
        removed = match.keys & REMOVED_SETTINGS.keys
        return if removed.empty?

        words = removed.map { |setting| "`#{setting}:` (#{REMOVED_SETTINGS.fetch(setting)})" }.join(", ")
        raise ArgumentError, "The comparison was given #{words}. The sound is now compared one standard way " \
                             "(Diagnostics::SoundMatch), and no setting makes it allow more difference in pitch, loudness or " \
                             "when a note starts. To fix this, remove them. A game gives only what its two cartridges differ " \
                             "by by their make: #{MATCH_SETTINGS.map { |setting| "`#{setting}:`" }.join(', ')}."
      end

      # SoundMatch's settings for +match+ (the game's): the lag a game names or the one two
      # cartridges of a console have, the pops as moments, and a gain only between consoles.
      def self.settings_for_match(match, first, second)
        refuse_gain_within_one_console!(match, first, second)
        pops = match.key?(:pops) ? refuse_unnamed_or_many_pops!(match[:pops]) : nil
        refuse_max_lag_without_reason!(match)
        { max_lag_seconds: SAME_CONSOLE_LAG_SECONDS }.merge(match.except(:max_lag_reason)).merge(pops ? { pops: pops } : {})
      end
      private_class_method :settings_for_match

      # A lag other than the quarter of a frame two cartridges of one console have is a lag the game
      # explains: `max_lag_seconds: 0.05, max_lag_reason: "the original waits for its logo"`.
      def self.refuse_max_lag_without_reason!(match)
        reason = match[:max_lag_reason]
        named = reason.is_a?(String) && !reason.strip.empty?
        if match.key?(:max_lag_seconds) && !named
          raise ArgumentError, "`max_lag_seconds: #{match[:max_lag_seconds]}` was given with no reason. Say why the two cartridges " \
                               "start apart, as a pop is named: `max_lag_seconds: #{match[:max_lag_seconds]}, " \
                               "max_lag_reason: \"the original shows its logo first\"`. A tune that starts late is otherwise a difference."
        end
        return unless match.key?(:max_lag_reason) && !match.key?(:max_lag_seconds)

        raise ArgumentError, "`max_lag_reason:` was given with no `max_lag_seconds:`. To fix this, give the lag the reason is for, or remove the reason."
      end

      def self.refuse_gain_within_one_console!(match, first, second)
        return if match[:gain_db].nil? || match[:gain_db].zero?
        return if Playthrough.cartridge_from(first).console != Playthrough.cartridge_from(second).console

        raise ArgumentError, "The comparison was given `gain_db: #{match[:gain_db]}`. Both cartridges are played by one " \
                             "emulator, which mixes them the same way, so one is not louder than the other by its make. " \
                             "To fix this, remove `gain_db:`. A sound that is louder is a difference."
      end

      # +pops+ as a list of moments: a Hash of each moment, in seconds, to what makes the click there,
      # and no more than MOST_POPS of them.
      def self.refuse_unnamed_or_many_pops!(pops)
        return [] if pops.respond_to?(:empty?) && pops.empty?

        unless pops.is_a?(Hash) && pops.values.all? { |reason| reason.is_a?(String) && !reason.strip.empty? }
          raise ArgumentError, "`pops:` was #{pops.inspect}. Name each moment a click is expected with what makes it: " \
                               "`pops: { 1.34 => \"the bass voice is switched off\" }`."
        end
        if pops.size > MOST_POPS
          raise ArgumentError, "`pops:` names #{pops.size} moments, and at most #{MOST_POPS} are allowed. Each hides every short " \
                               "note near it from the comparison. To fix this, name only the moments a click is expected."
        end
        pops.keys
      end
      private_class_method :refuse_gain_within_one_console!, :refuse_unnamed_or_many_pops!, :refuse_max_lag_without_reason!

      def self.refuse_unknown_settings!(match)
        unknown = match.keys - MATCH_SETTINGS
        return if unknown.empty?

        raise ArgumentError, "The comparison was given #{unknown.map { |setting| "`#{setting}:`" }.join(', ')}, which it does not take. " \
                             "To fix this, give only #{MATCH_SETTINGS.map { |setting| "`#{setting}:`" }.join(', ')}."
      end
      private_class_method :refuse_removed_settings!, :refuse_unknown_settings!

      def self.refuse_unnamed_not_judged!(not_judged)
        return if not_judged.is_a?(Hash) && not_judged.values.all? { |reason| reason.is_a?(String) && !reason.strip.empty? }

        raise ArgumentError, "`not_judged:` was #{not_judged.inspect}. Name each voice that cannot be judged with why: " \
                             "`not_judged: { sample_a: \"its one sound is a click\" }`."
      end
      private_class_method :refuse_unnamed_not_judged!

      def alike? = differences.empty?

      # The first difference, or nil where the two are alike.
      def difference = differences.first

      # Both cartridges' sound written to +path+ as one WAV file for a person to hear (SoundRecording.write_pair):
      # +layout+ :in_turn plays the first and then the second, :side_by_side the first on the left speaker
      # and the second on the right. Answers +path+.
      def write_wav(path, layout:)
        Diagnostics::SoundRecording.write_pair(path, *recordings, layout: layout)
      end

      # A tape says whether it was recorded after a lead-in, and is refused played another way. Each
      # cartridge here has a lead-in of its own or none, so each is handed the tape saying its own.
      def self.presses_led_in(presses, lead_in)
        presses.is_a?(Tape) ? presses.started_from(save: nil, led_in: !lead_in.nil?) : presses
      end

      def self.refuse_lead_ins_not_pair!(lead_ins)
        return if lead_ins.is_a?(Array) && lead_ins.size == 2

        raise ArgumentError, "`lead_ins:` was #{lead_ins.inspect}. It must be a list of two, the first cartridge's " \
                             "lead-in and then the second's, each a playthrough or nil: `lead_ins: [nil, past_the_logos]`."
      end

      def self.refuse_unusable_presses!(presses, lead_ins)
        unless presses.is_a?(Tape) || presses.is_a?(Playthrough)
          raise ArgumentError, "The presses were #{presses.inspect}. Give a tape (`played.tape`, `Tape.read`) or a " \
                               "playthrough (`VBlank.playthrough`)."
        end
        return unless presses.is_a?(Tape)

        presses.refuse_seed_frame_by_frame!("a comparison of sound")
        if presses.in_passes
          raise ArgumentError, "This tape counts passes, and the sound is compared frame by frame. To fix this, give a " \
                               "tape of frames: `tape.in_frames_on(cartridge)`."
        end
        if presses.recorded_from_save?
          raise ArgumentError, "This tape was recorded from a save, and the sound is compared from power-on. To fix " \
                               "this, give a tape recorded from power-on."
        end
        return unless presses.recorded_after_lead_in? && lead_ins.compact.empty?

        raise ArgumentError, "This tape was recorded after a lead-in, which is not on the tape. Give the lead-in of " \
                             "each cartridge: `lead_ins: [first_lead_in, second_lead_in]`."
      end
      private_class_method :presses_led_in, :refuse_lead_ins_not_pair!, :refuse_unusable_presses!

      # +hearing+ is nil, or each cartridge's voices as a pair, the first's and then the second's: each
      # a list of voices or SOUND_EFFECTS.
      def self.refuse_hearing_not_pair!(hearing)
        return if hearing.nil?
        return if hearing.is_a?(Array) && hearing.size == 2 &&
                  hearing.all? { |voices| voices == SOUND_EFFECTS || (voices.is_a?(Array) && !voices.empty?) }

        raise ArgumentError, "`hearing:` was #{hearing.inspect}. It must be a list of two, the first cartridge's voices " \
                             "and then the second's. Each is a list of voices or :sound_effects: " \
                             "`hearing: [[:square1], [:square2]]` or `hearing: [:sound_effects, [:voice0]]`."
      end
      private_class_method :refuse_hearing_not_pair!

      # What a start after a frame cannot be given: snapshots with no start, lead-ins, and a
      # playthrough in place of a tape. A lead-in's or a playthrough's presses are not known until
      # it has played from power-on, so nothing can say which snapshot they reach, and playing it
      # would cost every frame before the start the snapshot is there to save.
      def self.refuse_unusable_start!(presses, starting_after, snapshots, lead_ins)
        Playthrough.refuse_unusable_start!(starting_after, snapshots, what: "The comparison")
        return if starting_after.nil?

        unless lead_ins.compact.empty?
          raise ArgumentError, "The comparison was given `starting_after:` and `lead_ins:`. The frames before the start " \
                               "are not heard, so a lead-in is not needed. Remove `lead_ins:`, or remove `starting_after:`."
        end
        return if presses.is_a?(Tape)

        raise ArgumentError, "The comparison was given `starting_after:` and a playthrough. A playthrough's presses are " \
                             "known only after it plays every frame from power-on. To fix this, give a tape: " \
                             "`playthrough.play(ours).tape`, or `Tape.read(path)`."
      end

      # The frame of +tape+ the sound is heard after, 0 for power-on: a number, or a moment's frame,
      # before the tape's last, so something is left to hear.
      def self.start_frame_on(tape, starting_after) = tape.start_frame(starting_after, last_allowed: tape.frames - 1)
      private_class_method :refuse_unusable_start!, :start_frame_on

      # One cartridge's tape played again with only some voices heard: switched on, told which voices
      # to hear (Verifier#hearing) before its first frame, led in, and pressed through the tape a
      # stretch of frames at a time, as a playthrough presses it.
      class VoiceReplay
        # A replay's reader and the frames it played: what Side.of reads of a playing.
        Played = Data.define(:game, :frames)

        def initialize(cartridge, lead_in, snapshots: nil)
          @cartridge = cartridge
          @lead_in = lead_in
          @snapshots = snapshots
        end

        # The voices this cartridge's emulator can play alone: none on a console whose emulator mixes
        # them all.
        def voices
          reader = Playthrough.power_on(@cartridge)
          reader.respond_to?(:channels) ? reader.channels : []
        ensure
          reader&.close
        end

        # Whether +voice+ is one this cartridge's console plays recordings on.
        def voice_plays_recordings?(voice)
          Console.for(Playthrough.cartridge_from(@cartridge).console).voices_playing_recordings.include?(voice)
        end

        # Whether this cartridge's console has a voice heard alone that a recording's pitch is read
        # from.
        def reads_recording_pitches?
          Console.for(Playthrough.cartridge_from(@cartridge).console).voices_playing_recordings.any?
        end

        # Whether this cartridge is known to play recordings and no pitch of one is read: its
        # console has no voice for that, and either every sound there is a recording or the program
        # it was built from has one. A cartridge given as a file alone does not say.
        def recordings_beyond_reading?
          return false if reads_recording_pitches?

          cartridge = Playthrough.cartridge_from(@cartridge)
          Console.for(cartridge.console).every_voice_plays_recordings? ||
            cartridge.source_program&.walk&.any? { |node| node.kind == :sample } || false
        end

        # +voices+ refused before anything is played where this cartridge's console has no voice by one
        # of those names, or none can be heard alone.
        def refuse_unknown_voices!(voices)
          known = self.voices
          if known.empty?
            raise ArgumentError, "`hearing:` names voices, and this cartridge's emulator cannot play a voice alone. " \
                                 "To fix this, remove `hearing:`."
          end
          return refuse_unfollowable_effects! if voices == SOUND_EFFECTS

          unknown = voices - known
          return if unknown.empty?

          raise ArgumentError, "`hearing:` names #{unknown.map(&:inspect).join(', ')}, and this cartridge has no voice " \
                               "#{unknown.join(', ')}. Its voices are #{known.map(&:inspect).join(', ')}."
        end

        # :sound_effects refused where nothing can say which voices the effects hold on each frame: a
        # console whose player keeps each part of an effect on one voice, which a list can name, or a
        # cartridge not built here, whose build record would say where its player keeps that.
        def refuse_unfollowable_effects!
          reader = Playthrough.power_on(@cartridge)
          unless reader.respond_to?(:sound_effect_voices)
            raise ArgumentError, "`hearing:` asks for :sound_effects, and on this console each part of a sound effect " \
                                 "plays on one voice. To fix this, name the voices of the effect: " \
                                 "`hearing: [[:square2], [:square2]]`."
          end
          return if Playthrough.cartridge_from(@cartridge).built

          raise ArgumentError, "`hearing:` asks for :sound_effects of a cartridge that was not built here. Nothing " \
                               "says which voices its sound player gives its effects. To fix this, name the voices " \
                               "of that cartridge: `hearing: [:sound_effects, [:voice0]]`."
        ensure
          reader&.close
        end

        # The Side of +voices+ alone over +tape+'s frames after +start+, or of the sound effects
        # alone (SOUND_EFFECTS), or of every voice where +voices+ is nil.
        def side(tape, voices, start = 0)
          return effects_side(tape, start) if voices == SOUND_EFFECTS

          reader = opened(tape, start, voices)
          generated = step_noting_generator(reader, tape, (start + 1)..tape.frames, voices)
          Side.of(Played.new(game: reader, frames: tape.frames), start, generated: generated)
        ensure
          reader&.close
        end

        # +reader+ pressed through +frames+ of +tape+, answering the stretches [from, to] in seconds
        # after the first of them in which one of +voices+ played a chip's noise generator. A
        # console whose recording voices can play one is stepped a frame at a time and read after
        # each (Console::Kit#recording_voices_play_noise?).
        def step_noting_generator(reader, tape, frames, voices)
          kit = Console.for(cartridge.console)
          unless voices && kit.recording_voices_play_noise?
            step_through(reader, tape, frames)
            return []
          end

          seconds = Console.described(cartridge.console).frame_seconds
          at = 0
          noisy = false
          tape.presses_within(frames).flat_map do |stretch|
            keys = IR::Buttons.mask(stretch.buttons)
            stretch.frames.size.times.filter_map do
              was = noisy
              noisy = reader.step(1, keys: keys).noise_voices.intersect?(voices)
              span = [(at * seconds).to_f, ((at + 1) * seconds).to_f] if was || noisy
              at += 1
              span
            end
          end
        end

        # A console of this cartridge hearing +voices+ (every voice where nil), on frame +start+ of
        # +tape+: switched on and led in for 0, else put on that frame from a snapshot where there
        # are +snapshots+, or played there. The voices are chosen as it is switched on, before a
        # snapshot is put back: a Genesis's are chosen only before its first frame, and each reader
        # keeps its choice as a state loads (Verifier#load_state). The snapshot is of a console that
        # heard those voices alone from power-on (SnapshotCache#console_after's +hearing+).
        def opened(tape, start, voices)
          open = lambda do
            Playthrough.power_on(@cartridge).tap { |reader| reader.hearing(only: voices) if voices }
          end
          return open.call.tap { |reader| @lead_in&.play_as_lead_in(reader) } if start.zero?

          # An emulator whose sound comes back only after a few frames is put back that many frames
          # before the start, and plays them unheard (Console::Kit#frames_sound_settles_after_load).
          # A start no later than that has no frame to put it back on, and plays from power-on.
          snapshot_frame = start - Console.for(cartridge.console).frames_sound_settles_after_load
          return open.call.tap { |reader| step_through(reader, tape, 1..start) } unless @snapshots && snapshot_frame.positive?

          refuse_snapshot_without_save_memory!
          presses = SnapshotCache.presses_up_to(tape, snapshot_frame)
          @snapshots.console_after(presses, cartridge, hearing: voices, &open)
                    .tap { |reader| step_through(reader, tape, (snapshot_frame + 1)..start) }
        end

        # +reader+ pressed through +frames+ of +tape+ (none where the range is empty).
        def step_through(reader, tape, frames)
          return if frames.none?

          tape.presses_within(frames).each { |stretch| reader.step(stretch.frames.size, keys: IR::Buttons.mask(stretch.buttons)) }
        end

        # The cartridge, read once from its path where it was given by one.
        def cartridge = @cartridge = Playthrough.cartridge_from(@cartridge)

        # A cartridge whose console's snapshot would leave out what it saved, refused
        # (Console::Kit#snapshot_leaves_out_save_memory?).
        def refuse_snapshot_without_save_memory!
          kit = Console.for(cartridge.console)
          return unless kit.snapshot_leaves_out_save_memory?(cartridge)

          raise ArgumentError, "A cartridge of the comparison keeps a save, and a snapshot of a #{kit.title} does not " \
                               "hold what it saved. To fix this, remove `snapshots:`, and the cartridge is played to the start."
        end

        # The Side of the sound effects alone over +tape+'s frames.
        #
        # ### Why a second console plays a frame ahead
        #
        # The sound player decides who holds each voice as a frame is played, and the chip sounds
        # that frame's notes before it ends. So which voices to hear on a frame is known only once
        # it has been played. A second console, +ahead+, plays each frame first, on the same
        # presses, and the console heard then plays it with the voices the effects held at its end.
        # Heard with the voices held at the end of the frame before, an effect's first frame would
        # be silent; and with those as well, the frame after each of its notes would carry the
        # tune's next note there, since a recording's place stays held for a frame after its last
        # sample. What is left is the few samples of a frame the chip plays before a change reaches
        # it, inside the frame either way.
        #
        # From a start both consoles are put on the start's frame: the one ahead plays each frame
        # first there as well, so neither needs a snapshot of the frame after.
        def effects_side(tape, start)
          heard = opened(tape, start, [])
          ahead = opened(tape, start, nil)
          tape.presses_within((start + 1)..tape.frames).each do |stretch|
            keys = IR::Buttons.mask(stretch.buttons)
            stretch.frames.size.times do
              heard.hearing(only: ahead.step(1, keys: keys).sound_effect_voices).step(1, keys: keys)
            end
          end
          Side.of(Played.new(game: heard, frames: tape.frames), start)
        ensure
          heard&.close
          ahead&.close
        end
      end
      private_constant :VoiceReplay
    end
  end
end
