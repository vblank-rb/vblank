# frozen_string_literal: true

module VBlank
  module Console
    # What every verb does on a console, decided once for each console and written down in a table
    # of its own (Console::Answers::Advance, Console::Answers::Color), where the build checks and
    # the reference both read it. Every verb gets one of three verdicts:
    #
    # - :works — the same game, played the same way.
    # - :refused — the build stops before anything is made, naming the verb and what to use instead.
    #   `because:` says which of two reasons: the console's hardware lacks it (:hardware), or the
    #   build does not make it yet (:not_made).
    # - :wrong — the game builds and comes out wrong today.
    #
    # A verb that works can still have a Limit: one use of it (a setting, a form, a kind of
    # picture) that is refused or wrong. A reader sees three answers (Answer#shown): yes, partly
    # (it works, and it has a limit) and no. Partly is worked out from the limits and never written.
    #
    # A console draws no verb another way without saying so. A turned layer shown unturned, a
    # mosaic left sharp: each is a game that looks right on one console and quietly wrong on the
    # other, which a teaching tool must not ship.
    #
    # Every verdict is proved by a small game that each console's build plays
    # (test/all/vblank/console/answers/). Which part a line of a game asks for is
    # Console::Questions's to work out, from the console's description; the verb's answer has the
    # words it is refused in. #refusals puts the two together for a whole program, and it is the
    # one place that does: the build's checks report it, and each lowering asks it of a program
    # handed to it straight.
    #
    # A console's table is a module that extends this one and holds:
    #
    #   ANSWERS     every verb a game can write, to its Answer. A test holds it to the builder, so a
    #               new verb has no answer on any console until somebody decides one
    #   PLAIN       what a verb that works answers when it has nothing more to say
    #   PAGE        the file under .claude/dsl/ that is the table written out
    #   reference   the text of page, asked for through the console's kit (Kit#answers_page),
    #               which hands it anything the page names from the console's build.
    #               `ruby tools/console_answers.rb` writes it, and a test fails when the two
    #               differ, so the reference cannot say one thing while the build does another
    module Answers
      # A use of a verb that a console answers on its own: a setting, a form or a kind of picture
      # that is :refused or :wrong there while the verb works. +key+ is its name in PARTS, +part+
      # the plain words a reader sees for it, +words+ what is said of it on this console, and
      # +because+ why it is refused (REASONS), nil for a :wrong one, and +source+, for :hardware,
      # the document and section that says the hardware lacks it.
      Limit = Data.define(:key, :part, :verdict, :words, :because, :source) do
        def initialize(key:, part:, verdict:, words:, because:, source: nil) = super
      end

      # +page_note+ is a sentence the reference page adds after +words+ and a refusal leaves out: it
      # is about a part of the verb with a refusal of its own. +because+ is why a :refused verb is
      # refused (REASONS), with +source+ for :hardware (Limit), and +limits+ what a :works verb does
      # not do.
      Answer = Data.define(:verdict, :words, :page_note, :because, :limits, :source) do
        def initialize(verdict:, words:, page_note: nil, because: nil, limits: [].freeze, source: nil) = super

        def works? = verdict == :works
        def refused? = verdict == :refused
        def wrong? = verdict == :wrong

        # What a reader sees: :yes, :partly or :no.
        def shown
          return :no unless works?

          shortfalls.empty? ? :yes : :partly
        end

        # The limits that take something away: refused, or wrong. A limit that works does not.
        def shortfalls = limits.reject { |limit| limit.verdict == :works }

        # The Limit on the part named +key+, or nil.
        def limit(key) = limits.find { |limit| limit.key == key }
      end

      VERDICTS = %i[works refused wrong].freeze

      # Why a verb or a part of one is refused.
      REASONS = %i[hardware not_made].freeze

      def self.refuse_unknown_reason!(because)
        return because if REASONS.include?(because)

        raise ArgumentError, "because: is #{because.inspect}. Give :hardware (the console lacks it) or " \
                             ":not_made (the build does not make it yet)."
      end

      # Plays the block with +refusals+ lifted on this thread, each as [verb, part] (a part of nil
      # is the verb itself). For the test that proves a refused answer (test/all/vblank/console/
      # answer_cases.rb): the refusal is real only if the console's build cannot do the thing when
      # nothing stops it. A check of its own that refuses a part asks #refusal_lifted? too. A block
      # inside another such block has both lifted.
      def self.lifting_refusals(refusals)
        before = Thread.current.thread_variable_get(:vblank_lifted_refusals)
        Thread.current.thread_variable_set(:vblank_lifted_refusals, [*before, *refusals])
        yield
      ensure
        Thread.current.thread_variable_set(:vblank_lifted_refusals, before)
      end

      # Whether this thread has refusals lifted now (::lifting_refusals).
      def self.refusals_lifted? = !Thread.current.thread_variable_get(:vblank_lifted_refusals).nil?

      def self.refusal_lifted?(verb, part)
        Thread.current.thread_variable_get(:vblank_lifted_refusals)&.include?([verb, part]) || false
      end

      # The answer every console gives for what only a computer's window reads.
      COMPUTER_ONLY = "they are for the game built for a computer (the window, `vblank run`, the web page): " \
                      "the cartridge is built byte for byte as without it."

      # What a shade between the speakers (`pan -0.7`, Audio::Pan) does on the square, wave and
      # noise voices, which switch each speaker on or off and have nothing between: the same on
      # every console. A sentence of its own, so it can follow whatever an answer says first
      # (PAN_LEAD, where nothing else does).
      NEAREST_SIDE = "A square, wave or noise part between the speakers (`pan -0.7`) plays from one " \
                     "speaker if that side is two or more times as loud as the other side. If not, it " \
                     "plays from both speakers."

      # The start of an answer that says nothing else first. What a song says on a console with no
      # FM chip, of a part that plays an FM instrument (Audio::FMInstrument).
      NO_FM_PARTS = "A part that plays an FM instrument (`plays:` an `FMInstrument`) is refused: the console has no FM chip to " \
                    "load it into."

      PAN_LEAD = "a part can sit between the speakers."

      # ...and what it does on a recorded part where every recording is mixed into one sound. Both
      # follow NEAREST_SIDE, so each starts a sentence.
      RECORDINGS_FROM_BOTH = "A part that plays a recording plays from both speakers, wherever `pan` puts " \
                             "it: all recordings are mixed into one sound, and both speakers play it."

      # ...and where each voice of the sound chip has a volume for each speaker.
      RECORDINGS_WHERE_PANNED = "A part that plays a recording is heard where `pan` puts it: each voice " \
                                "of the sound chip has a volume for the left speaker and one for the right."

      # What the rate of a `sound_driver` sets, on every console.
      DRIVER_RATE = "A rate it names says how often the driver wakes, not how sound effects count (`sound.md`)."

      # What a recorded note that glides does, on a console whose build makes it.
      GLIDES_CARRY_ON = "A recorded note with `glides: true` carries on the note sounding at a new pitch, " \
                        "loudness and side: it goes on from where it has got to, and the voice is not struck again."

      # What a Score note's own rattle and its own waveform do (Audio::Score::Note#metallic, #wave),
      # a sentence of its own: played as the note starts, or on a console whose player puts a new
      # music volume on a held note from the part's own settings, refused where the game sets that
      # volume.
      NOTE_VOICES = "A note on the noise voice can have its own `metallic:`, and a note on the wave voice can " \
                    "have its own `wave:`. The note sets them when it starts."
      # What a Score's `note_fade_out:` does on a console that mixes its recordings and moves a
      # note's level once a frame (Audio::Score#parts_without_release).
      NOTE_FADE_MIXED = "A recorded note of a Score with `note_fade_out:` falls to silence over the frame after it " \
                        "ends, the nearest the mixer can come to a shorter fade."
      NOTE_VOICES_NOT_UNDER_VOLUME = "#{NOTE_VOICES} If the game sets its music volume, such a note is refused: " \
                                     "this build does not make it yet."

      # What `sound: { main_volume: }` does on a console whose sound chip takes a main volume of
      # 127 steps or finer (the Super Nintendo's, the PlayStation's).
      MAIN_VOLUME_SETS_CHIP = "`main_volume:` sets the main volume of the sound chip. It changes the loudness " \
                              "of all songs and effects by the same share."

      # ...and on a console whose chip is the Game Boy's: it has eight steps, and its quietest is
      # not silent, so a main volume of 0 leaves the sound off (Backends::GameBoySound.enable).
      MAIN_VOLUME_EIGHTHS = "`main_volume:` sets the main volume of the sound chip to the nearest of its eight " \
                            "steps, from an eighth to all. At 0, the sound stays off."

      # What `sound_driver_clock` answers on a console whose build changes no clock.
      CLOCK_NOT_MADE = "this build does not make a sound driver clock that changes yet. To fix this, take out " \
                       "`sound_driver_clock`, or build the game for the Game Boy Color (`consoles: %i[gbc]`)."

      # How the reference names each verdict.
      SHOWN_WORDS = { works: "works", partly: "**partly**", refused: "**refused**", wrong: "**wrong**" }.freeze

      # An answer that works, in +words+, or in the table's own (PLAIN) for a verb with nothing
      # more to say.
      def works(words = self::PLAIN, page_note: nil, limits: [])
        Answer.new(verdict: :works, words: words, page_note: page_note, limits: limits)
      end

      def refused(words, because:, source: nil)
        Answer.new(verdict: :refused, words: words, because: Answers.refuse_unknown_reason!(because), source: source)
      end

      def wrong(words) = Answer.new(verdict: :wrong, words: words)

      def refused_part(key, words, because:, source: nil)
        Limit.new(key: key, part: PARTS.fetch(key), verdict: :refused, words: words,
                  because: Answers.refuse_unknown_reason!(because), source: source)
      end

      def wrong_part(key, words) = Limit.new(key: key, part: PARTS.fetch(key), verdict: :wrong, words: words, because: nil)

      # +what+ a game asks for, refused on +console+ (a Description) in +words+: what the console
      # cannot do, or, for +because+ :not_made, what its build does not make yet.
      def self.refusal_sentence(what, console:, words:, because:)
        return "#{what}. On #{console.indefinite_name}, #{words}" if because == :not_made

        "#{what}, and #{console.indefinite_name} cannot: #{words}"
      end

      # The answer for +verb+, or nil for a verb nobody has decided yet.
      def answer(verb) = self::ANSWERS[verb.to_sym]

      # A line a console cannot do, the words it is refused in, why (REASONS), and the verb and
      # the part of it (PARTS, or nil) that the line asks for.
      Refusal = Data.define(:node, :words, :because, :verb, :part)

      # An answer that only points at another verb's: "see `pixelate`."
      SEE_ANOTHER = /\Asee `([a-z_]+\??)`\.\z/

      # The [verb, part]s that the part +key+ of +verb+ needs (PART_NEEDS).
      def part_needs(verb, key) = PART_NEEDS.fetch([verb, key], [])

      # What a reader is to see of the part +key+ of +verb+ on this console, as a PartAnswer: no
      # where the verb or the part's own limit refuses it, or a part it needs is refused.
      def part_answer(verb, key)
        verdict = answer(verb)
        limit = verdict.limit(key)
        refused = limit && limit.verdict != :works ? limit : (verdict unless verdict.works?)
        if refused
          words = refused.equal?(verdict) ? words_of(verb) : refused.words
          return PartAnswer.new(key: key, part: PARTS.fetch(key), shown: :no, words: words,
                                because: refused.because, source: refused.source, needs: nil)
        end

        part_answer_from_needs(verb, key)
      end

      # The PartAnswer of a part with nothing against it of its own: that of the first part it
      # needs that is refused, or yes.
      private def part_answer_from_needs(verb, key)
        part_needs(verb, key).each do |need_verb, need_key|
          need = part_answer(need_verb, need_key)
          next if need.shown == :yes

          return need.with(key: key, part: PARTS.fetch(key), needs: Need.new(verb: need_verb, key: need_key, part: need.part))
        end
        PartAnswer.new(key: key, part: PARTS.fetch(key), shown: :yes, words: nil, because: nil, source: nil, needs: nil)
      end

      # The words +verb+ is answered in. An answer that only points at another verb's (SEE_ANOTHER)
      # is that verb's words, so a refusal says why and never "see" something the author cannot
      # look up from a build's output.
      def words_of(verb)
        words = answer(verb).words
        pointed = words[SEE_ANOTHER, 1]
        pointed && answer(pointed) ? words_of(pointed) : words
      end

      # Every line of +nodes+ (a program's steps) that +console+ cannot do, as Refusals in this
      # table's words, in the program's order. Empty for a program the console plays.
      #
      # A verb the game wrote that is made of another verb's steps (Questions::WRITTEN_VERBS) is
      # refused first, in its own answer's words, and the lines of the verb underneath are then
      # passed over: they would say the same thing again in words about something the author did
      # not write.
      #
      # The step that tells the console a layer's amounts again before each frame (`:see_through`)
      # is passed over for a layer whose amounts are numbers. The framework puts one in for every
      # see-through layer of a game with more than one, since the screens take turns (Builder's
      # finalize_layer_blend), but numbers never change: each console sets a screen's own mix as the
      # screen comes up, so such a step asks nothing of it that the layer itself does not.
      #
      # With +leaves_unmade+, what only the console's build does not make yet is left out, and a
      # written verb so left out stands for nothing: the lines it is made of are asked in their own
      # right, so what the console cannot do of them is still refused.
      def refusals(nodes, console, leaves_unmade: false)
        nodes = nodes.to_a
        fixed = nodes.select { |node| node.kind == :layers }.flat_map(&:see_through)
                     .select { |layer| IR::SeeThrough.fixed?(layer) }.map(&:name)
        nodes = nodes.reject { |node| node.kind == :see_through && fixed.include?(node.layer) }
        routines = nodes.select { |node| node.kind == :func }.map(&:name)
        written = nodes.select { |node| node.kind == :program }.flat_map do |program|
          Questions.verb_questions(program).filter_map do |question|
            sites = program.verb_sites.fetch(question.verb, [])
            run = sites.select { |site| !site.routine || routines.include?(site.routine) }
            next if run.empty? && !sites.empty? && !Questions.declares?(question.verb)

            refusal = refusal_of(Questions.line_asking(program, question), question, console) or next
            [question.verb, refusal, (run.first || sites.first)&.line]
          end
        end
        written = written.reject { |_, refusal, _| refusal.because == :not_made } if leaves_unmade
        # A lifted written verb stands in for its lines too, so lifting it lifts them.
        lifted = nodes.select { |node| node.kind == :program }.flat_map { |program| program.verbs_written || [] }
                      .select { |verb| Answers.refusal_lifted?(verb, nil) }
        stood_in_for = (written.map(&:first) + lifted).filter_map { |verb| Questions.made_of(verb) }
        bars = {}.compare_by_identity
        found = written.map { |_, refusal, line| at_written_line(refusal, line, nodes) } +
                nodes.filter_map do |node|
          question = Questions.question_for(node, console, bars) or next
          next if stood_in_for.include?(question.verb)

          refusal_of(node, question, console)
        end
        leaves_unmade ? found.reject { |refusal| refusal.because == :not_made } : found
      end

      # A written verb leaves no step of its own, so +refusal+ is given a step of +nodes+ written on
      # +line+, a line that wrote the verb (IR::Nodes::Program#verb_sites). With none there, it
      # names no line, since a step of the verb underneath can be from another line of the game.
      def at_written_line(refusal, line, nodes)
        step = line && refusal.node.kind == :program && nodes.find { |node| node.kind != :program && node.source == line }
        step ? refusal.with(node: step) : refusal
      end

      # The Refusal of +node+, which asks +question+ of +console+, or nil where the console plays
      # it. It is refused where the console's description lacks the part asked for, where the
      # verb's part has a refused Limit, or where the verb's own answer is what decides and it is
      # refused.
      def refusal_of(node, question, console)
        verdict = answer(question.verb)
        limit = question.part && verdict.limit(question.part)
        return if Answers.refusal_lifted?(question.verb, question.part)

        decided = question.can.nil? && verdict.refused?
        return unless question.can == false || decided || limit&.verdict == :refused

        because = reason_refused(question, verdict, limit)
        Refusal.new(node: node, words: refusal_words(question, console, because), verb: question.verb, part: question.part,
                    because: because)
      end

      # Why the answer to +question+ is no: its part's own reason; or the hardware, for what the
      # console's description says it cannot do in words of the question's own; or the verb's.
      def reason_refused(question, verdict, limit)
        return limit.because if limit&.because
        return :hardware if question.can == false && question.reason

        verdict.because || :hardware
      end

      def refusal_words(question, console, because)
        limit = question.part && answer(question.verb).limit(question.part)
        Answers.refusal_sentence(question.words, console: console, because: because,
                                                 words: limit&.words || question.reason || words_of(question.verb))
      end

      # Verbs with an answer that no console's page lists, since a game writes plain Ruby for them.
      LEFT_OFF_THE_PAGE = %i[var].freeze

      # The reference's line for the answer to each verb in +verbs+, in the order ANSWERS gives
      # them.
      def answer_lines(verbs = self::ANSWERS.keys)
        (verbs - LEFT_OFF_THE_PAGE).map do |verb|
          answer = self::ANSWERS.fetch(verb)
          words = [answer.words, answer.page_note].compact.join(" ")
          name = answer.shown == :partly ? :partly : answer.verdict
          limits = answer.shortfalls.map { |limit| "  - #{limit.part} — #{SHOWN_WORDS.fetch(limit.verdict)}: #{limit.words}" }
          ["- `#{verb}` — #{SHOWN_WORDS.fetch(name)}: #{words}", *limits].join("\n")
        end
      end
    end
  end
end
