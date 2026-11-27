# frozen_string_literal: true

module VBlank
  class Builder
    # Music
    #
    # `song` writes a tune with notes and rests, `play_song` names the one that is playing, and
    # `stop_music` silences it. Music plays on its own, a frame at a time, so a game that is too
    # busy for one frame still hears it at the right speed. Sound effects play over it.
    #
    # ```ruby sound=play frames=480
    # VBlank.game "MUSIC", consoles: %i[gba] do
    #   screen :tiled, backdrop: rgb(3, 4, 7)
    #   enable_sound
    #   # four bars at 120 beats a minute: eight
    #   # seconds, and then round again
    #   song :theme do
    #     tempo 120
    #     voice :lead do
    #       %i[E4 G4 C5 G4 A4 G4 E4 G4
    #          F4 A4 G4 E4 D4 E4 C4 D4
    #          E4 G4 C5 G4 A4 C5 D5 C5
    #          B4 G4 A4 B4 C5 G4 E4 C4]
    #         .each do |pitch|
    #           note pitch, :eighth
    #         end
    #     end
    #     voice :bass, plays: :triangle do
    #       %i[C3 G3 C3 G3 F3 A3 G3 B3
    #          C3 G3 A3 E3 F3 G3 C3 C3]
    #         .each do |pitch|
    #           note pitch, :quarter
    #         end
    #     end
    #   end
    #   play_song :theme
    #   game_loop {}
    # end
    # ```
    #
    # ```ruby
    # enable_sound
    # song :gameplay do
    #   tempo 140
    #   note :C4, :eighth
    #   note :E4, :eighth
    #   note :G4, :quarter
    #   rest :quarter
    # end
    # play_song :gameplay
    # ```
    #
    # A game whose music already exists as numbers, such as tunes decoded from another cartridge,
    # hands it over with `songs` and plays it by number instead.
    #--
    # Songs play on channel 1 (with sweep) so they don't clash with beep/SFX on channel 2; they
    # share the @sound_enabled flag with Sound. A concern of Builder, mixed in so
    # song/play_song/stop_music are flat DSL verbs. This is Builder::Music (the verbs), distinct
    # from VBlank::Audio::Music (the note/tempo notation the `song` block is written in).
    #++
    module Music
      # Writes a tune with notes and rests, and gives it a name to play by.
      #
      # The block says the tune: `tempo`, then `note` with a pitch and a length, and `rest` with
      # a length. Songs are collected as the game is built and played by `play_song`.
      #
      # ```ruby
      # song :gameplay do
      #   tempo 140
      #   note :C4, :eighth
      #   note :E4, :eighth
      #   note :G4, :quarter
      #   rest :quarter
      # end
      # ```
      #
      # * `name` - the song's name, as a symbol. A name used twice is an error.
      def song(name, &block)
        raise ArgumentError, "The song :#{name} is already defined. Use a different name." if @songs.key?(name)

        # Fully qualified: VBlank::Audio::Music is the note/tempo DSL the block is written
        # in — a bare `Music` here would mean this Builder::Music concern instead.
        ctx = VBlank::Audio::Music::SongContext.new
        ctx.instance_eval(&block)
        @songs[name] = ctx

        # In the IR a song carries its already-resolved score — one or more parts
        # (each a list of frame/frequency pairs, with its own tone and volume), the
        # song's length, and where it loops from — so every backend replays the same tune.
        record(Build.song(name, voices: ctx.voices, total_frames: ctx.total_frames, loop_frame: ctx.loop_frame))
      end

      # Names the song that is playing now.
      #
      # It plays from its start, loops, and keeps the tempo it was written at whatever the game is
      # doing. Naming the song that is already playing changes nothing, so this can be written
      # once or every frame, from a branch or a scene. Naming a different song starts that one
      # from its beginning, and `stop_music` silences it.
      #
      # A song named here starts on the next frame. A game rebuilt to match a cartridge whose
      # sound runs after its game logic writes `this_frame: true` to start it right here.
      #
      # ```ruby
      # play_song :gameplay
      # ```
      #
      # * `name` - the song's name, from `song`.
      # * `this_frame:` - `true` to start it here, and play its second frame on the next frame,
      #   instead of starting on the next frame.
      # * `sent_after_rows:` - the screen row the request is sent at, counted from the start of the
      #   vertical blank, in the pass that asks. The sound driver picks it up on its next wake, and where
      #   a song's start sets the effects' count, the count is set there (`sound_driver`).
      #--
      # The player runs as the screen finishes a picture, which is before the game's pass, so it
      # hears the name a frame on. With `this_frame: true` the song is taken up and its first
      # frame played right here.
      #++
      def play_song(name, this_frame: false, sent_after_rows: nil)
        raise ArgumentError, "Sound is off. Call enable_sound before play_song." unless @sound_enabled
        unless @songs.key?(name)
          raise ArgumentError, "The song :#{name} is not defined. Define it with `song :#{name} do ... end`."
        end

        refuse_unknown_this_frame!(this_frame)
        refuse_bad_rows!(sent_after_rows, this_frame)
        record(Build.play_song(name, this_frame: this_frame, sent_after_rows: sent_after_rows))
      end

      # Silences the music: no song is playing after this.
      #
      # Like `play_song`, it can be called every frame. The song goes quiet once, and calling it
      # again while nothing plays does nothing. Called in the same frame as naming a song, it
      # starts that song over from its first note, so `stop_music; play_song :title` restarts a
      # tune.
      #
      # ```ruby
      # if lives == 0
      #   stop_music
      #   beep 220
      # end
      # ```
      def stop_music
        record(Build.stop_music)
      end

      # Holds the music where it is, for example while the next screen loads.
      #
      # The notes sounding ring on as they are, and nothing new starts, from the next frame.
      # `release_music` carries on from the note it stopped before, and naming another song or
      # calling `stop_music` lets it go too. Naming the song held changes nothing, so a game that
      # calls `play_song` every frame can hold its music like any other. Sound effects play on, and
      # the music volume still reaches the notes held. Holding when no song plays does nothing.
      #
      # ```ruby
      # if pressed(:start)
      #   hold_music             # the menu opens, and the tune waits
      # end
      # if pressed(:b)
      #   release_music          # back to the game, from the note it stopped before
      # end
      # ```
      def hold_music
        record(Build.hold_music(true))
      end

      # Carries on with the music that `hold_music` held, from the next frame.
      #
      # Called when the music is not held, it does nothing.
      def release_music
        record(Build.hold_music(false))
      end

      # Sets how loud the music plays, or reads how loud it is now.
      #
      # The volume goes from 0 (silent) to 100 (as written). It reaches the song playing now,
      # notes already sounding included, from the next frame, and every song after it, until it is
      # set again. Sound effects are not the music, and keep their own volume. `fade_music_out`
      # walks the volume down to silence over time.
      #
      # With no number it reads how loud the music is now, from 0 to 100. That is how a game waits
      # for a fade to finish before it switches songs, so that the switch is never heard.
      #
      # ```ruby
      # music_volume 50          # half as loud
      # music_volume slider      # whatever a settings screen holds
      #
      # if music_volume == 0
      #   track = next_track
      #   fade_music_in
      # end
      # ```
      #
      # * `amount` - from 0 to 100. A number outside that is held at the nearer end. Leave it out
      #   to read the volume instead.
      def music_volume(amount = nil)
        @music_level ||= var(IR::Tunes::LEVEL, IR::Tunes::FULL_LEVEL)
        full = IR::Tunes::FULL_LEVEL
        return @music_level * IR::Tunes::FULL_PERCENT / full if amount.nil?

        if amount.is_a?(Integer)
          # Stored in the variable: in a file run as plain Ruby, `@music_level =` would put a plain
          # number where the variable was.
          @music_level.write_value(amount.clamp(0, 100) * full / 100)
        else
          # Worked out, held in range, and only then stored: the player reads the level from the
          # screen's interrupt, which can land between any two statements, and a level stored
          # before it was held in range would sound for a frame at whatever came out.
          wanted = value_handle_for(:__music_level_wanted)
          wanted.write_value amount * full / 100
          clamp_variable!(:__music_level_wanted, 0, full)
          @music_level.write_value wanted # one variable taking the other's number, where `=` would move the name
        end
        nil
      end

      # Hands over music as data, and returns a list to play it from by number.
      #
      # Use it for a game whose music already exists as numbers, such as tunes decoded from
      # another cartridge or read from a file, instead of written as `song` blocks. Each tune is a
      # `VBlank::Audio::Score`. A hash names them instead of numbering them.
      #
      # ```ruby
      # music = songs :music, [title_theme, file_select, forest]
      # music.play 2            # the forest
      # music.play track        # or whichever one a number the game holds names
      #
      # music = songs :music, { title: title, forest: FOREST }
      # music.play :forest
      # ```
      #
      # * `name` - the list's name, as a symbol.
      # * `scores` - the tunes, as a list or a hash. A block can give them instead. It runs only where
      #   sound is built.
      def songs(name, scores = nil, &data_block)
        scores = data_made_by_block(:songs, name, data_block, given: [scores]) || scores
        turn_sound_on
        scores = scores_with_pack_notes(scores, "songs :#{name}", frame_rate: ->(score) { song_frame_rate(score) })
        keys, members = record_scores(name: name, scores: scores, verb: :songs, entry: "Song") do |key, score|
          refuse_song_keeping_voices!(name, key, score)
          refuse_song_cutting_notes!(name, key, score)
          refuse_song_on_timer!(name, key, score)
          next unless score.group

          raise ArgumentError, "Song #{key.inspect} of :#{name} has `group:`. A group says which sound effects " \
                               "play one at a time. Songs already play one at a time. Remove `group:` " \
                               "from this Score."
        end
        record(Build.song_list(name, members))
        VBlank::DSL::SongList.new(self, name, keys)
      end

      private def refuse_song_keeping_voices!(name, key, score)
        return unless score.keeps_voices

        raise ArgumentError, "Song #{key.inspect} of :#{name} has `keeps_voices:`. It says a sound effect holds " \
                             "its voices until it ends. Remove `keeps_voices:` from this Score."
      end

      private def refuse_song_cutting_notes!(name, key, score)
        return unless score.cuts_own_notes

        raise ArgumentError, "Song #{key.inspect} of :#{name} has `cuts_own_notes:`. It is for a sound effect. " \
                             "Remove `cuts_own_notes:` from this Score."
      end

      # A game's sound effects all cut their own notes, or none does: a cartridge's sound driver keys
      # every effect's notes one way. The first effect declared decides (+@effects_cut+).
      private def refuse_mixed_note_cutting!(effect, score)
        cuts = score.cuts_own_notes
        if !defined?(@effects_cut)
          @effects_cut = cuts
          @effect_deciding_cuts = effect
          return
        end
        return if cuts == @effects_cut

        cutting, other = cuts ? [effect, @effect_deciding_cuts] : [@effect_deciding_cuts, effect]
        raise ArgumentError, "#{cutting} has `cuts_own_notes: true`, and #{other} does not. The sound effects of a " \
                             "game all cut their own notes, or none does. Give `cuts_own_notes: true` to every sound " \
                             "effect, or remove it from all."
      end

      private def refuse_song_on_timer!(name, key, score)
        return unless score.on_timer

        raise ArgumentError, "Song #{key.inspect} of :#{name} has `on_timer:`. Only a sound effect can count its " \
                             "ticks on a timer. Remove `on_timer:` from this Score."
      end

      # A game's sound effects are all on the one timer, or none is: a cartridge's sound engine has
      # the one, and every effect it plays keeps to it. So the first effect a game declares sets the
      # rate, or no timer, for every effect after it (+@effect_timer_rate+, as it is in Audio::Score's
      # timer_rate: a rate, or nil).
      private def refuse_effect_off_timer!(effect, score)
        rate = score.timer_rate
        if !defined?(@effect_timer_rate)
          refuse_interrupts_after_songs!(effect, score)
          @effect_timer_rate = rate
          @effect_interrupts = score.interrupts_per_second
          @effect_tick_counts = effect_tick_counts(score)
          @first_effect = effect
          return
        end
        return refuse_other_interrupt!(effect, score) if rate == @effect_timer_rate

        raise ArgumentError, effect_off_timer_message(effect, rate)
      end

      # ...and on one interrupt, or none: the driver's own, which counts every effect's tempo.
      private def refuse_other_interrupt!(effect, score)
        mine = score.interrupts_per_second
        same = mine == @effect_interrupts || (mine && @effect_interrupts && Rational(mine) == Rational(@effect_interrupts))
        return refuse_other_tick_count!(effect, score) if same

        words = ->(rate) { rate ? "an interrupt #{IR::Tunes.timer_rate_words(Rational(rate))}" : "no interrupt" }
        raise ArgumentError, "#{effect} has #{words.call(mine)}, and #{@first_effect} has #{words.call(@effect_interrupts)}. " \
                             "The sound effects of a game are on one timer and its one interrupt. Give every sound " \
                             "effect the same `interrupts_per_second:`, or none."
      end

      # ...and with its one tick count, which starts and is set again by a song's start in one way, or none.
      private def refuse_other_tick_count!(effect, score)
        return if effect_tick_counts(score) == @effect_tick_counts

        raise ArgumentError, "#{effect} and #{@first_effect} have different `tick_count_at_song_start:` or " \
                             "`on_tune_tempo:`. The sound effects of a game are on one timer with one count. " \
                             "Give every sound effect the same ones, or none."
      end

      # The tick count +score+ names: where a song's start sets it, and whether it is the tune's tempo.
      private def effect_tick_counts(score)
        [score.tick_count_at_song_start && Rational(score.tick_count_at_song_start), score.on_tune_tempo]
      end

      private def effect_off_timer_message(effect, rate)
        if rate.nil? || @effect_timer_rate.nil?
          timed, frames = rate ? [effect, @first_effect] : [@first_effect, effect]
          return "#{timed} has `on_timer: true`, and #{frames} does not. The sound effects of a game are " \
                 "all on the timer, or none is. Give `on_timer: true` to every sound effect, or remove it from all."
        end

        "#{effect} ticks #{IR::Tunes.timer_rate_words(rate)}, and #{@first_effect} ticks " \
          "#{IR::Tunes.timer_rate_words(@effect_timer_rate)}. " \
          "The sound effects of a game are on one timer, and it ticks at one rate. Give every sound effect the " \
          "same `tempo:` and `ticks_per_beat:`."
      end

      # `this_frame:` starts an effect where it is asked for, and an effect on the timer starts as the
      # player plays the next frame, where that frame's ticks of the timer are counted.
      private def refuse_this_frame_on_timer!(name, this_frame)
        return unless this_frame && defined?(@effect_timer_rate) && @effect_timer_rate

        raise ArgumentError, "Sound effect list :#{name} is played with `this_frame: true`, and its sound effects " \
                             "have `on_timer: true`. An effect on the timer starts when the next frame's sound plays. " \
                             "Remove `this_frame:`."
      end

      # Describes how the original's sound driver keeps time, once for the whole game, before its songs
      # and sound effects (Audio::SoundDriver says what each setting is). A port reads these from its
      # original, and every build then plays the effects and songs on the beats the original did. Every
      # setting left out keeps VBlank's own way.
      #
      # ```ruby
      # sound_driver interrupts_per_second: 8000 / 96r, effects_tempo: :song,
      #              tick_count_at_song_start: 255 / 256r, effects_start: :on_next_tick,
      #              silent_music_stops_ticks: true
      # ```
      def sound_driver(**settings)
        raise ArgumentError, "The game describes its sound driver twice. Describe it once." if @sound_driver
        unless @song_lists.empty?
          raise ArgumentError, "The game describes its sound driver after its songs or sound effects. The " \
                               "description is for all of them. Put `sound_driver` before them."
        end

        @sound_driver = VBlank::Audio::SoundDriver.new(**settings)
        nil
      end

      # Hands over sound effects as data, and returns a list to play them from.
      #
      # An effect is a short run of notes, the way a tune is, such as a sword hit, a door or a
      # chest. Each is played once over the song that is playing. Asked for again while it is
      # still sounding, one starts again from its first note. When an effect and the song, or two
      # effects, want the same voice at once, the one with the higher `priority:` sounds on it.
      # Each effect is a `VBlank::Audio::Score`.
      #
      # ```ruby
      # sfx = sound_effects :sfx, { hit: hit, spark: SPARK }
      # sfx.play :hit
      # sfx.play which          # or whichever one a number the game holds names
      # ```
      #
      # * `name` - the list's name, as a symbol.
      # * `scores` - the effects, as a list or a hash. A block can give them instead. It runs only
      #   where sound is built.
      def sound_effects(name, scores = nil, &data_block)
        scores = data_made_by_block(:sound_effects, name, data_block, given: [scores]) || scores
        turn_sound_on
        scores = scores_with_pack_notes(scores, "sound_effects :#{name}")
        keys, members = record_scores(name: name, scores: scores, verb: :sound_effects,
                                      entry: "Sound effect") do |key, score|
          refuse_looping_sound_effect!(effect: "Sound effect #{key.inspect} of :#{name}", score: score)
          refuse_effect_off_timer!("Sound effect #{key.inspect} of :#{name}", score)
          refuse_mixed_note_cutting!("Sound effect #{key.inspect} of :#{name}", score)
        end
        record(Build.sound_effect_list(name, members))
        VBlank::DSL::SoundEffectList.new(self, name, keys)
      end

      # The hook behind SoundEffectList#play: record that effect number +which+ of the list starts
      # now — a number already checked against the list when it was written, or a Value.
      # Hook behind SoundEffectList#play, documented on `sound_effects`.
      def play_sound_effect(name, which, this_frame: false, sent_after_rows: nil)  # :nodoc:
        refuse_unknown_this_frame!(this_frame)
        refuse_this_frame_on_timer!(name, this_frame)
        refuse_bad_rows!(sent_after_rows, this_frame)
        record(Build.play_sound_effect(name, which: DSL::Value.node_for(which), this_frame: this_frame,
                                                   sent_after_rows: sent_after_rows))
      end

      # The hook behind SongList#play: record that the tune playing now is number +which+ of
      # the list — a number already checked against the list when it was written, or a Value.
      # Hook behind SongList#play, documented on `songs`; a game writes `music.play track`.
      def play_from_list(name, which, this_frame: false, sent_after_rows: nil)  # :nodoc:
        refuse_unknown_this_frame!(this_frame)
        refuse_bad_rows!(sent_after_rows, this_frame)
        record(Build.play_from_list(name, which: DSL::Value.node_for(which), this_frame: this_frame,
                                                sent_after_rows: sent_after_rows))
      end

      private

      # A row is a number the build knows, from nought, and a request sent at a row is sent in the pass
      # that asks, which `this_frame:` says another way.
      def refuse_bad_rows!(rows, this_frame)
        return if rows.nil?

        unless rows.is_a?(Numeric) && !rows.is_a?(Complex) && rows >= 0
          raise ArgumentError, "`sent_after_rows: #{rows.inspect}` is not a row. It is the screen row the request is " \
                               "sent at, counted from the start of the vertical blank: a number from 0."
        end
        return unless this_frame

        raise ArgumentError, "A request has `sent_after_rows:` and `this_frame: true`. A request sent at a row is " \
                             "sent in the pass that asks already. Remove `this_frame:`."
      end

      def refuse_unknown_this_frame!(this_frame)
        return if [true, false].include?(this_frame)

        raise ArgumentError, "`this_frame:` is #{this_frame.inspect}. It must be true or false."
      end

      # A list of Scores handed to `songs` or `sound_effects` (+verb+), each one recorded as a song
      # node named for its place in the list. +entry+ is what one of them is called, for the
      # errors, and the block, when given, is handed each Score to refuse before it is recorded.
      # Returns the keys the list was given, and the names of the songs recorded.
      def record_scores(name:, scores:, verb:, entry:)
        if @songs.key?(name) || @song_lists.key?(name)
          raise ArgumentError, "There is already a song named :#{name}. Use a different name."
        end

        entries = score_entries(name: name, scores: scores, verb: verb)
        members = entries.map do |key, score|
          unless score.is_a?(VBlank::Audio::Score)
            raise ArgumentError, "#{entry} #{key.inspect} of :#{name} is #{score.inspect}, which is not a " \
                                 "VBlank::Audio::Score. Give `#{verb}` a list of Scores, or a Hash of them by name."
          end

          score = score_under_driver(score, effect: verb == :sound_effects, entry: "#{entry} #{key.inspect} of :#{name}")
          yield key, score if block_given?
          @song_before_interrupts ||= "#{entry} #{key.inspect} of :#{name}" if verb == :songs && !driver_interrupts
          in_ticks = verb == :songs ? song_in_ticks?(score) : score.on_timer
          frame_rate = verb == :songs ? song_frame_rate(score) : VBlank::Audio::Score::FRAME_RATE
          record_score(member: :"#{name}.#{key}", score: score, frame_rate: frame_rate, in_ticks: in_ticks)
        end
        @song_lists[name] = members
        [entries.map(&:first), members]
      end

      # +frame_rate+ is the frames a second the Score's ticks are laid out in (Audio::Score#frame_timing),
      # and +in_ticks+ whether that is one tick a frame.
      def record_score(member:, score:, frame_rate:, in_ticks: false)
        @songs[member] = score
        # A part that reads its notes from the data pack as the game starts keeps its handle until here (PackScores).
        reads_at_start = score.parts.any? { |part| part.notes.is_a?(DSL::PackNotes) }
        song = reads_at_start ? song_reading_notes_at_start(score, frame_rate) : score.to_song(frame_rate: frame_rate)
        record(Build.song(member, **song, **driver_song_flags(score), laid_in_ticks: in_ticks ? true : false))
        member
      end

      # The interrupt the game's sound driver wakes on, from `sound_driver` or the first sound effect's
      # Score (`interrupts_per_second:`), or nil for none named yet.
      def driver_interrupts = @sound_driver&.interrupts_per_second || (@effect_interrupts if defined?(@effect_interrupts))

      # The frames a second a song's Score is laid out in: one tick a frame where the game names its
      # driver's timer, since the driver walks every song a tick each time its tempo count comes round
      # on its wakes (IR::Tunes.song_wake_step), and the round Audio::Score::FRAME_RATE elsewhere, or for
      # a Score whose tempo changes.
      def song_frame_rate(score) = song_in_ticks?(score) ? score.tick_rate : VBlank::Audio::Score::FRAME_RATE

      # Whether a song's Score is laid out in its own ticks (#song_frame_rate).
      def song_in_ticks?(score) = !driver_interrupts.nil? && !score.tick_rate.nil?

      # A song is laid out as it is declared, so a song declared before the sound effect that first names
      # the driver's interrupt could not keep time on it.
      def refuse_interrupts_after_songs!(effect, score)
        return unless score.interrupts_per_second && defined?(@song_before_interrupts) && @song_before_interrupts

        raise ArgumentError, "#{effect} has `interrupts_per_second:`, and #{@song_before_interrupts} comes before it. " \
                             "The songs keep time on the sound driver's wakes too. Declare the sound effects before " \
                             "the songs, or put `sound_driver interrupts_per_second:` before the songs."
      end

      # +score+ with the sound driver's settings (Audio::SoundDriver#effect_settings, #song_settings), where
      # the game describes one. A setting about the driver's wakes is named in one place: a Score that
      # names one too is refused, naming both.
      def score_under_driver(score, effect:, entry:)
        return score unless @sound_driver

        if effect && @sound_driver.interrupts_per_second
          word = %i[interrupts_per_second on_tune_tempo tick_count_at_song_start].find do |name|
            given = { interrupts_per_second: score.interrupts_per_second, on_tune_tempo: score.on_tune_tempo || nil,
                      tick_count_at_song_start: score.tick_count_at_song_start }[name]
            !given.nil?
          end
          if word
            raise ArgumentError, "#{entry} has `#{word}:`, and the game describes its sound driver's wakes. Say it " \
                                 "once, in `sound_driver`. Remove `#{word}:` from this Score."
          end
        end
        score.with(**(effect ? @sound_driver.effect_settings(score) : @sound_driver.song_settings(score)))
      end

      # What the sound driver does that a Score cannot say, on a sound effect's song node: it keys the
      # effect only on a tick, and it skips its tick while the music is silent (Audio::SoundDriver).
      def driver_song_flags(score)
        return {} unless @sound_driver && score.timer_rate

        { starts_on_tick: @sound_driver.starts_on_tick?, silent_music_stops_ticks: @sound_driver.silent_music_stops_ticks }
      end

      # Refuse a Score a sound effect cannot play. An effect plays every voice a song does, sharing
      # each with the song by priority, but it plays once, so it has no loop. How many parts it may
      # have on each is checked with a song's, on the finished program
      # (Guardrails::Checks::SongTooManyParts).
      def refuse_looping_sound_effect!(effect:, score:)
        return unless score.loop_from

        raise ArgumentError, "#{effect} has `loop_from:`. A sound effect plays one time, and does not " \
                             "loop. Remove `loop_from:` from this Score."
      end

      def score_entries(name:, scores:, verb:)
        entries =
          case scores
          when Hash then scores.to_a
          when Array then scores.each_with_index.map { |score, number| [number, score] }
          else
            raise ArgumentError, "#{verb} :#{name} takes a list of Scores, or a Hash of them by name. " \
                                 "You gave #{scores.class}."
          end
        raise ArgumentError, "#{verb} :#{name} needs at least one Score." if entries.empty?

        entries
      end
    end
  end
end
