# frozen_string_literal: true

module VBlank
  module Audio
    # How the original's sound driver keeps time, described once for the whole game
    # (`sound_driver ...` in a game). A cartridge's sound driver is a small program of its own, and the
    # timing habits it had decide which beat each effect and song lands on. A port reads them from its
    # original, by measuring it in the emulator or by reading its sound code, and every build then
    # plays its effects on the beats the original did.
    #
    # Every setting left out keeps VBlank's own way, so a game that names none sounds as it always
    # did. A game that writes `sound_driver` and names no +interrupts_per_second+ gets the console's
    # own rate (Console::Description#sound_timer_rate, set by Builder#sound_driver), so only a port
    # matching an original's driver names one.
    #
    # - +interrupts_per_second+: how often the driver wakes, from a timer of the sound chip, as the
    #   original's code names it. On each wake it adds each tempo to a count, and a tick is where the
    #   count comes round, so every note of the songs and the effects falls on a wake. Naming it puts the
    #   game's sound on that timer (IR::SoundTimeline), and lays every Score out in its own ticks, each stretch of
    #   its tempo walked at that tempo.
    #   The effects are laid out on the wakes (Audio::Score#tick_once_per_wake), so each first note lasts its
    #   whole length, whatever rate is named, unless a setting names a count (#names_effect_count?, where they
    #   are listed): the one count then runs free.
    # - +effects_tempo+: `:own`, the effects at their own Scores' tempo, or `:song`, every effect at the
    #   tempo of the song playing. While none plays, after a stop or the end of a song that plays
    #   once, they stay at the last song's tempo, as a driver with one tempo variable does. Before
    #   any song they are at their own.
    # - +tick_count_at_song_start+: where a song's start sets the count the effects tick on, a share of a
    #   tick from 0 up to 1 (255/256r is a count of $FF out of $100): the one count of the songs and the
    #   effects under `effects_tempo: :song`, and the effects' own under `:own`. It adds that share each wake
    #   until it comes round, so a tick comes at once, and the tempo from then.
    # - +effects_start+: `:at_once`, an effect's first note on the first wake after it is asked for, or
    #   `:on_next_tick`, on the first wake whose count comes round, as a driver that keys its effects
    #   only on a tick does.
    # - +silent_music_stops_ticks+: while the music is at volume 0, from `music_volume 0` or a fade out
    #   that has reached silence, the driver skips its tick: the count stands still, and the effects
    #   wait, until the music is heard again.
    # - +cuts_own_notes+ and +note_fade_out+: as the Score settings of the same names, for every effect,
    #   and for every Score's notes.
    # - +effects_take_voices_from_song+: a sound effect that has sounded on a voice takes it from the
    #   playing song for good. After the effect ends the song stays silent on that voice, though its
    #   other parts and its timing go on, until a song is played again (Score's +effects_take_voices+).
    #   Without it, the song is heard again on the voice from its next note.
    # - +first_wake_at+: where the timer's first wake is, in seconds from the start of the game's first
    #   pass, for an original that started its timer elsewhere than one wake after the first frame is
    #   shown. A port measures it in the emulator.
    # - +keeps_last_request+: of the requests that reach the driver before one wake, it hears only the last
    #   effect and the last song or stop, as a driver reading one port that each request writes over does.
    #   VBlank's own way hears every request.
    # - +effects_at_once+: the most sound effects, of no group, running at once. An effect asked while that many run
    #   waits, and starts on the first wake after one ends, the waiting ones going highest rank first. An effect already
    #   running that is asked again starts over and takes no room. An effect of a group is never held back, since its
    #   group cuts the others off. A driver with a fixed number of channels works this way: a wake's work grows with
    #   the effects running, so the number running bounds a wake's cost.
    #
    #   Limiting how many effects start on a wake would not bound the wake: effects started on different wakes reach
    #   their later notes on the same one, and a later note costs nearly what a start does. Nothing sets it by default
    #   except on a console whose sound program cannot work every effect in one wake of its timer; there it is the
    #   most the program can be shown to work in one wake (Backends::SNES::EffectWakeCost), and a game that names more
    #   than that builds with a warning that its sound can fall behind.
    #
    # A request can also say at which screen row it is sent (`sfx.play :step, sent_after_rows: 32`),
    # counted from the start of the console's vertical blank, which is where the pass asking for it
    # begins. The driver picks it up on its first wake after that row, part way through the frame
    # (IR::SoundTimeline#row).
    SoundDriver = Data.define(:interrupts_per_second, :effects_tempo, :tick_count_at_song_start, :effects_start,
                              :silent_music_stops_ticks, :cuts_own_notes, :note_fade_out,
                              :effects_take_voices_from_song, :first_wake_at, :keeps_last_request, :effects_at_once)

    class SoundDriver
      EFFECTS_TEMPOS = %i[own song].freeze
      EFFECT_STARTS = %i[at_once on_next_tick].freeze

      def initialize(interrupts_per_second: nil, effects_tempo: :own, tick_count_at_song_start: nil,
                     effects_start: :at_once, silent_music_stops_ticks: false, cuts_own_notes: false, note_fade_out: nil,
                     effects_take_voices_from_song: false, first_wake_at: nil, keeps_last_request: false, effects_at_once: nil)
        super
        refuse_unknown_choice!(:effects_tempo, effects_tempo, EFFECTS_TEMPOS)
        refuse_unknown_choice!(:effects_start, effects_start, EFFECT_STARTS)
        refuse_not_true_or_false!(:silent_music_stops_ticks, silent_music_stops_ticks)
        refuse_not_true_or_false!(:cuts_own_notes, cuts_own_notes)
        refuse_not_true_or_false!(:effects_take_voices_from_song, effects_take_voices_from_song)
        refuse_not_true_or_false!(:keeps_last_request, keeps_last_request)
        refuse_settings_without_interrupts!
        refuse_bad_rate!
        refuse_bad_tick_count!
        refuse_bad_first_wake!
        refuse_bad_effects_at_once!
      end

      # The settings of a sound effect's Score under this description: cutting its own notes as the
      # driver does, and fading its notes as the driver does unless the Score gives its own fade.
      def effect_settings(score)
        { cuts_own_notes: cuts_own_notes || score.cuts_own_notes, note_fade_out: score.note_fade_out || note_fade_out }
      end

      # What a sound effect's song node carries of the driver's timer: its tick rate (+timer_rate+), with
      # what every song node carries.
      def effect_fields(score) = song_fields.merge(timer_rate: score.tick_rate)

      # What every song node carries of the driver's timer, so a game of songs and no effects keeps every
      # habit too: the wakes (+interrupt_rate+), the first one, how the driver counts (IR::Tunes), and which
      # requests a wake hears.
      #--
      # The settings are the driver's, one for the game, and every song node carries them, found again by
      # walking the program (IR::Tunes.effect_interrupt_rate and its neighbours). They are not on the
      # program node itself because every console's lowering reads them from the song nodes through those
      # helpers, and each console's slice of the sound program's own clock rewrites how its lowering reads
      # them: moving them is a change to every lowering at once, so it waits for those slices.
      #++
      def song_fields
        { interrupt_rate: Rational(interrupts_per_second), first_wake_at: first_wake_at && Rational(first_wake_at),
          keeps_last_request: keeps_last_request, on_tune_tempo: effects_tempo == :song,
          tick_count_at_song_start: tick_count_at_song_start && Rational(tick_count_at_song_start),
          starts_on_tick: starts_on_tick?, silent_music_stops_ticks: silent_music_stops_ticks,
          effects_at_once: effects_at_once }
      end

      # ...and of a song's: how its notes fade, and whether a voice an effect sounded on stays silent for it.
      def song_settings(score)
        settings = { note_fade_out: score.note_fade_out || note_fade_out }
        settings[:effects_take_voices] = true if effects_take_voices_from_song
        settings
      end

      # ### The settings that name a count
      #
      # A game's effects are laid out on the wakes, unless it names a setting that says how the
      # original's driver counts. Such a driver adds one count for its effects, so they stay on
      # that count. A rate alone is not one: it says only how often the driver wakes.
      #
      # - `effects_tempo: :song`: the effects count at the song's tempo.
      # - `tick_count_at_song_start:`: a song's start sets the count.
      # - `silent_music_stops_ticks: true`: silent music stops the count, and the effects with it.
      # - `effects_start: :on_next_tick`: an effect waits for the count to come round. This one
      #   holds only while the effects have one tempo, which the count can tick at.
      #
      # This answers for the first three. The builder knows the effects' tempos, and adds the last.
      def names_effect_count? = effects_tempo == :song || !tick_count_at_song_start.nil? || silent_music_stops_ticks

      # Whether the driver keys an effect only on a tick (+effects_start+ `:on_next_tick`).
      def starts_on_tick? = effects_start == :on_next_tick

      private

      def refuse_unknown_choice!(word, given, choices)
        return if choices.include?(given)

        raise ArgumentError, "The sound driver has `#{word}: #{given.inspect}`. It must be one of " \
                             "#{choices.map(&:inspect).join(' or ')}."
      end

      def refuse_not_true_or_false!(word, given)
        return if [true, false].include?(given)

        raise ArgumentError, "The sound driver has `#{word}: #{given.inspect}`. It must be true or false."
      end

      def refuse_bad_rate!
        refuse_inexact!(:interrupts_per_second, interrupts_per_second, "8000 / 96r")
        return if interrupts_per_second.nil? || (interrupts_per_second.is_a?(Numeric) && interrupts_per_second.positive?)

        raise ArgumentError, "The sound driver has `interrupts_per_second: #{interrupts_per_second.inspect}`. It must be a " \
                             "number above nought."
      end

      # The count's share is from nought up to one: a whole tick would be the next tick itself.
      def refuse_bad_tick_count!
        share = tick_count_at_song_start
        return if share.nil? || (share.is_a?(Numeric) && share >= 0 && share < 1)

        raise ArgumentError, "The sound driver has `tick_count_at_song_start: #{share.inspect}`. It is how far the count " \
                             "is to its next tick, a share of a tick from 0 up to 1 (255/256r is a count of $FF out of $100)."
      end

      # The most effects a wake starts is a whole number from one.
      def refuse_bad_effects_at_once!
        return if effects_at_once.nil? || (effects_at_once.is_a?(Integer) && effects_at_once >= 1)

        raise ArgumentError, "The sound driver has `effects_at_once: #{effects_at_once.inspect}`. It is the most sound effects " \
                             "running at once, a whole number from 1. An effect asked past it waits until one ends."
      end

      # The first wake is a moment of the game's own, from its first pass on.
      def refuse_bad_first_wake!
        refuse_inexact!(:first_wake_at, first_wake_at, "1 / 2r")
        return if first_wake_at.nil? || (first_wake_at.is_a?(Numeric) && !first_wake_at.is_a?(Complex) && first_wake_at >= 0)

        raise ArgumentError, "The sound driver has `first_wake_at: #{first_wake_at.inspect}`. It is where the timer first " \
                             "wakes, in seconds from the start of the game's first pass: a number from 0."
      end

      # The wakes are moments worked out exactly (IR::SoundTimeline), and a Float is not exact: its error
      # would move every wake further from its moment the longer a game runs.
      def refuse_inexact!(word, given, example)
        return unless given.is_a?(Float)

        raise ArgumentError, "The sound driver has `#{word}: #{given.inspect}`. A number with a decimal point is not exact, " \
                             "so the wakes of the timer move away from their correct moments. Give a whole number or a " \
                             "fraction, for example `#{example}`."
      end

      # What the driver does on its wakes needs the wakes.
      def refuse_settings_without_interrupts!
        return if interrupts_per_second

        named = { effects_tempo: effects_tempo != :own, tick_count_at_song_start: !tick_count_at_song_start.nil?,
                  effects_start: effects_start != :at_once, silent_music_stops_ticks: silent_music_stops_ticks,
                  first_wake_at: !first_wake_at.nil?, keeps_last_request: keeps_last_request,
                  effects_at_once: !effects_at_once.nil? }
        word = named.find { |_, given| given }&.first or return
        raise ArgumentError, "The sound driver has `#{word}:` and not `interrupts_per_second:`. It is about the " \
                             "driver's wakes. Add `interrupts_per_second:`, or remove `#{word}:`."
      end
    end
  end
end
