# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class PS1
        # What a game's sound memory holds: the loops its voices play, each made while building, encoded
        # (ADPCM), placed from the first free byte of the chip's sound memory, and copied there as the
        # program starts (Runtime::Sound#emit_upload).
        #
        # The PlayStation's sound chip has no square voice, no voice of 32 steps and no noise a game can
        # pitch: its 24 voices each read a sound out of sound memory. So every sound VBlank names is a
        # short recording looped for ever, and the voice's pitch register sets how fast it is read:
        #
        # - A square is one wave of 56 samples, high for so many eighths of it (7 samples an eighth) and
        #   low for the rest, one loop for each width (`duty:`). Read at 56 samples a wave, a voice plays
        #   it at the note's pitch.
        # - A waveform is its 32 steps, seven times over: 224 samples, a whole number of blocks of 28.
        # - NOISE is the Advance's noise voice's row of bits, one sample a step, recorded: its 15-bit hiss
        #   (the 32760 steps that fill whole blocks, of its 32767 before it comes round) and its 7-bit
        #   rattle (127 steps, 28 times over). The chip does have a noise of its own (NON, 1F801D94h), but
        #   that noise steps at one rate for every voice, set in SPUCNT, from a ladder whose top is 44100
        #   steps a second (Beetle PSX, spu.c SPU_RunNoise), below the 131072 of a high hit; and it has no
        #   rattle. Read as a recording, the noise is the Advance's at any pitch, a voice's own.
        #
        # Every sample of those is a four-bit level at shift 0, so each comes back exactly (ADPCM).
        #
        # - A recording the game plays (`sample`, `play_sample`) is its own samples, encoded as near as the
        #   chip's filters bring them, once for each way it is played: once through, or round from where it
        #   holds (#recording_samples).
        #
        # ### Recordings that go with their level
        #
        # Where a game's recordings do not all fit, and its levels are read from the disc, some are
        # sent to sound memory as their level is read (#move_to_levels), as the console's games sent
        # a level's own sounds with the level. The loops that stay come first. The rest of the
        # chip's memory is the levels' room: each level's are written at its low end or at its high
        # end, over what an earlier level wrote there.
        class SoundMemory
          # What does not fit in the chip's sound memory.
          Full = Class.new(LoweringError)

          SQUARE_SAMPLES = 56
          WAVE_SAMPLES = Audio::Sound::WAVE_SAMPLES * 7
          SAMPLES_AN_EIGHTH = SQUARE_SAMPLES / 8

          # The widths of a square, as the eighths of each wave it is high (Audio::Sound::SQUARE_HIGH_EIGHTHS).
          SQUARE_EIGHTHS = Audio::Sound::SQUARE_HIGH_EIGHTHS.values.uniq.sort.freeze

          # The levels a loop is made of: a square's and the noise's high and low, the top and bottom four
          # bits hold at shift 0.
          HIGH = 0x7000
          LOW = -0x7000

          HISS_STEPS = 32_760
          RATTLE_STEPS = 127 * ADPCM::SAMPLES_A_BLOCK

          # One loop in sound memory: its name, where it starts, in the 8-byte steps a voice's start
          # register counts in, and its bytes.
          Loop = Data.define(:name, :start, :bytes)

          attr_reader :loops

          # The byte of sound memory a level's recordings are written from; nil where none goes with
          # a level.
          attr_reader :level_base

          # The loops +program+ plays: every square width, each waveform it or its songs name, and the noise
          # when it or a song makes any. A desktop, web or Ruby build that reads a song's notes or waves
          # from its start file hands what the program alone does not show: +waveforms+, the 32 steps of
          # each waveform it plays (the ones those notes name included), and +waves_from_file+, how many
          # waves it reads from the file, each given a loop of its own, made of the stand-in steps
          # (IR::StartFile.wave_stand_in) and written again from the file as the game starts
          # (rg_spu_fill_wave). A console's own build reads neither.
          def initialize(program, waveforms: [], waves_from_file: 0, encoded: {})
            @program = program
            @encoded = encoded # [a recording's samples, its read-back, its loop's start] -> its blocks
            @loops = {}
            @level_loops = {} # a level's entry -> the loops written as it is read
            @moved = {} # each of those loops' names
            @next_free = Console::PS1Hardware::SPU_FIRST_FREE
            @kept_as = {} # a recording's name and read-back -> the loop that holds its samples
            made(program).each { |name, samples| keep(name, ADPCM.encode(samples, loop: true)) }
            waveforms.each do |steps|
              keep([:wave, steps], ADPCM.encode(self.class.wave_samples(steps), loop: true)) unless @loops.key?([:wave, steps])
            end
            waves_from_file.times do |number|
              keep(self.class.wave_from_file(number), ADPCM.encode(self.class.wave_samples(StartFile.wave_stand_in), loop: true))
            end
            # Recordings alike are kept once. What sound memory keeps of a recording is its samples and where
            # it reads back to; the rate it was made at, the note it plays and its shape are the voice's pitch
            # and loudness, set for each play (Runtime::Recordings' row). So recordings declared under several
            # names with the same samples, as one instrument's recording shaped several ways is, read one
            # copy, each still under its own name.
            laid_out = self.class.laid_out_at_start(program)
            ways = recordings(program)
            ways.each do |(name, back), (samples, loop_from)|
              next if laid_out.key?(name)

              kept = [:recording, samples, back]
              keep(kept, encode(samples, back, loop_from)) unless @loops.key?(kept)
              @kept_as[self.class.recording(name, back)] = kept
            end
            laid_out.each_value { |node| keep_laid_out(node, ways) }
          end

          # A recording laid out as the game starts (a desktop, web or Ruby build's): one whose samples,
          # hold or length are read from the start file. Its samples, or how far back it reads, or both,
          # are not known while building, so neither is what its loops hold. It is given loops of its
          # own, never shared with a recording alike, and the runtime lays it out and encodes it there
          # as the game starts (rg_spu_fill_recording), the way this file does for one written in the
          # game. Each such recording, by its name. A console's own build reads no file. One in the Super
          # Nintendo chip's format is decoded from the file then, its length and hold with it.
          def self.laid_out_at_start(program)
            program.walk.select { |node| node.kind == :sample && laid_out_at_start?(node) }.to_h { |node| [node.name, node] }
          end

          def self.laid_out_at_start?(node) = !node.from_file.nil? || back_read_at_start?(node)

          # Whether how far back recording +node+ reads when it holds is known only as the game starts:
          # its hold or its length is in the start file, or it is decoded from there.
          def self.back_read_at_start?(node)
            settings = node.settings_from_file or return false

            !(settings.holds_from || settings.length || settings.brr).nil?
          end

          # Whether recording +node+ can come to hold from no sample as the game starts, when a note plays
          # it once through: its hold is in the start file, or what it is decoded from there.
          def self.hold_read_at_start?(node) = !(node.settings_from_file&.holds_from || node.settings_from_file&.brr).nil?

          # The name of the loop recording +name+ is laid out in as the game starts: +way+ :once, played
          # once through, or :held, played holding.
          def self.laid_out(name, way) = [:laid_out, name, way]

          # The most samples .recording_samples lays a recording of +length+ out as, over every way back.
          def self.most_held_samples(length)
            (1..length).map do |back|
              from = length - back
              aligned = from.ceildiv(ADPCM::SAMPLES_A_BLOCK) * ADPCM::SAMPLES_A_BLOCK
              times = ADPCM::SAMPLES_A_BLOCK / back.gcd(ADPCM::SAMPLES_A_BLOCK)
              aligned + (back * times <= MOST_LOOP_SAMPLES ? back * times : back + ((-back) % ADPCM::SAMPLES_A_BLOCK))
            end.max
          end

          # Where the loop recording +name+ is laid out in as the game starts, played +way+ (.laid_out),
          # begins, in 8-byte steps; nil for a recording not laid out then, or never played that way.
          def laid_out_start(name, way) = @loops[self.class.laid_out(name, way)]&.start

          # The name of recording +name+ played going +back+ samples at its end (nought for once through).
          def self.recording(name, back) = [:recording, name, back]

          # A loop must start on a block, and a recording holds from wherever it was told to, so the part it
          # holds over is laid out again from the next block on: the samples up to that block go on as the
          # recording does, and the part held over follows, turned to start where they leave off, and
          # written as many times over as makes a whole number of blocks — at most 28, past a size it is
          # written once and filled out to a block from its own start, which the ear does not tell from it.
          # The chip then plays the same samples the recording holds, in the same order, for ever.
          MOST_LOOP_SAMPLES = 0x1_0000

          def self.recording_samples(data, back)
            return [data, 0] unless back.positive?

            from = data.size - back
            held = data[from..]
            aligned = from.ceildiv(ADPCM::SAMPLES_A_BLOCK) * ADPCM::SAMPLES_A_BLOCK
            lead = Array.new(aligned - from) { |i| held[i % back] }
            turned = held.rotate((aligned - from) % back)
            times = ADPCM::SAMPLES_A_BLOCK / back.gcd(ADPCM::SAMPLES_A_BLOCK)
            body = if back * times <= MOST_LOOP_SAMPLES
                     turned * times
                   else
                     turned + Array.new((-back) % ADPCM::SAMPLES_A_BLOCK) { |i| turned[i % back] }
                   end
            [data[0...from] + lead + body, aligned]
          end

          # The bytes of every loop that stays, one after another, as they go into sound memory from
          # its first free byte.
          def bytes = @loops.values.map(&:bytes).join

          # Where in sound memory the loop +name+ starts, in 8-byte steps. Nought for one that goes
          # with a level: where it starts is written as the level is read (#level_start).
          def start_of(name)
            kept = @kept_as.fetch(name, name)
            return 0 if @moved.key?(kept)

            @loops.fetch(kept) { raise LoweringError, "no sound #{name.inspect} is in sound memory" }.start
          end

          # The bytes of each loop recording +name+ is kept as, staying in memory or going with a
          # level: what a voice that plays it can be set to read. None for one laid out as the game
          # starts.
          def recording_blocks(name)
            kept = @kept_as.filter_map { |(_, recording, _), loop_name| loop_name if recording == name }
            kept.map { |loop_name| (@loops[loop_name] || @level_loops.values.filter_map { _1[loop_name] }.first).bytes }
          end

          # The recordings played once through, each loop they are kept as with their names and its
          # bytes: [the loop's name, the recordings' names, bytes].
          def once_through_loops
            names = @kept_as.each_with_object({}) do |((_, name, back), kept), found|
              (found[kept] ||= []) << name if back.zero?
            end
            names.map { |kept, recordings| [kept, recordings, @loops.fetch(kept).bytes.bytesize] }
          end

          # The recordings the game plays looped, each by its name with the bytes it takes.
          def looped_recording_bytes
            looped = @program.walk.filter_map { |node| node.name if node.kind == :play_sample && node.loop }.to_set
            @kept_as.filter_map do |(_, name, back), kept|
              [name, @loops.fetch(kept).bytes.bytesize] if back.positive? && looped.include?(name)
            end
          end

          # The bytes of the levels' room where loops of +moved+ bytes go with their levels.
          def room_for_levels(moved) = Console::PS1Hardware::SPU_RAM_BYTES - @next_free + moved

          # Sends the loops of each level of +levels+ (entry -> the loops' names) with the level,
          # a copy in each that names it, and packs what stays. A level of +high+ ends where sound
          # memory ends, and any other starts where what stays ends.
          def move_to_levels(levels, high: [])
            # One level deep: a loop's name is itself an Array.
            @moved = levels.values.flat_map { |names| names }.to_h { |name| [name, true] }
            every = @loops
            @loops = {}
            @next_free = Console::PS1Hardware::SPU_FIRST_FREE
            every.each_value { |loop| keep(loop.name, loop.bytes) unless @moved.key?(loop.name) }
            @level_base = @next_free
            @level_loops = levels.to_h do |entry, names|
              at = high.include?(entry) ? high_start(names.sum { |name| every.fetch(name).bytes.bytesize }) : @level_base
              loops = names.to_h do |name|
                loop = Loop.new(name: name, start: at / 8, bytes: every.fetch(name).bytes)
                at += loop.bytes.bytesize
                [name, loop]
              end
              [entry, loops]
            end
          end

          # Where the level +entry+'s recordings are written, in 8-byte steps: [the first, the one
          # past the last].
          def level_span(entry)
            loops = @level_loops.fetch(entry).values
            [loops.first.start, loops.last.start + (loops.last.bytes.bytesize / 8)]
          end

          # Where each recording any level writes starts and where it ends, in 8-byte steps. Where
          # two start alike, the longer one's end.
          def level_extents
            ends = @level_loops.values.flat_map(&:values).group_by(&:start)
            ends.map { |start, loops| [start, start + (loops.map { _1.bytes.bytesize }.max / 8)] }
          end

          # Where the loop +name+ starts in sound memory while the level +entry+ is up, in 8-byte
          # steps; nil where it is not one of that level's.
          def level_start(entry, name) = @level_loops.fetch(entry, {})[@kept_as.fetch(name, name)]&.start

          # What is written as the level +entry+ is read (#level_span).
          def level_bytes(entry) = @level_loops.fetch(entry, {}).values.map(&:bytes).join

          # Refuses a game whose loops, with the level that has the most, come to more than the
          # chip holds.
          def refuse_overflow!
            most = @level_loops.keys.map { |entry| level_bytes(entry).bytesize }.max || 0
            return if @next_free + most <= Console::PS1Hardware::SPU_RAM_BYTES

            raise Full, "This game's sounds and recordings come to more than the PlayStation's sound chip holds " \
                        "(#{(Console::PS1Hardware::SPU_RAM_BYTES - Console::PS1Hardware::SPU_FIRST_FREE) / 1024} KB). " \
                        "To fix this, #{smaller_recordings_fix}."
          end

          # Where recording +name+, played going +back+ samples at its end, starts, in 8-byte steps; nil
          # where the program never plays it that way.
          def recording_start(name, back)
            kept = @kept_as[self.class.recording(name, back)]
            kept && @loops.fetch(kept).start
          end

          def empty? = @loops.empty?

          # The name of the square loop of +duty+ (Audio::Sound::SQUARE_HIGH_EIGHTHS's names).
          def self.square(duty) = [:square, Audio::Sound::SQUARE_HIGH_EIGHTHS.fetch(duty)]

          # Where the square of +duty+ STARTS, in 8-byte steps: every game's sound memory starts with the
          # squares, in SQUARE_EIGHTHS's order, each the same size, so it is the same in every game.
          def self.square_start(duty)
            bytes = (SQUARE_SAMPLES / ADPCM::SAMPLES_A_BLOCK) * ADPCM::BLOCK_BYTES
            (Console::PS1Hardware::SPU_FIRST_FREE + (SQUARE_EIGHTHS.index(Audio::Sound::SQUARE_HIGH_EIGHTHS.fetch(duty)) * bytes)) / 8
          end

          # The name of the loop of the waveform +shape+ (a name, or its 32 steps).
          def self.wave(shape) = [:wave, Audio::Sound.wavetable(shape)]

          # The name of the loop of wave +number+ of those read from the start file, in their order.
          def self.wave_from_file(number) = [:wave_from_file, number]

          def self.noise(metallic) = metallic ? :rattle : :hiss

          # One wave of a square high for +eighths+.
          def self.square_samples(eighths) = Array.new(SQUARE_SAMPLES) { |i| i < eighths * SAMPLES_AN_EIGHTH ? HIGH : LOW }

          # A waveform's 32 steps of 0 to 15, seven times over, each as its four bits (step - 8).
          def self.wave_samples(steps) = (steps.map { |step| (step - 8) << 12 } * (WAVE_SAMPLES / steps.size))

          # The Advance's noise voice, a step at a time: a row of 15 bits (7 for a rattle), all ones at the
          # start; each step the lowest two are told apart, the row moves down one, and the answer goes in
          # at the top (at bit 6 too for a rattle). The voice is high while the bit falling off is nought
          # (GBATEK, "Sound Channel 4 - Noise").
          def self.noise_samples(steps, metallic)
            bits = metallic ? 0x7F : 0x7FFF
            Array.new(steps) do
              high = bits.even?
              carry = (bits ^ (bits >> 1)) & 1
              bits = (bits >> 1) | (carry << 14)
              bits = (bits & ~0x40) | (carry << 6) if metallic
              bits &= metallic ? 0x7F : 0x7FFF
              high ? HIGH : LOW
            end
          end

          private

          def smaller_recordings_fix
            samples = @program.walk.select { |node| node.kind == :sample }
            VBlank::Audio::TwoOperatorSound.smaller_fix(samples, "make its recordings shorter, or use fewer of them")
          end

          def high_start(bytes) = [Console::PS1Hardware::SPU_RAM_BYTES - bytes, @level_base].max

          def encode(samples, back, loop_from)
            @encoded[[samples, back, loop_from]] ||= ADPCM.encode(samples, loop: back.positive?, loop_from: loop_from)
          end

          # Past what the chip holds too: #refuse_overflow! refuses that, once what goes with each
          # level is known.
          def keep(name, bytes)
            @loops[name] = Loop.new(name: name, start: @next_free / 8, bytes: bytes)
            @next_free += bytes.bytesize
          end

          # The loops recording +node+, laid out as the game starts, is played from, by the ways +ways+
          # (#recordings) has it played, each the stand-in the runtime writes over: once through, as long
          # as all its samples; holding, as long as its layout where how far back it reads is written in
          # the game, and as the longest layout of any way back where it is read from the start file
          # (which a hold read from there needs, though nothing plays it holding yet).
          def keep_laid_out(node, ways)
            length = node.bytes.bytesize
            played = ways.keys.filter_map { |name, back| back if name == node.name }
            keep(self.class.laid_out(node.name, :once), stand_in(length)) if played.include?(0)
            held = played.select(&:positive?)
            return if held.empty? && !self.class.hold_read_at_start?(node)

            room = if self.class.back_read_at_start?(node) then self.class.most_held_samples(length)
                   else held.map { |back| ways.fetch([node.name, back]).first.size }.max
                   end
            keep(self.class.laid_out(node.name, :held), stand_in(room))
          end

          # Silence +samples+ long, a whole number of blocks.
          def stand_in(samples) = "\0".b * ([samples, 1].max.ceildiv(ADPCM::SAMPLES_A_BLOCK) * ADPCM::BLOCK_BYTES)

          # Each recording the program plays, by [its name, how far back it reads at its end], as the
          # samples sound memory keeps and where their loop starts (SoundMemory.recording_samples).
          def recordings(program)
            declared = program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
            plays = program.walk.select { |node| node.kind == :play_sample }.filter_map do |node|
              sample = declared[node.name] or next
              info = Assets::Sample.of(sample)
              back = node.loop ? (info.loop_length.positive? ? info.loop_length : info.length) : 0
              [[node.name, back], nil]
            end
            # A song's recorded note reads back to where its recording holds from (SongTable, recorded_note_row).
            notes = IR::Tunes.declared_songs(program).flat_map(&:voices).select { |part| IR::Tunes.part_kind(part) == :recorded }.flat_map do |part|
              # A part reading its notes from the start file (a desktop, web or Ruby build's) can play
              # any instrument it names, its own included, which are known before its notes are.
              named = part.from_file ? [part.instrument, *part.from_file.instruments] : []
              written = part.events.select { |event| event[1].positive? }.map { |event| event[2] || part.instrument }
              (named + written).filter_map do |name|
                sample = declared[name] or next
                [[sample.name, Assets::Sample.of(sample).loop_length], nil]
              end
            end
            # One whose hold is read from the file can come to hold from none, and then a note plays it once through.
            once = declared.values.select { |node| self.class.hold_read_at_start?(node) }.map { |node| [[node.name, 0], nil] }
            (plays + notes + once).uniq.to_h do |(name, back), _|
              data = declared.fetch(name).bytes.unpack("c*").map { |sample| sample << 8 }
              [[name, back], self.class.recording_samples(data, back)]
            end
          end

          def made(program)
            nodes = program.walk.to_a
            loops = SQUARE_EIGHTHS.map { |eighths| [[:square, eighths], self.class.square_samples(eighths)] }
            shapes = (nodes.select { |node| node.kind == :wave }.map(&:shape) + Music.waveforms(program))
                     .map { |shape| Audio::Sound.wavetable(shape) }.uniq
            loops += shapes.map { |steps| [[:wave, steps], self.class.wave_samples(steps)] }
            if nodes.any? { |node| node.kind == :noise } || Music.drums?(program)
              loops << [:hiss, self.class.noise_samples(HISS_STEPS, false)]
              loops << [:rattle, self.class.noise_samples(RATTLE_STEPS, true)]
            end
            loops
          end
        end
      end
    end
  end
end
