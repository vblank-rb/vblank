# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # A game's songs and sound effects as the program on the sound unit reads them (Runtime::
        # SoundProgram): every declared song (IR::Tunes.declared_songs), in a few bytes a note, laid
        # out to be sent into the sound unit's memory with its recordings. The console's own sound
        # drivers kept their music in the sound unit's 64K the same way, since the SPC700 cannot see
        # the cartridge (fullsnes, "SNES APU Memory"; the SNESdev wiki, "Audio drivers").
        #
        # ### The layout
        #
        # From the address it is laid out at:
        #
        #   [song count]
        #   [each song's part table address, two bytes], in declared order
        #   the pitch table: [pitch low, pitch high, source] a row, each sound once
        #   each song's part table: [part count], then a row a part: [stream address, two bytes][channel]
        #   each part's stream
        #   in a game that sets the music volume, each loudness table, once each
        #   in a game whose notes wobble, the wobble table: WOBBLE_BYTES a row of the pitch table
        #   in a game whose notes step their shapes, the shape table: SHAPE_BYTES a row
        #   in a game with sound effects, each effect's start block (### Starts, below), in rank order
        #   in a game with sound effects, each effect's record (EffectPlan), noughts the program keeps
        #   the effect's state in
        #
        # In a game that sets the music volume, a part's row goes on: [the volume its wave or noise
        # notes are written at][its loudness table's address, two bytes]. A loudness table is sixteen
        # bytes, what a note at each volume from 0 to 15 writes (#loudness_table): a square or noise
        # part's volume registers, or the wave part's source, its waveform recorded at that loudness.
        #
        # A stream starts with how many frames to wait before its first event. Then each event is one
        # of these, and the wait after it:
        #
        #   [row]            a note: the pitch table's row, below ROW_LIMIT
        #   [LONG_ROW][row - ROW_LIMIT]  a note on a row past it
        #   [REST]           a rest
        #   [VOLUME][level]  before an event whose volume register level differs from the one before
        #   [PAN][left][right] before an event whose two sides differ from the ones before
        #   [ENVELOPE][ADSR2]  before a noise part's first event, the fade every hit of it takes
        #
        # A noise part's row is the S-DSP's noise generator where its pitch's high byte has
        # GENERATOR_ROW set: its low byte is then the generator's clock, FLG's low five bits (DSPWrites,
        # "Noise"), and the pitch registers read the looping recording beside it at $1000. Any other
        # noise row is a metallic rattle, its recording read at that pitch.
        #
        # and a wait is [frames], or [LONG_WAIT][frames low][frames high] for one of LONG_WAIT or more.
        # After an event's wait can come [LOOP][address, two bytes], the way back to the part's events
        # of every time round, or [STOP], a part with nothing more to play.
        #
        # ### Wobbles
        #
        # A note's vibrato (IR::Tunes.said_vibrato) is kept with its row: a row is a pitch, a source
        # and the vibrato together, so the program finds a note's wobble where it finds its pitch. A
        # row's wobble is [raised pitch, two bytes][lowered pitch, two bytes][after][speed][above]
        # [below, with WOBBLE_MOVES and WOBBLE_CARRIES], the voice's pitch registers at the steps
        # above and below the note's pitch (DSPWrites.wobble), and the vibrato's frames and steps
        # (Audio::Vibrato). A row whose note holds still is noughts.
        #
        # A square note's shape (IR::Tunes.said_duty) is kept with its row the same way. Where it
        # steps (Audio::Duty#steps?), the row's shape is [the source of each of its four frames]
        # [the shape's number of each, the first with SHAPE_STEPS], what DSPWrites.shape writes and
        # what the log names; noughts where it holds one shape.
        #
        # ### Starts
        #
        # Every sound effect starts from its first frame, so what that frame does to each of its
        # parts is known when the game is built, and is laid out once (#start_bytes): the part as its
        # record holds it after the frame (SoundProgram::EFFECT_PART_BYTES: where its stream reads
        # next, its wait, its level, its voice, whether it has stopped, its noise fade), then, a
        # part at a time, the frame's event: [kind][row, two bytes][level][voice][noise fade], the
        # kind nought for none, SoundProgram::START_REST or START_NOTE. The program's start plays
        # those events and copies the parts into the record only when a later frame reads them, so
        # starting an effect walks none of its stream.
        #
        # The frames after the first on which no part has an event due are known too (#idle_after_start),
        # and the program only counts them. So the parts are laid out as they are after those frames, each
        # wait counted down by them, ready for the frame that reads them.
        #
          # ### Times
        #
        # The waits are the interpreter's frames (Reference::Player#play_song_frame): an event plays on
        # the frame its offset names, and at the song's end the next frame is its loop frame, where
        # every part reads its events of every time round (IR::Tunes.loop_passes). So the wait from a
        # part's last event to its first of the time round folds in the frames from the end back to
        # the loop.
        class CompactSongs
          ROW_LIMIT = 0xE0
          REST = 0xE0
          VOLUME = 0xE1
          PAN = 0xE2
          LOOP = 0xE3
          STOP = 0xE4
          LONG_ROW = 0xE5
          ENVELOPE = 0xE6
          LONG_WAIT = 0xFF

          # The most rows the pitch table holds, a byte of LONG_ROW's past ROW_LIMIT.
          MOST_ROWS = ROW_LIMIT + 0x100

          # A noise row's pitch with this set is the generator's (above PITCH_TOP, so never a pitch).
          GENERATOR_ROW = 0x8000

          # What one event plays: the pitch register and the source number (one row of the pitch
          # table, with the +frequency+ the interpreter's log names the note by), the volume register's
          # level, and the two sides' levels where they differ; no pitch for a rest. +sides+ is nil for
          # both at +level+. A rest's level is the volume its part logs it at, which the sound unit's
          # program keeps for its log (Runtime::SoundProgram) and writes nowhere. +envelope+ is a noise
          # part's ADSR2, nil for any other.
          #
          # +vibrato+ is the note's vibrato as said (nil for none), +wobble+ its pitch registers
          # [raised, lowered] where it moves, and +duty+ a square note's shape as said. The row carries
          # them where it said either.
          EventSound = Data.define(:pitch, :source, :level, :sides, :frequency, :envelope, :vibrato, :wobble, :duty) do
            def initialize(pitch:, source:, level:, sides: nil, frequency: nil, envelope: nil, vibrato: nil, wobble: nil, duty: nil) = super
            def row = vibrato || duty ? [pitch, source, frequency, vibrato, wobble, duty] : [pitch, source, frequency]
          end

          # A row's wobble's bytes, and the flags its last byte keeps beside the steps below.
          WOBBLE_BYTES = 8
          WOBBLE_MOVES = 0x80
          WOBBLE_CARRIES = 0x40

          # A row's shape's bytes, and the flag its first shape's number keeps.
          SHAPE_BYTES = 8
          SHAPE_STEPS = 0x80

          # A rest with no level of its own.
          RESTING = EventSound.new(pitch: nil, source: nil, level: nil)

          # One part's stream, the song's +channel+ (Reference::Player#console_channel) for it, and in a
          # game that sets the music volume the volume its wave or noise notes are written at and its
          # loudness table's number (+own_volume+, +table+).
          Part = Data.define(:channel, :stream, :loop_at, :own_volume, :table) do
            def initialize(channel:, stream:, loop_at:, own_volume: nil, table: nil) = super
          end

          # A sound effect's part as #encode_part reads a song's (IR::Tunes.loop_passes): its events
          # once, and nothing every time round.
          EffectPass = Data.define(:first, :again)

          # A part's row in its song's part table: without the music volume, and with it.
          PART_ROW_BYTES = 3
          LEVEL_PART_ROW_BYTES = 6

          # What a loudness table holds: a note at each volume from nought to this.
          LOUDNESS_STEPS = 16

          # The volume register's level and the two sides' levels a stream last set, each :unknown at
          # the way back, which the part's last event reaches too.
          LastSet = Data.define(:level, :sides, :envelope)

          # +songs+ are song nodes in the order the player numbers them. +sound_of+ is handed a part and
          # an event of it, and gives the event's EventSound: by default #part_sound's, with +waves+ the
          # game's wave voice's waveforms in the order its build recorded them (DSPWrites::Voicing).
          # +follows_level+ for a game that sets the music volume, whose parts' rows carry their
          # loudness tables.
          # +effect_lists+ are the game's sound_effect_list nodes, which #effects lays out.
          def initialize(songs, waves: [], follows_level: false, effect_lists: [], &sound_of)
            @songs = songs
            @waves = waves
            @follows_level = follows_level
            @sound_of = sound_of || ->(part, event) { CompactSongs.part_sound(part, event, waves) }
            @rows = {}
            @tables = {}
            effect_names = effect_lists.flat_map(&:effects)
            @parts = songs.map { |song| encode_song(song, effect: effect_names.include?(song.name)) }
            @effects = EffectPlan.new(songs, effect_lists, channels_of: ->(number) { channels(number) },
                                                           quiet_of: ->(number) { quiet_after_start?(number) },
                                                           idle_of: ->(number) { idle_after_start(number) })
          end

          # Whether the parts' rows carry loudness tables, for a game that sets the music volume.
          def follows_level? = @follows_level

          # Where the sound unit's program keeps each sound effect, and what it knows of each (EffectPlan).
          attr_reader :effects

          # The songs of +program+, in the order IR::Tunes.declared_songs numbers them.
          def self.of(program, waves: [], &)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            new(IR::Tunes.declared_songs(program), waves: waves, follows_level: SNES::Music.follows_level?(program),
                                                   effect_lists: lists, &)
          end

          # What a note of +part+ (of +kind+) at each volume from 0 to 15 writes, as the music volume
          # reaches it (DSPWrites.loudness_at): a square or noise part's volume registers, the noise
          # generator's scaled for its swing; the wave part's source, its waveform at that volume.
          def self.loudness_table(part, kind, waves)
            (0...LOUDNESS_STEPS).map do |volume|
              level = volume * DSPWrites::VOLUME_STEP
              case kind
              when :square then level
              when :noise then part.metallic ? level : (level * DSPWrites::HISS_SCALE).round
              when :wave
                steps = DSPWrites.wave_steps({ shape: part.wave, volume: volume })
                index = waves.index(steps) or raise ArgumentError, "the waveform #{steps.inspect} was not recorded for this game"
                Samples::FIRST_WAVE + index
              else raise ArgumentError, "a part of kind #{kind.inspect} has no loudness table"
              end
            end
          end

          # An event of a square, wave or noise part as its voice plays it.
          def self.part_sound(part, event, waves)
            case IR::Tunes.part_kind(part)
            when :square then square_sound(part, event)
            when :wave then wave_sound(part, event, waves)
            when :noise then noise_sound(part, event)
            else raise ArgumentError, "a part of kind #{IR::Tunes.part_kind(part).inspect} is not played from the sound unit's program"
            end
          end

          # A wave note as DSPWrites.wave plays it: the part's waveform at the part's volume, its
          # recording read on the long wave length, and the voice at the loudness of a beep at 15,
          # since the waveform holds the loudness.
          def self.wave_sound(part, event, waves)
            frequency = event[1]
            level = VBlank::Audio::Sound::WAVE_STEP_MAX * DSPWrites::VOLUME_STEP
            return EventSound.new(pitch: nil, source: nil, level: level) unless frequency.positive?

            steps = DSPWrites.wave_steps({ shape: IR::Tunes.said_wave(part, event), volume: part.volume })
            index = waves.index(steps) or raise ArgumentError, "the waveform #{steps.inspect} was not recorded for this game"
            EventSound.new(pitch: DSPWrites.pitch_for(frequency, Samples::LONG_WAVE), source: Samples::FIRST_WAVE + index,
                           level: level, frequency: frequency, **wobble_of(part, event, Reference::Player::WAVE_CHANNEL))
          end

          # A noise hit as DSPWrites.noise plays it: the generator at the clock nearest the note's (a
          # GENERATOR_ROW pitch), or the metallic recording read at that clock; the volume registers
          # scaled for the generator's swing; the fade of the part's decay.
          def self.noise_sound(part, event)
            frequency = event[1]
            metallic = IR::Tunes.said_metallic(part, event)
            level = part.volume * DSPWrites::VOLUME_STEP
            level = (level * DSPWrites::HISS_SCALE).round unless metallic
            envelope = DSPWrites::SUSTAIN_AT_TOP | DSPWrites.fade_rate(part.volume, part.decay)
            return EventSound.new(pitch: nil, source: nil, level: level, envelope: envelope) unless frequency.positive?

            clock = DSPWrites.noise_clock(frequency)
            if metallic
              pitch = (clock * DSPWrites::PITCH_ONE / DSPWrites::DSP_RATE.to_f).round.clamp(1, DSPWrites::PITCH_TOP)
              return EventSound.new(pitch: pitch, source: Samples::METALLIC, level: level, frequency: frequency, envelope: envelope)
            end

            EventSound.new(pitch: GENERATOR_ROW | DSPWrites.noise_rate(clock), source: Samples.source(:half, Samples::LONG_WAVE),
                           level: level, frequency: frequency, envelope: envelope)
          end

          # The channel each part of song +number+ (from 1) plays on, in the song's order.
          def channels(number) = @parts.fetch(number - 1).map(&:channel)

          # A square note as the voice plays it (DSPWrites.song_note): the recording of the part's width
          # on the wave length the pitch needs, and eight steps of the volume register a step of the
          # note's volume. A rest keeps its volume for the log.
          def self.square_sound(part, event)
            frequency = event[1]
            level = (event[3] || part.volume) * DSPWrites::VOLUME_STEP
            return EventSound.new(pitch: nil, source: nil, level: level) unless frequency.positive?

            wave = DSPWrites.wave_for(frequency)
            duty = IR::Tunes.said_duty(part, event)
            EventSound.new(pitch: DSPWrites.pitch_for(frequency, wave), source: Samples.source(duty&.at(0) || part.duty, wave),
                           level: level, frequency: frequency, duty: duty, **wobble_of(part, event, 1))
          end

          # A note's vibrato and, where it moves, its voice's pitch registers at its steps above and
          # below (DSPWrites.wobble, the same on either square voice), for EventSound.
          def self.wobble_of(part, event, channel)
            vibrato = IR::Tunes.said_vibrato(part, event) or return {}
            return { vibrato: vibrato } unless vibrato.moves?

            pitch = ->(steps) { DSPWrites.wobble(channel, event[1], steps).map(&:last).then { |low, high| low | (high << 8) } }
            { vibrato: vibrato, wobble: [pitch.call(vibrato.above), pitch.call(-vibrato.below)] }
          end

          # Whether any note wobbles, so the wobble table is laid out.
          def wobbles? = @rows.keys.any? { |row| row[4] }

          # The wobble table's bytes (### Wobbles, above).
          def wobble_bytes
            return [] unless wobbles?

            @rows.keys.flat_map do |row|
              vibrato, (raised, lowered) = row[3], row[4]
              next Array.new(WOBBLE_BYTES, 0) unless raised

              flags = WOBBLE_MOVES | (vibrato.carries ? WOBBLE_CARRIES : 0)
              [raised & 0xFF, raised >> 8, lowered & 0xFF, lowered >> 8, vibrato.after, vibrato.speed, vibrato.above,
               flags | vibrato.below]
            end
          end

          # Where the wobble table is, laid out from +origin+: just before the shape table.
          def wobbles_at(origin) = shapes_at(origin) - wobble_bytes.size

          # Whether any note steps its shapes, so the shape table is laid out.
          def shapes? = @rows.keys.any? { |row| row[5]&.steps? }

          # The shape table's bytes (### Wobbles, above).
          def shape_bytes
            return [] unless shapes?

            @rows.keys.flat_map do |row|
              duty = row[5]
              next Array.new(SHAPE_BYTES, 0) unless duty&.steps?

              wave = DSPWrites.wave_for(row[2])
              frames = (0...VBlank::Audio::Duty::FRAMES).map { |frame| duty.at(frame) }
              numbers = frames.map { |shape| VBlank::Audio::Duty::NUMBERS.fetch(shape) }
              numbers[0] |= SHAPE_STEPS
              frames.map { |shape| Samples.source(shape, wave) } + numbers
            end
          end

          # Where the shape table is, laid out from +origin+: just before the effects' start blocks.
          def shapes_at(origin) = starts_at(origin) - shape_bytes.size

          # Where the effects' start blocks are, laid out from +origin+ (### Starts, above), one after
          # another in rank order (EffectPlan#effects), each CompactSongs.start_part_bytes a part.
          def starts_at(origin) = store_at(origin) - start_size

          # A start block's bytes for each part: its record's and its event's.
          def self.start_part_bytes = Runtime::SoundProgram::EFFECT_PART_BYTES + Runtime::SoundProgram::START_EVENT_BYTES

          # The pitch table's rows, in the order their numbers name them.
          def rows = @rows.keys

          # The bytes laid out from +origin+ in the sound unit's memory.
          def bytes_at(origin)
            table_at = origin + 1 + (@songs.size * 2)
            parts_at = table_at + (@rows.size * 3)
            part_tables = []
            streams_at = parts_at + @parts.sum { |parts| 1 + (parts.size * part_row_bytes) }
            tables_at = streams_at + @parts.sum { |parts| parts.sum { |part| part.stream.size } }
            streams = []
            @parts.each do |parts|
              part_tables << parts.size
              parts.each do |part|
                at = streams_at + streams.size
                part_tables.push(at & 0xFF, at >> 8, part.channel)
                if @follows_level
                  loudness_at = tables_at + (part.table * LOUDNESS_STEPS)
                  part_tables.push(part.own_volume, loudness_at & 0xFF, loudness_at >> 8)
                end
                streams.concat(placed_stream(part, at))
              end
            end
            heads = []
            at = parts_at
            @parts.each do |parts|
              heads.push(at & 0xFF, at >> 8)
              at += 1 + (parts.size * part_row_bytes)
            end
            rows = @rows.keys.flat_map { |pitch, source, _| [pitch & 0xFF, pitch >> 8, source] }
            store = Array.new(@effects.store_bytes, 0)
            starts = start_bytes(streams_at)
            [@songs.size, *heads, *rows, *part_tables, *streams, *@tables.keys.flatten, *wobble_bytes, *shape_bytes, *starts, *store].tap do |laid|
              next if origin + laid.size <= 0x10000

              raise ArgumentError, "the songs run past the end of the sound unit's memory"
            end
          end

          # Where the pitch table is, laid out from +origin+.
          def rows_at(origin) = origin + 1 + (@songs.size * 2)

          # How many bytes the songs take, wherever they are laid out.
          def size
            1 + (@songs.size * 2) + (@rows.size * 3) + @parts.sum { |parts| 1 + parts.sum { |part| part_row_bytes + part.stream.size } } +
              (@tables.size * LOUDNESS_STEPS) + wobble_bytes.size + shape_bytes.size + start_size + @effects.store_bytes
          end

          # Where the effects' records are, laid out from +origin+: last.
          def store_at(origin) = origin + size - @effects.store_bytes

          private

          # Whether song number +number+, an effect, has nothing left to walk after its first frame:
          # every part stopped there (### Starts, above). Such an effect only waits out its frames.
          def quiet_after_start?(number)
            @parts.fetch(number - 1).all? { |part| part_start(part, 0).first[Runtime::SoundProgram::STOPPED_PART] == 1 }
          end

          # The frames after song number +number+'s first, an effect's, on which none of its parts has an
          # event due (### Starts, above), up to its last frame: the least wait of a part its first frame
          # leaves going.
          def idle_after_start(number)
            program = Runtime::SoundProgram
            last = [@songs.fetch(number - 1).total_frames - 1, 0].max
            waits = @parts.fetch(number - 1).filter_map do |part|
              record = part_start(part, 0).first
              record[program::LEFT] | (record[program::LEFT + 1] << 8) if record[program::STOPPED_PART].zero?
            end
            [waits.min || last, last].min
          end

          # A part's +record+ bytes (#part_start) after +frames+ more frames on which it has no event due.
          def idled(record, frames)
            program = Runtime::SoundProgram
            return record unless record[program::STOPPED_PART].zero?

            left = (record[program::LEFT] | (record[program::LEFT + 1] << 8)) - frames
            record.dup.tap { |bytes| bytes[program::LEFT, 2] = [left & 0xFF, left >> 8] }
          end

          def start_size = @effects.effects.sum { |effect| effect.channels.size * CompactSongs.start_part_bytes }


          # The start blocks (### Starts, above), every stream laid out from +streams_at+ in the order
          # #bytes_at lays them.
          def start_bytes(streams_at)
            at = streams_at
            placed = @parts.map { |parts| parts.map { |part| at.tap { at += part.stream.size } } }
            @effects.effects.flat_map do |effect|
              parts = @parts.fetch(effect.song_number - 1)
              starts = parts.zip(placed.fetch(effect.song_number - 1)).map { |part, stream_at| part_start(part, stream_at) }
              starts.flat_map(&:last) + starts.flat_map { |record, _| idled(record, effect.idle) }
            end
          end

          # A part's first frame as SoundProgram's player_part plays it, from its stream at +stream_at+:
          # its record's bytes after the frame, and the frame's event (### Starts, above).
          def part_start(part, stream_at)
            stream = placed_stream(part, stream_at)
            read_at = 0
            read = -> { stream.fetch(read_at).tap { read_at += 1 } }
            wait = -> { read.call.then { |byte| byte == LONG_WAIT ? read.call | (read.call << 8) : byte } }
            left = wait.call
            level = envelope = row = kind = stopped = 0
            if left.zero?
              loop do
                case (byte = read.call)
                when VOLUME then level = read.call
                when ENVELOPE then envelope = read.call
                when PAN then 2.times { read.call }
                when STOP then break stopped = 1
                when REST then break kind = Runtime::SoundProgram::START_REST
                when LOOP then raise ArgumentError, "a sound effect's part loops before its first event"
                else
                  row = byte == LONG_ROW ? read.call + ROW_LIMIT : byte
                  break kind = Runtime::SoundProgram::START_NOTE
                end
              end
              left = wait.call - 1 if stopped.zero?
              # A part whose next event is its stop does nothing more but stop, which nothing hears:
              # it is stopped from here, so no later frame walks it.
              left, stopped = 0, 1 if stopped.zero? && stream[read_at] == STOP
            else
              left -= 1
            end
            reads = stream_at + read_at
            voice = part.channel - 1
            [[reads & 0xFF, reads >> 8, left & 0xFF, left >> 8, level, voice, stopped, envelope],
             [kind, voice, row & 0xFF, row >> 8, level, envelope]]
          end

          def part_row_bytes = @follows_level ? LEVEL_PART_ROW_BYTES : PART_ROW_BYTES

          # Every part of +song+ (a Part each), with the channel the interpreter's player names it by.
          #
          # A sound effect's parts are their events as written, played once from the effect's first
          # frame (Reference::Player#play_effect_frame), with no time round.
          def encode_song(song, effect: false)
            squares = 0
            passes = effect ? song.voices.map { |part| EffectPass.new(first: part.events, again: []) } : IR::Tunes.loop_passes(song)
            song.voices.zip(passes).map do |part, pass|
              channel = case IR::Tunes.part_kind(part)
                        when :square then squares += 1
                        when :wave then Reference::Player::WAVE_CHANNEL
                        when :noise then Reference::Player::NOISE_CHANNEL
                        else 0
                        end
              encode_part(part, pass, song, channel)
            end
          end

          # A part's events on its own timeline: those of the first time through at their offsets, then
          # those of every time round from the song's end, a time round apart.
          def encode_part(part, pass, song, channel)
            total = song.total_frames
            from = IR::Tunes.loop_frame(song)
            round = total - from
            first = pass.first.map { |event| [event.first, event] }
            again = IR::Tunes.plays_once?(song) ? [] : pass.again
            tail = first.size - again.size
            # Every time round is the first time's last events, as it is unless a note is held across
            # the loop frame: the way back goes to the first of them, and they are written once.
            back_to = tail if tail >= 0 && !again.empty? && first.drop(tail).map(&:last) == again
            back_to ||= first.size unless again.empty?
            timeline = first + (back_to == first.size ? again.map { |event| [total + event.first - from, event] } : [])
            loop_time = (timeline[back_to].first + round if back_to)
            sides = timeline.any? { |_, event| @sound_of.call(part, event).sides }
            bytes = []
            last = LastSet.new(level: nil, sides: nil, envelope: nil)
            loop_at = nil
            bytes.concat(wait(timeline.empty? ? 0 : timeline.first.first))
            timeline.each_with_index do |(time, event), index|
              if index == back_to
                loop_at = bytes.size
                last = last.with(level: :unknown, sides: (:unknown if sides))
              end
              written, last = event_bytes(part, event, last)
              bytes.concat(written)
              following = timeline[index + 1]
              if following
                bytes.concat(wait(following.first - time))
              elsif back_to.nil?
                bytes.push(1, STOP)
              else
                bytes.concat(wait(loop_time - time))
                bytes.push(LOOP, 0, 0) # the way back, placed with the stream (#placed_stream)
              end
            end
            bytes.push(STOP) if timeline.empty?
            Part.new(channel: channel, stream: bytes, loop_at: loop_at, **part_loudness(part))
          end

          # A part's own volume and loudness table's number, where the game sets the music volume.
          def part_loudness(part)
            return {} unless @follows_level

            kind = IR::Tunes.part_kind(part)
            table = CompactSongs.loudness_table(part, kind, @waves)
            { own_volume: kind == :square ? 0 : part.volume, table: @tables[table] ||= @tables.size }
          end

          # An event's bytes, and the LastSet after it.
          def event_bytes(part, event, last)
            sound = @sound_of.call(part, event)
            bytes = []
            if sound.envelope && sound.envelope != last.envelope
              bytes.push(ENVELOPE, sound.envelope)
              last = last.with(envelope: sound.envelope)
            end
            if sound.level && sound.level != last.level
              bytes.push(VOLUME, sound.level)
              last = last.with(level: sound.level)
            end
            if sound.pitch && sound.sides != last.sides
              bytes.push(PAN, *(sound.sides || [sound.level, sound.level]))
              last = last.with(sides: sound.sides)
            end
            return [bytes << REST, last] unless sound.pitch

            row = @rows[sound.row] ||= @rows.size
            raise ArgumentError, "more than #{MOST_ROWS} pitches" if row >= MOST_ROWS

            [bytes.concat(row < ROW_LIMIT ? [row] : [LONG_ROW, row - ROW_LIMIT]), last]
          end

          def wait(frames)
            raise ArgumentError, "a wait of #{frames} frames" if frames.negative? || frames > 0xFFFF

            frames < LONG_WAIT ? [frames] : [LONG_WAIT, frames & 0xFF, frames >> 8]
          end

          # +part+'s stream at +at+, its way back filled in.
          def placed_stream(part, at)
            return part.stream unless part.loop_at

            back = at + part.loop_at
            part.stream.dup.tap { |bytes| bytes[-2, 2] = [back & 0xFF, back >> 8] }
          end
        end
      end
    end
  end
end
