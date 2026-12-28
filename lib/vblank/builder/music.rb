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
    # Songs play on channel 1 (with sweep) so they don't clash with beep/SFX on channel 2. A
    # concern of Builder, mixed in so song/play_song/stop_music are flat DSL verbs. This is
    # Builder::Music (the verbs), distinct from VBlank::Audio::Music (the note/tempo notation the
    # `song` block is written in).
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
      # A whole game that plays a tune Beethoven wrote:
      #
      # ```ruby sound=play frames=438
      # VBlank.game "ODE", consoles: %i[gba] do
      #   song :ode do
      #     tempo 132
      #     voice :lead do
      #       %i[E4 E4 F4 G4 G4 F4 E4 D4
      #          C4 C4 D4 E4].each do |pitch|
      #         note pitch, :quarter
      #       end
      #       note :D4, :dotted_quarter
      #       note :C4, :eighth
      #       note :C4, :half
      #     end
      #     voice :bass, plays: :triangle do
      #       %i[C3 G3 C3 G3
      #          C3 G3 G3 C3].each do |low|
      #         note low, :half
      #       end
      #     end
      #   end
      #   play_song :ode
      #   game_loop {}
      # end
      # ```
      #
      # * `name` - the song's name, as a symbol. A name used twice is an error.
      #
      # Returns the name.
      def song(name, &block)
        raise ArgumentError, "The song :#{name} is already defined. Use a different name." if @songs.key?(name)

        use_default_sound_driver

        # Fully qualified: VBlank::Audio::Music is the note/tempo DSL the block is written
        # in — a bare `Music` here would mean this Builder::Music concern instead.
        ctx = VBlank::Audio::Music::SongContext.new
        ctx.instance_eval(&block)
        @songs[name] = ctx

        # In the IR a song carries its already-resolved score — one or more parts
        # (each a list of frame/frequency pairs, with its own tone and volume), the
        # song's length, and where it loops from — so every backend replays the same tune.
        record(Build.song(name, voices: ctx.voices, total_frames: ctx.total_frames, loop_frame: ctx.loop_frame,
                           **song_block_driver_fields))
        name
      end

      # Names the song that is playing now.
      #
      # It plays from its start, loops, and keeps the tempo it was written at whatever the game is
      # doing. Naming the song that is already playing changes nothing, so this can be written
      # once or every frame, from a branch or a scene. Naming a different song starts that one
      # from its beginning, and `stop_music` silences it.
      #
      # ### When the song starts
      #
      # A plain request waits for the end of the pass (the game's work for one frame), so the
      # song is first heard on the next frame. That is right for most games.
      #
      # `now: true` does not wait: the request starts at the line that asks. Write it in a game
      # that must match an original whose sounds start at once, or for a sound that must not
      # wait for a long pass. It costs time in the pass, since the game does the work of
      # starting the sound there, and a game with little time to spare can lose frames. In a
      # game with `sound_driver`, the request goes to the driver at the line, and the sound
      # starts there or on the driver's next wake, as the console does it (`sound_driver`).
      #
      # ```ruby
      # play_song :gameplay
      # play_song :boss, now: true
      # ```
      #
      # A title tune that gives way to a boss tune:
      #
      # ```ruby sound=play frames=480
      # VBlank.game "BOSS", consoles: %i[gba] do
      #   song :title do
      #     tempo 120
      #     %i[C4 E4 G4 C5 G4 E4].each do |pitch|
      #       note pitch, :eighth
      #     end
      #     rest :quarter
      #   end
      #   song :boss do
      #     tempo 160
      #     %i[A2 A2 C3 A2
      #        D3 A2 Ds3 D3].each do |low|
      #       note low, :eighth
      #     end
      #   end
      #   play_song :title
      #   game_loop do
      #     after(240) { play_song :boss }
      #   end
      # end
      # ```
      #
      # * `name` - the song's name, from `song`.
      # * `now:` - `true` to start the song at this line. With no `sound_driver` its first frame
      #   plays here and its second on the next frame. With a driver's timer the song goes to the
      #   driver at the call (see above).
      # * `sent_after_rows:` - the screen row the request is sent at, counted from the start of the
      #   vertical blank, in the pass that asks. The sound driver picks it up on its next wake, and where
      #   a song's start sets the effects' count, the count is set there (`sound_driver`).
      #--
      # The player runs as the screen finishes a picture, which is before the game's pass, so it
      # hears the name a frame on. With `now: true` the song is taken up and its first
      # frame played right here.
      #++
      def play_song(name, now: false, sent_after_rows: nil, **renamed_options)
        unless @songs.key?(name)
          words = "The song :#{name} is not defined. Define it with `song :#{name} do ... end`."
          raise Messages::WrongWords.new(ArgumentError, words, name: name)
        end

        refuse_renamed_options!(renamed_options)
        refuse_non_boolean_now!(now)
        refuse_bad_rows!(sent_after_rows, now)
        record(Build.play_song(name, at_call: now, sent_after_rows: sent_after_rows))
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
      #
      # The last life goes, and the music stops:
      #
      # ```ruby sound=play frames=300
      # VBlank.game "OUCH", consoles: %i[gba] do
      #   song :march do
      #     tempo 140
      #     %i[G3 C4 E4 G4 E4 C4].each do |pitch|
      #       note pitch, :eighth
      #     end
      #   end
      #   play_song :march
      #   game_loop do
      #     after(180) do
      #       stop_music
      #       beep 220, decay: :slow
      #     end
      #   end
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
      #
      # A menu that holds the tune for two seconds:
      #
      # ```ruby sound=play frames=360
      # VBlank.game "PAUSE", consoles: %i[gba] do
      #   song :stroll do
      #     tempo 120
      #     %i[C4 D4 E4 F4 G4 A4 B4 C5
      #        B4 A4 G4 F4].each do |pitch|
      #       note pitch, :eighth
      #     end
      #   end
      #   play_song :stroll
      #   game_loop do
      #     # the menu opens
      #     after(90) do
      #       hold_music
      #       beep 880
      #     end
      #     # and closes
      #     after(210) { release_music }
      #   end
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

      # Changes the clock the game's sound driver wakes on, between the frame's pace and its timer.
      #
      # A game that uses this starts on the frame's pace: the driver wakes once at every frame.
      # `sound_driver_clock :timer` moves it to the timer that
      # `sound_driver interrupts_per_second:` names. The timer's first wake comes
      # `first_wake_after:` seconds after the point where this is called (one wake's length, if
      # you leave it out), and the
      # song waits until then. The change is heard as a sound effect's request is: it takes
      # effect at the end of the pass that asks for it. `sound_driver_clock :frames` goes back
      # to the frame's pace. The song counts one tick on each wake on either clock.
      #
      # ```ruby
      # sound_driver interrupts_per_second: 4096 / 68r
      # ...
      # sound_driver_clock :timer, first_wake_after: 195 / 4096r   # the screen cut starts
      # sound_driver_clock :frames                                 # the cut is over
      # ```
      def sound_driver_clock(clock, first_wake_after: nil)
        refuse_unknown_driver_clock!(clock)
        refuse_driver_clock_without_timer!
        if clock == :frames && first_wake_after
          raise ArgumentError, "The frame clock wakes at every frame, so `first_wake_after:` has no meaning for " \
                               "`sound_driver_clock :frames`. Remove `first_wake_after:`, or change to `:timer`."
        end
        refuse_bad_first_wake_after!(first_wake_after)
        record(Build.sound_clock(clock == :timer, first_wake_after: first_wake_after))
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
      # A tune that steps down, then comes back:
      #
      # ```ruby sound=play frames=420
      # VBlank.game "VOLUME", consoles: %i[gba] do
      #   song :loop do
      #     tempo 150
      #     %i[E4 G4 B4 G4].each do |pitch|
      #       note pitch, :eighth
      #     end
      #   end
      #   play_song :loop
      #   game_loop do
      #     after(100) { music_volume 50 }
      #     after(200) { music_volume 20 }
      #     after(300) { music_volume 100 }
      #   end
      # end
      # ```
      #
      # * `amount` - a whole number from 0 to 100. A number outside that is held at the nearer
      #   end, and a fraction the game works out is given with `.to_i`. Leave it out to read the
      #   volume instead.
      def music_volume(amount = nil)
        @music_level ||= var(IR::Tunes::LEVEL, IR::Tunes::FULL_LEVEL)
        full = IR::Tunes::FULL_LEVEL
        return @music_level * IR::Tunes::FULL_PERCENT / full if amount.nil?

        percent = DSL::Value.whole(amount)
        if percent.is_a?(Integer)
          # Stored in the variable: in a file run as plain Ruby, `@music_level =` would put a plain
          # number where the variable was.
          @music_level.write_value(percent.clamp(0, 100) * full / 100)
        else
          # Worked out, held in range, and only then stored: the player reads the level from the
          # screen's interrupt, which can land between any two statements, and a level stored
          # before it was held in range would sound for a frame at whatever came out.
          wanted = value_handle_for(:__music_level_wanted)
          wanted.write_value percent * full / 100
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
      # Two tunes made from numbers in the game:
      #
      # ```ruby sound=play frames=480
      # VBlank.game "TUNES", consoles: %i[gba] do
      #   # key 60 is middle C, and 24 ticks
      #   # are a beat
      #   tunes = [[60, 64, 67, 72, 71, 67, 62, 67],
      #            [57, 60, 64, 60, 56, 59, 64, 59]]
      #   scores = tunes.map do |keys|
      #     notes = keys.map.with_index do |k, i|
      #       VBlank::Audio::Score::Note.new(
      #         at: i * 12, key: k, length: 11)
      #     end
      #     part = VBlank::Audio::Score::Part.new(
      #       notes: notes)
      #     VBlank::Audio::Score.new(parts: [part])
      #   end
      #   music = songs :music, scores
      #   music.play 0
      #   game_loop do
      #     after(240) { music.play 1 }
      #   end
      # end
      # ```
      #
      # * `name` - the list's name, as a symbol.
      # * `scores` - the tunes, as a list or a hash. A block can give them instead. It runs only where
      #   sound is built.
      def songs(name, scores = nil, &data_block)
        scores = data_made_by_block(:songs, name, data_block, given: [scores]) || scores
        turn_sound_on
        use_default_sound_driver
        scores = scores_with_pack_notes(scores, "songs :#{name}")
        keys, members = record_scores(name: name, scores: scores, verb: :songs, entry: "Song") do |key, score|
          refuse_song_keeping_voices!(name, key, score)
          refuse_song_cutting_notes!(name, key, score)
          next unless score.group

          raise ArgumentError, "Song #{key.inspect} of :#{name} has `group:`. A group says which sound effects " \
                               "play one at a time. Songs already play one at a time. Remove `group:` " \
                               "from this Score."
        end
        record(Build.song_list(name, members))
        VBlank::DSL::SongList.new(self, name, keys)
      end

      # A game that names no `interrupts_per_second:` wakes its driver at the console's own rate,
      # or faster where a song, or an effect the driver counts, ticks faster than that rate can hold
      # (Console::Kit#default_sound_rate). The songs come after the driver, so their wakes are
      # set here, on the finished program. The program keeps that the game named no rate, so a
      # message does not quote one back.
      private def set_default_sound_driver_rate
        return unless @program.console && @sound_driver && !@sound_rate_named

        @program.sound_rate_by_default = true
        # Set ahead of the lay step: an effect laid on the wakes takes its rate from them, so it
        # asks for no faster one.
        @program.effects_laid_on_wakes = effects_to_lay_on_wakes?
        rate = Console.for(@program.console).default_sound_rate(@program)
        return if rate == @sound_driver.interrupts_per_second

        @sound_driver = @sound_driver.with(interrupts_per_second: rate)
        @program.walk.each { |node| node.interrupt_rate = rate if node.kind == :song && node.interrupt_rate }
      end

      # A game whose driver names a timer, and names no `effects_at_once:`, gets the most its
      # console's sound program can start in one wake, where the console has such a limit
      # (Console::Kit#effects_at_once_that_fit). It is set on the songs the game's program holds,
      # so the interpreter and the cartridge both play with it.
      private def cap_effects_at_once_to_what_fits
        return unless @program.console && @sound_driver&.interrupts_per_second

        most = Console.for(@program.console).effects_at_once_that_fit(@program) or return
        @program.walk.each { |node| node.effects_at_once = most if node.kind == :song }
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

      # A sound effect's song node on the driver's timer, kept until every effect is declared
      # (#lay_effects_on_wakes_unless_count_named).
      EffectLayout = Data.define(:node, :member, :score)

      # Where the game asks for one count, its driver keeps one tempo for every effect
      # (IR::Tunes.effect_tempo_step), so an effect whose tempo changes is refused, and the first
      # effect a game declares sets the rate for every effect after it. A rate faster than the wakes
      # is allowed: a wake walks every tick that is due.
      private def refuse_effect_tempo_on_timer!(effect, score)
        return unless driver_interrupts
        return unless @sound_driver.names_effect_count?

        rate = score.tick_rate or
          raise ArgumentError, "#{effect} has a tempo that changes, and #{one_count_setting} gives all sound " \
                               "effects one tempo. Give `tempo:` one number, or remove #{one_count_setting}."
        unless defined?(@effect_tick_rate)
          @effect_tick_rate = rate
          @first_effect = effect
          return
        end
        return if rate == @effect_tick_rate

        raise ArgumentError, "#{effect} ticks #{IR::Tunes.timer_rate_words(rate)}, and #{@first_effect} ticks " \
                             "#{IR::Tunes.timer_rate_words(@effect_tick_rate)}. With #{one_count_setting}, the sound effects " \
                             "are on one timer, and it ticks at one rate. Give every sound effect the same `tempo:` and " \
                             "`ticks_per_beat:`, or remove #{one_count_setting}."
      end

      # The setting of `sound_driver` that gives all effects one count, as the game wrote it.
      private def one_count_setting
        return "`effects_tempo: :song`" if @sound_driver.effects_tempo == :song
        return "`silent_music_stops_ticks:`" if @sound_driver.silent_music_stops_ticks

        "`tick_count_at_song_start:`"
      end

      # ### Why effects are laid out on the wakes
      #
      # A count the effects share runs free: it is not set back as an effect starts, so the first
      # note of an effect lasts only what is left of the tick it is asked for in. Where the game
      # names no count (Audio::SoundDriver#names_effect_count?, where the habits that do are
      # listed), every effect is laid out on the wakes and ticks once on each, and every note
      # holds its own length.
      private def lay_effects_on_wakes_unless_count_named
        lay_effects_on_wakes(Rational(driver_interrupts)) if effects_to_lay_on_wakes?
      end

      private def effects_to_lay_on_wakes?
        return false if @effect_layouts.nil? || @sound_driver.names_effect_count?

        !(@sound_driver.starts_on_tick? && effects_of_one_tempo?)
      end

      # Whether every effect ticks at one tempo, and none changes its tempo.
      private def effects_of_one_tempo?
        rates = @effect_layouts.map { |effect| effect.score.tick_rate }.uniq
        rates.size == 1 && !rates.first.nil?
      end

      # Every effect's song node laid out again for a timer of +wakes_a_second+ (Audio::Score#tick_once_per_wake),
      # in ticks of one wake each.
      private def lay_effects_on_wakes(wakes_a_second)
        @program.effects_laid_on_wakes = true
        @effect_layouts.each do |effect|
          song = laid_song(effect.score, effect.score.tick_once_per_wake(wakes_a_second), effect.member)
          node = effect.node
          node.voices = song.fetch(:voices)
          node.total_frames = song.fetch(:total_frames)
          node.length_from_file = song[:length_from_file]
          node.loop_start = song[:loop_start]
          node.loop_length = song[:loop_length]
          node.timer_rate = node.tick_rate = wakes_a_second
          node.tick_rates = [[0, wakes_a_second]]
        end
      end

      private def refuse_unknown_driver_clock!(clock)
        return if %i[timer frames].include?(clock)

        raise ArgumentError, "`sound_driver_clock` is given #{clock.inspect}. The clocks are :timer and :frames. " \
                             "Use one of them."
      end

      # The timer a clock change moves to is the one `sound_driver` names, and a game that changes
      # its clock starts on frames, so the driver's own `first_wake_at:` has nothing to say.
      private def refuse_driver_clock_without_timer!
        unless driver_interrupts
          raise ArgumentError, "`sound_driver_clock` needs a timer to change to. Give `sound_driver` an " \
                               "`interrupts_per_second:` before the songs and sound effects."
        end
        return unless @sound_driver.first_wake_at

        raise ArgumentError, "The sound driver has `first_wake_at:`, and the game also changes its clock. The " \
                             "game starts on the frame clock, and each change to the timer gives its own " \
                             "first wake. Remove `first_wake_at:` from `sound_driver`, and give " \
                             "`first_wake_after:` to `sound_driver_clock`."
      end

      private def refuse_bad_first_wake_after!(delay)
        return if delay.nil? || (delay.is_a?(Rational) || delay.is_a?(Integer)) && delay >= 0

        raise ArgumentError, "`first_wake_after:` is #{delay.inspect}. It is a number of seconds from nought up, as a whole " \
                             "number or a fraction like `195 / 4096r`. A decimal point makes a number that is not exact."
      end

      # Whether the console takes such a request on the driver named: one woken once a frame. A
      # change of its clock, which no verb has asked for yet, is left to the build's checks.
      private def blank_wake_may_take_at_call_request?
        @console.blank_wake_makes_at_call_requests && @sound_driver.first_wake_at.nil? &&
          Rational(driver_interrupts) == Rational(@console.cycles_a_second, @console.cycles_a_frame)
      end

      # On the driver's timer `now:` sends an effect stamped at the moment of the call,
      # which not every console's build does yet.
      private def refuse_at_call_effect_on_timer!(name, now)
        return unless now && driver_interrupts && !@console.takes_at_call_effects_on_timer?
        return if blank_wake_may_take_at_call_request?

        raise ArgumentError, "Sound effect list :#{name} is played with `now: true`. This game cannot start a " \
                             "sound effect that way yet. Remove `now:`. The effect then starts a moment later."
      end

      # Describes how the original's sound driver keeps time, once for the whole game, before
      # its songs and sound effects. A port reads these from its original, and every build then
      # plays the effects and songs on the beats the original did. Every setting left out keeps
      # VBlank's own way, except the timer: a plain `sound_driver` puts the game's sound on the
      # console's own sound timer, at a rate chosen for that console. Name
      # `interrupts_per_second:` only to match an original's driver.
      #
      # A game that only beeps, with no song and no sound effect, starts no timer, so the rate
      # means nothing for it.
      #
      # ```ruby
      # sound_driver   # the console's own timer: the right choice for a new game
      # sound_driver interrupts_per_second: 8000 / 96r, effects_tempo: :song,
      #              tick_count_at_song_start: 255 / 256r, effects_start: :on_next_tick,
      #              silent_music_stops_ticks: true
      # ```
      #
      # A driver is a small program that wakes many times a second and moves the sound on. It
      # counts in ticks, the steps that notes are measured in: each wake adds the tempo to a
      # count, and a tick is where the count comes round.
      #
      # * `interrupts_per_second:` - how often the driver wakes: a whole number or a fraction
      #   such as `8000 / 96r`. Left out, it is the console's own rate.
      # * `effects_tempo:` - `:own`, each sound effect at the tempo written for it, or `:song`,
      #   every effect at the tempo of the song that plays. The default is `:own`.
      # * `tick_count_at_song_start:` - where the start of a song sets the count, as a share of
      #   a tick from 0 up to 1. With 255 / 256r a tick comes at once.
      # * `effects_start:` - `:at_once`, a sound effect starts on the first wake after the game
      #   asks, or `:on_next_tick`, it waits for the next tick. The default is `:at_once`.
      # * `silent_music_stops_ticks:` - true to stop the count while the music is at volume 0,
      #   so the effects wait until the music is heard again.
      # * `cuts_own_notes:` - true where each recorded note of an effect stops the note before
      #   it, so that its notes never overlap.
      # * `note_fade_out:` - how many seconds a note takes to fall to silence at its end, at
      #   most a frame: 1 / 240r.
      # * `effects_take_voices_from_song:` - true where a sound effect keeps the voice it took
      #   from a song. The song is then silent on that voice until a song is played again.
      # * `first_wake_at:` - when the driver first wakes, in seconds from the start of the
      #   game's first pass.
      # * `keeps_last_request:` - true where the driver hears only the last effect and the last
      #   song that the game asked for since its last wake. Left out, it hears them all.
      # * `effects_at_once:` - the most sound effects that run at one time. One asked for past
      #   that waits until another ends, the highest `priority` first.
      #
      # Every setting but the rate has an original to match. A new game needs none of them.
      def sound_driver(**settings)
        refuse_sound_driver_with_legacy_sound! if @legacy_sound
        if @sound_driver && !@sound_driver_by_default
          raise ArgumentError, "The game describes its sound driver twice. Describe it once."
        end
        # A driver given only by default is replaced by this one, unless a song or effect is
        # already laid out for it.
        if !@song_lists.empty? || (@sound_driver_by_default && !@songs.empty?)
          raise ArgumentError, "The game describes its sound driver after its songs or sound effects. The " \
                               "description is for all of them. Put `sound_driver` before them."
        end

        @sound_rate_named = !settings[:interrupts_per_second].nil?
        settings[:interrupts_per_second] ||= @console.sound_timer_rate
        @sound_driver = VBlank::Audio::SoundDriver.new(**settings)
        @sound_driver_by_default = false
        nil
      end

      # Keeps the game's sound walked once a frame, in step with the picture, with no timer of the
      # sound chip. It is for a game that must sound as it did before its console put a game's
      # sound on the sound timer by default, and it
      # will go away. It goes before the game's first sound, and not with `sound_driver`. On a
      # console that has no such default yet it changes nothing.
      #
      # ```ruby
      # legacy_sound
      # music = songs :music, { title: TITLE }
      # ```
      def legacy_sound # :nodoc:
        raise ArgumentError, "The game has `legacy_sound` two times. Write it one time." if @legacy_sound

        refuse_sound_driver_with_legacy_sound! if @sound_driver && !@sound_driver_by_default
        if @sound_made
          raise ArgumentError, "`legacy_sound` comes after the game's first sound. Put it before the first song, " \
                               "sound effect, beep, noise, wave or recording."
        end

        @legacy_sound = true
        nil
      end

      private def refuse_sound_driver_with_legacy_sound!
        raise ArgumentError, "The game has `legacy_sound` and `sound_driver`. Each asks for a different way to play " \
                             "sound. Remove one of them."
      end

      # Called at each sound a game makes: a game with sound that described no `sound_driver` gets
      # the console's own sound timer, as a plain `sound_driver` gives it, where the console has
      # that default and the game has no `legacy_sound`.
      #
      # ### When the timer starts
      #
      # The timer starts only for a game with something a wake plays, a song or a sound effect. A
      # game whose only sounds are its own (`beep`, `noise`, `wave`) starts no timer on any console,
      # whichever driver it names: the pass that asks for those sounds makes them, so a wake would
      # have nothing to do. The driver's rate reaches the program on its songs and effects
      # (IR::Tunes.effect_interrupt_rate), which is what holds the rule.
      private def use_default_sound_driver
        @sound_made = true
        return if @sound_driver || @legacy_sound || !@console.sound_timer_by_default

        @sound_driver = VBlank::Audio::SoundDriver.new(interrupts_per_second: @console.sound_timer_rate)
        @sound_driver_by_default = true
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
      # A laser and a jump, made from numbers:
      #
      # ```ruby sound=play frames=240
      # VBlank.game "EFFECTS", consoles: %i[gba] do
      #   # a run of short notes, one tick apart
      #   effect = lambda do |keys|
      #     notes = keys.map.with_index do |k, i|
      #       VBlank::Audio::Score::Note.new(
      #         at: i, key: k, length: 1)
      #     end
      #     part = VBlank::Audio::Score::Part.new(
      #       notes: notes)
      #     VBlank::Audio::Score.new(
      #       parts: [part], plays_once: true)
      #   end
      #   # a tick is one frame at this tempo
      #   laser = effect.call(96.step(60, -2).to_a)
      #   jump = effect.call((55..79).to_a)
      #   sfx = sound_effects :sfx,
      #     { laser: laser, jump: jump }
      #   game_loop do
      #     after(20) { sfx.play :laser }
      #     after(60) { sfx.play :laser }
      #     after(130) { sfx.play :jump }
      #   end
      # end
      # ```
      #
      # * `name` - the list's name, as a symbol.
      # * `scores` - the effects, as a list or a hash. A block can give them instead. It runs only
      #   where sound is built.
      def sound_effects(name, scores = nil, &data_block)
        scores = data_made_by_block(:sound_effects, name, data_block, given: [scores]) || scores
        turn_sound_on
        use_default_sound_driver
        scores = scores_with_pack_notes(scores, "sound_effects :#{name}")
        keys, members = record_scores(name: name, scores: scores, verb: :sound_effects,
                                      entry: "Sound effect") do |key, score|
          refuse_looping_sound_effect!(effect: "Sound effect #{key.inspect} of :#{name}", score: score)
          refuse_effect_tempo_on_timer!("Sound effect #{key.inspect} of :#{name}", score)
          refuse_mixed_note_cutting!("Sound effect #{key.inspect} of :#{name}", score)
        end
        record(Build.sound_effect_list(name, members))
        VBlank::DSL::SoundEffectList.new(self, name, keys)
      end

      # The hook behind SoundEffectList#play: record that effect number +which+ of the list starts
      # now — a number already checked against the list when it was written, or a Value.
      # Hook behind SoundEffectList#play, documented on `sound_effects`.
      def play_sound_effect(name, which, now: false, sent_after_rows: nil, **renamed_options)  # :nodoc:
        refuse_renamed_options!(renamed_options)
        refuse_non_boolean_now!(now)
        refuse_at_call_effect_on_timer!(name, now)
        refuse_bad_rows!(sent_after_rows, now)
        record(Build.play_sound_effect(name, which: DSL::Value.node_for(DSL::Value.whole(which)), at_call: now,
                                                   sent_after_rows: sent_after_rows))
      end

      # The hook behind SongList#play: record that the tune playing now is number +which+ of
      # the list — a number already checked against the list when it was written, or a Value.
      # Hook behind SongList#play, documented on `songs`; a game writes `music.play track`.
      def play_from_list(name, which, now: false, sent_after_rows: nil, **renamed_options)  # :nodoc:
        refuse_renamed_options!(renamed_options)
        refuse_non_boolean_now!(now)
        refuse_bad_rows!(sent_after_rows, now)
        record(Build.play_from_list(name, which: DSL::Value.node_for(DSL::Value.whole(which)), at_call: now,
                                                sent_after_rows: sent_after_rows))
      end

      private

      # A row is a number the build knows, from nought, and a request sent at a row is sent in the pass
      # that asks, which `now:` says another way.
      def refuse_bad_rows!(rows, now)
        return if rows.nil?

        unless rows.is_a?(Numeric) && !rows.is_a?(Complex) && rows >= 0
          raise ArgumentError, "`sent_after_rows: #{rows.inspect}` is not a row. It is the screen row the request is " \
                               "sent at, counted from the start of the vertical blank: a number from 0."
        end
        return unless now

        raise ArgumentError, "A request has `sent_after_rows:` and `now: true`. A request sent at a row is " \
                             "sent in the pass that asks already. Remove `now:`."
      end

      # `now:` was `this_frame:`. A game that still writes the old name is told the new one, and
      # any other keyword is unknown, as Ruby says it.
      def refuse_renamed_options!(options)
        return if options.empty?

        if options.key?(:this_frame)
          words = "`this_frame:` has a new name: `now:`. Write `now: #{options[:this_frame].inspect}` in its place."
          raise Messages::WrongWords.new(ArgumentError, words, keyword: :this_frame)
        end

        raise ArgumentError, "unknown keyword: #{options.keys.map(&:inspect).join(", ")}"
      end

      def refuse_non_boolean_now!(now)
        return if [true, false].include?(now)

        raise ArgumentError, "`now:` is #{now.inspect}. It must be true or false."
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

          score = score_under_driver(score, effect: verb == :sound_effects)
          yield key, score if block_given?
          record_score(member: :"#{name}.#{key}", score: score, effect: verb == :sound_effects)
        end
        @song_lists[name] = members
        [entries.map(&:first), members]
      end

      # +score+ as a song node, laid out in frames (#score_laid_out), with what it carries of the driver's
      # timer (#driver_fields): a sound effect's as an effect's.
      def record_score(member:, score:, effect: false)
        @songs[member] = score
        node = Build.song(member, **laid_song(score, score_laid_out(score), member), **driver_fields(score, effect: effect))
        record(node)
        (@effect_layouts ||= []) << EffectLayout.new(node, member, score) if effect && driver_interrupts
        member
      end

      # The song data of +laid+, which is +score+ laid out in frames.
      private def laid_song(score, laid, member)
        # A part that reads its notes from the data pack as the game starts keeps its handle until here (PackScores).
        reads_at_start = score.parts.any? { |part| part.notes.is_a?(DSL::PackNotes) }
        reads_at_start ? song_reading_notes_at_start(laid, member) : laid.to_song
      end

      # What +score+'s song node carries of the sound driver's timer, where the game names one: the driver's
      # habits (Audio::SoundDriver#song_fields, and #effect_fields for a sound effect), and the Score's own
      # tempo, since it is laid out a tick a frame (Audio::Score#tick_rates).
      def driver_fields(score, effect:)
        return {} unless driver_interrupts

        habits = effect ? @sound_driver.effect_fields(score) : @sound_driver.song_fields
        habits.merge(laid_in_ticks: true, tick_rate: score.tick_rate, tick_rates: score.tick_rates)
      end

      # What a `song` block's node carries of the driver's timer, where the game names one: the same
      # as a Score laid out a tick a frame (#driver_fields), at the frames a second the block is
      # written in.
      def song_block_driver_fields
        return {} unless driver_interrupts

        @sound_driver.song_fields.merge(laid_in_ticks: true, tick_rate: Rational(Audio::Score::FRAME_RATE),
                                        tick_rates: [[0, Rational(Audio::Score::FRAME_RATE)]])
      end

      # The timer the game's sound driver wakes on (`sound_driver interrupts_per_second:`), or nil for none.
      def driver_interrupts = @sound_driver&.interrupts_per_second

      # +score+ as its notes are laid out in frames: as written, at Audio::Score::FRAME_RATE, or a tick a
      # frame where the game names its driver's timer (Audio::Score#one_tick_a_frame), since the driver walks
      # every song and effect a tick each time its tempo count comes round on its wakes
      # (IR::Tunes.song_wake_steps).
      def score_laid_out(score) = driver_interrupts ? score.one_tick_a_frame : score

      # +score+ with the sound driver's settings for its notes (Audio::SoundDriver#effect_settings,
      # #song_settings), where the game describes one.
      def score_under_driver(score, effect:)
        return score unless @sound_driver

        score.with(**(effect ? @sound_driver.effect_settings(score) : @sound_driver.song_settings(score)))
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
