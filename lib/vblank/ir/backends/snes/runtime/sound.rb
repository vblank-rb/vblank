# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # The sound unit, and how the console talks to it. A Super Nintendo's sound is made by a
          # small computer of its own: an SPC700 processor with 64K of memory, and the S-DSP, which
          # mixes eight voices, each playing a recorded sound at the pitch and volume its registers
          # set. The console's processor cannot see any of that memory. All it has are four one-byte
          # mailboxes ($2140-$2143 on its side, $F4-$F7 on the sound unit's): a byte the console
          # writes into one is read by the SPC700, and a byte the SPC700 writes is read by the console.
          #
          # Sending its program. At power-on the SPC700 runs a little program built into the chip,
          # which zeroes its direct page, puts $AA and $BB in the first two mailboxes to signal it is
          # ready, and then takes a program a byte at a time: the console writes the byte into
          # mailbox 1 and its number (the low eight bits of where it is) into mailbox 0, and waits
          # until the SPC700 copies that number back to signal it has the byte. Each command is started
          # by a "kick", a number in mailbox 0 that is not the next byte's: $CC for the first, and
          # after the bytes one past the last byte's number. A last command with nought in mailbox 1
          # gives where to start the program, and the built-in program jumps there. rt_sound_start
          # does all that, once, at power-on, with interrupts held off and the screen's interrupt
          # still off: the last byte's answer lasts only a few of the SPC700's cycles, and an
          # interrupt could miss it. Its waits have no limit — at power-on the built-in program is
          # always there to answer. (fullsnes, "SNES APU Main CPU Communication Port", which has the
          # built-in program.)
          #
          # The program it runs (Sound.driver) does one thing: it waits for mailbox 0 to change, and
          # then does the command the other three hold — today only "write this value into this
          # DSP register" — and copies mailbox 0's new number back to signal it is done. Everything a
          # sound is (which recording, its pitch, its volume, its envelope, key on and key off) is
          # DSP registers, so the console plays every sound by writing them through it.
          #
          # Never losing a frame to sound. rt_sound_write sends one register write and does not wait
          # for it to be done: it waits instead, before sending, for the write before it to have been
          # answered, which takes the SPC700 a few dozen of its cycles. That wait is bounded
          # (PATIENCE tries); a sound unit that has not answered by then has its write dropped and
          # counted in DROPPED, and the game goes on.
          #
          # A note is nine writes (two commands in a game with sound effects, #driver says why), and each still waits for the one before, so parts starting notes
          # together would stand in a game's way. So a game with music queues its writes (QUEUE) and
          # the queue is sent while the game waits for the screen, one write each time the sound
          # unit has answered (#emit_idle_step). A recorded note, or its loudness, is one entry until
          # it reaches the front. Queueing takes a few instructions, and the waiting comes out of
          # time the game was not using. A note then starts later in the frame than the wait it
          # follows, never more than a frame late while the game has time to spare, and always in
          # the order it was asked. What power-on sends goes at once, before any wait.
          #
          # Every routine is reached with JSL and leaves A, X and Y 16 bits wide. Mailboxes 0 and 1
          # are written a byte at a time, since a 16-bit write to $2140 can spoil $2143 on some
          # cartridges (fullsnes); mailboxes 2 and 3 take a 16-bit write, as fullsnes's uploader
          # writes them.
          module Sound
            # Where in the sound unit's memory its program goes: past the direct page, the stack
            # ($0100-$01FF) and nothing else. The sample table and the recordings (Samples) go after
            # it, from the next page, since the DSP finds the table by its page alone.
            DRIVER_AT = 0x0200
            TABLE_AT = 0x0300

            # What the built-in program puts in mailboxes 0 and 1 when it is ready, and the first
            # number the console answers with.
            READY = 0xBBAA
            FIRST_KICK = 0xCC

            # The commands the program knows, in mailbox 1: write a DSP register (mailbox 2 names it,
            # mailbox 3 is its value), and set some of FLG's or KOFF's bits (mailbox 2 holds which,
            # mailbox 3 what they become), leaving the rest as the DSP holds them (DSPWrites, "FLG is
            # shared" and "KOFF is shared").
            WRITE_DSP = 1
            SET_FLAG_BITS = 2
            SET_KEY_OFF_BITS = 3
            # A note told whole (#driver): the pitch of the note coming, and then, with a voice's number
            # in the command's high half, the note itself, or a new loudness for the voice.
            HOLD_PITCH = 8
            WHOLE_NOTE = 9
            VOICE_LOUDNESS = 10
            # ...and in a game with a recording shaped by the chip's own envelope bytes, those of the
            # note coming: ADSR1 and ADSR2, then GAIN.
            HOLD_ENVELOPE = 11
            HOLD_GAIN = 12
            # ...and in a game that loads each scene's recordings (#emit_scene_load_commands): where
            # the bytes go (mailboxes 2 and 3), and then how many turns of three bytes come.
            LOAD_AT = 13
            LOAD_TURNS = 14
            COMMAND_BITS = 0x0F
            VOICE_BITS = 0x70

            # Which command sets bits of which register, and the routine that sends each command.
            SET_BITS_COMMANDS = { DSPWrites::FLAGS => SET_FLAG_BITS, DSPWrites::KEY_OFF => SET_KEY_OFF_BITS }.freeze
            ROUTINES = { WRITE_DSP => "rt_sound_write", SET_FLAG_BITS => "rt_sound_flag_bits",
                         SET_KEY_OFF_BITS => "rt_sound_key_off_bits" }.freeze

            # The SPC700's mailboxes and the DSP's two registers that reach the rest of it: $F2
            # picks a DSP register, and $F3 is its value.
            DSP_ADDRESS = 0xF2
            DSP_DATA = 0xF3
            PORTS = [0xF4, 0xF5, 0xF6, 0xF7].freeze

            # Where the program keeps the last number it answered, in its direct page, and FLG's bits
            # that stay while it works out the new ones.
            LAST_ANSWERED = 0x00
            KEPT_BITS = 0x01
            # ...and the pitch of the note it is about to be told, two bytes.
            NEXT_PITCH = 0x02
            # ...and its envelope's bytes: ADSR1 and ADSR2, then GAIN.
            NEXT_ENVELOPE = 0x04
            NEXT_GAIN = 0x06
            # ...and, loading a scene's recordings, where the next byte goes and how many turns are left.
            LOAD_PLACE = 0x08
            LOAD_LEFT = 0x0A

            # How many times rt_sound_write reads mailbox 0 for the answer to the write before.
            PATIENCE = 256

            # FLG's bit 6: everything the sound unit plays is muted (fullsnes).
            FLAG_MUTE = 0x40

            # ...and where the sound program wakes on its own timer (SoundProgram::TimerClock): it may be part way through
            # a wake when the console asks, so the console waits up to a whole wake. Each look is about 136 master clock
            # cycles (a load, a compare, a decrement and two branches), so 3200 looks are 435,000 cycles: more than a
            # timer's longest wake of 384 samples (670 cycles a sample, 257,000 in all).
            TIMER_PATIENCE = 3200

            LIVE = "rt sound live" # 1 once the program was sent and started
            SENT = "rt sound sent" # The number of the last command sent, in mailbox 0
            DROPPED = "rt sound dropped" # Writes dropped because the sound unit had not answered
            QUEUE_DROPPED = "rt sound queue dropped" # Entries dropped from a full queue the sound unit made no room in (#emit_queue_room_made)

            # The writes waiting to go, in a game with music: a ring of entries, the oldest at
            # QUEUE_HEAD and the next free at QUEUE_TAIL, both as offsets into it, so the two are equal
            # when it is empty. One entry is left free so that full and empty differ. A power of two.
            QUEUE = "rt sound queue"
            QUEUE_HEAD = "rt sound queue head"
            QUEUE_TAIL = "rt sound queue tail"
            QUEUE_ENTRIES = 64
            ENTRY_BYTES = 8
            QUEUE_MASK = (QUEUE_ENTRIES * ENTRY_BYTES) - 1
            ENTRY_COMMAND = 0
            ENTRY_REGISTER = 2
            ENTRY_VALUE = 4
            # An entry that is a recording's whole note, or a new loudness for one: its register is
            # the place's offset and its value the recording's row, and it becomes this many writes
            # where it stood, worked out by the routine named (Recordings), with what its name asks.
            START_NOTE = 4
            NOTE_VOLUME = 5
            NOTE_PITCH = 6
            NOTE_START_WRITES = 9
            NOTE_VOLUME_WRITES = 2
            NOTE_PITCH_WRITES = 2
            VOICE_TOLD = Ractor.make_shareable({ START_NOTE => [NOTE_START_WRITES, "rt_recordings_voice_start"],
                                                 NOTE_VOLUME => [NOTE_VOLUME_WRITES, "rt_recordings_voice_volume"] })
            # ...told whole, where the sound unit's program takes them (#driver).
            VOICE_TOLD_WHOLE = Ractor.make_shareable({ START_NOTE => [2, "rt_recordings_voice_start"],
                                                       NOTE_VOLUME => [1, "rt_recordings_voice_volume"] })
            # ...and in a game with a note that glides, its new pitch.
            VOICE_TOLD_OF_GLIDES = Ractor.make_shareable({ NOTE_PITCH => [NOTE_PITCH_WRITES, "rt_recordings_voice_pitch"] })
            # What a note's start takes more in a game with a recording shaped by the chip's own
            # envelope bytes: a write for ADSR2, or told whole, the two commands that hold the bytes.
            CHIP_ENVELOPE_WRITES = 1
            CHIP_ENVELOPE_COMMANDS = 2
            # ...and in a game with a recorded note off the middle (Recordings::SIDES), told whole, the
            # command ahead of it that gives its two sides.
            SIDES_COMMANDS = 1
            # The room a write leaves in the queue, so an entry at the front can always become its
            # writes (#queue_room adds what a chip envelope takes).
            QUEUE_ROOM = (NOTE_START_WRITES + 1) * ENTRY_BYTES
            QUEUE_TAIL_KEPT = "rt sound queue tail kept"
            # The line ahead of it, in a game with sound effects (#emit_write_ahead), a ring laid out
            # the same way. ASKING_AHEAD is set while an effect plays, FRONT_LEFT counts what is at the
            # front of the queue to go before the next can be moved there, and FORGOTTEN is what an
            # entry becomes that nothing wants any more.
            AHEAD = "rt sound ahead"
            AHEAD_HEAD = "rt sound ahead head"
            AHEAD_TAIL = "rt sound ahead tail"
            AHEAD_ENTRIES = 32
            AHEAD_MASK = (AHEAD_ENTRIES * ENTRY_BYTES) - 1
            ASKING_AHEAD = "rt sound asking ahead"
            FRONT_LEFT = "rt sound front left"
            FORGOTTEN = 7
            FORGET_KEEPS = "rt sound forget keeps"
            AHEAD_TRIES = 16

            # The sound log, for whoever reads a run back: every sound statement the game ran, as the
            # number the lowering gave its entry of the interpreter's log (Lowering::Sound), the
            # last LOG_LENGTH of them in a ring, and how many there have been (16 bits).
            LOG = "rt sound log"
            LOGGED = "rt sound logged"
            LOG_LENGTH = 256
            # Frames still to move the recordings and the music on by, where a wait ends.
            TICKS_LEFT = "rt sound ticks left"
            # Where the sound unit's memory ends for what is sent: its last 64 bytes are where its
            # built-in program is read from (fullsnes, "SNES APU Memory").
            MEMORY_END = 0xFFC0

            R0 = Memory.register(0)
            R1 = Memory.register(1)
            R2 = Memory.register(2)

            module_function

            # The command a DSP write (DSPWrites.for_entry) is sent as: [the command, its first number,
            # its second].
            def command_for(write)
              register, *values = write
              return [WRITE_DSP, register, values.first] unless register == DSPWrites::SET_BITS

              target, mask, bits = values
              [SET_BITS_COMMANDS.fetch(target), mask, bits]
            end

            # +strikes+ for a game whose sound effects are struck inside the frame (Strikes), which
            # sends them ahead, so has a queue and effects too; +interrupts+ where their tempo is counted on a
            # driver's own interrupt (Music#emit_find_first_tick).
            def reserve(memory, queued: false, effects: false, strikes: false, interrupts: false)
              if queued
                memory.reserve_table(QUEUE, QUEUE_ENTRIES * ENTRY_BYTES)
                memory.reserve(QUEUE_HEAD, 2)
                memory.reserve(QUEUE_TAIL, 2)
                memory.reserve(QUEUE_TAIL_KEPT, 2)
                memory.reserve(QUEUE_DROPPED, 2)
              end
              if queued && effects
                memory.reserve_table(AHEAD, AHEAD_ENTRIES * ENTRY_BYTES)
                [AHEAD_HEAD, AHEAD_TAIL, ASKING_AHEAD, FRONT_LEFT, FORGET_KEEPS].each { |name| memory.reserve(name, 2) }
                Strikes.reserve(memory, interrupts: interrupts) if strikes
              end
              memory.reserve(LIVE, 2)
              memory.reserve(SENT, 2)
              memory.reserve(DROPPED, 2)
              memory.reserve(LOGGED, 2)
              memory.reserve_table(LOG, LOG_LENGTH * 2)
              memory.reserve(TICKS_LEFT, 2)
            end

            # Raised when the game's recordings all together do not fit the sound unit's memory: a game
            # whose scenes each play recordings of their own is built again loading them by scene
            # (SNES#build), and any other is refused with these words.
            class DoesNotFit < LoweringError
              # +head+, then what to do about the recordings, +fix+, then +tail+. A game with sounds
              # made with `fm:` is given theirs in place of +fix+ (#for_sounds_of). Sound that does
              # not fit with no word on recordings is +head+ alone.
              def initialize(head, fix = nil, tail = "")
                @parts = [head, fix, tail]
                super(fix ? "#{head}#{fix}.#{tail}" : head)
              end

              # This refusal as the author of +program+ reads it.
              def for_sounds_of(program)
                head, fix, tail = @parts
                return self unless fix

                advice = VBlank::Audio::TwoOperatorSound.smaller_fix(program.walk.select { |node| node.kind == :sample }, fix)
                advice == fix ? self : self.class.new(head, advice, tail)
              end
            end

            # ...one that building the game another way may yet fit (SNES#settings_after).
            class TooBig < DoesNotFit; end

            # Each scene's recordings. The sound unit's memory is all the recordings it can play from,
            # and a game whose recordings together are more than that still fits when they take
            # turns, as its scenes' tiles take turns in video memory (Picture's scene tiles). A
            # recording only one scene plays, and nothing outside it (Lowering::Sound#scene_of_recording), is
            # wanted in the sound unit only while that scene is up. So in a game built loading them by
            # scene (+scenes+, a SceneLoad for each scene with recordings of its own, in the order
            # their recordings come last in +recordings+), what every scene can play goes across at
            # power-on as before, and the table has a row for every recording, each scene's pointing
            # into one stretch after the rest, the scene area. A scene taking over sends its own into
            # that area, over the scene before's (rt_sound_load_scene), and the scene up at power-on
            # has its own sent then. One scene whose own do not fit beside the rest is refused.
            # A game with no scenes taking turns can have modes that do instead, the routines a call
            # through a variable picks (Lowering::Sound#modes_taking_turns): each is a SceneLoad the
            # same way, its recordings sent as that call picks it, and none up at power-on.
            #
            # Sending is through the mailboxes, as at power-on but three bytes a turn, not one: the
            # program the sound unit runs takes them (#emit_scene_load_commands). A voice still
            # playing the scene before's recording would go on reading bytes that are changing under
            # it, so the sound unit lets each such voice go first (KOFF). What the game believes of
            # it does not change: its count runs on as the interpreter's does, the sound gone.
            SceneLoad = Data.define(:scene, :label, :count)

            # What goes across, and where (#image): the bytes sent at power-on from DRIVER_AT, the page
            # the table starts on, where the scene area starts, and each scene's own recordings as the
            # bytes that go there, a whole number of turns of three.
            Image = Data.define(:bytes, :table_at, :scene_area, :scene_bytes) do
              # How much of the sound chip's memory the game uses, counted from its first byte: up to
              # the end of what is sent at power-on, or of the biggest scene's own recordings.
              def chip_bytes = scene_area ? scene_area + scene_bytes.map(&:size).max.to_i : DRIVER_AT + bytes.size
            end

            # The sound chip's memory, all of it, for saying how much of it a game uses. What is sent
            # ends at MEMORY_END.
            MEMORY_BYTES = 0x10000

            # The most bytes of a scene's recordings one section of the cartridge holds: a whole number
            # of turns, well inside a bank, so a scene's own are cut into several where they need it.
            PIECE_BYTES = 3 * 4096
            # About how many of those bytes go across in a frame of the screen's, three a turn of the
            # mailboxes (#emit_scene_load_commands), as the emulator plays it: what a build tells the
            # author a scene change costs (Lowering::Sound#scene_recording_findings).
            BYTES_A_FRAME = 700

            # Everything sent across at power-on, from DRIVER_AT: the program, then from TABLE_AT (or
            # the page after the program, where a program that loads scenes needs more room) the sample
            # table and the recordings, the game's +waves+ and then its own +recordings+
            # (Samples.recording's pairs) last (Samples.image). #sections and #emit are each handed the
            # same lists, since rt_sound_start sends as many bytes as it is given. What does not fit in
            # the sound unit's memory, below the part its built-in program is kept in, is refused.
            #
            # +songs+ (CompactSongs) for a game whose songs play from the sound unit's own program
            # (Lowering::Sound.sound_program?, SoundProgram): they go in after the recordings, and the
            # program is made a second time knowing where. A game whose sounds do not fit with them,
            # below that program's log (SoundProgram::LOG_AT), is refused, and SNES#build builds it again
            # with its songs on the console's own player.
            def image(waves, recordings: [], scenes: nil, whole_notes: false, chip_envelopes: false, sides: false, strikes: false,
                      songs: nil)
              first_own = (Samples::FIRST_WAVE + waves.size + recordings.size - scenes.sum(&:count) if scenes)
              made = lambda do |player|
                driver(whole_notes: whole_notes, chip_envelopes: chip_envelopes, sides: sides,
                       scene_sources_from: first_own, strikes: strikes, player: player).assembled.bytes
              end
              program = made.call(songs && SongsAt.new(rows: 0, levels: songs.follows_level?, effects: songs.effects, scripts: songs.scripts_at(0), first_voices: songs.first_voices, started: songs.started_at(0),
                                                            wobbles: (0 if songs.wobbles?), shapes: (0 if songs.shapes?), openings: songs.openings_at(0),
                                                            fades: songs.fades?, slides: (0 if songs.slides?), alone: songs.changes_alone?,
                                                            swells: (0 if songs.swells?), drum_swells: songs.drum_swells?,
                                                            lanes: SoundProgram.lanes_at(songs, 0), ends: songs.song_ends, sides: (0 if songs.voice_sides?),
                                                            timer: songs.timer, keeps_last: songs.keeps_last, at_rows: songs.at_rows, closes_groups: songs.closes_groups?,
                                                            own_sounds: songs.own_sounds, unsounding_notes: songs.unsounding_notes?, kept_voices: songs.kept_voices?, note_volumes: songs.note_volumes?,
                                                            plays: SoundProgram.plays_at(songs)))
              table_at = [TABLE_AT, (DRIVER_AT + program.size + 0xFF) & ~0xFF].max
              padding = Array.new(table_at - DRIVER_AT - program.size, 0)
              unless scenes
                table = Samples.image(table_at, waves, recordings)
                refuse_sounds_too_big!(table_at, table.size) if table_at + table.size > MEMORY_END
                return Image.new(bytes: program + padding + table, table_at: table_at, scene_area: nil, scene_bytes: []) unless songs

                songs_at = table_at + table.size
                songs_end = SoundProgram.songs_end(songs.lanes?, shaped: songs.shaped?, plays: songs.plays?)
                refuse_songs_too_big!(table_at - DRIVER_AT, table.size, songs.size, songs_end: songs_end) if songs_at + songs.size > songs_end
                placed = made.call(SongsAt.new(rows: songs.rows_at(songs_at), levels: songs.follows_level?,
                                              effects: songs.effects, scripts: songs.scripts_at(songs_at), first_voices: songs.first_voices, started: songs.started_at(songs_at),
                                              wobbles: (songs.wobbles_at(songs_at) if songs.wobbles?),
                                              shapes: (songs.shapes_at(songs_at) if songs.shapes?), openings: songs.openings_at(songs_at),
                                              fades: songs.fades?, slides: (songs.slides_at(songs_at) if songs.slides?),
                                              alone: songs.changes_alone?, swells: (songs.swells_at(songs_at) if songs.swells?),
                                              drum_swells: songs.drum_swells?, lanes: SoundProgram.lanes_at(songs, songs_at), ends: songs.song_ends,
                                              sides: (songs.sides_at(songs_at) if songs.voice_sides?), timer: songs.timer,
                                              keeps_last: songs.keeps_last, at_rows: songs.at_rows, closes_groups: songs.closes_groups?,
                                              own_sounds: songs.own_sounds, unsounding_notes: songs.unsounding_notes?, kept_voices: songs.kept_voices?, note_volumes: songs.note_volumes?,
                                                            plays: SoundProgram.plays_at(songs)))
                raise ArgumentError, "the sound program changed its length" unless placed.size == program.size

                return Image.new(bytes: placed + padding + table + songs.bytes_at(songs_at), table_at: table_at, scene_area: nil,
                                 scene_bytes: [])
              end

              raise ArgumentError, "songs on the sound program with recordings loaded by scene" if songs

              laid = Samples.image_with_scenes(table_at, waves, recordings, scenes.map(&:count))
              refuse_shared_sounds_too_big!(table_at, laid.bytes.size) if table_at + laid.bytes.size > MEMORY_END
              groups = laid.scene_bytes.map { |bytes| bytes + Array.new(-bytes.size % 3, 0) }
              scenes.zip(groups).each do |scene, bytes|
                next if laid.scene_area + bytes.size <= MEMORY_END

                refuse_scene_sounds_too_big!(scene.scene, table_at, laid.scene_area + bytes.size - table_at)
              end
              Image.new(bytes: program + padding + laid.bytes, table_at: table_at, scene_area: laid.scene_area, scene_bytes: groups)
            end

            def refuse_sounds_too_big!(table_at, size)
              raise TooBig.new("This game's sounds take #{size} bytes of the Super Nintendo's sound memory. " \
                               "There is room for #{MEMORY_END - table_at} bytes. A recording that holds from a " \
                               "point keeps its held part up to 16 times over. To fix this, ",
                               "use shorter recordings, record them at a lower rate, or make each held part a " \
                               "multiple of 16 samples long",
                               " You can also play each recording from one scene only. In a game with no scenes, " \
                               "you can play each recording from one routine that `call mode` picks. Then each " \
                               "scene or routine puts its recordings into the sound memory when it starts, and only " \
                               "one at a time must fit.")
            end

            # A game whose songs go into the sound memory beside its program and its recordings
            # (#image's +songs+), and do not fit there: each part's size, +program+ bytes counted from
            # DRIVER_AT to the page the recordings start on, and the songs to end by +songs_end+
            # (SoundProgram.songs_end).
            def refuse_songs_too_big!(program, recordings, songs, songs_end: SoundProgram::LOG_AT)
              raise TooBig.new("This game's sound does not fit in the Super Nintendo's sound memory. The sound program " \
                               "uses #{program} bytes. The recordings use #{recordings} bytes. The songs " \
                               "use #{songs} bytes. The total is #{program + recordings + songs} bytes, but the sound memory has " \
                               "room for #{songs_end - DRIVER_AT} bytes. To fix this, make the songs shorter or use fewer songs. " \
                               "You can also ", "use shorter recordings")
            end

            # The recordings every scene can play, in a game loading the rest by scene, which do not fit
            # even before any scene's own.
            def refuse_shared_sounds_too_big!(table_at, size)
              raise DoesNotFit.new("The recordings that more than one scene plays, or that the game plays outside its " \
                                   "scenes or in a song, take #{size} bytes of the Super Nintendo's sound memory. " \
                                   "There is room for #{MEMORY_END - table_at} bytes. These recordings stay in the " \
                                   "sound memory for all of the game. To fix this, ",
                                   "use shorter recordings, record them at a lower rate, or play each one in one scene only")
            end

            # One scene (or mode, Lowering::Sound#modes_taking_turns) whose own recordings, beside those
            # every one plays, do not fit.
            def refuse_scene_sounds_too_big!(routine, table_at, size)
              named = turn_name(routine)
              word = turn_word(routine)
              starts = IR::Modes.scene_func?(routine) ? "the scene starts" : "`call mode` picks the routine"
              raise DoesNotFit.new("The #{named} plays recordings that take #{size} bytes of the Super " \
                                   "Nintendo's sound memory. This count includes the recordings that stay in the " \
                                   "sound memory for all of the game. There is room for #{MEMORY_END - table_at} bytes. " \
                                   "A #{word}'s own recordings go into the sound memory when #{starts}, so the " \
                                   "recordings of one #{word} must fit. To fix this, ",
                                   "use shorter recordings in the #{named}, record them at a lower rate, or play some " \
                                   "of them in a different #{word}")
            end

            # The scene whose routine is +routine+, as the author wrote its name (`:cave`).
            def scene_name(routine) = IR::Modes.strip_scene_prefix(routine).to_sym.inspect

            # A routine keeping recordings of its own as the author knows it: `scene :cave`, or for a
            # mode (Lowering::Sound#modes_taking_turns), `routine :cave`.
            def turn_name(routine) = "#{turn_word(routine)} #{scene_name(routine)}"

            def turn_word(routine) = IR::Modes.scene_func?(routine) ? "scene" : "routine"

            # Where a sound program's songs are in the sound unit's memory: the pitch table
            # (CompactSongs#bytes_at); whether the game sets the music volume (+levels+); and its
            # sound effects (EffectPlan), and where their scripts are (+scripts+, each one's,
            # CompactSongs#scripts_at), and the voices each one's first step plays on
            # (+first_voices+, CompactSongs#first_voices), and what its first step leaves
            # (+started+, CompactSongs#started_at); and how each song's parts stand as it starts
            # (+openings+, CompactSongs#openings_at). +alone+, +swells+ and +drum_swells+ are
            # CompactSongs#changes_alone?, where the swell table is (#swells_at) and #drum_swells?.
            # +lanes+ is the songs' recorded parts (SoundProgram::LanesAt), nil in a game with none,
            # and +ends+ CompactSongs#song_ends, nil in a game whose songs all come round. +sides+
            # is where the side table is (CompactSongs#sides_at), nil in a game whose square, wave
            # and noise notes all play from both speakers. +own_sounds+ is the game's own sounds
            # (CompactSongs#own_sounds), which the program makes when asked. +plays+ is the game's
            # own recordings (SoundProgram::PlaysAt), nil in a game with no `play` or `stop`.
            SongsAt = Data.define(:rows, :levels, :effects, :scripts, :first_voices, :started, :wobbles, :shapes, :openings, :fades, :slides,
                                  :alone, :swells, :drum_swells, :lanes, :ends, :sides, :timer, :keeps_last, :at_rows, :closes_groups, :own_sounds,
                                  :unsounding_notes, :kept_voices, :note_volumes, :plays) do
              def initialize(rows:, levels:, effects:, scripts:, first_voices:, started:, wobbles:, shapes:, openings:, fades: false,
                             slides: nil, alone: false, swells: nil, drum_swells: false, lanes: nil, ends: nil, sides: nil, timer: nil, keeps_last: false,
                             at_rows: false, closes_groups: false, own_sounds: [], unsounding_notes: false, kept_voices: false,
                             note_volumes: false, plays: nil) = super

              # Whether places are counted off at each blank: the songs' recorded parts', or the
              # game's own recordings'.
              def places_counted? = !lanes.nil? || !plays.nil?
            end

            # A note told whole. The two chips talk a byte at a time, and a note is nine registers, so
            # a chord of seven is sixty-three turns of the mailbox the game has to wait for, and in a
            # game with no time to spare they fall behind what the music is doing. In a game with sound
            # effects, which have to answer a press, the sound unit's program does that work itself,
            # as a console game's own sound program does: told the pitch, and then a voice, a
            # recording and a loudness, it writes the nine registers, and the game has sent two
            # turns. A note's loudness, which changes every frame, is one turn and not two.
            #
            # The program the SPC700 runs once it has been sent. +whole_notes+ is one that takes them,
            # and +chip_envelopes+ one that is told each note's envelope bytes first. +scene_sources_from+
            # is the first source number of the recordings scenes load (#image), in a game that loads
            # them, whose program then takes them (#emit_scene_load_commands).
            #
            # With +strikes+ (Strikes) it keeps a clock and a list of commands for later: each command
            # is copied out of the mailboxes and done as a routine ("dispatch"), whose end returns
            # rather than answering, so the list can do one later the same way.
            #
            # With +player+ (a SongsAt) it plays the songs itself, woken by the blank's mark (SoundProgram).
            def driver(whole_notes: false, chip_envelopes: false, sides: false, scene_sources_from: nil, strikes: false, player: nil)
              ports = PORTS
              if (whole_notes || strikes) && SoundProgram.takes_effect_bits?(player)
                raise ArgumentError, "the sound program takes effect asks only without whole notes and strikes"
              end

              told = strikes ? Strikes::COMMAND_COPY : ports # where a command's three numbers are read
              past_key_off = if whole_notes then "whole"
                             elsif player then "frame_command"
                             else "answer"
                             end
              spc = SPC700.new(origin: DRIVER_AT)
              spc.instance_eval do
                mov :a, direct(ports[0]) # the number the console started it with
                mov direct(LAST_ANSWERED), :a
                if player&.timer # and the blank counter it started with ("### The blank counter")
                  and_ :a, imm(0xF0)
                  mov direct(SoundProgram::BLANK_LAST), :a
                  mov direct(SoundProgram::BLANK_OWED), imm(0)
                  mov direct(SoundProgram::TICK_HELD), imm(0)
                  mov direct(SoundProgram::TURN_MORE_HELD), imm(0)
                end
              end
              SoundProgram.emit_log_start(spc, ends: !player.ends.nil?) if player
              SoundProgram.emit_places_start(spc) if player&.places_counted?
              SoundProgram.emit_turns_heard_start(spc) if player&.plays
              Strikes.emit_timer_start(spc) if strikes
              spc.instance_eval do
                label "wait"
                if player&.timer
                  # The timer is read before the mailbox, so a tick is found within one turn of this
                  # loop of when it fell (SoundProgram, "The sound unit's own timer"). Its wake
                  # comes after one look at mailbox 0 (SoundProgram.emit_turn_taken, "turn_wake").
                  mov :a, direct(Strikes::TIMER_0_COUNTER) # read, and so cleared
                  beq "wait_timer_idle"
                  mov direct(SoundProgram::TICK_HELD), :a
                  jmp "turn_wake"
                  label "wait_timer_idle"
                  if player.places_counted? # no tick is due: the blank's work, after the words it brought
                    SoundProgram.emit_phase_mark(self, :blank_owing)
                    call "blank_mixed_owed"
                    SoundProgram.emit_phase_mark(self, :blank_owed)
                  end
                  label "wait_mailbox_read"
                  mov :a, direct(ports[0])
                  cmp :a, direct(LAST_ANSWERED)
                  beq "wait"
                  SoundProgram.emit_blank_told(self, mixes: player.places_counted?)
                end
                if strikes
                  mov :a, direct(Strikes::TIMER_0_COUNTER) # read, and so cleared
                  beq "wait_mailbox"
                  call "strikes_clock"
                  label "wait_mailbox"
                end
                unless player&.timer # (the timer's wait has read it)
                  mov :a, direct(ports[0])
                  cmp :a, direct(LAST_ANSWERED)
                  beq "wait"
                end
                mov direct(LAST_ANSWERED), :a
                if strikes
                  # Answered as soon as the command is copied, so the console sets out the next one
                  # while this one is done; the next is read only once this one is.
                  mov direct(told[1]), direct(ports[1])
                  mov direct(told[2]), direct(ports[2])
                  mov direct(told[3]), direct(ports[3])
                  mov direct(ports[0]), :a
                  call "strikes_mailbox"
                  bra "wait"
                  label "dispatch" # A the command, its numbers in Strikes::COMMAND_COPY
                else
                  if player&.timer # whether more of the blank's turns follow, before this one is answered
                    mov :a, direct(ports[1])
                    if player.at_rows
                      cmp :a, imm(SoundProgram::ROW_SONG)
                      bne "wait_not_row_song"
                      jmp "row_song"
                      label "wait_not_row_song"
                    end
                    and_ :a, imm(SoundProgram::TURN_MORE)
                    mov direct(SoundProgram::TURN_MORE_HELD), :a
                  end
                  if SoundProgram.takes_effect_bits?(player)
                    bbc direct_bit(ports[1], SoundProgram::EFFECT_BITS_BIT), "wait_command"
                    jmp "effect_bits" # the pass's asks, taken in at once (SoundProgram#emit_effect_bits_taken)
                    label "wait_command"
                  end
                  if player&.at_rows && !player.timer
                    bbc direct_bit(ports[1], SoundProgram::ROW_SONG_BIT), "wait_command_song"
                    jmp "row_song" # a song asked at a screen row (SoundProgram#emit_wake)
                    label "wait_command_song"
                  end
                  mov :a, direct(ports[1])
                  and_ :a, imm(0xFF ^ SoundProgram::TURN_MORE) if player&.timer
                end
                cmp :a, imm(WRITE_DSP)
                bne "flag_bits"
                mov direct(DSP_ADDRESS), direct(told[2])
                mov direct(DSP_DATA), direct(told[3])
                bra "answer"
                label "flag_bits"
                cmp :a, imm(SET_FLAG_BITS)
                bne "key_off_bits"
                mov direct(DSP_ADDRESS), imm(DSPWrites::FLAGS)
                bra "set_bits"
                label "key_off_bits"
                cmp :a, imm(SET_KEY_OFF_BITS)
                bne(scene_sources_from ? "scene_loads" : past_key_off)
                mov direct(DSP_ADDRESS), imm(DSPWrites::KEY_OFF)
                label "set_bits"
                mov :a, direct(told[2]) # which bits change
                eor :a, imm(0xFF)
                and_ :a, direct(DSP_DATA) # the register's other bits, as the DSP holds them
                mov direct(KEPT_BITS), :a
                mov :a, direct(told[3])
                and_ :a, direct(told[2]) # the new bits
                or_ :a, direct(KEPT_BITS)
                mov direct(DSP_DATA), :a
                label "answer"
                if strikes
                  ret
                else
                  mov :a, direct(LAST_ANSWERED)
                  mov direct(ports[0]), :a
                  player&.timer ? (jmp "turn_done") : (bra "wait") # a tick held while the turn came in wakes now
                end
                if scene_sources_from
                  label "scene_loads"
                  cmp :a, imm(LOAD_AT)
                  bne "scene_loads_turns"
                  jmp "load_at"
                  label "scene_loads_turns"
                  cmp :a, imm(LOAD_TURNS)
                  bne past_key_off
                  jmp "load_turns"
                end
              end
              emit_whole_note_commands(spc, chip_envelopes: chip_envelopes, sides: sides, told: told) if whole_notes
              SoundProgram.emit_player(spc, rows_at: player.rows, levels: player.levels, plan: player.effects,
                                             scripts: player.scripts, first_voices: player.first_voices, started: player.started, wobbles_at: player.wobbles, shapes_at: player.shapes, openings: player.openings,
                                             fades: player.fades, slides_at: player.slides, alone: player.alone, swells_at: player.swells,
                                             drum_swells: player.drum_swells, lanes: player.lanes, ends: player.ends, sides_at: player.sides,
                                             unsounding_notes: player.unsounding_notes, kept_voices: player.kept_voices,
                                             note_volumes: player.note_volumes,
                                             timer: player.timer, keeps_last: player.keeps_last, at_rows: player.at_rows,
                                             closes_groups: player.closes_groups, own_sounds: player.own_sounds, plays: player.plays) if player
              emit_scene_load_commands(spc, scene_sources_from, returns: strikes, told: told) if scene_sources_from
              Strikes.emit_routines(spc) if strikes
              spc
            end

            # What the sound unit does with a scene's recordings. LOAD_AT names where the bytes go
            # (mailboxes 2 and 3), and lets go every voice reading a recording a scene loads (its
            # source +sources_from+ or past), so none plays bytes that are about to change. LOAD_TURNS
            # gives how many turns come (mailboxes 2 and 3), answers, and takes them: at each turn
            # mailbox 0 changes, mailboxes 1 to 3 hold the next three bytes, and the answer is sent as
            # soon as they are read, so the console fetches the next three while they are stored.
            # The next byte's place is a word of the direct page and Y (stored through [place]+Y), and
            # Y is folded into the word before it can go round. The last turn's answer is the
            # command's, and the place is kept, so a scene cut into pieces goes on where it was.
            #
            # A turn is some seventy of the SPC700's cycles, and the SPC700 runs at about a million
            # cycles a second, so a frame of the screen's takes a few hundred turns (BYTES_A_FRAME).
            # The console's side of a turn is shorter, and mostly done while the SPC700 stores.
            # +returns+ for a program that does each command as a routine (#driver's +strikes+); its
            # clock does not move while the turns come, so a note on its list waits until they end.
            def emit_scene_load_commands(spc, sources_from, returns: false, told: PORTS)
              ports = PORTS
              dsp = DSPWrites
              fold = lambda do
                spc.instance_eval do
                  mov :a, :y
                  clrc
                  adc :a, direct(LOAD_PLACE)
                  mov direct(LOAD_PLACE), :a
                  mov :a, direct(LOAD_PLACE + 1)
                  adc :a, imm(0)
                  mov direct(LOAD_PLACE + 1), :a
                  mov :y, imm(0)
                end
              end
              spc.instance_eval do
                label "load_at"
                movw :ya, direct(told[2])
                movw direct(LOAD_PLACE), :ya
                mov direct(KEPT_BITS), imm(0)
                mov :x, imm((7 << 4) | dsp::SOURCE) # voice 7's source register, then each voice down
                label "load_at_voice"
                mov direct(DSP_ADDRESS), :x
                mov :a, direct(DSP_DATA)
                cmp :a, imm(sources_from) # the carry set for a source a scene loads...
                rol direct(KEPT_BITS)     # ...and that voice's bit
                mov :a, :x
                setc
                sbc :a, imm(0x10)
                mov :x, :a
                bpl "load_at_voice"
                mov direct(DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, direct(KEPT_BITS)
                or_ :a, direct(DSP_DATA)
                mov direct(DSP_DATA), :a
                jmp "answer"
                label "load_turns"
                movw :ya, direct(told[2]) # copied: with strikes the command was answered as it was copied
                movw direct(LOAD_LEFT), :ya
                mov :y, imm(0)
                mov :a, direct(LAST_ANSWERED)
                mov direct(ports[0]), :a
                label "load_turn"
                mov :a, direct(ports[0])
                cmp :a, direct(LAST_ANSWERED)
                beq "load_turn"
                mov direct(LAST_ANSWERED), :a
                mov :a, direct(ports[1])
                mov direct_ind_y(LOAD_PLACE), :a
                inc :y
                mov :a, direct(ports[2])
                mov direct_ind_y(LOAD_PLACE), :a
                inc :y
                mov :x, direct(ports[3])
                mov :a, direct(LAST_ANSWERED) # answered: the console sends the next three
                mov direct(ports[0]), :a
                mov :a, :x
                mov direct_ind_y(LOAD_PLACE), :a
                inc :y
                decw direct(LOAD_LEFT)
                beq "load_turns_done"
                cmp :y, imm(0xF0)
                bcc "load_turn"
              end
              fold.call
              spc.bra("load_turn")
              spc.label("load_turns_done")
              fold.call
              returns ? spc.ret : spc.jmp("wait")
            end

            # What the sound unit does with a note told whole, a voice's number being the high half of
            # its command. The registers of a voice sit in order, so each is the one after.
            #
            # With +chip_envelopes+ a note's envelope is the three bytes it was last told to hold
            # (HOLD_ENVELOPE, HOLD_GAIN), written to the voice as they are; without, every note sounds
            # flat out (ADSR off, GAIN fixed at the top) and its loudness is the game's to move.
            #
            # With +sides+ (Recordings::SIDES) a new loudness names each side: the left in mailbox 2 and
            # the right in mailbox 3, where without it mailbox 3 is both. A note's two sides go ahead of
            # it as a new loudness (SIDES_COMMANDS), and the note leaves its volume registers alone, so
            # it is heard from its first sample where it sits.
            def emit_whole_note_commands(spc, chip_envelopes: false, sides: false, told: PORTS)
              ports = told # where the command's numbers are read
              dsp = DSPWrites
              unless [dsp::VOLUME_LEFT, dsp::VOLUME_RIGHT, dsp::PITCH_LOW, dsp::PITCH_HIGH, dsp::SOURCE, dsp::ADSR1] == (0..5).to_a && dsp::GAIN == 7
                raise ArgumentError, "a voice's registers are not in the order the sound program writes them"
              end

              spc.instance_eval do
                label "whole"
                cmp :a, imm(HOLD_PITCH)
                bne "whole_voice"
                mov direct(NEXT_PITCH), direct(ports[2])
                mov direct(NEXT_PITCH + 1), direct(ports[3])
                bra "answer"
                label "whole_voice"
                if chip_envelopes
                  cmp :a, imm(HOLD_ENVELOPE)
                  bne "whole_gain"
                  mov direct(NEXT_ENVELOPE), direct(ports[2])
                  mov direct(NEXT_ENVELOPE + 1), direct(ports[3])
                  jmp "answer"
                  label "whole_gain"
                  cmp :a, imm(HOLD_GAIN)
                  bne "whole_voice_told"
                  mov direct(NEXT_GAIN), direct(ports[2])
                  jmp "answer"
                  label "whole_voice_told"
                end
                mov :x, :a
                and_ :a, imm(COMMAND_BITS)
                cmp :a, imm(VOICE_LOUDNESS)
                beq "whole_loudness"
                mov :a, :x
                and_ :a, imm(VOICE_BITS)
                mov direct(DSP_ADDRESS), :a
                if sides # its two sides came first, as a new loudness
                  inc direct(DSP_ADDRESS)
                else
                  mov direct(DSP_DATA), direct(ports[3])
                  inc direct(DSP_ADDRESS)
                  mov direct(DSP_DATA), direct(ports[3])
                end
                inc direct(DSP_ADDRESS)
                mov direct(DSP_DATA), direct(NEXT_PITCH)
                inc direct(DSP_ADDRESS)
                mov direct(DSP_DATA), direct(NEXT_PITCH + 1)
                inc direct(DSP_ADDRESS)
                mov direct(DSP_DATA), direct(ports[2])
                inc direct(DSP_ADDRESS)
                if chip_envelopes
                  mov direct(DSP_DATA), direct(NEXT_ENVELOPE)
                  inc direct(DSP_ADDRESS)
                  mov direct(DSP_DATA), direct(NEXT_ENVELOPE + 1)
                  inc direct(DSP_ADDRESS)
                  mov direct(DSP_DATA), direct(NEXT_GAIN)
                else
                  mov direct(DSP_DATA), imm(dsp::ADSR_OFF)
                  inc direct(DSP_ADDRESS)
                  inc direct(DSP_ADDRESS)
                  mov direct(DSP_DATA), imm(dsp::FIXED_TOP)
                end
                mov :a, :x
                lsr :a
                lsr :a
                lsr :a
                lsr :a
                mov :x, :a
                mov :a, abs_x("voice_bits")
                mov direct(KEPT_BITS), :a
                eor :a, imm(0xFF)
                mov direct(DSP_ADDRESS), imm(dsp::KEY_OFF)
                and_ :a, direct(DSP_DATA)
                mov direct(DSP_DATA), :a
                mov direct(DSP_ADDRESS), imm(dsp::KEY_ON)
                mov direct(DSP_DATA), direct(KEPT_BITS)
                jmp "answer"
                label "whole_loudness"
                mov :a, :x
                and_ :a, imm(VOICE_BITS)
                mov direct(DSP_ADDRESS), :a
                mov direct(DSP_DATA), direct(sides ? ports[2] : ports[3]) # its left side, or the loudness of both
                inc direct(DSP_ADDRESS)
                mov direct(DSP_DATA), direct(ports[3])
                jmp "answer"
                label "voice_bits"
                data_bytes((0...8).map { |voice| 1 << voice })
              end
            end

            # #image, the sound unit's program taking the commands the runtime's reservations ask for
            # (#driver): the same for what is sent and for what sends it, since the program's length
            # can move the table.
            def image_for(memory, waves, recordings:, scenes:, songs: nil)
              image(waves, recordings: recordings, scenes: scenes, songs: songs, whole_notes: memory.reserved?(AHEAD),
                           chip_envelopes: memory.reserved?(Recordings::CHIP_ENVELOPES),
                           sides: memory.reserved?(Recordings::SIDES), strikes: memory.reserved?(Strikes::FROM_SENT))
            end

            # What is sent across, in the cartridge, for rt_sound_start to send, in pieces of
            # START_PIECE_BYTES or fewer, each a section; and in a game that
            # loads each scene's recordings (+scenes+), each scene's: its own recordings in pieces of
            # PIECE_BYTES or fewer, each a section, and its table (the scene's SceneLoad#label): how
            # many pieces, then a row for each, where it is (three bytes and a nought) and how many
            # turns of three it takes.
            def sections(memory, waves, recordings: [], scenes: nil, songs: nil)
              made = image_for(memory, waves, recordings: recordings, scenes: scenes, songs: songs)
              start = made.bytes.each_slice(START_PIECE_BYTES).each_with_index.map do |piece, number|
                asm = W65816.new(start_piece_label(number))
                asm.label(start_piece_label(number))
                asm.data_bytes(piece)
                asm.section
              end
              start + Array(scenes).zip(made.scene_bytes).flat_map { |scene, bytes| scene_load_sections(scene, bytes) }
            end

            # The most bytes of what goes across at power-on one section of the cartridge holds. Up to
            # the sound unit's whole memory goes then, and a bank of the cartridge holds half of that,
            # so it is cut into pieces, each a section of its own. A whole number of pages, so that
            # the number of a byte in its piece has the same low eight bits as its number in all that
            # is sent, which is what mailbox 0 carries (#emit_start).
            START_PIECE_BYTES = 0x4000

            def start_piece_label(number) = "sound driver piece #{number}"

            def scene_load_sections(scene, bytes)
              named = turn_name(scene.scene)
              holds = W65816::Holding.new(what: "the recordings of the #{named}", fix: "use shorter recordings in the #{named}")
              pieces = bytes.each_slice(PIECE_BYTES).each_with_index.map do |piece, number|
                asm = W65816.new("#{scene.label} piece #{number}", holds: holds)
                asm.label("#{scene.label} piece #{number}")
                asm.data_bytes(piece)
                asm.section
              end
              table = W65816.new(scene.label, holds: holds)
              table.label(scene.label)
              table.data_words(pieces.size)
              pieces.each_with_index do |piece, number|
                table.data_longs("#{scene.label} piece #{number}")
                table.data_bytes(0)
                table.data_words(piece.size / 3)
              end
              [table.section, *pieces]
            end

            # +songs+ for a game with songs, whose player (Music) runs where each wait ends, and
            # +samples+ for one that plays recordings (Recordings), whose count of each moves on there.
            # +counted+ as #emit_start takes it.
            def emit(asm, memory, waves, recordings: [], scenes: nil, songs: false, samples: false, counted: false, compact_songs: nil)
              made = image_for(memory, waves, recordings: recordings, scenes: scenes, songs: compact_songs)
              emit_start(asm, memory, made, counted: counted)
              emit_write(asm, memory, samples)
              emit_log(asm, memory)
              emit_frame(asm, memory, songs, samples)
              emit_scene_load(asm, memory, made.scene_area) if scenes
              Strikes.emit(asm, memory) if memory.reserved?(Strikes::FROM_SENT)
            end

            # rt_sound_load_scene: the recordings of a scene sent into the scene area, R0 (a long
            # address) naming the scene's table (#scene_load_sections), however long it takes; the
            # pass it is called in runs late by that long (#emit_scene_load_commands says how fast it
            # goes). What the queue still holds goes first, so a note asked before the scene changed
            # is not played from the new bytes, then the last command's answer is waited for, and then
            # each piece is sent, three bytes a turn. Its waits have no limit: the sound unit's program
            # is running, and it answers every command.
            def emit_scene_load(asm, memory, area)
              h = Console::SNESHardware
              r3 = Memory.register(3)
              r4 = Memory.register(4)
              asm.label("rt_sound_load_scene")
              if memory.reserved?(QUEUE)
                asm.label("rt_sound_load_scene_drain")
                asm.jsl(asm.long("rt_sound_send_queued"))
                asm.lda(asm.abs(memory[QUEUE_HEAD]))
                asm.cmp(asm.abs(memory[QUEUE_TAIL]))
                asm.bne("rt_sound_load_scene_drain")
                if memory.reserved?(AHEAD)
                  asm.lda(asm.abs(memory[AHEAD_HEAD]))
                  asm.cmp(asm.abs(memory[AHEAD_TAIL]))
                  asm.bne("rt_sound_load_scene_drain")
                end
              end
              asm.sep(0x20)
              asm.label("rt_sound_load_scene_last")
              SoundProgram.emit_turn_answered(asm, memory)
              asm.bne("rt_sound_load_scene_last")
              asm.rep(0x20)
              asm.lda(area)
              emit_load_command(asm, memory, LOAD_AT, "rt_sound_load_scene_at")
              asm.lda(asm.ind_long(R0))
              asm.sta(asm.direct(r3))
              asm.ldy(2)
              asm.sty(asm.direct(r4))
              asm.label("rt_sound_load_scene_piece")
              asm.ldy(asm.direct(r4))
              asm.lda(asm.ind_long_y(R0))
              asm.sta(asm.direct(R1))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(R0))
              asm.sta(asm.direct(R1 + 2))
              asm.iny
              asm.iny
              asm.lda(asm.ind_long_y(R0))
              asm.sta(asm.direct(R2))
              asm.iny
              asm.iny
              asm.sty(asm.direct(r4))
              emit_load_command(asm, memory, LOAD_TURNS, "rt_sound_load_scene_turns")
              asm.ldy(0)
              asm.label("rt_sound_load_scene_turn")
              asm.sep(0x20)
              asm.lda(asm.ind_long_y(R1))
              asm.sta(asm.abs(h::APUIO1))
              asm.rep(0x20)
              asm.iny
              asm.lda(asm.ind_long_y(R1))
              asm.sta(asm.abs(h::APUIO2)) # mailboxes 2 and 3 at once
              asm.iny
              asm.iny
              asm.sep(0x20)
              SoundProgram.emit_turn_sent(asm, memory, "rt_turn_stepped_1")
              emit_await_echo(asm, "rt_sound_load_scene_answer")
              asm.rep(0x20)
              asm.dec(asm.direct(R2))
              asm.bne("rt_sound_load_scene_turn")
              asm.dec(asm.direct(r3))
              asm.bne("rt_sound_load_scene_piece")
              asm.rtl
            end

            # One of the program's load commands, +command+, with A (16 bits) in mailboxes 2 and 3,
            # sent and its answer waited for.
            def emit_load_command(asm, memory, command, echo)
              h = Console::SNESHardware
              asm.sta(asm.abs(h::APUIO2))
              asm.sep(0x20)
              asm.lda(command)
              asm.sta(asm.abs(h::APUIO1))
              SoundProgram.emit_turn_sent(asm, memory, "rt_turn_stepped_2")
              emit_await_echo(asm, echo)
              asm.rep(0x20)
            end

            # Whether rt_sound_frame has nothing to do: no songs or recordings played on the console's own player and no
            # effects struck inside the frame. The pass's wait then does not call it.
            def frame_idle?(memory, songs, samples) = !songs && !samples && !memory.reserved?(AHEAD)

            # rt_sound_frame, where a pass's wait ends: for every frame the pass took, the recordings'
            # count moved on and then the music played (Reference#advance_frame's order: the mix, then
            # the player); and, kept for the pass, which recordings sound then (Recordings). It ends at
            # rt_sound_frame_done, where a checked run stops the emulator to read the log's count and the
            # marks sent, the interpreter's log as the pass's frame boundary leaves it
            # (HeadlessRun#read_pass_boundary); the label costs no bytes.
            def emit_frame(asm, memory, songs, samples)
              return if frame_idle?(memory, songs, samples) # Frame.emit puts rt_sound_frame_done where the call would be

              asm.label("rt_sound_frame")
              if songs || samples
                asm.lda(asm.abs(memory[Frame::FRAMES_TAKEN]))
                asm.sta(asm.abs(memory[TICKS_LEFT]))
                asm.label("rt_sound_frame_tick")
                asm.jsr(asm.abs("rt_recordings_frame")) if samples
                asm.jsr(asm.abs("rt_music_frame")) if songs
                asm.jsr(asm.abs("rt_recordings_shapes")) if samples # every note's shape, after the music
                asm.dec(asm.abs(memory[TICKS_LEFT]))
                asm.bne("rt_sound_frame_tick")
              end
              asm.jsr(asm.abs("rt_recordings_kept_for_pass")) if samples
              emit_ahead_sent_at_frame(asm, memory) if memory.reserved?(AHEAD)
              asm.label("rt_sound_frame_done")
              asm.rtl
            end

            # rt_sound_log: entry number R0 (a word) into the ring, and one more counted.
            def emit_log(asm, memory)
              asm.label("rt_sound_log")
              asm.lda(asm.abs(memory[LOGGED]))
              asm.and_a(LOG_LENGTH - 1)
              asm.asl
              asm.tax
              asm.lda(asm.direct(R0))
              asm.sta(memory.indexed(asm, LOG))
              if memory.reserved?(SoundProgram::MARKS) # and how many marks had gone (SoundProgram)
                asm.lda(asm.abs(memory[SoundProgram::MARKS]))
                asm.sta(memory.indexed(asm, SoundProgram::LOG_MARKS))
              end
              asm.inc(asm.abs(memory[LOGGED]))
              asm.rtl
            end

            # rt_sound_start: the program sent, the bytes of +made+ (an Image) a byte at a time, and
            # started; then the DSP told where the sample table is, with every voice quiet
            # (DSPWrites.at_power_on).
            #
            # +counted+ for a game that counts the frames setting up takes, whose screen's interrupt is
            # on by now (Boot#emit_memories_cleared_counted). It is switched off here, since it could
            # miss the built-in program's last answer, and the blanks that begin meanwhile are counted
            # by hand after each byte (Frame#emit_blank_counted_by_hand), a byte taking far less than a
            # blank lasts; and once more as it is switched on again, when the program has started. The
            # program's own answers stay put until the next command, as the game's every sound relies on.
            def emit_start(asm, memory, made, counted: false)
              h = Console::SNESHardware
              length = made.bytes.size
              kick = ((length + 2) & 0xFF) | 1 # past the last byte's number, and never nought
              asm.label("rt_sound_start")
              asm.php
              asm.sei
              if counted
                asm.sep(0x20)
                asm.stz(asm.abs(h::NMITIMEN))
                asm.rep(0x20)
              end
              asm.label("rt_sound_await_ready")
              asm.lda(asm.abs(h::APUIO0))
              asm.cmp(READY)
              asm.bne("rt_sound_await_ready")
              emit_command(asm, command: 1, kick: FIRST_KICK, echo: "rt_sound_kicked")
              asm.sep(0x20)
              made.bytes.each_slice(START_PIECE_BYTES).each_with_index do |piece, number|
                emit_start_piece(asm, memory, number, piece.size, counted: counted)
              end
              asm.rep(0x20)
              emit_command(asm, command: 0, kick: kick, echo: "rt_sound_started")
              if counted
                asm.sep(0x20)
                Frame.emit_blank_counted_by_hand(asm, memory, "rt_sound_started_blank_counted")
                asm.lda(h::NMI_ON)
                asm.sta(asm.abs(h::NMITIMEN))
                asm.rep(0x20)
              end
              asm.lda(kick)
              asm.sta(asm.abs(memory[SENT]))
              asm.lda(1)
              asm.sta(asm.abs(memory[LIVE]))
              write = memory.reserved?(QUEUE) ? "rt_sound_write_at_once" : "rt_sound_write"
              DSPWrites.at_power_on(made.table_at >> 8).each do |register, value|
                asm.lda(register)
                asm.sta(asm.direct(R0))
                asm.lda(value)
                asm.sta(asm.direct(R1))
                asm.jsl(asm.long(write))
              end
              asm.plp
              asm.rtl
            end

            # The +size+ bytes of piece +number+ (#sections) sent a byte at a time, with A 8 bits wide
            # and X 16. The byte's number in mailbox 0 is X's low eight bits, which the pieces' size
            # keeps the same as the byte's number in all that is sent, so the built-in program sees
            # one unbroken run of bytes.
            def emit_start_piece(asm, memory, number, size, counted: false)
              h = Console::SNESHardware
              asm.ldx(0)
              asm.label("rt_sound_next_byte_#{number}")
              asm.lda(asm.long_x(start_piece_label(number)))
              asm.sta(asm.abs(h::APUIO1))
              asm.txa
              asm.sta(asm.abs(h::APUIO0))
              emit_await_echo(asm, "rt_sound_byte_taken_#{number}")
              Frame.emit_blank_counted_by_hand(asm, memory, "rt_sound_byte_blank_counted_#{number}") if counted
              asm.inx
              asm.cpx(size)
              asm.bne("rt_sound_next_byte_#{number}")
            end

            # One of the built-in program's commands, with A 16 bits wide before and after: where
            # (always DRIVER_AT, which is where the bytes go and then where the program starts) in
            # mailboxes 2 and 3, +command+ in mailbox 1 (nought starts the program), and +kick+ in
            # mailbox 0, waited for until it comes back.
            def emit_command(asm, command:, kick:, echo:)
              h = Console::SNESHardware
              asm.lda(DRIVER_AT)
              asm.sta(asm.abs(h::APUIO2))
              asm.sep(0x20)
              if command.zero?
                asm.stz(asm.abs(h::APUIO1))
              else
                asm.lda(command)
                asm.sta(asm.abs(h::APUIO1))
              end
              asm.lda(kick)
              asm.sta(asm.abs(h::APUIO0))
              emit_await_echo(asm, echo)
              asm.rep(0x20)
            end

            # A wait, at +label+, until mailbox 0 reads back what A (8 bits) holds.
            def emit_await_echo(asm, label)
              asm.label(label)
              asm.cmp(asm.abs(Console::SNESHardware::APUIO0))
              asm.bne(label)
            end

            # rt_sound_write: DSP register R0 = R1, sent once the write before it has been answered,
            # or dropped and counted when it is not answered in time, or queued in a game with music
            # (rt_sound_write_at_once there is the same with no queue). Nothing at all before the
            # program has been sent.
            #
            # rt_sound_flag_bits: FLG's bits R0 set to R1's, the rest as they are, sent the same way;
            # rt_sound_key_off_bits the same for KOFF's. rt_sound_command: command A, with its two
            # numbers in R0 and R1.
            def emit_write(asm, memory, samples)
              asm.label("rt_sound_key_off_bits")
              asm.lda(SET_KEY_OFF_BITS)
              asm.bra("rt_sound_command")
              asm.label("rt_sound_flag_bits")
              asm.lda(SET_FLAG_BITS)
              asm.bra("rt_sound_command")
              asm.label("rt_sound_write")
              asm.lda(WRITE_DSP)
              asm.label("rt_sound_command") # the command in A, its two numbers in R0 and R1
              asm.sta(asm.direct(R2))
              asm.lda(asm.abs(memory[LIVE]))
              if memory.reserved?(Strikes::FROM_SENT)
                asm.branch_long(:beq, "rt_sound_write_done")
                Strikes.emit_write_ahead(asm, memory)
              elsif memory.reserved?(AHEAD)
                asm.branch_long(:beq, "rt_sound_write_done")
                emit_write_ahead(asm, memory)
              elsif memory.reserved?(SoundProgram::BUSY) # past the marks the write holds back
                asm.branch_long(:beq, "rt_sound_write_done")
              else
                asm.beq("rt_sound_write_done")
              end
              memory.reserved?(QUEUE) ? emit_queued_write(asm, memory) : emit_write_at_once(asm, memory)
              asm.label("rt_sound_write_done")
              asm.rtl
              return unless memory.reserved?(QUEUE)

              asm.label("rt_sound_write_at_once")
              asm.lda(WRITE_DSP)
              asm.sta(asm.direct(R2))
              asm.label("rt_sound_command_at_once") # the command in R2, as rt_sound_command has it
              emit_write_at_once(asm, memory)
              asm.rtl
              emit_queue_room_made(asm, memory, samples)
              emit_send_queued(asm, memory, samples)
              emit_forget_place(asm, memory) if memory.reserved?(AHEAD) && samples
            end

            # A sound effect goes ahead. An effect answers a press, and a song's chord and every
            # note's loudness can fill the queue for frames in a game with little time to spare to
            # send it. So what is asked for while an effect plays (ASKING_AHEAD) waits in a short line
            # of its own, and #emit_move_ahead puts its oldest at the very front of the queue. The
            # two lines reach different voices, once rt_sound_forget_place has cleared the queue of
            # what it held for a voice an effect has taken.
            #
            # A game with no time to spare has no wait to send it in either, so while anything of an
            # effect's is waiting, a frame spends up to AHEAD_TRIES looks at the mailbox on it, whether
            # the game has time or not, and stops as soon as it has all gone. That is what an effect's
            # note costs a frame, and a frame with nothing of an effect's waiting spends a compare.
            #
            # In a game whose effects are struck inside the frame (Strikes), the frame waits for all of
            # it, up to Strikes::SENT_TRIES looks: a note sent after its time is late, and a game too
            # busy to send from its wait would send the rest a pass later, after the MARKs of the frames
            # after it. Sending a tick's few commands takes a fraction of a millisecond.
            def emit_ahead_sent_at_frame(asm, memory)
              return emit_ahead_sent_straight(asm, memory) if memory.reserved?(Strikes::FROM_SENT)

              asm.ldy(AHEAD_TRIES)
              asm.label("rt_sound_ahead_try")
              asm.lda(asm.abs(memory[FRONT_LEFT]))
              asm.bne("rt_sound_ahead_waiting")
              asm.lda(asm.abs(memory[AHEAD_HEAD]))
              asm.cmp(asm.abs(memory[AHEAD_TAIL]))
              asm.beq("rt_sound_ahead_sent")
              asm.label("rt_sound_ahead_waiting")
              asm.jsl(asm.long("rt_sound_send_queued"))
              asm.dey
              asm.bne("rt_sound_ahead_try")
              asm.label("rt_sound_ahead_sent")
            end

            # ...and in a game whose effects are struck inside the frame, where the frame waits for
            # the whole line, each command goes from the line straight into the mailboxes the moment
            # the one before is answered, a few instructions a command: moved to the front of the
            # queue first (#emit_move_ahead) and sent from there, as rt_sound_send_queued does it, it
            # cost the console as much as the sound unit's whole turn. Only a command still owed at
            # the queue's front (FRONT_LEFT) or one that becomes writes where it stands (START_NOTE to
            # FORGOTTEN) goes the queue's way.
            #
            # Every branch here is a long one, made short by the assembler where it reaches
            # (W65816#shorten_long_branches): the loop is near the reach of a short branch, and in a
            # game whose runtime tables are past the first 8K each read of the line is a byte longer
            # (Memory#indexed), which takes the loop's edges out of it.
            def emit_ahead_sent_straight(asm, memory)
              h = Console::SNESHardware
              asm.ldy(Strikes::SENT_TRIES)
              asm.label("rt_sound_ahead_try")
              asm.lda(asm.abs(memory[FRONT_LEFT]))
              asm.branch_long(:bne, "rt_sound_ahead_queued")
              asm.ldx(asm.abs(memory[AHEAD_HEAD]))
              asm.cpx(asm.abs(memory[AHEAD_TAIL]))
              asm.branch_long(:beq, "rt_sound_ahead_sent")
              asm.lda(memory.indexed(asm, AHEAD, ENTRY_COMMAND))
              asm.and_a(COMMAND_BITS)
              asm.cmp(Strikes::TIMING)
              asm.branch_long(:bne, "rt_sound_ahead_not_timing")
              asm.lda(asm.abs(memory[Frame::FRAMES_TAKEN])) # a pass of more than a frame has no wait to send in
              asm.cmp(1)
              asm.branch_long(:bne, "rt_sound_ahead_straight")
              asm.lda(memory.indexed(asm, AHEAD, ENTRY_VALUE))
              asm.cmp(Strikes::FROM)
              asm.branch_long(:bne, "rt_sound_ahead_straight")
              asm.lda(memory.indexed(asm, AHEAD, ENTRY_REGISTER))
              asm.cmp(Strikes::HELD_OFFSET)
              asm.branch_long(:bcs, "rt_sound_ahead_sent") # due later in the frame: sent from the wait
              asm.jump("rt_sound_ahead_straight")
              asm.label("rt_sound_ahead_not_timing")
              asm.cmp(START_NOTE)
              asm.branch_long(:bcc, "rt_sound_ahead_straight")
              asm.cmp(HOLD_PITCH)
              asm.branch_long(:bcc, "rt_sound_ahead_queued")
              asm.label("rt_sound_ahead_straight")
              asm.sep(0x20)
              SoundProgram.emit_turn_answered(asm, memory)
              asm.branch_long(:bne, "rt_sound_ahead_unanswered")
              asm.lda(memory.indexed(asm, AHEAD, ENTRY_REGISTER))
              asm.sta(asm.abs(h::APUIO2))
              asm.lda(memory.indexed(asm, AHEAD, ENTRY_VALUE))
              asm.sta(asm.abs(h::APUIO3))
              asm.lda(memory.indexed(asm, AHEAD, ENTRY_COMMAND))
              asm.sta(asm.abs(h::APUIO1))
              SoundProgram.emit_turn_sent(asm, memory, "rt_turn_stepped_3")
              asm.rep(0x20)
              asm.txa
              asm.clc
              asm.adc(ENTRY_BYTES)
              asm.and_a(AHEAD_MASK)
              asm.sta(asm.abs(memory[AHEAD_HEAD]))
              asm.jump("rt_sound_ahead_try")
              asm.label("rt_sound_ahead_unanswered")
              asm.widths(a16: false, xy16: true) # reached by the branch above, with A still 8 bits wide
              asm.rep(0x20)
              asm.dey
              asm.branch_long(:bne, "rt_sound_ahead_try")
              asm.jump("rt_sound_ahead_sent")
              asm.label("rt_sound_ahead_queued")
              asm.jsl(asm.long("rt_sound_send_queued"))
              asm.dey
              asm.branch_long(:bne, "rt_sound_ahead_try")
              asm.label("rt_sound_ahead_sent")
            end

            # The command in R2, into that line, unless it is full or nothing is asking.
            def emit_write_ahead(asm, memory)
              asm.lda(asm.abs(memory[ASKING_AHEAD]))
              asm.beq("rt_sound_write_in_line")
              asm.ldx(asm.abs(memory[AHEAD_TAIL]))
              asm.txa
              asm.clc
              asm.adc(ENTRY_BYTES)
              asm.and_a(AHEAD_MASK)
              asm.cmp(asm.abs(memory[AHEAD_HEAD]))
              asm.beq("rt_sound_write_in_line")
              asm.sta(asm.abs(memory[AHEAD_TAIL]))
              asm.lda(asm.direct(R2))
              asm.sta(memory.indexed(asm, AHEAD,ENTRY_COMMAND))
              asm.lda(asm.direct(R0))
              asm.sta(memory.indexed(asm, AHEAD,ENTRY_REGISTER))
              asm.lda(asm.direct(R1))
              asm.sta(memory.indexed(asm, AHEAD,ENTRY_VALUE))
              asm.brl("rt_sound_write_done")
              asm.label("rt_sound_write_in_line")
            end

            # The oldest of the line ahead moved to the very front of the queue, once what is at the
            # front has all gone (FRONT_LEFT): a note's writes are not to be split, or the rest of one
            # would land on another's voice over it.
            def emit_move_ahead(asm, memory)
              asm.lda(asm.abs(memory[FRONT_LEFT]))
              asm.bne("rt_sound_move_ahead_done")
              asm.ldx(asm.abs(memory[AHEAD_HEAD]))
              asm.cpx(asm.abs(memory[AHEAD_TAIL]))
              asm.beq("rt_sound_move_ahead_done")
              [ENTRY_COMMAND, ENTRY_REGISTER, ENTRY_VALUE].each do |field|
                asm.lda(memory.indexed(asm, AHEAD,field))
                asm.pha
              end
              asm.txa
              asm.clc
              asm.adc(ENTRY_BYTES)
              asm.and_a(AHEAD_MASK)
              asm.sta(asm.abs(memory[AHEAD_HEAD]))
              asm.lda(asm.abs(memory[QUEUE_HEAD]))
              asm.sec
              asm.sbc(ENTRY_BYTES)
              asm.and_a(QUEUE_MASK)
              asm.sta(asm.abs(memory[QUEUE_HEAD]))
              asm.tax
              [ENTRY_VALUE, ENTRY_REGISTER, ENTRY_COMMAND].each do |field|
                asm.pla
                asm.sta(memory.indexed(asm, QUEUE,field))
              end
              asm.lda(1)
              asm.sta(asm.abs(memory[FRONT_LEFT]))
              asm.label("rt_sound_move_ahead_done")
            end

            # One thing gone from the front of the queue.
            def emit_front_gone(asm, memory)
              return unless memory.reserved?(AHEAD)

              asm.lda(asm.abs(memory[FRONT_LEFT]))
              asm.beq(label = "rt_sound_front_counted_#{asm.here}")
              asm.dec(asm.abs(memory[FRONT_LEFT]))
              asm.label(label)
            end

            # rt_sound_forget_place (JSL): anything the queue still has to tell the voice of the place
            # Y holds forgotten, since an effect has taken that place: a song's note arriving after
            # the effect's would strike over it, and a song's key-off, which A's bit of the voice is
            # taken out of, would cut it short. A is nought for a place with no voice. X is the
            # routine's, and Y stays.
            def emit_forget_place(asm, memory)
              asm.label("rt_sound_forget_place")
              asm.eor(0xFFFF)
              asm.sta(asm.abs(memory[FORGET_KEEPS]))
              asm.ldx(asm.abs(memory[QUEUE_HEAD]))
              asm.label("rt_sound_forget_next")
              asm.cpx(asm.abs(memory[QUEUE_TAIL]))
              asm.beq("rt_sound_forget_done")
              asm.lda(memory.indexed(asm, QUEUE,ENTRY_COMMAND))
              asm.cmp(SET_KEY_OFF_BITS)
              asm.bne("rt_sound_forget_not_key_off")
              asm.lda(memory.indexed(asm, QUEUE,ENTRY_REGISTER))
              asm.and_a(asm.abs(memory[FORGET_KEEPS]))
              asm.sta(memory.indexed(asm, QUEUE,ENTRY_REGISTER))
              asm.bra("rt_sound_forget_past")
              asm.label("rt_sound_forget_not_key_off")
              asm.cmp(START_NOTE)
              asm.bcc("rt_sound_forget_past")
              asm.cmp(FORGOTTEN) # past the three that name a place, and a command told whole
              asm.bcs("rt_sound_forget_past")
              asm.tya
              asm.cmp(memory.indexed(asm, QUEUE,ENTRY_REGISTER))
              asm.bne("rt_sound_forget_past")
              asm.lda(FORGOTTEN)
              asm.sta(memory.indexed(asm, QUEUE,ENTRY_COMMAND))
              asm.label("rt_sound_forget_past")
              asm.txa
              emit_advance_queue_place(asm)
              asm.tax
              asm.bra("rt_sound_forget_next")
              asm.label("rt_sound_forget_done")
              asm.rtl
            end

            # A game with a sound queue sends from it while it waits; any other sleeps until an
            # interrupt comes.
            def emit_idle_step(asm, memory)
              if memory.reserved?(QUEUE)
                asm.jsl(asm.long("rt_sound_send_queued"))
              else
                asm.wai
              end
            end

            # The command sent as soon as the one before it has been answered, or dropped and counted.
            def emit_write_at_once(asm, memory)
              h = Console::SNESHardware
              held = memory.reserved?(SoundProgram::BUSY) # from the blank's mark (SoundProgram, "One command at a time")
              SoundProgram.emit_busy(asm, memory) if held
              asm.ldx(PATIENCE)
              asm.sep(0x20)
              asm.label("rt_sound_write_wait")
              SoundProgram.emit_turn_answered(asm, memory)
              asm.beq("rt_sound_write_send")
              asm.dex
              asm.bne("rt_sound_write_wait")
              asm.rep(0x20)
              asm.inc(asm.abs(memory[DROPPED]))
              held ? asm.bra("rt_sound_write_free") : asm.rtl
              asm.label("rt_sound_write_send")
              # Reached by the branch above with A still 8 bits wide, whatever the lines just before
              # the label left the assembler counting.
              asm.widths(a16: false, xy16: true)
              asm.lda(asm.direct(R0))
              asm.sta(asm.abs(h::APUIO2))
              asm.lda(asm.direct(R1))
              asm.sta(asm.abs(h::APUIO3))
              asm.lda(asm.direct(R2))
              asm.sta(asm.abs(h::APUIO1))
              SoundProgram.emit_turn_sent(asm, memory, "rt_turn_stepped_4")
              asm.rep(0x20)
              return unless held

              asm.label("rt_sound_write_free")
              SoundProgram.emit_free(asm, memory)
            end

            # The command at the end of the queue, for #emit_send_queued's routine to send.
            def emit_queued_write(asm, memory)
              asm.lda(asm.abs(memory[QUEUE_TAIL]))
              emit_advance_queue_place(asm)
              asm.pha
              emit_queue_room_left(asm, memory, 1)
              asm.bcs("rt_sound_queue_has_room")
              asm.jsr(asm.abs("rt_sound_queue_make_room"))
              asm.label("rt_sound_queue_has_room")
              asm.ldx(asm.abs(memory[QUEUE_TAIL]))
              asm.pla
              asm.sta(asm.abs(memory[QUEUE_TAIL]))
              asm.lda(asm.direct(R2))
              asm.sta(memory.indexed(asm, QUEUE,ENTRY_COMMAND))
              asm.lda(asm.direct(R0))
              asm.sta(memory.indexed(asm, QUEUE,ENTRY_REGISTER))
              asm.lda(asm.direct(R1))
              asm.sta(memory.indexed(asm, QUEUE,ENTRY_VALUE))
            end

            # A = the place in the queue after the place A holds, round from its end to its start.
            def emit_advance_queue_place(asm)
              asm.clc
              asm.adc(ENTRY_BYTES)
              asm.and_a(QUEUE_MASK)
            end

            # Carry set when the queue has QUEUE_ROOM left past the place at stack offset +past_end+.
            def emit_queue_room_left(asm, memory, past_end)
              asm.lda(asm.abs(memory[QUEUE_HEAD]))
              asm.sec
              asm.sbc(asm.stack(past_end))
              asm.and_a(QUEUE_MASK)
              asm.cmp(memory.reserved?(AHEAD) ? queue_room(memory) + ENTRY_BYTES : queue_room(memory)) # an effect's note goes in front of it
            end

            # QUEUE_ROOM, and an entry more where a note's start writes its envelope's second byte too.
            def queue_room(memory)
              memory.reserved?(Recordings::CHIP_ENVELOPES) ? QUEUE_ROOM + (CHIP_ENVELOPE_WRITES * ENTRY_BYTES) : QUEUE_ROOM
            end

            # rt_sound_queue_make_room, with the queue nearly full and the place past its end on the
            # stack: the oldest entries sent, however long the sound unit takes, up to PATIENCE tries,
            # and then, where the sound unit answered too slowly or not at all, dropped and counted in
            # QUEUE_DROPPED until there is room. A game that never waits for the screen goes on this
            # way, a command at a time, once its queue has filled, and drops none while the sound unit
            # answers. Counted apart from DROPPED, which counts writes sent at once.
            def emit_queue_room_made(asm, memory, samples)
              asm.label("rt_sound_queue_make_room")
              asm.phy
              asm.ldy(PATIENCE)
              asm.label("rt_sound_queue_make_room_try")
              asm.jsl(asm.long("rt_sound_send_queued"))
              emit_queue_room_left(asm, memory, 5) # the Y kept, then this routine's way back
              asm.bcs("rt_sound_queue_room_made")
              asm.dey
              asm.bne("rt_sound_queue_make_room_try")
              asm.label("rt_sound_queue_drop")
              asm.inc(asm.abs(memory[QUEUE_DROPPED]))
              if samples # a loudness dropped is no longer waiting (Recordings#emit_shapes), nor one a note's start stood for
                asm.ldx(asm.abs(memory[QUEUE_HEAD]))
                asm.lda(memory.indexed(asm, QUEUE,ENTRY_COMMAND))
                asm.cmp(START_NOTE)
                asm.beq("rt_sound_queue_drop_loudness")
                asm.cmp(NOTE_VOLUME)
                asm.bne("rt_sound_queue_drop_counted")
                asm.label("rt_sound_queue_drop_loudness")
                asm.lda(memory.indexed(asm, QUEUE,ENTRY_REGISTER))
                asm.tax
                asm.lda(0)
                asm.sta(asm.abs_x(memory[Recordings::PLACES_STATE], Recordings::VOLUME_WAITING))
                asm.label("rt_sound_queue_drop_counted")
              end
              asm.lda(asm.abs(memory[QUEUE_HEAD]))
              emit_advance_queue_place(asm)
              asm.sta(asm.abs(memory[QUEUE_HEAD]))
              emit_front_gone(asm, memory)
              emit_queue_room_left(asm, memory, 5)
              asm.bcc("rt_sound_queue_drop")
              asm.label("rt_sound_queue_room_made")
              asm.ply
              asm.rts
            end

            # rt_sound_send_queued (JSL): the oldest entry sent if the one before it has been answered,
            # with no waiting at all, or, for one that tells a voice about a note, made into its
            # writes. Y stays as it was.
            def emit_send_queued(asm, memory, samples)
              h = Console::SNESHardware
              asm.label("rt_sound_send_queued")
              if memory.reserved?(AHEAD)
                # The first thing asked, and the quickest: this is called again and again while the
                # game waits, and how soon it sees an answer is how many writes a frame can send.
                asm.sep(0x20)
                SoundProgram.emit_turn_answered(asm, memory)
                asm.rep(0x20)
                asm.branch_long(:bne, "rt_sound_send_queued_done")
                emit_move_ahead(asm, memory)
              end
              asm.ldx(asm.abs(memory[QUEUE_HEAD]))
              asm.cpx(asm.abs(memory[QUEUE_TAIL]))
              asm.beq("rt_sound_send_queued_done")
              if samples
                asm.lda(memory.indexed(asm, QUEUE,ENTRY_COMMAND))
                if memory.reserved?(AHEAD)
                  asm.cmp(FORGOTTEN)
                  asm.bne("rt_sound_send_queued_not_forgotten")
                  asm.txa
                  emit_advance_queue_place(asm)
                  asm.sta(asm.abs(memory[QUEUE_HEAD]))
                  emit_front_gone(asm, memory)
                  asm.rtl
                  asm.label("rt_sound_send_queued_not_forgotten")
                end
                voice_told(memory).each_key do |command|
                  asm.cmp(command)
                  asm.bne("rt_sound_send_queued_not_#{command}")
                  asm.jmp(asm.abs("rt_sound_entry_into_writes_#{command}"))
                  asm.label("rt_sound_send_queued_not_#{command}")
                end
              end
              asm.sep(0x20)
              SoundProgram.emit_turn_answered(asm, memory)
              asm.bne("rt_sound_send_queued_unanswered")
              asm.lda(memory.indexed(asm, QUEUE,ENTRY_REGISTER))
              asm.sta(asm.abs(h::APUIO2))
              asm.lda(memory.indexed(asm, QUEUE,ENTRY_VALUE))
              asm.sta(asm.abs(h::APUIO3))
              asm.lda(memory.indexed(asm, QUEUE,ENTRY_COMMAND))
              asm.sta(asm.abs(h::APUIO1))
              SoundProgram.emit_turn_sent(asm, memory, "rt_turn_stepped_5")
              asm.rep(0x20)
              asm.txa
              emit_advance_queue_place(asm)
              asm.sta(asm.abs(memory[QUEUE_HEAD]))
              emit_front_gone(asm, memory)
              asm.rtl
              asm.label("rt_sound_send_queued_unanswered")
              asm.widths(a16: false, xy16: true) # reached by the branch above, with A still 8 bits wide
              asm.rep(0x20)
              asm.label("rt_sound_send_queued_done")
              asm.rtl
              voice_told(memory).each { |command, (writes, routine)| emit_entry_into_writes(asm, memory, command, writes, routine) } if samples
            end

            def voice_told(memory)
              told = memory.reserved?(AHEAD) ? VOICE_TOLD_WHOLE : VOICE_TOLD
              if memory.reserved?(Recordings::CHIP_ENVELOPES)
                writes, routine = told.fetch(START_NOTE)
                more = memory.reserved?(AHEAD) ? CHIP_ENVELOPE_COMMANDS : CHIP_ENVELOPE_WRITES
                told = told.merge(START_NOTE => [writes + more, routine])
              end
              if memory.reserved?(AHEAD) && memory.reserved?(Recordings::SIDES)
                writes, routine = told.fetch(START_NOTE)
                told = told.merge(START_NOTE => [writes + SIDES_COMMANDS, routine])
              end
              memory.reserved?(Recordings::GLIDES) ? told.merge(VOICE_TOLD_OF_GLIDES) : told
            end

            # The entry at the front of the queue becomes its writes, in the place it stood and before
            # anything queued after it: the front of the queue moves back by as many entries as there
            # are writes, its end is put there for as long as they take to queue, and then goes back
            # to where it was. QUEUE_ROOM is what keeps those entries free. What the routine uses is
            # the game's, if the game is in the middle of queueing a write, so it is kept.
            def emit_entry_into_writes(asm, memory, command, writes, routine)
              kept = [Recordings::PLACE, Recordings::ROW, Recordings::REGISTERS, Recordings::BEST]
              kept << ASKING_AHEAD if memory.reserved?(AHEAD) # these writes take the entry's place in line
              scratch = [R0, R1, R2]
              asm.label("rt_sound_entry_into_writes_#{command}")
              asm.phy
              scratch.each do |register|
                asm.lda(asm.direct(register))
                asm.pha
              end
              kept.each do |name|
                asm.lda(asm.abs(memory[name]))
                asm.pha
              end
              asm.lda(memory.indexed(asm, QUEUE,ENTRY_REGISTER))
              asm.sta(asm.abs(memory[Recordings::PLACE]))
              asm.lda(memory.indexed(asm, QUEUE,ENTRY_VALUE))
              asm.sta(asm.abs(memory[Recordings::ROW]))
              asm.lda(asm.abs(memory[QUEUE_TAIL]))
              asm.sta(asm.abs(memory[QUEUE_TAIL_KEPT]))
              asm.txa
              asm.sec
              asm.sbc((writes - 1) * ENTRY_BYTES)
              asm.and_a(QUEUE_MASK)
              asm.sta(asm.abs(memory[QUEUE_HEAD]))
              asm.sta(asm.abs(memory[QUEUE_TAIL]))
              if memory.reserved?(AHEAD) # the writes are the front now, however it came to be there
                asm.stz(asm.abs(memory[ASKING_AHEAD]))
                asm.lda(writes)
                asm.sta(asm.abs(memory[FRONT_LEFT]))
              end
              asm.jsl(asm.long(routine))
              asm.lda(asm.abs(memory[QUEUE_TAIL_KEPT]))
              asm.sta(asm.abs(memory[QUEUE_TAIL]))
              kept.reverse_each do |name|
                asm.pla
                asm.sta(asm.abs(memory[name]))
              end
              scratch.reverse_each do |register|
                asm.pla
                asm.sta(asm.direct(register))
              end
              asm.ply
              asm.rtl
            end
          end
        end
      end
    end
  end
end
