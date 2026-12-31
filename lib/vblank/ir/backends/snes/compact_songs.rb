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
        #   the pitch table: [pitch low, pitch high, source] a row, each sound once
        #   each part's stream, the songs in declared order
        #   in a game that sets the music volume, each loudness table, once each
        #   in a game whose notes wobble, the wobble table: WOBBLE_BYTES a row of the pitch table
        #   in a game whose notes step their shapes, the shape table: SHAPE_BYTES a row
        #   in a game whose notes slide, the slide table, SLIDE_BYTES a row, then each slide's steps
        #   in a game that holds a swelling note under the music volume, the swell table: a byte a row
        #   in a game with a recorded part and more than TABLED_ROWS rows, the recorded table: RECORDED_BYTES a row
        #     (### Recorded parts)
        #   in a game whose square, wave or noise notes pan, the side table: a byte a row (### Sides and
        #     volumes of the console's voices)
        #   in a game with sound effects, each effect's script (### Scripts, below), in rank order
        #
        # Nothing names a song's parts there: a switch copies the song's opening in, where each part
        # starts and what it starts with (#openings_at), from tables in the program itself. In a
        # game that sets the music volume, that opening names the volume a part's wave or noise notes
        # are written at and its loudness table. A loudness table is sixteen bytes, what a note at
        # each volume from 0 to 15 writes (#loudness_table): a square or noise part's volume
        # registers, or the wave part's source, its waveform recorded at that loudness.
        #
        # A stream starts with how many frames to wait before its first event. Then each event is one
        # of these, and the wait after it:
        #
        #   [row]            a note: the pitch table's row, below ROW_LIMIT
        #   [LONG_ROW][row - ROW_LIMIT]  a note on a row past it
        #   [REST]           a rest
        #   [VOLUME][level]  before an event whose volume register level differs from the one before
        #   [PAN][left][right] before an event whose two sides differ from the ones before
        #   [ENVELOPE][ADSR2]  before a noise part's event whose fade differs from the one before
        #   [GLIDE] or [GLIDE_LOUD] before a recorded part's note that glides (IR::Tunes.glides?), the
        #                    second where it names a volume or a side of its own
        #   [LANE_PAN][pan]  before a recorded part's note that sits elsewhere than the one before
        #                    (CompactSongs.lane_pan)
        #   [SILENT]         before a recorded part's note at a loudness of nought (CompactSongs.note_silent?)
        #   [NOTE_VOLUME][volume]  in a game that sets the music volume, before a wave or noise part's note
        #                    written at another volume than the one before (### Sides and volumes of the
        #                    console's voices)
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
        # ### Fades
        #
        # A note that fades out or swells in by itself (IR::Tunes.said_fade) is the sound chip's own
        # counting, as it is the Advance's voice's (Audio::NoteFade), so it costs the program nothing
        # after the key-on: only the note's envelope differs (DSPWrites.note_envelope). A square part
        # with such a note says each note's envelope as a noise part says its fade, [ENVELOPE][byte]
        # where it differs from the note's before: nought for a note held at a fixed gain, the
        # sustain's fade (ADSR2, with DSPWrites::SUSTAIN_AT_TOP's bit 5) for one that fades out, and
        # the rising gain (GAIN, DSPWrites::GAIN_RISES, bit 5 clear) for one that swells in, which
        # starts at the bottom of the envelope with the voice's volume at the top. The row carries the
        # fade as said, for the log. A drum hit's fade is in its envelope byte the same way.
        #
        # In a game that sets the music volume, a note that changes by itself (IR::Tunes.changes_by_itself?)
        # is not held at the music volume, so the program must know which those are as it takes the
        # voice. A square part with such a note or rest says every event's envelope, and the byte is
        # never nought for one of them: a fade or swell's, or CHANGES_ALONE for a note that holds
        # its envelope and slides, and for a rest. The notes with bit 7 clear are written as ones
        # that hold.
        #
        # A note held swelling under the music volume (Reference::Player#hold_swell_under_level) is
        # counted by the program as the interpreter counts it, at its fade's step. The swell table
        # gives that step, a byte a row of the pitch table: nought for a row that does not swell by
        # itself or that slides, which the music volume leaves alone.
        #
        # ### Slides
        #
        # The first square voice of the Advance slides a note's pitch by itself (Audio::PitchSlide),
        # and the sound chip here has nothing of the kind. So a note that slides keeps its steps with
        # its row, worked out as the songs are laid out (#slide_steps): a step a frame from the note's
        # first, what DSPWrites.slide_step writes for the frame, until it stops moving or the
        # voice switches itself off. Only a song's or an effect's first square part slides, so only
        # the first square voice. The slide table has SLIDE_BYTES a row, where that row's steps are
        # (nought for a row that does not slide), and the steps follow it, each slide's once. The row
        # carries the slide as said, for the log, which names a slide but not its moving.
        #
        # ### Recorded parts
        #
        # A part that plays a recording (IR::Tunes.part_kind :recorded) has no voice of its own: each
        # note takes one of the voices recordings play on, as the interpreter's mixer gives it one
        # (Reference::Mixer#start_music_note). Its stream is a square part's, and its rows are the
        # pitch table's: the voice's pitch registers and the recording's source number, with the
        # volume registers' level set by VOLUME. The recorded table says the rest of a row, beside
        # it: [frames low][frames high][recording], the frames the note sounds before its recording
        # runs out (Runtime::Recordings.frames_left, NEVER_ENDS for one that holds) and which
        # recording it is, its number among the game's recordings and one (nought for a row that is
        # not recorded). A reader names what sounds by that number. In a game where a recorded note
        # has a shape or the chip's own envelope bytes (RecordedEnvelope) a row has a fourth byte, its
        # envelope's number (#recording_envelopes), nought for a note that sounds flat out.
        #
        # Where a recorded note sits between the speakers (Audio::Pan) is kept apart from its row, as a song's
        # notes of one pitch can each sit elsewhere. The near side is always whole, so one byte says it
        # (CompactSongs.lane_pan): nought for the middle, or the far side's share and which side that is. A
        # stream sets it with LANE_PAN, for the notes struck after it, and a song starts in the middle. A glide
        # that names no side sets none, and one that names no volume no level, so what the program last set the
        # lane to as it played is what the note it carries on has. That can be a note of an effect's last run,
        # where one of no group is asked again while it sounds, at any point of it, so nothing of it is known
        # when the game is built: an effect's event says which of the two its glide names (### Scripts).
        #
        # A recorded note names its own instrument, or plays its part's, and its row is that recording's, read
        # at the note's pitch. A note at a loudness of nought, its own or its part's, sounds nothing: the
        # interpreter's player hears it as a rest that names its pitch in the log
        # (Reference::Player#play_recorded_note). So the stream has SILENT before its row, which the program
        # plays as a rest and logs as a note, and it sets no volume or side, as nothing sounds at them.
        #
        # In a game that sets the music volume, a song's recorded note is heard at its loudness times the
        # level, which only the running game knows. So its VOLUME is no register's level but the number its
        # loudness has among the game's (#lane_loudnesses), a glide's too: a glide that
        # names no volume keeps its voice's loudness and yet holds its part's, which a new level then scales
        # (Reference::Player#record_note_volume). The program looks the register's level up by that number
        # and the level (Runtime::SoundProgram, "Recorded parts"). A sound effect's note keeps its own.
        #
        # Such a part is a lane, numbered among its song's recorded parts, and a sound effect's past
        # the most a song has and the effects before it in rank order (#effect_lanes). Its stream is placed with
        # the rest, and its opening is copied in as a song starts (#lane_openings_at); each song's
        # walk order (#walk_orders) says which of its parts is a lane, so the program walks them all
        # in the order the song wrote them, as the interpreter does.
        #
        # ### Sides and volumes of the console's voices
        #
        # A square, wave or noise voice only switches between the speakers: a note there plays from
        # the nearest of the left, the right and both to its pan (Audio::Pan.side_of), its far side's
        # volume register at nought (DSPWrites.heard_from_one_side). The side is kept with the note's
        # row, so a row is a pitch, a source and a side together, and the program finds a note's side
        # where it finds its pitch, whether a stream or an effect's script names the row. In a game
        # where such a note pans, the side table has a byte a row of the pitch table, Audio::Pan's
        # bits for its side: nought for both, LEFT_BITS for the left alone, RIGHT_BITS for the right.
        #
        # A wave or noise note that names a volume of its own plays at it, as DSPWrites plays the
        # [:voice ...] entry's volume: a wave note in its waveform recorded at that loudness, a drum
        # hit at its volume register's level and its fade's rate for that volume. Its log entry names
        # that volume ([:voice ...], Reference::Player#set_voice), and a reader (HeadlessRun) finds it
        # from what the program logged: the one volume of its part (its own, or a note's) whose
        # waveform is the row's source, or whose volume register's level is the level logged
        # (CompactSongs.volume_logged). Where two of the part's volumes are logged alike, a waveform
        # recorded at one loudness for both, the row keeps the volume the note names, so such a note
        # takes a row of the pitch table of its own: the program logs a note by its row, and the row
        # is all that tells the two apart. A note at its part's volume never keeps one.
        #
        # In a game that sets the music volume, the program works a wave or noise note's volume out
        # from the volume the note is written at and its part's loudness table, so a part whose
        # notes name volumes has each given in its stream (NOTE_VOLUME), and the program logs the
        # volume with the note.
        #
        # ### A note's own waveform and rattle
        #
        # A wave note that names a waveform of its own plays that waveform's recording, and a drum
        # hit that names its own rattle or hiss plays the rattle's recording or the noise generator:
        # both are in the note's row already, so the program plays them as it plays its part's. A
        # reader tells a drum hit's rattle from its row's source. A waveform's recording does not
        # tell its shape, so the row of a note that names a waveform other than its part's keeps the
        # name.
        #
        # ### Scripts
        #
        # A sound effect plays once from its first frame, the same every time, so every frame it plays
        # is known when the game is built: which parts have an event there, and what each event
        # writes. Each effect is laid out as a script of steps (#effect_script), one for its first
        # frame and one for each later frame on which a part has an event, then SCRIPT_END:
        #
        #   [events][voices][each event: [kind][voice][row, two bytes][level][noise fade]][frames, two bytes]
        #
        # The voices are those its events play on, a bit each, so the program knows which voices a step
        # can change without reading its events. A recorded part's event plays on none of them: its
        # voice is EVENT_LANE and its lane's number (### Recorded parts). An event's kind holds whether it sounds (SoundProgram::EVENT_SOUNDS, a note; else a rest)
        # and its part's number above it, which its log entry names. Its level and noise fade are
        # what its part had last set, as the stream sets them. A recorded event has its glide, or SILENT, in the noise
        # fade's place; in a game whose recorded notes pan it has its pan there (CompactSongs.lane_pan), and in
        # the bits above its row's whether it glides and what its glide names (SCRIPT_GLIDES and the two after),
        # or SCRIPT_SILENT.
        # The frames are those after the step on which nothing is due, before the next step or the effect's end, which the program only
        # counts. So an effect's frame reads none of its streams: the program plays a step's events,
        # and each event writes what the step holds.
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
          GLIDE = 0xE7
          GLIDE_LOUD = 0xE8
          LANE_PAN = 0xE9
          SILENT = 0xEA
          NOTE_VOLUME = 0xEB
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
          # [raised, lowered] where it moves, +duty+ a square note's shape as said, and +fade+ its fade
          # as said (### Fades, below), +slide+ its slide as said and +steps+ the frames the slide
          # moves it on, where it moves (### Slides, below). The row carries what it said of them.
          # A recorded note's +recording+ and +frames+ are its row of the recorded table, and
          # +envelope_kept+ its RecordedEnvelope, nil for a note that sounds flat out (### Recorded
          # parts, above); +prefix+ is what comes before its row in a stream: GLIDE or GLIDE_LOUD for one that glides, SILENT for one heard as a rest
          # (CompactSongs.note_silent?), nil for one struck; and +pan+
          # is where it sits (CompactSongs.lane_pan), nil for a glide that stays where its note sat.
          # A square, wave or noise note's +side+ is the speaker it plays from (IR::Tunes.note_side), nil
          # for both, and a wave or noise note's +named_volume+ the volume it names of its own, nil where
          # it names none (### Sides and volumes of the console's voices). +named_wave+ is the
          # waveform a wave note names in place of its part's (### A note's own waveform and
          # rattle), nil where it plays its part's.
          # What a pitch table row holds, in order (EventSound#row); CompactSongs.row_field reads one.
          ROW_FIELDS = %i[pitch source frequency vibrato wobble duty fade slide steps recording frames envelope_kept side
                          named_volume named_wave].freeze

          # The field +name+ (one of ROW_FIELDS) of a pitch table +row+, nil where the row stops short.
          def self.row_field(row, name) = row[ROW_FIELDS.index(name)]

          EventSound = Data.define(:pitch, :source, :level, :sides, :frequency, :envelope, :vibrato, :wobble, :duty, :fade, :slide,
                                   :steps, :recording, :frames, :envelope_kept, :prefix, :pan, :side, :named_volume,
                                   :named_wave) do
            def initialize(pitch:, source:, level:, sides: nil, frequency: nil, envelope: nil, vibrato: nil, wobble: nil, duty: nil,
                           fade: nil, slide: nil, steps: nil, recording: nil, frames: nil, envelope_kept: nil, prefix: nil, pan: nil,
                           side: nil, named_volume: nil, named_wave: nil) = super

            def row
              said = to_h.values_at(*ROW_FIELDS)
              said.pop while said.size > 3 && said.last.nil?
              said
            end
          end

          # A row's wobble's bytes, and the flags its last byte keeps beside the steps below.
          WOBBLE_BYTES = 8
          WOBBLE_MOVES = 0x80
          WOBBLE_CARRIES = 0x40

          # The bit of a square note's envelope byte set for a fade out, clear for a swell (### Fades).
          ENVELOPE_FADES = 0x20

          # A square event's envelope byte, in a game that sets the music volume, for a note that
          # holds its envelope but changes by itself (it slides) or a rest that would (### Fades).
          # Bit 7 clear, so the note is written as one that holds.
          CHANGES_ALONE = 0x01

          # A row's place in the slide table, and a slide's step's bytes (### Slides): [pitch low]
          # [pitch high, with SLIDE_SOURCE where the source is written too][source]. A pitch high of
          # SLIDE_STILL is a frame that moves nothing, SLIDE_OFF the voice switching itself off, and
          # SLIDE_END the end of the steps.
          SLIDE_BYTES = 2
          SLIDE_STEP_BYTES = 3
          SLIDE_SOURCE = 0x40
          SLIDE_STILL = 0x80
          SLIDE_OFF = 0x81
          SLIDE_END = 0xFF

          # A row's shape's bytes, and the flag its first shape's number keeps.
          SHAPE_BYTES = 8
          SHAPE_STEPS = 0x80

          # A rest with no level of its own.
          RESTING = EventSound.new(pitch: nil, source: nil, level: nil)

          # One part's stream, the song's +channel+ (Reference::Player#console_channel) for it, and in a
          # game that sets the music volume the volume its wave or noise notes are written at and its
          # loudness table's number (+own_volume+, +table+). A recorded part has no channel, and its
          # +lane+ is its number among its song's recorded parts (### Recorded parts); nil for any other.
          Part = Data.define(:channel, :stream, :loop_at, :own_volume, :table, :lane) do
            def initialize(channel:, stream:, loop_at:, own_volume: nil, table: nil, lane: nil) = super
          end

          # What a recorded note does with its loudness (### Recorded parts): its +shape+ (an
          # Audio::Envelope, nil for one that sounds flat out) and, where the chip shapes it, the
          # three bytes its voice is told (+chip+, an Audio::SNESEnvelope) with the GAIN its end fades
          # by (+fade+, Runtime::Recordings.fade_gain, nil where it is keyed off). Where its end cannot be
          # counted in frames from its start, as a note that can glide changes its pitch part way, or a
          # very long one, +walk+ is its recording's length and how far it reads a frame, in 65536ths of
          # a sample, and the program walks it.
          RecordedEnvelope = Data.define(:shape, :chip, :fade, :walk) do
            # +part+'s note +event+ of +recording+ (an Assets::Sample, whose node is +declared+) in a
            # song or effect that fades its notes out by +fade_out+ seconds, or nil where it sounds
            # flat out with no bytes of the chip's own (Lowering::Sound#recorded_note_row), and is not
            # walked.
            def self.of(part, event, recording, declared, fade_out)
              given = event[4] || part.envelope
              shape = given || recording.envelope
              shape = nil if shape&.plain?
              chip = given ? IR::Tunes.said_chip_envelope(part, event) : declared.chip_envelope
              walk = walk_of(part, event, recording, declared)
              return unless shape || chip || walk

              new(shape: shape, chip: chip, fade: (Runtime::Recordings.fade_gain(fade_out) if chip && fade_out), walk: walk)
            end

            # A note's +walk+, nil where its frames are counted from its start (CompactSongs.frames_of) or it
            # holds, and so never ends.
            def self.walk_of(part, event, recording, declared)
              return if recording.loop_length.positive?

              clock = Console::SUPER_NINTENDO.sample_clock(declared.rate)
              advance = IR::Mixing.step(recording, event[1], clock.rate) * clock.samples_a_frame
              counted = Runtime::Recordings.frames_left(recording.length, 0, advance)
              return unless counted == Runtime::Recordings::COUNTS_SAMPLES || counted >= WALKED_FROM || part.events.any? { |other| IR::Tunes.glides?(other) }

              [recording.length, advance]
            end
          end

          # The different RecordedEnvelopes of +program+'s recorded notes, its songs' and its sound
          # effects'.
          def self.recorded_envelopes(program)
            nodes = program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
            IR::Tunes.declared_songs(program).flat_map do |song|
              song.voices.select { |part| IR::Tunes.part_kind(part) == :recorded }.flat_map do |part|
                part.events.select { |event| event[1].positive? }.filter_map do |event|
                  node = nodes[struck_instrument(part, event)]
                  RecordedEnvelope.of(part, event, Assets::Sample.of(node), node, song.note_fade_out) if node
                end
              end
            end.uniq
          end

          # The bytes a walked note's samples left are kept in, +longest+ the longest recording a game walks,
          # in samples: its length in 65536ths of a sample, two bytes of them a fraction, and three of it
          # where a recording is longer than two bytes count. None in a game that walks none (+longest+ nil).
          def self.walked_bytes(longest)
            return 0 unless longest

            2 + (longest > 0xFFFF ? 3 : 2)
          end

          # The frames of a recorded note that is walked (RecordedEnvelope), in place of a count.
          WALKED = 0xFFFE
          # ...and the least count that is walked instead, so a count's high byte is never the sentinels'.
          WALKED_FROM = 0xFF00

          # A recorded table row's bytes (### Recorded parts), with its envelope's number in a game
          # where a recorded note has one.
          RECORDED_BYTES = 3
          RECORDED_ENVELOPE_BYTES = 4

          # The most rows of the pitch table whose fields the sound program reads from a table of
          # its own by the row's number, which is then a byte
          # (Runtime::SoundProgram::LanesAt#split_rows?). A game with more keeps the recorded
          # table and reads it through a pointer.
          TABLED_ROWS = 0x100

          # In a script's event's voice (### Scripts), set for a recorded part's, which has a lane's number
          # in place of a voice's.
          EVENT_LANE = 0x80

          # In a song's walk order (#walk_orders), a lane's entry, its number in the low bits; any
          # other entry is a part's place among its song's voice parts. WALK_END ends a song's order.
          WALK_LANE = 0x80
          WALK_END = 0xFF

          # A sound effect's part as #encode_part reads a song's (IR::Tunes.loop_passes): its events
          # once, and nothing every time round.
          EffectPass = Data.define(:first, :again)

          # What a loudness table holds: a note at each volume from nought to this.
          LOUDNESS_STEPS = 16

          # The volume register's level, the two sides' levels, the envelope and a recorded part's pan a stream
          # last set, each :unknown at the way back, which the part's last event reaches too.
          LastSet = Data.define(:level, :sides, :envelope, :pan, :volume)

          # +songs+ are song nodes in the order the player numbers them. +sound_of+ is handed a part and
          # an event of it, and gives the event's EventSound: by default #part_sound's, with +waves+ the
          # game's wave voice's waveforms in the order its build recorded them (DSPWrites::Voicing).
          # +follows_level+ for a game that sets the music volume, whose parts' rows carry their
          # loudness tables.
          # +effect_lists+ are the game's sound_effect_list nodes, which #effects lays out.
          # +recorded+ is handed a recorded part, an event of it and the seconds its song fades its notes
          # out by (Audio::Score's +note_fade_out+, nil for none), and gives the event's EventSound
          # (### Recorded parts), as the build keeps its recordings; +recording_voices+ are the voices
          # recordings play on, the first lane's place's first (SNES::Music.recording_voices).
          # +plays+ is the rows of the game's own plays (Runtime::SoundProgram::PlaysAt), nil for a
          #   game
          # with no `play` or `stop`; the build adds each as it writes it.
          def initialize(songs, waves: [], follows_level: false, effect_lists: [], recorded: nil, recording_voices: DSPWrites::RECORDING_VOICES,
                         timer: nil, keeps_last: false, at_rows: false, calls: false, own_sounds: [], plays: nil, &sound_of)
            @songs = songs
            @own_sounds = own_sounds.map { |entry| own_sound(entry, waves) }
            @plays = plays
            @at_rows = at_rows
            @timer = timer
            @keeps_last = keeps_last
            @waves = waves
            @follows_level = follows_level
            @recording_voices = recording_voices
            @sound_of = sound_of
            @recorded = recorded
            @rows = {}
            @tables = {}
            effect_names = effect_lists.flat_map(&:effects)
            @tunes = songs.map { |song| !effect_names.include?(song.name) }
            @parts = songs.map { |song| encode_song(song, effect: effect_names.include?(song.name)) }
            @effects = EffectPlan.new(songs, effect_lists, channels_of: ->(number) { @parts.fetch(number - 1).map(&:channel) })
            @closes_groups = calls && closes_groups_after_calls?
            @scripts = @effects.effects.each_with_index.map { |effect, number| effect_script(effect.song_number, effect_lanes.fetch(number).first) }
          end

          # Whether the parts' rows carry loudness tables, for a game that sets the music volume.
          def follows_level? = @follows_level

          # Where the sound unit's program keeps each sound effect, and what it knows of each (EffectPlan).
          attr_reader :effects

          # A sound of the game's own as the sound unit makes it (Runtime::SoundProgram, "The game's
          # own sounds"): the S-DSP writes its entry of the sound log means (DSPWrites), and the
          # voice a song's note there wobbles, steps its shapes or swells no more on, or nil for a
          # noise, which stops none (Reference::Player#game_sound_on).
          OwnSound = Data.define(:writes, :stopped_voice)

          # The game's own sounds, in the order the console numbers them.
          attr_reader :own_sounds

          private def own_sound(entry, waves)
            stopped = { beep: DSPWrites::BEEP_VOICE, wave: DSPWrites::WAVE_VOICE, stop_wave: DSPWrites::WAVE_VOICE }[entry.first]
            OwnSound.new(writes: DSPWrites.for_entry(entry, DSPWrites::Voicing.new(waves: waves)), stopped_voice: stopped)
          end

          # In a game where a song played with `play_song` plays once (IR::Tunes.plays_once?), the frames
          # each song walks before its end, by song number less one: at least one, as a song of no frames
          # still plays its first (Reference::Player#advance_song_frame); nought for a song that comes
          # round, or is only a sound effect. Nil in a game where none ends.
          def song_ends
            ends = @songs.zip(@tunes).map { |song, tune| tune && IR::Tunes.plays_once?(song) ? [song.total_frames, 1].max : 0 }
            ends if ends.any?(&:positive?)
          end

          # Whether +program+ has a song played with `play_song` that plays once (#song_ends), which a
          # sound program then counts to its end.
          def self.tunes_end?(program)
            effects = program.walk.select { |node| node.kind == :sound_effect_list }.flat_map(&:effects)
            IR::Tunes.declared_songs(program).any? { |song| !effects.include?(song.name) && IR::Tunes.plays_once?(song) }
          end

          # The songs of +program+, in the order IR::Tunes.declared_songs numbers them.
          def self.of(program, waves: [], recorded: nil, own_sounds: [], plays: nil, &)
            plays ||= [] if program.walk.any? { |node| Lowering::Sound::RECORDING_KINDS.include?(node.kind) }
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            new(IR::Tunes.declared_songs(program), own_sounds: own_sounds, plays: plays, waves: waves, follows_level: SNES::Music.follows_level?(program),
                                                   effect_lists: lists, recorded: recorded,
                                                   recording_voices: SNES::Music.recording_voices(program),
                                                   timer: Runtime::SoundProgram.timer_clock(program),
                                                   keeps_last: IR::Tunes.keeps_last_request?(program),
                                                   at_rows: IR::Tunes.requests_at_rows?(program),
                                                   calls: program.walk.any? { |node| IR::Tunes::ROW_REQUESTS.include?(node.kind) && node.at_call }, &)
          end

          # Whether a send at a call (`now: true`) is followed by a turn that has the sound
          # unit decide the grouped effects it holds (Runtime::SoundProgram, "A request at its
          # call").
          attr_reader :closes_groups
          alias closes_groups? closes_groups

          # A driver that keys an effect only on a tick weighs each ask as it comes, and one that
          # keeps the last request drops the one before, so both keep the order of two sends
          # already.
          private def closes_groups_after_calls?
            !@timer.nil? && !@keeps_last && !@timer.starts_on_tick && @effects.effects.any? { |effect| effect.group.positive? }
          end

          # The sound unit's timer the program wakes on (Runtime::SoundProgram::TimerClock), or nil for a game
          # whose sound program wakes at each blank.
          attr_reader :timer

          # Whether the game's driver keeps only the last request before a wake (Audio::SoundDriver's +keeps_last_request+).
          attr_reader :keeps_last

          # Whether the game sends requests at a screen row (Runtime::SoundRows), so the sound unit takes a song asked alone.
          attr_reader :at_rows

          # The voices recordings play on, the first lane's place's first.
          attr_reader :recording_voices

          # A lambda giving a recorded note's EventSound (of a part and an event) as far as a reader
          # of the sound program's log reads its row, for +program+ (CompactSongs.of's +recorded+):
          # its frequency and which recording it is.
          # Every row the build makes for a recorded note is the one of its recording at its
          # frequency, and so is each of these, so the two number their rows alike.
          def self.recorded_sounds_as_logged(program)
            names = program.walk.select { |node| node.kind == :sample }.map(&:name).uniq
            nodes = program.walk.select { |node| node.kind == :sample }.to_h { |node| [node.name, node] }
            lambda do |part, event, fade_out|
              next EventSound.new(pitch: nil, source: nil, level: 0) unless event[1].positive?

              node = nodes.fetch(struck_instrument(part, event))
              EventSound.new(pitch: 0, source: 0, level: 0, prefix: lane_prefix(part, event), pan: lane_pan(part, event), frequency: event[1], recording: names.index(node.name) + 1, frames: 0,
                             envelope_kept: RecordedEnvelope.of(part, event, Assets::Sample.of(node), node, fade_out))
            end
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

          # An event of a square, wave or noise part as its voice plays it, in a game that sets the
          # music volume where +follows_level+.
          def self.part_sound(part, event, waves, follows_level: false)
            sound = case IR::Tunes.part_kind(part)
                    when :square then square_sound(part, event, follows_level: follows_level)
                    when :wave then wave_sound(part, event, waves)
                    when :noise then noise_sound(part, event)
                    else raise ArgumentError, "a part of kind #{IR::Tunes.part_kind(part).inspect} is not played from the sound unit's program"
                    end
            # A note at a volume of nought moves no pitch, and on the wave voice the log cannot tell
            # its volume from another that is as quiet, so its row keeps it.
            return sound unless note_unsounding?(part, event)

            kept = IR::Tunes.part_kind(part) == :wave ? { named_volume: event[3] || part.volume } : {}
            sound.with(prefix: SILENT, steps: nil, **kept)
          end

          # Whether +event+ of a square, wave or noise +part+ is a note that sounds nothing: it has
          # a pitch, at a volume of nought, or on the wave voice at one it cannot play, and does not
          # swell up from there (IR::Tunes.note_sounds?). It is logged as a note and holds no voice.
          def self.note_unsounding?(part, event)
            event[1].positive? &&
              !IR::Tunes.note_sounds?(IR::Tunes.part_kind(part), event[1], event[3] || part.volume, IR::Tunes.said_fade(part, event))
          end

          # A wave note as DSPWrites.wave plays it: the part's waveform at the note's volume (its own, or
          # its part's), its recording read on the long wave length, and the voice at the loudness of a
          # beep at 15, since the waveform holds the loudness.
          def self.wave_sound(part, event, waves)
            frequency = event[1]
            level = VBlank::Audio::Sound::WAVE_STEP_MAX * DSPWrites::VOLUME_STEP
            return EventSound.new(pitch: nil, source: nil, level: level) unless frequency.positive?

            steps = DSPWrites.wave_steps({ shape: IR::Tunes.said_wave(part, event), volume: event[3] || part.volume })
            index = waves.index(steps) or raise ArgumentError, "the waveform #{steps.inspect} was not recorded for this game"
            EventSound.new(pitch: DSPWrites.pitch_for(frequency, Samples::LONG_WAVE), source: Samples::FIRST_WAVE + index,
                           level: level, frequency: frequency, **wobble_of(part, event, Reference::Player::WAVE_CHANNEL),
                           **voice_row_extras(part, event, waves))
          end

          # A note's side, the volume it names of its own and the waveform it names, kept in its row
          # (### Sides and volumes of the console's voices, ### A note's own waveform and rattle):
          # nothing for a note that plays from both and names no volume or waveform, so its row is
          # the one it always was. A square note's volume is its level's, so only a wave or noise
          # note keeps one.
          def self.voice_row_extras(part, event, waves = [])
            own_wave = IR::Tunes.own_wave(event)
            { side: IR::Tunes.note_side(part, event), named_volume: named_volume(part, event, waves),
              named_wave: (own_wave unless own_wave == part.wave) }.compact
          end

          # The volume a wave or noise note of +part+ names, kept in its row, where a reader cannot find it
          # from what the program logs (### Sides and volumes of the console's voices): nil for one at its
          # part's volume, and for one whose volume is the only one of its part logged as it is.
          def self.named_volume(part, event, waves)
            volume = event[3]
            return if IR::Tunes.part_kind(part) == :square || volume.nil? || volume == part.volume

            said = { wave: IR::Tunes.said_wave(part, event), metallic: IR::Tunes.said_metallic(part, event) }
            logged = logged_sound(part, volume, waves, **said)
            volume if part_volumes(part).count { |other| logged_sound(part, other, waves, **said) == logged } > 1
          end

          # The volume a wave or noise note of +part+ was played at, where the program logged its
          # row's +source+ and its volume register's +level+ and the row keeps none: the one volume
          # of the part (#part_volumes) logged so with the note's waveform +wave+ and rattle
          # +metallic+, or the part's own where several are.
          def self.volume_logged(part, source:, level:, waves:, wave:, metallic:)
            logged = IR::Tunes.part_kind(part) == :wave ? source : level
            alike = part_volumes(part).select { |volume| logged_sound(part, volume, waves, wave: wave, metallic: metallic) == logged }
            alike.one? ? alike.first : part.volume
          end

          # Every volume +part+'s notes play at: its own, then each its notes name.
          def self.part_volumes(part) = [part.volume, *part.events.filter_map { |event| event[3] }].uniq

          # What the program logs of a note of wave or noise +part+ played at +volume+: on the wave
          # voice, its row's source, the waveform +wave+ recorded at that loudness among the game's
          # +waves+; on the noise voice, its volume register's level (#noise_sound), a rattle's
          # where +metallic+.
          def self.logged_sound(part, volume, waves, wave:, metallic:)
            return noise_level(volume, metallic) unless IR::Tunes.part_kind(part) == :wave

            index = waves.index(DSPWrites.wave_steps({ shape: wave, volume: volume }))
            index && (Samples::FIRST_WAVE + index)
          end

          # A drum hit's volume register's level at +volume+, scaled for the generator's swing unless it rattles.
          def self.noise_level(volume, metallic)
            level = volume * DSPWrites::VOLUME_STEP
            metallic ? level : (level * DSPWrites::HISS_SCALE).round
          end

          # A noise hit as DSPWrites.noise plays it: the generator at the clock nearest the note's (a
          # GENERATOR_ROW pitch), or the metallic recording read at that clock; the volume registers
          # scaled for the generator's swing; the fade the hit names (DSPWrites.hit_envelope), or its
          # part's decay where it names none; each worked out from the hit's volume, its own or its
          # part's, as the Advance's noise voice counts a fade from the volume it starts at.
          def self.noise_sound(part, event)
            frequency = event[1]
            metallic = IR::Tunes.said_metallic(part, event)
            volume = event[3] || part.volume
            level = noise_level(volume, metallic)
            fade = IR::Tunes.said_fade(part, event)
            envelope = if fade&.swells_by_itself? then DSPWrites::GAIN_RISES | DSPWrites.swell_rate(fade)
                       elsif fade then DSPWrites::SUSTAIN_AT_TOP | DSPWrites.hit_fade_rate(volume, fade)
                       else DSPWrites::SUSTAIN_AT_TOP | DSPWrites.fade_rate(volume, part.decay)
                       end
            return EventSound.new(pitch: nil, source: nil, level: level, envelope: envelope) unless frequency.positive?

            clock = DSPWrites.noise_clock(frequency)
            extras = voice_row_extras(part, event)
            if metallic
              pitch = (clock * DSPWrites::PITCH_ONE / DSPWrites::DSP_RATE.to_f).round.clamp(1, DSPWrites::PITCH_TOP)
              return EventSound.new(pitch: pitch, source: Samples::METALLIC, level: level, frequency: frequency, envelope: envelope, fade: fade, **extras)
            end

            EventSound.new(pitch: GENERATOR_ROW | DSPWrites.noise_rate(clock), source: Samples.source(:half, Samples::LONG_WAVE),
                           level: level, frequency: frequency, envelope: envelope, fade: fade, **extras)
          end

          # The channel each voice part of song +number+ (from 1) plays on, in the song's order: its
          # recorded parts, which have none, left out.
          def channels(number) = @parts.fetch(number - 1).reject(&:lane).map(&:channel)

          # Where in song +number+'s parts (Audio::Music::Part, in the song's order) each of its voice
          # parts is, by its place among them: its recorded parts (### Recorded parts) left out.
          def voice_part_indices(number) = @parts.fetch(number - 1).each_index.reject { |at| @parts.fetch(number - 1)[at].lane }

          # Whether a song or a sound effect has a recorded part, which the program then plays
          # (### Recorded parts).
          def lanes? = @parts.any? { |parts| parts.any?(&:lane) }

          # The most recorded parts a song has, its sound effects aside: the first lanes' numbers.
          def most_lanes = @parts.zip(@tunes).filter_map { |parts, tune| parts.count(&:lane) if tune }.max || 0

          # Each sound effect's lanes, in rank order (EffectPlan#effects): the number of its first,
          # past the songs' and those of the effects before it, and how many it has.
          def effect_lanes
            @effect_lanes ||= begin
              first = most_lanes
              @effects.effects.map do |effect|
                count = @parts.fetch(effect.song_number - 1).count(&:lane)
                [first, count].tap { first += count }
              end
            end
          end

          # In a game that sets the music volume, the loudnesses a song's recorded notes are written at
          # (IR::Tunes.mix_loudness), nought first, each once, in the order the songs first name them; a
          # note's level in its stream is its number among them (### Recorded parts). Nil in any other game.
          def lane_loudnesses = ((@lane_loudnesses || [0]) if @follows_level && most_lanes.positive?)

          # The number recorded +part+'s +event+'s loudness has among #lane_loudnesses, the loudness its part
          # holds where it names none of its own, as the interpreter keeps it (Reference::Player#record_note_volume).
          def loudness_number(part, event)
            loudness = IR::Tunes.mix_loudness(event[3] || part.volume)
            @lane_loudnesses ||= [0]
            @lane_loudnesses.index(loudness) || ((@lane_loudnesses << loudness).size - 1)
          end

          # Every lane the game can sound at once: the most a song has and every sound effect's.
          def all_lanes = most_lanes + effect_lanes.sum(&:last)

          # Whether the sound effects' parts cut their own notes (IR::Tunes.effects_cut_notes?).
          def effects_cut_notes? = @songs.any?(&:cuts_own_notes)

          # Whether the game plays and stops recordings of its own, and the rows of its plays
          # (Runtime::SoundProgram, "The game's own recordings").
          def plays? = !@plays.nil?
          def play_rows = @plays

          # The places the program keeps: one for each lane, as far as the interpreter's mixer goes
          # (Console::Description#recordings_at_once), and every one for the game's own plays.
          def places = plays? ? Runtime::SoundProgram::MOST_PLACES : CompactSongs.places_for(all_lanes, shaped: shaped?)

          # The places a game of +lanes+ lanes keeps (#places), every one where a note is +shaped+.
          def self.places_for(lanes, shaped: false)
            most = Runtime::SoundProgram::MOST_PLACES
            shaped ? most : [lanes, most].min
          end

          # Whether a note can find every place held with none falling away: more lanes than places, as a
          # lane sounds one note at a time (SoundProgram's lane_place), so any other held one is falling
          # away.
          def contended? = all_lanes > places

          # Each song's walk order, in the order the player numbers the songs, as far as #openings_at
          # goes: an entry for each of its parts in the song's order, a voice part's place among its
          # voice parts or WALK_LANE and a lane's number, then WALK_END.
          def walk_orders
            switched_parts.map do |parts|
              voice = -1
              parts.map { |part| part.lane ? WALK_LANE | part.lane : (voice += 1) } + [WALK_END]
            end
          end

          # How a lane of a song stands as the song starts: what it plays on the first frame (+due+, as
          # Runtime::SoundProgram's lane_due says it, nought for nothing), that note's +row+ (nil for none)
          # and the +level+ it plays at; +stream+ where the lane reads next, past that event and its wait;
          # +left+ the frames it waits after the first before its next event; whether it has
          # +stopped+, nothing more to play after the first frame; and the +pan+ it has set (CompactSongs.lane_pan).
          LaneOpening = Data.define(:due, :row, :level, :stream, :left, :stopped, :pan)

          # Each song's LaneOpenings, laid out from +origin+: in the order the player numbers the songs, as
          # far as #openings_at goes, a song's lanes in their order.
          def lane_openings_at(origin)
            layout(origin).parts.first(switched_parts.size).each_with_index.map do |parts, number|
              next [] unless @tunes[number]

              parts.select { |placed| placed.part.lane }.map { |placed| lane_opening(placed_stream(placed.part, placed.at), placed.at) }
            end
          end

          # A square note as the voice plays it (DSPWrites.song_note): the recording of the part's width
          # on the wave length the pitch needs, and eight steps of the volume register a step of the
          # note's volume. A rest keeps its volume for the log. Where +follows_level+, a part with
          # a note or rest that changes by itself says every event's envelope (### Fades, above).
          def self.square_sound(part, event, follows_level: false)
            frequency = event[1]
            level = (event[3] || part.volume) * DSPWrites::VOLUME_STEP
            alone = follows_level && changes_alone?(part)
            alone_mark = (IR::Tunes.changes_by_itself?(part, event) ? CHANGES_ALONE : 0 if alone)
            return EventSound.new(pitch: nil, source: nil, level: level, envelope: alone_mark) unless frequency.positive?

            wave = DSPWrites.wave_for(frequency)
            duty = IR::Tunes.said_duty(part, event)
            fade = IR::Tunes.said_fade(part, event)
            envelope = square_envelope(fade, event[3] || part.volume) if square_fades?(part) || alone
            envelope = alone_mark if alone && envelope.zero?
            EventSound.new(pitch: DSPWrites.pitch_for(frequency, wave), source: Samples.source(duty&.at(0) || part.duty, wave),
                           level: level, frequency: frequency, duty: duty, fade: fade, envelope: envelope,
                           slide: IR::Tunes.said_slide(part, event), **wobble_of(part, event, 1), **voice_row_extras(part, event))
          end

          # Whether a square +part+ has a note or rest that changes by itself (IR::Tunes.changes_by_itself?),
          # which the music volume leaves alone (### Fades, above).
          def self.changes_alone?(part) = part.events.any? { |event| IR::Tunes.changes_by_itself?(part, event) }

          # Whether a square +part+ has a note that changes its own loudness (### Fades, above), so
          # its notes say their envelope.
          def self.square_fades?(part)
            part.events.any? { |event| event[1].positive? && IR::Tunes.said_fade(part, event)&.step&.positive? }
          end

          # A square note's envelope byte (### Fades, above) for +fade+ at +volume+: nought for a note
          # that holds, the sustain's fade (ADSR2) for one that fades out, the rising gain (GAIN) for
          # one that swells in, as DSPWrites.note_envelope writes them.
          def self.square_envelope(fade, volume)
            return 0 if fade.nil? || fade.step.zero?
            return DSPWrites::GAIN_RISES | DSPWrites.swell_rate(fade) if fade.swells?

            DSPWrites::SUSTAIN_AT_TOP | DSPWrites.rate_to_silence(volume, fade.step)
          end

          # A note's vibrato and, where it moves, its voice's pitch registers at its steps above and
          # below (DSPWrites.wobble, the same on either square voice), for EventSound.
          def self.wobble_of(part, event, channel)
            vibrato = IR::Tunes.said_vibrato(part, event) or return {}
            return { vibrato: vibrato } unless vibrato.moves?

            pitch = ->(steps) { DSPWrites.wobble(channel, event[1], steps).map(&:last).then { |low, high| low | (high << 8) } }
            { vibrato: vibrato, wobble: [pitch.call(vibrato.above), pitch.call(-vibrato.below)] }
          end

          # Whether a square part has a note that fades out or swells in (### Fades, above), so the
          # program writes a square note's envelope from its part.
          def fades? = CompactSongs.squares_fade?(@songs)

          # Whether a square part of +songs+ has a note that fades out or swells in (#fades?).
          def self.squares_fade?(songs)
            songs.any? { |song| song.voices.any? { |part| IR::Tunes.part_kind(part) == :square && square_fades?(part) } }
          end

          # Whether a note of +songs+' first square parts slides (### Slides, above), so the slide
          # table is laid out (#slides?).
          def self.first_squares_slide?(songs)
            songs.any? do |song|
              part = song.voices.find { |voice| IR::Tunes.part_kind(voice) == :square }
              part&.events&.any? { |event| event[1].positive? && VBlank::Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event)) }
            end
          end

          # The first square part's channel, the one voice that slides (### Slides, above).
          SLIDING_CHANNEL = DSPWrites::SLIDING_CHANNEL

          # +sound+, an event's EventSound of +part+ on +channel+, with its slide's steps where it
          # slides (### Slides, above). A note on any other channel than SLIDING_CHANNEL keeps its slide for the log alone.
          def self.with_slide_steps(sound, part, channel)
            return sound unless channel == SLIDING_CHANNEL && sound.pitch && VBlank::Audio::PitchSlide.moves?(sound.slide)

            shape = sound.duty&.steps? ? nil : sound.duty&.at(0) || part.duty
            sound.with(steps: slide_steps(sound.frequency, sound.slide, shape))
          end

          # The steps of a note of +frequency+ Hz sliding by +slide+, a frame each, as the Advance's
          # first square voice counts them (Audio::PitchSlide#counts_until_still): its pitch count
          # steps every +every+ 128ths of a second, and a frame is IR::Tunes::COUNTED_A_FRAME 256ths
          # of a 64th, so that many 128ths shifted down seven places. Each frame is what
          # DSPWrites.slide_step writes for the last count it reaches, or slide_stop where the voice
          # switches itself off, which nothing follows.
          #
          # The steps go on past the note's own frames, to where the slide stops moving: the voice
          # slides for as long as the note sounds, and a held tune leaves the note sounding. Frames
          # at the end that move nothing are left off.
          def self.slide_steps(frequency, slide, shape)
            count = DSPWrites.slide_count(frequency)
            ticks = ->(frame) { (frame * IR::Tunes::COUNTED_A_FRAME) >> 7 }
            counts = slide.counts_until_still(count)
            steps = [slide_step_entry(counts.first.nil? ? counts.shift(1) : [], count, frequency, shape)]
            (1..).each do |frame|
              break if counts.empty? || steps.last == SLIDE_OFF

              taken = counts.shift((ticks.call(frame) / slide.every) - (ticks.call(frame - 1) / slide.every))
              steps << slide_step_entry(taken, count, frequency, shape)
              count = taken.compact.last || count
            end
            steps.pop while steps.size > 1 && steps.last == SLIDE_STILL
            steps
          end

          # A frame of a slide: SLIDE_STILL where it takes no count, SLIDE_OFF where it runs off the
          # top, or [pitch, source] (source nil where unchanged) for the last count it takes.
          def self.slide_step_entry(taken, was, from, shape)
            return SLIDE_STILL if taken.empty?
            return SLIDE_OFF if taken.include?(nil)

            writes = DSPWrites.slide_step(SLIDING_CHANNEL, taken.last, was, shape, from: from).to_h
            [writes.fetch(DSPWrites::PITCH_LOW) | (writes.fetch(DSPWrites::PITCH_HIGH) << 8), writes[DSPWrites::SOURCE]]
          end

          # A slide's step's bytes (SLIDE_STEP_BYTES).
          def self.slide_step_bytes(step)
            return [0, step, 0] if [SLIDE_STILL, SLIDE_OFF].include?(step)

            pitch, source = step
            [pitch & 0xFF, (pitch >> 8) | (source ? SLIDE_SOURCE : 0), source || 0]
          end

          # Whether any note slides, so the slide table is laid out.
          def slides? = @rows.keys.any? { |row| row[8] }

          # The slide table and each slide's steps, laid out at +at+ (### Slides, above).
          def slide_bytes(at)
            return [] unless slides?

            records = @rows.keys.filter_map { |row| row[8] }.uniq
            place = at + (@rows.size * SLIDE_BYTES)
            places = records.to_h { |steps| [steps, place].tap { place += (steps.size + 1) * SLIDE_STEP_BYTES } }
            table = @rows.keys.flat_map { |row| row[8] ? [places[row[8]] & 0xFF, places[row[8]] >> 8] : [0, 0] }
            table + records.flat_map { |steps| steps.flat_map { |step| CompactSongs.slide_step_bytes(step) } + [0, SLIDE_END, 0] }
          end

          # Where the slide table is, laid out from +origin+.
          def slides_at(origin) = layout(origin).slides_at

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

          # Where the wobble table is, laid out from +origin+ (### The layout, above).
          def wobbles_at(origin) = layout(origin).wobbles_at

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

          # Where the shape table is, laid out from +origin+.
          def shapes_at(origin) = layout(origin).shapes_at

          # Where each effect's script is, laid out from +origin+ (### Scripts, above): last, one after
          # another in rank order (EffectPlan#effects).
          def scripts_at(origin)
            at = layout(origin).scripts_at
            @scripts.map { |script| at.tap { at += script.size } }
          end

          # Each effect's script's bytes, in rank order (### Scripts, above).
          attr_reader :scripts

          # What each effect's first step leaves, laid out from +origin+, in rank order: the frames
          # before its next step, and that step's place.
          def started_at(origin)
            scripts_at(origin).zip(@scripts).map do |at, script|
              after = 2 + (script.first * Runtime::SoundProgram::EVENT_BYTES)
              [script[after] | (script[after + 1] << 8), at + after + 2]
            end
          end

          # The voices each effect's first step plays on, a bit each, in rank order.
          def first_voices = @scripts.map { |script| script[1] }

          # The pitch table's rows, in the order their numbers name them.
          def rows = @rows.keys

          # The bytes laid out from +origin+ in the sound unit's memory (### The layout, above).
          def bytes_at(origin)
            rows = @rows.keys.flat_map { |pitch, source, _| [pitch & 0xFF, pitch >> 8, source] }
            streams = layout(origin).parts.flatten.flat_map { |placed| placed_stream(placed.part, placed.at) }
            [*rows, *streams, *@tables.keys.flatten, *wobble_bytes, *shape_bytes, *slide_bytes(layout(origin).slides_at),
             *swell_bytes, *recorded_table_bytes, *side_bytes, *@scripts.flatten].tap do |laid|
              next if origin + laid.size <= 0x10000

              raise ArgumentError, "the songs run past the end of the sound unit's memory"
            end
          end

          # Where each piece of the songs is, laid out from an origin (### The layout, above): the
          # pitch table, each song's parts (PlacedParts), the loudness tables, the wobble table, the
          # shape table, the slide table, the swell table, the recorded table, the side table and the effects' scripts.
          Layout = Data.define(:rows_at, :parts, :tables_at, :wobbles_at, :shapes_at, :slides_at, :swells_at, :recorded_at, :sides_at, :scripts_at)

          # A song's +part+ placed: where its stream is (+at+), and in a game that sets the music
          # volume where its loudness table is (+loudness_at+, nil in any other).
          PlacedPart = Data.define(:part, :at, :loudness_at)

          # The Layout of the songs from +origin+: the one place that decides where each piece goes.
          def layout(origin)
            at = origin + (@rows.size * 3)
            streams = @parts.map { |parts| parts.map { |part| at.tap { at += part.stream.size } } }
            tables_at = at
            parts = @parts.zip(streams).map do |song_parts, places|
              song_parts.zip(places).map do |part, place|
                PlacedPart.new(part: part, at: place, loudness_at: (tables_at + (part.table * LOUDNESS_STEPS) if part.table))
              end
            end
            wobbles_at = tables_at + (@tables.size * LOUDNESS_STEPS)
            shapes_at = wobbles_at + wobble_bytes.size
            slides_at = shapes_at + shape_bytes.size
            swells_at = slides_at + slide_bytes(0).size
            recorded_at = swells_at + swell_bytes.size
            sides_at = recorded_at + recorded_table_bytes.size
            Layout.new(rows_at: origin, parts: parts, tables_at: tables_at, wobbles_at: wobbles_at, shapes_at: shapes_at,
                       slides_at: slides_at, swells_at: swells_at, recorded_at: recorded_at, sides_at: sides_at,
                       scripts_at: sides_at + side_bytes.size)
          end

          # Whether a square, wave or noise note plays from one speaker alone, so the program reads each
          # note's side from the side table (### Sides and volumes of the console's voices).
          def voice_sides? = @rows.keys.any? { |row| CompactSongs.row_field(row, :side) }

          # The side table's bytes, a row's side as Audio::Pan keeps it in bits; none in a game where no
          # such note plays from one speaker.
          def side_bytes
            return [] unless voice_sides?

            @rows.keys.map { |row| VBlank::Audio::Pan.bits_of(CompactSongs.row_field(row, :side)) }
          end

          # Where the side table is, laid out from +origin+.
          def sides_at(origin) = layout(origin).sides_at

          # The recorded table's bytes (### Recorded parts), in a game with a recorded part.
          def recorded_bytes
            return [] unless lanes?

            @rows.keys.flat_map do |row|
              recording = CompactSongs.row_field(row, :recording)
              frames = CompactSongs.row_field(row, :frames) || 0
              bytes = recording ? [frames & 0xFF, frames >> 8, recording] : Array.new(RECORDED_BYTES, 0)
              next bytes unless enveloped?

              bytes << (recording_envelopes.index(CompactSongs.row_field(row, :envelope_kept)) || 0)
            end
          end

          # Whether the program reads each field of a recorded note's row from a table of its own,
          # by the row's number as a byte (TABLED_ROWS), so the recorded table itself is not laid
          # out.
          def rows_in_tables? = lanes? && @rows.size <= TABLED_ROWS

          # The recorded table as laid out: all of #recorded_bytes where the program reads it
          # through a pointer, none where it reads the fields from their own tables
          # (#recorded_rows).
          def recorded_table_bytes = rows_in_tables? ? [] : recorded_bytes

          # The recorded table (#recorded_bytes) a row at a time, in the order of the rows.
          def recorded_rows = recorded_bytes.each_slice(RECORDED_BYTES + (enveloped? ? 1 : 0)).to_a

          # The different envelopes recorded notes have, nil (none, the note sounding flat out) first: a
          # note's number in the recorded table is its place here.
          def recording_envelopes = [nil] + @rows.keys.filter_map { |row| CompactSongs.row_field(row, :envelope_kept) }.uniq

          # The recording a recorded +part+'s note +event+ sounds: its own or its part's, and a glide's the
          # one it carries on (IR::Tunes.struck_instrument).
          def self.struck_instrument(part, event)
            IR::Tunes.glides?(event) ? IR::Tunes.struck_instrument(part, event) : event[2] || part.instrument
          end

          # GLIDE or GLIDE_LOUD for +event+, nil for one that does not glide.
          def self.glide_of(event)
            return unless IR::Tunes.glides?(event)

            event[3] || event[VBlank::Audio::Music::Part::PAN_SLOT] ? GLIDE_LOUD : GLIDE
          end

          # Whether recorded +part+'s note +event+ sounds nothing, at a loudness of nought, its own or its
          # part's (IR::Tunes.note_sounds?): the interpreter plays it as a rest and logs its pitch.
          def self.note_silent?(part, event) = event[1].positive? && !IR::Tunes.mix_loudness(event[3] || part.volume).positive?

          # What comes before recorded +part+'s note +event+ in its stream: SILENT for one heard as a rest
          # (CompactSongs.note_silent?), GLIDE or GLIDE_LOUD for one that glides, nil for one struck.
          def self.lane_prefix(part, event) = note_silent?(part, event) ? SILENT : glide_of(event)

          # A glide in a script's event, in a game whose recorded notes pan, above its row's high bit (### Scripts):
          # set for one that glides, for one that names a volume, whose level the event holds, and for one
          # that names a side, whose pan the event holds. All clear for a note struck. SCRIPT_SILENT alone, for a
          # note heard as a rest, which names neither.
          SCRIPT_GLIDES = 0x02
          SCRIPT_GLIDE_LEVEL = 0x04
          SCRIPT_GLIDE_PAN = 0x08
          SCRIPT_SILENT = 0x10

          # Those bits for +event+, whose sound is +sound+.
          def self.script_glide(event, sound)
            return SCRIPT_SILENT if sound.prefix == SILENT
            return 0 unless sound.prefix

            SCRIPT_GLIDES | (event[3] ? SCRIPT_GLIDE_LEVEL : 0) | (sound.pan ? SCRIPT_GLIDE_PAN : 0)
          end

          # Where recorded +part+'s note +event+ sits, in a byte (### Recorded parts): nought for the middle;
          # else bit 0 set, the far side's share of the note above it (out of Audio::Pan::SHARE_FULL, less
          # than it), and bit 7 set where that side is the left. Nil for a glide that stays where its note sat.
          def self.lane_pan(part, event)
            pan = IR::Tunes.recorded_pan(part, event)
            return (0 unless IR::Tunes.glides?(event)) if pan.nil?

            whole = VBlank::Audio::Pan::SHARE_FULL
            raise ArgumentError, "a pan with neither side whole" unless [pan.left, pan.right].max == whole
            return 0 if VBlank::Audio::Pan.centered?(pan)

            pan.left < whole ? LANE_PAN_LEFT | (pan.left << 1) | 1 : (pan.right << 1) | 1
          end

          LANE_PAN_LEFT = 0x80 # In a lane's pan, set where the side turned down is the left

          # +volume+ as each side hears it where +pan+ (CompactSongs.lane_pan) puts it, the left's and the right's: as
          # the program works them out, the far side's to the nearest step (Audio::Pan).
          def self.lane_sides(volume, pan)
            return [volume, volume] if pan.zero?

            far = ((volume * ((pan << 1) & 0xFC)) + 0x80) >> 8
            pan.anybits?(LANE_PAN_LEFT) ? [far, volume] : [volume, far]
          end

          # Whether a recorded part pans, so the program tells each voice its two sides apart.
          def pans?
            return @pans unless @pans.nil?

            @pans = CompactSongs.recorded_parts_pan?(@songs)
          end

          # Whether a recorded part of +songs+ pans (#pans?).
          def self.recorded_parts_pan?(songs)
            songs.any? { |song| song.voices.any? { |part| part_pans?(part) } }
          end

          # Whether a note of a square, wave or noise part of +songs+ plays from one speaker alone, so the
          # program reads each note's side (### Sides and volumes of the console's voices).
          def self.voice_parts_pan?(songs)
            songs.any? do |song|
              song.voices.any? do |part|
                IR::Tunes.part_kind(part) != :recorded && part.events.any? { |event| event[1].positive? && IR::Tunes.note_side(part, event) }
              end
            end
          end

          # Whether +part+ plays a recording and a note of it sits off the middle.
          def self.part_pans?(part)
            IR::Tunes.part_kind(part) == :recorded && part.events.any? { |event| !lane_pan(part, event).to_i.zero? }
          end

          # Whether a recorded part has a note heard as a rest (CompactSongs.note_silent?), so the program knows one.
          def any_silent_notes? = CompactSongs.recorded_parts_silent?(@songs)

          # Whether a recorded part of +songs+ has a note heard as a rest (#any_silent_notes?).
          def self.recorded_parts_silent?(songs)
            songs.any? { |song| song.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded && part.events.any? { |event| note_silent?(part, event) } } }
          end

          # Whether a recorded part glides, so the program has what moves one.
          def glides? = CompactSongs.recorded_parts_glide?(@songs)

          # Whether a recorded part of +songs+ glides (#glides?).
          def self.recorded_parts_glide?(songs)
            songs.any? { |song| song.voices.any? { |part| IR::Tunes.part_kind(part) == :recorded && part.events.any? { |event| IR::Tunes.glides?(event) } } }
          end

          # Whether a recorded note has an envelope, and whether one has a shape, so the program steps
          # its level every frame and keeps every place the mixer has, as a note falling away holds one.
          def enveloped? = @rows.keys.any? { |row| CompactSongs.row_field(row, :envelope_kept) }
          def shaped? = recording_envelopes.any? { |envelope| envelope&.shape }

          # Where the recorded table is, laid out from +origin+.
          def recorded_at(origin) = layout(origin).recorded_at

          # Whether a note is held swelling under the music volume, so the swell table is laid out
          # (### Fades, above).
          def swells? = @follows_level && !CompactSongs.swelling_voices(@songs.select.with_index { |_, number| @tunes[number] }).empty?

          # The voices +tunes+ (songs, not sound effects) hold a swelling note on under the music
          # volume, by number (DSPWrites::CHANNEL_VOICES): the first two square parts' and the noise
          # part's, where a note of the part swells by itself and does not slide.
          def self.swelling_voices(tunes)
            tunes.flat_map do |song|
              squares = song.voices.select { |part| IR::Tunes.part_kind(part) == :square }
              song.voices.filter_map do |part|
                voice = case IR::Tunes.part_kind(part)
                        when :noise then DSPWrites::NOISE_VOICE
                        when :square then squares.index { |square| square.equal?(part) }.then { |at| at if at < DSPWrites::SQUARE_VOICES.size }
                        end
                voice if voice && part.events.any? { |event| event[1].positive? && held_swell?(part, event) }
              end
            end.uniq
          end

          # Whether +part+'s note +event+ is held swelling under the music volume
          # (Reference::Player#hold_swell_under_level).
          def self.held_swell?(part, event)
            IR::Tunes.said_fade(part, event)&.swells_by_itself? && !VBlank::Audio::PitchSlide.moves?(IR::Tunes.said_slide(part, event))
          end

          # The swell table's bytes: each row's step (### Fades, above).
          def swell_bytes = swells? ? @rows.keys.map { |row| CompactSongs.held_swell_step(row) } : []

          # Where the swell table is, laid out from +origin+.
          def swells_at(origin) = layout(origin).swells_at

          # The step a pitch table +row+'s note swells at as the music volume holds it: its fade's,
          # where it swells by itself and does not slide; nought for any other.
          def self.held_swell_step(row)
            fade = row_field(row, :fade)
            slide = row_field(row, :slide)
            fade&.swells_by_itself? && !VBlank::Audio::PitchSlide.moves?(slide) ? fade.step : 0
          end

          # Whether a song's square part, in a game that sets the music volume, has a note or rest that
          # changes by itself (### Fades, above), which the program does not hold at the music volume.
          def changes_alone? = @follows_level && CompactSongs.squares_change_alone?(@songs.select.with_index { |_, number| @tunes[number] })

          # Whether a square part of +tunes+ has a note or rest that changes by itself (#changes_alone?).
          def self.squares_change_alone?(tunes)
            tunes.any? { |song| song.voices.any? { |part| IR::Tunes.part_kind(part) == :square && changes_alone?(part) } }
          end

          # Whether a noise part's hit swells in (DSPWrites.hit_envelope), so the program writes a hit's
          # rising gain.
          def drum_swells? = CompactSongs.drums_swell?(@songs)

          # Whether a song's wave or noise part has a note at another volume than its part's, in a
          # game that sets the music volume, so the program reads each note's volume (NOTE_VOLUME).
          def note_volumes? = @follows_level && CompactSongs.note_volumes?(@songs.select.with_index { |_, number| @tunes[number] })

          # Whether a wave or noise part of +tunes+ has such a note (.note_volumes_in?).
          def self.note_volumes?(tunes) = tunes.any? { |song| song.voices.any? { |part| note_volumes_in?(part) } }

          # Whether +part+ is a wave or noise part with a note at another volume than its own.
          def self.note_volumes_in?(part)
            %i[wave noise].include?(IR::Tunes.part_kind(part)) &&
              part.events.any? { |event| event[1].positive? && event[3] && event[3] != part.volume }
          end

          # Whether a square, wave or noise part has a note that sounds nothing (.note_unsounding?).
          def unsounding_notes? = CompactSongs.unsounding_notes?(@songs)

          # The same of +songs+, without the build that lays them out.
          def self.unsounding_notes?(songs)
            songs.any? do |song|
              song.voices.any? do |part|
                IR::Tunes.part_kind(part) != :recorded && part.events.any? { |event| note_unsounding?(part, event) }
              end
            end
          end

          # Whether a sound effect keeps its voices through its rests (`keeps_voices:`).
          def kept_voices? = @songs.any?(&:keeps_voices)

          # Whether a noise part of +songs+ has a hit that swells in (#drum_swells?).
          def self.drums_swell?(songs)
            songs.any? do |song|
              song.voices.any? do |part|
                IR::Tunes.part_kind(part) == :noise &&
                  part.events.any? { |event| event[1].positive? && IR::Tunes.said_fade(part, event)&.swells_by_itself? }
              end
            end
          end

          # How each part of a song stands as the song starts, laid out from +origin+: what the sound
          # unit's program (Runtime::SoundProgram, "A song switched to") copies in as it switches songs
          # rather than reading each part's stream then. +stream+ is where the part reads next: past
          # its first wait, and where that wait is nought (the part has an event on the song's first
          # frame) past the commands before the event too, as the program reads them ahead of the
          # event. +left+ is the first wait, +level+ and +envelope+ what those commands set (nought
          # where none did), +channel+, +own_volume+ and +loudness+ the part's row, and +event+ the
          # event due on the first frame: :rest, a pitch table row, or nil for none.
          PartOpening = Data.define(:stream, :left, :level, :envelope, :channel, :own_volume, :loudness, :event, :unsounding)

          # Each song's PartOpenings, in the order the player numbers the songs, laid out from +origin+,
          # as far as the last song that is not a sound effect: no effect is ever switched to, and one
          # before that last song has none.
          def openings_at(origin)
            layout(origin).parts.first(switched_parts.size).each_with_index.map do |parts, number|
              next [] unless @tunes[number]

              parts.reject { |placed| placed.part.lane }.map { |placed| opening(placed_stream(placed.part, placed.at), placed) }
            end
          end

          # Each song's parts, in the order the player numbers the songs, as far as the last song that
          # is not a sound effect (#openings_at); a sound effect's none.
          def switched_parts
            switched = (@tunes.rindex(true) || -1) + 1
            @parts.first(switched).each_with_index.map { |parts, number| @tunes[number] ? parts : [] }
          end

          # Where the pitch table is, laid out from +origin+.
          def rows_at(origin) = layout(origin).rows_at

          # How many bytes the songs take, wherever they are laid out.
          def size = layout(0).scripts_at + script_size

          private

          def script_size = @scripts.sum(&:size)

          # Whether square +part+'s events say their envelope (### Fades, above).
          def says_envelope?(part) = CompactSongs.square_fades?(part) || (@follows_level && CompactSongs.changes_alone?(part))

          # A placed part's PartOpening, its stream's +bytes+ as placed: its first wait read, and
          # where that is nought the commands before its first event, as the program's voices_part
          # reads them.
          def opening(bytes, placed)
            at = placed.at
            left, read = wait_read(bytes, 0)
            level = envelope = 0
            volume = placed.part.own_volume
            event = nil
            if left.zero?
              loop do
                case bytes[read]
                when VOLUME then level = bytes[read + 1]
                                 read += 2
                when ENVELOPE then envelope = bytes[read + 1]
                                   read += 2
                when PAN then read += 3
                when LOOP then read = bytes[read + 1] + (bytes[read + 2] << 8) - at
                when NOTE_VOLUME then volume = bytes[read + 1]
                                      read += 2
                else break
                end
              end
              unsounding = bytes[read] == SILENT
              at_row = read + (unsounding ? 1 : 0)
              event = case bytes[at_row]
                      when STOP then nil
                      when REST then :rest
                      when LONG_ROW then ROW_LIMIT + bytes[at_row + 1]
                      else bytes[at_row]
                      end
            end
            PartOpening.new(stream: at + read, left: left, level: level, envelope: envelope, channel: placed.part.channel,
                            own_volume: volume, loudness: placed.loudness_at, event: event,
                            unsounding: unsounding || false)
          end

          # A placed lane's LaneOpening, its stream's +bytes+ placed at +at+: its first wait read, and
          # where that is nought its first event, as the program's read_lane reads one.
          def lane_opening(bytes, at)
            program = Runtime::SoundProgram
            left, read = wait_read(bytes, 0)
            return LaneOpening.new(due: 0, row: nil, level: 0, stream: at + read, left: left - 1, stopped: false, pan: 0) if left.positive?

            level = pan = 0
            due = program::LANE_PLAYS_NOTE
            loop do
              case bytes[read]
              when VOLUME then level = bytes[read + 1]
                               read += 2
              when LANE_PAN then pan = bytes[read + 1]
                                 read += 2
              when LOOP then read = bytes[read + 1] + (bytes[read + 2] << 8) - at
              when GLIDE, GLIDE_LOUD, SILENT then due = bytes[read]
                                                  read += 1
              else break
              end
            end
            row = nil
            case bytes[read]
            when STOP then return LaneOpening.new(due: 0, row: nil, level: level, stream: at + read, left: 0, stopped: true, pan: pan)
            when REST then due = program::LANE_PLAYS_REST
            when LONG_ROW then row = ROW_LIMIT + bytes[read += 1]
            else row = bytes[read]
            end
            left, read = wait_read(bytes, read + 1)
            LaneOpening.new(due: due, row: row, level: level, stream: at + read, left: left - 1, stopped: bytes[read] == STOP, pan: pan)
          end

          # The wait at +read+ in a stream's +bytes+, and where the bytes after it are.
          def wait_read(bytes, read)
            return [bytes[read], read + 1] unless bytes[read] == LONG_WAIT

            [bytes[read + 1] | (bytes[read + 2] << 8), read + 3]
          end

          # Song number +number+'s script, an effect's (### Scripts, above), as the interpreter plays it
          # (Reference::Player#play_effect_frame): its first frame's events, and those of each later
          # frame before its end; the end on its last frame, or its second if it lasts none.
          # A recorded part's event names its lane in place of a voice (EVENT_LANE): +lane+ is the
          # effect's first.
          def effect_script(number, lane)
            program = Runtime::SoundProgram
            song = @songs.fetch(number - 1)
            channels = @parts.fetch(number - 1).map(&:channel)
            ends = [song.total_frames, 1].max
            due = Hash.new { |frames, frame| frames[frame] = [] }
            song.voices.each_with_index do |part, index|
              level = envelope = pan = 0
              channel = channels.fetch(index)
              plays_on = channel ? channel - 1 : EVENT_LANE | lane
              lane += 1 unless channel
              part.events.each_with_index do |event, at|
                sound = CompactSongs.with_slide_steps(event_sound(song, part, event), part, channel || 0)
                level = sound.level || level
                envelope = channel ? sound.envelope || envelope : sound.prefix.to_i # a recorded part's has no fade
                pan = sound.pan || pan
                frame = event.first
                next unless frame.zero? || frame < song.total_frames

                row = sound.pitch ? @rows.fetch(sound.row) : 0
                kind = (index << 1) | event_flags(song, sound, channel)
                above = row >> 8
                above |= CompactSongs.script_glide(event, sound) if pans? && !channel
                due[frame] << [kind, plays_on, row & 0xFF, above, level, pans? && !channel ? pan : envelope]
              end
            end
            steps = ([0] + due.keys).uniq.sort
            steps.each_with_index.flat_map do |frame, at|
              idle = (steps[at + 1] || ends) - frame - 1
              voices = due[frame].reject { |event| event[1].anybits?(EVENT_LANE) }.map { |event| 1 << event[1] }.reduce(0, :|)
              [due[frame].size, voices, *due[frame].flatten, idle & 0xFF, idle >> 8]
            end + [program::SCRIPT_END]
          end

          # What a script's event of +song+ whose sound is +sound+ says in its kind, beside its
          # part's number (Runtime::SoundProgram, "EVENT_SOUNDS"). +channel+ is nil for a recorded
          # part's, whose note at nought its own byte tells (#script_glide).
          def event_flags(song, sound, channel)
            program = Runtime::SoundProgram
            return sound.pitch ? program::EVENT_SOUNDS : 0 unless channel

            unsounding = sound.prefix == SILENT
            flags = if unsounding then program::EVENT_UNSOUNDING
                    else sound.pitch ? program::EVENT_SOUNDS : 0
                    end
            return flags unless song.keeps_voices && flags != program::EVENT_SOUNDS

            flags | program::EVENT_KEPT
          end

          # Every part of +song+ (a Part each), with the channel the interpreter's player names it by.
          #
          # A sound effect's parts are their events as written, played once from the effect's first
          # frame (Reference::Player#play_effect_frame), with no time round.
          def encode_song(song, effect: false)
            squares = 0
            lanes = 0
            passes = effect ? song.voices.map { |part| EffectPass.new(first: part.events, again: []) } : IR::Tunes.loop_passes(song)
            song.voices.zip(passes).map do |part, pass|
              channel = case IR::Tunes.part_kind(part)
                        when :square then squares += 1
                        when :wave then Reference::Player::WAVE_CHANNEL
                        when :noise then Reference::Player::NOISE_CHANNEL
                        end
              encoded = encode_part(part, pass, song, channel: channel || 0, loud: channel.nil? && !effect && @follows_level,
                                                                  volumes: !effect && @follows_level && CompactSongs.note_volumes_in?(part))
              channel ? encoded : encoded.with(channel: nil, lane: (lanes += 1) - 1)
            end
          end

          # A part's events on its own timeline: those of the first time through at their offsets,
          # then those of every time round from the song's end, a time round apart. With +loud+, a
          # song's recorded part in a game that sets the music volume, each event's level is its
          # loudness's number (#loudness_number). With +volumes+, a song's wave or noise part whose
          # notes name volumes in such a game, each note's is given in the stream (NOTE_VOLUME).
          def encode_part(part, pass, song, channel:, loud: false, volumes: false)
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
            sides = timeline.any? { |_, event| event_sound(song, part, event).sides }
            bytes = []
            # A song's lanes start in the middle, and a part at its own volume.
            last = LastSet.new(level: nil, sides: nil, envelope: nil, pan: 0, volume: (part.volume if volumes))
            loop_at = nil
            bytes.concat(wait(timeline.empty? ? 0 : timeline.first.first))
            timeline.each_with_index do |(time, event), index|
              following = timeline[index + 1]
              if index == back_to
                loop_at = bytes.size
                last = last.with(level: :unknown, sides: (:unknown if sides), pan: CompactSongs.part_pans?(part) ? :unknown : 0)
                # The envelope at the way back is the part's last note's, which may not be the one
                # its first time through had there.
                last = last.with(envelope: :unknown) if names_envelopes?(part)
                last = last.with(volume: :unknown) if volumes
              end
              written, last = event_bytes(song, part, event, last, channel, loud: loud)
              bytes.concat(written)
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

          # Whether +part+'s stream names an envelope before its notes: a noise part's fades, and a
          # square part's in a game where a note can fade or swell (#says_envelope?).
          private def names_envelopes?(part)
            kind = IR::Tunes.part_kind(part)
            kind == :noise || (kind == :square && says_envelope?(part))
          end

          # A part's own volume and loudness table's number, where the game sets the music volume. A recorded
          # part has neither: its notes name their loudness (### Recorded parts).
          def part_loudness(part)
            kind = IR::Tunes.part_kind(part)
            return {} unless @follows_level && kind != :recorded

            table = CompactSongs.loudness_table(part, kind, @waves)
            { own_volume: kind == :square ? 0 : part.volume, table: @tables[table] ||= @tables.size }
          end

          # The EventSound of +event+ of +part+ of +song+, whose fade its recorded notes end by (two songs
          # can have the same part).
          def event_sound(song, part, event)
            return @sound_of.call(part, event) if @sound_of
            return CompactSongs.part_sound(part, event, @waves, follows_level: @follows_level) unless IR::Tunes.part_kind(part) == :recorded
            raise ArgumentError, "a recorded part's notes are worked out by the build" unless @recorded

            sound = @recorded.call(part, event, song.note_fade_out)
            # In a game whose notes all sit in the middle a glide that names it, and no volume, moves nothing.
            sound.prefix == GLIDE_LOUD && event[3].nil? && !pans? ? sound.with(prefix: GLIDE) : sound
          end

          # An event of +part+ of +song+'s bytes, and the LastSet after it, for an event that +lasts+ that
          # many frames, its level its loudness's number where +loud+ (#encode_part).
          def event_bytes(song, part, event, last, channel, loud: false)
            sound = CompactSongs.with_slide_steps(event_sound(song, part, event), part, channel)
            sound = sound.with(level: (loudness_number(part, event) if sound.pitch && sound.prefix != SILENT)) if loud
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

            if sound.pan && sound.pan != last.pan
              bytes.push(LANE_PAN, sound.pan)
              last = last.with(pan: sound.pan)
            end
            volume = event[3] || part.volume if last.volume
            if volume && volume != last.volume
              bytes.push(NOTE_VOLUME, volume)
              last = last.with(volume: volume)
            end
            bytes << sound.prefix if sound.prefix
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
