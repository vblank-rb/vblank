# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # What the sound program (Runtime::SoundProgram) can be asked to do in one wake, worked out
        # from a game's sound effects before it is built, in the SPC700's cycles: whether the busiest
        # wakes its effects can ask for still fit the program's budget (#fits?). A game that does not
        # fit stays on the console's own player (Lowering::Sound.sound_program?).
        #
        # ### The worst case
        #
        # Every effect the game declares asked in one pass. Its wake takes the asks in, a turn of
        # the mailboxes for each eight effects, decides them, and walks every effect in rank order
        # with the song's frame in its place: each effect asked starts, and each event of its first
        # frame takes its voice or loses it. The wakes after it walk them all again, each sounding
        # or ending. Both must end inside one frame, before the next blank's first word to the sound
        # unit, and in both every key-on must come within 149 samples of that blank's first word
        # (KEY_ON_CYCLES).
        #
        # Of the effects asked, one of each group starts: one of its highest priority, since a lower
        # one asked after it is refused and a higher one cuts it off (Reference::Player#request_effect).
        # Among several of that priority the last asked starts, so such a group is costed as its
        # dearest at the first of them and keys on as late as the last. At most one of each group is
        # sounding, so cut off, and one effect holds a voice at a time, so a wake lets go of each
        # voice once at most.
        #
        # A voice taken by a note of an effect's first frame stays taken for the rest of the wake by
        # anything of lower rank (Reference::Player#claim_channel), so later notes on it lose, which
        # costs a few cycles and keys nothing on. That is known only for an effect of no group, and
        # for a group every member of which starts with a note on that voice.
        #
        # ### The cycles
        #
        # Each figure is the program's cost of one step, measured in bsnes with marks written to an
        # unused DSP register at the wake's steps and the key-ons read from the DSP's writes, and
        # rounded up. test_snes_sound_program_cost.rb plays games of every shape and holds the
        # key-ons this model foresees to the ones measured: never fewer cycles, and not many more.
        #
        # The wakes after it are walked frame by frame from the effects' events, each effect's
        # events falling where its notes do. This is the bound of every effect asked in one pass,
        # not of every order a game can ask in: effects asked a frame or two apart, whose later
        # events fall on one wake, are not reckoned.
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
          WALK = 70             # Each effect in an asking wake, its ask of no group taken from the byte
          WALK_IDLE = 30        # Each effect in a later wake with nothing to do
          START = 275           # An effect's start: its state, its log entry, its start block
          START_FULL = 120      # ...more for one with more to walk after its first frame
          EVENT_LOST = 95       # A first-frame event whose voice is taken, or no event
          EVENT_HEARD = 650     # A first-frame event heard: its voice taken, its registers, its log entry
          KEY_ON_IN = 450       # How far into an event heard its key-on comes
          CUT = 200             # An effect cut off, or ended holding voices
          RELEASE = 150         # ...and each voice let go of, once a wake (one effect holds a voice)
          QUIET_END = 70        # A quiet effect ending in a later wake, holding no voice
          RUN_IDLE = 25         # A sounding effect with nothing due, a frame counted off in the walk
          RUN_BASE = 250        # A sounding effect with an event due, or a part's stop
          RUN_COPY = 400        # ...each of its parts, read, walked, its wait to the next event counted, and written back
          SONG = 300            # The song's frame, its parts aside
          SONG_PART = 550       # Each part of the song, its event heard
          SONG_PART_LOST = 250  # ...or its voice taken
          SONG_KEY_ON_IN = 450  # How far into a song part heard its key-on comes
          STEPS = 4 * 250       # The voices' wobbles and shapes stepped at the end of a wake; no measurement yet

          # One effect as this reckons it: its rank +place+, its +group+ (nought for none), whether it
          # is +quiet+ (EffectPlan::Effect#quiet), and each part's voice and first-frame event
          # (:note, :rest or nil).
          Effect = Data.define(:place, :group, :priority, :quiet, :total, :parts)
          # ...and +events+, each frame a part has an event on, as :note or :rest, and the frame it
          # reads its stop on (nil where its first frame stops it).
          Part = Data.define(:voice, :first, :events, :stop)
          Reckoned = Data.define(:wake, :key_on)

          def self.of(program)
            songs = IR::Tunes.declared_songs(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            new(songs, lists)
          end

          def initialize(songs, lists)
            plan = EffectPlan.new(songs, lists)
            effect_names = lists.flat_map(&:effects)
            @effects = plan.effects.map do |effect|
              song = songs.fetch(effect.song_number - 1)
              Effect.new(place: effect.place, group: effect.group, priority: effect.priority, quiet: EffectWakeCost.quiet?(song),
                         total: song.total_frames, parts: parts_of(song))
            end
            @tunes = songs.each_with_index.reject { |song, _| effect_names.include?(song.name) }
                          .map { |song, index| [plan.song_places.fetch(index), parts_of(song)] }
            @steps = songs.any? { |song| song.voices.any? { |part| part.events.any? { |event| stepping_event?(part, event) } } }
          end

          # The asking wake and the wake after it, for the tune that costs most.
          def asking = tunes.map { |tune| asking_with(*tune) }.max_by(&:wake)
          def later = tunes.map { |tune| later_with(*tune) }.max_by(&:wake)

          def fits?
            [asking, later].all? { |reckoned| reckoned.wake <= WAKE_CYCLES && reckoned.key_on <= KEY_ON_CYCLES }
          end

          # Whether a song, an effect, has nothing to walk after its first frame (CompactSongs, "Starts").
          def self.quiet?(song) = song.voices.all? { |part| part.events.size <= 1 && (part.events.empty? || part.events.first.first.zero?) }

          private

          def tunes = @tunes.empty? ? [[-1, []]] : @tunes

          # Each part's voice, as CompactSongs#encode_song numbers its channel, and its first frame's event.
          def parts_of(song)
            squares = 0
            song.voices.map do |part|
              channel = case IR::Tunes.part_kind(part)
                        when :square then squares += 1
                        when :wave then Reference::Player::WAVE_CHANNEL
                        else Reference::Player::NOISE_CHANNEL
                        end
              events = part.events.to_h { |event| [event.first, event[1].to_i.positive? ? :note : :rest] }
              last = events.keys.max
              Part.new(voice: channel - 1, first: events[0], events: events, stop: (last + 1 if last&.positive?))
            end
          end

          def stepping_event?(part, event) = !IR::Tunes.said_vibrato(part, event).nil? || IR::Tunes.said_duty(part, event)&.steps?

          def groups = @groups ||= @effects.reject { |effect| effect.group.zero? }.group_by(&:group)

          # The asking wake (### The worst case, above), the song at +tune_place+ with +tune_parts+:
          # the turns and the deciding, then the walk.
          def asking_with(tune_place, tune_parts)
            words = (@effects.size + 7) / 8
            chained_words = groups.values.flatten.map { |effect| @effects.index(effect) / 8 }.uniq.size
            at = MARK + (TURN * words) + DECIDE + (DECIDE_WORD * words) + (DECIDE_CHAINED * chained_words) +
                 (groups.size * (DECIDE_RUNNING + DECIDE_GROUPED))
            Walk.new(self, at, later: false).through(@effects, tune_place, tune_parts)
          end

          # The dearest wake after it, frame by frame: each effect sounding or ending, the song's every
          # part keying on.
          def later_with(tune_place, tune_parts)
            asking = Walk.new(self, 0, later: false).tap { |walk| walk.through(@effects, tune_place, tune_parts) }
            heard = asking.heard
            holders = asking.holders
            frames = (1..[@effects.map(&:total).max || 1, 1].max)
            walks = frames.map { |frame| Walk.new(self, MARK + DECIDE, later: frame, heard: heard, holders: holders).through(@effects, tune_place, tune_parts) }
            Reckoned.new(wake: walks.map(&:wake).max, key_on: walks.map(&:key_on).max)
          end

          public

          # One effect's cycles in the asking wake, its events aside, and in a later wake, where
          # +heard+ is whether its first frame could take a voice.
          def start_cycles(effect) = START + (effect.quiet ? 0 : START_FULL)

          # ...at +frame+ after its start.
          def later_cycles(effect, heard, frame)
            return 0 if frame > effect.total
            return (effect.quiet ? QUIET_END : 0) + (heard || !effect.quiet ? CUT : 0) if frame == effect.total
            return RUN_IDLE if effect.quiet

            due = effect.parts.count { |part| part.events.key?(frame) }
            return RUN_IDLE if due.zero? && effect.parts.none? { |part| part.stop == frame }

            RUN_BASE + (effect.parts.size * RUN_COPY) + (due * EVENT_HEARD)
          end

          # Whether +effect+ keys a note on at +frame+ after its start.
          def keys_on?(effect, frame) = frame < effect.total && effect.parts.any? { |part| part.events[frame] == :note }

          # A walk through the effects in rank order from +at+ cycles, the song before the first that
          # does not outrank it, noting the latest key-on.
          #
          # A first-frame note of an effect of no group takes its voice where it is walked. A group
          # starts one member, somewhere between its highest-ranked and its lowest-ranked; it is
          # costed as its dearest member at the first, and its key-ons and voices taken at the last.
          # Of the notes that are sure to take a voice once walked, the first walked is heard and the
          # rest lose to it, so a voice's hearing is counted once among them (+counted+).
          class Walk
            # Whether each effect's first frame could take a voice, and which effect's part holds each
            # voice it took, by the voice.
            attr_reader :heard, :holders

            def initialize(cost, at, later:, heard: {}, holders: {})
              @cost = cost
              @at = at
              @later = later
              @heard_before = heard
              @holders_before = holders
              @holders = {}
              @heard = {}
              @held = {}
              @counted = {}
              @latest = 0
            end

            def through(effects, tune_place, tune_parts)
              @tune_place = tune_place
              groups = effects.reject { |effect| effect.group.zero? }.group_by(&:group)
              song_done = false
              effects.each do |effect|
                if !song_done && effect.place <= tune_place
                  song(tune_parts)
                  song_done = true
                end
                @at += @later ? EffectWakeCost::WALK_IDLE : EffectWakeCost::WALK
                members = groups[effect.group]&.then { |all| all.select { |member| member.priority == all.map(&:priority).max } }
                if members.nil?
                  plain(effect)
                else
                  group_cost(members, groups.fetch(effect.group)) if members.max_by(&:place).equal?(effect)
                  group_taken(members) if members.min_by(&:place).equal?(effect)
                end
              end
              song(tune_parts) unless song_done
              @at += EffectWakeCost::STEPS if @cost.steps?
              Reckoned.new(wake: @at, key_on: @latest)
            end

            private

            def plain(effect)
              if @later
                cycles = @cost.later_cycles(effect, @heard_before[effect], @later)
                key_on(cycles) if @cost.keys_on?(effect, @later)
                @at += cycles + (@heard_before[effect] && @later == effect.total ? release([effect]) : 0)
                return
              end
              @at += @cost.start_cycles(effect)
              effect.parts.each do |part|
                if part.first.nil? || @held[part.voice]
                  @at += EffectWakeCost::EVENT_LOST
                  next
                end
                key_on(EffectWakeCost::KEY_ON_IN) if part.first == :note
                @heard[effect] = true
                @holders[part.voice] ||= [effect, part] if part.first == :note
                @at += part.first == :note && @counted[part.voice] ? EffectWakeCost::EVENT_LOST : EffectWakeCost::EVENT_HEARD
                @held[part.voice] = @counted[part.voice] = true if part.first == :note
              end
            end

            # A group at its highest-ranked member: its dearest member's cycles, and in the asking wake
            # the one sounding cut off, and its events.
            def group_cost(members, all)
              if @later
                ending = all.any? { |member| member.total == @later }
                @at += all.map { |member| @cost.later_cycles(member, true, @later) }.max + (ending ? release(all) : 0)
                return
              end
              @at += members.map { |member| @cost.start_cycles(member) }.max + EffectWakeCost::CUT + release(all)
              voices(members).each do |voice, sure|
                if @held[voice] || (sure && @counted[voice])
                  @at += EffectWakeCost::EVENT_LOST
                else
                  @at += EffectWakeCost::EVENT_HEARD
                  @counted[voice] = true if sure
                end
              end
              members.each { |member| @heard[member] = true }
            end

            # A group at its lowest-ranked member: its key-ons as late as they can come, and the voices
            # sure to be taken by whichever member started.
            def group_taken(members)
              voices(members).each do |voice, sure|
                next if @held[voice] && !@later
                next if @later && members.none? { |member| @cost.keys_on?(member, @later) }

                key_on(@later ? EffectWakeCost::RUN_BASE + EffectWakeCost::KEY_ON_IN : EffectWakeCost::KEY_ON_IN)
                next unless sure && !@later

                @held[voice] = true
                # One member asked at its group's highest priority is the one that starts.
                @holders[voice] ||= [members.first, members.first.parts.find { |part| part.voice == voice }] if members.one?
              end
            end

            # Each voice a group's members play on, and whether every member starts with a note there.
            def voices(members)
              members.flat_map { |member| member.parts.map(&:voice) }.uniq.to_h do |voice|
                [voice, members.all? { |member| member.parts.any? { |part| part.voice == voice && part.first == :note } }]
              end
            end

            # The song's frame: each part heard unless its voice is taken.
            def song(parts)
              @at += EffectWakeCost::SONG
              parts.each do |part|
                if @later ? held_later?(part.voice) : @held[part.voice]
                  @at += EffectWakeCost::SONG_PART_LOST
                else
                  key_on(EffectWakeCost::SONG_KEY_ON_IN)
                  @at += EffectWakeCost::SONG_PART
                end
              end
            end

            # Whether, in a later wake, +voice+ is still held by the effect that took it in the asking
            # wake, which outranks the tune: still sounding, and its part not rested since
            # (Reference::Player#claim_channel, a rest giving the voice back).
            def held_later?(voice)
              effect, part = @holders_before[voice]
              return false unless effect && effect.place > @tune_place && @later < effect.total

              part.events.none? { |frame, kind| kind == :rest && frame <= @later }
            end

            def key_on(into) = @latest = [@latest, @at + into].max

            # Each voice +members+ play on let go of, the first time a wake lets go of it.
            def release(members)
              voices = members.flat_map { |member| member.parts.map(&:voice) }.uniq - (@released ||= [])
              @released.concat(voices)
              voices.size * EffectWakeCost::RELEASE
            end
          end

          # Whether any note wobbles or steps its shapes, stepped at the end of every wake.
          def steps? = @steps
        end
      end
    end
  end
end
