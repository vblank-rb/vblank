# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # What the sound program (Runtime::SoundProgram) can be asked to do in one wake, worked out
        # from a game's sound effects before it is built, in the SPC700's cycles: whether the dearest
        # wake any timing of asks can make still fits the program's budget (#fits?). A game that does
        # not fit stays on the console's own player (Lowering::Sound.sound_program?).
        #
        # ### The budget
        #
        # A wake must end inside its frame, before the next blank's first word to the sound unit
        # (WAKE_CYCLES), and every key-on in it must come within 149 samples of that blank's first
        # word (KEY_ON_CYCLES).
        #
        # ### Why no timing of asks can beat it
        #
        # The bound is a sum, not a walk through any one game's asks. The wake is the asks of every
        # word decided, then each effect at its dearest, then the song at its dearest frame. An
        # effect's dearest is the most any one wake can make it do: its start, any later frame of its
        # parts' events, or its end. A game can ask its effects in any order on any pass, so in some
        # wake each of them can be at its dearest at once; the sum takes them all there. Three facts
        # of the walk (Reference::Player#blank_wake, #claim_channel) narrow it, and each holds
        # whatever was asked:
        #
        # - Each voice keys at most one note a wake. The walk goes highest rank first, and a note
        #   takes its voice unless a higher rank holds it. Once one note has taken a voice, everything
        #   walked after it is lower, so loses it. So each note is costed as one that loses its voice,
        #   and each voice the game plays on once as heard (HEARD_MORE).
        # - Each voice is let go of at most once a wake. Only its holder lets go of it, at its end or
        #   cut off, and whatever takes it after is lower, walked later, and starts there. So each end
        #   is costed holding nothing, and each voice once as let go of (LET_GO).
        # - A group sounds one member at a time, so a wake works at most two of its members: the one
        #   cut off and the one started, or the one sounding. The group is costed as every member
        #   walked by, and its two dearest members at their dearest.
        #
        # A key-on comes where its note is walked, after everything above it. Everything walked before
        # a note that keys voice v had no note on v in that wake: a note above it on v would have taken
        # v, or lost it to a holder above, and either way this note would lose. So the latest key-on is
        # the deciding, then each effect above the note at its dearest wake with no note on v, the
        # other voices' heard notes and lettings go, v let go of once, and the note's own frame to its
        # key-on. The worst over every note of every effect and of the song is held to KEY_ON_CYCLES.
        #
        # ### The cycles
        #
        # Each figure is the program's cost of one step, measured in bsnes with marks written to an
        # unused DSP register at the wake's steps and the key-ons read from the DSP's writes, and
        # rounded up. test_snes_sound_program_cost.rb plays games of every shape, asked together and
        # a pass or two apart, and holds every key-on measured to the bound.
        class EffectWakeCost
          FRAME_CYCLES = 17_040   # The SPC700's cycles between two blanks (1.024 MHz over about 60 frames a second)
          WAKE_CYCLES = 17_000    # The most a wake may take: ended before the next blank's first word
          CYCLES_A_SAMPLE = 32    # The SPC700's cycles a sample of the DSP's (1.024 MHz over 32,000 samples a second)
          KEY_ON_CYCLES = 149 * CYCLES_A_SAMPLE # The design's budget: a key-on within 149 samples of its blank

          MARK = 70             # From the blank's first word to the wake, with nothing asked
          TURN = 106            # Each turn of the asks, a word of eight effects, before the mark
          DECIDE = 120          # Deciding what was taken in, with nothing in it
          DECIDE_WORD = 160     # Each word taken in
          DECIDE_CHAINED = 130  # Each word holding chained asks, walked a bit at a time
          DECIDE_RUNNING = 80   # A chained ask of an effect sounding, weighed against its group's
          DECIDE_GROUPED = 180  # The asked bit of an effect of a group, weighed against its group's
          WALK = 70             # Each effect in a wake that took an ask of no group, its bit taken from the byte
          WALK_IDLE = 30        # Each effect in a wake with no ask of no group, with nothing to do
          START = 300           # An effect's start: its state, its log entry, its start block
          START_FULL = 120      # ...more for one with more to walk after its first frame
          EVENT_LOST = 95       # An event whose voice is taken, or a part with no event
          EVENT_HEARD = 400     # An event of a later frame heard: its voice taken, its registers, its log entry
          START_HEARD = 550     # An event of an effect's start heard
          KEY_ON_IN = 450       # How far into an event heard its key-on comes
          CUT = 200             # An effect cut off, or ended
          RELEASE = 150         # ...and each voice let go of
          QUIET_END = 70        # A quiet effect ending, holding no voice
          RUN_IDLE = 25         # A sounding effect with nothing due, a frame counted off in the walk
          RUN_BASE = 440        # A sounding effect with an event due, or a part's stop
          RUN_COPY = 500        # ...each of its parts, read, walked, its wait to the next event counted, and written back
          SONG = 300            # The song's frame, its parts aside
          SONG_PART = 550       # Each part of the song, its event heard
          SONG_PART_LOST = 250  # ...or its voice taken
          SONG_KEY_ON_IN = 450  # How far into a song part heard its key-on comes
          STEPS = 4 * 250       # The voices' wobbles and shapes stepped at the end of a wake; no measurement yet

          # The most a heard note costs over one that loses its voice, once a voice a wake.
          HEARD_MORE = [START_HEARD - EVENT_LOST, EVENT_HEARD - EVENT_LOST, SONG_PART - SONG_PART_LOST].max
          # The most a voice let go of costs over an end holding nothing, once a voice a wake: a quiet
          # effect's end walked as any other's, and the voice let go of.
          LET_GO = CUT - QUIET_END + RELEASE

          PASSED_OVER = :vblank_snes_effect_bound_passed_over # Thread-local, as tests run side by side: the bound passed over (::passing_over)

          # One wake's work for one effect or the song: its +cycles+, every note at the cost of one
          # that loses its voice and every end holding no voice; the +voices+ it has notes on; +key_on+,
          # the cycles into it by which its key-ons are written; and +more+, what it costs over
          # +cycles+ with every note of its own heard and every voice it plays on let go of.
          Work = Data.define(:cycles, :voices, :key_on, :more) do
            def initialize(cycles:, voices: [], key_on: 0, more: 0) = super
          end
          # One effect: its rank's +place+, its +group+ (nought for none), and every +work+ a wake can
          # make it do.
          Effect = Data.define(:place, :group, :work)
          Reckoned = Data.define(:wake, :key_on)

          # Builds made inside the block put a game on the sound program whatever its effects cost.
          # For a test alone (test_snes_sound_program_cost.rb, test_snes_sound_program.rb), which plays
          # a game over the bound on the program to measure it there or to see the late wake reported.
          def self.passing_over
            before = Thread.current[PASSED_OVER]
            Thread.current[PASSED_OVER] = true
            yield
          ensure
            Thread.current[PASSED_OVER] = before
          end

          # Whether builds here pass the bound over (::passing_over).
          def self.passed_over? = Thread.current[PASSED_OVER] == true

          def self.of(program)
            songs = IR::Tunes.declared_songs(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            new(songs, lists)
          end

          def initialize(songs, lists)
            plan = EffectPlan.new(songs, lists)
            effect_names = lists.flat_map(&:effects)
            effect_songs = plan.effects.map { |effect| songs.fetch(effect.song_number - 1) }
            @walk = effect_songs.any? { |song| song.group.nil? } ? WALK : WALK_IDLE
            @effects = plan.effects.zip(effect_songs).map do |effect, song|
              Effect.new(place: effect.place, group: effect.group, work: work_of(song, effect.group.positive?))
            end
            @tunes = songs.each_with_index.reject { |song, _| effect_names.include?(song.name) }
                          .map { |song, index| [plan.song_places.fetch(index), song_work(parts_of(song))] }
            @tunes = [[-1, song_work([])]] if @tunes.empty?
            @effect_voices = @effects.flat_map { |effect| effect.work.flat_map(&:voices) }.uniq
            @voices = (@effect_voices + @tunes.flat_map { |_, work| work.voices }).uniq
            @steps = songs.any? { |song| song.voices.any? { |part| part.events.any? { |event| stepping_event?(part, event) } } }
            @deciding = deciding(effect_songs)
          end

          # The dearest wake, and its latest key-on, for the tune that costs most.
          def reckoned = @reckoned ||= @tunes.map { |place, song| reckoned_with(place, song) }.max_by { |one| [one.wake, one.key_on] }

          def fits? = reckoned.wake <= WAKE_CYCLES && reckoned.key_on <= KEY_ON_CYCLES

          # Whether a song, an effect, has nothing to walk after its first frame (CompactSongs, "Starts").
          def self.quiet?(song) = song.voices.all? { |part| part.events.size <= 1 && (part.events.empty? || part.events.first.first.zero?) }

          private

          # Each part's voice, as CompactSongs#encode_song numbers its channel, and its events by
          # frame, :note or :rest.
          def parts_of(song)
            squares = 0
            song.voices.map do |part|
              channel = case IR::Tunes.part_kind(part)
                        when :square then squares += 1
                        when :wave then Reference::Player::WAVE_CHANNEL
                        else Reference::Player::NOISE_CHANNEL
                        end
              [channel - 1, part.events.to_h { |event| [event.first, event[1].to_i.positive? ? :note : :rest] }]
            end
          end

          def stepping_event?(part, event) = !IR::Tunes.said_vibrato(part, event).nil? || IR::Tunes.said_duty(part, event)&.steps?

          # Every work a wake can make an effect of +song+ do: walked by with nothing to do, its start,
          # each later frame, its end, and, in a group, cut off.
          def work_of(song, grouped)
            parts = parts_of(song)
            quiet = EffectWakeCost.quiet?(song)
            total = song.total_frames
            idle = Work.new(cycles: @walk)
            start = events_work(@walk + START + (quiet ? 0 : START_FULL), parts, 0, every_part: true, heard: START_HEARD)
            later = (1...total).map do |frame|
              due = parts.count { |_, events| events.key?(frame) }
              next Work.new(cycles: @walk + RUN_IDLE) if quiet || due.zero?

              events_work(@walk + RUN_BASE + (parts.size * RUN_COPY), parts, frame, every_part: false, heard: EVENT_HEARD)
            end
            let_go = (parts.size * RELEASE) + (quiet ? CUT - QUIET_END : 0)
            ending = Work.new(cycles: @walk + (quiet ? QUIET_END : CUT), more: let_go)
            cut = Work.new(cycles: @walk + CUT, more: parts.size * RELEASE)
            [idle, start, *later, ending, *(grouped ? [cut] : [])]
          end

          # A frame's events added to +base+ cycles: each note and rest at +frame+, and with
          # +every_part+ a part with none there too, at the cost of one that loses its voice, a rest
          # as one heard. Its key-ons come in its last event.
          def events_work(base, parts, frame, every_part:, heard:)
            cycles = base
            voices = []
            parts.each do |voice, events|
              case events[frame]
              when :note then cycles += EVENT_LOST
                              voices << voice
              when :rest then cycles += heard
              else cycles += EVENT_LOST if every_part
              end
            end
            Work.new(cycles: cycles, voices: voices, key_on: cycles - EVENT_LOST + KEY_ON_IN, more: voices.size * (heard - EVENT_LOST))
          end

          # The song's dearest frame: every part with a note, each at the cost of one that loses its
          # voice, the last keyed.
          def song_work(parts)
            cycles = SONG + (parts.size * SONG_PART_LOST)
            Work.new(cycles: cycles, voices: parts.map(&:first), key_on: cycles - SONG_PART_LOST + SONG_KEY_ON_IN,
                     more: parts.size * (SONG_PART - SONG_PART_LOST))
          end

          # The mark and the asks of every word decided: every effect of a group asked, and one
          # chained ask of a sounding effect a group, the one each group has sounding.
          def deciding(effect_songs)
            words = (@effects.size + 7) / 8
            grouped = @effects.each_index.reject { |index| @effects[index].group.zero? }
            chained_words = grouped.map { |index| index / 8 }.uniq.size
            groups = effect_songs.filter_map(&:group).uniq.size
            MARK + (TURN * words) + DECIDE + (DECIDE_WORD * words) + (DECIDE_CHAINED * chained_words) +
              (groups * DECIDE_RUNNING) + (grouped.size * DECIDE_GROUPED)
          end

          # The dearest wake with the song at +tune_place+, and its latest key-on: the least of the two
          # counts (### Why no timing of asks can beat it, above), each of which no timing can beat.
          def reckoned_with(tune_place, song)
            counts = [false, true].map do |own|
              wake = @deciding + walked(@effects, nil, own) + song.cycles + (own ? song.more : shared(@voices, @effect_voices)) +
                     (@steps ? STEPS : 0)
              notes = @effects.flat_map do |effect|
                effect.work.flat_map { |work| work.voices.map { |voice| key_on_of(effect, work, voice, tune_place, song, own) } }
              end
              above = @effects.select { |effect| effect.place > tune_place }
              songs = song.voices.map { |voice| key_on_before(above, voice, own) + song.key_on + (own ? song.more * (song.voices.size - 1) / song.voices.size : 0) }
              Reckoned.new(wake: wake, key_on: (notes + songs).max || 0)
            end
            Reckoned.new(wake: counts.map(&:wake).min, key_on: counts.map(&:key_on).min)
          end

          # Each of +voices+ once heard, and each of +let_go+ once let go of (the shared count).
          def shared(voices, let_go) = (voices.size * HEARD_MORE) + (let_go.size * LET_GO)

          # The latest a note of +effect+'s +work+ keys +voice+: everything walked before it, then
          # +work+ to its key-on, with its other notes heard where each effect counts its own (+own+).
          # The song walks before the first effect that does not outrank it.
          def key_on_of(effect, work, voice, tune_place, song, own)
            index = @effects.index(effect)
            above = @effects.first(index)
            group = above.select { |other| other.group.positive? && other.group == effect.group }
            song_before = effect.place <= tune_place ? song.cycles + (own ? song.more : 0) : 0
            mine = own ? work.more * (work.voices.size - 1) / work.voices.size : 0
            key_on_before(above - group, voice, own) + walked_one(group, voice, own) + song_before + work.key_on + mine
          end

          # Everything walked before a note on +voice+, of +above+: each effect at its dearest work
          # with no note on +voice+; and in the shared count, every other voice once heard and every
          # voice an effect plays on once let go of.
          def key_on_before(above, voice, own)
            @deciding + walked(above, voice, own) + (own ? 0 : shared(@voices - [voice], @effect_voices))
          end

          # +effects+ at their dearest with no note on +voice+ (with nil, at their dearest): each
          # effect of no group, and each group's two dearest members over the rest walked by.
          def walked(effects, voice, own)
            plain, grouped = effects.partition { |effect| effect.group.zero? }
            plain.sum { |effect| dearest(effect, voice, own) } +
              grouped.group_by(&:group).values.sum { |members| walked_two(members, voice, own) }
          end

          # A group's +members+, two of them at their dearest and the rest walked by.
          def walked_two(members, voice, own)
            more = members.map { |member| dearest(member, voice, own) - @walk }.sort.last(2).sum
            (members.size * @walk) + more
          end

          # The members of a note's own group walked before it: one cut off, the rest walked by.
          def walked_one(members, voice, own)
            return 0 if members.empty?

            (members.size * @walk) + members.map { |member| dearest(member, voice, own) - @walk }.max
          end

          # +effect+'s dearest work with no note on +voice+, with its own notes heard and voices let go
          # of where +own+.
          def dearest(effect, voice, own)
            effect.work.reject { |work| voice && work.voices.include?(voice) }.map { |work| work.cycles + (own ? work.more : 0) }.max
          end
        end
      end
    end
  end
end
