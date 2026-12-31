# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        # Whether the sound program (Runtime::SoundProgram) can do the dearest wake a game's sound
        # effects can ask of it, worked out before the game is built, in the SPC700's cycles
        # (#fits?). A game that does not fit stays on the console's own player
        # (Lowering::Sound.sound_program?), or, on a driver's timer, which only the sound program
        # follows, plays on it with a warning (SNES#slow_wake_findings).
        #
        # ### Two sums
        #
        # The program works out what each voice does and writes it first (SoundProgram, "Voices
        # first"), so a note keys once the asks are decided and the voices worked out, however many
        # effects the walk then passes. The key-on's sum (#key_on) is that work at its dearest: every
        # key-on within the design's budget of its blank's first word (KEY_ON_CYCLES). The wake's
        # sum (#wake) is all of it, the walk too: it must end before the next blank's first word to
        # the sound unit (WAKE_CYCLES), or that blank's mark comes late. A game fits where both do.
        #
        # ### On the timer's own clock
        #
        # A game whose sound driver names a timer (`interrupts_per_second:`) has its wakes at the timer's ticks and
        # not at the blanks (Runtime::SoundProgram, TimerClock). The original's sound program started a note in
        # the tick of its request and did all its work before the next, so the sum is held to one tick, not to
        # 149 samples of a blank: the wake ends before the next tick but for a margin (WAKE_MARGIN), which keeps
        # the ticks on the clock, and so every key-on comes no later than one tick after its wake began. The ticks
        # period is the timer's count times CYCLES_A_COUNT. See #tick_cycles.
        #
        # ### Why no timing of asks can beat them
        #
        # The wake is a sum, each part at its dearest: the key-on's (the mark and every word of asks
        # decided, the voices worked out and written), each effect walked at the dearest of its
        # frames (its start, any later step, its frames counted down and marked due, or its end,
        # and for an effect of a group its end and its start together, cut off and asked again),
        # and the song's frame. A game can ask its effects in any order on any pass, so in some wake
        # each can be at its dearest at once; the sum takes them all there. Facts of the walk
        # (Reference::Player#blank_wake, #claim_channel) keep it from counting what cannot happen
        # together, and each holds whatever was asked: an effect of no group starts only where its
        # word of asks was decided at the mark, so the two are counted together ("The asks and the
        # walk together", below); each voice keys at most one note a wake, the highest ranked that
        # takes it, so an effect's note heard is counted once a voice effects play on (HEARD), and
        # once more for each effect with a rest, which gives its voice back, while a voice only the
        # song plays on is heard by its part (SONG_PART); each voice is let go of at most once a
        # wake, by its holder, an effect (RELEASE); only a step the voices' work looked at has its
        # events played, so only those pay for their events (EVENT); a group sounds one effect at a
        # time, so a wake cuts one of it off and starts one in its place at most; and only an effect
        # with a step after its first plays one later (STEP). The key-on's sum takes the same care,
        # and says how in "What the voices' work can cost", below.
        #
        # ### A song switched to, and the music volume
        #
        # A wake that switches songs copies the new song's opening in before the voices' work
        # (#switch_cycles), and any pass can ask effects as it names a new song, so every game with
        # a song counts it. The song's parts due were read at the end of the wake before
        # (READ_AHEAD), so the voices' work only claims their voices (KEY_SONG_CLAIM). In a game
        # that sets the music volume a song's note is written at its level (KEY_WRITE_LEVEL). A
        # voice an effect plays on is written at the dearer of an effect's note (KEY_WRITE) and a
        # song's, any other at a song's.
        #
        # In a game with a song that plays once (SoundProgram, "A song that plays once") the switch
        # looks at the song's end first and reads its frames (KEY_SWITCH_ENDS), and the song's frame
        # counts them off (SONG_ENDS). A switch to no song as a song ends, and a wake that finds the
        # ended song still named, do less than a switch to a song, so the switch's sum holds them.
        #
        # ### A game with no effects
        #
        # Such a game works its voices out first too, from its song's parts alone (SoundProgram's
        # voice_writes_planned), so the same sums hold it, with no asks, looks or effects walked.
        #
        # ### A song's parts read ahead
        #
        # A wake ends by reading the song's parts due at the next one. Where a timer wakes the
        # program and no two wakes in a row tick a song (IR::Tunes.song_ticks_wakes_apart?), a
        # part is played and read in one wake only where it has notes on neighbouring ticks. Any
        # other part is one or the other, and reading it costs less than playing it, so the sum
        # charges its playing alone. A part whose notes are read as the game starts can have them
        # anywhere. Where two wakes in a row can tick a song, the sum charges every part's read.
        # A recorded lane's reading is counted by frame (LaneWake).
        #
        # ### The cycles
        #
        # Each figure but WAKE_CYCLES's margin is the program's cost of one step, measured in bsnes
        # with marks written to an unused DSP register at the wake's steps and rounded up;
        # test_snes_sound_program_cost.rb holds the key-on's sum to bsnes's latest key-on for its
        # dearest shapes, each part of the wake's sum (#wake_parts) and of the key-on's to that phase
        # of the wake, and each weigh, look and claim of the voices' work to its terms, all timed by
        # the program's phase marks (SoundProgram, "Phase marks, for measuring").
        class EffectWakeCost
          FRAME_CYCLES = 17_040   # The SPC700's cycles between two blanks (1.024 MHz over about 60 frames a second)
          WAKE_CYCLES = 16_800    # The most a wake may take: ended before the next blank's first word, with room to spare
          CYCLES_A_SAMPLE = 32    # The SPC700's cycles a sample of the DSP's (1.024 MHz over 32,000 samples a second)

          # The walk, after the key-on's work (below).
          WALK = 66              # Each effect walked by in the wake, its frames counted off
          WALK_ASKS = 14         # ...and in a game with effects of no group, more each while an ask of one is being reached
          WALK_WORD = 23         # ...and each word's first then, its asks taken
          START_FREE = 170       # An effect of no group started: its state and its log entry, a first step the voices' work did not look at passed over
          START = 215            # ...or an effect of a group, its state looked at first
          DUE = 140              # An effect's next step or its end marked due for the next wake, its frames counted down (or at a start or a step, at once)
          DUE_HELD = 45          # ...and at its end, the voices it holds found, once a voice effects play on
          STEP = 163             # A later step the voices' work did not look at, read past whole
          EVENT = 72             # Each event of a step the voices' work looked at, as one that loses its voice
          HEARD = 580            # An effect's note or rest heard, its voice taken and its log entry, once a voice effects play on
          HEARD_STEPS = 565      # ...and in a game whose notes wobble, step their shapes or slide, each note heard, a song's too, its steps begun
          ENDED = 160            # An effect's end or cut, its voices aside
          RELEASE = 335          # A voice let go of and logged, once a voice effects play on, found among the four the walk has taken
          RELEASE_STEPS = 28     # ...and in a game whose notes wobble, step their shapes or slide, its steps stopped
          SONG = 55              # The song's frame, its parts aside
          SONG_ENDS = 32         # ...and in a game with a song that plays once, its frame counted off toward its end, at the dearest its end reached
          SONG_PART = 785        # Each part of the song, its event read and heard: its voice taken, found last among the four first taken, its row and loudness, and its log entry, at its dearest its way back, volume, a row past ROW_LIMIT and a long wait
          SONG_PART_LEVEL = 253  # ...and in a game that sets the music volume, its note at its level
          SONG_PART_NOTE_VOLUME = 6 # ...and where its wave or noise notes name volumes, each part's note looked at for one (two instructions, counted)
          STEPS = 1_560          # The voices' wobbles and shapes stepped at the end of a wake, both squares and the wave turning
          SHAPE_COUNT = 62       # ...and on a clock that does not wake once a frame, the count of frames due moved on
          SLIDE_STEP = 145       # ...and in a game whose notes slide, the slide's step: a pitch and a source written
          SWELL_STEP = 130       # ...and in a game that holds swelling notes under the music volume, the voices looked at for a swell
          SWELL_STEP_VOICE = 375 # ...each voice a song's note swells on: struck where the music volume stops it, logged, and counted
          SWELL_START = 245      # Each note or rest heard in such a game, a song's or an effect's, its swell taken up or let go, and the chip's envelope put where the count starts
          SWELL_STEP_VOICE_SIDES = 33 # ...and each swelling voice struck in such a game, its two volumes written from its side (counted from the code)
          SONG_PART_LEVEL_SIDES = 33  # ...and in such a game each song part's held note given a new level, the same, or its swelling note taken up, which writes less: never both in a wake, as a voice written in a wake is not told the new level in it
          SWELL_RISE = 60        # Each note or rest heard in a game whose square notes fade or swell or whose drum hits swell, its gain set rising where it swells
          CLAIM_ALONE = 11       # Each note or rest heard in a game at the music volume whose square notes change by themselves, its envelope looked at as it is claimed (three instructions, counted)
          SLIDE_START = 150      # Each note or rest heard in a game whose notes slide, its slide taken up or let go
          READ_AHEAD = 60        # The song's parts due at the next wake read at the end of this one (voices_songs)
          READ_AHEAD_PART = 350  # ...each part, its commands read, at a wake where it turns back to its start: its way back and its event's volume, and a noise part's fade
          READ_AHEAD_FADE = 37   # ...and in a game whose square notes fade or swell, or change by themselves at a music volume, each square part's envelope read too
          READ_AHEAD_NOTE_VOLUME = 6 # ...and where wave or noise notes name volumes, each part looked at for one (two instructions, counted)
          READ_AHEAD_NAMED_VOLUME = 55 # ...and each part whose notes name them, its volume read and its commands gone round again (counted from the code)

          KEY_ON_CYCLES = 149 * CYCLES_A_SAMPLE # The design's budget on the blank clock: every key-on within 149 samples of its blank's first word
          CYCLES_A_COUNT = 128   # The SPC700's cycles in one count of timer 0, which counts 8000 a second (fullsnes, "SNES APU Timers")
          WAKE_MARGIN = FRAME_CYCLES - WAKE_CYCLES # The room left at the end of a wake before the next tick, as before the next blank

          # What a driver that starts effects on the next tick adds, where an effect is in a group (Runtime::SoundProgram,
          # ask_weighed): the ask is weighed against the pending one at the wake that hears it, about 45 instructions.
          # A driver that keeps the last request does it as the wake closes the staged ask, any other as each ask arrives. Counted by hand from the code, at 4 cycles an
          # instruction (the SPC700's instructions take 2 to 8): not measured in bsnes.
          ASK_WEIGHED = 180

          # The key-on's sum, in the order the wake does them: from the blank's first word to the
          # asks decided, the voices worked out, and every voice written.
          KEY_MARK = 100             # From the blank's first word to the wake
          KEY_TURN = 115             # ...each turn of asks taken in before the mark, two words of eight effects
          KEY_TURN_REPLACED = 35     # ...and, where the driver keeps the last request, the ask still undecided taken out of the way (nine instructions, counted)
          KEY_DECIDE = 35            # Deciding the asks taken in begun and ended, with nothing in them
          KEY_DECIDE_WORD = 80       # ...each word taken in, marked for the voices' work and forgotten
          KEY_FREE_WORD = 50         # ...and each holding effects of no group, the voices their first steps play on
          KEY_FREE_WORD_MIXED = 75   # ...and where those first steps play on different voices, the voices found one by one
          KEY_GROUP_WORD = 95        # ...and each holding effects of a group, those asked gathered
          KEY_DECIDE_GROUP = 120     # ...each group asked, weighed against its pending one and asked
          KEY_GROUP_VOICES = 22      # ...and in a game whose effects of a group differ in the voices they play first on, those voices gathered
          KEY_OWN_SOUND = 400        # ...each turn that makes one of the game's own sounds, from one taken to the next (SoundProgram, "The game's own sounds")
          # ### The game's own recordings
          #
          # A pass's plays and stops (SoundProgram, "The game's own recordings") are turns taken
          # before the wake after its blank, and that wake does each of them before the voices'
          # work. No more than eight plays go between one stop and the next, which is VBlank's rule,
          # taken from the interpreter's mix, and not the console's habit.
          KEY_RECORDING_TURN = 325   # ...each turn of a play or a stop, from one taken to the next
          KEY_RECORDINGS_HEARD = 40  # The wake's plays and stops begun and ended
          KEY_RECORDING_PLAY = 375   # ...each play, a place found for it and its voice written, or none found
          KEY_RECORDING_STOP = 345   # ...each stop, every place looked at, held by another recording's play
          KEY_RECORDING_FREED = 30   # ...and each place a stop frees, more than one it leaves held

          CAP_MERGE = 65             # A driver that caps the effects of no group running at once: the held asks listed with the new ones in word order, begun and ended (SoundProgram.emit_effects_capped)
          CAP_MERGE_WORD = 52        # ...each word, a held ask of it asked again and its word listed
          CAP_COUNT = 22             # ...the room counted from the effects sounding, begun and ended
          CAP_COUNT_EFFECT = 21      # ...each effect, its state looked at, and counted where it sounds
          CAP_COUNT_GROUPED = 7      # ...and in a game with effects of a group, whether it is of no group
          CAP_WORD = 225             # ...each word decided, its eight effects' asks weighed against the room, and its held asks kept
          CAP_ASKED = 25             # ...and each effect of no group asked in it, more than one it passes over
          KEY_CUT = 120              # ...and that pending one cut off, the voices it holds found and its word marked
          KEY_CUT_IN_WORD = 85       # ...or, in a group whose effects are all in one word, gathered with the word's asks
          KEY_CUT_PARTS = 25         # ...and in a group with an effect of several voices, the voices that one holds found one by one
          KEY_SWITCH = 220           # A song switched to: the one before let go, its opening's bytes but its parts' copied
          SWITCH_LOGGED = 290        # ...and the songs stopped and started logged, after the voices are written (frame_switch_logged), at most 127 cycles an entry
          KEY_SWITCH_PART = 72       # ...each part's eight bytes of the opening, at most nine cycles a byte
          KEY_SWITCH_LEVEL = 40      # ...and its four bytes more in a game that sets the music volume, and its voice's part
          KEY_SWITCH_STEPS = 140     # ...and in a game whose notes wobble, step their shapes or slide, every voice's stopped
          KEY_SWITCH_SLIDE = 29      # ...and in a game whose notes slide, each stop looking for the slide's voice
          KEY_SWITCH_SWELL = 26      # ...and in a game that holds swelling notes under the music volume, each stop letting its swell go
          KEY_SWITCH_ENDS = 50       # ...and in a game with a song that plays once, its end looked at and its frames read, at the dearest the song stopped and named again as it ends
          KEY_VOICES = 140           # The voices' work begun, the song held or not
          KEY_LOOKS = 100            # The effects' looking begun and ended, the song's hold looked at
          KEY_SCAN_WORD = 120        # Each word of effects marked, looked through, and left
          KEY_PASS = 52              # ...each effect marked in a word looked through, its voices against those unsettled
          KEY_WEIGH = 72             # An effect some voice of which is unsettled: its voices weighed against their holders
          KEY_WEIGH_VOICE = 11       # ...each voice it plays on, as one found held above it
          KEY_LOOK = 85              # ...and it looked at, asked: its first step found
          KEY_LOOK_DUE = 40          # ...or due: its state and its next step read, a later step or its end
          KEY_LOOK_EVENT = 113       # ...each event of its step, as one that takes its voice
          KEY_LOOK_LOST = 50         # ...or as one on a voice held above it
          KEY_RELEASE = 45           # ...the voices it holds let go of, at its end or cut off
          KEY_RELEASE_VOICE = 13     # ...each voice it plays on
          KEY_SONG = 20              # The song's parts looked at
          KEY_SONG_CLAIM = 102       # ...each part taking its voice
          KEY_SONG_PASSED = 22       # ...each part whose voice is held above the song, passed over
          KEY_WRITES = 160           # The voices written, each looked at
          KEY_WRITE = 320            # ...each voice an effect plays on, an effect's note's registers and its key-on, or a song's
          KEY_WRITE_SONG = 250       # ...each voice only the song plays on, its note's registers and its key-on
          KEY_WRITE_LEVEL = 110      # ...and in a game that sets the music volume, a song's note at its level
          KEY_WRITE_FADE = 64        # ...and in a game whose square notes fade or swell, each square voice's note swelling in, its gain fixed at its loudness
          KEY_WRITE_FADE_LOOKED = 12 # ...and the wave voice's note, its envelope looked at
          KEY_WRITE_DRUM_SWELL = 86  # ...and in a game whose drum hits swell, the noise voice's hit swelling in, its gain worked out from its level
          KEY_WRITE_SIDES = 39       # ...and in a game whose square, wave or noise notes pan, each voice's note's side read and its two volumes written from it
          KEY_WRITE_FADE_SIDES = 16  # ...and each square voice's note swelling in, its two volumes at the top written from its side
          KEY_WRITE_DRUM_SWELL_SIDES = 16 # ...and the noise voice's hit swelling in, the same
          KEY_WRITE_SIDES_KEPT = 13  # ...and at a music volume, each voice's side kept for what writes its volumes again (three instructions, counted)
          # ...in a game with a note at a volume of nought, or an effect that keeps its voices: each
          # event and song part a wake can take, its kind looked at by the voices' work and by the
          # walk, and the note it may put aside (SoundProgram, "voices_claimed_over")
          KEY_MARKED_EVENT = 200
          KEY_WRITE_UNDER = 100 # ...and on the noise and wave voices, a note put aside written too

          # ### Recorded parts
          #
          # A song's recorded parts (SoundProgram, "Recorded parts") play their frame with the voices'
          # work, after the voices written, each note read ahead and made ready as the wake before
          # ended, and keyed on as its voice is written. So the key-on's sum takes the whole lanes' frame,
          # every lane the most a song has playing a note at its dearest, and the effects' turns; and
          # nothing of the reading, which the wake's sum counts after the key-ons, with the notes' places
          # set, the log entries kept, the places counted off, and the lanes due at the next wake read
          # ahead. The walk logs each lane's entry where the song's walk order puts it.
          #
          # A note is dearest finding its place: its own not its any more, none free, and where notes
          # have shapes the quietest falling away. A note looks past the quiet ones for one falling
          # away at full only where every other held place is one the same wake let go of, which takes
          # more lanes than half the places (LANE_FULL, #lanes_finding_full).
          LANES_FRAME = 82           # The lanes' frame begun and ended, the voices keyed off
          LANE_NOTE = 220            # ...each of the song's lanes, a note's place found, its voice written and keyed on, each place aside
          LANE_PLACE = 5             # ...each place, whether it is free
          LANE_SHAPED = 56           # ...and in a game where a recorded note has a shape, its own let go of and the quietest falling away taken
          LANE_PLACE_SHAPED = 12     # ...each place, whether it is quieter
          LANE_FULL = 48             # ...and the first falling away at full taken, where none is quieter
          LANE_CONTENDED = 9         # ...and in a game with more lanes than places, its rank kept by its place
          LANE_PLACE_BELOW = 12      # ...each place looked through for a rank below its own
          LANE_BELOW_TAKEN = 7       # ...and the lowest of them taken
          LANE_CHIP = 17             # ...and in a game where the chip shapes a note itself, its three bytes written
          LANE_VOICELESS = 4         # ...and in a game with a place no voice plays, whether its place is one
          LANE_WAIT = 51             # ...each of the song's lanes with no note due, its wait counted off (a lane that plays pays LANE_NOTE)
          LANE_CUTS = 6              # ...and where the effects' parts cut their own notes (Audio::Score's +cuts_own_notes+), whose it is looked at
          LANE_PAN = 5               # ...and in a game whose recorded notes pan, its two sides' volumes written apart
          LANES_FINISH = 47          # The frame's notes' places set after the key-ons, begun and ended
          LANE_FINISH_NOTE = 174     # ...each lane that played, its log entry kept, and its note's frames and recording
          LANE_FINISH_SHARED = 6     # ...and where effects have recorded parts, whether it is one of theirs
          LANE_FINISH_ENVELOPE = 34  # ...and its envelope and the level it starts at
          LANE_FINISH_GLIDES = 7     # ...and in a game whose notes glide, whether it does
          LANE_FINISH_NOTE_POINTER = 41     # ...and in a game of more than TABLED_ROWS rows, each lane's row's address worked out
          LANE_FINISH_ENVELOPE_POINTER = 8  # ...and its envelope read through that address
          LANE_FINISH_WALKED = 11    # ...and where one is walked to its end, each byte of what is left and of how far it reads a frame
          LANE_FINISH_PAN = 15       # ...and where one pans and one has a shape or the song's lanes play at the music volume, where it sits
          LANE_FINISH_SILENT = 4     # ...and in a game with a note heard as a rest (CompactSongs::SILENT), whether it is one
          OPEN_LANES_REST = 9        # A song switched to: the rest of its lanes copied, begun and ended
          OPEN_LANE_REST = 90        # ...each lane's eight bytes
          OPEN_LANE_REST_PAN = 11    # ...and where it sits
          LANES_COUNT = 27           # The places' frames counted off for the next wake, begun and ended
          LANE_COUNT = 93            # ...each place, its frames counted off, and given back where its recording has run out
          LANE_COUNT_SHAPED = 12     # ...and how loud what falls away there is
          LANE_COUNT_WALKED = 63     # ...and its samples walked a frame in place of its frames, in four bytes
          LANE_COUNT_WALKED_LONG = 18 # ...or in five, where a recording is longer than two bytes count
          PREPARE_LANES = 18         # The song's lanes due at the next wake made ready, begun and ended
          PREPARE_LANE = 390         # ...each lane's event read, at its dearest its way back, its volume, a row past ROW_LIMIT and a long wait, and what its voice is told worked out
          PREPARE_LANE_POINTER = 51  # ...and in a game of more than TABLED_ROWS rows, each lane's row's address worked out
          PREPARE_SHAPED = 45        # ...and its volume on the first frame of its shape
          PREPARE_SHAPED_POINTER = 43 # ...read through that address
          PREPARE_CHIP = 33          # ...and the chip's own bytes
          PREPARE_GLIDES = 52        # ...and whether it glides
          PREPARE_PAN = 108          # ...and where it sits read, and its two sides' volumes worked out
          PREPARE_GLIDES_PAN = 6     # ...and where one glides too, a glide looked at for a pan
          PREPARE_SILENT = 8         # ...and in a game with a note heard as a rest, one told apart, read past where a volume is
          LANE_VOICE_PART = 808      # Each voice part of such a song, from its entry in the walk order to the next, as SONG_PART at its dearest
          LANE_ENTRY = 197           # ...and each lane's, its frame's log entry logged
          LANE_ENTRY_NONE = 54       # ...or, for a lane that played nothing, its entry in the walk order found and passed over
          PREPARE_IDLE = 32          # ...at the wake's end, a lane not due at the next wake looked at and passed over (PREPARE_LANE is for a lane due)
          RELEASE_PLACES = 47        # A song switched to: the places let go of, begun and ended
          RELEASE_PLACE = 28         # ...each place, held, let go of and keyed off
          RELEASE_PLACE_SHAPED = 8   # ...and where a note has a shape, its phase looked at
          RELEASE_PLACE_SHARED = 4   # ...and where effects have recorded parts, whose it is
          OPEN_LANES = 28            # ...and the song's walk order found, and its lanes copied in
          OPEN_LANE = 57             # ...each lane's first note made ready, five bytes
          OPEN_LANE_SHAPED = 11      # ...and whether it has a shape
          OPEN_LANE_CHIP = 33        # ...and the chip's own bytes
          OPEN_LANE_PAN = 11         # ...and its right side's volume
          BLANK_MIXED = 17           # On a timer, the blank's owed work on the places called and returned, one blank's counted down (blank_mixed, between its marks)
          BLANK_OWED_ROUND = 29      # ...and the check for work owed: its call, the test, the loop round and the return, around one blank's work (blank_mixed_owed, between its marks)
          BLANK_COUNTED = 80         # ...and every blank counted as it is seen, the work it owes added to (blanks_counted_since, between its marks)
          KEEP_RECORDINGS = 26       # The places' recordings kept for a reader at the wake's end
          KEEP_RECORDING = 19        # ...each place's, and whose it is
          KEEP_LEVEL = 13            # ...and its level, where a note has a shape
          STEP_PLACES = 13           # The places' shapes stepped, begun and ended
          STEP_PLACE = 219           # ...each place, its level moved on and its voice told
          STEP_PLACE_CHIP = 9        # ...and in a game where the chip shapes a note itself, whether the place's is one
          STEP_PLACE_PAN = 46        # ...and in a game whose recorded notes pan, its two sides' volumes worked out
          # In a game whose sound effects have recorded parts (SoundProgram, "Recorded parts"), each
          # takes its turn in the lanes' frame in rank order, and the walk logs what it did. The places
          # are one for each lane, the songs' and the effects', as far as the mixer goes
          # (CompactSongs::places_for).
          LANES_SHARED = 38          # The effects' turns begun and ended, and the song's lanes called among them
          EVENT_SHARED = 4           # Each event of an effect's step there, looked at for a recorded part's
          LANE_EFFECT = 117          # Each effect with a recorded part, its turn taken and nothing to do
          LANE_EFFECT_STEP = 40      # ...its step found
          LANE_EFFECT_IDLE = 91      # Each effect with a recorded part that a cap leaves out of a wake, its turn taken with nothing to do
          LANE_EVENT_PASSED = 36     # ...each voice's event of it passed over
          LANE_EVENT = 417           # ...each recorded event, a note made ready and its voice written, its places aside
          LANE_EVENT_POINTER = 41    # ...and in a game of more than TABLED_ROWS rows, its row's address worked out
          LANE_EVENT_GLIDES = 10     # ...and in a game whose notes glide, whether it does (its shape and the chip's bytes read as PREPARE_SHAPED and PREPARE_CHIP)
          LANE_EVENT_PAN = 68        # ...and in a game whose notes pan, where it sits read, and its two sides' volumes worked out
          LANE_EVENT_SILENT = 10     # ...and in a game with a note heard as a rest and none that glides, whether it is one (as LANE_EVENT_GLIDES)
          LANE_EVENT_OWNED = 10      # ...and in a game whose effects' parts cut their own notes, one of its part's looked for, falling away or not
          LANE_PLACE_OWNED = 8       # ...each place
          LANE_EFFECT_RELEASE = 54   # ...the places it holds given back, at its end or cut off, begun and ended
          LANE_EFFECT_PLACE = 31     # ...each place looked through for one
          LANE_EFFECT_PLACE_SHAPED = 11 # ...whose note is falling away already
          LANE_EFFECT_GIVEN = 49     # ...and each place given back
          LANE_EFFECT_SHAPED = 22    # ...its note's phase looked at
          LANE_STEP_WALKED = 92      # A step with a recorded event played in the walk
          LANE_EVENT_WALKED = 222    # ...each recorded event's entry logged there
          LANE_FINISH = 39           # Each effect's end in the walk, its lanes looked through, or found to be none
          LANE_RELEASED = 141        # ...each lane whose place was given back, logged
          # In a game that sets the music volume, a song's lanes play at it (SoundProgram, "Recorded parts",
          # relevel_lanes): at a wake that moves the level, each lane's note due is made ready at the new level
          # before any is keyed, and each place holding a note is noted to be told it once the lanes are keyed
          # (relevel_places); a switch lets every lane go of what it held and copies what each note's volume is
          # worked out from; each lane's log entry is followed by its loudness, and the walk logs each lane a
          # new level reached.
          RELEVEL_LANES = 40         # The song's lanes given a new level, begun and ended
          RELEVEL_LANE = 146         # ...each lane, its note sounding noted for its place, and its note due made ready at it
          LANE_NOTE_LEVEL = 8        # ...and each note taking a place, the new level its place's old note was to be told cleared
          RELEVEL_LANE_SHAPED = 35   # ...and in a game where a recorded note has a shape, its note due on its first frame kept
          RELEVEL_LANE_PAN = 54      # ...and in a game whose recorded notes pan, each side's volume of the note due worked out apart
          RELEVEL_PLACES = 13        # After the lanes' key-ons, the places looked at for a note told the new level, begun and ended
          RELEVEL_PLACE_LOOKED = 8   # ...each place, looked at
          RELEVEL_PLACE_TOLD = 91    # ...and each place told its note's level, over one looked at with nothing to tell
          RELEVEL_PLACE_SHAPED = 53  # ...and in a game where a recorded note has a shape, its note at its shape's level
          RELEVEL_PLACE_CHIP = 26    # ...and in a game where the chip shapes a note itself, whether the note is one
          RELEVEL_PLACE_PAN = 46     # ...and in a game whose recorded notes pan, each side's volume worked out apart
          LANES_UNHELD = 15          # A song switched to: no lane holding a note, begun and ended
          LANE_UNHELD = 24           # ...each lane
          OPEN_LANE_LEVEL = 11       # ...and each lane's shape's first level copied in where a note has one (its loudness's number and its side take the places of the volumes, which are worked out at the level)
          LANE_FINISH_LEVEL = 22     # Each lane that played, after the key-ons, the loudness its part holds kept
          LANE_FINISH_LEVEL_SILENT = 4 # ...and in a game with a note heard as a rest, whether it is one
          LANE_FINISH_LEVEL_SHARED = 4 # ...and where effects have recorded parts, whether it is one of theirs
          PREPARE_LEVEL = 47         # Each lane made ready, its volume register's level looked up at the level
          PREPARE_LEVEL_SHAPED = 6   # ...and its shape's first level kept for a new level, as an effect's recorded note made ready keeps its own
          LANE_ENTRY_LEVEL = 234     # Each lane's log entry in the walk, its loudness logged after it, and the lane listed among those held the first time
          RELEVEL_ENTRIES = 32       # The walk's notes given a new level, begun and ended, in a song of lanes alone
          LANE_RELEVEL_ENTRY = 237   # ...each lane's loudness logged
          LANE_EVENT_WALKED_LEVEL = 6 # Each recorded event of an effect's logged in the walk, told apart from a song's lane's

          # ### A wake of a song with recorded lanes
          #
          # The songs are fixed data, so the lanes' terms are not each charged at their dearest in
          # one wake. A wake plays one frame of one song (Runtime::SoundProgram, "Recorded parts"):
          # the lanes with a note on that frame play (+plays+), the lanes whose next note falls on
          # the next frame are read ahead (+due+), and the wake switches to the song only where the
          # frame is its first (+switching+), as a game can ask for a song at any wake. Every other
          # lane has its wait counted off. +song+ is the one played. The sum is the dearest of these
          # wakes over the game's songs (#lane_wakes_of).
          LaneWake = Data.define(:song, :plays, :due, :switching)

          # What a sum is worked out with where the songs' frames are not looked at: every lane
          # plays, is read ahead and the wake switches, each lane's term at its dearest.
          EVERY_LANE = :every_lane

          # The bound passed over (::passing_over); fiber-local (Thread.current[]), as tests run side by side
          PASSED_OVER = :vblank_snes_effect_bound_passed_over

          # Builds made inside the block put a game on the sound program whatever its effects cost.
          # For a test alone, which plays a game over the bound on the program to measure it there or
          # to see the late wake reported.
          def self.passing_over
            before = Thread.current[PASSED_OVER]
            Thread.current[PASSED_OVER] = true
            yield
          ensure
            Thread.current[PASSED_OVER] = before
          end

          # Whether builds here pass the bound over (::passing_over).
          def self.passed_over? = Thread.current[PASSED_OVER] == true

          # What a wake spends hearing +plays+ plays of recordings and +stops+ stops: a stop frees
          # no more places than were held as the wake began and filled since.
          def self.recordings_heard_cycles(plays, stops)
            places = Runtime::SoundProgram::MOST_PLACES
            freed = [stops * places, stops.zero? ? 0 : places + plays].min
            KEY_RECORDINGS_HEARD + (plays * KEY_RECORDING_PLAY) + (stops * KEY_RECORDING_STOP) + (freed * KEY_RECORDING_FREED)
          end

          # The cost of +program+'s dearest wake: its songs, its effects' lists, and whether it sets
          # the music volume.
          def self.from_program(program, timer: Runtime::SoundProgram.timer_clock(program), at_once: IR::Tunes.effects_at_once(program), running: nil)
            songs = IR::Tunes.declared_songs(program)
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            envelopes = CompactSongs.recorded_envelopes(program)
            new(songs, lists, levels: Music.follows_level?(program), enveloped: !envelopes.empty?, shaped: envelopes.any?(&:shape),
                              walked: envelopes.filter_map { |envelope| envelope.walk&.first }.max, chip: envelopes.any?(&:chip),
                              recording_voices: Music.recording_voices(program).size, keeps_last: IR::Tunes.keeps_last_request?(program),
                              timer: timer, rows: IR::Tunes.row_request_count(program), at_once: at_once, running: running,
                              own_sound_turns: timer ? Lowering::Sound.own_sound_way_count(program) : 0,
                              recordings: (Lowering::Sound.recording_calls_per_wake(program, timer) if timer),
                              ticks_apart: !timer.nil? && IR::Tunes.song_ticks_wakes_apart?(program))
          end

          # The most rows the pitch table of +songs+ can have (CompactSongs), without the build
          # that makes them: each different note of a recorded part is at most one, and the other
          # parts' notes take rows of their own besides, so the figure is never below the real
          # count. A game for which it is at most CompactSongs::TABLED_ROWS reads each row's
          # fields from tables of their own, and one above it may read them through a pointer,
          # which the sums here then take.
          def self.most_rows(songs)
            songs.flat_map do |song|
              song.voices.flat_map do |part|
                part.events.map { |event| [song.object_id, part.object_id, *event.drop(1)] }
              end
            end.uniq.size
          end

          # The most effects of no group a game can have running at once and still fit its timer's
          # tick, or nil where even one does not: the cap the game gets where it names none
          # (Audio::SoundDriver's +effects_at_once+).
          #
          # A cap's sum tries the sets of that many effects, and they grow fast in number until
          # about half the effects run. So the search asks the whole list first, which is one set,
          # and then counts up from one to the first cap that does not fit: one effect more running
          # only adds to what a wake does. The estimate over many sets (#dearest_free_numbers) can
          # fall where it changes method, well past any tick, so no cap above the first that does
          # not fit is asked.
          def self.most_at_once_that_fits(program, timer: Runtime::SoundProgram.timer_clock(program))
            lists = program.walk.select { |node| node.kind == :sound_effect_list }.uniq(&:name)
            plan = EffectPlan.new(IR::Tunes.declared_songs(program), lists)
            free = plan.effects.count { |effect| effect.group.zero? }
            return if free.zero?

            fits = ->(count) { from_program(program, timer: timer, at_once: count).fits? }
            return free if fits.call(free)

            (1...free).take_while { |count| fits.call(count) }.last
          end

          # +levels+ for a game that sets the music volume (Music.follows_level?), +enveloped+ for one
          # whose recorded notes have envelopes, +shaped+ for one where one has a shape and +walked+ for
          # the longest recording one walks to its end, in samples, nil where none does (CompactSongs,
          # "Recorded parts"), +chip+ for one where the chip shapes a note itself, and
          # +recording_voices+ how many voices recordings play on, and +keeps_last+ for a driver that keeps the last request
          # (one turn of asks a mark, replacing the one before it), +timer+ the game's TimerClock where its driver names
          # one (the wake is held to its tick) and +rows+ how many places of the game ask a request at a screen row, each
          # of which can be a turn of asks of its own before one wake (Runtime::SoundRows sends it in a word apart).
          # +ticks_apart+ for a driver no two of whose wakes in a row tick a song ("A song's parts read ahead").
          # +at_once+ is the most effects of no group running at once (Audio::SoundDriver's +effects_at_once+), nil for no cap.
          # +running+ names the numbers, in rank order, of the effects of no group a capped wake works, where the sum is wanted for one
          # such set (a test of the bound's); nil takes the set that costs the most (#dearest_free_numbers).
          # A wake then works at most that many of them, so the sum takes the ones that cost the most (#dearest_free_numbers) and
          # leaves the others in the few instructions an effect not running costs. The asks, the words and the places stay the game's whole.
          def initialize(songs, lists, levels: false, enveloped: false, shaped: false, walked: nil, chip: false,
                         recording_voices: DSPWrites::RECORDING_VOICES.size, keeps_last: false, timer: nil, rows: 0, at_once: nil, running: nil, lane_wake: nil,
                         ticks_apart: false, own_sound_turns: 0, recordings: nil)
            given_running = running
            @lane_wake = lane_wake.is_a?(LaneWake) ? lane_wake : nil
            @lane_wake_sums = []
            options = { levels: levels, enveloped: enveloped, shaped: shaped, walked: walked, chip: chip, recording_voices: recording_voices,
                        keeps_last: keeps_last, timer: timer, rows: rows, lane_wake: @lane_wake || EVERY_LANE, ticks_apart: ticks_apart,
                        own_sound_turns: own_sound_turns, recordings: recordings }
            @tick_cycles = timer && (timer.target * CYCLES_A_COUNT)
            @enveloped = enveloped
            @shaped = shaped
            @walked = walked
            @chip = chip
            @cuts = shaped && songs.any?(&:cuts_own_notes)
            @glides = CompactSongs.recorded_parts_glide?(songs)
            @pointer_rows = EffectWakeCost.most_rows(songs) > CompactSongs::TABLED_ROWS
            @pans = CompactSongs.recorded_parts_pan?(songs)
            @silent = CompactSongs.recorded_parts_silent?(songs)
            plan = EffectPlan.new(songs, lists)
            # A cap the effects cannot reach is not made (SoundProgram.emit_effects_capped), and costs nothing.
            at_once = nil if at_once && at_once >= plan.effects.count { |effect| effect.group.zero? }
            @capped = !at_once.nil?
            effect_names = lists.flat_map(&:effects)
            effect_songs = plan.effects.map { |effect| songs.fetch(effect.song_number - 1) }
            words = (plan.effects.size + 7) / 8
            turns = (plan.effects.size + 15) / 16 # two words a turn of the mailboxes (Runtime::SoundProgram#emit_asks_sent)
            # A driver that keeps the last request is sent one ask a pass, and each turn drops the one before it
            # that is not decided yet (Runtime::SoundProgram#emit_effect_bits_taken), so one turn is taken in
            # at most before a mark.
            turn_cycles = keeps_last ? KEY_TURN + KEY_TURN_REPLACED : turns * KEY_TURN
            # A request at a row is its own word, taken in as a turn is: as many more turns as the console holds at once.
            turn_cycles += [rows, 0].max.positive? ? Runtime::SoundRows.held_most(rows) * KEY_TURN : 0
            # The game's own sounds are turns too, as many as one pass can send
            # (Lowering::Sound.own_sound_way_count), taken before the wake after the blank.
            turn_cycles += own_sound_turns * KEY_OWN_SOUND
            turn_cycles += (recordings.plays + recordings.stops) * KEY_RECORDING_TURN if recordings
            all_numbered = plan.effects.each_with_index
            single_wakes = {}
            running = at_once && (running&.to_set || dearest_free_numbers(all_numbered, at_once, single_wakes) do |numbers|
              self.class.new(songs, lists, **options, at_once: at_once, running: numbers).wake
            end)
            numbered = all_numbered.select { |effect, number| effect.group.positive? || running.nil? || running.include?(number) }
            group_words = numbered.select { |effect, _| effect.group.positive? }.map { |_, number| number / 8 }.uniq.size
            # One ask a group at a mark: the console sends a pass's chain as its last ask, and two
            # passes' asks reach one mark only where a mark went unsent because the sound unit was
            # still in a wake past its frame (SoundProgram#emit_asks_published), which a game this
            # sum admits never has.
            each_group = KEY_DECIDE_GROUP + (grouped_voices_alike?(numbered, effect_songs) ? 0 : KEY_GROUP_VOICES)
            groups = numbered.select { |effect, _| effect.group.positive? }.group_by { |effect, _| effect.group }.values
                             .sum do |members|
                               cut = members.map { |_, number| number / 8 }.uniq.one? ? KEY_CUT_IN_WORD : KEY_CUT
                               each_group + cut + (members.any? { |_, number| several_voices?(effect_songs[number]) } ? KEY_CUT_PARTS : 0)
                             end
            tunes = songs.reject { |song| effect_names.include?(song.name) }
            ends = tunes.any? { |song| IR::Tunes.plays_once?(song) } # (Runtime::SoundProgram, "A song that plays once")
            slides = CompactSongs.first_squares_slide?(songs)
            fades = CompactSongs.squares_fade?(songs)
            drums_swell = CompactSongs.drums_swell?(songs)
            steps = slides || songs.any? { |song| song.voices.any? { |part| part.events.any? { |event| stepping_event?(part, event) } } }
            # A song's recorded parts are none of these: they are the lanes' (### Recorded parts).
            song_parts = tunes.map { |song| song.voices.size - IR::Tunes.recorded_parts(song) }.max
            voices = voices_played(songs)
            effect_voices = voices_played(effect_songs)
            free = numbered.select { |effect, _| effect.group.zero? }.group_by { |_, number| number / 8 }.values
            free_words = free.size
            every_free = all_numbered.select { |effect, _| effect.group.zero? }.group_by { |_, number| number / 8 }
            mixed_words = free.count { |members| first_voices_differ?(every_free.fetch(members.first.last / 8).map { |_, number| effect_songs[number] }) }
            tune_places = songs.each_index.reject { |number| effect_names.include?(songs[number].name) }
                               .map { |number| plan.song_places[number] }
            swelling = levels ? CompactSongs.swelling_voices(tunes).size : 0
            alone = levels && CompactSongs.squares_change_alone?(tunes)
            # An effect's event in a game whose effects have recorded parts (### Recorded parts)
            @event_shared = effect_songs.any? { |song| IR::Tunes.recorded_parts(song).positive? } ? EVENT_SHARED : 0
            kept_pairs = numbered.map { |effect, number| [effect, effect_songs[number]] }
            @key_on_parts = key_on_parts_for(kept_pairs, tunes.zip(tune_places), [words, free_words, mixed_words, group_words, turn_cycles], groups,
                                             [song_parts, levels, steps || swelling.positive?, slides, swelling.positive?, ends], voices, effect_voices)
            @key_on_parts[0] += ASK_WEIGHED if timer&.starts_on_tick && group_words.positive?
            @cap_decide_cycles = @capped ? capped_decide_cycles(words, plan.effects, plan.effects.any? { |effect| effect.group.positive? }) : 0
            @key_on_parts[1] += @cap_decide_cycles
            sides = CompactSongs.voice_parts_pan?(songs) # (CompactSongs, "Sides and volumes of the console's voices")
            @key_on_parts[-1] += fade_write_cycles(songs, sides: sides) if fades
            @key_on_parts[-1] += KEY_WRITE_DRUM_SWELL + (sides ? KEY_WRITE_DRUM_SWELL_SIDES : 0) if drums_swell
            @key_on_parts[-1] += voices * (KEY_WRITE_SIDES + (levels ? KEY_WRITE_SIDES_KEPT : 0)) if sides
            @lanes = tunes.map { |song| IR::Tunes.recorded_parts(song) }.max || 0
            @lane_levels = levels && @lanes.positive? # (### Recorded parts)
            every_lane_effects = plan.effects.zip(effect_songs).select { |_, song| IR::Tunes.recorded_parts(song).positive? }
            lane_effects = kept_pairs.select { |_, song| IR::Tunes.recorded_parts(song).positive? }
            @effects_recorded = !every_lane_effects.empty?
            @idle_lane_effects = every_lane_effects.size - lane_effects.size
            every_lane = @lanes + every_lane_effects.sum { |_, song| IR::Tunes.recorded_parts(song) }
            @places = recordings ? Runtime::SoundProgram::MOST_PLACES : CompactSongs.places_for(every_lane, shaped: shaped)
            @every_lane = every_lane
            @contended = every_lane > @places
            @voiceless = @places > recording_voices
            @key_on_parts[2] += lane_switch_cycles if @lanes.positive? && lane_switching?
            @key_on_parts << lanes_frame_cycles(lane_effects) if @places.positive? && recordings.nil?
            @key_on_parts << self.class.recordings_heard_cycles(recordings.plays, recordings.stops) if recordings
            voices_keyed = @key_on_parts.sum
            heard = voices + resting(kept_pairs.map(&:last)).size # every note heard, a song's or an effect's
            sides_at_levels = levels && sides
            each_heard = (swelling.positive? ? SWELL_START : 0) + (fades || drums_swell ? SWELL_RISE : 0) + (slides ? SLIDE_START : 0) +
                         (alone ? CLAIM_ALONE : 0) + (steps ? HEARD_STEPS : 0)
            # The parts whose notes name volumes, in the song with the most ("The music volume").
            named = levels ? tunes.map { |song| song.voices.count { |part| CompactSongs.note_volumes_in?(part) } }.max.to_i : 0
            song_part = (@lanes.positive? ? LANE_VOICE_PART : SONG_PART) + (levels ? SONG_PART_LEVEL : 0) + (named.positive? ? SONG_PART_NOTE_VOLUME : 0)
            song_part += SONG_PART_LEVEL_SIDES if sides_at_levels
            song_frame = @lanes.positive? ? song_walk_cycles(tunes, song_part) : SONG + (song_parts.to_i * song_part)
            song_frame += SONG_ENDS if ends
            song_frame += lanes_finish_cycles(lane_effects) + effect_lanes_walk_cycles(lane_effects, plan.effects.zip(effect_songs)) if @places.positive? && recordings.nil?
            # The words of asks of no group decided at the mark, which the walk's sum takes up where
            # it counts their starts ("The asks and the walk together").
            free_decides = free_word_decide_cycles(numbered, effect_songs)
            walk = walk_cycles(numbered, plan.effects.size, effect_songs, effect_voices, free_decides, steps: steps) + song_frame + (heard * each_heard)
            # A timer under sixty wakes a second can step the wobbles, shapes, swells and slides
            # for two frames or more in one wake; one that counts frames pays for the count each
            # wake.
            counted = timer&.shape_step
            frames = counted ? (counted + VBlank::Audio::ShapeClock::FRAME - 1) / VBlank::Audio::ShapeClock::FRAME : 1
            swell_voice = SWELL_STEP_VOICE + (sides_at_levels ? SWELL_STEP_VOICE_SIDES : 0)
            by_frame = (steps ? STEPS : 0) + (swelling.positive? ? SWELL_STEP + (swelling * swell_voice) : 0)
            by_frame += slides ? SLIDE_STEP : 0
            stepped = (by_frame * frames) + (counted ? SHAPE_COUNT : 0)
            parts_read = ticks_apart ? tunes.map { |song| parts_with_neighbouring_notes(song) }.max.to_i : song_parts.to_i
            read_ahead = READ_AHEAD + (parts_read * READ_AHEAD_PART)
            read_ahead += [square_parts(tunes), parts_read].min * READ_AHEAD_FADE if fades || alone
            read_ahead += (parts_read * READ_AHEAD_NOTE_VOLUME) + ([named, parts_read].min * READ_AHEAD_NAMED_VOLUME) if named.positive?
            read_ahead += places_ahead_cycles if @places.positive?
            read_ahead += blank_work_cycles if @tick_cycles && @places.positive?
            stepped += STEP_PLACES + (@places * (STEP_PLACE + (@chip ? STEP_PLACE_CHIP : 0) + (@pans ? STEP_PLACE_PAN : 0))) if shaped && !@tick_cycles
            @wake_parts = [voices_keyed - free_decides.values.sum, song_parts && lane_switching? ? SWITCH_LOGGED : 0, walk, stepped, read_ahead]
            # Where the dearest set was picked, the wake is at least what none running costs and the +at_once+ largest additions of one
            # effect running add to it, so an effect that costs more beside others than alone still cannot take it over the sum.
            unless single_wakes.empty?
              none = self.class.new(songs, lists, **options, at_once: at_once, running: []).wake
              added = single_wakes.values.map { |one| [one - none, 0].max }.max(at_once).sum
              @wake_parts[2] += [none + added - wake, 0].max
            end
            dearest_lane_wake(songs, lists, tunes, options, at_once, given_running) if lane_wake.nil? && @lanes.positive?
          end

          # Where +tunes+ have recorded lanes, the wake's sums are those of the dearest wake the
          # songs have (### A wake of a song with recorded lanes). +options+ and +at_once+ are what
          # this sum was made with.
          def dearest_lane_wake(songs, lists, tunes, options, at_once, running)
            wakes = lane_wakes_of(tunes).map { |lane_wake| self.class.new(songs, lists, **options.merge(lane_wake: lane_wake), at_once: at_once, running: running) }
            return if wakes.empty?

            @lane_wake_sums = wakes
            @wake_parts = wakes.max_by(&:wake).wake_parts
            @key_on_parts = wakes.max_by(&:key_on).key_on_parts
          end

          # Each different wake the songs of +tunes+ with recorded lanes can have, a LaneWake each:
          # every frame where a lane plays or is read ahead, and each song's first frame as a switch
          # to it. A wake with nothing to play or read ahead costs no more than any of them. A song
          # that comes round has its first frame follow its last.
          def lane_wakes_of(tunes)
            tunes.flat_map do |song|
              lanes = song.voices.select { |part| IR::Tunes.part_kind(part) == :recorded }
              next [] if lanes.empty?

              # A song shorter than a frame is priced as one frame: a part plays one note a frame.
              total = [song.total_frames, 1].max
              frames = lanes.map { |part| part.events.map(&:first).select { |frame| frame < total }.to_set }
              played = ->(frame) { frames.count { |at| at.include?(frame) } }
              ahead = ->(frame) { IR::Tunes.plays_once?(song) && frame + 1 >= total ? 0 : played.call((frame + 1) % total) }
              around = frames.reduce(:|).flat_map { |frame| [frame, frame - 1] }.select { |frame| frame >= 0 && frame < total }.uniq
              wakes = around.map { |frame| LaneWake.new(song: song, plays: played.call(frame), due: ahead.call(frame), switching: false) }
              wakes << LaneWake.new(song: song, plays: played.call(0), due: ahead.call(0), switching: true)
              wakes.uniq { |wake| [wake.plays, wake.due, wake.switching] }
            end
          end

          # The sums of each different wake the songs' lanes have (#lane_wakes_of), each an
          # EffectWakeCost of its own whose #lane_wake says which wake it is: empty where no song
          # has recorded lanes. This sum is the dearest of them.
          attr_reader :lane_wake_sums, :lane_wake

          # Whether this wake switches to a song: every wake does where no frame is looked at
          # (EVERY_LANE).
          def lane_switching? = @lane_wake.nil? || @lane_wake.switching

          # The lanes that play, and those read ahead, this wake; every other lane has its wait
          # counted off.
          def lanes_playing = @lane_wake ? @lane_wake.plays : @lanes
          def lanes_due = @lane_wake ? @lane_wake.due : @lanes

          # What a switch to a song adds in a game whose songs have recorded parts (### Recorded parts):
          # every place let go of, and as many lanes copied in as the most a song has.
          def lane_switch_cycles
            place = RELEASE_PLACE + (@shaped ? RELEASE_PLACE_SHAPED : 0) + (@effects_recorded ? RELEASE_PLACE_SHARED : 0)
            lane = OPEN_LANE + (@shaped ? OPEN_LANE_SHAPED : 0) + (@chip ? OPEN_LANE_CHIP : 0) + (@pans ? OPEN_LANE_PAN : 0)
            RELEASE_PLACES + OPEN_LANES + (@places * place) + (@lanes * lane) + (@lane_levels ? lane_unheld_cycles : 0)
          end

          # What a switch adds where the song's lanes play at the music volume: no lane holding a note, and
          # what each lane's volume is worked out from copied in.
          def lane_unheld_cycles
            fields = @shaped ? 1 : 0
            LANES_UNHELD + (@lanes * (LANE_UNHELD + (fields * OPEN_LANE_LEVEL)))
          end

          # One of the song's lanes given a new level, at its dearest.
          def relevel_lane_cycles
            RELEVEL_LANE + (@shaped ? RELEVEL_LANE_SHAPED : 0) + (@pans ? RELEVEL_LANE_PAN : 0)
          end

          # The song's places told a new level once the lanes are keyed, each lane's note at most, at its dearest.
          def relevel_places_cycles
            told = RELEVEL_PLACE_TOLD + (@shaped ? RELEVEL_PLACE_SHAPED : 0) + (@chip ? RELEVEL_PLACE_CHIP : 0) + (@pans ? RELEVEL_PLACE_PAN : 0)
            RELEVEL_PLACES + (@places * RELEVEL_PLACE_LOOKED) + ([@lanes, @places].min * told)
          end

          # The song's frame in the walk of a game whose songs have recorded parts (### Recorded parts),
          # of the dearest of +tunes+: each voice part at +song_part+ and each lane's entry.
          def song_walk_cycles(tunes, song_part)
            parts = (@lane_wake ? [@lane_wake.song] : tunes).map do |song|
              lanes = IR::Tunes.recorded_parts(song)
              entry = LANE_ENTRY + (@lane_levels ? LANE_ENTRY_LEVEL : 0)
              ((song.voices.size - lanes) * song_part) + (lanes_playing * entry) + ((@lanes - lanes_playing) * LANE_ENTRY_NONE) + (@lane_levels ? lanes * LANE_RELEVEL_ENTRY : 0)
            end
            SONG + parts.max + (@lane_levels ? RELEVEL_ENTRIES : 0)
          end

          # The lanes' frame to its key-ons, the song's lanes each playing a note and the effects' turns,
          # +lane_effects+ the [EffectPlan::Effect, its song] pairs with a recorded part.
          def lanes_frame_cycles(lane_effects)
            notes = lanes_playing + lane_effects.sum { |_, song| IR::Tunes.recorded_parts(song) }
            relevel = @lane_levels ? RELEVEL_LANES + (@lanes * relevel_lane_cycles) : 0
            LANES_FRAME + relevel + (lanes_playing * lane_note_cycles) + ((@lanes - lanes_playing) * LANE_WAIT) + effect_lanes_cycles(lane_effects) + ([lanes_finding_full, notes].min * LANE_FULL)
          end

          # How many notes of one wake can find no place free and none quieter than full. A lane holds one
          # place sounding at most, so of the places a wake begins with, all but one a lane are free or
          # falling away, quieter than full (the shapes are stepped as the wake before ends), and each
          # of those is taken by one note before any takes one let go of at full in the same wake.
          def lanes_finding_full = @shaped ? [(2 * @every_lane) - @places, 0].max : 0

          # One of the song's lanes playing a note, at its dearest.
          def lane_note_cycles
            LANE_NOTE + (@lane_levels ? LANE_NOTE_LEVEL : 0) + (@places * LANE_PLACE) + (@shaped ? LANE_SHAPED + (@places * LANE_PLACE_SHAPED) : 0) +
              (@contended ? LANE_CONTENDED + (@places * LANE_PLACE_BELOW) + LANE_BELOW_TAKEN : 0) +
              (@chip ? LANE_CHIP : 0) + (@voiceless ? LANE_VOICELESS : 0) + (@cuts ? LANE_CUTS : 0) + (@pans ? LANE_PAN : 0)
          end

          # An effect's recorded event playing a note, at its dearest.
          def lane_event_cycles
            LANE_EVENT + (@pointer_rows ? LANE_EVENT_POINTER : 0) + lane_note_cycles - LANE_NOTE - (@cuts ? LANE_CUTS : 0) +
              (@shaped ? PREPARE_SHAPED + (@pointer_rows ? PREPARE_SHAPED_POINTER : 0) : 0) + (@chip ? PREPARE_CHIP : 0) +
              (@glides ? LANE_EVENT_GLIDES : 0) + (@silent && !@glides ? LANE_EVENT_SILENT : 0) + (@pans ? LANE_EVENT_PAN : 0) + (@cuts ? LANE_EVENT_OWNED + (@places * LANE_PLACE_OWNED) : 0) +
              (@lane_levels && @shaped ? PREPARE_LEVEL_SHAPED : 0)
          end

          # What follows the lanes' key-ons at once: each note's place set and its log entry kept, the song's
          # and the most each effect of +lane_effects+ plays, and at a switch the rest of each lane.
          def lanes_finish_cycles(lane_effects)
            notes = lanes_playing + lane_effects.sum { |_, song| steps_of(song).map { |step| step.events.count(&:nil?) }.max }
            note = LANE_FINISH_NOTE + (@effects_recorded ? LANE_FINISH_SHARED : 0) + (@enveloped ? LANE_FINISH_ENVELOPE : 0) + (@glides ? LANE_FINISH_GLIDES : 0) +
                   (@pointer_rows ? LANE_FINISH_NOTE_POINTER + (@enveloped ? LANE_FINISH_ENVELOPE_POINTER : 0) : 0) +
                   (@pans && (@shaped || @lane_levels) ? LANE_FINISH_PAN : 0) + (@silent ? LANE_FINISH_SILENT : 0) +
                   (@walked ? (walked_bytes + Runtime::SoundProgram::ADVANCE_BYTES) * LANE_FINISH_WALKED : 0) + (@lane_levels ? lane_finish_level_cycles : 0)
            (@lane_levels && @lanes.positive? ? relevel_places_cycles : 0) + LANES_FINISH + (notes * note) + (@lanes.positive? && lane_switching? ? OPEN_LANES_REST + (@lanes * (OPEN_LANE_REST + (@pans ? OPEN_LANE_REST_PAN : 0))) : 0)
          end

          # What a lane that played adds after the key-ons where the song's lanes play at the music volume.
          def lane_finish_level_cycles
            LANE_FINISH_LEVEL + (@silent ? LANE_FINISH_LEVEL_SILENT : 0) + (@effects_recorded ? LANE_FINISH_LEVEL_SHARED : 0)
          end

          # What ends a wake for the next one's lanes: the places kept for a reader and counted off, and
          # every lane of the song read ahead.
          def places_ahead_cycles
            counted = @tick_cycles ? 0 : places_counted_each # on a timer, the blank counts them (#blank_mixed_cycles)
            kept = places_kept_each
            ready = PREPARE_LANE + (@pointer_rows ? PREPARE_LANE_POINTER : 0) + (@shaped ? PREPARE_SHAPED + (@pointer_rows ? PREPARE_SHAPED_POINTER : 0) : 0) +
                    (@chip ? PREPARE_CHIP : 0) + (@glides ? PREPARE_GLIDES : 0) +
                    (@pans ? PREPARE_PAN : 0) + (@glides && @pans ? PREPARE_GLIDES_PAN : 0) + (@silent ? PREPARE_SILENT : 0) +
                    (@lane_levels ? PREPARE_LEVEL + (@shaped ? PREPARE_LEVEL_SHAPED : 0) : 0)
            KEEP_RECORDINGS + (@tick_cycles ? 0 : LANES_COUNT) + (@places * (kept + counted)) + (@lanes.positive? ? PREPARE_LANES + (lanes_due * ready) + ((@lanes - lanes_due) * PREPARE_IDLE) : 0)
          end

          # What a place's frames cost counted off, and what keeping it for a reader costs.
          def places_counted_each = LANE_COUNT + (@shaped ? LANE_COUNT_SHAPED : 0) + (@walked ? LANE_COUNT_WALKED + (walked_bytes > 4 ? LANE_COUNT_WALKED_LONG : 0) : 0)
          def places_kept_each = KEEP_RECORDING + (@shaped ? KEEP_LEVEL : 0)

          # On a timer, what one blank's work on the places costs (Runtime::SoundProgram, "blank_mixed"): the places counted off
          # and their shapes stepped, then kept for a reader again. It is done where a wake starts or the program waits, so a blank
          # can fall just before any wake and the wake's sum has it, all of it, in place of the counting and stepping the wake itself
          # does on the blank clock.
          def blank_mixed_cycles(shaped = @shaped)
            stepped = shaped ? STEP_PLACES + (@places * (STEP_PLACE + (@chip ? STEP_PLACE_CHIP : 0) + (@pans ? STEP_PLACE_PAN : 0))) : 0
            BLANK_MIXED + LANES_COUNT + (@places * places_counted_each) + stepped + KEEP_RECORDINGS + (@places * places_kept_each)
          end

          # Everything a blank can add to the wake after it: its counting as the program sees it, the work it owes and
          # the check for it.
          def blank_work_cycles = BLANK_COUNTED + BLANK_OWED_ROUND + blank_mixed_cycles

          # The most, in the sound unit's samples, that a blank's work on the places (#blank_work_cycles) can put off the
          # finding of a tick, in a game with recorded parts on a timer: nought for any other game.
          def blank_work_samples
            return 0 unless @tick_cycles && @places.positive?

            (blank_work_cycles.to_f / CYCLES_A_SAMPLE).ceil
          end

          # The bytes a walked note's samples left are kept in (SoundProgram::LanesAt#walked_bytes).
          def walked_bytes = CompactSongs.walked_bytes(@walked)

          # The sound effects' turns in the lanes' frame (### Recorded parts), +lane_effects+ the
          # [EffectPlan::Effect, its song] pairs with a recorded part: each at its dearest step, or
          # the places it holds given back; of a group, one started in a wake and one cut off. Each
          # effect with a recorded part takes its turn whether it runs or not, so the ones a cap
          # leaves out (+@idle_lane_effects+) take theirs with nothing to do (LANE_EFFECT_IDLE).
          def effect_lanes_cycles(lane_effects)
            return 0 if lane_effects.empty? && @idle_lane_effects.zero?

            given = LANE_EFFECT_GIVEN + (@shaped ? LANE_EFFECT_SHAPED : 0)
            looked = LANE_EFFECT_PLACE + (@shaped ? LANE_EFFECT_PLACE_SHAPED : 0)
            release = ->(song) { LANE_EFFECT_RELEASE + (@places * looked) + ([IR::Tunes.recorded_parts(song), @places].min * given) }
            step = ->(song) { steps_of(song).map { |found| lane_step_cycles(found) }.max }
            free, grouped = lane_effects.partition { |effect, _| effect.group.zero? }
            turns = free.sum { |_, song| [step.call(song), release.call(song)].max } +
                    grouped.group_by { |effect, _| effect.group }.values.sum { |members| members.map { |_, song| release.call(song) }.max + members.map { |_, song| step.call(song) }.max }
            LANES_SHARED + (lane_effects.size * LANE_EFFECT) + (@idle_lane_effects * LANE_EFFECT_IDLE) + turns
          end

          # The recorded events of +step+ (a Step, whose recorded events are on no voice) played in the
          # lanes' frame.
          def lane_step_cycles(step)
            recorded, voices = step.events.partition(&:nil?)
            return 0 if recorded.empty?

            LANE_EFFECT_STEP + (voices.size * LANE_EVENT_PASSED) + (recorded.size * lane_event_cycles)
          end

          # What the walk adds for the effects of a group among +lane_effects+ (the [EffectPlan::Effect, its song] pairs with a
          # recorded part): each one's dearest step with a recorded event played whole, each such event's entry logged, and its
          # end with each of its lanes given back, both in one wake as it is cut off and asked again; and the end of each of the
          # game's +effects+ in a group looking for its lanes. An effect of no group is in one state a wake, so
          # its share is part of its start and of its other frames (#lane_started_cycles, #lane_ended_cycles, #lane_later_cycles).
          def effect_lanes_walk_cycles(lane_effects, effects)
            return 0 if lane_effects.empty?

            (effects.count { |effect, _| effect.group.positive? } * LANE_FINISH) +
              lane_effects.select { |effect, _| effect.group.positive? }.sum do |_, song|
                steps_of(song).map { |step| lane_walked_cycles(step) }.max + (IR::Tunes.recorded_parts(song) * LANE_RELEASED)
              end
          end

          # What the walk spends logging the recorded events of +step+: it plays them whole, and logs each one's entry.
          def lane_walked_cycles(step)
            recorded, voices = step.events.partition(&:nil?)
            recorded.empty? ? 0 : LANE_STEP_WALKED + (voices.size * EVENT) + (recorded.size * (LANE_EVENT_WALKED + (@lane_levels ? LANE_EVENT_WALKED_LEVEL : 0)))
          end

          # What an effect of no group of +song+ adds to its start in a game whose effects have recorded parts: its first step's
          # recorded events logged.
          def lane_started_cycles(song) = @effects_recorded ? lane_walked_cycles(steps_of(song).find(&:first)) : 0

          # ...to a later step: that step's recorded events logged, the dearest of them.
          def lane_later_cycles(song) = @effects_recorded ? (steps_of(song).reject(&:first).map { |step| lane_walked_cycles(step) }.max || 0) : 0

          # ...to its end: it looks through its lanes, and logs each place it gives back.
          def lane_ended_cycles(song) = @effects_recorded ? LANE_FINISH + (IR::Tunes.recorded_parts(song) * LANE_RELEASED) : 0

          # The dearest wake's cycles, in the order the wake comes to them: the key-on's (to every
          # voice written), the switch's log entries, the walk (every effect and the song's frame),
          # the voices' wobbles and shapes stepped, and the song's parts due next read ahead. Each
          # is the dearest that phase can be at any wake.
          attr_reader :wake_parts

          def wake = @wake_parts.sum

          # The latest key-on's cycles from its blank's first word, in the order the wake comes to
          # them: the mark and its turns, the asks decided, a switch to a song, the voices' work begun,
          # the effects looked through and the song's parts claimed, and the voices written.
          attr_reader :key_on_parts

          # What the cap adds to deciding the asks (the CAP_ terms), nought where the game names none, for the test that holds it to bsnes.
          attr_reader :cap_decide_cycles

          def key_on = @key_on_parts.sum

          # Whether the dearest wake fits: on the blank clock, ended before the next blank's first word and each key-on
          # within the design's budget; on a timer's clock (+tick_cycles+ given), ended before the next tick but for the
          # margin and each key-on within the tick.
          def fits?
            return wake <= WAKE_CYCLES && key_on <= KEY_ON_CYCLES unless @tick_cycles

            wake <= @tick_cycles - WAKE_MARGIN && key_on <= @tick_cycles
          end

          # The timer's tick in the SPC700's cycles, nil on the blank clock.
          attr_reader :tick_cycles

          private

          # ### What the voices' work can cost
          #
          # The program weighs an effect only where a voice it can change is still unsettled (not
          # held above the rank reached), and looks at it only where one such voice is not held
          # above its own rank (SoundProgram, "Voices first"); it passes over any other in a few
          # instructions. A voice once held above the rank reached stays so for every effect after
          # it, as each is ranked below the one before. So the voices' work is a walk over the
          # effects in rank order, the song's parts at the song's place, and each effect weighed is
          # one of these (#walk_looks):
          #
          # - Weighed and not looked at: some voice it can change was held above it, and is settled.
          # - Looked at for a step: every voice the step's notes play on is settled after, taken by
          #   the note or held above it, and the voices of its rests are left as they were.
          # - Looked at for its end, or cut off: the voices it holds are let go of, and none is
          #   settled. Each voice has one holder, so no voice is let go of twice, and none once
          #   settled. An effect of a group cut off and asked again plays its first step after.
          #
          # Each effect is weighed once a wake at most. The song's parts each claim their voice, or
          # pass over one settled. The walk takes, at each effect, whichever of these costs the
          # most for the voices still unsettled, so no order of asks can beat it. A word of effects
          # marked is looked through one by one only where some effect of it is weighed.
          # +effects+ are [EffectPlan::Effect, its song] pairs in rank order, +tunes+ [a song, its
          # rank place] for each song the game can play, +voices+ those the game plays on, and
          # +effect_voices+ those its effects play on.
          def key_on_parts_for(effects, tunes, (words, free_words, mixed_words, group_words, turn_cycles), groups, (song_parts, levels, steps, slides, swells, ends), voices, effect_voices)
            effect_songs = effects.map(&:last)
            song_write = KEY_WRITE_SONG + (levels ? KEY_WRITE_LEVEL : 0)
            # A word looked through one by one weighs an effect of it, and an effect is weighed only
            # to settle a voice or to be looked at; one whose every mark opens every voice the game
            # plays on is never passed over (#opens_every_voice?).
            played = voice_bits(tunes.map(&:first) + effect_songs)
            passable = effect_songs.count { |song| !opens_every_voice?(song, played) }
            passed = [passable, 8 * [words, effect_voices + looks_at_most(effect_songs, effect_voices)].min].min
            looked = (tunes.empty? ? [[nil, 0]] : tunes).map { |song, place| walk_looks(effects, song, place) }.max
            [KEY_MARK + turn_cycles,
             KEY_DECIDE + (words * KEY_DECIDE_WORD) + (free_words * KEY_FREE_WORD) + (mixed_words * KEY_FREE_WORD_MIXED) +
               (group_words * KEY_GROUP_WORD) + groups,
             switch_cycles(song_parts, levels, steps, slides, swells) + (ends ? KEY_SWITCH_ENDS : 0),
             KEY_VOICES,
             KEY_LOOKS + (words * KEY_SCAN_WORD) + (passed * KEY_PASS) + looked,
             KEY_WRITES + (effect_voices * [KEY_WRITE, song_write].max) + ((voices - effect_voices) * song_write) +
               marked_cycles(effect_songs, tunes.map(&:first), song_write)]
          end

          # What a game with a note at a volume of nought, or an effect that keeps its voices, adds
          # to the voices' work: nought for any other.
          def marked_cycles(effect_songs, tunes, song_write)
            unsounding = CompactSongs.unsounding_notes?(effect_songs + tunes.compact)
            return 0 unless unsounding || effect_songs.any?(&:keeps_voices)

            events = effect_songs.sum { |song| steps_of(song).map { |step| step.events.size }.max }
            under = unsounding ? 2 * ([KEY_WRITE, song_write].max + KEY_WRITE_UNDER) : 0
            ((events + Runtime::SoundProgram::SONG_PARTS) * KEY_MARKED_EVENT) + under
          end

          # The most the voices' work's weighing, looks and song claims cost, +song+ (nil for none)
          # playing at rank place +place+ ("What the voices' work can cost"). Worked out over the
          # voices settled and let go of, a bit each, as there are only four.
          def walk_looks(effects, song, place)
            best = { [0, 0] => 0 }
            claimed = false
            effects.each do |effect, effect_song|
              if song && !claimed && effect.place <= place
                best = add_song_claims(best, song)
                claimed = true
              end
              best = add_effect_looks(best, effect_song, group: effect.group.positive?)
            end
            best = add_song_claims(best, song) if song && !claimed
            best.values.max
          end

          # +best+ ([voices settled, voices let go of] to the most cycles reaching them) after the
          # song's parts claim their voices.
          def add_song_claims(best, song)
            parts = song.voices.reject { |part| IR::Tunes.part_kind(part) == :recorded }.map { |part| voice_of(song, part) }
            best.to_h do |(settled, freed), sum|
              claims = parts.sum { |voice| voice && settled[voice] == 1 ? KEY_SONG_PASSED : KEY_SONG_CLAIM }
              [[settled, freed], sum + KEY_SONG + claims]
            end
          end

          # +best+ after an effect of +song+ is passed over, weighed, or looked at for a step, its end
          # or its cut. An event of a step on a settled voice loses it (KEY_LOOK_LOST); its first
          # step is found as it is asked, a later one or its end as it is due (KEY_LOOK_DUE).
          def add_effect_looks(best, song, group:)
            own = own_voices(song).sum { |voice| 1 << voice }
            weigh = KEY_WEIGH + (own.digits(2).sum * KEY_WEIGH_VOICE)
            release = KEY_RELEASE + (own.digits(2).sum * KEY_RELEASE_VOICE)
            steps = steps_of(song)
            first = steps.find(&:first)
            after = best.dup
            more = ->(state, cost) { after[state] = [after.fetch(state, 0), cost].max }
            events = ->(step, settled) { step.events.sum { |voice| @event_shared + (voice && settled[voice] == 1 ? KEY_LOOK_LOST : KEY_LOOK_EVENT) } }
            best.each do |(settled, freed), sum|
              unsettled = own & ~settled
              each_bit(unsettled) { |bit| more.call([settled | bit, freed], sum + weigh) }
              steps.each do |step|
                next if (step.voices & ~settled).zero?

                found = step.first ? KEY_LOOK : KEY_LOOK + KEY_LOOK_DUE
                more.call([settled | step.sounding, freed], sum + weigh + found + events.call(step, settled))
              end
              each_bit(unsettled & ~freed) do |bit|
                more.call([settled, freed | bit], sum + weigh + KEY_LOOK + KEY_LOOK_DUE + release)
                next unless group

                more.call([settled | first.sounding, freed | bit], sum + weigh + KEY_LOOK + release + events.call(first, settled & ~bit))
              end
            end
            after
          end

          # Whether an effect of +song+ plays on more than one voice, so the program finds the voices
          # it holds at a cut one by one (Runtime::SoundProgram's player_effect_lone_voices): a square
          # past the second counts, as the program names it by its part.
          def several_voices?(song) = own_voices(song).size > 1 || IR::Tunes.parts_on(song, :square) > 2

          # The voices the first step of an effect of +song+ plays on, a bit each.
          def first_step_voices(song) = steps_of(song).find(&:first).voices

          # Whether the first steps of effects of +songs+ play on different voices, as the program
          # finds them (Runtime::SoundProgram.free_voices_by_word): it names a square past the second
          # by its part, which this sum leaves out (#voice_of), so an effect with one counts as
          # differing.
          def first_voices_differ?(songs)
            songs.map { |song| first_step_voices(song) }.uniq.size > 1 || songs.any? { |song| IR::Tunes.parts_on(song, :square) > 2 }
          end

          # Whether every effect of a group (+numbered+, [EffectPlan::Effect, its number in rank
          # order] pairs, +effect_songs+ their songs by number) plays its first step on all the voices
          # it plays on, and on the same ones as every other of a group in its word of eight, so the
          # program reads those voices from a table rather than gathering them as it decides
          # (Runtime::SoundProgram.grouped_voices_alike?).
          def grouped_voices_alike?(numbered, effect_songs)
            numbered.select { |effect, _| effect.group.positive? }.group_by { |_, number| number / 8 }.values.all? do |members|
              songs = members.map { |_, number| effect_songs[number] }
              !first_voices_differ?(songs) && songs.all? { |song| first_step_voices(song) == voice_bits([song]) }
            end
          end

          def each_bit(bits) = (0...4).each { |voice| yield 1 << voice if bits[voice] == 1 }

          # The voices +songs+ play on, a bit each.
          def voice_bits(songs) = songs.flat_map { |song| own_voices(song) }.uniq.sum { |voice| 1 << voice }

          # Whether every mark of an effect of +song+ opens every voice the game plays on (+played+,
          # a bit each), so the voices' work never passes it over: a voice unsettled is then always
          # one it can change. That holds where the game plays on one voice and each of the effect's
          # steps plays on it, as its asks and later steps open their step's voices, its end the
          # voices it holds (it is marked only where it holds one), and a cut its own voices.
          def opens_every_voice?(song, played)
            played.digits(2).sum == 1 && steps_of(song).all? { |step| step.voices == played }
          end

          # A step of an effect (CompactSongs, "Scripts"): the voice of each of its events (nil for
          # one the walk cannot place), the voices they play on and those its notes play on, a bit
          # each, and whether it is the first.
          Step = Data.define(:events, :voices, :sounding, :first)

          # Each different step of +song+'s script: the events on its first frame and on each later
          # frame before its end (CompactSongs#effect_script).
          def steps_of(song)
            due = Hash.new { |frames, frame| frames[frame] = [] }
            song.voices.each do |part|
              voice = voice_of(song, part)
              part.events.each do |event|
                next unless event.first.zero? || event.first < song.total_frames

                sounds = event[1].to_i.positive? && !(voice && CompactSongs.note_unsounding?(part, event))
                due[event.first] << [voice, sounds || (voice && song.keeps_voices)]
              end
            end
            bits = ->(events) { events.filter_map(&:first).uniq.sum { |voice| 1 << voice } }
            ([0] + due.keys).uniq.sort.map do |frame|
              events = due[frame]
              Step.new(events: events.map(&:first), voices: bits.call(events), sounding: bits.call(events.select(&:last)), first: frame.zero?)
            end.uniq
          end

          # The voice +part+ of +song+ plays on (Reference::Player#console_channel): its squares the
          # first two, the wave voice and the noise voice; nil for a square past the second, or a
          # part that plays a recording, which takes a place rather than a voice of its own
          # ("Recorded parts", above).
          def voice_of(song, part)
            case IR::Tunes.part_kind(part)
            when :wave then 2
            when :noise then 3
            when :square
              square = song.voices.select { |other| IR::Tunes.part_kind(other) == :square }.index { |other| other.equal?(part) }
              square < 2 ? square : nil
            end
          end

          # A wake that switches songs (Runtime::SoundProgram's frame_switch, a game's first song
          # included) lets the one before go and copies the new one's opening in before the voices'
          # work, so it is part of the key-on's wait wherever the game has a song to switch to.
          # +song_parts+ is the most voice parts a song has (nil in a game with no song), and +steps+
          # whether any note wobbles, steps its shape or slides, which the switch stops on every voice,
          # looking for the slide's voice too where a note slides (+slides+), and letting its swell go
          # where a note is held swelling under the music volume (+swells+).
          def switch_cycles(song_parts, levels, steps, slides, swells)
            return 0 unless song_parts

            parts = song_parts * (KEY_SWITCH_PART + (levels ? KEY_SWITCH_LEVEL : 0))
            KEY_SWITCH + parts + (steps ? KEY_SWITCH_STEPS : 0) + (slides ? KEY_SWITCH_SLIDE : 0) + (swells ? KEY_SWITCH_SWELL : 0)
          end

          # The voices +song+'s parts play on, by number (Reference::Player#console_channel): its
          # squares the first two, the wave voice and the noise voice.
          def own_voices(song)
            kinds = song.voices.map { |part| IR::Tunes.part_kind(part) }
            (0...[kinds.count(:square), 2].min).to_a + (kinds.include?(:wave) ? [2] : []) + (kinds.include?(:noise) ? [3] : [])
          end

          # How many of the chip's voices +songs+ play on: a square for each square part of the song
          # with the most, the wave voice and the noise voice where any part plays them
          # (Reference::Player#console_channel).
          def voices_played(songs)
            kinds = songs.map { |song| song.voices.map { |part| IR::Tunes.part_kind(part) } }
            squares = kinds.map { |parts| parts.count(:square) }.max || 0
            [squares, 2].min + (kinds.flatten.include?(:wave) ? 1 : 0) + (kinds.flatten.include?(:noise) ? 1 : 0)
          end

          # What looking at a note's envelope adds to the voices written (KEY_WRITE_FADE): a swell on
          # each square voice +songs+ play on, from its side where the notes pan (+sides+), and the look on
          # the wave voice.
          def fade_write_cycles(songs, sides: false)
            kinds = songs.flat_map { |song| song.voices.map { |part| IR::Tunes.part_kind(part) } }
            (square_parts(songs) * (KEY_WRITE_FADE + (sides ? KEY_WRITE_FADE_SIDES : 0))) + (kinds.include?(:wave) ? KEY_WRITE_FADE_LOOKED : 0)
          end

          # How many of the console's voice parts of +song+ a wake can both play and read
          # ("A song's parts read ahead"): after a part's last tick comes the one it goes back to.
          def parts_with_neighbouring_notes(song)
            once = IR::Tunes.plays_once?(song)
            song.voices.count do |part|
              next false if IR::Tunes.part_kind(part) == :recorded
              next true if part.from_file

              turn = part.own_loop
              last = turn ? turn.end_frame : song.total_frames
              back = turn ? turn.from_frame : (IR::Tunes.loop_frame(song) unless once)
              ticks = part.events.map(&:first).to_set
              ticks.any? { |tick| ticks.include?(tick + 1 == last && back ? back : tick + 1) }
            end
          end

          # The most square voices one of +songs+ plays on.
          def square_parts(songs) = [songs.map { |song| IR::Tunes.parts_on(song, :square) }.max || 0, 2].min

          # Whether an effect of +song+ has its next step or its end on its second frame, so its start
          # marks it due for the next wake (SoundProgram's effect_start, effect_due): there is
          # nothing to count off.
          def due_after_start?(song)
            later = song.voices.flat_map { |part| part.events.map(&:first) }.select { |frame| frame.positive? && frame < song.total_frames }
            ([song.total_frames] + later).min <= 1
          end

          # The most events +song+ has on one frame.
          def most_events(song) = song.voices.flat_map { |part| part.events.map(&:first) }.tally.values.max || 0

          def stepping_event?(part, event) = !IR::Tunes.said_vibrato(part, event).nil? || IR::Tunes.said_duty(part, event)&.steps?

          # The effects of +effect_songs+ with a rest on a voice. A recorded part's rest gives a place back in the lanes' frame, and the
          # walk logs it as a recorded event (#lane_walked_cycles), so it is none of the rests a voice is given back for.
          def resting(effect_songs)
            effect_songs.select do |song|
              song.voices.any? { |part| IR::Tunes.part_kind(part) != :recorded && part.events.any? { |event| !event[1].to_i.positive? } }
            end
          end

          # The most effects the voices' work looks at ("What the voices' work can cost").
          def looks_at_most(effect_songs, effect_voices) = [effect_songs.size, (2 * effect_voices) + resting(effect_songs).size].min

          # ### The asks and the walk together
          #
          # The walk after the voices are written takes every effect at the dearest it can be at
          # this wake: started, at a later step, its frames counted down to its next step or its
          # end (marked due), or at its end. An effect of no group starts only where it was asked at
          # the mark, and its word of asks was then decided, which the key-on's sum counts (#key_on).
          # So the wake's sum couples the two for each word of such effects (#free_word_cycles): one
          # asked costs its word's deciding once and its start, one not asked its dearest other
          # frame, and never both. A group's ask is decided even where it is refused, so a group is
          # counted at its dearest either way, its deciding with the key-on.
          #
          # Besides: the events of a step the voices' work looked at, as ones that lose their
          # voices (the walk passes every other step's events whole, SoundProgram's effect_keyed);
          # an effect's note or rest heard once a voice effects play on, and once more for each
          # effect with a rest, which gives its voice back (a voice only the song plays on is heard
          # by its part, SONG_PART). A step the voices' work looked at plays its events through
          # SoundProgram's effect_step, dearer than a step read past whole (STEP). That work is
          # counted with HEARD, measured with it: the voices' work looks at a step only where a
          # voice it can change is unsettled and not held above it, so the walk hears a note or a
          # rest of every step looked at, and no more steps are looked at than notes are heard.
          # And a voice let go of, and found held as its holder's end is
          # marked due, once a voice effects play on, as only an effect lets one go (SoundProgram's
          # effect_finish), its steps stopped where +steps+. +effects+ are [EffectPlan::Effect, its
          # song] pairs in rank order, and +free_decides+ each word of effects of no group's
          # deciding (#free_word_decide_cycles).
          def walk_cycles(numbered, effect_count, effect_songs, effect_voices, free_decides, steps:)
            working = numbered.map { |_, number| effect_songs.fetch(number) }
            stepped = working.map { |song| most_events(song) * (EVENT + @event_shared) }.max(looks_at_most(working, effect_voices)).sum
            free, grouped = numbered.partition { |effect, _| effect.group.zero? }
            # Every effect, and more where an ask of no group can be being reached (SoundProgram's
            # FREE_ASKS): each effect tests for its ask, and each word's first takes the word's asks.
            asks = free.empty? ? 0 : (effect_count * WALK_ASKS) + (((effect_count + 7) / 8) * WALK_WORD)
            walked = (effect_count * WALK) + asks +
                     free.group_by { |_, number| number / 8 }.sum { |word, members| free_word_cycles(members.map { |_, number| effect_songs.fetch(number) }, free_decides.fetch(word)) } +
                     grouped.group_by { |effect, _| effect.group }.values
                            .sum { |members| members.map { |_, number| song = effect_songs.fetch(number); [START + due_start_cycles(song) + ENDED, later_cycles(song)].max }.max }
            walked + stepped + ((effect_voices + resting(working).size) * HEARD) + (effect_voices * (RELEASE + (steps ? RELEASE_STEPS : 0) + DUE_HELD))
          end

          # Sets of effects this many or fewer are each summed, and the dearest taken (#dearest_free_numbers).
          SETS_SUMMED_AT_MOST = 3000

          # The numbers, in rank order, of the effects of no group a wake can have running when the game caps them at +at_once+
          # (nil for no cap, and nil back): the +at_once+ whose sum is the largest. The block gives the whole sum with the numbers
          # it is passed running, which holds their voices, words, parts and notes as the sum counts them, not only each one's own
          # frames. Where the sets are few every one is summed and the dearest taken. Otherwise each effect is summed alone into
          # +single_wakes+, the dearest ones taken, and the wake made at least what none running costs plus their largest additions
          # (see #initialize), since the parts effects share (a word, a voice) are counted once however many of them use them.
          def dearest_free_numbers(numbered, at_once, single_wakes)
            return nil if at_once.nil?

            free = numbered.select { |effect, _| effect.group.zero? }.map(&:last)
            return nil if free.size <= at_once

            if free.combination(at_once).size <= SETS_SUMMED_AT_MOST
              free.combination(at_once).max_by { |numbers| yield(numbers) }.to_set
            else
              free.each { |number| single_wakes[number] = yield([number]) }
              free.max_by(at_once) { |number| single_wakes.fetch(number) }.to_set
            end
          end

          # What a driver that caps the effects of no group running at once adds to deciding the asks (SoundProgram.emit_effects_capped):
          # the held asks listed with the new ones in word order, the room counted from every effect's state, and each word's effects
          # weighed against it, at the dearest every word decided with each effect of no group in it asked and passed over.
          def capped_decide_cycles(words, effects, grouped)
            asked = effects.count { |effect| effect.group.zero? }
            CAP_MERGE + (words * (CAP_MERGE_WORD + CAP_WORD)) + CAP_COUNT + (effects.size * (CAP_COUNT_EFFECT + (grouped ? CAP_COUNT_GROUPED : 0))) +
              (asked * CAP_ASKED)
          end

          # A word of effects of no group in the walk, +songs+ its effects', +decide+ its asks'
          # deciding: none asked, each at its dearest other frame; or some asked, the word decided
          # and each at the dearer of its start and its other frames, one at least started.
          def free_word_cycles(songs, decide)
            frames = songs.map { |song| [START_FREE + due_start_cycles(song) + lane_started_cycles(song), later_free_cycles(song)] }
            dearest = frames.sum(&:max)
            [frames.sum(&:last), decide + dearest - frames.map { |start, other| [start, other].max - start }.min].max
          end

          # Each word holding effects of no group, by number, to its deciding at the mark where one
          # of them is asked: the word taken in (where no effect of a group shares it, whose ask the
          # key-on's sum counts it for too), and the voices their first steps play on. +numbered+ is
          # [EffectPlan::Effect, its number in rank order] pairs, +effect_songs+ their songs.
          def free_word_decide_cycles(numbered, effect_songs)
            numbered.group_by { |_, number| number / 8 }.filter_map do |word, members|
              free = members.select { |effect, _| effect.group.zero? }
              next if free.empty?

              taken = free.size == members.size ? KEY_DECIDE_WORD : 0
              mixed = first_voices_differ?(free.map { |_, number| effect_songs[number] }) ? KEY_FREE_WORD_MIXED : 0
              [word, taken + KEY_FREE_WORD + mixed]
            end.to_h
          end

          # What an effect of +song+ adds to its start where its next step or its end is on its
          # second frame, so the start marks it due at once (DUE covers the marking).
          def due_start_cycles(song) = due_after_start?(song) ? DUE : 0

          # The dearest an effect of +song+ can be at a wake it was not asked: a later step (and
          # marked due at once where the step after is on the next frame), its frames counted down
          # to its next step or its end (marked due), or its end.
          def later_cycles(song)
            later = steps_of(song).any? { |step| !step.first } ? STEP + (later_step_due?(song) ? DUE : 0) : 0
            [later, counts_down?(song) ? DUE : 0, ENDED].max
          end

          # ...as #later_cycles, for an effect of no group in a game whose effects have recorded parts, whose log entries go with each
          # frame: a later step's, its end's, and none with a count down.
          def later_free_cycles(song)
            later = steps_of(song).any? { |step| !step.first } ? STEP + (later_step_due?(song) ? DUE : 0) + lane_later_cycles(song) : 0
            [later, counts_down?(song) ? DUE : 0, ENDED + lane_ended_cycles(song)].max
          end

          # The frame of each of +song+'s steps, its first and each later, with the frame of what
          # comes after it, the next step or its end (CompactSongs#effect_script).
          def step_frames(song)
            frames = ([0] + song.voices.flat_map { |part| part.events.map(&:first) }.select { |frame| frame < song.total_frames }).uniq.sort
            frames.zip(frames.drop(1) + [[song.total_frames, 1].max])
          end

          # Whether a later step of +song+ has its next step or its end on the frame after it.
          def later_step_due?(song) = step_frames(song).drop(1).any? { |frame, after| after - frame <= 1 }

          # Whether an effect of +song+ has frames to count down after a step, before its next or its
          # end, which mark it due as they run out.
          def counts_down?(song) = step_frames(song).any? { |frame, after| after - frame > 1 }
        end
      end
    end
  end
end
