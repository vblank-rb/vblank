# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class Genesis
        module Runtime
          # The song player on the Z80 (test build only:
          # ClockDriver.with_clock_driver_built(plays_songs: true)). At each wake of the clock
          # driver, after the requests are taken, it does what Reference::Player#timer_wake does for
          # a song: the song asked for starts (the old one silenced), the song's tempo count adds
          # its step, and on a tick every part walks one tick of its stream (Genesis::Z80SongTable).
          # The PSG's square and noise voices and the FM chip's voices are written by the Z80
          # itself (an FM part's instrument loaded into its voice the first time it sounds and
          # again after the song comes round, then its notes keyed), and each entry the
          # interpreter would log is put in the Z80's own sound log. The 68000's player does nothing
          # in such a game (Wakes#emit_wake, Music#emit_game_side).
          #
          # ### What the Z80 keeps
          #
          # Its memory has 8 KB, and the player's share is the page from PLAYER to PLAYER_END and a
          # channel record of CHANNEL_BYTES for each part of the song, reached through IX: the
          # ticks until its next event (the wait), where the next byte of its stream is (a place
          # in the window and its bank), its voice and its volume, and an FM part's instrument
          # (the one its stream has set and the one its voice has loaded). The wait counts down
          # one a tick and the event is due when it reaches nought, so a stream's first wait is
          # kept one more than the stream says.
          #
          # ### What it costs
          #
          # A part that is waiting costs PART_WAITING_TSTATES: counted from the instruction lengths
          # in Zilog's Z80 manual (UM0080), with those of IX (LD r,(IX+d) and LD (IX+d),r 19, BIT
          # b,(IX+d) 20, ADD IX,rr 15), over the loop that goes through the parts and
          # #emit_part_step's waiting path. A part with an event due costs far more, since each of
          # the event's bytes is a call to :fetch, each entry a call to the log, and each PSG write
          # a few instructions: it is measured in the emulator with the song's own ticks, against
          # the retail driver's tick (ClockDriver::COMPILE_TICK_MEDIAN_TSTATES and
          # COMPILE_TICK_P95_TSTATES) in test_genesis_z80_song_player.rb, which holds each tick to
          # the retail driver's 95th percentile and the median to its median.
          module ClockPlayer
            PLAYER = 0x1F20
            # The block of per-voice records, between the program and the driver's request ring.
            # The Z80's memory is one 8 KB that program, data and stack share. The program grows up
            # from nought and must stay below this block (checked as it is built), so the records
            # sit where only a program grown past them could reach.
            VOICE_STATE = 0x1AC0
            VOICE_STATE_END = 0x1C00
            # ### The voice records
            #
            # One record of RECORD_BYTES for each of the four PSG voices, at the start of the block,
            # holding everything the player keeps about a voice's note that changes by itself: its
            # fall, its fade, its tone shapes, its wobble, its swell and its slide (RECORD_FALL and
            # the offsets after it). The routines that step a kind walk the records with IX, a
            # record at a time, and one that finds a voice's record adds the voice number times
            # RECORD_BYTES to VOICE_RECORDS (:voice_record_offset), so no kind has an address
            # arithmetic of its own. A record the power-on has cleared is a voice that does
            # nothing by itself. The player's other bytes follow the records, SCALARS.
            #
            # ### Why 48 bytes
            #
            # The record is three rows of 16 bytes: the fall, the fade and the shapes; the wobble;
            # the swell and the slide. A kind's bytes are its own (test_genesis_z80_ram_map holds
            # that), and the wobble's 15 and the swell's 11 with the slide's 4 leave no room to
            # pack the three into 32. 48 takes 64 bytes more than 32 would of the 320 the block
            # has, and the swells' and the slide's own 52 bytes in SCALARS are gone, so the block
            # keeps 16 spare. A stride of 64 does not fit the block. The voice number times 48 is
            # two adds and four rotations where 32 was three rotations, and it is worked out only
            # where a note starts or a request stops a voice.
            VOICE_RECORDS = VOICE_STATE
            RECORD_BYTES = 48
            RECORD_VOICES = 4
            RECORD_FALL = 0
            RECORD_FADE = 4
            RECORD_SHAPES = 8
            RECORD_WOBBLE = 16
            RECORD_SWELL = 32
            RECORD_SLIDE = RECORD_SWELL + 11 # after the swell's 11 bytes (SWELL_KEPT)
            # The player's single bytes and tables that are not a voice's, after the records.
            SCALARS = VOICE_RECORDS + (RECORD_VOICES * RECORD_BYTES)
            WANTED = PLAYER # The song the game asked for, from 1, or nought
            PLAYING = PLAYER + 1 # The song the player is on, or nought
            STOPS = PLAYER + 2 # Stops the game asked for, a byte that comes round
            STOPS_SEEN = PLAYER + 3 # ...and those the player has acted on
            ENDED = PLAYER + 4 # A song that played once and reached its end, or nought
            TICK = PLAYER + 5 # One when this wake is a tick of the song's count
            COUNT = PLAYER + 6 # The song's tempo count, in 65536ths of a tick, two bytes
            FRAME = PLAYER + 0x0A # How far into the song, in ticks, two bytes
            LENGTH = PLAYER + 0x0C # The song's length in ticks, two bytes
            LOOP_TO = PLAYER + 0x0E # The tick it comes round to, two bytes
            WALKED = PLAYER + 0x10 # The tick the song walked last, two bytes
            # The wave a request asked for in this wake (its row's number from 1, nought for none),
            # and whether a stop of the wave came after it. The wake writes the wave once, after
            # every request is taken (:wave_flush), so waves asked in one wake cost one wave.
            WAVE_WANTED = PLAYER + 0x12
            WAVE_STOP_AFTER = PLAYER + 0x13
            NOISE_WANTED = PLAYER + 9 # The byte between SONG_RANK and FRAME: no other is free in the page
            # The rows of the beep and the noise asked for in this wake (from 1, nought for none),
            # written once every request is taken (:psg_flush).
            BEEP_WANTED = PLAYER + 0x23
            PART_COUNT = PLAYER + 0x14
            STRETCH_COUNT = PLAYER + 0x15
            PLAYS_ONCE = PLAYER + 0x16
            STOP_ENTRY = PLAYER + 0x17 # The sound log's number for the song's stop, two bytes
            VOICES = PLAYER + 0x19 # The PSG voices the song's parts play, a bit each
            PITCH = PLAYER + 0x1A # The event being played: its pitch, two bytes
            NOTE_ENTRY = PLAYER + 0x1C # ...and the numbers of the sound log entries it makes, two bytes each
            VOICE_ENTRY = PLAYER + 0x1E
            HIT_ENTRY = PLAYER + 0x20
            LOOP_COUNT = PLAYER + 0x22 # A counter for a loop where the registers are all in use
            TICKING = PLAYER + 0x46 # One while a tick is part way through, when the log and the chip's registers can differ
            STRETCHES = PLAYER + 0x24 # The song's tempo stretches, STRETCH_BYTES each, at most MOST_STRETCHES
            MOST_STRETCHES = 8
            FM_VOICES = PLAYER + 0x47 # The FM voices the song's parts play, a bit each
            PENDING_PARTS = PLAYER + 0x48 # One when a part's note has its chip writes made and its stream and log still to read
            FM_SLOT = PLAYER + 0x49 # The FM voice's place among the three of its half of the chip (0 to 2)
            FM_OPERATOR_BYTES = 7 # An operator's bytes in a patch: its registers $30, $40 and on to $90
            FM_OPERATOR_REGISTER_SPAN = FM_OPERATOR_BYTES * 0x10 # How far those registers run, 16 apart
            FM_KEY = PLAYER + 0x4A # What register $28 takes for the FM voice
            # Which rank holds each PSG voice, a byte a voice, nought for nobody (:claim_channel).
            OWNERS = PLAYER + 0x4E # Must stay in one 256-byte page: :owner_of_part adds a voice number to the low byte
            PLAYER_END = PLAYER + 0x52 # The end of the player's page; TOP_STATE follows it
            SONG_RANK = PLAYER + 8 # The song's rank, as its place among the game's ranks (IR::Tunes.ranks_in_order); nought is nobody's
            # ### The channel records
            #
            # A channel is one stream of notes that plays on a voice: a part of the song today, and
            # a sound effect's part where the effects are made. Each has a record of CHANNEL_BYTES
            # (PART_* are its fields, then CHANNEL_RANK and CHANNEL_FLAGS), and the one set of
            # routines that steps a part walks them all from CHANNEL_BASE with IX, as many as the
            # song names (CHANNEL_COUNT). They sit in the memory under the stack that the reader's
            # test reply used to fill, which a request of more than PROBE_REPLY_BYTES would reach.
            CHANNEL_BASE = 0x1D60
            CHANNEL_BYTES = 16
            SONG_CHANNELS = Z80SongTable::MOST_PARTS
            # The records the sound effects will take, after the song's in memory but walked on
            # their own, at the top of the memory beside TOP_STATE (test_genesis_z80_ram_map holds
            # the room).
            EFFECT_CHANNELS = 6
            EFFECT_CHANNEL_BASE = 0x1F80
            # ### The sound effects
            #
            # In a game with sound effects (holds_voices?, ClockEffects). An effect's parts are
            # channel records of their own, from EFFECT_CHANNEL_BASE, laid one effect after another
            # in the order of the effects' ranks (the highest first, the order a wake plays them
            # in), and each effect keeps EFFECT_STATE_BYTES: its flags (the three states below, and
            # in the high four bits how many parts it has), the low byte of the place of its first
            # record, and the ticks it has left (two bytes). The rest is in the cartridge's table
            # (Z80SongTable's effect entries), read when an effect is asked for, started or
            # finished.
            EFFECT_STATE = 0x1FE0
            EFFECT_STATE_BYTES = 4
            STATE_FLAGS = 0
            STATE_SLOT = 1
            STATE_LEFT = 2
            ASKED_BIT = 0 # Asked for, and to start at this wake
            RUNNING_BIT = 1
            STOPPING_BIT = 2 # Cut off by another of its group, and to be let go of at this wake
            PARTS_SHIFT = 4
            # The effects' own tempo count, two bytes (in a game whose effects tick on a count of
            # their own), and what a wake keeps in passing from one pass over the effects to the
            # next.
            EFFECT_TEMPO_COUNT = 0x1FF8
            EFFECT_END = 0x1FFA # The effect a pass over the effects ends before
            EFFECTS_ABOVE = 0x1FFB # How many effects outrank the song playing (the effects are in rank order)
            EFFECT_TICK = 0x1F77 # One where this wake is a tick of the effects' count
            EFFECTS_ACTIVE = 0x1F78 # Not nought while any effect is asked for or sounding
            EFFECT_INDEX = 0x1F79 # The effect a routine is on
            LOAD_RANK = 0x1F7A # The rank byte the channel records being loaded take
            # The voices in the order they were first held by anybody, each a voice's number plus
            # one (the interpreter's holders are kept in that order, which is the order an effect
            # that ends logs the voices it lets go of in).
            ORDER_COUNT = 0x1F7B
            EFFECTS_TOTAL = 0x1FFF # How many effects the game has, counted as the first wake reads their entries
            EFFECT_SLOTS_END = 0x1FFE # The low byte of the place past the last channel record an effect has started in
            EFFECTS_BASE = 0x1FFC # Where the effects' entries are in the table, two bytes, nought until the first is read
            # What the request for an effect needs of each effect's entry, two bytes each (its group
            # and its priority), read on the first wake so that no request reads the cartridge. They
            # sit where the music volume keeps its scalars, which a game with effects does not have.
            EFFECT_TRAITS = SCALARS + 0x10
            # In a game that limits its effects (`effects_at_once:`), where the music volume keeps
            # its level: how many effects of no group are sounding, and how many more may start on
            # this wake (the limit less the first, counted as the wake begins). ROOM must stay the
            # byte after FREE: the routines reach it by one step of L.
            EFFECTS_FREE = SCALARS + 8
            EFFECTS_ROOM = SCALARS + 9
            # ...and a record of RECORD_BYTES that the events of a part that yields set the kinds of
            # its notes in (nothing steps it).
            UNREAD_RECORD = SCALARS + 0x20
            ORDER_LIST = 0x1F7C
            # The few bytes of state at the top of the Z80's memory: the swell's and the game's own
            # sound's.
            TOP_STATE = PLAYER_END
            # Nought, or one while the game holds the tune (hold_music). A held tune walks none of
            # its parts and its frame stays where it is, the wobbles and the tone shapes of its
            # voices stop, and the tempo count, the slides, the falls and the fades go on, as the
            # interpreter's do (Reference::Player#hold, #play_song_frame, #held_still?) and the
            # 68000 player's (Runtime::Music#emit_tune_hold). A tune that starts is not held.
            HELD = SCALARS
            # The music volume, in a game that sets it (ClockDriver.follows_level?), is a level of 0
            # to 16 (IR::Tunes::FULL_LEVEL). LEVEL is the one the voices were last held at,
            # LEVEL_WANTED the one the game's last request named: a wake that finds them apart
            # applies it (:level_apply), as the interpreter's player does
            # (Reference::Player#apply_music_volume).
            LEVEL = SCALARS + 8
            LEVEL_WANTED = SCALARS + 9
            # Which voices hold a note a new level reaches, in the order they first held one (the
            # interpreter's hash of sounding voices): how many, then their channel numbers less one
            # (SOUNDING_ORDER), and for each channel the volume its note was written at, nought for
            # a rest (SOUNDING_VOLUME). A voice whose note changes by itself is left out until its
            # next steady note (IR::Tunes.changes_by_itself?).
            SOUNDING_COUNT = SCALARS + 0x0A
            # The volume a note that falls was written at, which its record of the fall replaces in
            # PART_VOLUME.
            WRITTEN = SCALARS + 0x0B
            # One where the next event's note changes by itself (SET_CHANGES).
            CHANGING = SCALARS + 0x0C
            LEVEL_INDEX = SCALARS + 0x0D # The place in SOUNDING_ORDER a pass over the voices has reached
            LEVEL_SCALED = SCALARS + 0x0E # The volume a pass over the voices is holding them at
            SOUNDING_ORDER = SCALARS + 0x10
            SOUNDING_VOLUME = SCALARS + 0x20
            # The volume a channel's last note was logged at, after the level (a [:loudness ...]
            # entry's).
            LOUDNESS = SCALARS + 0x30
            # What each FM voice's last sounding note holds, FM_LEVEL_BYTES a voice: which operators
            # are heard (the patch's carriers), then each operator's level. A new level sets the
            # carriers again from these.
            FM_LEVELS = SCALARS + 0x40
            FM_LEVEL_BYTES = 5
            # (volume * LEVEL) >> 4 for each volume 0 to 15, rebuilt when the level changes.
            SCALED = SCALARS + 0x60
            LEVEL_CHANNELS = Z80SongTable::LEVEL_CHANNELS
            # A recorded part's note is held among the sounding voices as a voice of its own, after
            # the PSG's and the FM chip's: its channel number less one is LEVEL_CHANNELS + 1, which
            # :channel_index gives for a recorded part (RECORDED_VOICE + 4). Its SOUNDING_VOLUME is
            # the place of its loudness in the table's list (Z80SongTable#recorded_loudnesses),
            # nought for a rest. LANE_LOUDNESS holds that place for the note being struck.
            LANE_CHANNEL = Z80SongTable::RECORDED_PART - IR::Tunes::FM_CHANNEL + 4
            LANE_LOUDNESS = SCALARS + 1
            # What a square voice whose note swells in keeps under the music volume, SWELL_KEPT
            # bytes in each of the three square voices' records (IR::Tunes::Swell): the step it
            # climbs by (FADE_UP set; nought where the voice has no swell), its volume, the 256ths
            # of a 64th counted toward the next step (two bytes), whether it is climbing, the number
            # of the first of its sixteen sound log entries (two bytes), and the entry a hold or a
            # new strike of it has to log. The chip is written when the wake's notes have written
            # theirs, and the entry is logged after the notes' entries, as the interpreter orders
            # them. SWELL_CEILING is the loudest the level allows (IR::Tunes.ceiling), SWELL_VOICE
            # the voice a pass has reached and SWELL_ANY whether it found one that swells.
            SWELLS = VOICE_RECORDS + RECORD_SWELL
            SWELL_KEPT = 11
            SWELL_VOICES = 3
            SWELL_STEP = 0
            SWELL_VOLUME = 1
            SWELL_COUNT = 2
            SWELL_RISING = 4
            SWELL_ENTRY = 5
            SWELL_PENDING = 8 # one where the voice has an entry to log (SWELL_PENDING + 1, two bytes)
            SWELL_CEILING = SCALARS + 0x0F
            SWELL_VOICE = TOP_STATE
            SWELL_ANY = TOP_STATE + 1
            SWELL_DONE = TOP_STATE + 2 # one once this wake's swells are counted (:swells_step), before the notes' entries
            # On a clock that does not wake once a frame, a wake can have several frames due, and
            # each voice counts them all at once, before the notes' bookkeeping (:swells_prestep).
            # Their entries are logged a frame at a time (:swells_wake). SWELL_PENDING keeps the
            # first frame's entry. A voice has at most one more on a wake, where it reaches the
            # level while climbing, kept here for each of the SWELL_VOICES with the frame it was
            # made in (SWELL_LATER_BYTES: the frame from 1, nought for none, then the entry).
            # SWELL_FRAME is the frame a voice's entry is made in as they are counted, then counts
            # the wake's frames as they are logged.
            SWELL_LATER = SCALARS + 0x70
            SWELL_LATER_BYTES = 3
            SWELL_FRAME = SWELL_LATER + (SWELL_VOICES * SWELL_LATER_BYTES)
            SWELLING_BIT = 3 # in STEPPING: a voice swells under the music volume
            # In a game that makes sounds of its own (ClockDriver.takes_own_sounds?): how many
            # voices the game's own sound is fading, which the wake steps (:own_fades_step, a step
            # every wake, as the music volume's swells are counted). The sound's fade is the record
            # of its voice in FADES with FADE_OWN_BIT set, so a song's note struck on the voice
            # afterwards takes it back (:own_fade_taken_back).
            OWN_FADING = TOP_STATE + 3
            OWN_MODE = TOP_STATE + 4 # the kind of fade :fades_loop takes: FADE_OWN_BIT, or nought for a song's
            FADE_OWN_BIT = 6
            # What a square or noise voice that falls keeps, FALL_BYTES for each of the four PSG
            # voices, in the voice's record (VOICE_RECORDS): the steps it drops, the
            # ticks between drops, the ticks to the next drop (nought where the voice is not
            # falling) and the attenuation it holds. A note that names its attenuation sets its
            # part's volume to NAMED_ATTENUATION plus that attenuation, which :attenuation_of_volume
            # reads as it reads a volume. FALLING is nought where no voice falls, so a tick with
            # none costs a test and not a turn through the voices.
            FALLS = VOICE_RECORDS + RECORD_FALL
            FALL_BYTES = 4
            FALL_STEPS = 0
            FALL_EVERY = 1
            FALL_COUNT = 2
            FALL_ATTENUATION = 3
            NAMED_ATTENUATION = 16
            FALLING = PLAYER + 0x4B
            # On a clock that does not wake once a frame (Audio::ShapeClock): where the count of
            # the swells', wobbles' and shapes' frames stands, 65536ths in two bytes, and the
            # frames of the wake still to step, one byte. Each is the last byte of one of the first
            # three voices' records, which no kind of note uses.
            SHAPE_COUNT_LOW = VOICE_RECORDS + RECORD_BYTES - 1
            SHAPE_COUNT_HIGH = SHAPE_COUNT_LOW + RECORD_BYTES
            SHAPE_FRAMES = SHAPE_COUNT_HIGH + RECORD_BYTES
            # What a noise or square voice that fades keeps, FADE_BYTES for each of the four PSG
            # voices, in the voice's record after the fall: the step it fades by (nought where the
            # voice does not fade), its volume (1 to 15), and the 256ths of a 64th counted toward
            # the next step, two bytes. The count is the 68000 player's (Runtime::Sound,
            # rt_sound_fades), a frame adding IR::Tunes::COUNTED_A_FRAME: a step of volume leaves
            # each time the count holds `step` times 256, so only its high byte is compared with the
            # step. FADING is the number of voices that fade, nought where none does, so a tick with
            # none costs a test.
            FADES = VOICE_RECORDS + RECORD_FADE
            FADE_BYTES = 4
            FADE_STEP = 0
            FADE_VOLUME = 1
            FADE_COUNT = 2
            FADING = PLAYER + 0x4C
            # What a square voice that steps its tone shapes keeps, SHAPE_BYTES for each of the
            # three square voices, in the voice's record: the four shapes as the note was given them
            # (two bits each, kept turned so the current frame's is the lowest and the frame
            # before's the highest), the voice's flags, the number of the lowest sound log entry its
            # shapes make and how far past it each shape's entry is (the songs' entries are numbered
            # in the order the game meets them, so one shape's number is not the next's). The PSG
            # has one square shape, so a shape is written to no register: all the Z80 does is log
            # [:duty, voice, shape] each wake one differs from the wake before's
            # (Reference::Player#step_shapes), which the checked run holds to the interpreter's log.
            # STEPPING's SHAPING_BIT is set while any voice steps.
            SHAPES = VOICE_RECORDS + RECORD_SHAPES
            SHAPE_BYTES = 8
            SHAPE_OFFSETS = 4 # four bytes: what each shape's entry number is past the entry number in SHAPE_ENTRY
            SHAPE_VOICES = 3 # the square voices; the noise voice has no shapes
            SHAPE_BITS = 0
            SHAPE_FLAGS = 1
            SHAPE_ENTRY = 2
            SHAPE_ACTIVE_BIT = 7
            SHAPE_FRESH_BIT = 6 # struck this tick: frame 0, which logs nothing
            # STEPPING is one byte for what the wake steps after the song: bit SHAPING_BIT while a
            # voice steps its shapes and SLIDING_BIT while a note slides, so a wake with neither
            # costs one test.
            STEPPING = PLAYER + 0x4D
            SHAPING_BIT = 0
            SLIDING_BIT = 1
            WOBBLING_BIT = 2 # a voice wobbles its pitch (the next block)
            # What a square voice that wobbles its pitch keeps (Audio::Vibrato, stepped as
            # IR::Tunes::Wobble does), WOBBLE_BYTES for each of the two square voices. No voice of
            # the chip wobbles by itself, so each wake the player counts the wait, then the swing's
            # hold, and where a swing turns writes the voice the tone the table gives for the note
            # moved up or down (Z80SongTable, ChipWrites.wobble) and logs the entry for that step.
            # The first WOBBLE_STREAMED bytes after ACTIVE are copied from the stream as they come;
            # WOBBLE_LEFT and WOBBLE_RISING are the swing, which stays in the record between
            # notes so that a vibrato that carries takes it up.
            WOBBLES = VOICE_RECORDS + RECORD_WOBBLE
            WOBBLE_BYTES = 16
            WOBBLE_VOICES = 2
            WOBBLE_ACTIVE = 0
            WOBBLE_WAIT = 1
            WOBBLE_SPEED = 2
            WOBBLE_FLAGS = 3 # bit 0: the vibrato carries; bit 1: the swing's low end is the note's own pitch
            WOBBLE_UP = 4 # the tone at the top of the swing, two bytes
            WOBBLE_DOWN = 6
            WOBBLE_UP_ENTRY = 8 # the sound log's numbers for the two steps, two bytes each
            WOBBLE_DOWN_ENTRY = 10
            WOBBLE_LEFT = 12
            WOBBLE_RISING = 13
            WOBBLE_STATE = 14 # nought at the note's own pitch, 1 at the top of the swing, 2 at its low end
            WOBBLE_STREAMED = 11 # bytes copied from the stream, from WOBBLE_WAIT on
            WOBBLE_CARRIES_BIT = 0
            WOBBLE_LOW_IS_NOTE_BIT = 1
            # The first square voice's slide (Audio::PitchSlide), which the Advance's own circuit
            # does and the PSG has none of: the record of the note's tone words that the table holds
            # (Z80SongTable, ChipWrites.slide_words), read a word a frame due on the wakes
            # (Audio::ShapeClock). SLIDE holds where the next
            # word is (a place in the window, two bytes, and its bank, two bytes) and STEPPING's
            # SLIDING_BIT is set while a note slides.
            SLIDING_VOICE = ChipWrites::SQUARE_VOICES.fetch(1) # the voice the first square part plays
            SLIDE = VOICE_RECORDS + (SLIDING_VOICE * RECORD_BYTES) + RECORD_SLIDE # in that voice's record
            SLIDE_BYTES = 4
            # On a clock that does not wake once a frame, one once this wake's frames of the slide
            # are read (:slides_prestep), and nought again where a note sets a new record.
            SLIDE_DONE = SWELL_FRAME + 1
            # The step byte of a square note that fades or swells (NOTE_FADES) has this
            # bit set where the note climbs.
            FADE_UP_BIT = 7
            PART_WAIT = 0
            PART_PLACE = 2
            PART_BANK = 4
            PART_INFO = 6 # The PSG voice (bits 0 and 1), a hit's rattle (bit 6), the noise voice (bit 7), done (bit 5)
            PART_VOLUME = 7
            DONE_BIT = 5
            FM_BIT = 4 # An FM part: its voice (0 to 5) is the bits below
            # A part that plays a recording (ClockRecordings) is kept as an FM part of a seventh
            # voice, which the chip has not: it takes no instrument and no key, and its notes are
            # the tags NOTE_RECORDED and REST_RECORDED, which never reach a chip write.
            RECORDED_VOICE = Z80SongTable::RECORDED_PART - IR::Tunes::FM_CHANNEL
            PART_PATCH = 8 # The instrument the stream has set, or NO_PATCH
            PART_DECAY = PART_PATCH # ...and a noise part, which has none, keeps the step its hits fade by here
            PART_LOADED = 9 # The instrument the voice has loaded, or NO_PATCH
            PART_PATCH_ENTRY = 10 # The number of the sound log entry the loading of PART_PATCH makes, two bytes
            CHANNEL_RANK = 12 # The rank the channel holds a voice at: its song's, as a place among the game's ranks
            CHANNEL_FLAGS = 13
            # A voice's owner byte (OWNERS): the rank's place in the low five bits, EFFECT_RANK_BIT
            # (Z80SongTable) where an effect holds it, and this bit where anybody ever has.
            RANK_PLACE_MASK = 0x1F
            OWNER_SEEN_BIT = 7
            FRESH_BIT = 2 # In CHANNEL_FLAGS: an effect's part that has not yet read its first event since the effect started
            YIELDED_BIT = 0 # In CHANNEL_FLAGS: the note just read found its voice held by a higher rank, so it is written and logged nowhere

            # The copy of the instrument a note or a load is written from, below the stack: the
            # Z80's memory above the reader's probe reply (ClockDriver::PROBE_REPLY, up to 255
            # bytes) and below the sound log. The stack grows down from STACK_TOP.
            PATCH_BUFFER = 0x1E20
            STACK_TOP = 0x1E80

            # What a part that is waiting costs the Z80 in a tick, in T-states: the loop's turn (LD
            # A,(nn) 13, OR A 4, JP Z 10, DEC A 4, LD (nn),A 13, CALL 17; then LD DE 10, ADD IX,DE
            # 15, JP 10) and :part_step's waiting path (BIT 20, RET NZ 5, two loads of the wait 19
            # and 19, DEC HL 6, two stores 19 and 19, LD A,H and OR L 4 and 4, RET NZ 11).
            PART_WAITING_TSTATES = (13 + 4 + 10 + 4 + 13 + 17) + (20 + 5 + 19 + 19 + 6 + 19 + 19 + 4 + 4 + 11) + (10 + 15 + 10)
            RATTLE_BIT = 6
            # An FM part's note that loaded its instrument sets this bit of its PART_INFO until the
            # log has said so; it shares the rattle's bit, which only a noise part has.
            LOADED_BIT = 6
            # A part whose note's chip writes are made and the rest of whose event is still to read.
            PENDING_BIT = 3

            # How far down a volume (0 to 15) takes an FM operator's level, in the chip's steps
            # (ChipWrites.fm_volume_down), worked out when the driver is built.
            FM_VOLUME_DOWN = (0..15).map { |volume| volume.zero? ? ChipWrites::QUIETEST : ChipWrites.fm_volume_down(volume) }.freeze
            NOISE_BIT = 7

            PSG = 0x7F11
            # The requests a game's calls name, as their numbers in the 68000's ring
            # (Wakes.request_routines).
            PLAY_REQUEST = 0
            STOP_REQUEST = 1
            PLAY_FROM_LIST_REQUEST = 2
            HOLD_REQUEST = 3 # hold_music: the tune stays where it is
            RELEASE_REQUEST = 4 # release_music: it carries on
            LEVEL_REQUEST = 5 # the music volume, in a game that sets it (Wakes::LEVEL_ROUTINE)
            # The requests of the game's own sound (Wakes::Z80_OWN_SOUND_ROUTINES), numbered from
            # .own_request_base in the order of that list: the voices stopped and the sound log
            # entry, the stops of a song's note's wobbles, shapes and swells on the voice the sound
            # took (Reference::Player#game_sound_on), and then each sound that is a number: a wave,
            # a beep or a noise is the number of its row in the table (Z80SongTable) and the number
            # of its sound log entry.
            OWN_SILENCE = 0 # `stop_wave`: the wave voice keyed off, and its sound log entry
            OWN_LOG = 1 # the sound log's entry: the driver's own request (ClockDriver::LOG_REQUEST)
            OWN_STOP_WOBBLE = 2
            OWN_STOP_SHAPES = 3
            OWN_STOP_SWELL = 4
            OWN_WAVE = 5 # a wave (ClockDriver.takes_wave?)
            OWN_BEEP = 6
            OWN_NOISE = 7
            OWN_PLAY_SAMPLE = 8 # a recording the game plays itself (ClockDriver.takes_plays?)
            OWN_STOP_SAMPLE = 9

            module_function

            # The player's routines and data, written after the driver's. +z+ is the Z80 being
            # assembled.
            def emit(z, plan = nil)
              # Whether the slide's words are counted in frames: a game with a slide, on a clock
              # that does not wake once a frame.
              counted = !!(plan&.shape_step && plan.slides)
              emit_commands(z)
              emit_song_tick(z, shape_step: plan&.shape_step, counted: counted)
              emit_switch(z)
              emit_load(z)
              emit_count(z, whole_tick: plan ? whole_tick_step?(plan) : false)
              emit_frame(z, counted: counted)
              emit_part_step(z, counted: counted)
              emit_part_finish(z)
              emit_effects(z, shape_step: plan&.shape_step, slides: plan&.slides)
              emit_own_commands(z) if own?
              emit_wave_flush(z) if ClockDriver.takes_wave?
              emit_shared_tone(z) if holds_voices?
              ClockEffects.emit(z, plan) if holds_voices?
              emit_table_reading(z)
              z.label :attenuation
              z.data_bytes(ChipWrites::ATTENUATION, (0..15).to_a) # then each attenuation as it is named (NAMED_ATTENUATION)
              if ClockDriver.takes_wave?
                z.label :wave_voice_setup
                ChipWrites.wave_voice_setup.each { |write| z.data_bytes(write[1], write[2]) }
              end
              z.label :fm_volume_down
              z.data_bytes(FM_VOLUME_DOWN)
              emit_level(z, shape_step: plan&.shape_step) if level?
            end

            # The byte at HL as A and on one, as :fetch does it. A game with sound effects reads it
            # in line, calling only where HL passes the end of the window (:fetch_crossed): a wake
            # that starts an effect reads a great many, and the call and return cost more than the
            # read.
            def emit_fetch(z)
              if holds_voices? || spare_program_bytes?
                emit_fetch_in_line(z)
              else
                z.call :fetch
              end
            end

            # Whether the sound program has bytes to spend on speed. A build that also plays
            # recordings, holds voices for sound effects or follows the music volume has none: the
            # tests that hold those builds below the voice records and the recordings' state
            # (test_genesis_z80_ram_map, test_genesis_z80_recorded_volume) leave them room for
            # what is still to come, so they keep the shorter and slower code in the places that
            # ask.
            def spare_program_bytes? = !(recordings? || holds_voices? || level?)

            # A read in a song's load: in line where there are bytes to spare (18 T-states fewer for
            # each read, of which a switch of the song makes three).
            def emit_load_fetch(z)
              if spare_program_bytes?
                emit_fetch_in_line(z)
              else
                z.call :fetch
              end
            end

            # The same read as :fetch, written out where it stands: seven bytes where the call is
            # three, and 18 T-states fewer for each.
            def emit_fetch_in_line(z)
              z.load :a, [:hl]
              z.inc :hl
              z.bit 7, :h
              z.call :z, :fetch_crossed
            end

            # Whether this player keeps the music volume (ClockDriver.follows_level?).
            def level? = ClockDriver.follows_level?

            # Whether channels of this game can hold voices against each other
            # (ClockDriver.holds_voices?).
            def holds_voices? = ClockDriver.holds_voices?

            # Whether this player plays recordings (ClockDriver.takes_recordings?).
            def recordings? = ClockDriver.takes_recordings?

            # Whether this player carries on a recording's note at a new pitch
            # (ClockDriver.takes_glides?).
            def glides? = ClockDriver.takes_glides?

            # Whether this player takes the game's own sounds (ClockDriver.takes_own_sounds?).
            def own? = ClockDriver.takes_own_sounds?

            # The number the first request of the game's own sound has in the ring: after the five
            # of the songs, the music volume's where the game has one, and the sound effects' where
            # it has them (a game that holds voices is a game with sound effects).
            def own_request_base = 5 + (level? ? 1 : 0) + (holds_voices? ? 1 : 0)

            # The player's memory cleared, as the program starts.
            def emit_cleared(z, shape_step: nil)
              z.load :hl, PLAYER
              z.load :de, PLAYER + 1
              # A game with sound effects clears the top of the memory too: their channel records
              # and state.
              z.load :bc, (holds_voices? ? 0x1FFF : OWNERS + RECORD_VOICES - 1) - PLAYER
              z.load [:hl], 0
              z.ldir
              z.xor_a :a
              z.load [HELD], :a
              z.load [OWN_FADING], :a if own?
              if level?
                z.load [SOUNDING_COUNT], :a
                z.load [CHANGING], :a
                6.times { |voice| z.load [FM_LEVELS + (voice * FM_LEVEL_BYTES)], :a }
                z.load :a, IR::Tunes::FULL_LEVEL
                z.load [LEVEL], :a
                z.load [LEVEL_WANTED], :a
                z.call :level_table
              end
              # Every voice's record is nought: no fall, fade, shapes, wobble, swell or slide, and
              # a swing that has not begun, which is what a note with none carries from.
              z.load :hl, VOICE_RECORDS
              z.load :de, VOICE_RECORDS + 1
              z.load :bc, (RECORD_VOICES * RECORD_BYTES) - 1
              z.load [:hl], 0
              z.ldir
              return unless shape_step

              count, frames = Audio::ShapeClock.after_wake(Audio::ShapeClock::START, shape_step) # the first wake's
              z.load :a, count & 0xFF
              z.load [SHAPE_COUNT_LOW], :a
              z.load :a, count >> 8
              z.load [SHAPE_COUNT_HIGH], :a
              z.load :a, frames
              z.load [SHAPE_FRAMES], :a
            end

            # :take_player_command, for the command whose request byte HL points to (a batch's
            # command is the request, then the two numbers the game handed it, a long each, high
            # byte first). Keeps HL and BC.
            def emit_commands(z)
              z.label :take_player_command
              z.push :hl
              z.push :bc
              z.load :a, [:hl]
              if own?
                z.cp_a own_request_base
                z.jump :nc, :player_own_command
              end
              z.or_a :a
              z.jump :z, :player_play
              z.dec :a
              z.jump :z, :player_stop
              z.dec :a
              z.jump :nz, :player_command_other
              # From a list: a place that is not a byte is outside the list.
              z.inc :l
              z.load :a, [:hl]
              z.inc :l
              z.or_a [:hl]
              z.inc :l
              z.or_a [:hl]
              z.jump :nz, :player_command_done
              z.inc :l
              z.load :e, [:hl]
              4.times { z.inc :l }
              z.load :d, [:hl]
              z.call :list_song
              z.or_a :a
              z.jump :z, :player_command_done
              z.load [WANTED], :a
              z.jump :player_command_done
              z.label :player_play
              4.times { z.inc :l }
              z.load :a, [:hl]
              z.load [WANTED], :a
              z.jump :player_command_done
              z.label :player_stop
              z.xor_a :a
              z.load [WANTED], :a
              z.load :a, [STOPS]
              z.inc :a
              z.load [STOPS], :a
              z.label :player_command_other
              z.dec :a
              z.jump :z, :player_hold
              z.dec :a
              z.jump :nz, level? ? :player_command_level : (holds_voices? ? :player_command_effect : :player_command_done)
              z.xor_a :a
              z.load [HELD], :a
              z.jump :player_command_done
              if level?
                # The music volume: the low byte of the first number, kept for the wake to apply.
                z.label :player_command_level
                z.dec :a
                z.jump :nz, holds_voices? ? :player_command_effect : :player_command_done
                4.times { z.inc :l }
                z.load :a, [:hl]
                z.load [LEVEL_WANTED], :a
                z.jump :player_command_done
              end
              z.label :player_hold
              z.load :a, 1
              z.load [HELD], :a
              if holds_voices?
                # The sound effect asked for, by its number as the table numbers it (from 1), in the
                # low byte of the first number: nought is no effect. The 68000 turned the place in
                # the effects' list into it, as a retail driver is handed a sound number.
                z.jump :player_command_done
                z.label :player_command_effect
                4.times { z.inc :l }
                z.load :a, [:hl]
                z.or_a :a
                z.jump :z, :player_command_done
                z.jump :effect_request
              end
              z.label :player_command_done
              z.pop :bc
              z.pop :hl
              z.ret
            end

            # :song_tick, once a wake (Reference::Player#timer_wake): the song picked up starts,
            # the count adds its step, and on a tick the song walks. The tone shapes and the slides
            # step once for each frame due on the wake (SHAPE_FRAMES; one, on a timer that wakes
            # once a frame), a tick or not, as the interpreter's end of a frame does
            # (Reference::Player#finish_frame).
            def emit_song_tick(z, shape_step: nil, counted: false)
              z.label :song_tick
              z.load :a, 1
              z.load [TICKING], :a
              if level? || counted
                z.xor_a :a
                z.load [SWELL_DONE], :a if level?
                z.load [SLIDE_DONE], :a if counted
              end
              z.call :rom_open
              z.call :wave_flush if ClockDriver.takes_wave?
              z.call :psg_flush if own?
              z.call :song_switch
              z.call :song_count
              z.call :effects_count if holds_voices?
              if level?
                # The level the game last named, held by every voice before any note of this wake
                # (Reference::Player#timer_wake: a tick's play_song_frame and a wake with none both
                # do it).
                z.load :a, [LEVEL_WANTED]
                z.load :b, :a
                z.load :a, [LEVEL]
                z.cp_a :b
                z.call :nz, :level_apply
              end
              if holds_voices?
                z.load :a, [EFFECTS_ACTIVE]
                z.or_a :a
                z.call :nz, :effects_pass_above
              end
              z.load :a, [TICK]
              z.or_a :a
              if spare_program_bytes?
                z.jump :z, :song_tick_done
                z.load :a, [PLAYING]
                z.or_a :a
                z.jump :z, :song_tick_done
                z.call :song_frame
                # A wake that walks the song steps the game's own sound's fade inside :song_frame,
                # before the parts: stepped after the song's whole walk, the fade's write came past
                # the retail sound driver's lateness bound in the wake that switches the song. A
                # wake that walks none steps it here. (A build short of program bytes steps it
                # last, as every wake did.)
                z.jump :song_tick_stepping
                z.label :song_tick_done
                if own?
                  z.load :a, [OWN_FADING]
                  z.or_a :a
                  z.call :nz, :own_fades_step
                end
              else
                z.jump :z, holds_voices? ? :song_no_frame : :song_tick_done
                z.load :a, [PLAYING]
                z.or_a :a
                if holds_voices?
                  z.jump :z, :song_no_frame
                  z.call :song_frame
                  z.jump :song_tick_done
                  # The effects that outrank the song have stepped their parts; with no song walking
                  # after them their log entries are read here.
                  z.label :song_no_frame
                  z.call :effects_finish_pending
                else
                  z.call :nz, :song_frame
                end
                z.label :song_tick_done
                if holds_voices?
                  z.load :a, [EFFECTS_ACTIVE]
                  z.or_a :a
                  z.call :nz, :effects_pass_below
                end
                if own?
                  z.load :a, [OWN_FADING]
                  z.or_a :a
                  z.call :nz, :own_fades_step
                end
              end
              z.label :song_tick_stepping
              z.load :a, [STEPPING]
              z.or_a :a
              z.call :nz, :voices_step
              # Counted for the next wake, once this one has stepped, so that the count delays none
              # of its writes.
              emit_shape_count(z, shape_step) if shape_step
              z.xor_a :a
              # The wake is counted before it stops being part way through (TICKING), so no read of
              # the chips finds this wake's writes and an older count.
              z.label :song_tick_over # where the checked run counts the wakes stepped
              z.load [TICKING], :a
              z.jump :rom_close
            end

            # The count of shapes' frames moved on a wake (Audio::ShapeClock.after_wake):
            # the whole frames it passes go to SHAPE_FRAMES, none or several.
            def emit_shape_count(z, shape_step)
              whole, part = shape_step.divmod(Audio::ShapeClock::FRAME)
              z.load :a, [SHAPE_COUNT_LOW]
              z.add_a part & 0xFF
              z.load [SHAPE_COUNT_LOW], :a
              z.load :a, [SHAPE_COUNT_HIGH]
              z.adc_a part >> 8
              z.load [SHAPE_COUNT_HIGH], :a
              z.load :a, 0 # LD leaves the carry of the sum as it was
              z.adc_a whole
              z.load [SHAPE_FRAMES], :a
            end

            # :song_switch (Reference::Player#switch_to_wanted_song): the song asked for taken up.
            def emit_switch(z)
              z.label :song_switch
              z.load :a, [ENDED]
              z.or_a :a
              z.jump :z, :switch_check
              z.load :b, :a
              z.load :a, [WANTED]
              z.cp_a :b
              z.jump :nz, :switch_ended_forgotten
              z.load :a, [STOPS]
              z.load :b, :a
              z.load :a, [STOPS_SEEN]
              z.cp_a :b
              z.jump :nz, :switch_ended_forgotten
              z.load :a, [PLAYING]
              z.or_a :a
              z.call :nz, :silence_song
              z.xor_a :a
              z.load [PLAYING], :a
              z.ret
              z.label :switch_ended_forgotten
              z.xor_a :a
              z.load [ENDED], :a
              z.label :switch_check
              z.load :a, [WANTED]
              z.load :b, :a
              z.load :a, [PLAYING]
              z.cp_a :b
              z.jump :nz, :switch_do
              z.load :a, [STOPS]
              z.load :b, :a
              z.load :a, [STOPS_SEEN]
              z.cp_a :b
              z.jump :nz, :switch_do
              z.ret
              z.label :switch_do
              z.xor_a :a
              z.load [HELD], :a
              z.load :a, [STOPS]
              z.load [STOPS_SEEN], :a
              z.load :a, [PLAYING]
              z.or_a :a
              z.call :nz, :silence_song
              z.load :a, [WANTED]
              z.load [PLAYING], :a
              z.load :hl, 0
              z.load [FRAME], :hl
              z.load [WALKED], :hl
              z.or_a :a
              z.ret :z
              z.jump :song_load
            end

            # :silence_song: the song's stop logged, and each PSG voice its parts played stopped.
            def emit_silence(z)
              z.label :silence_song
              z.xor_a :a
              z.load [FALLING], :a
              z.load [FADING], :a
              # The song's voices are free. (Where a sound effect holds one it keeps its own, as
              # Reference::Player#silence_song leaves it: the effects' slice of this is theirs.)
              if holds_voices?
                z.load :hl, OWNERS
                z.load :b, RECORD_VOICES
                z.label :silence_owner
                z.load :a, [:hl]
                z.bit 6, :a
                z.jump_relative :nz, :silence_owner_kept
                z.and_a 0x80 # the voice is free, and has been held by somebody
                z.load [:hl], :a
                z.label :silence_owner_kept
                z.inc :hl
                z.decrement_jump_not_zero :silence_owner
              end
              z.load :de, [STOP_ENTRY]
              ClockDriver.emit_log_entry_call(z)
              if recordings?
                z.call :recording_stop
              end
              # One turn of a loop for each PSG voice, C the voices' bits shifted down a turn at a
              # time and B the voices left. The voice's number comes from B, its bits in the
              # command byte at 32 a voice.
              z.load :a, [VOICES]
              z.load :c, :a
              if holds_voices?
                # A voice a sound effect holds is not the song's to silence.
                z.call :effect_held_voices
                z.cpl
                z.and_a :c
                z.load :c, :a
              end
              z.load :b, 4
              if own?
                z.load :hl, FADES + FADE_STEP
                z.load :de, RECORD_BYTES
              end
              z.label :silence_voice
              z.srl :c
              z.jump :nc, :silence_skip
              z.load :a, 4
              z.sub_a :b
              3.times { z.rrca }
              z.or_a 0x9F
              z.load [PSG], :a
              # The chip's silence is a write of the game's own sound's voice too: it fades no more.
              z.load [:hl], 0 if own?
              z.label :silence_skip
              z.add_hl :de if own?
              z.decrement_jump_not_zero :silence_voice
              # Each FM voice the song played keyed off, the lowest first (ChipWrites.tune_stopped).
              # E the voices' bits, shifted down, and H the voice; the chip's own numbers skip 3.
              z.load :a, [FM_VOICES]
              if spare_program_bytes?
                z.or_a :a
                z.jump :z, :silence_fm_done # a song with no FM part: nothing to key off
              end
              z.load :e, :a
              z.load :h, 0
              z.load :b, 6
              z.label :silence_fm_voice
              z.srl :e
              z.jump :nc, :silence_fm_skip
              z.load :a, :h
              z.cp_a 3
              z.jump :c, :silence_fm_key
              z.inc :a
              z.label :silence_fm_key
              z.load :c, :a
              z.load :a, ChipWrites::KEY
              z.call :chip_write
              z.label :silence_fm_skip
              z.inc :h
              z.decrement_jump_not_zero :silence_fm_voice
              z.label :silence_fm_done
              if level?
                z.xor_a :a
                z.load [SOUNDING_COUNT], :a
                6.times { |voice| z.load [FM_LEVELS + (voice * FM_LEVEL_BYTES)], :a }
              end
              z.jump :shapes_cleared
            end

            # :song_load, for song number A: its record read, each part's state set up at its
            # stream's start.
            def emit_load(z)
              emit_silence(z)
              z.label :song_load
              z.load :l, :a
              z.load :h, 0
              z.add_hl :hl
              z.load :de, Z80SongTable.head_bytes(ClockDriver.takes_own_sounds?) - 2 # the place of song number 1 is the first word
              z.add_hl :de
              z.ex_de_hl
              z.call :table_open
              emit_load_fetch(z)
              z.load :e, :a
              emit_load_fetch(z)
              z.load :d, :a
              z.call :table_open
              # The head is copied in blocks, in the order the song's memory holds it (see
              # Z80SongTable): the length and the tick it comes round to, the rank, then the counts,
              # the flags, the stop's entry and the voices the parts play.
              z.load :de, LENGTH
              emit_load_block(z, :load_head_times)
              z.call :fetch # the song's rank
              if holds_voices?
                # Its place in the low bits, and in the top three how many sound effects outrank it.
                z.load :d, :a
                z.and_a RANK_PLACE_MASK
                z.load [SONG_RANK], :a
                z.load [LOAD_RANK], :a
                z.load :a, :d
                3.times { z.rlca }
                z.and_a 7
                z.load [EFFECTS_ABOVE], :a
              end
              z.load :de, PART_COUNT
              emit_load_block(z, :load_head_counts)
              emit_load_fetch(z)
              z.load [FM_VOICES], :a
              emit_load_parts(z)
              emit_load_stretches(z)
              emit_load_streams(z)
            end

            # Each part's record copied as one block from the song's table (Z80SongTable#song_record
            # lays it out as the channel record is), its stream's place kept where the place goes.
            def emit_load_parts(z)
              z.load :ix, CHANNEL_BASE
              z.load :a, [PART_COUNT]
              z.load [LOOP_COUNT], :a
              z.label :load_part
              z.load :a, [LOOP_COUNT]
              z.or_a :a
              z.jump :z, :load_parts_done
              z.dec :a
              z.load [LOOP_COUNT], :a
              z.push :ix
              z.pop :de
              emit_load_block(z, :load_part_record)
              z.load :de, CHANNEL_BYTES
              z.add_index :ix, :de
              z.jump :load_part
              z.label :load_parts_done
            end

            def emit_load_stretches(z)
              z.load :a, [STRETCH_COUNT]
              z.load [LOOP_COUNT], :a
              z.load :de, STRETCHES
              z.label :load_stretch
              z.load :a, [LOOP_COUNT]
              z.or_a :a
              z.jump :z, :load_stretches_done
              z.dec :a
              z.load [LOOP_COUNT], :a
              emit_load_block(z, :load_stretch_record)
              z.jump :load_stretch
              z.label :load_stretches_done
            end

            # The blocks the song's load copies, by name, and how many bytes each is.
            LOAD_BLOCKS = { load_head_times: 4, load_head_counts: 6, load_part_record: Z80SongTable::PART_BYTES, load_stretch_record: Z80SongTable::STRETCH_BYTES }.freeze

            # +bytes+ from the table at HL (the window) to DE, one LDI each, the bank kept. A block
            # that reaches past the window's last byte is copied a byte at a time instead
            # (:load_block_slow, from a stub after the song's load), as :fetch passes into the next
            # bank there. The look is one test of the high byte, where reading each byte in line
            # looked at every one.
            def emit_load_block(z, name)
              z.load :a, :h
              z.inc :a
              z.jump :z, DerivedNames.sub_label(name, :edge)
              z.label DerivedNames.sub_label(name, :fast)
              z.push :bc
              LOAD_BLOCKS.fetch(name).times { z.ldi }
              z.pop :bc
              z.label DerivedNames.sub_label(name, :copied)
            end

            # The out-of-line halves of every :emit_load_block, and the routine they call.
            def emit_load_block_stubs(z)
              LOAD_BLOCKS.each do |name, bytes|
                # On the last page: a block that reaches the window's last byte or past it is read
                # through :fetch, which steps into the next bank once that byte is read (LDI would
                # leave HL at nought, not at the next bank's first byte).
                z.label DerivedNames.sub_label(name, :edge)
                z.load :a, :l
                z.add_a bytes
                z.jump :nc, DerivedNames.sub_label(name, :fast)
                z.load :a, bytes
                z.call :load_block_slow
                z.jump DerivedNames.sub_label(name, :copied)
              end
              # A = how many bytes, HL the table, DE where they go: through :fetch, which steps into
              # the next bank at the window's end.
              z.label :load_block_slow
              z.push :af
              z.call :fetch
              z.load [:de], :a
              z.inc :de
              z.pop :af
              z.dec :a
              z.jump :nz, :load_block_slow
              z.ret
            end

            # Each part's stream place and bank worked out (the table says where in the cartridge it
            # is, not where in the window and which bank). The part's first wait, kept one more (the
            # wait is counted down before it is looked at), is in its record already, and the
            # place is past it. The song's voices are in its head.
            def emit_load_streams(z)
              z.load :ix, CHANNEL_BASE
              z.load :a, [PART_COUNT]
              z.load [LOOP_COUNT], :a
              z.label :load_stream
              z.load :a, [LOOP_COUNT]
              z.or_a :a
              z.jump :z, :load_stream_done
              z.dec :a
              z.load [LOOP_COUNT], :a
              z.load :e, [:ix, PART_PLACE]
              z.load :d, [:ix, PART_PLACE + 1]
              # A build with bytes to spare keeps the bank memo (:rom_show_bank is called only
              # where the bank changes); the others show it with each place, as their song load
              # always has.
              z.call(spare_program_bytes? ? :table_at : :table_open)
              z.load [:ix, PART_PLACE], :l
              z.load [:ix, PART_PLACE + 1], :h
              z.load [:ix, PART_BANK], :c
              z.load [:ix, PART_BANK + 1], :b
              z.load :de, CHANNEL_BYTES
              z.add_index :ix, :de
              z.jump :load_stream
              z.label :load_stream_done
              z.ret
              emit_load_block_stubs(z)
            end

            # Does a song of the game gain a whole tick a wake (a tempo equal to the wake rate)?
            # Only a game that does has the check in its count, so every other game's player is
            # the bytes and costs what it was. The table keeps that step as 0
            # (Z80SongTable::WHOLE_TICK_STEP).
            def whole_tick_step?(plan)
              plan.song_steps.any? { |stretches| stretches.any? { |_, step| step == Z80SongTable::WHOLE_TICK_STEP } }
            end

            # :song_count: the tempo count moved on a wake (Reference::Player::TempoCount#stepped):
            # the step of the stretch the song is in added, and a carry out of 65536ths is a tick.
            def emit_count(z, whole_tick: false)
              z.label :song_count
              z.xor_a :a
              z.load [TICK], :a
              z.load :a, [PLAYING]
              z.or_a :a
              z.ret :z
              if ClockDriver.silent_stops_ticks?
                # The count stands still while the game's music volume is nought
                # (Reference::Player#step_tempo_counts): the level the game last named, not the one
                # the voices hold.
                z.load :a, [LEVEL_WANTED]
                z.or_a :a
                z.ret :z
              end
              z.call :song_step
              z.load :hl, [COUNT]
              z.add_hl :de
              z.load [COUNT], :hl
              if whole_tick
                # A step of 0 stands for a whole tick (Z80SongTable::WHOLE_TICK_STEP): the count
                # gains nothing and every wake is a tick. A wake that carries is a tick as before,
                # so the check costs the wake that makes a tick only the jump.
                z.jump :c, :song_count_tick
                z.load :a, :d
                z.or_a :e
                z.ret :nz
              else
                z.ret :nc
              end
              z.label :song_count_tick
              z.load :a, 1
              z.load [TICK], :a
              z.ret
              # :song_step, DE the step of the last stretch that started at or before the tick
              # walked last, or of the first (Reference::Player#song_step).
              z.label :song_step
              z.load :ix, STRETCHES
              z.load :a, [STRETCH_COUNT]
              z.load :b, :a
              z.load :e, [:ix, 2]
              z.load :d, [:ix, 3]
              z.label :song_step_next
              z.load :hl, [WALKED]
              z.push :de
              z.load :e, [:ix, 0]
              z.load :d, [:ix, 1]
              z.or_a :a
              z.sbc_hl :de
              z.pop :de
              z.jump :c, :song_step_later
              z.load :e, [:ix, 2]
              z.load :d, [:ix, 3]
              z.label :song_step_later
              z.push :de
              z.load :de, 4
              z.add_index :ix, :de
              z.pop :de
              z.decrement_jump_not_zero :song_step_next
              z.ret
            end

            # :song_frame, one tick of the song (Reference::Player#play_song_frame and
            # #advance_song_frame): each part walked, the frame moved on, and at the song's end back
            # to where it comes round to or, for a song that plays once, ended.
            def emit_frame(z, counted: false)
              z.label :song_frame
              z.load :a, [HELD]
              z.or_a :a
              z.jump :nz, :song_frame_held
              # The own sound's fade is stepped before the song's notes: its write comes at the same
              # wake in every case, and the notes' writes only a fade's step later (about a
              # thirtieth of the retail bound), where stepped after them the fade of a sound
              # written late.
              emit_own_fades_called(z)
              z.load :hl, [FRAME]
              z.load [WALKED], :hl
              z.load :ix, CHANNEL_BASE
              z.load :a, [PART_COUNT]
              if holds_voices?
                z.call :channels_step
              else
                z.load [LOOP_COUNT], :a
                z.label :song_frame_part
                z.load :a, [LOOP_COUNT]
                z.or_a :a
                z.jump :z, :song_frame_parts_done
                z.dec :a
                z.load [LOOP_COUNT], :a
                z.call :part_step
                z.load :de, CHANNEL_BYTES
                z.add_index :ix, :de
                z.jump :song_frame_part
                z.label :song_frame_parts_done
              end
              z.call :swells_step_in_tick if level?
              z.call :slides_prestep if counted
              # The notes' stream bytes and log entries are read once every part's chip writes are
              # made (#emit_part_finish), so no voice waits for another part's bookkeeping.
              z.load :a, [PENDING_PARTS]
              z.or_a :a
              z.jump :z, :song_frame_finished
              # The song's parts have written; the effects that outrank it read their notes' entries
              # and log them first, then the song's parts do.
              z.call :effects_finish_pending if holds_voices?
              z.load :ix, CHANNEL_BASE
              z.load :a, [PART_COUNT]
              if holds_voices?
                z.call :channels_finish
              else
                z.load [LOOP_COUNT], :a
                z.label :song_frame_part_finish
                z.load :a, [LOOP_COUNT]
                z.or_a :a
                z.jump :z, :song_frame_parts_finished
                z.dec :a
                z.load [LOOP_COUNT], :a
                z.call :part_finishing
                z.load :de, CHANNEL_BYTES
                z.add_index :ix, :de
                z.jump :song_frame_part_finish
                z.label :song_frame_parts_finished
              end
              z.xor_a :a
              z.load [PENDING_PARTS], :a
              z.label :song_frame_finished
              z.load :a, [FALLING]
              z.or_a :a
              z.call :nz, :falls_step
              z.load :a, [FADING]
              z.or_a :a
              z.call :nz, :fades_step
              # Parts that come round each on its own leave the song's own tick where it is, as the
              # interpreter does (Reference::Player#advance_part_frames): it does not come round.
              z.load :a, [PLAYS_ONCE]
              z.cp_a Z80SongTable::SONG_PARTS_LOOP
              z.ret :z
              z.load :hl, [FRAME]
              z.inc :hl
              z.load [FRAME], :hl
              z.load :de, [LENGTH]
              z.or_a :a
              z.sbc_hl :de
              z.ret :c
              z.load :a, [PLAYS_ONCE]
              z.or_a :a
              z.jump :z, :song_comes_round
              z.load :a, [PLAYING]
              z.load [ENDED], :a
              z.ret
              z.label :song_comes_round
              z.load :hl, [LOOP_TO]
              z.load [FRAME], :hl
              # Every voice forgets the instrument it loaded (Reference::Player#advance_song_frame).
              z.load :ix, CHANNEL_BASE
              z.load :a, [PART_COUNT]
              z.load [LOOP_COUNT], :a
              z.label :forget_instrument
              z.load :a, [LOOP_COUNT]
              z.or_a :a
              z.ret :z
              z.dec :a
              z.load [LOOP_COUNT], :a
              z.load [:ix, PART_LOADED], 0xFF
              z.load :de, CHANNEL_BYTES
              z.add_index :ix, :de
              z.jump :forget_instrument
              # A held tune walks no part and moves no frame; its notes' falls and fades go on.
              z.label :song_frame_held
              z.call :effects_finish_pending if holds_voices?
              emit_own_fades_called(z)
              z.load :a, [FALLING]
              z.or_a :a
              z.call :nz, :falls_step
              z.load :a, [FADING]
              z.or_a :a
              z.jump :nz, :fades_step
              z.ret
            end

            # The fade of the game's own sound stepped, where a wake that walks the song steps it
            # (see :song_tick). A, HL, DE and BC are free there.
            def emit_own_fades_called(z)
              return unless own? && spare_program_bytes?

              z.load :a, [OWN_FADING]
              z.or_a :a
              z.call :nz, :own_fades_step
            end

            # The game's own sound (`beep`, `noise`, `wave`, `stop_wave`), taken from the ring by
            # :take_player_command, which has the request's byte in A and HL on it. A beep, a
            # noise and a wave are each a number of a row in the cartridge's table and a sound log
            # entry (:own_wave, :own_beep, :own_noise), and `stop_wave` the entry alone
            # (:own_silence); the sound's own writes are made as the wake ends (:wave_flush,
            # :psg_flush). Each number the 68000 handed the routine is a long, high byte first, so
            # a command's bytes are the request, the first number's four bytes and the second's: HL
            # walks them with INC L, since the ring is one page and a place in it wraps by itself.
            # BC is kept by the caller; A, DE, HL and IX are free. The sound log's own request is
            # the driver's (ClockDriver#emit_sound_log), not one of these.
            #
            # A voice the game's sound takes is the sound's until a song's note is struck on it
            # (:own_fade_taken_back), and the game's sound stops what a song's note on the voice was
            # doing by itself (Reference::Player#game_sound_on): its wobble, its tone shapes and its
            # swell under the music volume, and a fall or a fade it had, which the sound's own
            # loudness replaces (:own_loud_set).
            def emit_own_commands(z)
              z.label :player_own_command
              z.sub_a own_request_base
              z.jump :z, :own_silence
              z.dec :a # the log's entry: the driver takes it itself
              z.jump :z, :player_command_done
              z.dec :a
              z.jump :z, :own_stop_wobble
              z.dec :a
              z.jump :z, :own_stop_shapes
              z.dec :a
              z.jump :z, level? ? :own_stop_swell : :player_command_done
              z.dec :a
              z.jump :z, ClockDriver.takes_wave? ? :own_wave : :player_command_done
              z.dec :a
              z.jump :z, :own_beep
              z.dec :a
              z.jump :z, :own_noise
              if ClockDriver.takes_plays?
                z.dec :a
                z.jump :z, :own_play_sample
                z.dec :a
                z.jump :z, :own_stop_sample
              end
              z.jump :player_command_done
              emit_own_wave(z) if ClockDriver.takes_wave?
              emit_own_psg_sound(z)
              emit_psg_flush(z)
              emit_own_loud(z)
              emit_own_silence(z)
              emit_own_stops(z)
              emit_own_fade_taken_back(z)
            end

            # A `wave`, by the number of its row (the request's first number, from 0) and its sound
            # log entry (the second): the wake
            # writes it once every request is taken (:wave_flush), so this keeps the row asked for,
            # the last of the wake's, and forgets a stop asked before it. The log's entry is made
            # at the take and the chip's writes later in the wake, so TICKING says the two can
            # differ until the wake is over (the wave's request goes before its log entry).
            def emit_own_wave(z)
              z.label :own_wave
              z.xor_a :a
              z.load [WAVE_STOP_AFTER], :a
              z.load :de, WAVE_WANTED
              z.jump_relative :own_psg_sound
            end

            # :wave_flush, once a wake with the cartridge's window open: the wave asked for (the
            # last of the wake's) has its eight writes of the FM chip read from its row of the
            # table and made, then the voice keyed off where a stop came after it (:own_silence). A
            # wake with none asked costs the look. The key-on is the last write, and a note of the
            # FM chip is held to start soon after the wake's overflow, so the writes are made with
            # the fewest instructions between them: the row's place is told by the 68000
            # (ClockDriver::WAVES_AT), the bytes are read in line, and the count is kept in D.
            def emit_wave_flush(z)
              z.label :wave_flush
              z.load :a, [WAVE_WANTED]
              z.or_a :a
              z.ret :z
              z.dec :a
              z.load :l, :a
              z.load :h, 0
              4.times { z.add_hl :hl } # a row is 16 bytes
              z.load :de, [ClockDriver::WAVES_AT]
              z.add_hl :de
              z.ex_de_hl
              z.call :table_open
              z.load :a, 1
              z.load [ClockDriver::WRITING], :a
              z.load :d, Z80SongTable::WAVE_WRITES
              z.label :wave_flush_write
              2.times do |byte|
                z.load :a, [:hl]
                z.inc :hl
                z.bit 7, :h
                z.call :z, :fetch_crossed
                z.load :e, :a if byte.zero?
              end
              z.call :wave_put
              z.dec :d
              z.jump :nz, :wave_flush_write
              z.xor_a :a
              z.load [ClockDriver::WRITING], :a
              z.load [WAVE_WANTED], :a
              z.load :a, [WAVE_STOP_AFTER]
              z.or_a :a
              z.ret :z
              z.xor_a :a
              z.load [WAVE_STOP_AFTER], :a
              z.load :c, ChipWrites.key_code(0) | ChipWrites::KEY_OFF
              z.load :a, ChipWrites::KEY
              z.jump :chip_write
              # The value in A written to the register in E, once the chip takes writes: its busy
              # flag (bit 7 of the status) is clear before the address and again before the data.
              z.label :wave_put
              z.push :af
              z.label :wave_put_busy_before_address
              z.load :a, [ClockDriver::YM_ADDRESS]
              z.and_a ClockDriver::BUSY
              z.jump_relative :nz, :wave_put_busy_before_address
              z.load :a, :e
              z.load [ClockDriver::YM_ADDRESS], :a
              z.label :wave_put_busy_before_data
              z.load :a, [ClockDriver::YM_ADDRESS]
              z.and_a ClockDriver::BUSY
              z.jump_relative :nz, :wave_put_busy_before_data
              z.pop :af
              z.load [ClockDriver::YM_DATA], :a
              z.ret
            end

            # A `beep`, a `noise` or (through :own_wave) a `wave`, by the number of its row (the
            # first number) and its sound log entry (the second), kept in BEEP_WANTED, NOISE_WANTED
            # or WAVE_WANTED for the wake to write once every request is taken (:psg_flush,
            # :wave_flush), the last of the wake's. TICKING says the log and the chip can differ
            # until the wake is over.
            def emit_own_psg_sound(z)
              z.label :own_beep
              z.load :de, BEEP_WANTED
              z.jump_relative :own_psg_sound
              z.label :own_noise
              z.load :de, NOISE_WANTED
              z.label :own_psg_sound
              4.times { z.inc :l }
              z.load :a, [:hl]
              z.inc :a
              z.load [:de], :a
              z.load :a, 1
              z.load [TICKING], :a
              if ClockDriver.logs_sound?
                3.times { z.inc :l }
                z.load :d, [:hl]
                z.inc :l
                z.load :e, [:hl]
                z.call :log_entry
              end
              z.jump :player_command_done
            end

            # :psg_flush, once a wake with the cartridge's window open: the beep and the noise asked
            # for have their row read from the table, the PSG's bytes written and the voice's
            # loudness set (:own_loud_set), the beep before the noise.
            def emit_psg_flush(z)
              z.label :psg_flush
              z.load :de, BEEP_WANTED
              z.call :psg_flush_slot
              z.load :de, NOISE_WANTED
              # The row asked for in the slot DE points to, if one was, and the slot emptied.
              z.label :psg_flush_slot
              z.load :a, [:de]
              z.or_a :a
              z.ret :z
              z.load :c, :a
              z.xor_a :a
              z.load [:de], :a
              z.load :a, :c
              z.dec :a
              z.load :l, :a
              z.load :h, 0
              3.times { z.add_hl :hl } # a row is 8 bytes
              z.load :de, [ClockDriver::PSG_AT]
              z.add_hl :de
              z.ex_de_hl
              z.call :table_open
              z.call :fetch
              z.load :d, :a
              z.label :psg_play_byte
              z.call :fetch
              z.load [PSG], :a
              z.dec :d
              z.jump_relative :nz, :psg_play_byte
              z.call :fetch
              z.load :d, :a
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.jump :own_loud_set
            end
            # A voice set to a volume, fading by a step each wake where the step is below nought and
            # the volume above it (as the 68000 player's rt_sound_loud does). D the voice, E the
            # volume, A the step.
            def emit_own_loud(z)
              z.label :own_loud_set
              z.push :af
              z.load :a, :d
              z.call :voice_record_offset
              z.load :c, :a
              z.load :b, 0
              z.load :ix, VOICE_RECORDS
              z.add_index :ix, :bc
              z.load [:ix, RECORD_FALL + FALL_COUNT], 0 # a note struck plain stops a fall
              z.pop :af
              z.load [:ix, RECORD_FADE + FADE_STEP], 0
              z.bit 7, :a
              z.jump :z, :own_loud_written # no step, or a climb, which no sound of the game's makes
              z.neg
              z.or_a 1 << FADE_OWN_BIT
              z.load [:ix, RECORD_FADE + FADE_STEP], :a
              z.load :a, :e
              z.or_a :a
              z.jump :nz, :own_loud_fades
              z.load [:ix, RECORD_FADE + FADE_STEP], 0 # a sound that starts silent has nothing to fade
              z.jump :own_loud_written
              z.label :own_loud_fades
              z.load [:ix, RECORD_FADE + FADE_VOLUME], :a
              z.load [:ix, RECORD_FADE + FADE_COUNT], 0
              z.load [:ix, RECORD_FADE + FADE_COUNT + 1], 0
              z.load :a, 1
              z.load [OWN_FADING], :a
              z.label :own_loud_written
              z.load :a, :d
              z.and_a 3
              3.times { z.rrca }
              z.load :d, :a # the voice's number in the bits a register's first byte holds it
              z.load :c, :e
              z.load :hl, :attenuation
              z.add_hl :bc
              z.load :a, [:hl]
              z.or_a 0x90
              z.or_a :d
              z.load [PSG], :a
              z.ret
            end

            # `stop_wave`: the first FM voice, the wave's, keyed off, and the request's sound log
            # entry (the second number) made after it. A wave asked in this wake is still to be
            # written, and the voice is keyed off after it (:wave_flush).
            def emit_own_silence(z)
              z.label :own_silence
              if ClockDriver.takes_wave?
                z.load :a, [WAVE_WANTED]
                z.or_a :a
                z.jump_relative :z, :own_silence_wave_now
                z.load :a, 1
                z.load [WAVE_STOP_AFTER], :a
                z.jump_relative :own_silence_logged
                z.label :own_silence_wave_now
              end
              z.load :c, ChipWrites.key_code(0) | ChipWrites::KEY_OFF
              z.load :a, ChipWrites::KEY
              z.call :chip_write
              z.label :own_silence_logged
              if ClockDriver.logs_sound?
                7.times { z.inc :l }
                z.load :d, [:hl]
                z.inc :l
                z.load :e, [:hl]
                z.call :log_entry
              end
              z.jump :player_command_done
            end

            # A song's note on the channel the request names (from 1) stops what it did by itself:
            # the first byte of the channel's record, one of +voices+ records of 1 << +shift+ bytes
            # from +first+. A channel with no record is left alone. The swing of a wobble stays, for
            # a vibrato that carries.
            def emit_own_stops(z)
              [[:own_stop_wobble, WOBBLE_VOICES, RECORD_WOBBLE + WOBBLE_ACTIVE], [:own_stop_shapes, SHAPE_VOICES, RECORD_SHAPES + SHAPE_FLAGS],
               (level? ? [:own_stop_swell, SWELL_VOICES, RECORD_SWELL + SWELL_STEP] : nil)].compact.each do |name, voices, offset|
                z.label name
                z.load :b, voices
                z.load :e, offset
                z.jump :own_stop
              end
              # B the voices the kind has, E where its byte is in a record.
              z.label :own_stop
              4.times { z.inc :l }
              z.load :a, [:hl]
              z.dec :a
              z.cp_a :b # channel 0 is below the first and wraps to 255
              z.jump :nc, :player_command_done
              z.call :voice_record_offset
              z.add_a :e
              z.load :e, :a
              z.load :d, 0
              z.load :hl, VOICE_RECORDS
              z.add_hl :de
              z.load [:hl], 0
              z.jump :player_command_done
            end

            # :own_fade_taken_back, a song's note about to be written on the voice of the part IX
            # points to (a PSG part): a fade the game's own sound began on the voice is over.
            def emit_own_fade_taken_back(z)
              z.label :own_fade_taken_back
              z.load :e, RECORD_FADE + FADE_STEP
              z.call :voice_record
              z.bit FADE_OWN_BIT, [:hl]
              z.ret :z
              z.load [:hl], 0
              z.ret
            end

            # HL the place in the stream of the part IX points to, BC its bank, and the bank shown
            # in the window. The bank is loaded first and looked at before HL is, so a part whose
            # bank is the one shown already (every part of a song that is in one bank, the usual
            # case) costs one compare and no call; :rom_show_bank spoils HL, which is read after.
            def emit_part_place_shown(z)
              z.load :c, [:ix, PART_BANK]
              z.load :b, [:ix, PART_BANK + 1]
              z.load :hl, [ClockDriver::ROM_BANK_SHOWN]
              z.or_a :a
              z.sbc_hl :bc
              z.call :nz, :rom_show_bank
              z.load :l, [:ix, PART_PLACE]
              z.load :h, [:ix, PART_PLACE + 1]
            end

            # :part_step, for the part IX points to: its wait counted down, and each event due read
            # and played (:event_next).
            def emit_part_step(z, counted: false)
              z.label :part_step
              z.bit DONE_BIT, [:ix, PART_INFO]
              z.ret :nz
              z.load :l, [:ix, PART_WAIT]
              z.load :h, [:ix, PART_WAIT + 1]
              z.dec :hl
              z.load [:ix, PART_WAIT], :l
              z.load [:ix, PART_WAIT + 1], :h
              z.load :a, :h
              z.or_a :l
              z.ret :nz
              z.label :part_reload
              emit_part_place_shown(z)
              # A sound effect's event takes its voice from whatever the song left going on it
              # (Reference::Player#set_voice does, for each note an effect plays).
              if holds_voices?
                z.bit 6, [:ix, CHANNEL_RANK]
                z.call :nz, :effect_event_started
              end
              z.label :event_next
              emit_fetch(z)
              z.or_a :a
              z.jump :z, :event_rest
              z.cp_a Z80SongTable::NOTE
              z.jump :z, :event_note
              z.cp_a Z80SongTable::SET_VOLUME
              z.jump :z, :event_volume
              z.cp_a Z80SongTable::SET_PATCH
              z.jump :z, :event_patch
              z.cp_a Z80SongTable::LOOP
              z.jump :z, :event_loop
              z.cp_a Z80SongTable::NOTE_FALLS
              z.jump :z, :event_note_falls
              z.cp_a Z80SongTable::NOTE_ATTENUATED
              z.jump :z, :event_note_attenuated
              z.cp_a Z80SongTable::CLEAR_FALL
              z.jump :z, :event_clear_fall
              z.cp_a Z80SongTable::NOTE_FADES
              z.jump :z, :event_note_fades
              z.cp_a Z80SongTable::CLEAR_FADE
              z.jump :z, :event_clear_fade
              z.cp_a Z80SongTable::SET_SHAPES
              z.jump :z, :event_set_shapes
              z.cp_a Z80SongTable::CLEAR_SHAPES
              z.jump :z, :event_clear_shapes
              z.cp_a Z80SongTable::SET_SLIDE
              z.jump :z, :event_set_slide
              z.cp_a Z80SongTable::CLEAR_SLIDE
              z.jump :z, :event_clear_slide
              z.cp_a Z80SongTable::SET_WOBBLE
              z.jump :z, :event_set_wobble
              z.cp_a Z80SongTable::CLEAR_WOBBLE
              z.jump :z, :event_clear_wobble
              if recordings?
                z.cp_a Z80SongTable::NOTE_RECORDED
                z.jump :z, :event_recorded_note
                z.cp_a Z80SongTable::REST_RECORDED
                z.jump :z, :event_recorded_rest
                if glides?
                  z.cp_a Z80SongTable::GLIDE_RECORDED
                  z.jump :z, :event_recorded_glide
                end
              end
              if level?
                z.cp_a Z80SongTable::SET_CHANGES
                z.jump :z, :event_changes
              end
              z.set DONE_BIT, [:ix, PART_INFO]
              z.jump :event_saved
              if level?
                z.label :event_changes
                z.load :a, 1
                z.load [CHANGING], :a
                z.jump :event_next
              end
              z.label :event_volume
              emit_fetch(z)
              z.load [:ix, PART_VOLUME], :a
              z.jump :event_next
              z.label :event_patch
              emit_fetch(z)
              z.load [:ix, PART_PATCH], :a
              emit_fetch(z)
              z.load [:ix, PART_PATCH_ENTRY], :a
              emit_fetch(z)
              z.load [:ix, PART_PATCH_ENTRY + 1], :a
              z.jump :event_next
              z.label :event_loop
              # The voice forgets the instrument it loaded, as a part coming round does
              # (Reference::Player#advance_part_frames); the event it goes to loads it again.
              z.load [:ix, PART_LOADED], 0xFF
              emit_fetch(z)
              z.load :e, :a
              emit_fetch(z)
              z.load :d, :a
              z.call :table_open
              z.jump :event_next
              z.label :event_note_falls
              if level?
                z.load :a, [:ix, PART_VOLUME]
                z.load [WRITTEN], :a
              end
              # A song's first falling note finds the voices' counts as the song before left them:
              # they are cleared first.
              z.load :a, [FALLING]
              z.or_a :a
              z.call :z, :falls_cleared
              # NOTE_FALLS: the voice's record takes the steps, ticks between drops, ticks to the
              # first drop and the attenuation the note starts at. The stream's place (HL) is kept
              # while :voice_record_in_de finds the record.
              z.load :e, RECORD_FALL
              z.call :voice_record_in_de
              4.times do |field|
                emit_fetch(z)
                z.inc :a if field == 2 # the drops are counted down before they are looked at, and this tick's count is not one
                z.load [:de], :a
                z.inc :de unless field == 3
              end
              if level?
                z.call :level_fall_start
                z.load [:de], :a
              end
              z.add_a NAMED_ATTENUATION
              z.load [:ix, PART_VOLUME], :a
              z.load :a, 1
              z.load [FALLING], :a
              z.jump :event_note_pitch
              z.label :event_note_attenuated
              if level?
                z.load :a, [:ix, PART_VOLUME]
                z.load [WRITTEN], :a
              end
              z.load :e, RECORD_FALL
              z.call :voice_record_in_de
              emit_fetch(z)
              z.call :level_fall_start if level?
              z.add_a NAMED_ATTENUATION
              z.load [:ix, PART_VOLUME], :a
              z.jump :event_note_pitch
              z.label :event_clear_fall
              z.push :hl
              z.load :e, RECORD_FALL + FALL_COUNT
              z.call :voice_record
              z.load [:hl], 0
              z.pop :hl
              z.jump :event_next
              # NOTE_FADES: the step the note fades or swells by (FADE_UP_BIT set to climb), which
              # starts its voice's record at the part's volume, then the pitch as a NOTE has it.
              z.label :event_note_fades
              emit_fetch(z)
              if level?
                z.bit FADE_UP_BIT, :a
                z.jump :nz, :event_note_swells
                z.push :af
                z.call :swell_record_stopped
                z.pop :af
              end
              z.push :af
              z.load :a, [FADING]
              z.or_a :a
              z.call :z, :fades_cleared
              z.load :e, RECORD_FADE
              z.call :voice_record_in_de
              z.pop :af
              z.load [:de], :a
              z.inc :de
              z.load :a, [:ix, PART_VOLUME]
              if level?
                # The fade starts from the volume at the level; one that starts from nothing does
                # not fade.
                z.call :scale_a
                z.load [:de], :a
                z.or_a :a
                z.jump :nz, :event_fade_audible
                z.dec :de
                z.load [:de], :a
                z.inc :de
                z.label :event_fade_audible
              else
                z.load [:de], :a
              end
              z.inc :de
              z.xor_a :a
              z.load [:de], :a
              z.inc :de
              z.load [:de], :a
              z.load :a, 1
              z.load [FADING], :a
              z.label :event_fade_tail
              # A note that swells in from nothing is heard from its first step, so its voice is
              # written (a volume of nought is a rest to the writes): it is struck at the
              # attenuation of silence, named as
              # a fall names its own, and the record above counts it up from nought.
              z.load :a, [:ix, PART_VOLUME]
              z.or_a :a
              z.jump :nz, :event_note_pitch
              z.load [:ix, PART_VOLUME], NAMED_ATTENUATION + ChipWrites::SILENT
              z.jump :event_note_pitch
              emit_note_swells(z) if level?
              # CLEAR_FADE: the voice's last note faded or swelled and this one does not, or is a
              # rest, so its record stops stepping.
              z.label :event_clear_fade
              z.push :hl
              z.load :e, RECORD_FADE + FADE_STEP
              z.call :voice_record
              z.load [:hl], 0
              z.call :swell_record_stopped if level?
              z.pop :hl
              z.jump :event_next
              # SET_SHAPES: the shapes, then the number of the entry for shape 0, are kept in the
              # voice's record, struck fresh. The stream's place (HL) is kept while
              # :voice_record_in_de finds the record.
              z.label :event_set_shapes
              z.load :e, RECORD_SHAPES
              z.call :voice_record_in_de
              emit_fetch(z)
              z.load [:de], :a
              z.inc :de
              z.load :a, 1 << SHAPE_ACTIVE_BIT | 1 << SHAPE_FRESH_BIT
              z.load [:de], :a
              z.inc :de
              (2 + 4).times do |byte|
                emit_fetch(z)
                z.load [:de], :a
                z.inc :de unless byte == 5
              end
              z.load :a, [STEPPING]
              z.or_a 1 << SHAPING_BIT
              z.load [STEPPING], :a
              z.jump :event_next
              z.label :event_clear_shapes
              z.push :hl
              z.load :e, RECORD_SHAPES + SHAPE_FLAGS
              z.call :voice_record
              z.load [:hl], 0
              z.pop :hl
              z.jump :event_next
              # SET_SLIDE: the record's place in the table, turned into a place in the window and
              # its bank (:table_at, which spoils HL and BC, the stream's place) and kept in SLIDE.
              z.label :event_set_slide
              emit_fetch(z)
              z.load :e, :a
              emit_fetch(z)
              z.load :d, :a
              z.push :hl
              z.push :bc
              z.call :table_at
              z.load [SLIDE], :hl
              z.load [SLIDE + 2], :bc
              z.pop :bc
              z.pop :hl
              if counted
                z.xor_a :a
                z.load [SLIDE_DONE], :a # none of this record's frames are read yet
              end
              z.load :a, [STEPPING]
              z.or_a 1 << SLIDING_BIT
              z.load [STEPPING], :a
              z.jump :event_next
              z.label :event_clear_slide
              z.load :a, [STEPPING]
              z.and_a ~(1 << SLIDING_BIT) & 0xFF
              z.load [STEPPING], :a
              z.jump :event_next
              emit_wobble_events(z)
              z.label :event_note
              z.label :event_note_pitch
              emit_fetch(z)
              z.load [PITCH], :a
              emit_fetch(z)
              z.load [PITCH + 1], :a
              z.jump :event_entries
              z.label :event_rest
              z.xor_a :a
              z.load [PITCH], :a
              z.load [PITCH + 1], :a
              # The note's chip writes are made as soon as its pitch is known, and the rest of the
              # event (the entries' numbers, the wait, the log) is left for :part_finishing, after
              # every part has written: a part's reads of the cartridge and its log entries come
              # before the next part's first write otherwise.
              z.label :event_entries
              z.load [:ix, PART_PLACE], :l
              z.load [:ix, PART_PLACE + 1], :h
              z.load [:ix, PART_BANK], :c
              z.load [:ix, PART_BANK + 1], :b
              z.call :effects_written
              if level?
                z.bit YIELDED_BIT, [:ix, CHANNEL_FLAGS] if holds_voices?
                holds_voices? ? z.call(:z, :level_note_kept) : z.call(:level_note_kept)
              end
              z.set PENDING_BIT, [:ix, PART_INFO]
              z.load :a, 1
              z.load [PENDING_PARTS], :a
              z.ret
              z.label :event_saved
              z.ret
              if recordings?
                # A recorded note: the place of its row, then the same as a note of any part, but
                # the recording is started (ClockRecordings :recording_note), not a chip written.
                z.label :event_recorded_note
                if level?
                  emit_fetch(z)
                  z.load [LANE_LOUDNESS], :a
                end
                emit_fetch(z)
                z.load [PITCH], :a
                emit_fetch(z)
                z.load [PITCH + 1], :a
                z.or_a :a if glides?
                z.jump :event_recorded_written
                if glides?
                  # A glide names its row as a note does, and is told apart by the carry at
                  # :event_recorded_written (a note's and a rest's is clear there).
                  z.label :event_recorded_glide
                  if level?
                    emit_fetch(z)
                    z.load [LANE_LOUDNESS], :a
                  end
                  emit_fetch(z)
                  z.load [PITCH], :a
                  emit_fetch(z)
                  z.load [PITCH + 1], :a
                  z.scf
                  z.jump :event_recorded_written
                end
                z.label :event_recorded_rest
                z.xor_a :a
                z.load [PITCH], :a
                z.load [PITCH + 1], :a
                z.load [LANE_LOUDNESS], :a if level?
                z.label :event_recorded_written
                z.load [:ix, PART_PLACE], :l
                z.load [:ix, PART_PLACE + 1], :h
                z.load [:ix, PART_BANK], :c
                z.load [:ix, PART_BANK + 1], :b
                if glides?
                  z.jump :c, :event_recorded_glided
                  z.call :recording_note
                  z.jump :event_recorded_done
                  z.label :event_recorded_glided
                  z.call :recording_glide
                  z.label :event_recorded_done
                else
                  z.call :recording_note
                end
                if level? && ClockDriver.logs_sound?
                  # The note is held among the sounding voices unless a glide found nothing
                  # sounding (the interpreter records only a note it heard).
                  if glides?
                    z.bit YIELDED_BIT, [:ix, CHANNEL_FLAGS]
                    z.call :z, :level_lane_kept
                  else
                    z.call :level_lane_kept
                  end
                end
                z.set PENDING_BIT, [:ix, PART_INFO]
                z.load :a, 1
                z.load [PENDING_PARTS], :a
                z.ret
              end
            end

            # :part_finishing, for the part IX points to if its note's chip writes were made
            # (PENDING_BIT): the entries' numbers and the wait read from where the stream was left,
            # the log written, and then any events that follow at once.
            def emit_part_finish(z)
              z.label :part_finishing
              z.bit PENDING_BIT, [:ix, PART_INFO]
              z.ret :z
              z.res PENDING_BIT, [:ix, PART_INFO]
              emit_part_place_shown(z)
              [NOTE_ENTRY, VOICE_ENTRY].each do |place|
                2.times do |byte|
                  emit_fetch(z)
                  z.load [place + byte], :a
                end
              end
              z.bit NOISE_BIT, [:ix, PART_INFO]
              z.jump :z, :event_waits
              2.times do |byte|
                emit_fetch(z)
                z.load [HIT_ENTRY + byte], :a
              end
              z.label :event_waits
              z.call :fetch_wait
              z.load [:ix, PART_WAIT], :e
              z.load [:ix, PART_WAIT + 1], :d
              z.load [:ix, PART_PLACE], :l
              z.load [:ix, PART_PLACE + 1], :h
              z.load [:ix, PART_BANK], :c
              z.load [:ix, PART_BANK + 1], :b
              if holds_voices? || glides?
                z.bit YIELDED_BIT, [:ix, CHANNEL_FLAGS]
                z.jump :nz, :finishing_yielded
              end
              z.call :part_logged if ClockDriver.logs_sound?
              z.label :finishing_waited
              z.load :a, [:ix, PART_WAIT]
              z.or_a [:ix, PART_WAIT + 1]
              z.ret :nz
              z.call :part_reload
              z.jump :part_finishing
              if holds_voices? || glides?
                # A note that yielded, or a glide with nothing sounding, was neither written nor
                # logged. Its entries are read and its wait kept, and the mark is for this note
                # alone.
                z.label :finishing_yielded
                z.res YIELDED_BIT, [:ix, CHANNEL_FLAGS]
                z.jump :finishing_waited
              end
            end

            # :part_logged, a note's entries logged: only a build with the sound log has it.
            def emit_part_logged(z)
              z.label :part_logged
              z.load :de, [NOTE_ENTRY]
              z.call :log_entry
              # An FM note that loaded its instrument logs that between the note and its voice
              # (Reference::Player#play_song_frame).
              if recordings?
                z.load :a, [:ix, PART_INFO]
                z.bit FM_BIT, :a
                z.jump :z, :effects_voice_entry
                # A recorded note makes no voice entry, only its loudness (a game that sets the
                # music volume).
                z.and_a 7
                z.cp_a RECORDED_VOICE
                if level?
                  z.jump :z, :log_lane_loudness
                else
                  z.ret :z
                end
              else
                z.bit FM_BIT, [:ix, PART_INFO]
                z.jump :z, :effects_voice_entry
              end
              z.bit LOADED_BIT, [:ix, PART_INFO]
              z.jump :z, :effects_voice_entry
              z.load :e, [:ix, PART_PATCH_ENTRY]
              z.load :d, [:ix, PART_PATCH_ENTRY + 1]
              z.call :log_entry
              z.label :effects_voice_entry
              z.load :de, [VOICE_ENTRY]
              z.call :log_entry
              z.call :log_level_note if level?
              z.bit NOISE_BIT, [:ix, PART_INFO]
              z.ret :z
              z.load :de, [HIT_ENTRY]
              z.jump :log_entry
            end

            # :effects_written makes a note's writes to the chip (the writes
            # Genesis::ChipWrites.song_note
            # and .noise mean, for a note with no fall or fade), and :part_logged logs its entries
            # afterwards: a note is heard from its write, and the log is the Z80's own bookkeeping.
            def emit_effects(z, shape_step: nil, slides: false)
              emit_part_logged(z) if ClockDriver.logs_sound?
              if holds_voices?
                # :claim_channel, for the PSG part IX points to (Reference::Player#claim_channel):
                # OWNERS holds the rank of whoever holds each voice, nought for nobody. A part whose
                # rank is below the holder's yields: the carry is set and so is its YIELDED_BIT
                # (which :part_finishing clears), and the note keeps its time and is written and
                # logged nowhere. The part's SET_ events before the note (a fall, a shape, a wobble)
                # have already written the voice's record, which a sound effect that holds the voice
                # will have to keep apart. Otherwise the part holds
                # the voice, which a rest or a note with no volume lets go (:owner_released).
                # Spoils A, DE and HL; keeps BC.
                z.label :claim_channel
                z.load :a, [:ix, PART_INFO]
                z.and_a 3
                z.add_a OWNERS & 0xFF
                z.load :l, :a
                z.load :h, OWNERS >> 8
                z.load :a, [:hl]
                z.load :d, :a
                z.and_a RANK_PLACE_MASK
                z.load :e, :a
                z.load :a, [:ix, CHANNEL_RANK]
                z.and_a RANK_PLACE_MASK
                z.cp_a :e
                z.jump :c, :claim_yielded
                z.bit OWNER_SEEN_BIT, :d
                z.call :z, :owner_seen
                z.load :a, [:ix, CHANNEL_RANK]
                z.or_a 1 << OWNER_SEEN_BIT
                z.load [:hl], :a
                z.ret
                z.label :claim_yielded
                z.set YIELDED_BIT, [:ix, CHANNEL_FLAGS]
                z.ret
                # :owner_seen, a voice held for the first time: its place in the order voices were
                # first held in (ORDER_LIST), the order an effect that ends lets them go in. HL
                # kept.
                z.label :owner_seen
                z.push :hl
                z.load :a, [ORDER_COUNT]
                z.load :e, :a
                z.load :d, 0
                z.inc :a
                z.load [ORDER_COUNT], :a
                z.load :hl, ORDER_LIST
                z.add_hl :de
                z.load :a, [:ix, PART_INFO]
                z.and_a 3
                z.inc :a
                z.load [:hl], :a
                z.pop :hl
                z.ret
                # :owner_released, a part that rests or has no volume: nobody holds its voice (the
                # voice stays one that has been held).
                z.label :owner_released
                z.call :owner_of_part
                z.load :a, [:hl]
                z.and_a 1 << OWNER_SEEN_BIT
                z.load [:hl], :a
                z.ret
                # :owner_of_part, HL the owner byte of the voice the part IX points to plays (the
                # four bytes are in one page, so no carry). Spoils A.
                z.label :owner_of_part
                z.load :a, [:ix, PART_INFO]
                z.and_a 3
                z.add_a OWNERS & 0xFF
                z.load :l, :a
                z.load :h, OWNERS >> 8
                z.ret
              end
              z.label :effects_written
              z.bit FM_BIT, [:ix, PART_INFO]
              z.jump :nz, :effects_fm
              if holds_voices?
                z.call :claim_channel
                z.ret :c
              end
              z.call :own_fade_taken_back if own?
              z.load :a, [:ix, PART_INFO]
              z.and_a 3
              3.times { z.rrca }
              z.load :d, :a # the voice's number in the bits a register's first byte holds it
              z.bit NOISE_BIT, [:ix, PART_INFO]
              z.jump :nz, :effects_noise
              z.load :a, [PITCH]
              z.load :b, :a
              z.load :a, [PITCH + 1]
              z.or_a :b
              z.jump :z, :effects_silence
              z.load :a, [:ix, PART_VOLUME]
              z.or_a :a
              z.jump :z, :effects_silence
              emit_tone_write(z)
              z.call :attenuation_of_volume
              z.or_a 0x90
              z.or_a :d
              z.load [PSG], :a
              z.ret
              z.label :effects_silence
              z.load :a, 0x9F
              z.or_a :d
              z.load [PSG], :a
              holds_voices? ? z.jump(:owner_released) : z.ret
              z.label :effects_noise
              z.load :a, [PITCH]
              z.load :b, :a
              z.load :a, [PITCH + 1]
              z.or_a :b
              z.jump :z, :effects_noise_rest
              # The third voice's length of wave steps the noise (ChipWrites::NOISE_CLOCK_VOICE).
              emit_tone_write(z, noise: true)
              z.load :a, 0xE0 | ChipWrites::NOISE_CLOCKED_BY_TONE | ChipWrites::HISS
              z.bit RATTLE_BIT, [:ix, PART_INFO]
              z.jump :z, :effects_noise_setting
              z.load :a, 0xE0 | ChipWrites::NOISE_CLOCKED_BY_TONE
              z.label :effects_noise_setting
              z.load [PSG], :a
              z.call :attenuation_of_volume
              z.or_a 0x90 | (ChipWrites::NOISE_VOICE << 5)
              z.load [PSG], :a
              # A part whose hits fade starts the voice's fade at the hit's volume; a hit that
              # names its attenuation (a fall's, 16 and up) or is silent does not fade, and stops
              # one the last hit began.
              z.load :a, [:ix, PART_DECAY]
              z.or_a :a
              z.ret :z
              z.load :b, :a
              z.load :a, [FADING]
              z.or_a :a
              z.call :z, :fades_cleared
              z.load :hl, FADES + (ChipWrites::NOISE_VOICE * RECORD_BYTES)
              z.load :a, [:ix, PART_VOLUME]
              z.cp_a NAMED_ATTENUATION
              z.jump :nc, :fade_stops
              z.or_a :a
              z.jump :z, :fade_stops
              if level?
                z.call :scale_a
                z.or_a :a
                z.jump :z, :fade_stops
              end
              z.load :c, :a
              z.load [:hl], :b
              z.inc :hl
              z.load [:hl], :c
              z.inc :hl
              z.load [:hl], 0
              z.inc :hl
              z.load [:hl], 0
              z.load :a, 1
              z.load [FADING], :a
              z.ret
              z.label :fade_stops
              z.load [:hl], 0
              z.ret
              z.label :effects_noise_rest
              z.call :owner_released if holds_voices?
              z.load :a, 0x9F | (ChipWrites::NOISE_VOICE << 5)
              z.load [PSG], :a
              # A rest ends the fade of the hit before it.
              z.load :a, [:ix, PART_DECAY]
              z.or_a :a
              z.ret :z
              z.load :hl, FADES + (ChipWrites::NOISE_VOICE * RECORD_BYTES)
              z.load [:hl], 0
              z.ret
              # A = the chip's attenuation for the part's volume.
              z.label :attenuation_of_volume
              if level?
                # A volume under the music volume; a fall's named attenuation (16 and up) is not
                # one.
                z.load :a, [:ix, PART_VOLUME]
                z.cp_a NAMED_ATTENUATION
                z.call :c, :scale_a
                z.load :c, :a
              else
                z.load :c, [:ix, PART_VOLUME]
              end
              z.load :b, 0
              z.load :hl, :attenuation
              z.add_hl :bc
              z.load :a, [:hl]
              z.ret
              emit_falls(z)
              emit_fades(z)
              emit_shapes(z)
              emit_slides(z, shape_step: shape_step, slides: slides)
              emit_wobbles(z)
              emit_fm_effects(z)
            end

            # The falls of notes on the PSG's voices. :fall_record gives in HL the record of the
            # voice the part IX points to plays (FALLS, FALL_BYTES a voice), using A and DE and
            # keeping BC. :falls_step is below. A drop is due on the wake of its tick, as the
            # interpreter counts it (Audio::NoteFall#attenuation_at, the song laid out a tick a
            # frame).
            def emit_falls(z)
              z.label :falls_cleared
              z.load :e, RECORD_FALL + FALL_COUNT
              z.xor_a :a
              z.jump :records_cleared
              # :records_cleared, what every kind's clear is: one byte of every voice's record
              # ANDed with A, E the byte's place in the record (RECORD_FALL and the others, plus
              # the byte's own). A of nought clears it. Keeps BC and HL; spoils A and DE.
              z.label :records_cleared
              z.push :bc
              z.push :hl
              z.load :c, :a
              z.load :d, 0
              z.load :hl, VOICE_RECORDS
              z.add_hl :de
              z.load :de, RECORD_BYTES
              z.load :b, RECORD_VOICES
              z.label :records_cleared_voice
              z.load :a, [:hl]
              z.and_a :c
              z.load [:hl], :a
              z.add_hl :de
              z.decrement_jump_not_zero :records_cleared_voice
              z.pop :hl
              z.pop :bc
              z.ret
              # :voice_record, E the offset of a kind in the record (RECORD_FALL and the others)
              # and IX the part: HL the place of that kind's bytes in the record of the voice the
              # part plays. A and DE are spoiled and BC kept. :voice_record_in_de gives it in DE,
              # with HL kept, for a caller that holds the stream's place in HL.
              z.label :voice_record_in_de
              z.push :hl
              z.call :voice_record
              z.ex_de_hl
              z.pop :hl
              z.ret
              # :voice_record_offset, A a voice (0 to 3): A the voice number times RECORD_BYTES
              # (three sixteens). H is spoiled.
              z.label :voice_record_offset
              z.load :h, :a
              z.add_a :a
              z.add_a :h
              4.times { z.rlca }
              z.ret
              z.label :voice_record
              if holds_voices?
                # A part whose voice a higher rank holds sets its notes' kinds in a record nobody
                # reads.
                z.load :a, [EFFECTS_ACTIVE]
                z.or_a :a
                z.jump_relative :z, :voice_record_held
                z.load :a, [:ix, PART_INFO]
                z.and_a 3
                z.add_a OWNERS & 0xFF
                z.load :l, :a
                z.load :h, OWNERS >> 8
                z.load :a, [:hl]
                z.and_a RANK_PLACE_MASK
                z.load :d, :a
                z.load :a, [:ix, CHANNEL_RANK]
                z.and_a RANK_PLACE_MASK
                z.cp_a :d
                z.jump_relative :nc, :voice_record_held
                z.load :d, 0
                z.load :hl, UNREAD_RECORD
                z.add_hl :de
                z.ret
                z.label :voice_record_held
              end
              z.load :a, [:ix, PART_INFO]
              z.and_a 3
              z.call :voice_record_offset
              z.add_a :e
              z.load :e, :a
              z.load :d, 0
              z.load :hl, VOICE_RECORDS
              z.add_hl :de
              z.ret
              # :falls_step, once a tick after the parts: each voice that falls has its count taken
              # down, and where it runs out its attenuation moved by the steps (no further than
              # silent, where it stops falling) and written to the voice's loudness register, the
              # count set to the ticks between drops. D counts the voices still falling.
              z.label :falls_step
              z.load :ix, FALLS
              z.load :de, RECORD_BYTES
              z.load :b, 4
              z.load :c, 0x90
              z.load :h, 0 # the voices still falling
              z.label :falls_voice
              z.load :a, [:ix, FALL_COUNT]
              z.or_a :a
              z.jump :z, :falls_next
              z.dec :a
              z.load [:ix, FALL_COUNT], :a
              z.jump :nz, :falls_waiting
              z.load :a, [:ix, FALL_EVERY]
              z.load [:ix, FALL_COUNT], :a
              z.load :a, [:ix, FALL_ATTENUATION]
              z.add_a [:ix, FALL_STEPS]
              z.cp_a Audio::NoteFall::SILENT
              z.jump :c, :falls_kept
              z.load :a, Audio::NoteFall::SILENT
              z.load [:ix, FALL_COUNT], 0
              z.jump :falls_stored
              z.label :falls_kept
              z.inc :h
              z.label :falls_stored
              z.load [:ix, FALL_ATTENUATION], :a
              z.or_a :c
              z.load [PSG], :a
              z.jump :falls_next
              z.label :falls_waiting
              z.inc :h
              z.label :falls_next
              z.add_index :ix, :de
              z.load :a, :c
              z.add_a 0x20
              z.load :c, :a
              z.decrement_jump_not_zero :falls_voice
              z.load :a, :h
              z.load [FALLING], :a
              z.ret
            end

            # The fades of hits on the PSG's voices. :fades_step, once a tick after the parts:
            # each voice that fades takes the whole steps its count holds (a step of 1 is a little
            # over one a tick, so now and then it takes two), then the frame's COUNTED_A_FRAME
            # (0x0112) is added, so the hit's own tick counts nothing and the first step comes a
            # tick after it. A voice that moved is written, and one that reached silence stops
            # fading. :fades_cleared forgets the steps a song before left.
            def emit_fades(z)
              z.label :fades_cleared
              z.load :e, RECORD_FADE + FADE_STEP
              # A voice the game's own sound fades keeps its record (FADE_OWN_BIT).
              z.load :a, 1 << FADE_OWN_BIT if own?
              z.xor_a :a unless own?
              z.jump :records_cleared
              emit_fades_loop(z)
            end

            # The loop through the four voices' fade records, :fades_step, once a tick after a
            # song's parts. In a game with sounds of its own (own?) it is also :own_fades_step,
            # once a wake, and the one loop takes the records of the kind it is asked for: OWN_MODE
            # holds FADE_OWN_BIT for the game's own sound's fades and nought for a song's. The
            # voices still fading are counted in FADING, or in OWN_FADING.
            def emit_fades_loop(z)
              if own?
                z.label :fades_step
                z.xor_a :a
                z.load [OWN_MODE], :a
                z.jump :fades_loop
                z.label :own_fades_step
                z.load :a, 1 << FADE_OWN_BIT
                z.load [OWN_MODE], :a
              end
              z.label :fades_loop
              z.label :fades_step unless own?
              if spare_program_bytes?
                # Only a voice that fades is worked through (:fades_one), each voice's step looked
                # at where it is, in line: the turn of a loop through the records cost more for each
                # voice that fades nothing than the work for the voice that does, and in the wake
                # that switches the song this runs between the song's notes and the retail bound
                # for the fade's write.
                z.load :d, 0 # the voices still fading
                RECORD_VOICES.times do |voice|
                  z.load :a, [FADES + (voice * RECORD_BYTES) + FADE_STEP]
                  z.or_a :a
                  z.jump_relative :z, :"fades_skip_voice_#{voice}"
                  z.load :ix, FADES + (voice * RECORD_BYTES)
                  z.load :c, 0x90 + (voice << 5)
                  z.call :fades_one
                  z.label :"fades_skip_voice_#{voice}"
                end
                emit_fades_counted(z)
                z.label :fades_one # the voice at IX, its chip byte in C, A its step (not nought)
                emit_fade_voice(z)
                z.label :fades_next
                z.ret
              else
                z.load :ix, FADES
                z.load :b, 4
                z.load :c, 0x90
                z.load :d, 0 # the voices still fading
                z.label :fades_voice
                z.load :a, [:ix, FADE_STEP]
                z.or_a :a
                z.jump :z, :fades_next
                emit_fade_voice(z)
                z.label :fades_next
                z.push :de
                z.load :de, RECORD_BYTES
                z.add_index :ix, :de
                z.pop :de
                z.load :a, :c
                z.add_a 0x20
                z.load :c, :a
                z.dec :b
                z.jump :nz, :fades_voice
                emit_fades_counted(z)
              end
            end

            # The voices still fading counted, in OWN_FADING for the game's own sound's fades and in
            # FADING for a song's.
            def emit_fades_counted(z)
              if own?
                z.load :a, [OWN_MODE]
                z.or_a :a
                z.load :a, :d
                z.jump :z, :fades_counted_in_ticks
                z.load [OWN_FADING], :a
                z.ret
                z.label :fades_counted_in_ticks
              else
                z.load :a, :d
              end
              z.load [FADING], :a
              z.ret
            end

            # One voice's fade, for the record IX points to (its step in A, not nought) and its
            # chip byte in C: whole steps taken from its count, and the voice written if it moved.
            # Ends at :fades_next.
            def emit_fade_voice(z)
              if own?
                z.load :e, :a
                z.load :a, [OWN_MODE]
                z.xor_a :e
                z.bit FADE_OWN_BIT, :a
                z.jump :nz, :fades_next
                z.load :a, :e
              end
              z.and_a 7 # the step; FADE_UP_BIT says which way
              z.load :e, :a
              z.inc :d
              z.load :h, 0 # 1 once the voice has moved
              if spare_program_bytes?
                # A fade down (every fade of the game's own sound) keeps the count and the volume in
                # registers through the steps it takes and stores them once, which is a third of
                # the time the general turn below takes for each step.
                z.load :a, [:ix, FADE_COUNT + 1]
                z.bit FADE_UP_BIT, [:ix, FADE_STEP]
                z.jump :nz, :fades_take
                z.load :l, [:ix, FADE_VOLUME]
                z.label :fades_take_down
                z.cp_a :e
                z.jump_relative :c, :fades_taken_down
                z.sub_a :e
                z.load :h, 1
                z.dec :l
                z.jump_relative :nz, :fades_take_down
                z.load [:ix, FADE_COUNT + 1], :a
                z.load [:ix, FADE_VOLUME], :l
                z.jump :fades_stopped
                z.label :fades_taken_down
                z.load [:ix, FADE_COUNT + 1], :a
                z.load [:ix, FADE_VOLUME], :l
                z.jump :fades_counted
              end
              z.label :fades_take
              z.load :a, [:ix, FADE_COUNT + 1]
              z.cp_a :e
              z.jump :c, :fades_counted
              z.sub_a :e
              z.load [:ix, FADE_COUNT + 1], :a
              z.load :h, 1
              z.load :a, [:ix, FADE_VOLUME]
              z.bit FADE_UP_BIT, [:ix, FADE_STEP]
              z.jump :nz, :fades_climb
              z.dec :a
              z.load [:ix, FADE_VOLUME], :a
              z.jump :nz, :fades_take
              z.jump :fades_stopped
              z.label :fades_climb
              z.inc :a
              z.load [:ix, FADE_VOLUME], :a
              z.cp_a IR::Tunes::LOUDEST
              z.jump :nz, :fades_take
              z.label :fades_stopped
              z.load [:ix, FADE_STEP], 0 # silent or full: it stays there
              z.dec :d
              z.jump :fades_write
              z.label :fades_counted
              z.load :a, [:ix, FADE_COUNT]
              z.add_a IR::Tunes::COUNTED_A_FRAME & 0xFF
              z.load [:ix, FADE_COUNT], :a
              z.load :a, [:ix, FADE_COUNT + 1]
              z.adc_a IR::Tunes::COUNTED_A_FRAME >> 8
              z.load [:ix, FADE_COUNT + 1], :a
              z.load :a, :h
              z.or_a :a
              z.jump :z, :fades_next
              z.label :fades_write
              z.push :de
              z.load :a, [:ix, FADE_VOLUME]
              z.load :e, :a
              z.load :d, 0
              z.load :hl, :attenuation
              z.add_hl :de
              z.load :a, [:hl]
              z.pop :de
              z.or_a :c
              z.load [PSG], :a
            end

            # The tone shapes of square voices. :shape_record finds the record of the part IX points
            # to in HL. :shapes_step, once a wake after the song's tick, goes through the voices
            # that step: a voice struck this wake only starts counting, and one a wake on logs the
            # entry of its current shape where that is not the shape of the wake before (the lowest
            # two bits against the highest two), then turns the shapes a place round. SHAPING is set
            # to the voices still stepping. :shapes_cleared forgets what a song before left.
            def emit_shapes(z)
              z.label :shapes_cleared # and the slide: STEPPING is nought
              if holds_voices?
                # What a voice an effect holds does by itself goes on (the steps count themselves
                # again, as each wake finds what is left), and the song's slide is over.
                z.load :a, [STEPPING]
                z.and_a ~(1 << SLIDING_BIT) & 0xFF
                z.load [STEPPING], :a
                z.load :hl, OWNERS
                z.load :ix, VOICE_RECORDS
                z.load :de, RECORD_BYTES
                z.load :b, RECORD_VOICES
                z.label :shapes_cleared_voice
                z.bit 6, [:hl]
                z.jump_relative :nz, :shapes_cleared_kept
                z.load [:ix, RECORD_WOBBLE + WOBBLE_ACTIVE], 0
                z.load [:ix, RECORD_SHAPES + SHAPE_FLAGS], 0
                z.label :shapes_cleared_kept
                z.inc :hl
                z.add_index :ix, :de
                z.decrement_jump_not_zero :shapes_cleared_voice
                z.ret
              else
                z.xor_a :a
                z.load [STEPPING], :a
                # The bytes that make a voice do something by itself, nought in every voice; the
                # swing of a wobble (WOBBLE_LEFT and the rest) stays for a vibrato that carries.
                stopped = [RECORD_SHAPES + SHAPE_FLAGS]
                stopped.unshift(RECORD_SWELL + SWELL_STEP, RECORD_SWELL + SWELL_PENDING) if level?
                if spare_program_bytes?
                  # One pass of stores, written out: a store is thirteen T-states where one through
                  # IX is nineteen, and a turn of a loop through the records adds twenty-eight. This
                  # runs in the wake that switches the song, which has the load to pay for as well.
                  z.xor_a :a
                  RECORD_VOICES.times do |voice|
                    [*stopped, RECORD_WOBBLE + WOBBLE_ACTIVE].each { |offset| z.load [VOICE_RECORDS + (voice * RECORD_BYTES) + offset], :a }
                  end
                  z.ret
                else
                  stopped.each do |offset|
                    z.load :e, offset
                    z.xor_a :a
                    z.call :records_cleared
                  end
                  z.load :e, RECORD_WOBBLE + WOBBLE_ACTIVE
                  z.xor_a :a
                  z.jump :records_cleared
                end
              end
              z.label :shapes_step
              z.load :ix, SHAPES
              z.load :b, SHAPE_VOICES
              z.load :d, 0 # the voices still stepping
              z.label :shapes_voice
              z.load :a, [:ix, SHAPE_FLAGS]
              z.or_a :a
              z.jump :z, :shapes_next
              z.inc :d
              if holds_voices?
                z.push :de
                z.load :a, SHAPE_VOICES
                z.sub_a :b
                z.call :voice_held_still
                z.pop :de
                z.jump :c, :shapes_next
              end
              z.bit SHAPE_FRESH_BIT, [:ix, SHAPE_FLAGS]
              z.jump :nz, :shapes_fresh
              # The shape's change is logged only where the build has the sound log.
              if ClockDriver.logs_sound?
                z.load :a, [:ix, SHAPE_BITS]
                z.and_a 3
                z.load :e, :a
                z.load :a, [:ix, SHAPE_BITS]
                2.times { z.rlca }
                z.and_a 3
                z.cp_a :e
                z.jump :z, :shapes_turn
                z.push :bc
                z.push :de
                z.load :a, :e
                z.add_a SHAPE_OFFSETS
                z.load :e, :a
                z.load :d, 0
                z.push :ix
                z.pop :hl
                z.add_hl :de
                z.load :a, [:hl]
                z.load :e, :a
                z.load :l, [:ix, SHAPE_ENTRY]
                z.load :h, [:ix, SHAPE_ENTRY + 1]
                z.add_hl :de
                z.ex_de_hl
                z.call :log_entry
                z.pop :de
                z.pop :bc
                z.jump :shapes_turn
              else
                z.jump :shapes_turn
              end
              z.label :shapes_fresh
              z.res SHAPE_FRESH_BIT, [:ix, SHAPE_FLAGS]
              z.label :shapes_turn
              z.load :a, [:ix, SHAPE_BITS]
              2.times { z.rrca }
              z.load [:ix, SHAPE_BITS], :a
              z.label :shapes_next
              z.push :de
              z.load :de, RECORD_BYTES
              z.add_index :ix, :de
              z.pop :de
              z.dec :b
              z.jump :nz, :shapes_voice
              z.load :a, [STEPPING]
              z.and_a ~(1 << SHAPING_BIT) & 0xFF
              z.load :e, :a
              z.load :a, :d
              z.or_a :a
              z.load :a, :e
              z.jump :z, :shapes_stopped
              z.or_a 1 << SHAPING_BIT
              z.label :shapes_stopped
              z.load [STEPPING], :a
              z.ret
            end

            # :slides_step, after the song's tick while a note slides: the next word of the
            # note's record read (an end leaves the voice where it is, and SLIDE_SILENCE switches it
            # off), and where it is a length of wave, written to the voice's tone. It steps once a
            # wake, and on a clock that does not wake once a frame once for each frame due on the
            # wake, none or several (Audio::ShapeClock), so the slide takes the time its setting
            # names. The strike's own wake reads the first word, as the table counts it
            # (ChipWrites.slide_words), where a frame is due on it, else the next wake a frame is.
            def emit_slides(z, shape_step: nil, slides: false)
              counted = shape_step && slides # a game with no slide keeps the loop without one
              # :voices_step, what the wake steps after the song, as STEPPING says.
              # The wobbles first, then the shapes, the order the interpreter logs them in
              # (Reference::Player#finish_frame).
              z.label :voices_step
              if shape_step
                z.call :swells_prestep_due if level?
                z.call :slides_prestep if counted
                # Once for each frame due.
                z.label :voices_frame
                z.load :a, [SHAPE_FRAMES]
                z.or_a :a
                z.jump :z, :voices_slide
                z.dec :a
                z.load [SHAPE_FRAMES], :a
              end
              if level?
                z.load :a, [STEPPING]
                z.bit SWELLING_BIT, :a
                z.call :nz, :swells_wake
              end
              unless holds_voices? # a voice an effect holds is stepped anyway (:voice_held_still)
                z.load :a, [HELD]
                z.or_a :a
                z.jump :nz, shape_step ? :voices_frame : :voices_slide
              end
              z.load :a, [STEPPING]
              z.bit WOBBLING_BIT, :a
              z.call :nz, :wobbles_step
              z.load :a, [STEPPING]
              z.bit SHAPING_BIT, :a
              z.call :nz, :shapes_step
              z.jump :voices_frame if shape_step
              z.label :voices_slide
              if counted
                z.ret # its words are read before the frames (:slides_prestep)
              else
                z.load :a, [STEPPING]
                z.bit SLIDING_BIT, :a
                z.ret :z
              end
              z.label :slides_step
              z.load :hl, [SLIDE]
              z.load :bc, [SLIDE + 2]
              z.call :bank_shown
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.load [SLIDE], :hl
              z.load [SLIDE + 2], :bc
              z.load :a, :d
              z.cp_a ChipWrites::SLIDE_END >> 8 # a length of wave is under 1024
              z.jump :nz, :slides_tone
              z.load :a, :e
              z.cp_a ChipWrites::SLIDE_SILENCE & 0xFF
              z.jump :nz, :slides_ended
              z.load :a, 0x9F | (SLIDING_VOICE << 5)
              z.load [PSG], :a
              z.label :slides_ended
              z.load :a, [STEPPING]
              z.and_a ~(1 << SLIDING_BIT) & 0xFF
              z.load [STEPPING], :a
              z.ret
              z.label :slides_tone
              z.or_a :e
              z.ret :z
              z.load :a, :e
              z.load [PITCH], :a
              z.load :a, :d
              z.load [PITCH + 1], :a
              z.load :d, SLIDING_VOICE << 5
              emit_tone_write(z)
              z.ret
              emit_slides_prestep(z) if counted
            end

            # :slides_prestep, once a wake: the slide's word for each frame due, read before the
            # notes' bookkeeping in a tick and before the frames' wobbles and shapes in a wake that
            # walks none. A slide logs nothing, so no frame of it has to wait for another's log.
            def emit_slides_prestep(z)
              z.label :slides_prestep
              z.load :a, [SLIDE_DONE]
              z.or_a :a
              z.ret :nz
              z.load :a, 1
              z.load [SLIDE_DONE], :a
              z.load :a, [SHAPE_FRAMES]
              z.or_a :a
              z.ret :z
              z.load :b, :a
              z.label :slides_prestep_frame
              z.load :a, [STEPPING]
              z.bit SLIDING_BIT, :a
              z.ret :z
              z.push :bc
              z.call :slides_step
              z.pop :bc
              z.decrement_jump_not_zero :slides_prestep_frame
              z.ret
            end

            # SET_WOBBLE and CLEAR_WOBBLE, for the square voice the part IX points to plays.
            # :wobble_record gives its record in HL (A and DE spoiled, BC kept). SET_WOBBLE copies
            # the note's wobble from the stream (WOBBLE_STREAMED bytes), starts the record's wait,
            # and keeps the swing (WOBBLE_LEFT, WOBBLE_RISING) only where the vibrato carries.
            # CLEAR_WOBBLE stops the voice and leaves the swing where it is.
            def emit_wobble_events(z)
              z.label :event_set_wobble
              z.load :e, RECORD_WOBBLE
              z.call :voice_record_in_de
              z.load :a, 1
              z.load [:de], :a
              z.inc :de
              WOBBLE_STREAMED.times do |byte|
                z.call :fetch
                z.push :af if byte == WOBBLE_FLAGS - WOBBLE_WAIT
                z.load [:de], :a
                z.inc :de unless byte == WOBBLE_STREAMED - 1
              end
              z.pop :af
              z.bit WOBBLE_CARRIES_BIT, :a
              3.times { z.inc :de }
              z.load :a, 0
              z.load [:de], :a # WOBBLE_STATE
              z.jump :nz, :wobble_carried
              z.dec :de
              z.load [:de], :a # WOBBLE_RISING
              z.dec :de
              z.load [:de], :a # WOBBLE_LEFT
              z.label :wobble_carried
              z.load :a, [STEPPING]
              z.or_a 1 << WOBBLING_BIT
              z.load [STEPPING], :a
              z.jump :event_next
              z.label :event_clear_wobble
              z.push :hl
              z.load :e, RECORD_WOBBLE + WOBBLE_ACTIVE
              z.call :voice_record
              z.load [:hl], 0
              z.pop :hl
              z.jump :event_next
            end

            # :wobbles_step, once a wake after the song's tick while a voice wobbles. For each
            # voice that does: the wait counted down; then, where the swing has run out, it turns
            # (the other side of the note's pitch, above first), holds for the vibrato's speed, and
            # where that moves the voice's pitch writes its tone and logs the step's entry
            # (IR::Tunes::Wobble#stepped; the swing's low end is the note's own pitch for a depth of
            # one, where a turn to it moves nothing). WOBBLING_BIT stays set while a voice wobbles.
            # IX walks the voices' records, one turn of the loop for each, and B counts them down. A
            # voice's number as the tone writes name it (its bits of the first byte) comes from B.
            def emit_wobbles(z)
              z.label :wobbles_step
              z.push :ix
              z.load :ix, WOBBLES
              z.load :b, WOBBLE_VOICES
              z.load :c, 0 # the voices that wobble
              z.label :wobble_voice
              emit_wobble_voice(z)
              z.load :de, RECORD_BYTES
              z.add_index :ix, :de
              z.dec :b
              z.jump :nz, :wobble_voice
              z.pop :ix
              z.load :a, [STEPPING]
              z.and_a ~(1 << WOBBLING_BIT) & 0xFF
              z.load :e, :a
              z.load :a, :c
              z.or_a :a
              z.load :a, :e
              z.jump :z, :wobbles_stopped
              z.or_a 1 << WOBBLING_BIT
              z.label :wobbles_stopped
              z.load [STEPPING], :a
              z.ret
            end

            def emit_wobble_voice(z)
              at = ->(field) { [:ix, field] }
              z.load :a, at.call(WOBBLE_ACTIVE)
              z.or_a :a
              z.jump :z, :wobble_done
              z.inc :c
              if holds_voices?
                z.load :a, WOBBLE_VOICES
                z.sub_a :b
                z.call :voice_held_still
                z.jump :c, :wobble_done
              end
              z.load :a, at.call(WOBBLE_WAIT)
              z.or_a :a
              z.jump :z, :wobble_started
              z.dec :a
              z.load at.call(WOBBLE_WAIT), :a
              z.jump :wobble_done
              z.label :wobble_started
              z.load :a, at.call(WOBBLE_LEFT)
              z.or_a :a
              z.jump :nz, :wobble_hold
              z.load :a, at.call(WOBBLE_SPEED)
              z.load at.call(WOBBLE_LEFT), :a
              z.load :a, at.call(WOBBLE_RISING)
              z.xor_a 1
              z.load at.call(WOBBLE_RISING), :a
              z.jump :z, :wobble_down
              z.load :a, 1
              z.load at.call(WOBBLE_STATE), :a
              z.load :l, at.call(WOBBLE_UP)
              z.load :h, at.call(WOBBLE_UP + 1)
              z.load [PITCH], :hl
              z.load :e, at.call(WOBBLE_UP_ENTRY)
              z.load :d, at.call(WOBBLE_UP_ENTRY + 1)
              z.jump :wobble_write
              z.label :wobble_down
              z.load :a, at.call(WOBBLE_STATE)
              z.or_a :a
              z.jump :nz, :wobble_lowered
              z.load :a, at.call(WOBBLE_FLAGS)
              z.bit WOBBLE_LOW_IS_NOTE_BIT, :a
              z.jump :nz, :wobble_unmoved
              z.label :wobble_lowered
              z.load :a, 2
              z.load at.call(WOBBLE_STATE), :a
              z.load :l, at.call(WOBBLE_DOWN)
              z.load :h, at.call(WOBBLE_DOWN + 1)
              z.load [PITCH], :hl
              z.load :e, at.call(WOBBLE_DOWN_ENTRY)
              z.load :d, at.call(WOBBLE_DOWN_ENTRY + 1)
              z.label :wobble_write
              if ClockDriver.logs_sound?
                z.push :bc
                z.call :log_entry
                z.pop :bc
              end
              z.push :bc
              z.load :a, WOBBLE_VOICES
              z.sub_a :b
              3.times { z.rrca } # the voice number times 32
              z.load :d, :a
              emit_tone_write(z)
              z.pop :bc
              z.jump :wobble_hold
              z.label :wobble_unmoved
              z.load :a, 2
              z.load at.call(WOBBLE_STATE), :a
              z.label :wobble_hold
              z.load :a, at.call(WOBBLE_LEFT)
              z.dec :a
              z.load at.call(WOBBLE_LEFT), :a
              z.label :wobble_done
            end

            # The writes of an FM note and of the loading of its instrument, for the part IX points
            # to (Genesis::ChipWrites.fm_note and .fm_instrument): the registers are the voice's
            # own, the first operator's at $30, $40 and so on, plus the operator's place
            # (OPERATOR_PLACES) and the voice's place among the three of its half of the chip
            # (FM_SLOT), and the second half of the chip is written through its own pair of ports
            # (:chip_write_second).
            def emit_fm_effects(z)
              emit_fm_voice(z)
              emit_fm_note(z)
              emit_fm_instrument(z)
              emit_fm_patch_copy(z)
              emit_fm_writes(z)
            end

            # :effects_fm: FM_SLOT and FM_KEY worked out from the part's voice, then a note's
            # writes.
            def emit_fm_voice(z)
              z.label :effects_fm
              z.load :a, [:ix, PART_INFO]
              z.and_a 7
              z.load :b, :a
              z.cp_a 3
              z.jump :nc, :effects_fm_second_half
              z.load [FM_SLOT], :a
              z.load :a, :b
              z.load [FM_KEY], :a
              z.load :iy, ClockDriver::YM_ADDRESS
              z.jump :effects_fm_chosen
              z.label :effects_fm_second_half
              z.sub_a 3
              z.load [FM_SLOT], :a
              z.load :a, :b
              z.inc :a # the chip counts its voices 0 to 2 and then 4 to 6
              z.load [FM_KEY], :a
              z.load :iy, ClockDriver::YM_ADDRESS + 2 # the second half of the chip has ports of its own
              z.label :effects_fm_chosen
              z.res LOADED_BIT, [:ix, PART_INFO]
              # A rest, or a note too quiet to hear, only lets the voice go.
              z.load :a, [PITCH]
              z.load :b, :a
              z.load :a, [PITCH + 1]
              z.or_a :b
              z.jump :z, :fm_key_off
              z.load :a, [:ix, PART_VOLUME]
              z.or_a :a
              z.jump :nz, :fm_sounding
              z.label :fm_key_off
              z.load :a, [FM_KEY]
              z.load :c, :a
              z.load :a, ChipWrites::KEY
              z.jump :chip_write
            end

            # :fm_sounding: the instrument loaded if the voice does not hold it, then the voice
            # keyed off, its carriers set for the volume, both speakers, its pitch and the key on.
            def emit_fm_note(z)
              z.label :fm_sounding
              z.load :a, [:ix, PART_PATCH]
              z.call :fm_patch_copy
              z.load :a, [:ix, PART_PATCH]
              z.cp_a [:ix, PART_LOADED]
              z.jump :z, :fm_note_writes
              z.set LOADED_BIT, [:ix, PART_INFO]
              z.load :a, [:ix, PART_PATCH]
              z.load [:ix, PART_LOADED], :a
              z.call :fm_instrument
              z.label :fm_note_writes
              z.call :fm_key_off
              # E the volume's step down, each heard operator's level its own and that.
              z.load :a, [:ix, PART_VOLUME]
              z.call :scale_a if level?
              z.cp_a 16
              z.jump :c, :fm_volume_in_range
              z.load :a, 15
              z.label :fm_volume_in_range
              z.load :e, :a
              z.load :d, 0
              z.load :hl, :fm_volume_down
              z.add_hl :de
              z.load :e, [:hl]
              4.times do |operator|
                z.load :a, [PATCH_BUFFER + 1]
                z.bit operator, :a
                z.jump :z, :"fm_level_skip_#{operator}"
                z.load :a, [PATCH_BUFFER + 3 + (7 * operator) + 1]
                z.add_a :e
                z.cp_a ChipWrites::QUIETEST + 1
                z.jump :c, :"fm_level_in_range_#{operator}"
                z.load :a, ChipWrites::QUIETEST
                z.label :"fm_level_in_range_#{operator}"
                z.load :c, :a
                z.load :a, ChipWrites::OPERATOR_LEVEL + ChipWrites::OPERATOR_PLACES[operator]
                z.call :fm_write_slot
                z.label :"fm_level_skip_#{operator}"
              end
              z.load :a, [PATCH_BUFFER + Z80SongTable::PATCH_SPEAKERS_AT]
              z.load :c, :a
              z.load :a, ChipWrites::SPEAKERS
              z.call :fm_write_slot
              z.load :a, [PITCH]
              z.load :c, :a
              z.load :a, ChipWrites::FREQUENCY_HIGH
              z.call :fm_write_slot
              z.load :a, [PITCH + 1]
              z.load :c, :a
              z.load :a, ChipWrites::FREQUENCY_LOW
              z.call :fm_write_slot
              z.load :a, [FM_KEY]
              z.or_a ChipWrites::KEY_ON
              z.load :c, :a
              z.load :a, ChipWrites::KEY
              z.jump :chip_write
            end

            # :fm_instrument, from the copy in PATCH_BUFFER: the voice keyed off, each operator's
            # settings and envelope (its level only where it is not heard, which a note sets), the
            # slow wave's speed if the instrument has one, and the algorithm and feedback. The
            # writes are made in the one stretch (WRITING held through it).
            #
            # The chip's operator registers of one kind are 16 apart ($30 settings, $40 level, $50
            # attack and so on), and the patch keeps an operator's seven bytes in that order, so an
            # operator is one run of writes with the register stepping up by 16 and the patch
            # pointer by one (:fm_instrument_run), the way a retail driver loops through its write
            # helper. D is the register to write. The operators' places (OPERATOR_PLACES) differ by
            # no rule, so each :fm_instrument_operator is given in A how far its first register is
            # from where D stands after the operator before. E holds the heard operators' bits, so
            # each operator takes its bit off the bottom.
            def emit_fm_instrument(z)
              z.label :fm_instrument
              z.call :fm_key_off
              z.load :a, 1
              z.load [ClockDriver::WRITING], :a
              z.load :hl, PATCH_BUFFER + 3
              z.load :c, [:hl]
              z.inc :hl
              z.load :a, [PATCH_BUFFER + 1]
              z.load :e, :a
              z.load :a, [FM_SLOT]
              z.add_a ChipWrites::OPERATOR_SETTINGS + ChipWrites::OPERATOR_PLACES.first
              z.load :d, :a
              ChipWrites::OPERATOR_PLACES.each_with_index do |place, operator|
                z.load :a, operator.zero? ? 0 : (place - ChipWrites::OPERATOR_PLACES[operator - 1] - FM_OPERATOR_REGISTER_SPAN) & 0xFF
                z.call :fm_instrument_operator
              end
              z.xor_a :a
              z.load [ClockDriver::WRITING], :a
              z.load :a, [PATCH_BUFFER + 2]
              z.cp_a Z80SongTable::NO_LFO
              z.jump :z, :fm_instrument_no_lfo
              z.or_a ChipWrites::LFO_ON
              z.load :c, :a
              z.load :a, ChipWrites::LFO
              z.call :chip_write
              z.label :fm_instrument_no_lfo
              z.load :a, [PATCH_BUFFER]
              z.load :c, :a
              z.load :a, ChipWrites::ALGORITHM
              z.jump :fm_write_slot
              emit_fm_instrument_operator(z)
            end

            # The operator's writes: :fm_instrument_operator, A the step to its first register from
            # D, E the heard operators' bits (the lowest this operator's, shifted off at the end).
            # It writes seven registers, or six where the operator is heard (its level is the
            # note's), with C the first byte and HL at the one after. Each write is in line, a call
            # for each costing about as much again as the write: the register D written once the
            # chip is ready, then the byte C, then D stepped on by 16 and the next byte read while
            # the chip is still busy with the write, so that it is written the moment the chip is
            # ready and the read does not wait behind the busy flag. The last write reads the next
            # operator's first byte, which is how the operator after it begins.
            def emit_fm_instrument_operator(z)
              waits = 0
              write = lambda do
                2.times do |port|
                  z.label :"fm_instrument_wait_#{waits}"
                  z.load :a, [ClockDriver::YM_ADDRESS]
                  z.and_a ClockDriver::BUSY
                  z.jump_relative :nz, :"fm_instrument_wait_#{waits}"
                  waits += 1
                  z.load [:iy, port], port.zero? ? :d : :c
                end
                z.load :a, :d
                z.add_a 0x10
                z.load :d, :a
                z.load :c, [:hl]
                z.inc :hl
              end
              z.label :fm_instrument_operator
              z.add_a :d
              z.load :d, :a
              write.call
              z.bit 0, :e
              z.jump :nz, :fm_instrument_heard
              write.call
              z.label :fm_instrument_envelope
              (FM_OPERATOR_BYTES - 2).times { write.call }
              z.srl :e
              z.ret
              # The level the note sets is passed over, the register and the byte both.
              z.label :fm_instrument_heard
              z.load :c, [:hl]
              z.inc :hl
              z.load :a, :d
              z.add_a 0x10
              z.load :d, :a
              z.jump :fm_instrument_envelope
            end

            # :fm_patch_copy, A the patch's number: its PATCH_BYTES copied from the table to
            # PATCH_BUFFER.
            def emit_fm_patch_copy(z)
              z.label :fm_patch_copy
              z.load :l, :a
              z.load :h, 0
              5.times { z.add_hl :hl } # PATCH_BYTES is 32
              z.push :hl
              z.load :de, Z80SongTable::PATCHES_PLACE_AT
              z.call :table_open
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.pop :hl
              z.add_hl :de
              z.ex_de_hl
              z.call :table_open
              z.load :de, PATCH_BUFFER
              # A patch that is all in the window is copied in one block; one that runs on into the
              # next bank, as the table can, is read a byte at a time.
              z.load :a, :h
              z.cp_a 0xFF # the last page of the window is the slow way, which is surely whole
              z.jump :z, :fm_patch_copy_byte
              z.push :bc
              z.load :bc, Z80SongTable::PATCH_BYTES
              z.ldir
              z.pop :bc
              z.ret
              z.label :fm_patch_copy_byte
              z.call :fetch
              z.load [:de], :a
              z.inc :e
              z.load :a, :e
              z.cp_a (PATCH_BUFFER + Z80SongTable::PATCH_BYTES) & 0xFF
              z.jump :nz, :fm_patch_copy_byte
              z.ret
            end

            # :fm_write_slot, A a register of the voice's first slot (its base and operator's place)
            # and C the value: written to the voice's own register through the ports IY points to
            # (the voice's half of the chip), with the chip's busy flag looked at before each write
            # (:chip_write's way, which :chip_write_second shares). :fm_put writes the byte HL
            # points to, and moves HL on.
            def emit_fm_writes(z)
              z.label :fm_put
              z.load :c, [:hl]
              z.inc :hl
              z.label :fm_write_slot
              z.load :b, :a
              z.load :a, [FM_SLOT]
              z.add_a :b
              z.load :d, :a
              z.load :a, 1
              z.load [ClockDriver::WRITING], :a
              z.label :fm_busy_before_address
              z.load :a, [ClockDriver::YM_ADDRESS]
              z.and_a ClockDriver::BUSY
              z.jump :nz, :fm_busy_before_address
              z.load [:iy, 0], :d
              z.label :fm_busy_before_data
              z.load :a, [ClockDriver::YM_ADDRESS]
              z.and_a ClockDriver::BUSY
              z.jump :nz, :fm_busy_before_data
              z.load [:iy, 1], :c
              z.xor_a :a
              z.load [ClockDriver::WRITING], :a
              z.ret
            end

            # A PSG voice's two bytes for the length of wave in PITCH: the first byte holds the
            # voice and the length's low four bits, then the length's top six bits. The voice is D
            # (its number times 32), or with +noise+ the voice that clocks the noise. Spoils A and
            # B. Where a game's channels can hold voices (holds_voices?) the four writes share one
            # routine, :tone_written, which is what pays in program bytes for the owners'
            # bookkeeping; a game with songs alone has a copy at each, which costs the call and
            # return less.
            def emit_tone_write(z, noise: false)
              if holds_voices?
                z.load :d, ChipWrites::NOISE_CLOCK_VOICE << 5 if noise
                z.call :tone_written
              else
                emit_tone(z, noise ? 0x80 | (ChipWrites::NOISE_CLOCK_VOICE << 5) : 0x80)
              end
            end

            def emit_tone(z, first)
              z.load :a, [PITCH]
              z.and_a 0x0F
              z.or_a first
              z.or_a :d if first == 0x80
              z.load [PSG], :a
              z.load :a, [PITCH]
              4.times { z.rrca }
              z.and_a 0x0F
              z.load :b, :a
              z.load :a, [PITCH + 1]
              4.times { z.rlca }
              z.and_a 0x30
              z.or_a :b
              z.load [PSG], :a
            end

            # :tone_written, the shared copy of the above for a voice D names.
            def emit_shared_tone(z)
              z.label :tone_written
              emit_tone(z, 0x80)
              z.ret
            end

            # Reading the table through the window: :table_at gives the window place in HL and the
            # bank in BC of the byte +offset+ DE into the table (the table's own place and bank are
            # the 68000's to tell, ClockDriver#emit_table_told), :table_open that and the bank shown
            # (:bank_shown, which keeps HL, as the reader's :rom_show_bank does not), :fetch the
            # byte at HL as A and on one (into the next bank at the end of the window), :fetch_wait
            # a wait (one byte, or two with the top bit set) as DE, and :list_song the song at place
            # E of list D as A (nought where outside the list). Each cartridge read is under
            # :rom_open.
            def emit_table_reading(z)
              z.label :table_at
              z.load :hl, [ClockDriver::TABLE_PLACE]
              z.res 7, :h
              z.add_hl :de
              z.load :a, 0
              z.rla
              z.add_a :a
              z.bit 7, :h
              z.jump :z, :table_at_in_window
              z.inc :a
              z.label :table_at_in_window
              z.set 7, :h
              z.load :bc, [ClockDriver::TABLE_BANK]
              z.add_a :c
              z.load :c, :a
              z.ret :nc
              z.inc :b
              z.ret
              if !spare_program_bytes?
                z.label :table_open
                z.call :table_at
              else
                # :table_open is :table_at then :bank_shown, written out in one routine: a song's
                # load calls it twice, and the calls and returns between the two cost more
                # than the bank compare they lead to. A bank shown already is two byte compares.
                z.label :table_open
                z.load :hl, [ClockDriver::TABLE_PLACE]
                z.res 7, :h
                z.add_hl :de
                z.load :a, 0
                z.rla
                z.add_a :a
                z.bit 7, :h
                z.jump_relative :z, :table_open_in_window
                z.inc :a
                z.label :table_open_in_window
                z.set 7, :h
                z.load :bc, [ClockDriver::TABLE_BANK]
                z.add_a :c
                z.load :c, :a
                z.jump_relative :nc, :table_open_bank_known
                z.inc :b
                z.label :table_open_bank_known
                z.load :a, [ClockDriver::ROM_BANK_SHOWN]
                z.xor_a :c
                z.jump_relative :nz, :bank_shown
                z.load :a, [ClockDriver::ROM_BANK_SHOWN + 1]
                z.xor_a :b
                z.ret :z
              end
              z.label :bank_shown
              z.push :hl
              z.call :rom_show_bank
              z.pop :hl
              z.ret
              z.label :fetch
              z.load :a, [:hl]
              z.inc :hl
              z.bit 7, :h
              z.ret :nz
              z.label :fetch_crossed
              z.push :af
              z.inc :bc
              z.call :rom_show_bank
              z.load :hl, 0x8000
              z.pop :af
              z.ret
              z.label :fetch_wait
              emit_fetch(z)
              z.cp_a 0x80
              z.jump :nc, :fetch_wait_two
              z.load :e, :a
              z.load :d, 0
              z.ret
              z.label :fetch_wait_two
              z.and_a 0x7F
              z.load :d, :a
              emit_fetch(z)
              z.load :e, :a
              z.ret
              z.label :list_song
              z.load [LIST_ASKED], :de
              z.call :rom_open
              z.load :de, Z80SongTable::LISTS_PLACE_AT
              z.call :table_open
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.load :h, :d
              z.load :l, :e
              z.load :a, [LIST_ASKED + 1]
              z.add_a :a
              z.load :e, :a
              z.load :d, 0
              z.add_hl :de
              z.ex_de_hl
              z.call :table_open
              z.call :fetch
              z.load :e, :a
              z.call :fetch
              z.load :d, :a
              z.call :table_open
              z.call :fetch
              z.load :d, :a # how many songs the list has
              z.load :a, [LIST_ASKED]
              z.cp_a :d
              z.jump :nc, :list_song_outside
              z.label :list_song_skip
              z.load :a, [LIST_ASKED]
              z.or_a :a
              z.jump :z, :list_song_take
              z.dec :a
              z.load [LIST_ASKED], :a
              z.call :fetch
              z.jump :list_song_skip
              z.label :list_song_take
              z.call :fetch
              z.jump :list_song_closed
              z.label :list_song_outside
              z.xor_a :a
              z.label :list_song_closed
              z.push :af
              z.call :rom_close
              z.pop :af
              z.ret
            end

            # ### The music volume
            #
            # Only in a game that sets it (ClockDriver.follows_level?). The level is applied at the
            # start of a wake, before any note of it (:level_apply), and a note struck is sounded at
            # it.
            #
            # :level_table builds SCALED, the volume of each written volume at the level, so that a
            # volume at the level is one read.
            # :scale_a gives A at the level, keeping every other register.
            def emit_level(z, shape_step: nil)
              z.label :level_table
              z.load :hl, SCALED
              z.load :b, 16
              z.load :c, 0
              z.load :a, [LEVEL]
              z.load :d, :a
              z.label :level_table_next
              z.load :a, :c
              4.times { z.rrca }
              z.and_a 0x0F
              z.load [:hl], :a
              z.inc :hl
              z.load :a, :c
              z.add_a :d
              z.load :c, :a
              z.decrement_jump_not_zero :level_table_next
              z.ret
              z.label :scale_a
              z.push :hl
              z.push :de
              z.load :e, :a
              z.load :d, 0
              z.load :hl, SCALED
              z.add_hl :de
              z.load :a, [:hl]
              z.pop :de
              z.pop :hl
              z.ret
              # :level_fall_start, A the attenuation a note that falls starts at as the table has
              # it (the volume as written, or the attenuation the note names): A the one it starts
              # at under the level. Where the level leaves the volume as it is, that is A as it
              # came, so a note that names an attenuation keeps it at the full level; else the
              # attenuation of the volume at the level, which is what the interpreter's
              # [:loudness ...] says the note is struck at.
              z.label :level_fall_start
              z.push :bc
              z.push :de
              z.push :hl
              z.load :c, :a
              z.load :a, [WRITTEN]
              z.load :b, :a
              z.call :scale_a
              z.cp_a :b
              z.jump_relative :z, :level_fall_start_kept
              z.load :e, :a
              z.load :d, 0
              z.load :hl, :attenuation
              z.add_hl :de
              z.load :a, [:hl]
              z.jump_relative :level_fall_start_done
              z.label :level_fall_start_kept
              z.load :a, :c
              z.label :level_fall_start_done
              z.pop :hl
              z.pop :de
              z.pop :bc
              z.ret
              emit_sounding(z)
              emit_swells(z, shape_step: shape_step)
              emit_level_apply(z)
              emit_level_note(z)
            end

            # The voices holding a note, in the order each first held one. :sounding_find: C the
            # channel number less one; HL the place in SOUNDING_ORDER where it is, or the end of the
            # list, with the carry set when it is not in it. Spoils A and B.
            def emit_sounding(z)
              z.label :sounding_find
              z.load :hl, SOUNDING_ORDER
              z.load :a, [SOUNDING_COUNT]
              z.load :b, :a
              z.or_a :a
              z.jump_relative :z, :sounding_absent
              z.label :sounding_next
              z.load :a, [:hl]
              z.cp_a :c
              z.ret :z
              z.inc :hl
              z.decrement_jump_not_zero :sounding_next
              z.label :sounding_absent
              z.scf
              z.ret
              # :sounding_insert puts C at the end where it is not in the list.
              z.label :sounding_insert
              z.call :sounding_find
              z.ret :nc
              z.load [:hl], :c
              z.load :a, [SOUNDING_COUNT]
              z.inc :a
              z.load [SOUNDING_COUNT], :a
              z.ret
              # :sounding_delete takes C out of the list, the voices after it moving up.
              z.label :sounding_delete
              z.call :sounding_find
              z.ret :c
              z.load :a, [SOUNDING_COUNT]
              z.dec :a
              z.load [SOUNDING_COUNT], :a
              z.push :hl
              z.load :de, SOUNDING_ORDER
              z.or_a :a
              z.sbc_hl :de
              z.load :b, :l
              z.load :a, [SOUNDING_COUNT]
              z.sub_a :b
              z.pop :hl
              z.ret :z
              z.load :c, :a
              z.load :b, 0
              z.load :d, :h
              z.load :e, :l
              z.inc :hl
              z.ldir
              z.ret
            end

            # :level_apply, B the level the game named (the level of the wake): the voices holding a
            # note each take it, as Reference::Player#apply_music_volume does, in the order they
            # first held one: the PSG voices' loudness written first, then the FM voices' carriers
            # (the writes before any log, as the notes' are), then each voice's [:loudness ...]
            # entry logged.
            def emit_level_apply(z)
              z.label :level_apply
              z.load :a, :b
              z.load [LEVEL], :a
              z.call :level_table
              z.push :ix
              z.call :level_psg_pass
              z.call :level_fm_pass
              z.call :level_log_pass if ClockDriver.logs_sound?
              z.pop :ix
              z.ret
              emit_level_pass(z, :psg) do
                # C the voice (0 to 3 on the PSG), D its volume at the level
                z.load :a, :c
                z.cp_a 3
                z.jump :nc, :level_psg_skip
                z.load :e, :d
                z.load :d, 0
                z.load :hl, :attenuation
                z.add_hl :de
                z.load :a, [:hl]
                z.or_a 0x90
                z.load :d, :a
                z.load :a, :c
                3.times { z.rrca }
                z.or_a :d
                z.load [PSG], :a
              end
              emit_level_pass(z, :fm) do
                z.load :a, :c
                z.cp_a 4
                z.jump :c, :level_fm_skip
                z.cp_a LEVEL_CHANNELS
                z.jump :nc, :level_fm_skip
                z.load :a, :d
                z.load [LEVEL_SCALED], :a
                z.load :a, :c
                z.sub_a 4
                z.load :b, :a
                z.add_a :a
                z.add_a :a
                z.add_a :b
                z.load :e, :a
                z.load :d, 0
                z.load :ix, FM_LEVELS
                z.add_index :ix, :de
                z.load :a, :b
                z.call :level_fm_voice
                z.load :a, [LEVEL_SCALED]
                z.load :e, :a
                z.load :d, 0
                z.load :hl, :fm_volume_down
                z.add_hl :de
                z.load :e, [:hl]
                4.times do |operator|
                  z.bit operator, [:ix, 0]
                  z.jump :z, :"level_fm_operator_#{operator}"
                  z.load :a, [:ix, 1 + operator]
                  z.add_a :e
                  z.cp_a ChipWrites::QUIETEST + 1
                  z.jump :c, :"level_fm_in_range_#{operator}"
                  z.load :a, ChipWrites::QUIETEST
                  z.label :"level_fm_in_range_#{operator}"
                  z.load :c, :a
                  z.load :a, ChipWrites::OPERATOR_LEVEL + ChipWrites::OPERATOR_PLACES[operator]
                  z.call :fm_write_slot
                  z.label :"level_fm_operator_#{operator}"
                end
              end
              if ClockDriver.logs_sound?
                emit_level_pass(z, :log) do
                  z.load :a, :c
                  z.cp_a LANE_CHANNEL
                  z.jump :nz, :level_log_plain
                  # A recorded part's note is reached only while the mixer still holds it
                  # (Reference::Mixer#rescale_music).
                  emit_lane_sounding(z, :level_log_skip)
                  z.load :hl, SOUNDING_VOLUME + LANE_CHANNEL
                  z.load :a, [:hl]
                  z.call :level_lane_entry
                  z.jump :level_log_made
                  z.label :level_log_plain
                  z.load :a, :d
                  z.call :level_entry
                  z.label :level_log_made
                  z.call :log_entry
                end
              end
              # :level_fm_voice, A the FM voice (0 to 5): FM_SLOT and the chip's ports for it, as
              # :effects_fm chooses them.
              z.label :level_fm_voice
              z.cp_a 3
              z.jump :nc, :level_fm_second_half
              z.load [FM_SLOT], :a
              z.load :iy, ClockDriver::YM_ADDRESS
              z.ret
              z.label :level_fm_second_half
              z.sub_a 3
              z.load [FM_SLOT], :a
              z.load :iy, ClockDriver::YM_ADDRESS + 2
              z.ret
              if ClockDriver.logs_sound?
                # :level_entry, C the channel less one and A its volume: DE the sound log's number
                # of that [:loudness ...] entry, read from the table
                # (Z80SongTable#append_level_entries).
                z.label :level_entry
                z.load :l, :c
                z.load :h, 0
                4.times { z.add_hl :hl }
                z.load :e, :a
                z.load :d, 0
                z.add_hl :de
                z.add_hl :hl
                z.label :level_entry_at
                z.push :hl
                z.load :de, Z80SongTable::LEVELS_PLACE_AT
                z.call :table_open
                z.call :fetch
                z.load :e, :a
                z.call :fetch
                z.load :d, :a
                z.pop :hl
                z.add_hl :de
                z.ex_de_hl
                z.call :table_open
                z.call :fetch
                z.load :e, :a
                z.call :fetch
                z.load :d, :a
                z.ret
                # :level_lane_entry, A the place of a recorded note's loudness in the table's list
                # (Z80SongTable#recorded_loudnesses): DE the log's number of its
                # [:loudness, [:mixer, 0], n] entry at the level now in force. The words follow the
                # channels' (LEVEL_CHANNELS of 16 volumes), FULL_LEVEL + 1 for each loudness.
                z.label :level_lane_entry
                z.load :l, :a
                z.load :h, 0
                z.load :e, :a
                z.load :d, 0
                4.times { z.add_hl :hl }
                z.add_hl :de
                z.load :a, [LEVEL]
                z.load :e, :a
                z.load :d, 0
                z.add_hl :de
                z.add_hl :hl
                z.load :de, LEVEL_CHANNELS * Z80SongTable::LEVEL_VOLUMES * 2
                z.add_hl :de
                z.jump :level_entry_at
                # :log_lane_loudness, a recorded note's own entry.
                z.label :log_lane_loudness
                z.load :a, [LANE_LOUDNESS]
                z.call :level_lane_entry
                z.jump :log_entry
              end
              if ClockDriver.logs_sound?
                # :level_lane_kept, a recorded note held among the sounding voices, in the order the
                # voices first held one, at the place of its loudness.
                z.label :level_lane_kept
                z.load :a, [LANE_LOUDNESS]
                z.load :b, :a
                z.load :c, LANE_CHANNEL
                z.push :bc
                z.call :sounding_insert
                z.pop :bc
                z.load :e, :c
                z.load :d, 0
                z.load :hl, SOUNDING_VOLUME
                z.add_hl :de
                z.load [:hl], :b
                z.ret
              end
            end

            # Jumps to +skip+ where the interpreter's mixer holds no note of the recorded part (a
            # new level reaches a recorded note only then, Reference::Mixer#rescale_music): the
            # mixer's own count where the Z80 keeps one (ClockDriver.tracks_mixer?), and the
            # reader's otherwise, which a recording that goes round never runs out of.
            def emit_lane_sounding(z, skip)
              if ClockDriver.tracks_mixer?
                z.load :hl, [ClockRecordings::MIXER_REMAINING]
                z.load :de, [ClockRecordings::MIXER_REMAINING + 2]
                z.load :a, :h
                z.or_a :l
                z.or_a :d
                z.or_a :e
              else
                z.load :hl, [ClockRecordings::PLAYING_ROW]
                z.load :a, :h
                z.or_a :l
              end
              z.jump :z, skip
            end

            # One pass over SOUNDING_ORDER: for each voice whose note is not a rest, C the voice
            # (the channel less one) and D its volume at the level, the block run;
            # :level_<name>_skip is where it ends.
            def emit_level_pass(z, name)
              z.label :"level_#{name}_pass"
              z.xor_a :a
              z.load [LEVEL_INDEX], :a
              z.label :"level_#{name}_next"
              z.load :a, [LEVEL_INDEX]
              z.load :hl, SOUNDING_COUNT
              z.cp_a [:hl]
              z.ret :nc
              z.load :e, :a
              z.load :d, 0
              z.load :hl, SOUNDING_ORDER
              z.add_hl :de
              z.load :c, [:hl]
              z.load :b, 0
              z.load :hl, SOUNDING_VOLUME
              z.add_hl :bc
              z.load :a, [:hl]
              z.or_a :a
              z.jump :z, :"level_#{name}_skip"
              z.load :e, :a
              z.load :d, 0
              z.load :hl, SCALED
              z.add_hl :de
              z.load :d, [:hl]
              yield
              z.label :"level_#{name}_skip"
              z.load :a, [LEVEL_INDEX]
              z.inc :a
              z.load [LEVEL_INDEX], :a
              z.jump :"level_#{name}_next"
            end

            # :swells_step, once a wake before the wobbles and the shapes, held or not
            # (Reference::Player#step_swells): each voice that swells is held to the level as
            # IR::Tunes::Swell#held_under says, which writes the voice and logs the entry, then
            # counted on a wake as Swell#stepped does, which writes the voice where it climbed.
            def emit_swells(z, shape_step: nil)
              z.label :swells_step
              z.push :ix
              z.xor_a :a
              z.load [SWELL_ANY], :a
              z.load [SWELL_VOICE], :a
              z.load :a, [SCALED + 15]
              z.load [SWELL_CEILING], :a
              z.load :ix, SWELLS
              z.label :swells_voice
              z.load :a, [:ix, SWELL_STEP]
              z.or_a :a
              z.jump :z, :swells_next
              z.load :a, 1
              z.load [SWELL_ANY], :a
              if shape_step
                z.load :a, 1
                z.load [SWELL_FRAME], :a
                z.label :swells_frame_held
              end
              z.load :a, [SWELL_CEILING]
              z.load :d, :a
              z.load :a, [:ix, SWELL_VOLUME]
              z.load :e, :a
              z.load :a, [:ix, SWELL_RISING]
              z.or_a :a
              z.jump :z, :swells_still
              # Climbing: held where it has reached the ceiling, unless that is the loudest.
              z.load :a, :e
              z.cp_a :d
              z.jump :c, :swells_count
              z.load :a, :d
              z.cp_a IR::Tunes::LOUDEST
              z.jump :nc, :swells_count
              z.load [:ix, SWELL_VOLUME], :d
              z.load [:ix, SWELL_RISING], 0
              z.load [:ix, SWELL_COUNT], 0
              z.load [:ix, SWELL_COUNT + 1], 0
              z.jump :swells_hold
              # Held: above the ceiling it comes down to it; below, it climbs again from nought.
              z.label :swells_still
              z.load :a, :d
              z.cp_a :e
              z.jump :z, :swells_count
              z.jump :nc, :swells_climbs_again
              z.load [:ix, SWELL_VOLUME], :d
              z.label :swells_hold
              z.call :swells_write
              if ClockDriver.logs_sound?
                z.load :a, [SWELL_CEILING]
                z.load :b, :a
                z.load :a, [SWELL_VOICE]
                z.load :c, :a
                z.load :a, :b
                z.call :level_entry
                z.call :swells_keep_entry
              end
              z.jump :swells_count
              z.label :swells_climbs_again
              z.load [:ix, SWELL_COUNT], 0
              z.load [:ix, SWELL_COUNT + 1], 0
              z.load [:ix, SWELL_RISING], 1
              z.call :swells_write
              if ClockDriver.logs_sound?
                z.load :l, [:ix, SWELL_ENTRY]
                z.load :h, [:ix, SWELL_ENTRY + 1]
                z.load :a, [:ix, SWELL_VOLUME]
                z.load :e, :a
                z.load :d, 0
                z.add_hl :de
                z.ex_de_hl
                z.call :swells_keep_entry
              end
              # Counted on: a step of loudness each time the count holds the step's 256ths of a
              # 64th.
              z.label :swells_count
              z.load :a, [:ix, SWELL_RISING]
              z.or_a :a
              z.jump :z, :swells_next
              if shape_step
                emit_swells_run(z)
              else
                z.load :a, [:ix, SWELL_VOLUME]
                z.cp_a IR::Tunes::LOUDEST
                z.jump :nc, :swells_next
                z.load :a, [:ix, SWELL_COUNT]
                z.add_a IR::Tunes::COUNTED_A_FRAME & 0xFF
                z.load [:ix, SWELL_COUNT], :a
                z.load :a, [:ix, SWELL_COUNT + 1]
                z.adc_a IR::Tunes::COUNTED_A_FRAME >> 8
                z.load [:ix, SWELL_COUNT + 1], :a
                z.load :a, [:ix, SWELL_STEP]
                z.and_a 7
                z.load :e, :a
                z.load :h, 0 # 1 once the voice has climbed
                z.label :swells_take
                z.load :a, [:ix, SWELL_VOLUME]
                z.cp_a IR::Tunes::LOUDEST
                z.jump :z, :swells_taken
                z.load :a, [:ix, SWELL_COUNT + 1]
                z.cp_a :e
                z.jump :c, :swells_taken
                z.sub_a :e
                z.load [:ix, SWELL_COUNT + 1], :a
                z.load :a, [:ix, SWELL_VOLUME]
                z.inc :a
                z.load [:ix, SWELL_VOLUME], :a
                z.load :h, 1
                z.jump :swells_take
                z.label :swells_taken
                z.load :a, :h
                z.or_a :a
                z.call :nz, :swells_write
              end
              z.label :swells_next
              z.load :de, RECORD_BYTES
              z.add_index :ix, :de
              z.load :a, [SWELL_VOICE]
              z.inc :a
              z.load [SWELL_VOICE], :a
              z.cp_a SWELL_VOICES
              z.jump :nz, :swells_voice
              z.pop :ix
              z.load :a, [SWELL_ANY]
              z.or_a :a
              z.ret :nz
              z.load :a, [STEPPING]
              z.and_a ~(1 << SWELLING_BIT) & 0xFF
              z.load [STEPPING], :a
              z.ret
              if ClockDriver.logs_sound?
                # :swells_keep_entry: the entry in DE kept for :swells_logged.
                z.label :swells_keep_entry
                if shape_step
                  z.load :a, [SWELL_FRAME]
                  z.cp_a 2
                  z.jump :nc, :swells_keep_later
                end
                z.load [:ix, SWELL_PENDING + 1], :e
                z.load [:ix, SWELL_PENDING + 2], :d
                z.load [:ix, SWELL_PENDING], 1
                z.ret
                emit_swells_keep_later(z) if shape_step
                # :swells_logged, once the wake's notes have logged: each voice's kept entry logged,
                # in
                # the voices' order.
                z.label :swells_logged
                z.push :ix
                z.xor_a :a
                z.load [SWELL_VOICE], :a
                z.load :ix, SWELLS
                z.label :swells_logged_voice
                z.load :a, [:ix, SWELL_PENDING]
                z.or_a :a
                z.jump :z, :swells_logged_next
                z.load [:ix, SWELL_PENDING], 0
                z.load :e, [:ix, SWELL_PENDING + 1]
                z.load :d, [:ix, SWELL_PENDING + 2]
                z.call :log_entry
                z.label :swells_logged_next
                z.load :de, RECORD_BYTES
                z.add_index :ix, :de
                z.load :a, [SWELL_VOICE]
                z.inc :a
                z.load [SWELL_VOICE], :a
                z.cp_a SWELL_VOICES
                z.jump :nz, :swells_logged_voice
                z.pop :ix
                z.ret
              end
              if shape_step
                emit_counted_swell_wakes(z)
              else
                # :swells_wake, in a wake's step after the song: the swells counted where the
                # song's tick has not (a held tune or a wake that is no tick), then their entries
                # logged.
                z.label :swells_wake
                z.load :a, [SWELL_DONE]
                z.or_a :a
                z.call :z, :swells_step
                z.xor_a :a
                z.load [SWELL_DONE], :a
                ClockDriver.logs_sound? ? z.jump(:swells_logged) : z.ret
                # :swells_step_in_tick, after the notes of a tick have written their chips and
                # before they log: the swells counted.
                z.label :swells_step_in_tick
                z.load :a, [STEPPING]
                z.bit SWELLING_BIT, :a
                z.ret :z
                z.call :swells_step
                z.load :a, 1
                z.load [SWELL_DONE], :a
                z.ret
              end
              # :swells_write: the voice IX points to written at its volume.
              z.label :swells_write
              z.load :a, [:ix, SWELL_VOLUME]
              z.load :e, :a
              z.load :d, 0
              z.load :hl, :attenuation
              z.add_hl :de
              z.load :a, [:hl]
              z.or_a 0x90
              z.load :d, :a
              z.load :a, [SWELL_VOICE]
              3.times { z.rrca }
              z.or_a :d
              z.load [PSG], :a
              z.ret
            end

            # A rising voice's count for all the wake's frames, in registers: C its volume, D the
            # level, E its step, HL its count and B the frames left. Where the voice reaches the
            # level with frames left, the first of those holds it (:swells_frame_held), and it has
            # nothing more to do in the rest.
            def emit_swells_run(z)
              z.load :c, [:ix, SWELL_VOLUME]
              z.load :a, [:ix, SWELL_STEP]
              z.and_a 7
              z.load :e, :a
              z.load :l, [:ix, SWELL_COUNT]
              z.load :h, [:ix, SWELL_COUNT + 1]
              z.load :a, [SWELL_CEILING]
              z.load :d, :a
              z.load :a, [SHAPE_FRAMES]
              z.load :b, :a
              z.label :swells_run
              z.load :a, :c
              z.cp_a :d
              z.jump :nc, :swells_ran
              z.load :a, :l
              z.add_a IR::Tunes::COUNTED_A_FRAME & 0xFF
              z.load :l, :a
              z.load :a, :h
              z.adc_a IR::Tunes::COUNTED_A_FRAME >> 8
              z.load :h, :a
              z.label :swells_run_take
              z.load :a, :c
              z.cp_a IR::Tunes::LOUDEST
              z.jump :z, :swells_run_taken
              z.load :a, :h
              z.cp_a :e
              z.jump :c, :swells_run_taken
              z.sub_a :e
              z.load :h, :a
              z.inc :c
              z.jump :swells_run_take
              z.label :swells_run_taken
              z.decrement_jump_not_zero :swells_run
              z.label :swells_ran
              z.load [:ix, SWELL_COUNT], :l
              z.load [:ix, SWELL_COUNT + 1], :h
              z.load :a, [:ix, SWELL_VOLUME]
              z.cp_a :c
              z.load [:ix, SWELL_VOLUME], :c
              z.call :nz, :swells_write
              z.load :a, :b
              z.or_a :a
              z.jump :z, :swells_next
              z.load :a, [SWELL_CEILING]
              z.cp_a IR::Tunes::LOUDEST
              z.jump :nc, :swells_next # the loudest level holds nothing
              z.load :a, [SHAPE_FRAMES]
              z.sub_a :b
              z.inc :a
              z.load [SWELL_FRAME], :a
              z.jump :swells_frame_held
            end

            # :swells_keep_later: the entry in DE that a frame past the first made, kept with the
            # frame for the voice (SWELL_LATER).
            def emit_swells_keep_later(z)
              z.label :swells_keep_later
              z.load :a, [SWELL_VOICE]
              z.load :c, :a
              z.add_a :a
              z.add_a :c # SWELL_LATER_BYTES a voice
              z.load :c, :a
              z.load :b, 0
              z.load :hl, SWELL_LATER
              z.add_hl :bc
              z.load :a, [SWELL_FRAME]
              z.load [:hl], :a
              z.inc :hl
              z.load [:hl], :e
              z.inc :hl
              z.load [:hl], :d
              z.ret
            end

            # The swells on a clock that does not wake once a frame. Each frame due on a wake counts
            # them once, and all of those counts write their chips before the wake's notes are read
            # and logged (in a tick) or before the frames' wobbles and shapes (in a wake that walks
            # no tick), so no frame's write waits for another's bookkeeping. Their entries are
            # logged later, a frame's at a time, ahead of that frame's wobbles and shapes, as the
            # interpreter orders them (Reference::Player#finish_frame).
            def emit_counted_swell_wakes(z)
              # :swells_step_in_tick, after the notes of a tick have written their chips and before
              # they log.
              z.label :swells_step_in_tick
              z.load :a, [STEPPING]
              z.bit SWELLING_BIT, :a
              z.ret :z
              z.jump :swells_prestep
              # :swells_prestep_due, before the wake's frames are stepped: the same, where no tick
              # has counted them.
              z.label :swells_prestep_due
              z.load :a, [SWELL_DONE]
              z.or_a :a
              z.ret :nz
              # :swells_prestep: the swells counted, for all the frames due (none where none is).
              z.label :swells_prestep
              z.xor_a :a
              SWELL_VOICES.times { |voice| z.load [SWELL_LATER + (voice * SWELL_LATER_BYTES)], :a }
              z.load :a, [SHAPE_FRAMES]
              z.or_a :a
              z.jump :z, :swells_prestepped
              z.load :a, [STEPPING]
              z.bit SWELLING_BIT, :a
              z.call :nz, :swells_step
              z.label :swells_prestepped
              z.load :a, 1
              z.load [SWELL_DONE], :a
              z.xor_a :a
              z.load [SWELL_FRAME], :a # ...which now counts the frames logged
              z.ret
              # :swells_wake, once for each frame as the wake steps them: that frame's entries
              # logged.
              z.label :swells_wake
              return z.ret unless ClockDriver.logs_sound?

              z.load :a, [SWELL_FRAME]
              z.inc :a
              z.load [SWELL_FRAME], :a
              z.cp_a 1
              z.jump :z, :swells_logged
              SWELL_VOICES.times do |voice|
                kept = SWELL_LATER + (voice * SWELL_LATER_BYTES)
                z.load :a, [SWELL_FRAME]
                z.load :b, :a
                z.load :a, [kept]
                z.cp_a :b
                z.jump :nz, :"swells_later_#{voice}"
                z.load :de, [kept + 1]
                z.call :log_entry
                z.label :"swells_later_#{voice}"
              end
              z.ret
            end

            # A note that swells in under the music volume (NOTE_FADES with FADE_UP set, A the step
            # and HL the stream): the voice's record takes the step, the volume at the level, a
            # count of nought, the climbing flag and the first sound log entry, which the stream
            # gives. The voice's fade record stops. The note is struck at the volume at the level;
            # the climbing is counted a wake at a time (:swells_step).
            def emit_note_swells(z)
              z.label :event_note_swells
              z.push :af
              z.call :swell_record_of_part
              z.pop :af
              z.load [:de], :a
              z.inc :de
              z.load :a, [:ix, PART_VOLUME]
              z.load [WRITTEN], :a
              z.call :scale_a
              z.load [:de], :a
              z.inc :de
              z.xor_a :a
              z.load [:de], :a
              z.inc :de
              z.load [:de], :a
              z.inc :de
              z.load :a, 1
              z.load [:de], :a
              z.inc :de
              z.call :fetch
              z.load [:de], :a
              z.inc :de
              z.call :fetch
              z.load [:de], :a
              z.load :a, [STEPPING]
              z.or_a 1 << SWELLING_BIT
              z.load [STEPPING], :a
              # The fade record of the voice stops: the swell is counted here.
              z.push :hl
              z.load :e, RECORD_FADE + FADE_STEP
              z.call :voice_record
              z.load [:hl], 0
              z.pop :hl
              z.jump :event_fade_tail
              # :swell_record_of_part: DE the record of the part IX points to. :swell_record_stopped
              # stops it (A and DE spoiled).
              z.label :swell_record_of_part
              z.load :e, RECORD_SWELL
              z.jump :voice_record_in_de
              z.label :swell_record_stopped
              z.push :de
              z.call :swell_record_of_part
              z.xor_a :a
              z.load [:de], :a
              z.pop :de
              z.ret
            end

            # What a note struck leaves for the level: :level_note_kept, after the note's chip
            # writes, for the part IX points to (Reference::Player#play_song_frame under a level),
            # and :log_level_note, which logs its [:loudness ...] entry.
            def emit_level_note(z)
              # :channel_index: C the part's channel less one (0 to 3 on the PSG, 4 to 9 on the FM
              # chip).
              z.label :channel_index
              z.load :a, [:ix, PART_INFO]
              z.bit FM_BIT, :a
              z.jump :z, :channel_index_psg
              z.and_a 7
              z.add_a 4
              z.load :c, :a
              z.ret
              z.label :channel_index_psg
              z.and_a 3
              z.load :c, :a
              z.ret
              z.label :level_note_kept
              z.call :channel_index
              # B the volume the note was written at: nought for a rest, a fall's own before its
              # attenuation took the place.
              z.load :a, [PITCH]
              z.load :b, :a
              z.load :a, [PITCH + 1]
              z.or_a :b
              z.load :b, 0
              z.jump :z, :level_note_volume
              z.load :a, [:ix, PART_VOLUME]
              z.cp_a NAMED_ATTENUATION
              z.jump :c, :level_note_plain
              z.load :a, [WRITTEN]
              z.label :level_note_plain
              z.load :b, :a
              z.label :level_note_volume
              z.load :e, :b
              z.load :d, 0
              z.load :hl, SCALED
              z.add_hl :de
              z.load :a, [:hl]
              z.load :e, :c
              z.load :hl, LOUDNESS
              z.add_hl :de
              z.load [:hl], :a
              z.load :a, [CHANGING]
              z.load :d, :a
              z.xor_a :a
              z.load [CHANGING], :a
              z.bit NOISE_BIT, [:ix, PART_INFO]
              z.ret :nz
              z.load :a, :d
              z.or_a :a
              z.jump :nz, :level_note_changes
              z.push :bc
              z.call :sounding_insert
              z.pop :bc
              z.load :e, :c
              z.load :d, 0
              z.load :hl, SOUNDING_VOLUME
              z.add_hl :de
              z.load [:hl], :b
              z.bit FM_BIT, [:ix, PART_INFO]
              z.ret :z
              z.load :a, :b
              z.or_a :a
              z.jump :z, :level_fm_quiet
              # An FM voice's note that sounds: the operators heard and their levels, from the patch
              # the note was struck with.
              z.label :level_fm_capture
              z.call :level_fm_record
              z.ex_de_hl
              z.load :a, [PATCH_BUFFER + 1]
              z.load [:de], :a
              z.inc :de
              4.times do |operator|
                z.load :a, [PATCH_BUFFER + 3 + (7 * operator) + 1]
                z.load [:de], :a
                z.inc :de unless operator == 3
              end
              z.ret
              # :level_fm_record: C the channel (4 and up): HL the voice's record in FM_LEVELS.
              z.label :level_fm_record
              z.load :a, :c
              z.sub_a 4
              z.load :e, :a
              z.add_a :a
              z.add_a :a
              z.add_a :e
              z.load :e, :a
              z.load :d, 0
              z.load :hl, FM_LEVELS
              z.add_hl :de
              z.ret
              # A rest or a note too quiet to hear on an FM voice: the level of volume nought takes
              # every carrier to its quietest (ChipWrites.fm_carrier_levels), of the instrument the
              # voice holds, or the part's where it has held none yet.
              z.label :level_fm_quiet
              z.call :level_fm_record
              z.load :a, [:hl]
              z.or_a :a
              z.jump :nz, :level_fm_quiet_held
              z.load :a, [:ix, PART_PATCH]
              z.call :fm_patch_copy
              z.call :channel_index
              z.call :level_fm_capture
              z.label :level_fm_quiet_held
              z.call :channel_index
              z.call :level_fm_record
              z.load :a, :c
              z.sub_a 4
              z.call :level_fm_voice
              4.times do |operator|
                z.bit operator, [:hl]
                z.jump :z, :"level_fm_quiet_#{operator}"
                z.load :c, ChipWrites::QUIETEST
                z.load :a, ChipWrites::OPERATOR_LEVEL + ChipWrites::OPERATOR_PLACES[operator]
                z.call :fm_write_slot
                z.label :"level_fm_quiet_#{operator}"
              end
              z.ret
              z.label :level_note_changes
              z.jump :sounding_delete
              if ClockDriver.logs_sound?
                z.label :log_level_note
                z.call :channel_index
                z.load :e, :c
                z.load :d, 0
                z.load :hl, LOUDNESS
                z.add_hl :de
                z.load :a, [:hl]
                z.call :level_entry
                z.jump :log_entry
              end
            end

            LIST_ASKED = PLAYER + 0x44 # The place and list :list_song was asked for, two bytes
          end
        end
      end
    end
  end
end
