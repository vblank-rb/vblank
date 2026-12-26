# frozen_string_literal: true

module VBlank
  module Testing
    # `assert_played` and `refute_played` for a play (Testing::Play): a sound or a song by the name
    # the game gave it (SoundNames).
    #
    # A sound counts from the frame it started on, and since the last step that pressed buttons
    # began, or since the game started where no step has. It counts when a note of it was heard:
    # one that another sound took the voice from, from its first note to its last, did not play,
    # and nor did one stopped at the moment it started.
    module PlaySounds
      # The lines of sounds a failure lists, the latest ones.
      LINES_LISTED = 8

      # The sound or song +name+ started, and was heard.
      def assert_played(name, msg = nil)
        sounds = sounds_to_look_for(:assert_played, name)
        since = @running_play.last_button_step
        return pass if starts_since(sounds, since).any?(&:heard)

        flunk(message(msg, "") { why_sound_not_played(name, sounds, since) })
      end

      # The sound or song +name+ did not start, or nothing of it was heard.
      def refute_played(name, msg = nil)
        sounds = sounds_to_look_for(:refute_played, name)
        since = @running_play.last_button_step
        heard = starts_since(sounds, since).find(&:heard)
        return pass unless heard

        flunk(message(msg, "") do
          "#{name.inspect} started at frame #{heard.frame}, #{step_words(since)}, and it must not."
        end)
      end

      private

      # The program's names of the sounds +name+ means. A name the game never gave a sound is
      # refused, so that `refute_played` of a wrong name does not pass.
      def sounds_to_look_for(step, name)
        running_play(step)
        unless name.is_a?(Symbol)
          raise ArgumentError, "`#{step}` takes the name of a sound or a song, a Symbol, such as " \
                               "`#{step} :coin`. It was given #{name.inspect}."
        end

        names = sound_names
        if (meant = names.ambiguous[name])
          raise ArgumentError, "#{meant.size} sounds of this game are called #{name.inspect}: " \
                               "#{meant.map(&:inspect).join(' and ')}. To fix this, ask for one of them by that name."
        end
        names.asks.fetch(name) { refuse_unknown_sound!(name, names) }
      end

      def sound_names
        program = @running_play.program
        @sound_names ||= {}.compare_by_identity
        @sound_names[program] ||= SoundNames.of(program)
      end

      def refuse_unknown_sound!(name, names)
        if names.asks.empty?
          raise ArgumentError, "This game gives no sound or song a name, so a test cannot ask for one. To name one, " \
                               "use `define_sound`, `song`, `sample` or `sound_effects`."
        end

        close = DidYouMean::SpellChecker.new(dictionary: names.asks.keys.map(&:to_s)).correct(name.to_s)
        hint = close.empty? ? "" : " The closest name is :#{close.first}."
        raise ArgumentError, "This game has no sound or song #{name.inspect}.#{hint} " \
                             "Its sounds and songs are #{names.listed}."
      end

      # The starts of +sounds+ from the step +since+ on (a [number, step] pair), or all of them.
      def starts_since(sounds, since)
        from = since ? since.last.first_frame : 0
        game.sounds_started.select { |start| start.frame >= from && sounds.include?(start.name) }
      end

      def step_words(since)
        return "since the game started" unless since

        number, step = since
        frames = step.first_frame == step.last_frame ? "frame #{step.first_frame}" : "frames #{step.first_frame}-#{step.last_frame}"
        latest = number == @running_play.steps.size
        "#{latest ? 'in' : 'since'} step #{number} (#{step.words}, #{frames})"
      end

      def why_sound_not_played(name, sounds, since)
        lines = ["#{name.inspect} did not start #{step_words(since)}."]
        unheard = starts_since(sounds, since).last
        if unheard
          lines << "It was asked for at frame #{unheard.frame}, and no note of it was heard. Another sound can have " \
                   "its voice, the game can stop it at once, its volume or the music volume can be 0, or its " \
                   "first note has not come yet: `wait` and ask again."
        elsif sounds.include?(game.music_playing)
          started = game.sounds_started.rindex { |start| start.name == game.music_playing }
          lines << "The song #{name.inspect} is playing. It started at frame #{game.sounds_started[started].frame}, " \
                   "before that step."
        end
        lines.concat(sounds_so_far_lines)
        lines << "The game's sounds: #{sound_names.listed}."
        lines.join("\n")
      end

      # What was heard, a line for each sound of each frame.
      def sounds_so_far_lines
        said = game.sounds_started.select(&:heard).map { |start| "frame #{start.frame}  #{sound_words(start)}" }
        return ["No sound has started."] if said.empty?

        said = said.tally.map { |words, times| times == 1 ? "  #{words}" : "  #{words}, #{times} times" }
        earlier = said.size - LINES_LISTED
        lines = ["Sounds so far:"]
        lines << "  (#{earlier} earlier)" if earlier.positive?
        lines + said.last(LINES_LISTED)
      end

      def sound_words(start)
        return sound_names.show(start.name) if start.name

        start.pitch ? "a #{start.kind} of #{start.pitch} Hz" : "a #{start.kind}"
      end
    end
  end
end
