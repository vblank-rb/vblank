# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class SNES
        module Runtime
          # The sound program: the songs walked on the sound unit's own processor, as the console's own
          # games did it. Their drivers ran on the SPC700 and heard the game only through the four
          # mailboxes (the SNESdev wiki, "Audio drivers"; fullsnes, "SNES APU Main CPU Communication
          # Port"). For a game that plays on it (Lowering::Sound.sound_program?), the console's
          # processor keeps only what the pass asked for, and the songs (CompactSongs) are in the
          # sound unit's memory beside the recordings.
          #
          # ### The frame mark
          #
          # The interpreter's player moves on once at every vertical blank (Reference::Player#blank_wake),
          # and picks up what the pass that ended there asked for. So the pass's requests are kept here
          # (WANTED, STOPS) and copied, as the pass ends and before it waits, into the one word the
          # blank's interrupt sends (PUBLISHED): the song asked for in its low byte, and in its high byte
          # a count of the passes that stopped the music. The interrupt then sends it to the sound unit
          # as a command of its own (FRAME_MARK), the requests first and then the mark itself, which the
          # program answers at once and then wakes on: it starts or stops the song as asked, and walks
          # every part a frame (#emit_player). A pass that takes several frames sends the same word at
          # each blank inside it, so the song plays on through the pass, a note at its own frame.
          #
          # The high byte holds two counts and a bit: in its low four bits the passes that stopped the
          # music, in the next three the passes that held or let go of it (`hold_music`), and in its top
          # bit whether the last of those held it. The program acts on a count that has moved since the
          # mark before, so a word sent again at each blank of a long pass changes nothing more. A count
          # moves by one a pass, and a mark comes at every blank, so it never laps itself between two.
          #
          # ### The blank counter
          #
          # In a game whose program wakes on its own timer (TimerClock) the blank does not wake the program:
          # the timer does. All the blank has to tell it is that the blank has passed, so a wake that falls near
          # it knows whether the pass's requests are there yet. That is one store of a counter to mailbox 0 at
          # each blank, with no wait for an answer. The program compares it with the last it saw, so a read it
          # misses only delays the news and never loses it.
          #
          # The four mailboxes carry four bytes each way, and each side reads the last byte the other wrote
          # (fullsnes, "SNES APU Main CPU Communication Port"; the SNESdev wiki, "Audio drivers"). A turn (the
          # asks, the published word, a row's song, a command of the game's) needs all four: mailboxes 1 to 3 hold
          # what it says, and mailbox 0 its number, which the program echoes once it has read them. So the counter
          # cannot have a mailbox of its own, and shares mailbox 0 with the turn's number, a nibble each:
          #
          #     mailbox 0 = blank counter (high nibble) | turn number (low nibble)
          #
          # A blank stores the counter plus one, and leaves mailboxes 1 to 3 alone, so it never spoils a turn the
          # program has not read yet. A turn steps the number and leaves the counter as it is (#emit_turn_sent).
          #
          # A blank that sends turns moves the counter in the write of its first turn's number
          # (#emit_mark_queued): one byte of one port, so the program sees the blank and that turn
          # together or neither. The turn's command and word are in mailboxes 1 to 3 before that
          # write. After a turn the program looks a few times for the next before it goes back to
          # its wait (#emit_turn_taken), and a tick it finds meanwhile has its wake after the turns.
          # So a timer wake hears a blank's requests whole, or comes before them.
          #
          # ### A blank's turns, the first now
          #
          # A turn waits for the sound unit to answer the one before, and the unit answers only
          # between wakes, so a second turn sent inside the blank can hold the blank's interrupt for
          # most of a wake: the lines the pass's copies to video memory need. So a blank that comes
          # while the game waits to show its pass (SPLIT_BLANK) sends the first turn only and leaves
          # the rest (REST_DUE). They go once the copies are made, or, where the copies take several
          # blanks, at the first wait for the next one (rt_spc_rest). A turn with more behind it
          # carries TURN_MORE in its command, and the program that takes it looks at mailbox 0 until
          # the next is there (#emit_turn_taken), its timer read at each look, so a wake whose tick
          # falls meanwhile comes after the last turn and hears them all.
          #
          # The program reads its timer and then mailbox 0, so a wake whose tick fell between the
          # two hears a turn stored in that gap. The turn came after the blank, as the interpreter
          # has it, because the time from a blank to the first turn's write (the interrupt's arrival
          # and its work) is longer than those few instructions. What it cannot do is hear a request
          # before the turn is stored: a tick between the blank and that write leaves the request to
          # the next wake. The program tells which of the two nibbles moved: the counter's, a blank
          # passed; the number's, a turn is there; both come in the one byte where a turn and a
          # blank came together. A blank does not wait for an answer, so only a turn waits (for the
          # number's nibble alone, #emit_turn_answered).
          #
          # ### The ring of turns
          #
          # What a pass asks (its sound effects, its song and stops, the music volume) is a few turns, and they
          # leave at the blank, whatever the pass is doing. The pass never holds the mailboxes to make them:
          # rt_spc_publish writes each turn into a ring (ASK_RING) and moves its tail with one store, the last
          # thing it does, and the blank's interrupt sends every turn from the head up to the tail, one turn
          # after the sound unit answers the one before (#emit_ring_sent). A turn the pass has not finished is
          # not there for the interrupt to see, and a turn that is there is whole: the interrupt can fall
          # between any two instructions of the pass and finds one or the other. A blank that falls before the
          # tail moves sends the turns of the pass before, and so no turn is ever left owed across a blank by
          # the pass. Only a command of the game's (below), or the row interrupt where a game has rows
          # (SoundRows), still holds the mailboxes, and a turn the sound unit does not answer in time stays at
          # the head for the next blank.
          #
          # The game's own commands (a DSP write, Sound's rt_sound_write) use the same mailboxes, so the
          # interrupt must never write into them while one is being set out. A write marks itself BUSY;
          # an interrupt that finds it so leaves its mark OWED, and the write sends it as it finishes.
          #
          # ### A request at its call
          #
          # The console's drivers put a request in the port as the game asked for it, and the sound
          # unit read it when its program came round, to start it on its next tick (fullsnes, "SNES
          # APU Main CPU Communication Port"). A request with `now: true`, on a driver's
          # timer, is that: the pass's requests so far are published and sent from where the game
          # asks (rt_spc_send_now), with the music volume of that moment, and the next timer wake
          # hears them. The console waits there only for the sound unit to read the turn before, and
          # a turn it does not read in time stays in the ring for the next blank.
          #
          # ### The game's own sounds
          #
          # A `beep`, a `noise`, a `wave` and a `stop_wave` are asked for in a game whose program
          # wakes on its timer, and made where the interpreter makes them: at the blank that ends
          # the pass, before the wake after it (Reference::SoundProgram#play_own_sound_before). At
          # the call the console only lists the sound (rt_spc_own_sound). As the pass ends it writes
          # each into the sound log, so the log's count of marks is the pass's end, and puts a turn
          # for it in the ring (rt_spc_pass_log). The program makes a turn's sound as it takes it:
          # each sound is a routine of its own writing its S-DSP registers (DSPWrites), reached
          # through a table by its number. The game's own sound claims no voice and has no rank, so
          # a song's or an effect's next note there writes over it, as in the interpreter.
          #
          # The own sounds' turns are the last of a pass's, and a turn is answered once its sound is
          # made. The voices they start are keyed on together, by the last turn of the blank before
          # it is answered (own_sound_keys): the S-DSP reads its key-on register once every other
          # sample, so a second write sooner than that replaces the first, and one write for them
          # all needs no wait between them (fullsnes, "KON"). The timer is read between a sound's
          # writes, so a tick that falls while it is made is found then (emit_tick_held).
          #
          # Every sound a pass asks is logged, but the sound unit is sent only the last of each that
          # writes its voice in one way (DSPWrites::OWN_SOUND_WRITE_SETS), in the order asked: a
          # later sound writes every register an earlier one of its way wrote, so the registers end
          # as they would with all of them made.
          #
          # ### The music volume
          #
          # In a game that sets it (SNES::Music.follows_level?), the level the pass left goes with the
          # mark (PUBLISHED_LEVEL), the command LEVEL_MARK with the level in its low five bits, and the
          # program plays the music at it as the interpreter does (Reference::Player#apply_music_volume,
          # #record_note_volume): each note and rest at its written volume times the level over
          # FULL_LEVEL, and at a new level every note held on a square or the wave voice again, in the
          # parts' order (every part's first time round starts with an event at its song's first frame,
          # a rest if nothing else, IR::Tunes.loop_passes, so that is the order they first held a note
          # in). A square note's level is in its volume registers; the wave
          # voice's is in its waveform, so a new level changes its source to the waveform recorded at
          # that loudness. Each part's loudness table (CompactSongs) says what a volume writes. A drum
          # hit takes the level as it is struck and rings out by itself, so a new level leaves it. A song's
          # recorded parts take the level too, in their own way (### Recorded parts, below).
          #
          # ### Sound effects
          #
          # The interpreter decides each effect as it is asked for, against the state the last wake
          # left (Reference::Player#request_effect): an effect of no group is asked, however often, and
          # one of a group is refused below its group's pending one's priority and otherwise cuts that
          # one off and is pending in its place. The console keeps what decides that in a bit an
          # effect (PASS_BITS): asked. An effect of a group asked and then followed in the pass by
          # another of the group at least as high is chained, its bit cleared. So a group's asks in a
          # pass are a chain, each at least as high as the one before, ending in the one asked, whose
          # bit alone is sent: those before it never sounded, and nothing on the sound unit needs
          # them. That holds a pass of any number of asks in a bit an effect, and the console needs
          # nothing of what is sounding to keep it.
          #
          # The pass's end publishes the bits beside the word (PASS_PUBLISHED). The blank's interrupt
          # sends each word of them that holds any, sixteen effects' bits, in one turn of the
          # mailboxes (EFFECT_BITS) before the mark, and clears it, so the marks sent at the blanks
          # inside a long pass send none. The program takes each turn in and answers it at once, as
          # the console's own drivers did (fullsnes, "SNES APU Main CPU Communication Port": the main
          # processor writes its bytes and then a count, which the sound processor echoes once it has
          # read them), so the console waits only for that read and never for the deciding: a turn
          # for each sixteen effects asked, and the blank stays the picture's. A turn costs the sound
          # unit its read as well as the console its writes, and the key-on waits on every turn, so
          # each carries all the mailboxes hold: two bytes of asks beside the command. At the
          # mark the program decides what it took in (effects_decide), before anything else of the
          # wake: the pending one, if any, is the start of the chain the interpreter walked, so the
          # asks below its priority are the ones the interpreter refused.
          #
          # Nothing is lost: a turn the program has not answered in Sound::PATIENCE looks (it is
          # still in a wake that overran its frame) is left, with the mark, for the next blank, and
          # counted (MARKS_LATE), which fails a checked run. A game is on the program only where
          # every effect it has, asked in one pass, keeps the wake inside its frame (EffectWakeCost).
          #
          # The program keeps what each effect is doing in tables of its own, a byte or two an effect
          # (effect_states, effect_next, effect_left): whether it is asked for, sounding or cut off,
          # the next step of its script (CompactSongs, "Scripts"), and the frames before that step.
          # At each wake it walks them highest rank first (IR::Tunes.effects_by_rank), the song's frame
          # in its place among them (Reference::Player#blank_wake), and plays the step of each one due,
          # its events as the build worked them out. Every note, the song's and an effect's, takes
          # its voice first (player_claim, Reference::Player#claim_channel): a voice is held by a rank,
          # kept as its place among the game's ranks, and a note of a lower rank plays nothing, its part
          # moving on in time. An effect's end lets go of every voice it still holds, in the order the
          # voices were first taken, and the song's part there is heard again from its next note.
          #
          # ### Voices first
          #
          # The console's own sound drivers keyed their notes a voice at a time: the chip has eight
          # voices, and a driver's tick wrote what each sounds (the SNESdev wiki, "Audio drivers").
          # So the walk is not where a note is written. At the start of the walk (voice_writes_planned),
          # after the asks are decided, the program works out what each voice
          # does this wake, from what the wake before left (the effects marked due, the song's parts
          # whose wait has run out) and the effects just asked (their scripts' first steps, worked out
          # when the game was built), taking each in the walk's order until no voice can change any
          # more, and writes it: every note's registers and key-on, every key-off. Then the walk does
          # the rest, every wait counted, every effect's state, the log in rank order, and writes none
          # of it to the chip again. A key-on then waits on the asks and the voices, not on how many
          # effects the walk passes over. A game with no effects works its voices out the same way,
          # from its song's parts alone, so its notes key as soon.
          #
          # Each mark opens only the voices it can change (effect_open_voices): an ask its first
          # step's, a cut the voices the effect holds, a step due that step's (each step names its
          # voices, CompactSongs "Scripts"), an end the voices held. An effect is looked at only
          # where one of those is not yet held above its rank; any other is passed over in a few
          # instructions, and a word of eight at once. So a look keys a note, lets go of what its
          # effect holds or plays rests, and the looks are few whatever the effects asked
          # (EffectWakeCost, "What the voices' work can cost").
          #
          # ### What is logged, for a reader
          #
          # The program writes what it played into a ring of its own (LOG_AT), an entry of six bytes:
          # its count of wakes, two bytes, then what, its row, its level and whose it is (nought for
          # the song's, an effect's number in rank order and one for an effect's). The count is whole, not its
          # low byte, because a reader places an entry after a long silence by it, and a byte would wrap
          # in four seconds.
          #
          # What is a part's number for a note (NOTE_HIGH_ROW set for a row past 255), the part's number
          # and RESTED for a rest (for a recorded part, LANE_LOGGED and its lane's number in place of
          # the part's), the part's number and RELEVELED for a held note given a new music
          # volume (for a recorded part, LANE_LOGGED and its lane's number, and the loudness its part holds
          # at the level, its low byte in the row and its high byte in the level, after each of its entries
          # too), STARTED for a song started (the row is its number) and STOPPED for one silenced. A
          # note's or rest's level is its volume register's; in a game that sets the music volume, its
          # written volume in the high four bits and the volume heard in the low four, and a
          # RELEVELED entry's level is the volume heard. The
          # console's own sound log (Sound's rt_sound_log) keeps beside each entry how many marks had
          # gone (LOG_MARKS), so a
          # reader puts the two logs in the interpreter's order (HeadlessRun#merged_sound_entries).
          #
          # ### Why the log stays in the cartridge a player gets
          #
          # An entry costs a little over a hundred cycles of the sound unit, about three of them for
          # each effect voice, so leaving the log out of a player's cartridge would buy a good part
          # of an effect voice's turn. It is left in, because the checked run must measure the
          # program players get:
          #
          # * The log is the program's own account of what it decided, and the checked run holds it
          #   to the interpreter entry by entry (HeadlessRun#read_spc_entries). A cartridge built
          #   with no log has nothing for that run to hold, and a cartridge built with one for the
          #   run and without for players is two programs. Every write of an entry sits between the
          #   instructions that decide and key a note, so the two differ in how long each step
          #   takes and where each key-on falls in its wake.
          # * What the wake costs is the number the build checks a game against (EffectWakeCost),
          #   and it is measured on the cartridge the checked run plays. That is sound only if
          #   this is the cartridge a player gets. Pinned on a log-free build, it would hold the
          #   wakes of a program nobody ran under the interpreter's eye.
          # * The DSP's own writes are watched too (SoundStamps#key_ons), but they say that a voice
          #   was keyed, not which note, row, level or effect, and the checked run needs those.
          #
          # So the entries are kept and made no cheaper by a rewrite of how they are stored: the
          # stores of one entry are the six bytes the reader takes, and the pointer's step after
          # it is a few instructions already. The cost to cut is the voice's turn and note finish.
          module SoundProgram
            WANTED = "rt spc wanted"                   # The song the pass asked for, by its number; nought for none
            STOPS = "rt spc stops"                     # Stops asked for, counted
            STOPS_PUBLISHED = "rt spc stops published" # The stops counted as last published
            HELD_WANTED = "rt spc held wanted"         # $8000 where the last hold_music held the tune, else nought
            HOLDS = "rt spc holds"                     # Holds and lets go asked for, counted
            HOLDS_PUBLISHED = "rt spc holds published" # The holds counted as last published
            PUBLISHING = "rt spc publishing"           # A word rt_spc_publish works in
            CHANGED = "rt spc changed"                 # Nought until a song, stop or hold is asked; rt_spc_publish clears it
            PUBLISHED = "rt spc published"             # What the next blank's mark sends
            PUBLISHED_LEVEL = "rt spc published level" # The music volume the next mark sends, in a game that sets it
            MARKS = "rt spc marks"                     # Marks sent, counted
            BUSY = "rt spc busy"                       # 1 while a command of the game's is set out in the mailboxes
            OWED = "rt spc owed"                       # Blanks that came while BUSY, their marks not sent yet
            LOG_MARKS = "rt spc log marks"             # Marks sent as each sound log entry was written
            # In a game with sound effects ("Sound effects", above): the pass's asks as a bit an
            # effect, by its number in rank order, a word for each sixteen effects (the first eight in
            # the low byte); the same as the pass's end published them, for the next mark;
            # and each group's last effect asked and not refused this pass, by its number in the order
            # declared, doubled and two more (nought for none), a word each.
            PASS_BITS = "rt spc pass bits"
            PASS_PUBLISHED = "rt spc pass published"
            CHAIN_LAST = "rt spc chain last"
            # ...and the places in PASS_BITS of the words the pass has asked in, in bytes, each once
            # (PASS_LISTED, a word each, is set where it is listed, as a chained ask can leave its word empty
            # and be asked again), and their count in bytes; the groups (doubled) the pass gave a last ask, and their count; and the
            # places of the words PASS_PUBLISHED holds for the next mark, and their count.
            PASS_LISTED = "rt spc pass listed"
            TOUCHED = "rt spc touched"
            TOUCHED_COUNT = "rt spc touched count"
            GROUPS_TOUCHED = "rt spc groups touched"
            GROUPS_TOUCHED_COUNT = "rt spc groups touched count"
            SENT_PLACES = "rt spc sent places"
            SENT_COUNT = "rt spc sent count"

            # Reserved only in a game whose driver keeps the last request (Audio::SoundDriver's +keeps_last_request+):
            # the pass's last ask, its effect's number in the order declared, doubled and two more, nought for none.
            # A later ask in the pass takes the earlier one's bit out of its word (rt_spc_effect), so a pass
            # publishes one ask at most.
            LAST_ASK = "rt spc last ask"

            # Marks the sound unit did not answer in time for, each sent at a later blank, counted: none
            # in a game that keeps up, and a checked run fails on any (CheckedRun#late_marks_difference).
            MARKS_LATE = "rt spc marks late"

            # Reserved, and never read, in a game whose program wakes on the sound unit's timer (TimerClock): it
            # tells the runtime's side to wait longer for an answer (#patience).
            ON_TIMER = "rt spc on timer"

            # Reserved only in a game whose program wakes on its timer ("### The blank counter", above): nought, or
            # one while a word, level or ask has been published and not yet sent.
            WORD_DUE = "rt spc word due"

            # Reserved in the same games ("A blank's turns, the first now"): one while the pass's
            # copies are yet to be made, so a blank sends one turn, and one while it left others for
            # rt_spc_rest to send.
            SPLIT_BLANK = "rt spc split blank"
            REST_DUE = "rt spc rest due"

            # Reserved in the same games: the asks and words a pass published, as a ring of turns for the blank's
            # interrupt to send ("### The blank counter"). A turn is a command (what mailbox 1 holds) and a word (what
            # mailboxes 2 and 3 hold), in the two tables at the same place. The pass adds at the tail and moves it
            # with one store as the last thing it does; the interrupt takes from the head.
            ASK_RING_COMMANDS = "rt spc ask ring commands"
            ASK_RING_WORDS = "rt spc ask ring words"
            ASK_RING_HEAD = "rt spc ask ring head"
            ASK_RING_TAIL = "rt spc ask ring tail"

            # Reserved in a game whose program wakes on its timer: nought until the pass asks anything (a song, a
            # stop, a hold, an effect), so the pass's end tests one word to find it has nothing to publish. Set by
            # each asking routine; rt_spc_publish clears it.
            PENDING = "rt spc pending"

            # Reserved where an effect with no group is asked by one turn made ahead (#emit_effect_asked_staged):
            # where the next turn is added in ASK_RING, at or after the tail. The turns between the tail and this
            # are the pass's, not the blank's yet; rt_spc_publish moves the tail to here with one store, the last
            # thing it does. Where it is not reserved, the tail is the only place turns are added.
            ASK_RING_STAGED = "rt spc ask ring staged"

            # The game's own sounds the sound unit is to be sent as the pass ends ("### The game's
            # own sounds"): how many, and for each its number (the low byte) with the way it writes
            # its voice (the high byte).
            OWN_SOUND_COUNT = "rt spc own sound count"
            OWN_SOUNDS_ASKED = "rt spc own sounds asked"
            # ...and the sound log entry's number of every sound the pass asked, with how many: a
            # ring as long as the sound log itself, which holds no more of one pass.
            PASS_LOGGED = "rt spc pass logged"
            PASS_LOG_ENTRIES = "rt spc pass log entries"
            PASS_LOG_HOLD = "rt spc pass log hold"             # Set while the pass's end has entries yet to log
            PASS_LOG_FIRST = "rt spc pass log first"           # The log entry the pass's list starts at
            PASS_LOG_MARKS = "rt spc pass log marks"           # The marks sent as its turns went to the blank

            # The most of the game's own sounds one pass sends, one of each way: a turn of the
            # mailboxes each, within the blank.
            OWN_SOUNDS_MOST = DSPWrites::OWN_SOUND_WRITE_SETS.size

            # The turns of an empty loop the program waits after the key-on of the game's own
            # sounds, so that a wake's key-on does not replace it: two samples, 64 of the program's
            # cycles (fullsnes, "KON").
            KEY_ON_WAIT_TURNS = 12

            # The most writes of one of the game's own sounds between two reads of the timer: less
            # than the four samples a tick may be found late (CheckedRun::TICK_FOUND_LATE_SAMPLES).
            OWN_SOUND_WRITES_A_TIMER_READ = 4

            # The ticks found while turns were coming in, held for the wake after them, in the
            # program's direct page,
            TICK_HELD = 0x0C
            # ...whether the turn last taken had more behind it (TURN_MORE, "A blank's turns, the
            # first now"),
            TURN_MORE_HELD = 0x0E
            # ...and how many times it looks for the next turn before it goes on without one. A look
            # is some twenty of its cycles, and a console that answers to nothing sets out its next
            # turn within one or two.
            TURN_LOOKS = 2

            # Where the sound program keeps, in its direct page, the blank counter's last value it saw (its high
            # nibble), and how many blanks' work on the places is still to do (BLANK_OWED, "blank_mixed").
            BLANK_LAST = 0x0D
            BLANK_OWED = 0x0F

            # How many times the console reads mailbox 0 for the sound unit's answer to the command before. On the
            # blank clock the program is idle at each blank, so the answer is quick (Sound::PATIENCE). On the timer
            # it may be in a wake that began before the blank, and answers when that ends: a wake fits one tick
            # (Sound::TIMER_PATIENCE), as long as it takes.
            def self.patience(memory) = memory.reserved?(ON_TIMER) ? Sound::TIMER_PATIENCE : Sound::PATIENCE

            # Whether a game's blank only counts ("### The blank counter"): the program wakes on its timer.
            def self.counts_blanks?(memory) = memory.reserved?(ON_TIMER)

            # Whether an effect with no group is asked by a turn made ahead (ASK_RING_STAGED): in a
            # game whose program wakes on its timer and whose driver does not keep the last request,
            # which weighs one ask against the next at the program's wake instead. The turns of the
            # game's own sounds are made ahead on such a driver too, so the ring's staged place
            # alone does not say this.
            def self.stages_asks?(memory) = memory.reserved?(ASK_RING_STAGED) && !memory.reserved?(LAST_ASK)

            # The same, asked of the +program+, for the lowering that picks the routine an ask calls.
            def self.stages_asks_in?(program) = !timer_clock(program).nil? && !IR::Tunes.keeps_last_request?(program)

            # A 8 bits wide: mailbox 0 read, and the flags left so that the zero flag says the program has answered
            # the last turn sent. With the blank counter, only the turn's nibble is compared, since the counter's
            # changes with no answer to wait for.
            def self.emit_turn_answered(asm, memory)
              asm.lda(asm.abs(Console::SNESHardware::APUIO0))
              if counts_blanks?(memory)
                asm.eor(asm.abs(memory[Sound::SENT]))
                asm.and_a(0x0F)
              else
                asm.cmp(asm.abs(memory[Sound::SENT]))
              end
            end

            # A 8 bits wide: the next turn's number stored in SENT and in mailbox 0, the other mailboxes already
            # written. With the blank counter, the number's nibble goes round without carrying into the counter's.
            # +named+ starts the label that code needs.
            def self.emit_turn_sent(asm, memory, named)
              sent = asm.abs(memory[Sound::SENT])
              asm.lda(sent)
              asm.inc
              asm.sta(sent)
              if counts_blanks?(memory)
                asm.and_a(0x0F)
                asm.bne("#{named}_kept")
                asm.lda(sent)
                asm.sec
                asm.sbc(0x10)
                asm.sta(sent)
                asm.label("#{named}_kept")
                asm.lda(sent)
              end
              asm.sta(asm.abs(Console::SNESHardware::APUIO0))
            end

            # The command a word of PASS_PUBLISHED is sent as, in one turn of the mailboxes: the word's
            # place among them in its low five bits, its low byte in mailbox 2 and its high byte in
            # mailbox 3. Its bit 5 is set in no other command (Sound's are below 16, and LEVEL_MARK
            # holds the level in its low five bits), so the program finds it with one test.
            EFFECT_BITS = 0x20
            EFFECT_BITS_BIT = 5
            EFFECT_BITS_PLACE = 0x1F

            # The command a song asked at a screen row is sent as (Runtime::SoundRows): the song's number in mailbox 2.
            # Bit 6 is set in no other command, as bit 5 is not set in any other.
            ROW_SONG = 0x40
            ROW_SONG_BIT = 6
            # The bit of a ring turn's command that says another turn of the same blank follows it.
            # No command of the ring has it otherwise (a mark is 15 or 0x80 up to 0x9F, an ask 0x20
            # up to 0x3F); a song at a row is exactly ROW_SONG, which no ring turn is.
            TURN_MORE = 0x40
            FREE_VOICES_MIXED = 0x80 # In player_word_free_voices, a word whose effects of no group play first on different voices

            # The command the blank's mark is, beside Sound's; in a game that sets the music volume,
            # LEVEL_MARK with the level in its low five bits.
            FRAME_MARK = 15
            # The turn after a send at a call: the program decides the grouped effects it holds
            # (#emit_groups_closed).
            GROUPS_CLOSED = 0x10
            # The turn that makes one of the game's own sounds, mailbox 2 its number ("### The
            # game's own sounds").
            OWN_SOUND = 0x11
            # The turns that start and free a recording of the game's own ("### The game's own
            # recordings"), mailbox 2 the play's row, or the recording's number and one (nought for
            # all).
            PLAY_RECORDING = 0x12
            STOP_RECORDING = 0x13
            LEVEL_MARK = 0x80
            LEVEL_BITS = 0x1F

            # The published word's high byte (the frame mark, above): the passes that stopped the music,
            # the passes that held or let go of it, and whether the last held it.
            STOPS_FIELD = 0x0F00
            HOLDS_FIELD = 0x7000
            HELD_BIT = 0x8000

            # The program's place in its direct page, after Sound's.
            PLAYING = 0x10
            STOPS_SEEN = 0x11
            ASKED_SONG = 0x12
            ASKED_STOPS = 0x13
            WAKES = 0x14
            WAKES_DONE = 0x16
            LOGGED = 0x18
            PART_COUNT = 0x1A
            PART = 0x1B
            WORK = 0x1C
            READ_AT = 0x1E
            ROW = 0x20
            LOG_ROW = 0x23
            LOG_LEVEL = 0x24
            SCRIPT_READ = 0x25 # Where an effect's step is read next, as an index from SCRIPT_AT
            LOG_PLACE = 0x26
            BITS = 0x28
            SONG_VOICES = 0x29 # The voices the song playing's parts play on, a bit each
            HELD = 0x2A        # Nought, or HELD_BIT's high byte where the song is held
            HOLDS_SEEN = 0x2B  # The holds field of the last mark acted on
            # The song a switch stopped, nought for none, kept until its log entry is written after
            # the voices (frame_switch_logged): the mark's stops byte, read by then.
            STOPPED_SONG = ASKED_STOPS
            # In a game that sets the music volume ("The music volume", below): where the loudness
            # table of the part being played is, the level its notes sounding were set at (its
            # FULL_LEVEL bit turned over, so nought is full), the level the last mark asked for, and
            # what a note writes to its volume registers and its source.
            LOUDNESS_AT = 0x2C
            LEVEL_NOW = 0x2E
            ASKED_LEVEL = 0x2F
            VOLUME_NOW = 0x30
            SOURCE_NOW = 0x31
            # In a game whose square, wave or noise notes pan (CompactSongs, "Sides and volumes of
            # the console's voices"): the side of the note being written, as Audio::Pan keeps it in
            # bits. A game that sets the music volume has VOLUME_NOW in use, so its side has a byte
            # of its own (#side_now).
            SIDE_NOW = VOLUME_NOW
            SIDE_NOW_AT_LEVELS = 0x22

            # Where the side of the note being written is, in a game that sets the music volume
            # (+levels+) or not.
            def self.side_now(levels) = levels ? SIDE_NOW_AT_LEVELS : SIDE_NOW
            SCRIPT_AT = 0x32 # The step of the effect being played (CompactSongs, "Scripts")
            # Each part's place: where its stream reads next, the frames before its next event, its
            # volume register's level, its voice, whether it has stopped, and a noise part's ADSR2;
            # in a game that sets the music volume, the written volume of the note it holds (nought
            # for a rest or none), the volume its wave or noise notes are written at, and where its
            # loudness table is.
            PARTS = 0x34
            PART_BYTES = 12
            STREAM = 0
            LEFT = 2
            LEVEL = 4
            VOICE = 5
            STOPPED_PART = 6
            ENVELOPE_SET = 7
            WRITTEN = 8
            OWN_VOLUME = 9
            LOUDNESS_TABLE = 10

            # In a game with sound effects ("Sound effects", above): the song's rank place, the rank
            # place of whoever holds each of the four voices (nought for nobody), the voices sound
            # effects hold, a bit each, and the voices in the order anybody first took them (which is
            # the order an effect's end gives them back in); in a game that sets the music volume, the
            # voices whose song notes a new level reaches, in the order they were first held, and which
            # song part is on each voice.
            TUNE_PLACE = 0x64
            HOLDERS = 0x65
            EFFECT_VOICES = 0x69
            CLAIM_ORDER = 0x6A
            CLAIM_COUNT = 0x6E
            HELD_ORDER = 0x6F
            HELD_LANE = 0x80 # In the held order, a song's lane, its number in the low bits (relevel_lanes)
            HELD_COUNT = 0x73
            PART_OF_VOICE = 0x74
            # ...and while a wake walks them: whether the song's frame has been played, the effect
            # being walked (its number in rank order), the rank place its notes take voices at,
            # whether an effect's parts are walked, whether the event sounds, the events of its step
            # left to play, a count the walks keep (the held notes', the voices'), the voice taken, and
            # who the log's entries are of (nought for the song, an effect's number in rank order and
            # one).
            SONG_DONE = 0x78
            EFFECT = 0x79
            RANK = 0x7A
            EFFECT_WALK = 0x7B
            SOUNDS = 0x7C
            # Wakes that ended after the next blank's first word to the sound unit had come, so each
            # took more than its frame, counted in two bytes (emit_wake_end).
            WAKES_LATE = 0x7D
            # In a game with sound effects that sets the music volume: where in the level table
            # (player_levels) the row for the level the wake plays at starts, set as the voices' work
            # begins.
            LEVEL_ROW = 0x7F
            EVENTS_LEFT = 0x81
            ORDER_AT = 0x82
            CLAIM_VOICE = 0x83
            LOG_WHO = 0x84
            # ...and deciding one asked for: its group, its priority's place, and its number.
            ASK_GROUP = 0x85
            ASK_PRIORITY = 0x86
            ASK_EFFECT = 0x87
            # The part an effect's event plays as, laid out as a song part's first EFFECT_PART_BYTES (its
            # level, its voice and its noise fade); then the effect of each group asked for last and
            # not refused, its number in rank order and one.
            EFFECT_WORK = 0x88
            SONG_PARTS = 4
            EFFECT_PART_BYTES = 8
            # ...and while a wake keys its voices ("Voices first", above), a byte a voice: who holds
            # each as the wake has gone so far, what it does at the end (VOICE_NOTE, VOICE_OFF or
            # nought for nothing), whose event that is (a song part's place, or nought for an
            # effect's), and its row (a song note's) or the place of its event's voice byte (an
            # effect's); then the word of effects being looked at, its bits left, and the music
            # volume the wake began at.
            VOICE_HOLDERS = 0x90
            VOICE_DOES = 0x94
            VOICE_FROM = 0x98
            VOICE_LOW = 0x9C
            VOICE_HIGH = 0xA0
            # ...and while the lanes play (### Recorded parts), bytes the voices' work is done with: the
            # places free, the voices keyed off, a bit each (KOFF's), the owner's number of the lane
            # playing, how many lanes are listed for finish_lanes, and a lane kept a moment.
            LANES_FREE = VOICE_LOW
            LANES_OFF = VOICE_LOW + 1
            LANE_OWNER = VOICE_LOW + 2
            LANES_LISTED = VOICE_HIGH
            LANE_NOW = VOICE_HIGH + 1
            WORD_AT = 0xA4
            WORD_BITS = 0xA5
            LEVEL_AT_WAKE = 0xA6
            # ...the voices something can change this wake, a bit each (the song's parts due, and
            # the voices each effect marked can change, effect_open_voices), and those the effects
            # marked due (effect_due) can change, gathered for the next wake; and those of the voices
            # open that were not yet held above the rank reached when voice_writes_planned last looked.
            VOICES_OPEN = 0xA7
            VOICES_DUE = 0xA8
            VOICES_UNSETTLED = 0xA9
            LAST_KEYED = 0xAA # The voice of the last note voice_writes_planned finds heard, $FF for none
            # ...and, a byte a voice, the song's part due on it this wake (its place, SONG_SOUNDS set
            # where its event sounds; nought for none) and its note's row.
            SONG_DUE = 0xAB
            SONG_ROW_LOW = 0xAF
            SONG_ROW_HIGH = 0xB3
            SONG_SOUNDS = 0x80
            # ...and in SONG_ROW_HIGH, a note at nought for the wave or noise voice: written to it,
            # and holding nothing (a row's number is under 512, so the bit is free).
            ROW_UNSOUNDING = 0x80
            GROUP_LAST = 0xB7
            VOICE_NOTE = 1
            VOICE_OFF = 2
            # ...or a note at nought written to the noise or wave voice, which holds it for nothing:
            # what the voice is claimed for after is written after it (voices_claimed_over).
            VOICE_UNHELD = 3
            # ...and, while a wake walks the effects, the asks of no group taken in at the mark and
            # not yet reached: whether there are any, the next word's place in asks_free, and the bits
            # of this word's left, the next effect's lowest.
            FREE_ASKS = 0xED
            FREE_WORD = 0xEE
            FREE_NOW = 0xEF
            EFFECT_OPEN = 0xEC # The voices the effect voice_writes_planned is at can change, a bit each
            # ...and, while the asks are decided (effects_decide), named for that use, bytes the walk
            # and voice_writes_planned use otherwise: of the word's asks, those asked and the voices
            # their first steps play on.
            ASKED_NOW = WORD_BITS
            ASKED_VOICES = EFFECT_OPEN
            ASK_WORD = WORK # ...and the word being decided
            # ...and while voice_writes_planned looks at a word, bytes the deciding uses otherwise: the word's
            # first effect, and its asks of no group.
            WORD_FIRST = ASK_GROUP
            WORD_FREE = ASK_PRIORITY
            # ...and while it walks the words marked: the byte of effect_marked_words it is at, and
            # that byte's bits left.
            WORD_BYTE = ASK_EFFECT
            WORD_MARKS = ORDER_AT
            MOST_GROUPS = EFFECT_OPEN - GROUP_LAST # The groups GROUP_LAST has room for
            # In a game with a song that plays once, the song that ended and is still named, nought for
            # none (### A song that plays once), on the direct page for a reader (HeadlessRun): GROUP_LAST's
            # last byte, so such a game has room for a group fewer.
            SONG_ENDED = EFFECT_OPEN - 1
            MOST_GROUPS_BESIDE_ENDS = SONG_ENDED - GROUP_LAST
            # An effect's state, a byte of its own in effect_states, by its number in rank order, so a
            # wake passes over an effect with nothing to do in a few cycles and a decision sets a bit
            # without finding anything else: asked, sounding and cut off.
            STATE_ASKED = 0x01
            STATE_RUNNING = 0x02
            STATE_STOPPING = 0x04
            # ...and where an ask of a group's effect is weighed at the wake that hears it but starts on a later tick
            # (effects_start: :on_next_tick), waiting for it.
            STATE_WAITING = 0x08
            # A script's event (CompactSongs, "Scripts"): its bytes, the bit of its kind set where it
            # sounds, and the step that ends the script.
            EVENT_BYTES = 6
            EVENT_SOUNDS = 0x01
            # ...the bit set where it is a note that sounds nothing (CompactSongs.note_unsounding?),
            # and the one where an effect with `keeps_voices:` holds the voice through an event that
            # sounds nothing.
            EVENT_UNSOUNDING = 0x80
            EVENT_KEPT = 0x40
            SCRIPT_END = 0xFF
            # The most effects, numbered in a byte with one for who the log's entries are of.
            MOST_EFFECTS = 0xFE

            # The program's log, the last LOG_ENTRIES of it, below the end of what is sent
            # (Sound::MEMORY_END), so nothing sent there is written over.
            LOG_ENTRIES = 128
            ENTRY_BYTES = 6
            LOG_AT = Sound::MEMORY_END - (LOG_ENTRIES * ENTRY_BYTES)

            # ### Recorded parts
            #
            # A song's recorded part (CompactSongs, "Recorded parts") has no voice of its own. The
            # interpreter's mixer gives each note a voice as it starts (Reference::Mixer#start_music_note):
            # the part's own while it still sounds a note, or the first free. So the program keeps a
            # place for each voice recordings play on (SNES::Music.recording_voices, the first place's
            # first): which recording it sounds (PLACES_HELD, its number among the game's and one, nought
            # for a free place), whose it is (PLACES_OWNER, the lane one up), and the frames before its
            # recording runs out. A rest gives the part's place back, and a song stopped or switched
            # gives every place back, each keyed off; a recording that runs out stops by itself, its
            # last block marked so (fullsnes, "SNES APU DSP BRR Samples"), and its place is counted free
            # as the wake before ends (count_places_off), as the interpreter's mix frees it before its
            # player wakes (Reference#advance_frame).
            #
            # The lanes play their frame with the voices' work, right after the voices are written,
            # each lane in turn, so a recorded note waits on no effect's walk. And a note waits on
            # nothing that can be done before: its event is read, and what its voice is told worked out,
            # as the wake before ends (prepare_lanes), or when the game is built for a song switched to
            # (open_lanes); which places are free and how loud each falling away is are worked out then
            # too. So the frame only finds each note's place, writes its voice and keys it on. What the note
            # needs after that, its place's recording, frames and envelope and its log entry, is set
            # once the notes are keyed (finish_lanes). Only the lanes take the places, so their order
            # among the song's other parts and the effects' changes nothing they hear. The walk logs each
            # lane's entry where the song's walk order puts the lane, so the log keeps the
            # interpreter's order.
            #
            # A sound effect's recorded part is a lane too, numbered past the songs'
            # (CompactSongs#effect_lanes), and its events are in the effect's script (CompactSongs,
            # "Scripts"). So the lanes' frame takes the effects that have one in rank order, the song's
            # lanes in their place among them (play_lanes): an effect cut off or ended gives its places
            # back, and one whose step is due or that starts plays the step's recorded events. Each
            # note takes the part's own place, the first free, or with none free the place of the
            # lowest rank below its own (Reference::Mixer#lowest_ranked_slot_below), and with none of
            # those it is not heard, its entry not logged, and it is counted (NOTES_DROPPED). The
            # program keeps as many places as the game has lanes, as far as the interpreter's mixer
            # goes; a place past the voices recordings play on is held and counted off as any other,
            # and heard by nobody, as the console's own player keeps it (Runtime::Recordings).
            #
            # A note with a shape (CompactSongs::RecordedEnvelope) climbs and falls by it, a frame at a time
            # (Reference::Mixer#step_envelopes): each place keeps its level and phase, stepped at the end
            # of every wake (step_places), and its voice is told its loudness at that level; a note the
            # chip shapes itself is told its bytes as it starts and the level is only counted. Such a note
            # ends by falling away on its place, which is its own no more: its part's next note takes
            # another, the first free or else the quietest falling away (quietest_releasing_slot). So
            # the program then keeps every place the mixer has.
            #
            # On a driver's timer the song's lanes walk on the wake its own count comes round, as its other parts
            # do (song_tick, in song_lanes); a recording runs out and a shape moves on the blank's beat, since the
            # interpreter's mix does both once a blank and not once a wake (blank_mixed, called as each blank is
            # counted).
            #
            # A note that glides (CompactSongs::GLIDE) strikes nothing: the place sounding its part's note
            # reads on at the new pitch (lane_glide), and where there is none nothing is heard. A
            # recording that plays once then ends on a frame its start cannot count to, so its place
            # keeps the samples it has left and how far it reads a frame, and walks them
            # (count_places_off; CompactSongs::RecordedEnvelope's +walk+).
            #
            # A note at a loudness of nought (CompactSongs::SILENT) is played as a rest, its place given back, and
            # logged as a note, by its row, as the interpreter's player logs its pitch.
            #
            # In a game whose recorded notes pan (Audio::Pan), each lane keeps where its notes sit and each place
            # where its note does (lane_pan and place_pan, CompactSongs.lane_pan's byte), and the voice's volume
            # registers are told each side's loudness apart, the side turned down worked out from the
            # loudness at the note's level (#emit_far_side): for a note, as it is made ready; for one with a shape,
            # each time its level moves; and for a glide that names a volume or a side.
            #
            # In a game that sets the music volume, a song's recorded note sounds at its loudness times the level
            # (Reference::Player#song_loudness), and a note still sounding as the level moves is told the new one
            # (Reference::Mixer#rescale_music); a sound effect's keeps its own. So a song's lane holds its
            # loudness's number (CompactSongs#lane_loudnesses), and its volume register's level is looked up by
            # that number and the level (lane_loudness_at) as its note is made ready, and again at a wake that
            # moves the level, for the note sounding and the note due alike (relevel_lanes). Each lane's log
            # entry is followed by the loudness its part holds at the level (Reference::Player#record_note_volume),
            # and the lane takes its place in the held order the first time it logs one, so a new level is
            # logged for it among the voices' in the interpreter's order ("The music volume", above).
            #
            # A reader holds which recordings sound at each moment to the interpreter's mix, so at the end
            # of every wake the places' PLACES_HELD are copied into a ring, PLACES_KEPT wakes of
            # MOST_PLACES bytes (PLACES_KEPT_AT), by the wake's count. All three sit below the log, at
            # fixed places, where songs with recorded parts end (#songs_end).
            MOST_PLACES = 8
            PLACES_KEPT = 32
            PLACES_KEPT_AT = LOG_AT - (PLACES_KEPT * MOST_PLACES)
            PLACES_OWNER = PLACES_KEPT_AT - MOST_PLACES
            PLACES_HELD = PLACES_OWNER - MOST_PLACES
            # Notes that found every place held and none to take, counted in two bytes
            # (Reference::Mixer#drops), below the places.
            NOTES_DROPPED = PLACES_HELD - 2
            # Whose each place was as the last wake ended (PLACES_OWNER), before the places' frames were
            # counted off for the next.
            OWNERS_KEPT = NOTES_DROPPED - MOST_PLACES
            # In a game whose recorded notes have a shape, each place's level beside its recording in a
            # ring of its own, below those.
            LEVELS_KEPT_AT = OWNERS_KEPT - (PLACES_KEPT * MOST_PLACES)
            # A lane's entry in the log: its number in the low bits (### What is logged, for a reader).
            LANE_LOGGED = 0x10

            # Where the songs must end in the sound unit's memory: below the places (and where a
            # recorded note has a shape, +shaped+, below their levels' ring) in a game whose songs
            # have recorded parts, +lanes+, and below the log in any other. With +plays+ (### The
            # game's own recordings) below what the program keeps of those.
            def self.songs_end(lanes, shaped: false, plays: false)
              return HEARD_WAKES if plays
              return LOG_AT unless lanes

              shaped ? LEVELS_KEPT_AT : OWNERS_KEPT
            end

            NOTE_HIGH_ROW = 0x20
            RESTED = 0x40
            RELEVELED = 0x80
            STARTED = 0xFE
            STOPPED = 0xFF
            EFFECT_STARTED = 0xFD  # The row is the effect's number in rank order
            EFFECT_RELEASED = 0xFC # The row is the voice given back, or CompactSongs::EVENT_LANE for a recorded part's place
            WOBBLED = 0xFB         # The row is the voice, the level its steps from the note's pitch
            SHAPED = 0xFA          # The row is the voice, the level its shape's number (Audio::Duty::NUMBERS)
            SWELLED = 0xF9         # The row is the voice, the level its loudness, and above it the swell's step where it climbs on

            module_function

            # The numbers the blank's mark touches on every blank (rt_spc_frame_mark), in a game whose program wakes
            # on its timer, put on the blank's interrupt's page (Memory#reserve_interrupt_page) so the mark names
            # them on its own direct page. Must run before Frame.reserve and Sound.reserve, which would place them
            # by the plain rule.
            def reserve_blank_path(memory)
              [Frame::SETTING_UP, Sound::SENT, MARKS, BUSY, ASK_RING_HEAD, ASK_RING_TAIL].each do |name|
                memory.reserve_interrupt_page(name, 2)
              end
            end

            # +effects+ is how many sound effects the game has.
            def reserve(memory, follows_level: false, effects: 0, timer: false, keeps_last: false, own_sounds: false, plays: false)
              [WANTED, STOPS, STOPS_PUBLISHED, HELD_WANTED, HOLDS, HOLDS_PUBLISHED, PUBLISHING, CHANGED, PUBLISHED, MARKS, BUSY,
               OWED, MARKS_LATE].each { |name| memory.reserve(name, 2) }
              memory.reserve(PUBLISHED_LEVEL, 2) if follows_level
              memory.reserve(ON_TIMER, 2) if timer
              if timer
                memory.reserve(WORD_DUE, 2)
                memory.reserve(PENDING, 2)
                staged = own_sounds || plays || (effects.positive? && !keeps_last)
                memory.reserve(ASK_RING_STAGED, 2) if staged
                [ASK_RING_HEAD, ASK_RING_TAIL, SPLIT_BLANK, REST_DUE].each { |name| memory.reserve(name, 2) }
                bytes = ask_ring_bytes(effects, staged: staged, own_sounds: own_sounds, plays: plays)
                [ASK_RING_COMMANDS, ASK_RING_WORDS].each { |name| memory.reserve_table(name, bytes) }
                memory.reserve(OWN_SOUND_COUNT, 2) if own_sounds
                if own_sounds || plays
                  [PASS_LOGGED, PASS_LOG_HOLD, PASS_LOG_FIRST, PASS_LOG_MARKS].each { |name| memory.reserve(name, 2) }
                  memory.reserve(OWN_SOUNDS_ASKED, OWN_SOUNDS_MOST * 2) if own_sounds
                  memory.reserve_table(PASS_LOG_ENTRIES, Sound::LOG_LENGTH * 2)
                end
                reserve_plays(memory) if plays
              end
              memory.reserve(LAST_ASK, 2) if keeps_last && effects.positive?
              if effects.positive?
                [TOUCHED_COUNT, GROUPS_TOUCHED_COUNT].each { |name| memory.reserve(name, 2) }
                memory.reserve(SENT_COUNT, 2) unless timer
                [PASS_BITS, PASS_LISTED, TOUCHED].each { |name| memory.reserve_table(name, pass_bytes(effects)) }
                [PASS_PUBLISHED, SENT_PLACES].each { |name| memory.reserve_table(name, pass_bytes(effects)) unless timer }
                memory.reserve_table(CHAIN_LAST, (effects + 1) * 2)
                memory.reserve_table(GROUPS_TOUCHED, effects * 2)
              end
              memory.reserve_table(LOG_MARKS, Sound::LOG_LENGTH * 2)
            end

            # The bytes of PASS_BITS for +effects+ sound effects: a word for each sixteen.
            def pass_bytes(effects) = ((effects + 15) / 16) * 2

            # The bytes of each table of ASK_RING for a game of +effects+ sound effects: a word a
            # turn, room for four passes' asks, words and own sounds, and the one place that stays
            # empty to tell a full ring from an empty one.
            def ask_ring_bytes(effects, staged: false, own_sounds: false, plays: false)
              turns = (staged ? STAGED_ASKS_MOST : 0) + (own_sounds ? OWN_SOUNDS_MOST : 0) + (plays ? PLAY_TURNS_MOST : 0) + pass_bytes(effects) / 2 + 1
              (4 * turns + 1) * 2
            end

            # The most turns a pass makes ahead (#emit_effect_asked_staged); the pass's further asks are listed and published
            # as one turn for each word of sixteen effects.
            STAGED_ASKS_MOST = 8

            # The sound program's words of asks for +effects+ sound effects: a byte for each eight,
            # two of them in each word of PASS_BITS.
            def effect_words(effects) = (effects + 7) / 8

            # The console's side: rt_spc_play (song R0 asked for), rt_spc_stop, rt_spc_publish (the
            # pass's requests made the next mark's, as the pass ends), and rt_spc_frame_mark, the blank's
            # interrupt's (a subroutine, A 16 bits wide). +level_at+ is where a game that sets the music
            # volume keeps it (IR::Tunes::LEVEL), which rt_spc_publish publishes beside the requests;
            # +effects+ the EffectPlan of a game with sound effects. With +from_lists+, rt_spc_play_from_list
            # too, for a game that picks a song from a list.
            def emit(asm, memory, level_at: nil, effects: nil, from_lists: false, calls: false, closes_groups: false)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_play")
              asm.lda(asm.direct(Sound::R0))
              asm.sta(at.call(WANTED))
              emit_song_changed(asm, memory)
              emit_plain_song_noted(asm, memory)
              asm.rtl
              emit_play_from_list(asm, at, memory) if from_lists
              asm.label("rt_spc_stop")
              asm.stz(at.call(WANTED))
              asm.inc(at.call(STOPS))
              emit_song_changed(asm, memory)
              emit_plain_song_noted(asm, memory)
              asm.rtl
              asm.label("rt_spc_hold")
              asm.lda(HELD_BIT)
              asm.sta(at.call(HELD_WANTED))
              asm.inc(at.call(HOLDS))
              emit_song_changed(asm, memory)
              asm.rtl
              asm.label("rt_spc_release")
              asm.stz(at.call(HELD_WANTED))
              asm.inc(at.call(HOLDS))
              emit_song_changed(asm, memory)
              asm.rtl
              asks = memory.reserved?(PASS_BITS)
              emit_effect_asked(asm, memory, effects) if asks
              counts = SoundProgram.counts_blanks?(memory)
              own_sounds = memory.reserved?(OWN_SOUND_COUNT)
              plays = memory.reserved?(PLAY_TURNS)
              ring_bytes = SoundProgram.ask_ring_bytes(effects ? effects.effects.size : 0, staged: memory.reserved?(ASK_RING_STAGED),
                                                                                           own_sounds: own_sounds, plays: plays)
              emit_effect_asked_staged(asm, memory, effects, ring_bytes) if effects&.effects&.any? && stages_asks?(memory)

              emit_publish(asm, memory, level_at)
              emit_frame_mark(asm, memory)
              if counts
                emit_ring_put(asm, memory, ring_bytes)
                emit_ring_sent(asm, memory, ring_bytes)
                emit_rest_sent(asm, memory)
                emit_call_sent(asm, memory, closes_groups) if calls
                emit_own_sound_asked(asm, memory) if own_sounds
                emit_recording_asked(asm, memory) if plays
                emit_pass_logged(asm, memory) if own_sounds || plays
              else
                emit_asks_sent(asm, memory) if asks
                emit_asks_dropped(asm, memory) if memory.reserved?(LAST_ASK)
              end
            end

            # rt_spc_own_sound(named, entry): one of the game's own sounds listed for the pass's
            # end, +named+ (R0) its number with the way it writes its voice in the high byte, and
            # +entry+ (R1) its sound log entry's number. The entry is added to those to be logged. A
            # sound already listed that writes its voice the same way is taken out of those to be
            # sent, the rest moved down, and this one goes last. A and X are lost.
            def emit_own_sound_asked(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_own_sound")
              asm.lda(at.call(PASS_LOGGED))
              asm.and_a(Sound::LOG_LENGTH - 1)
              asm.asl
              asm.tax
              asm.lda(asm.direct(Sound::R1))
              asm.sta(memory.indexed(asm, PASS_LOG_ENTRIES))
              asm.stz(memory.indexed(asm, PASS_LOG_TAGS)) if memory.reserved?(PLAY_TAGS) # no play's: no tag
              asm.inc(at.call(PASS_LOGGED))
              asm.ldx(0)
              asm.label("rt_spc_own_sound_look")
              asm.txa
              asm.lsr
              asm.cmp(at.call(OWN_SOUND_COUNT))
              asm.beq("rt_spc_own_sound_listed")
              asm.lda(memory.indexed(asm, OWN_SOUNDS_ASKED))
              asm.eor(asm.direct(Sound::R0))
              asm.and_a(0xFF00)
              asm.beq("rt_spc_own_sound_out")
              asm.inx
              asm.inx
              asm.bra("rt_spc_own_sound_look")
              asm.label("rt_spc_own_sound_out")
              asm.txa
              asm.lsr
              asm.inc
              asm.cmp(at.call(OWN_SOUND_COUNT))
              asm.beq("rt_spc_own_sound_moved_down")
              asm.lda(memory.indexed(asm, OWN_SOUNDS_ASKED, 2))
              asm.sta(memory.indexed(asm, OWN_SOUNDS_ASKED))
              asm.inx
              asm.inx
              asm.bra("rt_spc_own_sound_out")
              asm.label("rt_spc_own_sound_moved_down")
              asm.dec(at.call(OWN_SOUND_COUNT))
              asm.label("rt_spc_own_sound_listed")
              asm.lda(at.call(OWN_SOUND_COUNT))
              asm.asl
              asm.tax
              asm.lda(asm.direct(Sound::R0))
              asm.sta(memory.indexed(asm, OWN_SOUNDS_ASKED))
              asm.inc(at.call(OWN_SOUND_COUNT))
              asm.rtl
            end

            # rt_spc_pass_log (as the pass ends, after its requests are published, the list not
            # empty; A, X, Y and R0 lost): every sound of the game's own and every play and stop of
            # a recording written into the sound log in the order asked, then the turn of each
            # listed own sound put in the ring, after the pass's others, and the ring's tail moved
            # once, so the blank takes all of what the pass asked or none of it.
            #
            # The log's entries say how many marks had gone, which puts them in the interpreter's
            # order. A blank that falls while they are logged takes none of the turns, so where
            # the count of marks moved since the first of them, they are given the new count. That
            # look and the move of the tail have the blank's interrupt held off across them, and the
            # move is the last thing done: a blank after it would take turns whose pass has yet to
            # begin its wait.
            def emit_pass_logged(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              own_sounds = memory.reserved?(OWN_SOUND_COUNT)
              plays = memory.reserved?(PLAY_TURNS)
              rows = memory.reserved?(SoundRows::HELD_COUNT)
              asm.label("rt_spc_pass_log")
              asm.lda(at.call(Sound::LOGGED))
              asm.sta(at.call(PASS_LOG_FIRST))
              asm.lda(at.call(MARKS))
              asm.sta(at.call(PASS_LOG_MARKS))
              asm.ldx(0)
              asm.label("rt_spc_pass_log_logging")
              asm.phx
              asm.txa
              asm.and_a(Sound::LOG_LENGTH - 1)
              asm.asl
              asm.tax
              asm.lda(memory.indexed(asm, PASS_LOG_ENTRIES))
              asm.sta(asm.direct(Sound::R0))
              if plays
                asm.lda(memory.indexed(asm, PASS_LOG_TAGS))
                asm.pha
              end
              asm.jsl(asm.long("rt_sound_log"))
              emit_play_tag_kept(asm, memory) if plays
              asm.plx
              asm.inx
              asm.txa
              asm.cmp(at.call(PASS_LOGGED))
              asm.bne("rt_spc_pass_log_logging")
              asm.stz(at.call(PASS_LOGGED))
              emit_own_sound_turns(asm, memory) if own_sounds
              asm.stz(at.call(PASS_LOG_HOLD))
              [PASS_PLAY_TURNS, PLAYS_SINCE_STOP, PASS_STOP_COUNT].each { |name| asm.stz(at.call(name)) } if plays
              Frame.emit_interrupt_setting(asm, Frame::INTERRUPT_HELD_OFF, timed_interrupt: rows)
              asm.lda(at.call(MARKS))
              asm.cmp(at.call(PASS_LOG_MARKS))
              asm.beq("rt_spc_pass_log_marked")
              asm.sta(at.call(PASS_LOG_MARKS)) # a blank just passed, so the next is a frame away
              asm.lda(at.call(PASS_LOG_FIRST))
              asm.label("rt_spc_pass_log_marking")
              asm.pha
              asm.and_a(Sound::LOG_LENGTH - 1)
              asm.asl
              asm.tax
              asm.lda(at.call(PASS_LOG_MARKS))
              asm.sta(memory.indexed(asm, LOG_MARKS))
              asm.pla
              asm.inc
              asm.cmp(at.call(Sound::LOGGED))
              asm.bne("rt_spc_pass_log_marking")
              asm.label("rt_spc_pass_log_marked")
              emit_staged_live(asm, memory)
              Frame.emit_interrupt_setting(asm, Frame::INTERRUPT_ON, timed_interrupt: rows)
              asm.rtl
            end

            # The turn of each of the game's own sounds listed, put in the ring (rt_spc_pass_log).
            def emit_own_sound_turns(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              plays = memory.reserved?(PLAY_TURNS)
              if plays # the pass may have listed plays and no sound of its own
                asm.lda(at.call(OWN_SOUND_COUNT))
                asm.beq("rt_spc_pass_log_turned")
              end
              asm.ldx(0)
              asm.label("rt_spc_pass_log_next")
              asm.lda(memory.indexed(asm, OWN_SOUNDS_ASKED))
              asm.and_a(0x00FF)
              asm.ldy(OWN_SOUND)
              asm.jsr(asm.abs("rt_spc_ring_put"))
              asm.inx
              asm.inx
              asm.txa
              asm.lsr
              asm.cmp(at.call(OWN_SOUND_COUNT))
              asm.bne("rt_spc_pass_log_next")
              asm.stz(at.call(OWN_SOUND_COUNT))
              asm.label("rt_spc_pass_log_turned") if plays
            end

            # A song, stop or hold asked this pass: the word is to be published, and the pass has something pending.
            def emit_song_changed(asm, memory)
              asm.inc(asm.abs(memory[CHANGED]))
              asm.inc(asm.abs(memory[PENDING])) if memory.reserved?(PENDING)
            end

            # rt_spc_play_from_list(which, first, length): the song at place +which+ (32 bits) of a list whose
            # songs are numbered one after another from +first+, +length+ of them
            # (Lowering::Sound.list_span); a place outside the list leaves the music as it is
            # (Reference::Player#request_song_at).
            def emit_play_from_list(asm, at, memory)
              asm.label("rt_spc_play_from_list")
              asm.lda(asm.direct(Sound::R0 + 2))
              asm.bne("rt_spc_play_from_list_out") # below nought, or far past any list's end
              asm.lda(asm.direct(Sound::R0))
              asm.cmp(asm.direct(Sound::R2))
              asm.bcs("rt_spc_play_from_list_out")
              asm.clc
              asm.adc(asm.direct(Sound::R1))
              asm.sta(at.call(WANTED))
              emit_song_changed(asm, memory)
              emit_plain_song_noted(asm, memory)
              asm.label("rt_spc_play_from_list_out")
              asm.rtl
            end

            # rt_spc_publish: the pass's requests made the word the next mark sends, and in a game that
            # sets the music volume, the level beside it.
            def emit_publish(asm, memory, level_at)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_publish")
              # A pass that asked nothing and left the level as it was has nothing to publish: the word is
              # the one the last pass made, so the routine ends here, in a few instructions.
              effects = memory.reserved?(PASS_BITS)
              asm.lda(at.call(CHANGED))
              asm.bne("rt_spc_publish_changed")
              if level_at
                asm.lda(asm.abs(level_at))
                asm.cmp(at.call(PUBLISHED_LEVEL))
                asm.bne("rt_spc_publish_changed")
              end
              emit_staged_live_unless_held(asm, memory, "rt_spc_publish_kept_back")
              asm.rtl
              asm.label("rt_spc_publish_changed")
              asm.stz(at.call(CHANGED))
              asm.stz(at.call(PENDING)) if memory.reserved?(PENDING)
              asm.lda(at.call(PUBLISHED))
              asm.and_a(0xFF00)
              asm.tay
              emit_count_published(asm, at, STOPS, STOPS_PUBLISHED, STOPS_FIELD, "rt_spc_publish_holds")
              asm.label("rt_spc_publish_holds")
              emit_count_published(asm, at, HOLDS, HOLDS_PUBLISHED, HOLDS_FIELD, "rt_spc_publish_song") do
                asm.and_a(~HELD_BIT & 0xFFFF)
                asm.ora(at.call(HELD_WANTED))
              end
              asm.label("rt_spc_publish_song")
              asm.tya
              asm.ora(at.call(WANTED))
              if SoundProgram.counts_blanks?(memory)
                emit_publish_queued(asm, memory, level_at, effects)
              elsif level_at || effects
                # The word and the level (or the effects asked) are two writes, and a blank between
                # them would send the new requests at the old level, or without their effects: the
                # mailboxes are held from the blank's interrupt across both, as around a command of
                # the game's, and a mark it left owed goes as they end.
                asm.tax
                emit_busy(asm, memory, "rt_spc_publish_free")
                asm.stx(at.call(PUBLISHED))
                if level_at
                  asm.lda(asm.abs(level_at))
                  asm.sta(at.call(PUBLISHED_LEVEL))
                end
                emit_asks_published(asm, memory) if effects
                emit_free(asm, memory, "rt_spc_publish_free")
              else
                asm.sta(at.call(PUBLISHED)) # one write, so no blank finds it half made
              end
              asm.rtl
            end

            # The end of rt_spc_publish in a game whose program wakes on its timer ("### The blank counter"), A the
            # word the pass made, 16 bits wide. Nothing is held from the blank's interrupt: the pass puts what it
            # asks, and its word where that moved, in the ring of turns (ASK_RING) one after the other, and the turns
            # are the blank's only when the tail moves, which is the last store. A blank that comes before it
            # sends the turns the pass before made, and this pass's go at the next, as they would have gone
            # had the pass ended after the blank.
            def emit_publish_queued(asm, memory, level_at, effects)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.tax
              asm.cpx(at.call(PUBLISHED))
              asm.beq("rt_spc_publish_same_word")
              asm.lda(1)
              asm.sta(at.call(WORD_DUE))
              asm.label("rt_spc_publish_same_word")
              asm.stx(at.call(PUBLISHED))
              if level_at
                asm.lda(asm.abs(level_at))
                asm.cmp(at.call(PUBLISHED_LEVEL))
                asm.beq("rt_spc_publish_same_level")
                asm.lda(1)
                asm.sta(at.call(WORD_DUE))
                asm.label("rt_spc_publish_same_level")
                asm.lda(asm.abs(level_at))
                asm.sta(at.call(PUBLISHED_LEVEL))
              end
              emit_plain_song_queued(asm, memory)
              emit_asks_queued(asm, memory) if effects
              asm.lda(at.call(WORD_DUE))
              asm.beq("rt_spc_publish_word_queued")
              asm.stz(at.call(WORD_DUE))
              if level_at
                asm.lda(at.call(PUBLISHED_LEVEL))
                asm.ora(LEVEL_MARK)
              else
                asm.lda(FRAME_MARK)
              end
              asm.tay
              asm.lda(at.call(PUBLISHED))
              asm.jsr(asm.abs("rt_spc_ring_put"))
              asm.label("rt_spc_publish_word_queued")
              emit_staged_live_unless_held(asm, memory, "rt_spc_publish_word_kept_back")
            end

            # #emit_staged_live, but where the pass's end has own sounds still to queue
            # (PASS_LOG_HOLD), which move the tail after them. +label+ names the place after. A is
            # lost.
            def emit_staged_live_unless_held(asm, memory, label)
              held = memory.reserved?(PASS_LOG_HOLD)
              if held
                asm.lda(asm.abs(memory[PASS_LOG_HOLD]))
                asm.bne(label)
              end
              emit_staged_live(asm, memory)
              asm.label(label) if held
            end

            # In a game that stages its asks (ASK_RING_STAGED): the turns the pass added, made the blank's with the
            # one store of the tail, the last thing rt_spc_publish does. A and X and Y are lost.
            def emit_staged_live(asm, memory)
              return unless memory.reserved?(ASK_RING_STAGED)

              asm.ldx(asm.abs(memory[ASK_RING_STAGED]))
              asm.stx(asm.abs(memory[ASK_RING_TAIL]))
              asm.stz(asm.abs(memory[PENDING]))
            end

            # rt_spc_ring_put (a subroutine, A and X and Y 16 bits wide, X kept): the turn with command Y and word A
            # added to ASK_RING. The turn is the blank's from the store of the new tail, which is the last thing done.
            # A ring that has no room, one more turn than the interrupt has not sent in four passes, is left as it
            # is and the turn is not made.
            def emit_ring_put(asm, memory, ring_bytes)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              add_at = memory.reserved?(ASK_RING_STAGED) ? ASK_RING_STAGED : ASK_RING_TAIL
              asm.label("rt_spc_ring_put")
              asm.phx
              asm.ldx(at.call(add_at))
              asm.sta(memory.indexed(asm, ASK_RING_WORDS))
              asm.tya
              asm.sta(memory.indexed(asm, ASK_RING_COMMANDS))
              asm.inx
              asm.inx
              asm.cpx(ring_bytes)
              asm.bne("rt_spc_ring_put_kept")
              asm.ldx(0)
              asm.label("rt_spc_ring_put_kept")
              asm.cpx(at.call(ASK_RING_HEAD))
              asm.beq("rt_spc_ring_put_full")
              asm.stx(at.call(add_at))
              asm.label("rt_spc_ring_put_full")
              asm.plx
              asm.rts
            end

            # rt_spc_ring_sent (a subroutine, A and X and Y 16 bits wide, X and Y lost): each turn of ASK_RING sent, in
            # a turn of the mailboxes each, as the sound unit answers the one before. Called with X the head and the
            # ring not empty (its callers have just looked), and moves the head in one store as it ends. The carry is set
            # where the sound unit is not ready for one in Sound::PATIENCE looks, and the turns not sent stay at the head
            # for the next blank. While the pass's copies are yet to be made (SPLIT_BLANK) it sends
            # one turn and leaves the others, REST_DUE set.
            def emit_ring_sent(asm, memory, ring_bytes)
              h = Console::SNESHardware
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              sent = at.call(Sound::SENT)
              asm.label("rt_spc_ring_sent")
              asm.sep(0x20)
              asm.label("rt_spc_ring_sent_narrow") # for a caller with A 8 bits wide already
              asm.ldy(SoundProgram.patience(memory))
              asm.label("rt_spc_ring_sent_wait")
              SoundProgram.emit_turn_answered(asm, memory)
              asm.beq("rt_spc_ring_sent_send")
              asm.dey
              asm.bne("rt_spc_ring_sent_wait")
              asm.rep(0x20)
              asm.stx(at.call(ASK_RING_HEAD))
              asm.sec
              asm.rts
              asm.label("rt_spc_ring_sent_send")
              asm.rep(0x20)
              asm.lda(memory.indexed(asm, ASK_RING_WORDS))
              asm.sta(asm.abs(h::APUIO2)) # mailbox 3 too: the word's high byte
              asm.sep(0x20)
              asm.lda(memory.indexed(asm, ASK_RING_COMMANDS))
              asm.inx
              asm.inx
              asm.cpx(ring_bytes)
              asm.bne("rt_spc_ring_sent_moved")
              asm.ldx(0)
              asm.label("rt_spc_ring_sent_moved")
              asm.cpx(at.call(ASK_RING_TAIL))
              asm.beq("rt_spc_ring_sent_last")
              asm.ora(TURN_MORE)
              emit_ring_turn_number(asm, sent, "rt_spc_ring_sent_kept")
              asm.rep(0x20)
              asm.lda(at.call(SPLIT_BLANK))
              asm.beq("rt_spc_ring_sent")
              asm.stx(at.call(ASK_RING_HEAD))
              asm.lda(1)
              asm.sta(at.call(REST_DUE))
              asm.clc
              asm.rts
              asm.widths(a16: false, xy16: true)
              asm.label("rt_spc_ring_sent_last")
              emit_ring_turn_number(asm, sent, "rt_spc_ring_sent_last_kept")
              asm.rep(0x20)
              asm.stx(at.call(ASK_RING_HEAD))
              asm.clc
              asm.rts
            end

            # The turn's command (A, 8 bits wide) stored in mailbox 1 and the next number, as
            # SoundProgram.emit_turn_sent steps it, in mailbox 0.
            def emit_ring_turn_number(asm, sent, kept)
              h = Console::SNESHardware
              asm.sta(asm.abs(h::APUIO1))
              asm.lda(sent)
              asm.inc
              asm.sta(sent)
              asm.bit(0x0F)
              asm.bne(kept)
              asm.sec
              asm.sbc(0x10)
              asm.sta(sent)
              asm.label(kept)
              asm.sta(asm.abs(h::APUIO0))
            end

            # rt_spc_rest (a subroutine, every register kept): the turns a blank left (REST_DUE),
            # sent now that the pass's copies are made, or as a wait for the next blank begins. The
            # mailboxes are held around it as around a command of the game's (#emit_busy), so a
            # blank that lands meanwhile leaves its mark owed.
            def emit_rest_sent(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_rest")
              asm.php
              asm.rep(0x30)
              asm.pha
              asm.phx
              asm.phy
              asm.stz(at.call(SPLIT_BLANK)) # from here the blank sends what it finds
              asm.stz(at.call(REST_DUE))
              # Claimed before the look: a blank that landed between a look and a later claim
              # would send the list, and this would then send every turn of the ring again.
              emit_busy(asm, memory, "rt_spc_rest_free")
              asm.ldx(at.call(ASK_RING_HEAD))
              asm.cpx(at.call(ASK_RING_TAIL))
              asm.beq("rt_spc_rest_sent")
              asm.jsr(asm.abs("rt_spc_ring_sent"))
              asm.bcc("rt_spc_rest_sent")
              asm.inc(at.call(MARKS_LATE))
              asm.label("rt_spc_rest_sent")
              emit_free(asm, memory, "rt_spc_rest_free")
              asm.ply
              asm.plx
              asm.pla
              asm.plp
              asm.rts
            end

            # rt_spc_send_now ("### A request at its call"): everything the pass has asked so far
            # published and sent now. Before the first blank the driver's clock is not running, and
            # the request goes with the pass's end, as the first wake hears it either way. A song of
            # the pass is sent, so a later row's song is kept for the marks again (SoundRows).
            def emit_call_sent(asm, memory, closes_groups)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_send_now")
              asm.lda(at.call(Frame::SETTING_UP))
              asm.beq("rt_spc_send_now_done")
              asm.jsl(asm.long("rt_spc_publish"))
              if closes_groups
                asm.ldy(GROUPS_CLOSED)
                asm.lda(0)
                asm.jsr(asm.abs("rt_spc_ring_put"))
                emit_staged_live(asm, memory)
              end
              asm.jsr(asm.abs("rt_spc_rest"))
              asm.stz(at.call(SoundRows::PLAIN_SONG_FRAME)) if memory.reserved?(SoundRows::PLAIN_SONG_FRAME) # sent, not queued
              asm.label("rt_spc_send_now_done")
              asm.rtl
            end

            # rt_spc_frame_mark, the blank's interrupt's: the mark owed, and every mark owed sent, or left
            # owed while the mailboxes are held. No mark before the blank that ends the first pass, frame
            # 1 (Frame::SETTING_UP is set just before it): the interpreter's first wake is there
            # (Reference::Player#blank_wake at V(1)). A mark the sound unit is not ready for stays owed,
            # counted in MARKS_LATE, and goes at the next blank with that blank's own.
            def emit_frame_mark(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_frame_mark")
              if SoundProgram.counts_blanks?(memory)
                near = ->(name) { asm.direct(memory.interrupt_offset(name)) }
                # Frame::SETTING_UP is the one gate: it is set as the first pass ends, long after rt_sound_start
                # made the program LIVE, so a blank that finds it set finds the program running.
                asm.lda(near.call(Frame::SETTING_UP))
                asm.beq("rt_spc_frame_mark_done")
                emit_mark_queued(asm, memory)
                return
              end
              asm.lda(at.call(Frame::SETTING_UP))
              asm.beq("rt_spc_frame_mark_done")
              asm.lda(at.call(Sound::LIVE))
              asm.beq("rt_spc_frame_mark_done")
              asm.inc(at.call(OWED))
              asm.lda(at.call(BUSY))
              asm.beq("rt_spc_frame_mark_owed")
              asm.label("rt_spc_frame_mark_done")
              asm.rts
              asm.label("rt_spc_frame_mark_owed")
              emit_mark_sent(asm, memory, "rt_spc_mark", "rt_spc_frame_mark_late")
              asm.dec(at.call(OWED))
              asm.bne("rt_spc_frame_mark_owed")
              asm.rts
              asm.label("rt_spc_frame_mark_late")
              asm.inc(at.call(MARKS_LATE))
              asm.rts
            end

            # In rt_spc_publish, Y the published word's high byte: where +count+ has moved since it was last
            # published, its field (+field+, a mask of the word) one more, wrapping inside the field, and
            # the block given the word in A to change the rest. +done+ is the label after.
            def emit_count_published(asm, at, count, published, field, done)
              asm.lda(at.call(count))
              asm.cmp(at.call(published))
              asm.beq(done)
              asm.sta(at.call(published))
              asm.tya
              asm.clc
              asm.adc(field & -field) # the field's lowest bit
              asm.and_a(field)
              asm.sta(at.call(PUBLISHING))
              asm.tya
              asm.and_a(~field & 0xFF00)
              asm.ora(at.call(PUBLISHING))
              yield if block_given?
              asm.tay
            end

            # The mark sent, A 16 bits wide before and after, X and Y lost: the asks first
            # (rt_spc_asks_sent), then, once the command before has been answered, the published word
            # in mailboxes 2 and 3, FRAME_MARK in mailbox 1, and the next number in mailbox 0. The
            # program answers each turn as soon as it has read it and decides afterwards, in its wake,
            # so the wait is the few of its cycles a read takes. Where it does not answer in
            # Sound::PATIENCE looks (it is still in a wake, which happens only where its work overran
            # a frame), nothing more is sent: what is not sent stays for the next mark, and the code
            # goes on at +late+ with the mark still owed.
            def emit_mark_sent(asm, memory, named, late)
              return emit_mark_counted(asm, memory, named) if SoundProgram.counts_blanks?(memory)

              h = Console::SNESHardware
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              if memory.reserved?(PASS_BITS)
                asm.jsr(asm.abs("rt_spc_asks_sent"))
                asm.branch_long(:bcs, late)
              end
              asm.sep(0x20)
              asm.ldx(SoundProgram.patience(memory))
              asm.label("#{named}_wait")
              asm.lda(asm.abs(h::APUIO0))
              asm.cmp(at.call(Sound::SENT))
              asm.beq("#{named}_send")
              asm.dex
              asm.bne("#{named}_wait")
              asm.rep(0x20)
              asm.brl(late)
              asm.label("#{named}_send")
              asm.widths(a16: false, xy16: true)
              asm.lda(at.call(PUBLISHED))
              asm.sta(asm.abs(h::APUIO2))
              asm.lda(at.call(PUBLISHED, 1))
              asm.sta(asm.abs(h::APUIO3))
              if memory.reserved?(PUBLISHED_LEVEL)
                asm.lda(at.call(PUBLISHED_LEVEL))
                asm.ora(LEVEL_MARK)
              else
                asm.lda(FRAME_MARK)
              end
              asm.sta(asm.abs(h::APUIO1))
              asm.lda(at.call(Sound::SENT))
              asm.inc
              asm.sta(at.call(Sound::SENT))
              asm.sta(asm.abs(h::APUIO0))
              asm.rep(0x20)
              asm.inc(at.call(MARKS))
              asm.stz(at.call(SoundRows::PLAIN_SONG)) if memory.reserved?(SoundRows::PLAIN_SONG)
            end

            # A blank the interrupt left owed, in a game whose program wakes on its timer ("### The
            # blank counter"), A and X 16 bits wide before and after, X and Y lost. Its counter is
            # stepped here, in SENT, so the first turn's number carries it (rt_spc_ring_sent), as at
            # a blank that finds the mailboxes free: no wake falls between the two. With nothing in
            # the ring the counter is stored alone. A turn the sound unit is not ready for in
            # Sound::PATIENCE looks is left, with the others after it, for the next blank, and the
            # counter is stored alone, so the blank is owed no longer.
            def emit_mark_counted(asm, memory, named)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.sep(0x20)
              asm.lda(at.call(Sound::SENT))
              asm.clc
              asm.adc(0x10) # the counter's nibble, which wraps by itself
              asm.sta(at.call(Sound::SENT))
              asm.rep(0x20)
              asm.inc(at.call(MARKS))
              asm.ldx(at.call(ASK_RING_HEAD))
              asm.cpx(at.call(ASK_RING_TAIL))
              asm.beq("#{named}_alone")
              asm.jsr(asm.abs("rt_spc_ring_sent"))
              asm.bcc("#{named}_counted")
              asm.inc(at.call(MARKS_LATE))
              asm.label("#{named}_alone")
              asm.sep(0x20)
              asm.lda(at.call(Sound::SENT))
              asm.sta(asm.abs(Console::SNESHardware::APUIO0))
              asm.rep(0x20)
              asm.label("#{named}_counted")
              asm.widths(a16: true, xy16: true)
            end

            # The rest of rt_spc_frame_mark in a game whose program wakes on its timer ("### The
            # blank counter"). A blank with nothing in the ring stores its counter and is done,
            # which is the common one. Only a command of the game's, or the row interrupt
            # (SoundRows#emit_interrupt, which also sets BUSY while it sends), can hold the
            # mailboxes: a blank that finds them held with turns in the ring stores its counter
            # alone and counts a mark owed, which the end of the held section sends (#emit_free). A
            # turn not sent stays in the ring.
            #
            # A blank whose turns go now does not store the counter first. It steps it in SENT, and
            # the first turn's number, stored by rt_spc_ring_sent, carries it: one write, so no tick
            # can fall between the program hearing of the blank and of what the blank asks. Where
            # the sound unit does not answer in time, the counter is stored alone after all, and the
            # turns go at the next blank.
            def emit_mark_queued(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              near = ->(name) { asm.direct(memory.interrupt_offset(name)) }
              asm.ldx(near.call(ASK_RING_HEAD))
              asm.cpx(near.call(ASK_RING_TAIL))
              asm.beq("rt_spc_frame_mark_alone")
              asm.lda(near.call(BUSY))
              asm.bne("rt_spc_frame_mark_held")
              asm.lda(near.call(MARKS)) # nought at the first blank, and once in 65,536 after
              asm.beq("rt_spc_frame_mark_first")
              asm.inc
              asm.sta(near.call(MARKS))
              asm.sep(0x20)
              asm.lda(near.call(Sound::SENT))
              asm.clc
              asm.adc(0x10) # the counter's nibble, which wraps by itself
              asm.sta(near.call(Sound::SENT))
              asm.jsr(asm.abs("rt_spc_ring_sent_narrow")) # A is 8 bits wide already
              asm.bcs("rt_spc_frame_mark_late")
              asm.rts
              asm.label("rt_spc_frame_mark_late")
              asm.sep(0x20) # the turns did not go, or not all: the counter still does
              asm.lda(near.call(Sound::SENT))
              asm.sta(asm.abs(Console::SNESHardware::APUIO0))
              asm.rep(0x20)
              asm.inc(at.call(MARKS_LATE))
              asm.rts
              # The first blank the program hears of starts its timer, so its counter goes at once,
              # alone: a turn written close behind it can be read with it, and the program then
              # starts the timer later. Where the pass's copies are yet to be made its turns all go
              # after them; no timer runs yet, so no wake can fall between. MARKS is nought again
              # once every 65,536 blanks: that one blank's turns can miss a wake, and costing every
              # blank a flag of its own would be worse.
              asm.label("rt_spc_frame_mark_first")
              SoundProgram.emit_blank_stored(asm, memory)
              asm.lda(at.call(SPLIT_BLANK))
              asm.beq("rt_spc_frame_mark_first_now")
              asm.lda(1)
              asm.sta(at.call(REST_DUE))
              asm.rts
              asm.label("rt_spc_frame_mark_first_now")
              asm.jsr(asm.abs("rt_spc_ring_sent"))
              asm.bcs("rt_spc_frame_mark_first_late")
              asm.rts
              asm.label("rt_spc_frame_mark_first_late")
              asm.inc(at.call(MARKS_LATE))
              asm.rts
              asm.label("rt_spc_frame_mark_held")
              asm.inc(at.call(OWED)) # its counter goes with its turns (#emit_mark_counted)
              asm.rts
              asm.label("rt_spc_frame_mark_alone")
              SoundProgram.emit_blank_stored(asm, memory)
              asm.label("rt_spc_frame_mark_done")
              asm.rts
            end

            # The blank's counter stored at the blank itself, where no turn carries it ("### The
            # blank counter"): it touches mailbox 0 alone, so it never spoils a turn being set out.
            # A turn that stepped the number before this store may write the counter's old value
            # after it; the program takes a counter that went back as no blank
            # (SoundProgram.emit_blank_told). A is 16 bits wide before and after. Only the blank's
            # interrupt calls it, so it names its numbers on that page's direct page
            # (#reserve_blank_path).
            def self.emit_blank_stored(asm, memory)
              near = ->(name) { asm.direct(memory.interrupt_offset(name)) }
              asm.sep(0x20)
              asm.lda(near.call(Sound::SENT))
              asm.clc
              asm.adc(0x10) # the counter's nibble, which wraps by itself
              asm.sta(near.call(Sound::SENT))
              asm.sta(asm.abs(Console::SNESHardware::APUIO0))
              asm.rep(0x20)
              asm.inc(near.call(MARKS))
            end

            # At the pass's end on the driver's timer, A 16 bits wide and lost: the frame the pass's
            # plain song requests are queued in, for the rows that follow before the blank
            # (SoundRows).
            def emit_plain_song_queued(asm, memory)
              return unless memory.reserved?(SoundRows::PLAIN_SONG)

              asm.lda(asm.abs(memory[SoundRows::PLAIN_SONG]))
              asm.beq("rt_spc_publish_no_plain_song")
              asm.stz(asm.abs(memory[SoundRows::PLAIN_SONG]))
              asm.lda(asm.abs(memory[Frame::FRAMES]))
              asm.inc
              asm.sta(asm.abs(memory[SoundRows::PLAIN_SONG_FRAME]))
              asm.lda(asm.abs(memory[SoundRows::ROW_SONG_ASKED])) # the word goes even unchanged (SoundRows)
              asm.beq("rt_spc_publish_no_plain_song")
              asm.lda(asm.abs(memory[SoundRows::HELD_COUNT])) # a row's song still held goes after this word,
              asm.bne("rt_spc_publish_word_due")             # so the next plain request's word must go too
              asm.stz(asm.abs(memory[SoundRows::ROW_SONG_ASKED]))
              asm.label("rt_spc_publish_word_due")
              asm.lda(1)
              asm.sta(asm.abs(memory[WORD_DUE]))
              asm.label("rt_spc_publish_no_plain_song")
            end

            # A game that sends songs at screen rows notes a song request of the pass until the mark sends it (SoundRows).
            def emit_plain_song_noted(asm, memory)
              asm.inc(asm.abs(memory[SoundRows::PLAIN_SONG])) if memory.reserved?(SoundRows::PLAIN_SONG)
            end

            # rt_spc_effect: the effect number R0 of a list whose first effect, in the order declared, is
            # R1 and which holds R2 (EffectPlan#lists), kept among the pass's asks (PASS_BITS) for the
            # next mark; a number naming none of the list plays nothing (Reference::Player#request_effect).
            #
            # An effect of no group is asked, however often. One of a group is weighed against the last
            # of its group asked this pass (CHAIN_LAST): below that one's priority it is refused, and
            # otherwise that one is chained, no longer asked, and this one asked in its place. What the
            # sound unit decides from them is "Sound effects", above. A word of PASS_BITS asked in for the
            # first time this pass is listed in TOUCHED, and a group that gains its last ask in
            # GROUPS_TOUCHED, so what is published and sent is what the pass asked, however many effects
            # the game has. +plan+ is the game's EffectPlan, whose tables, in the order declared, follow
            # the routine.
            def emit_effect_asked(asm, memory, plan)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              this, last = Memory.register(3), Memory.register(4)
              asm.label("rt_spc_effect_out") # its branches out, before it, are short
              asm.rtl
              asm.label("rt_spc_effect")
              asm.lda(asm.direct(Sound::R0 + 2))
              asm.bne("rt_spc_effect_out")
              asm.lda(asm.direct(Sound::R0))
              asm.cmp(asm.direct(Sound::R2))
              asm.bcs("rt_spc_effect_out")
              asm.clc
              asm.adc(asm.direct(Sound::R1))
              asm.asl
              asm.label("rt_spc_effect_chosen") # A the effect's number in the order declared, doubled
              asm.sta(asm.direct(this))
              asm.tax
              if memory.reserved?(LAST_ASK)
                emit_last_ask_replaced(asm, memory, last)
              else
                asm.lda(asm.long_x("rt_spc_effect_groups"))
                asm.beq("rt_spc_effect_ask")
                asm.sta(asm.direct(this + 2))
                asm.tax
                asm.lda(memory.indexed(asm, CHAIN_LAST))
                asm.beq("rt_spc_effect_first")
                asm.dec
                asm.dec
                asm.sta(asm.direct(last))
                asm.tax
                asm.lda(asm.long_x("rt_spc_effect_priorities"))
                asm.sta(asm.direct(last + 2))
                asm.ldx(asm.direct(this))
                asm.lda(asm.long_x("rt_spc_effect_priorities"))
                asm.cmp(asm.direct(last + 2))
                asm.bcc("rt_spc_effect_out") # below the last one's priority: refused
                asm.ldx(asm.direct(last)) # the last one chained: no longer asked (its word is listed)
                asm.lda(asm.long_x("rt_spc_effect_asked_bits"))
                asm.eor(0xFFFF)
                asm.sta(asm.direct(last + 2))
                asm.lda(asm.long_x("rt_spc_effect_places"))
                asm.tax
                asm.lda(memory.indexed(asm, PASS_BITS))
                asm.and_a(asm.direct(last + 2))
                asm.sta(memory.indexed(asm, PASS_BITS))
                asm.bra("rt_spc_effect_last")
                asm.label("rt_spc_effect_first") # the group listed
                asm.ldx(at.call(GROUPS_TOUCHED_COUNT))
                asm.lda(asm.direct(this + 2))
                asm.sta(memory.indexed(asm, GROUPS_TOUCHED))
                asm.inx
                asm.inx
                asm.stx(at.call(GROUPS_TOUCHED_COUNT))
                asm.label("rt_spc_effect_last")
                asm.ldx(asm.direct(this + 2))
                asm.lda(asm.direct(this))
                asm.inc
                asm.inc
                asm.sta(memory.indexed(asm, CHAIN_LAST))
              end
              asm.label("rt_spc_effect_ask")
              if memory.reserved?(LAST_ASK)
                asm.lda(asm.direct(this))
                asm.inc
                asm.inc
                asm.sta(at.call(LAST_ASK))
              end
              asm.ldx(asm.direct(this))
              asm.lda(asm.long_x("rt_spc_effect_places"))
              asm.sta(asm.direct(last))
              asm.lda(asm.long_x("rt_spc_effect_asked_bits"))
              asm.sta(asm.direct(last + 2))
              asm.ldx(asm.direct(last))
              asm.lda(memory.indexed(asm, PASS_LISTED))
              asm.bne("rt_spc_effect_listed")
              asm.inc
              asm.sta(memory.indexed(asm, PASS_LISTED))
              asm.ldx(at.call(TOUCHED_COUNT)) # the word's first ask this pass: the word listed
              asm.lda(asm.direct(last))
              asm.sta(memory.indexed(asm, TOUCHED))
              asm.inx
              asm.inx
              asm.stx(at.call(TOUCHED_COUNT))
              asm.inc(at.call(PENDING)) if memory.reserved?(PENDING)
              asm.inc(at.call(CHANGED)) # the pass's end publishes the word
              asm.ldx(asm.direct(last))
              asm.label("rt_spc_effect_listed")
              asm.lda(memory.indexed(asm, PASS_BITS))
              asm.ora(asm.direct(last + 2))
              asm.sta(memory.indexed(asm, PASS_BITS))
              asm.rtl
              emit_effect_ask_tables(asm, plan)
            end

            # rt_spc_ask_<n>, one for each effect in no group, n its number in the order declared (EffectPlan::Effect#declared):
            # the ask for that effect, a turn of the ring made ahead. The turn is the effect's own bit in its word and the
            # command that carries that word (EFFECT_BITS), both worked out when the game is built, so the ask is one
            # copy into ASK_RING at the staged place (ASK_RING_STAGED) and the pass has nothing to list or weigh.
            # The sound unit takes each turn's bits in beside the others of the blank (the program merges them), so a
            # turn for each ask is what a turn for the pass's whole word was.
            #
            # A pass that has asked STAGED_ASKS_MOST things already, or a ring with no room for the turn, leaves it to
            # rt_spc_effect, which lists it in PASS_BITS for the pass's end to publish: the ring has room for those words beside
            # the turns made ahead. A, X and Y are lost, and the registers rt_spc_effect needs are free at the call.
            def emit_effect_asked_staged(asm, memory, plan, ring_bytes)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              ranked = plan.effects
              ranked.select { |effect| effect.group.zero? }.sort_by(&:declared).each do |effect|
                rank = ranked.index(effect)
                asm.label("rt_spc_ask_#{effect.declared}")
                asm.ldx(effect.declared * 2)
                asm.lda(1 << (rank & 15))
                asm.ldy(EFFECT_BITS | (rank >> 4))
                asm.jmp(asm.abs("rt_spc_ask_staged"))
              end
              command = asm.direct(Memory.register(3))
              declared = asm.direct(Memory.register(4))
              asm.label("rt_spc_ask_staged") # A the turn's word, Y its command, X the effect's number doubled
              asm.stx(declared)
              asm.sty(command)
              asm.ldx(at.call(ASK_RING_STAGED))
              asm.cpx(at.call(ASK_RING_TAIL))
              asm.beq("rt_spc_ask_staged_new") # nothing made ahead yet this pass
              asm.label("rt_spc_ask_staged_scan") # an earlier turn of the pass for the same word takes this bit too
              asm.dex
              asm.dex
              asm.bpl("rt_spc_ask_staged_look")
              asm.ldx(ring_bytes - 2)
              asm.label("rt_spc_ask_staged_look")
              asm.pha
              asm.lda(memory.indexed(asm, ASK_RING_COMMANDS))
              asm.cmp(command)
              asm.beq("rt_spc_ask_staged_merge")
              asm.pla
              asm.cpx(at.call(ASK_RING_TAIL))
              asm.bne("rt_spc_ask_staged_scan")
              asm.ldx(at.call(ASK_RING_STAGED))
              asm.label("rt_spc_ask_staged_new")
              asm.ldy(at.call(PENDING)) # the pass's asks so far: past STAGED_ASKS_MOST the rest go to rt_spc_effect
              asm.cpy(STAGED_ASKS_MOST)
              asm.bcs("rt_spc_ask_staged_full")
              asm.sta(memory.indexed(asm, ASK_RING_WORDS))
              asm.lda(command)
              asm.sta(memory.indexed(asm, ASK_RING_COMMANDS))
              asm.inx
              asm.inx
              asm.cpx(ring_bytes)
              asm.bne("rt_spc_ask_staged_kept")
              asm.ldx(0)
              asm.label("rt_spc_ask_staged_kept")
              asm.cpx(at.call(ASK_RING_HEAD))
              asm.beq("rt_spc_ask_staged_full")
              asm.stx(at.call(ASK_RING_STAGED))
              asm.iny
              asm.sty(at.call(PENDING))
              asm.rtl
              asm.label("rt_spc_ask_staged_merge")
              asm.pla
              asm.ora(memory.indexed(asm, ASK_RING_WORDS))
              asm.sta(memory.indexed(asm, ASK_RING_WORDS))
              asm.rtl
              asm.label("rt_spc_ask_staged_full")
              asm.lda(declared)
              asm.jmp(asm.abs("rt_spc_effect_chosen"))
              emit_listed_ask_put(asm, memory, ring_bytes)
            end

            # rt_spc_ask_listed (a subroutine, A the word of effect bits a pass listed in PASS_BITS, Y its command, X
            # and A lost): the listed word as a turn of the ring. A turn made ahead this pass for the same word (the
            # same command) takes its bits instead, so a pass makes one turn for a word whichever way its effects were
            # asked: the sound unit takes a turn's bits together, and two turns would sound them a turn apart.
            def emit_listed_ask_put(asm, memory, ring_bytes)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              command = asm.direct(Memory.register(3))
              asm.label("rt_spc_ask_listed")
              asm.sty(command)
              asm.ldx(at.call(ASK_RING_STAGED))
              asm.cpx(at.call(ASK_RING_TAIL))
              asm.beq("rt_spc_ask_listed_put")
              asm.label("rt_spc_ask_listed_scan")
              asm.dex
              asm.dex
              asm.bpl("rt_spc_ask_listed_look")
              asm.ldx(ring_bytes - 2)
              asm.label("rt_spc_ask_listed_look")
              asm.pha
              asm.lda(memory.indexed(asm, ASK_RING_COMMANDS))
              asm.cmp(command)
              asm.beq("rt_spc_ask_listed_merge")
              asm.pla
              asm.cpx(at.call(ASK_RING_TAIL))
              asm.bne("rt_spc_ask_listed_scan")
              asm.label("rt_spc_ask_listed_put")
              asm.jmp(asm.abs("rt_spc_ring_put"))
              asm.label("rt_spc_ask_listed_merge")
              asm.pla
              asm.ora(memory.indexed(asm, ASK_RING_WORDS))
              asm.sta(memory.indexed(asm, ASK_RING_WORDS))
              asm.rts
            end

            # In rt_spc_effect of a game whose driver keeps the last request: the pass's earlier ask, if any
            # (LAST_ASK), taken out of its word, so what the pass publishes is this ask alone. A driver that
            # keeps the last request never weighs a group at the ask: the sound unit does it at its wake, for
            # the last ask alone (Runtime::SoundProgram, "keeps the last request"). X is lost.
            def emit_last_ask_replaced(asm, memory, last)
              asm.lda(asm.abs(memory[LAST_ASK]))
              asm.beq("rt_spc_effect_ask")
              asm.dec
              asm.dec
              asm.tax
              asm.lda(asm.long_x("rt_spc_effect_asked_bits"))
              asm.eor(0xFFFF)
              asm.sta(asm.direct(last + 2))
              asm.lda(asm.long_x("rt_spc_effect_places"))
              asm.tax
              asm.lda(memory.indexed(asm, PASS_BITS))
              asm.and_a(asm.direct(last + 2))
              asm.sta(memory.indexed(asm, PASS_BITS))
            end

            # rt_spc_asks_dropped (a subroutine, A 16 bits wide, X kept): the asks a mark left unsent
            # (SENT_COUNT of them, in SENT_PLACES) forgotten, for a driver that keeps the last request: the
            # pass that ends is a later ask, and it replaces them as it would have replaced them on the sound
            # unit.
            def emit_asks_dropped(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_asks_dropped")
              asm.phx
              asm.ldx(at.call(SENT_COUNT))
              asm.label("rt_spc_asks_dropped_next")
              asm.beq("rt_spc_asks_dropped_done")
              asm.dex
              asm.dex
              asm.lda(memory.indexed(asm, SENT_PLACES))
              asm.phx
              asm.tax
              asm.lda(0)
              asm.sta(memory.indexed(asm, PASS_PUBLISHED))
              asm.plx
              asm.bra("rt_spc_asks_dropped_next")
              asm.label("rt_spc_asks_dropped_done")
              asm.stz(at.call(SENT_COUNT))
              asm.plx
              asm.rts
            end

            # rt_spc_effect's tables, a word for each effect in the order declared: its group
            # doubled (nought for none), its priority's place, where its bit is in PASS_BITS,
            # and that bit.
            def emit_effect_ask_tables(asm, plan)
              declared = plan.effects.sort_by(&:declared)
              rank = ->(effect) { plan.effects.index(effect) }
              { "rt_spc_effect_groups" => declared.map { |effect| effect.group * 2 },
                "rt_spc_effect_priorities" => declared.map(&:priority),
                "rt_spc_effect_places" => declared.map { |effect| (rank.call(effect) >> 4) * 2 },
                "rt_spc_effect_asked_bits" => declared.map { |effect| 1 << (rank.call(effect) & 15) } }.each do |label, words|
                asm.label(label)
                asm.data_words(words)
              end
            end

            # In rt_spc_publish of a game whose program wakes on its timer, X and Y and A lost: each word of the
            # pass's asks listed made a turn of the ring (rt_spc_ring_put) and cleared, and each group listed given no
            # last ask. A word whose asks were all chained after has nothing to send.
            def emit_asks_queued(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.ldx(0)
              asm.label("rt_spc_publish_asks")
              asm.cpx(at.call(TOUCHED_COUNT))
              asm.beq("rt_spc_publish_asks_done")
              asm.phx
              asm.lda(memory.indexed(asm, TOUCHED))
              asm.tax
              asm.lda(0)
              asm.sta(memory.indexed(asm, PASS_LISTED))
              asm.lda(memory.indexed(asm, PASS_BITS))
              asm.beq("rt_spc_publish_asks_next")
              asm.pha
              asm.txa
              asm.lsr
              asm.ora(EFFECT_BITS)
              asm.tay
              asm.lda(0) # cleared before the call, which loses X, the word's place
              asm.sta(memory.indexed(asm, PASS_BITS))
              asm.pla
              asm.jsr(asm.abs(stages_asks?(memory) ? "rt_spc_ask_listed" : "rt_spc_ring_put"))
              asm.label("rt_spc_publish_asks_next")
              asm.plx
              asm.inx
              asm.inx
              asm.bra("rt_spc_publish_asks")
              asm.label("rt_spc_publish_asks_done")
              emit_asks_cleared(asm, memory)
            end

            # In rt_spc_publish, the mailboxes held: each word of the pass's asks listed given to the
            # next mark (PASS_PUBLISHED, its place listed in SENT_PLACES where the word held nothing)
            # and cleared, and each group listed given no last ask. X is lost.
            #
            # The word is merged into what PASS_PUBLISHED holds, not written over it: where a mark the
            # sound unit was not ready for left its asks unsent (rt_spc_asks_sent), they go with this
            # pass's, and none is lost.
            def emit_asks_published(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.ldx(0)
              asm.label("rt_spc_publish_asks")
              asm.cpx(at.call(TOUCHED_COUNT))
              asm.beq("rt_spc_publish_asks_done")
              asm.phx
              asm.lda(memory.indexed(asm, TOUCHED))
              asm.tax
              asm.lda(0)
              asm.sta(memory.indexed(asm, PASS_LISTED))
              asm.lda(memory.indexed(asm, PASS_BITS)) # a word whose asks were all chained after has nothing to send
              asm.beq("rt_spc_publish_asks_next")
              asm.jsr(asm.abs("rt_spc_asks_dropped")) if memory.reserved?(LAST_ASK)
              asm.lda(memory.indexed(asm, PASS_PUBLISHED))
              asm.bne("rt_spc_publish_asks_merged")
              asm.txa # the word's first asks to send: its place listed
              asm.ldx(at.call(SENT_COUNT))
              asm.sta(memory.indexed(asm, SENT_PLACES))
              asm.inx
              asm.inx
              asm.stx(at.call(SENT_COUNT))
              asm.tax
              asm.lda(0)
              asm.label("rt_spc_publish_asks_merged")
              asm.ora(memory.indexed(asm, PASS_BITS))
              asm.sta(memory.indexed(asm, PASS_PUBLISHED))
              asm.lda(0)
              asm.sta(memory.indexed(asm, PASS_BITS))
              asm.label("rt_spc_publish_asks_next")
              asm.plx
              asm.inx
              asm.inx
              asm.bra("rt_spc_publish_asks")
              asm.label("rt_spc_publish_asks_done")
              emit_asks_cleared(asm, memory)
            end

            # The end of the pass's asks published: their count and the groups' last asks cleared.
            def emit_asks_cleared(asm, memory)
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.stz(at.call(TOUCHED_COUNT))
              asm.stz(at.call(LAST_ASK)) if memory.reserved?(LAST_ASK)
              asm.ldx(0)
              asm.label("rt_spc_publish_groups")
              asm.cpx(at.call(GROUPS_TOUCHED_COUNT))
              asm.beq("rt_spc_publish_groups_done")
              asm.phx
              asm.lda(memory.indexed(asm, GROUPS_TOUCHED))
              asm.tax
              asm.lda(0)
              asm.sta(memory.indexed(asm, CHAIN_LAST))
              asm.plx
              asm.inx
              asm.inx
              asm.bra("rt_spc_publish_groups")
              asm.label("rt_spc_publish_groups_done")
              asm.stz(at.call(GROUPS_TOUCHED_COUNT))
            end

            # rt_spc_asks_sent, before every mark (a subroutine, A 16 bits wide before and after, X and Y
            # lost): the asks rt_spc_publish published sent, a turn of the mailboxes for each word the
            # pass asked in (EFFECT_BITS, its sixteen effects' bits together), from the last
            # listed back, each word cleared and its listing dropped as it goes, so the marks of a long
            # pass's blanks, which come before its end, send none. The carry is clear when all are sent.
            #
            # The program on the sound unit answers each turn as soon as it has read it, and decides
            # the asks afterwards in its wake, so a turn costs the console only its writes and the few
            # cycles of the sound unit's read: never the deciding, and never how many effects the game
            # has. The blank stays the picture's. Where the sound unit does not answer in
            # Sound::PATIENCE looks, the carry is set and what is not sent stays listed, for the next
            # mark.
            def emit_asks_sent(asm, memory)
              h = Console::SNESHardware
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              asm.label("rt_spc_asks_sent")
              asm.lda(at.call(SENT_COUNT))
              asm.bne("rt_spc_asks_sent_word")
              asm.clc
              asm.rts
              asm.label("rt_spc_asks_sent_word")
              asm.dec
              asm.dec
              asm.tax
              asm.lda(memory.indexed(asm, SENT_PLACES))
              asm.tax
              asm.sep(0x20)
              asm.ldy(SoundProgram.patience(memory))
              asm.label("rt_spc_asks_sent_wait")
              SoundProgram.emit_turn_answered(asm, memory)
              asm.beq("rt_spc_asks_sent_send")
              asm.dey
              asm.bne("rt_spc_asks_sent_wait")
              asm.rep(0x20)
              asm.sec
              asm.rts
              asm.label("rt_spc_asks_sent_send")
              asm.rep(0x20)
              asm.lda(memory.indexed(asm, PASS_PUBLISHED))
              asm.sta(asm.abs(h::APUIO2)) # the first eight effects' bits in mailbox 2, the next eight's in mailbox 3
              asm.lda(0)
              asm.sta(memory.indexed(asm, PASS_PUBLISHED))
              asm.txa
              asm.lsr
              asm.sep(0x20)
              asm.ora(EFFECT_BITS)
              asm.sta(asm.abs(h::APUIO1))
              SoundProgram.emit_turn_sent(asm, memory, "rt_spc_asks_sent_turn")
              asm.rep(0x20)
              asm.dec(at.call(SENT_COUNT))
              asm.dec(at.call(SENT_COUNT))
              asm.bra("rt_spc_asks_sent")
            end

            # Around a command of the game's (Sound#emit_write), the mailboxes held from the blank's
            # interrupt: BUSY set before it, and after it every mark a blank left OWED sent, until none
            # is, BUSY clear and looked at once more (a blank between the two sends its own).
            #
            # Each mark sent takes one off OWED with a single DEC, which the interrupt cannot come
            # inside: a blank coming while the mark goes out adds its own to OWED, and the loop sends
            # that too. Clearing OWED instead would lose a mark the interrupt added between the read
            # and the clear, and the sound unit would stay a frame behind from then on.
            def emit_busy(asm, memory, named = "rt_spc_free")
              asm.label("#{named}_busy")
              asm.inc(asm.abs(memory[BUSY]))
            end

            #
            # +named+ starts the labels, one for each place the mailboxes are held from.
            def emit_free(asm, memory, named = "rt_spc_free")
              at = ->(name, plus = 0) { asm.abs(memory[name], plus) }
              far = memory.reserved?(PASS_BITS) # the effects sent first make the mark too long for a short branch
              asm.label("#{named}_owed")
              asm.lda(at.call(OWED))
              far ? asm.branch_long(:beq, "#{named}_none_owed") : asm.beq("#{named}_none_owed")
              emit_mark_sent(asm, memory, "#{named}_mark", "#{named}_late")
              asm.dec(at.call(OWED))
              far ? asm.brl("#{named}_owed") : asm.bra("#{named}_owed")
              asm.label("#{named}_none_owed")
              asm.stz(at.call(BUSY))
              asm.lda(at.call(OWED))
              asm.beq("#{named}_done")
              asm.inc(at.call(BUSY))
              far ? asm.brl("#{named}_owed") : asm.bra("#{named}_owed")
              # A mark the sound unit is not ready for stays owed, for the next blank to send
              # (rt_spc_frame_mark), and is counted.
              asm.label("#{named}_late")
              asm.inc(at.call(MARKS_LATE))
              asm.stz(at.call(BUSY))
              asm.label("#{named}_done")
            end

            # The sound unit's side, in its program (Sound#driver): the wake on a FRAME_MARK. The pitch
            # table is at +rows_at+ (CompactSongs#bytes_at), and +openings+ is how each song's parts
            # stand as it starts (CompactSongs#openings_at, "A song switched to").
            #
            # Its steps are Reference::Player#blank_wake's for a song of square parts: the song asked for
            # taken up (#switch_to_wanted_song: the one playing silenced, logged, and the new one from its
            # first frame), then each part's event on this frame played (#play_song_frame) and the frame
            # counted. A part waits its event's frames before the next (CompactSongs, "Times").
            #
            # +plan+ is the game's EffectPlan; where it names any, the sound effects too ("Sound
            # effects", above), and a game with none works its song's voices out first all the same
            # ("Voices first"). With +wobbles_at+ and +shapes_at+, where the wobble and shape tables
            # are (CompactSongs#wobbles_at, #shapes_at), the notes that wobble and that step their
            # shapes (#emit_wobbles, #emit_shapes). Below, +steps+ is whether either is played: a
            # voice stepped at the end of every wake.
            def emit_player(spc, rows_at:, plan:, levels: false, scripts: [], first_voices: [], started: [], wobbles_at: nil, shapes_at: nil, openings: [],
                            fades: false, slides_at: nil, alone: false, swells_at: nil, drum_swells: false, lanes: nil, ends: nil, sides_at: nil,
                            unsounding_notes: false, kept_voices: false, note_volumes: false,
                            timer: nil, keeps_last: false, at_rows: false, closes_groups: false, own_sounds: [], plays: nil)
              ports = Sound::PORTS
              effected = !plan.effects.empty?
              steps = !(wobbles_at.nil? && shapes_at.nil? && slides_at.nil? && swells_at.nil?)
              emit_wake(spc, ports, levels, effected: effected, timer: timer, keeps_last: keeps_last, at_rows: at_rows, lanes: lanes,
                                                    ends: !ends.nil?, closes_groups: closes_groups, own_sounds: !own_sounds.empty?, plays: !plays.nil?)
              opened = opening_bytes(openings, levels)
              emit_switch(spc, opened, steps, lanes&.songs?, ends: !ends.nil?, lane_levels: lanes&.levels?, timer: !timer.nil?)
              emit_part_walk(spc, rows_at, levels, plan: plan, steps: steps, fades: fades, drum_swells: drum_swells, lanes: lanes, ends: !ends.nil?, sides_at: sides_at,
                              unsounding_notes: unsounding_notes, kept_voices: kept_voices, note_volumes: note_volumes,
                              timer: timer)
              emit_lanes(spc, rows_at, lanes, timer: timer) if lanes
              emit_log_routine(spc)
              emit_level_routines(spc, sided: !sides_at.nil?) if levels
              emit_voice_steps(spc, wobbles_at: wobbles_at, shapes_at: shapes_at, slides_at: slides_at, swells_at: swells_at, shape_step: timer&.shape_step, sided: !sides_at.nil?) if steps
              if effected
                weighs_at_wake = !!(timer&.starts_on_tick && plan.effects.any? { |effect| effect.group.positive? })
                emit_effect_bits_taken(spc, ports, plan, first_voices, keeps_last: keeps_last, waits: !!(keeps_last && timer&.starts_on_tick),
                                                                      weighs_at_wake: weighs_at_wake, at_once: timer&.at_once,
                                                                      timer: !timer.nil?, closes_groups: closes_groups)
                emit_groups_closed(spc, plan, first_voices) if closes_groups
                emit_effect_bits_decided(spc, plan, first_voices, timer: timer, weighs_at_wake: weighs_at_wake)
                emit_effect_frame(spc, steps, effect_lanes: lanes&.effects?, flagged: unsounding_notes || kept_voices)
              end
              emit_voice_writes_planned(spc, plan, levels, effect_lanes: lanes&.effects?, timer_songs: !timer&.song_steps.nil?,
                                                    unsounding_notes: unsounding_notes, kept_voices: kept_voices,
                                                    note_volumes: note_volumes,
                                                    effects_tick_gated: !!(timer&.tick_can_miss_its_forecast?))
              emit_claims(spc, levels, alone: alone, lane_levels: lanes&.levels?)
              emit_own_sounds(spc, ports, own_sounds, steps: steps) unless own_sounds.empty?
              emit_recordings(spc, ports, plays) if plays
              emit_effect_tables(spc, plan, scripts, first_voices, started) if effected
              emit_song_tables(spc, plan, ends)
              emit_opening_tables(spc, opened, openings)
              emit_lane_tables(spc, lanes) if lanes
              spc.label("player_voice_bits")
              spc.data_bytes((0...8).map { |voice| 1 << voice })
              if timer
                %w[timer_started effects_count_low effects_count_high effects_tick effects_next_tick song_count_low song_count_high
                   song_tick effects_share_low effects_share_high effects_added_low effects_added_high timer_marks timer_first_pending].each do |kept|
                  spc.label(kept)
                  spc.data_bytes([0])
                end
                if steps && timer.shape_step
                  { "shape_count_low" => VBlank::Audio::ShapeClock::START & 0xFF,
                    "shape_count_high" => VBlank::Audio::ShapeClock::START >> 8, "shape_frames" => 0 }.each do |kept, value|
                    spc.label(kept)
                    spc.data_bytes([value])
                  end
                end
                if timer.song_start_can_add_tick?
                  spc.label("effects_tick_foreseen")
                  spc.data_bytes([0])
                end
                if timer.on_song_tempo
                  spc.label("song_kept") # the number of the song last played, nought before any
                  spc.data_bytes([0])
                end
                if timer.song_steps
                  spc.label("song_steps_low")
                  spc.data_bytes(timer.song_steps.map { |step| step & 0xFF })
                  spc.label("song_steps_high")
                  spc.data_bytes(timer.song_steps.map { |step| step >> 8 })
                end
              end
            end

            def emit_wake(spc, ports, levels, effected:, timer: nil, keeps_last: false, at_rows: false, lanes: nil, ends: false, closes_groups: false,
                          own_sounds: false, plays: false)
              spc.instance_eval do
                label "frame_command"
                if levels
                  cmp :a, imm(LEVEL_MARK)
                  bcs "frame_level"
                end
                cmp :a, imm(FRAME_MARK)
                beq "frame"
                if closes_groups
                  cmp :a, imm(GROUPS_CLOSED)
                  bne "frame_not_closing"
                  mov :a, direct(Sound::LAST_ANSWERED)
                  mov direct(ports[0]), :a
                  mov :a, imm(1)
                  mov abs("groups_due"), :a
                  jmp "turn_taken"
                  label "frame_not_closing"
                end
                if own_sounds
                  cmp :a, imm(OWN_SOUND)
                  bne "frame_not_own_sound"
                  jmp "own_sound"
                  label "frame_not_own_sound"
                end
                if plays
                  cmp :a, imm(PLAY_RECORDING)
                  beq "frame_recording"
                  cmp :a, imm(STOP_RECORDING)
                  bne "frame_not_recording"
                  label "frame_recording"
                  jmp "recording_turn"
                  label "frame_not_recording"
                end
                jmp "answer"
                if at_rows # a song asked at a screen row: the next wake switches to it, and no mark is counted
                  label "row_song"
                  mov direct(ASKED_SONG), direct(ports[2])
                  mov :a, direct(Sound::LAST_ANSWERED)
                  mov direct(ports[0]), :a
                  jmp(timer ? "turn_done" : "wait")
                end
                if levels
                  label "frame_level"
                  and_ :a, imm(LEVEL_BITS)
                  mov direct(ASKED_LEVEL), :a
                end
                label "frame"
                mov direct(ASKED_SONG), direct(ports[2])
                mov direct(ASKED_STOPS), direct(ports[3])
                mov :a, direct(Sound::LAST_ANSWERED) # answered: the console can set out its next
                mov direct(ports[0]), :a
                if timer # the mark only hands over what the pass asked for: the timer's next wake decides it
                  jmp "turn_taken" # the blank's counter is counted where the mailbox is read (emit_blank_told)
                  SoundProgram.emit_turn_taken(self)
                  SoundProgram.emit_blank_counted(self, timer.target, timer.first_start, mixes: !lanes.nil? || plays)
                  label "timer_wake"
                  if lanes || plays # the blank before this wake comes first, as in Reference
                    SoundProgram.emit_phase_mark(self, :blank_owing)
                    call "blank_mixed_owed"
                    SoundProgram.emit_phase_mark(self, :blank_owed)
                  end
                  if timer.first_start # the first wake has come: the timer counts to the driver's divider from here
                    mov :a, abs("timer_first_pending")
                    beq "timer_first_done"
                    mov direct(Strikes::TIMER_0_TARGET), imm(timer.target & 0xFF)
                    mov :a, imm(0)
                    mov abs("timer_first_pending"), :a
                    label "timer_first_done"
                  end
                  SoundProgram.emit_effects_count_stepped(self, timer, ends: ends)
                end
                SoundProgram.emit_phase_mark(self, :deciding)
                if effected # the asks taken in before the mark, against the last wake's state
                  if timer&.starts_on_tick # an ask waits, kept as asked, for a wake where the effects' count comes round
                    call "asks_closed" if keeps_last # the wake's last ask is listed: later asks no longer replace it
                    mov :a, abs("effects_tick")
                    beq "effects_decide_waits"
                  end
                  call "effects_decide"
                  label "effects_decide_waits" if timer&.starts_on_tick
                end
                SoundProgram.emit_phase_mark(self, :decided)
                incw direct(WAKES)
                if plays # the plays and stops the blank brought, and the places as they are now
                  call "recordings_heard"
                  call "keep_place_recordings"
                  SoundProgram.emit_phase_mark(self, :recordings_kept)
                end
                mov :a, direct(ASKED_STOPS) # a hold asked: Reference::Player#hold, before the song is caught up with
                and_ :a, imm((HOLDS_FIELD | HELD_BIT) >> 8)
                cmp :a, direct(HOLDS_SEEN)
                beq "frame_held_seen"
                mov direct(HOLDS_SEEN), :a
                and_ :a, imm(HELD_BIT >> 8)
                mov direct(HELD), :a
                label "frame_held_seen"
                if keeps_last # a song asked for after a stop is the last song request: the stop is never heard
                  mov :a, direct(ASKED_SONG)
                  beq "frame_stop_last"
                  mov :a, direct(ASKED_STOPS)
                  and_ :a, imm(STOPS_FIELD >> 8)
                  mov direct(STOPS_SEEN), :a
                  label "frame_stop_last"
                end
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                cmp :a, direct(STOPS_SEEN)
                bne "frame_switch"
                mov :a, direct(ASKED_SONG)
                cmp :a, direct(PLAYING)
                bne "frame_switch"
                jmp "frame_walk"
              end
            end

            def emit_switch(spc, opened, steps, lanes, ends: false, lane_levels: false, timer: false)
              dsp = DSPWrites
              spc.instance_eval do
                label "frame_switch"
                SoundProgram.emit_phase_mark(self, :switching)
                SoundProgram.emit_song_end_looked_at(self) if ends
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                mov direct(STOPS_SEEN), :a
                mov direct(HELD), imm(0) # whatever changes the tune lets it go
                mov direct(STOPPED_SONG), direct(PLAYING)
                mov :a, direct(PLAYING)
                beq "frame_start"
                # The voices the song's parts play on let go, but those an effect holds
                # (Reference::Player#silence_song).
                mov :a, direct(EFFECT_VOICES)
                eor :a, imm(0xFF)
                and_ :a, direct(SONG_VOICES)
                mov direct(BITS), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                (0...dsp::CHANNEL_VOICES.size).each do |voice|
                  bbs direct_bit(EFFECT_VOICES, voice), "frame_silence_kept_#{voice}"
                  mov direct(HOLDERS + voice), imm(0)
                  label "frame_silence_kept_#{voice}"
                end
                mov direct(HELD_COUNT), imm(0)
                SoundProgram.emit_voices_stopped(self) if steps
                if lanes # every place the song's recorded parts hold (Reference::Mixer#release_all_music)
                  SoundProgram.emit_phase_mark(self, :lanes_releasing)
                  call "release_places"
                  call "lanes_unheld" if lane_levels
                  SoundProgram.emit_phase_mark(self, :lanes_released)
                end
                label "frame_start"
                mov direct(PART_COUNT), imm(0)
                mov direct(PLAYING), direct(ASKED_SONG)
                mov :a, direct(PLAYING)
                bne "frame_set_up"
                if ends # no song, so none to count to its end
                  mov abs("song_left_low"), :a
                  mov abs("song_left_high"), :a
                end
                mov direct(TUNE_PLACE), imm(0) # no song, and no part due: a song's opening sets both
                DSPWrites::CHANNEL_VOICES.size.times { |voice| mov direct(SONG_DUE + voice), imm(0) }
                jmp "frame_walk_switched"
                label "frame_set_up"
                dec :a # the song's rank, as its place among the game's (EffectPlan)
                mov :y, :a
                mov :a, abs_y("player_song_places")
                mov direct(TUNE_PLACE), :a
                if ends # the frames it walks before its end, nought for one that comes round
                  mov :a, abs_y("player_song_ends_low")
                  mov abs("song_left_low"), :a
                  mov :a, abs_y("player_song_ends_high")
                  mov abs("song_left_high"), :a
                end
                mov :a, direct(PLAYING) # the song's opening copied in, a byte at a time (opening_bytes)
                dec :a
                mov :y, :a
                opened.each_with_index do |opening, byte|
                  if opening.same
                    mov direct(opening.place), imm(opening.values.first)
                  else
                    mov :a, abs_y("player_opening_#{byte}")
                    mov direct(opening.place), :a
                  end
                end
                mov :a, abs_y("player_opening_voices") # the voices whose parts are due on the song's first frame can change
                or_ :a, direct(VOICES_OPEN)
                mov direct(VOICES_OPEN), :a
                if lanes # the song's recorded parts as it starts, Y still the song
                  SoundProgram.emit_phase_mark(self, :lanes_opening)
                  call "open_lanes"
                  SoundProgram.emit_phase_mark(self, :lanes_opened)
                end
                jmp "frame_walk_switched"

                # frame_switch_logged: the switch's entries, the song stopped and the song started,
                # written once the voices are, so a key-on waits on neither. Nothing is logged
                # between the switch and here, so the log keeps the interpreter's order.
                label "frame_switch_logged"
                mov direct(LOG_LEVEL), imm(0)
                mov :y, direct(STOPPED_SONG)
                beq "frame_switch_none_stopped"
                mov :a, imm(STOPPED)
                call "player_log"
                label "frame_switch_none_stopped"
                mov :y, direct(PLAYING)
                beq "frame_switch_none_started"
                mov :a, imm(STARTED)
                call "player_log"
                label "frame_switch_none_started"
                if timer # the mark's stops byte, which STOPPED_SONG borrowed, is put back: no mark comes before the next wake
                  mov :a, direct(STOPS_SEEN)
                  or_ :a, direct(HOLDS_SEEN)
                  mov direct(ASKED_STOPS), :a
                end
                ret
              end
            end

            # ### A song that plays once
            #
            # A song that plays once (IR::Tunes.plays_once?) ends where it would come round: the
            # interpreter's player walks its last frame and marks it ended
            # (Reference::Player#advance_song_frame), and at the next wake, if the game still names it
            # and has asked for no stop, lets every voice of it go and plays nothing
            # (#switch_to_wanted_song). It stays quiet while the game names it, and anything else the
            # game asks for, a stop or another song, forgets the end.
            #
            # In a game with such a song (CompactSongs#song_ends) a switch reads how many frames the song
            # walks into song_left, nought for one that comes round, and the song's frame counts it down
            # as it walks, never while the song is held (emit_song_frame_counted). At nought the song is
            # at its end, and the program sets SONG_ENDING in PLAYING. The game cannot name that number,
            # so the next wake takes the switch's way, and there the end is looked at
            # (emit_song_end_looked_at) before anything of the switch is done:
            #
            # - The song at its end, and the game still naming it with no stop: a switch to no song, which
            #   lets the song's voices go and logs it stopped, as a stop does, and the song kept in
            #   SONG_ENDED.
            # - Anything else asked as it ends: a switch from it, as from any song.
            # - No song playing, the game naming the one in SONG_ENDED and asking no stop: nothing
            #   changes, and the wake walks on as one that switched nothing.
            # - No song playing and anything else asked: SONG_ENDED forgotten, and a switch.
            #
            # A wake where the asks match what plays never looks, so a game's wakes cost what they did
            # until a switch, and a game with no such song is built as before.
            SONG_ENDING = 0x80

            # The end of a song that plays once looked at as a switch begins (### A song that plays
            # once), in the SPC700 assembler +spc+: on to frame_switch_from_song for a switch, or
            # back to frame_walk where nothing changes.
            def self.emit_song_end_looked_at(spc)
              spc.instance_eval do
                mov :a, direct(PLAYING)
                bmi "frame_switch_ending"
                bne "frame_switch_from_song"
                mov :a, direct(SONG_ENDED) # no song: one that ended, still named?
                beq "frame_switch_from_song"
                cmp :a, direct(ASKED_SONG)
                bne "frame_switch_forget"
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                cmp :a, direct(STOPS_SEEN)
                bne "frame_switch_forget"
                jmp "frame_walk"
                label "frame_switch_ending" # the song walked its last frame at the wake before
                and_ :a, imm(SONG_ENDING - 1)
                mov direct(PLAYING), :a
                cmp :a, direct(ASKED_SONG)
                bne "frame_switch_from_song"
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                cmp :a, direct(STOPS_SEEN)
                bne "frame_switch_from_song"
                mov :a, direct(PLAYING)
                mov direct(SONG_ENDED), :a
                mov direct(ASKED_SONG), imm(0) # a switch to no song
                bra "frame_switch_from_song"
                label "frame_switch_forget"
                mov :a, imm(0)
                mov direct(SONG_ENDED), :a
                label "frame_switch_from_song"
              end
            end

            # The song's frame counted off toward its end, after its parts are walked (### A song that
            # plays once), in the SPC700 assembler +spc+, and SONG_ENDING set in PLAYING at nought.
            # A song that comes round has nought to count and is passed over.
            def self.emit_song_frame_counted(spc)
              spc.instance_eval do
                label "song_frame_counted"
                mov :a, abs("song_left_low")
                bne "song_frame_counted_low"
                mov :a, abs("song_left_high")
                beq "song_frame_end"
                dec :a
                mov abs("song_left_high"), :a
                mov :a, imm(0)
                label "song_frame_counted_low"
                dec :a
                mov abs("song_left_low"), :a
                bne "song_frame_end"
                mov :a, abs("song_left_high")
                bne "song_frame_end"
                mov :a, direct(PLAYING)
                or_ :a, imm(SONG_ENDING)
                mov direct(PLAYING), :a
              end
            end

            # ### A song switched to
            #
            # A driver keeps each song's start ready, so a switch is a copy and not a walk of the song
            # (the SNESdev wiki, "Audio drivers": a driver's song header names each track's start, and
            # the tick that starts it reads only that). Here every part's place, as it stands once its
            # first wait is read and, for a part due on the song's first frame, the commands before its
            # event too (CompactSongs#openings_at), is worked out when the game is built, and the switch
            # copies it in a byte at a time from a table a byte of the place wide, indexed by the
            # song. The voices' work for the first frame is copied too: each voice's part due
            # (SONG_DUE) and its note's row, as voices_songs would leave them, for every voice.
            #
            # Each entry is an OpeningByte.
            def opening_bytes(openings, levels)
              count = [openings.map(&:size).max || 0, SONG_PARTS].min
              voices = DSPWrites::CHANNEL_VOICES.size
              bytes = Hash.new { |all, place| all[place] = Array.new(openings.size, 0) }
              openings.each_with_index do |parts, song|
                bytes[PART_COUNT][song] = parts.size
                bytes[SONG_VOICES][song] = parts.sum { |part| 1 << (part.channel - 1) }
                count.times do |number|
                  part = parts[number]
                  at = PARTS + (number * PART_BYTES)
                  fields = if part
                             [[STREAM, part.stream, 2], [LEFT, part.left, 2], [LEVEL, part.level, 1], [VOICE, part.channel - 1, 1],
                              [STOPPED_PART, 0, 1], [ENVELOPE_SET, part.envelope, 1]]
                           else
                             [[STREAM, 0, 2], [LEFT, 0, 2], [LEVEL, 0, 1], [VOICE, 0, 1], [STOPPED_PART, 0, 1], [ENVELOPE_SET, 0, 1]]
                           end
                  fields.each do |field, value, width|
                    width.times { |byte| bytes[at + field + byte][song] = (value >> (8 * byte)) & 0xFF }
                  end
                  next unless levels

                  bytes[at + WRITTEN][song] = 0
                  bytes[at + OWN_VOLUME][song] = part&.own_volume.to_i
                  2.times { |byte| bytes[at + LOUDNESS_TABLE + byte][song] = (part&.loudness.to_i >> (8 * byte)) & 0xFF }
                end
                voices.times do |voice|
                  bytes[SONG_DUE + voice][song] = 0
                  bytes[SONG_ROW_LOW + voice][song] = 0
                  bytes[SONG_ROW_HIGH + voice][song] = 0
                  bytes[PART_OF_VOICE + voice][song] = 0 if levels
                end
                parts.first(count).each_with_index do |part, number|
                  voice = part.channel - 1
                  bytes[PART_OF_VOICE + voice][song] = number if levels
                  next if part.event.nil?

                  row = part.event == :rest ? 0 : part.event
                  sounds = part.event != :rest && !part.unsounding
                  bytes[SONG_DUE + voice][song] = (PARTS + (number * PART_BYTES)) | (sounds ? SONG_SOUNDS : 0)
                  bytes[SONG_ROW_LOW + voice][song] = row & 0xFF
                  marked = part.unsounding && voice >= DSPWrites::WAVE_VOICE
                  bytes[SONG_ROW_HIGH + voice][song] = (row >> 8) | (marked ? ROW_UNSOUNDING : 0)
                end
              end
              # An address moves as the songs are placed, so it is kept in a table wherever it is: the
              # program is made once before they are placed, and must keep its length.
              fields = levels ? [STREAM, STREAM + 1, LOUDNESS_TABLE, LOUDNESS_TABLE + 1] : [STREAM, STREAM + 1]
              addresses = (0...count).flat_map { |number| fields.map { |field| PARTS + (number * PART_BYTES) + field } }
              bytes.map do |place, values|
                OpeningByte.new(place: place, values: values, same: values.uniq.size == 1 && !(addresses.include?(place) && openings.size > 1))
              end
            end

            # A direct page byte a switch copies in (#opening_bytes): its +place+, its +values+ for
            # each song in the order the player numbers them, and whether it is the +same+ for every
            # song, written as a number with no table.
            OpeningByte = Data.define(:place, :values, :same)

            # The tables #opening_bytes's entries are copied from, a byte a song, and the voices each
            # song's parts due on its first frame play on.
            def emit_opening_tables(spc, opened, openings)
              opened.each_with_index do |opening, byte|
                next if opening.same

                spc.label("player_opening_#{byte}")
                spc.data_bytes(opening.values)
              end
              spc.label("player_opening_voices")
              spc.data_bytes(openings.map { |parts| parts.reject { |part| part.event.nil? }.sum { |part| 1 << (part.channel - 1) } })
            end

            # What the program knows of the songs' recorded parts (CompactSongs, "Recorded parts"):
            # each song's lanes as it starts (+openings+, CompactSongs#lane_openings_at), each song's
            # walk order (+orders+, CompactSongs#walk_orders), where the recorded table is
            # (+recorded_at+), the voice of each place (+voices+, nil for a place no voice plays), the most
            # lanes a song has (+most+), each sound effect's lanes in rank order, the first's number and
            # how many (+effects+, CompactSongs#effect_lanes), and whether the lanes are more than the
            # places, so a note can find none free (+contended+).
            # +envelopes+ are the recorded notes' (CompactSongs#recording_envelopes, nil first), and
            # +cuts+ whether the effects' parts cut their own notes (Audio::Score's +cuts_own_notes+), +glides+
            # whether a recorded note glides, +pans+ whether one pans and +silent+ whether one is heard as a rest
            # (CompactSongs.note_silent?). +loudnesses+ are the loudnesses a song's recorded notes are written at
            # in a game that sets the music volume (CompactSongs#lane_loudnesses), nil in any other.
            LanesAt = Data.define(:rows, :recorded_rows, :openings, :orders, :recorded_at, :voices,
                                  :most, :effects, :contended, :envelopes, :cuts, :glides, :pans,
                                  :silent, :loudnesses) do
              # Whether the rows are few enough that a row's number is a byte, so each field of the
              # pitch and recorded tables is read by it from a table of its own (#emit_row_columns)
              # and not through a pointer worked out from the number three or four times over. A
              # game of more rows keeps the pointer.
              def split_rows? = rows.size <= CompactSongs::TABLED_ROWS

              # Whether a recorded note has an envelope, whether one has a shape, and whether one has
              # the chip's own bytes.
              def enveloped? = envelopes.size > 1
              def shaped? = envelopes.any? { |envelope| envelope&.shape }
              def chip? = envelopes.any? { |envelope| envelope&.chip }

              # Whether a recorded note is walked (CompactSongs::RecordedEnvelope).
              def walks? = envelopes.any? { |envelope| envelope&.walk }

              # The bytes a walked note's samples left are kept in (CompactSongs.walked_bytes).
              def walked_bytes = CompactSongs.walked_bytes(envelopes.filter_map { |envelope| envelope&.walk&.first }.max)

              # Whether a sound effect has a recorded part.
              def effects? = effects.any? { |_, count| count.positive? }

              # Every lane, the songs' and the effects'.
              def count = most + effects.sum(&:last)

              # Whether a song has a recorded part.
              def songs? = most.positive?

              # Whether a place has no voice.
              def voiceless? = voices.any?(&:nil?)

              # Whether the song's lanes play at the music volume (### Recorded parts).
              def levels? = !loudnesses.nil?

              # Whether each place keeps where its note sits: for its shape, or for a new music volume.
              def places_pan? = pans && (shaped? || levels?)
            end

            # ### The sound unit's own timer
            #
            # A game whose sound driver names a timer (`sound_driver interrupts_per_second:`) wakes the
            # program on timer 0 of the sound unit instead of at the blank's mark. Timers 0 and 1 count
            # 8000 a second and a wake comes each time the count reaches the divider written to the
            # timer's target register (fullsnes, "SNES APU SPC700 I/O Ports", $FA and $FD). The first
            # mark starts the timer, so the first wake is one period after the first blank, where the
            # interpreter's is (IR::SoundTimeline#first_wake). The blank's mark only hands over what
            # the pass asked for; the next wake picks it up (Reference::SoundProgram, "The order at one
            # moment").
            TIMER_COUNTS_A_SECOND = Console::SNESHardware::SOUND_TIMER_COUNTS_A_SECOND
            MOST_TIMER_TARGET = Console::SNESHardware::SOUND_TIMER_MOST_COUNTS

            # The timer a program wakes on: the divider timer 0 counts to between two wakes (+target+), and
            # what the effects' tempo count adds each wake, in 65536ths of a tick (+effect_step+,
            # IR::Tunes.effect_tempo_step), a whole tick or more where the driver names no tempo for them.
            #
            # With +on_song_tempo+ (`effects_tempo: :song`) the effects tick on the song's count, and +effect_step+ is
            # not used.
            #
            # +shape_step+ is what the count of the shapes' frames adds a wake (Audio::ShapeClock), nil
            # where a wake is one frame of them.
            #
            # +at_once+ is the most effects of no group running at once (`sound_driver effects_at_once:`), nil for no cap.
            TimerClock = Data.define(:target, :effect_step, :song_steps, :starts_on_tick, :count_at_song_start, :first_start, :silent_stops,
                                     :on_song_tempo, :at_once, :shape_step) do
              # Can a song's start make a wake tick the effects that the wake before did not expect
              # to?
              def song_start_can_add_tick? = counts_effects? && (on_song_tempo || !count_at_song_start.nil?)

              # Can a wake not tick the effects when the one before expected it to? A silent tune
              # stops the ticks, and a song's start can set the count back.
              def tick_can_miss_its_forecast? = counts_effects? && (silent_stops || song_start_can_add_tick?)

              # Whether the effects have a count of ticks, either their own or the song's: a driver that names no
              # tempo for them ticks them on every wake and keeps none.
              def counts_effects? = on_song_tempo || effect_step < IR::Tunes::CLOCK_MODULUS
            end

            # Where a driver that names its first wake (`first_wake_at:`) has the timer start: the number of the
            # mark that starts it (+mark+, the blank it comes at) and the counts of the timer to its first wake
            # (+counts+, at most MOST_TIMER_TARGET), which the program writes as the timer's divider until that
            # wake and then sets to the rate's.
            FirstStart = Data.define(:mark, :counts)

            # The timer that gives +program+'s driver its rate, or nil for a game whose driver names
            # no timer, or whose rate no divider of timer 0 gives (so the game keeps the console's own
            # player, Lowering::Sound.sound_program?).
            def self.timer_clock(program)
              rate = IR::Tunes.effect_interrupt_rate(program) or return nil
              target = Rational(TIMER_COUNTS_A_SECOND) / Rational(rate)
              return unless target.denominator == 1 && target.between?(1, MOST_TIMER_TARGET)

              placed = first_start(program)
              return if placed == :unplaceable

              clock = TimerClock.new(target: target.to_i, effect_step: IR::Tunes.effect_tempo_step(program) || IR::Tunes::CLOCK_MODULUS,
                                     song_steps: song_steps(program, rate), starts_on_tick: IR::Tunes.effects_start_on_tick?(program),
                                     count_at_song_start: IR::Tunes.effect_count_at_song_start(program), first_start: placed,
                                     silent_stops: IR::Tunes.silent_music_stops_ticks?(program) && SNES::Music.follows_level?(program),
                                     on_song_tempo: IR::Tunes.effects_on_tune_tempo?(program), at_once: IR::Tunes.effects_at_once(program),
                                     shape_step: (program.described_console.sound_shape_step(rate) if IR::Tunes.steps_by_frame?(program)))
              # Effects of more than one tempo share no count and tick on every wake (Audio::SoundDriver,
              # "The settings that name a count"), so an ask has no later tick to wait for.
              clock.counts_effects? ? clock : clock.with(starts_on_tick: false)
            end

            # The FirstStart of +program+'s driver, or nil where it names no first wake. The timer starts at the
            # last mark before the moment, so its counts to the first wake are between one and the divider
            # limit. A moment before the first mark's timer can reach is no first start (nil: the game keeps
            # the console's own player, as with a rate no divider gives).
            def self.first_start(program)
              moment = IR::Tunes.first_wake_at(program) or return nil
              console = program.described_console
              frame = Rational(console.cycles_a_frame, console.cycles_a_second)
              mark = (Rational(moment) / frame).ceil - 1
              counts = ((Rational(moment) - (mark * frame)) * TIMER_COUNTS_A_SECOND).round
              return :unplaceable unless mark.between?(1, 255) && counts.between?(1, MOST_TIMER_TARGET)

              FirstStart.new(mark: mark, counts: counts)
            end

            # What the song count adds a wake while each song plays, by the song's place among the declared songs
            # counted from 1 (the byte PLAYING holds) and nought for none, in 65536ths of a tick: the step of its
            # first stretch of tempo (IR::Tunes.song_wake_steps). Nil where no song is played but the effects.
            def self.song_steps(program, rate)
              songs = IR::Tunes.declared_songs(program)
              effects = IR::Tunes.effects(program)
              return nil if songs.all? { |song| effects.include?(song.name) }

              # The first is for no song: nothing, or with `effects_tempo: :song` the effects' own
              # step, which the count adds before any song (a whole count does not fit, and is
              # nought here).
              own = IR::Tunes.effect_tempo_step(program).to_i
              none = IR::Tunes.effects_on_tune_tempo?(program) ? own % IR::Tunes::CLOCK_MODULUS : 0
              [none] + songs.map { |song| IR::Tunes.song_wake_steps(song, rate).first.last }
            end

            # The LanesAt of +songs+ (CompactSongs) laid out from +origin+; nil where no song has a
            # recorded part.
            def self.lanes_at(songs, origin)
              return unless songs.lanes?

              refuse_too_many_lanes!(songs)
              LanesAt.new(rows: songs.rows, recorded_rows: songs.recorded_rows,
                          openings: songs.lane_openings_at(origin), orders: songs.walk_orders,
                          recorded_at: songs.recorded_at(origin),
                          voices: Array.new(songs.places) { |place| songs.recording_voices[place] }, most: songs.most_lanes,
                          effects: songs.effect_lanes, contended: songs.contended?, envelopes: songs.recording_envelopes, cuts: songs.effects_cut_notes?,
                          glides: songs.glides?, pans: songs.pans?, silent: songs.any_silent_notes?, loudnesses: songs.lane_loudnesses)
            end

            # A game of more lanes than a script's event names, or of more envelopes than a byte numbers, is
            # built again on the console's own player (SNES#settings_after).
            def self.refuse_too_many_lanes!(songs)
              if songs.all_lanes > CompactSongs::EVENT_LANE
                raise Sound::TooBig, "This game's sound effects do not fit in the Super Nintendo's sound program. The program has room " \
                                     "for #{CompactSongs::EVENT_LANE} parts that play a recording, in one song and in all the sound " \
                                     "effects. This game has #{songs.all_lanes}. To fix this, use fewer of these parts."
              end
              if songs.recording_envelopes.size > 0x100
                raise Sound::TooBig, "This game's songs do not fit in the Super Nintendo's sound program. The program has room for 255 " \
                                     "different envelopes and gliding notes of recordings. This game has " \
                                     "#{songs.recording_envelopes.size - 1}. To fix this, use fewer of them."
              end
              refuse_too_many_loudnesses!(songs)
            end

            # The most loudnesses a song's recorded notes are written at in a game that sets the music volume,
            # nought among them: a row of the loudness tables each, which one byte reaches (#lane_level_tables).
            MOST_LOUDNESSES = 0x100 / (IR::Tunes::FULL_LEVEL + 1)

            # A game whose songs' recorded notes are written at more loudnesses than the program's tables hold, in
            # a game that sets the music volume, is built again on the console's own player (SNES#settings_after).
            def self.refuse_too_many_loudnesses!(songs)
              count = songs.lane_loudnesses&.size.to_i
              return if count <= MOST_LOUDNESSES

              raise Sound::TooBig, "This game's songs do not fit in the Super Nintendo's sound program. The program has room for " \
                                   "#{MOST_LOUDNESSES - 1} different volumes of notes that play a recording, in a game that sets " \
                                   "the music volume. This game has #{count - 1}. To fix this, use fewer volumes."
            end

            # The places free as the program starts (### Recorded parts): PLACES_HELD and PLACES_OWNER
            # set to nought, and NOTES_DROPPED. The ring is not: a reader reads a wake's row only once that wake has
            # written it. Kept short, as the console's first command waits on it.
            def self.emit_places_start(spc)
              spc.instance_eval do
                mov :a, imm(0)
                mov :x, imm((MOST_PLACES * 3) + 2)
                label "places_start"
                dec :x
                mov abs_x(OWNERS_KEPT), :a
                bne "places_start"
              end
            end

            # The recorded parts' routines (### Recorded parts), +rows_at+ the pitch table and +lanes+ a
            # LanesAt. Those a wake's key-ons wait on:
            #
            # - release_places: every place given back, its voice keyed off (Reference::Mixer#release_all_music);
            # - open_lanes: Y the song's number less one, its walk order and what each of its lanes plays on
            #   its first frame;
            # - play_lanes: the lanes' frame, with the voices' work: what each lane plays this wake, the
            #   effects' (#emit_effect_lanes) among them, each note keyed on as its voice is written, and then
            #   finish_lanes;
            # - song_lanes: the song's lanes' frame;
            # - lane_play: X a lane and A what it plays (LANE_PLAYS_NOTE and the rest), as it is ready: its
            #   note's place found and its voice written, or its place given back
            #   (Reference::Player#play_recorded_note).
            #
            # Those after the key-ons:
            #
            # - open_lanes_rest: the rest of each lane as the song starts;
            # - finish_lanes: for each lane that played (lanes_listed), its log entry kept for the walk and its
            #   place's note's frames, envelope and level set;
            # - write_lane_log: a lane's log entry logged, in the walk;
            # - keep_place_recordings: the places' recordings copied into the ring for this wake (PLACES_KEPT_AT);
            # - count_places_off: each place's frames counted off, and one whose recording has run out
            #   given back (Reference::Mixer#mix_voice), as the mix does before the next wake;
            # - prepare_lanes: each of the song's lanes due at the next wake read ahead (read_lane) and
            #   made ready (prepare_note).
            def emit_lanes(spc, rows_at, lanes, timer: nil)
              places = lanes.voices.size
              emit_song_lanes(spc, lanes, timer: timer) if lanes.songs?
              emit_lane_playing(spc, lanes)
              emit_lanes_finished(spc, lanes)
              emit_note_prepared(spc, rows_at, lanes)
              spc.instance_eval do
                # write_lane_log, A a lane, in the walk: the entry its frame kept logged, and forgotten. At the
                # music volume, a song's lane's is followed by its loudness (lane_logged_loudness), and the lane
                # is listed in the held order the first time (relevel_lanes).
                if lanes.levels?
                  label "write_lane_log"
                  cmp :a, imm(lanes.most)
                  bcs "write_lane_log_entry" # an effect's
                  mov :x, :a
                  mov :a, abs_x("lane_log_what")
                  beq "write_lane_log_none"
                  mov :a, :x
                  call "write_lane_log_entry"
                  mov :a, abs_x("lane_in_held_order")
                  bne "write_lane_log_listed"
                  mov :a, imm(1)
                  mov abs_x("lane_in_held_order"), :a
                  mov :y, direct(HELD_COUNT)
                  mov :a, :x
                  or_ :a, imm(HELD_LANE)
                  mov abs_y("held_order"), :a
                  inc direct(HELD_COUNT)
                  label "write_lane_log_listed"
                  mov :a, abs_x("lane_heard")
                  jmp "lane_logged_loudness" # it returns from there
                end
                label(lanes.levels? ? "write_lane_log_entry" : "write_lane_log")
                mov :y, :a
                mov :a, abs_y("lane_log_what")
                beq "write_lane_log_none"
                push :a
                mov :a, abs_y("lane_log_level")
                mov direct(LOG_LEVEL), :a
                mov :a, imm(0)
                mov abs_y("lane_log_what"), :a
                mov :a, abs_y("lane_log_row")
                mov :y, :a
                pop :a
                jmp "player_log" # it returns from there
                label "write_lane_log_none"
                ret
              end
              emit_places_kept(spc, lanes)
              emit_places_counted(spc, lanes)
              emit_blank_mixed(spc, lanes) if timer
              emit_effect_lanes(spc, lanes, ticks_gated: !!timer&.counts_effects?) if lanes.effects?
              emit_place_shapes(spc, lanes) if lanes.shaped?
              emit_lane_glide(spc, lanes) if lanes.glides
              emit_lane_levels(spc, lanes) if lanes.levels?
              raise ArgumentError, "more places than the program keeps" if places > MOST_PLACES
              raise ArgumentError, "no song" if lanes.songs? && lanes.openings.empty?
            end

            # What a lane plays at a wake, in lane_due: nought for nothing, CompactSongs::GLIDE or
            # GLIDE_LOUD for a note that glides, or CompactSongs::SILENT for one heard as a rest.
            LANE_PLAYS_NOTE = 1
            LANE_PLAYS_REST = 2

            # play_lanes and lane_play (#emit_lanes). Each note is keyed on as soon as its voice is written:
            # the voice can be sounding a note it takes over, which is heard at the new one's pitch until
            # then. KON is looked at every other sample (fullsnes, "KON"), far nearer than two notes' work
            # is. KOFF's bits of the recordings' voices are clear through the frame, so a key-on is one
            # write: a voice keyed off goes on releasing with its bit clear, as KOFF only starts that
            # (fullsnes, "KOFF"). LANES_OFF holds what they are to be, the frame's own key-offs with them,
            # and is written at its end.
            def emit_lane_playing(spc, lanes)
              dsp = DSPWrites
              spc.instance_eval do
                label "play_lanes"
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                mov direct(LANES_OFF), :a
                and_ :a, imm(~lanes.voices.compact.sum { |voice| 1 << voice } & 0xFF)
                mov direct(Sound::DSP_DATA), :a
                mov direct(LANES_LISTED), imm(0)
                mov :a, abs("places_free")
                mov direct(LANES_FREE), :a
                call lanes.effects? ? "play_effect_lanes" : "song_lanes"
                SoundProgram.emit_phase_mark(self, :lane_walked)
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov direct(Sound::DSP_DATA), direct(LANES_OFF)
                SoundProgram.emit_phase_mark(self, :lanes_keyed)
                mov :a, direct(LANES_FREE)
                mov abs("places_free"), :a
                if lanes.songs? && lanes.levels?
                  SoundProgram.emit_phase_mark(self, :places_relevelling)
                  call "relevel_places"
                  SoundProgram.emit_phase_mark(self, :places_relevelled)
                end
                call "open_lanes_rest" if lanes.songs?
                call "finish_lanes"
                SoundProgram.emit_phase_mark(self, :lanes_finished)
                ret

                label "lane_play"
                cmp :a, imm(LANE_PLAYS_NOTE)
                beq "lane_note"
                cmp :a, imm(LANE_PLAYS_REST)
                beq "lane_rest"
                if lanes.silent # a note heard as a rest gives its place back as one does
                  cmp :a, imm(CompactSongs::SILENT)
                  beq "lane_rest"
                end
                lanes.glides ? jmp("lane_glide") : ret

                label "lane_rest"
                SoundProgram.emit_own_place(self, lanes, "lane_rest_none")
                if lanes.shaped? # a note with a shape falls away on its place
                  call "place_released"
                  bcs "lane_listed"
                end
                mov :a, imm(0)
                mov abs_y(PLACES_HELD), :a
                mov abs_y(PLACES_OWNER), :a
                mov :a, abs_y("place_bits")
                tset1 abs(LANES_FREE)
                mov :a, abs_y("place_voice_bits")
                tset1 abs(LANES_OFF)
                # The lane played: listed for finish_lanes.
                label "lane_listed"
                mov :y, direct(LANES_LISTED)
                mov :a, :x
                mov abs_y("lanes_listed"), :a
                inc direct(LANES_LISTED)
                ret
                label "lane_rest_none"
                if lanes.effects? # an effect's rest is heard only where its part has a place to give back
                  cmp :x, imm(lanes.most)
                  bcs "lane_unheard"
                end
                bra "lane_listed"
                label "lane_unheard"
                mov :a, imm(0)
                mov abs_x("lane_due"), :a
                ret

                label "lane_note"
                SoundProgram.emit_lane_place_found(self, lanes)
                label "lane_note_placed" # Y its place
                mov :a, direct(LANE_OWNER)
                mov abs_y(PLACES_HELD), :a # held: finish_lanes says what it sounds
                mov abs_y(PLACES_OWNER), :a
                if lanes.contended
                  mov :a, direct(RANK)
                  mov abs_y("place_ranks"), :a
                end
                if lanes.shaped?
                  mov :a, abs_x("lane_phase") # SHAPE_CLIMBING, or nought for a note with no shape
                  mov abs_y("place_phase"), :a
                  mov :a, imm(0xFF)
                  mov abs_y("place_fall"), :a
                end
                mov :a, :y
                mov abs_x("lane_place"), :a
                if lanes.songs? && lanes.levels?
                  mov :a, imm(0)
                  mov abs_y("place_relevel_loudness"), :a # its note's voice is written, not told the old level
                end
                mov :a, abs_y("place_voice_registers") # its voice: the volume, the pitch, the recording, its envelope
                if lanes.voiceless?
                  bpl "lane_note_voiced"
                  jmp "lane_listed" # a place with no voice: held, and heard by nobody
                  label "lane_note_voiced"
                end
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, abs_x("lane_volume")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov :a, abs_x("lane_volume_right") if lanes.pans
                mov direct(Sound::DSP_DATA), :a
                %w[pitch_low pitch_high source].each do |field|
                  inc direct(Sound::DSP_ADDRESS)
                  mov :a, abs_x("lane_#{field}")
                  mov direct(Sound::DSP_DATA), :a
                end
                if lanes.chip?
                  %w[adsr1 adsr2 gain].each do |field|
                    inc direct(Sound::DSP_ADDRESS)
                    mov :a, abs_x("lane_#{field}")
                    mov direct(Sound::DSP_DATA), :a
                  end
                else
                  inc direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), imm(dsp::ADSR_OFF)
                  inc direct(Sound::DSP_ADDRESS)
                  inc direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), imm(dsp::FIXED_TOP)
                end
                mov :a, abs_y("place_voice_bits") # its key-off's bit is clear already, then key-on (DSPWrites.key_on)
                tclr1 abs(LANES_OFF) # the direct page is page 0
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_ON)
                mov direct(Sound::DSP_DATA), :a
                jmp "lane_listed"
              end
            end

            # In the SPC700 assembler +spc+, X a lane: LANE_OWNER its owner's number, and in Y the place
            # sounding its note. A lane sounds one note at most, on the place its last note took
            # (lane_place), so only that place is looked at; where it is another's by now, or the note is
            # falling away (Reference::Mixer#sounding_slot), the code goes on at +none+; where that note has
            # no shape, at +flat+ where it is given.
            def self.emit_own_place(spc, lanes, none, flat: nil)
              spc.instance_eval do
                mov direct(LANE_OWNER), :x
                inc direct(LANE_OWNER)
                mov :a, abs_x("lane_place")
                mov :y, :a
                mov :a, abs_y(PLACES_OWNER)
                cmp :a, direct(LANE_OWNER)
                bne none
                next unless lanes.shaped?

                mov :a, abs_y("place_phase")
                beq flat if flat
                cmp :a, imm(SHAPE_FALLING)
                bcs none
              end
            end

            # In lane_note, X the lane: the place its note takes, in Y at lane_note_placed. Its own place,
            # still sounding its note, is taken over; where that note has a shape it falls away there
            # instead, and the note takes the first free, or the quietest falling away, the first as
            # quiet (Reference::Mixer#quietest_releasing_slot), or the place of the lowest rank below its
            # own, the first of those that rank the same (Reference::Mixer#lowest_ranked_slot_below), or
            # else is not heard, and is counted.
            #
            # place_fall is each place's level where its note is falling away and $FF where not, set as
            # the wake before ends (count_places_off), so the quietest is found with one compare a
            # place, from the last back to the first. A note falling away at $FF itself was let go of
            # at this wake: those are looked for by their phase, where no place is quieter.
            def self.emit_lane_place_found(spc, lanes)
              places = lanes.voices.size
              spc.instance_eval do
                if lanes.cuts && lanes.shaped? # an effect's part that cuts its own notes takes its place whatever it holds
                  cmp :x, imm(lanes.most)
                  bcc "lane_note_own"
                  SoundProgram.emit_own_place(self, lanes, "lane_note_owned_any")
                  label "lane_note_owned_found"
                  jmp "lane_note_placed"
                  label "lane_note_owned_any" # Reference::Mixer#owned_slot
                  mov :a, direct(LANE_OWNER)
                  places.times do |place|
                    mov :y, imm(place)
                    cmp :a, abs(PLACES_OWNER + place)
                    beq "lane_note_owned_found"
                  end
                  jmp "lane_note_find"
                  label "lane_note_own"
                end
                SoundProgram.emit_own_place(self, lanes, "lane_note_find", flat: ("lane_note_over" if lanes.shaped?))
                if lanes.shaped?
                  mov :a, imm(SHAPE_FALLING) # as place_released
                  mov abs_y("place_phase"), :a
                  mov :a, abs_y("place_level")
                  mov abs_y("place_fall"), :a
                  bra "lane_note_find"
                  label "lane_note_over"
                end
                jmp "lane_note_placed"
                label "lane_note_find"
                places.times { |place| bbs direct_bit(LANES_FREE, place), "lane_note_free_#{place}" }
                jmp "lane_note_none_free"
                places.times do |place|
                  label "lane_note_free_#{place}"
                  mov :y, imm(place)
                  clr1 direct_bit(LANES_FREE, place)
                  jmp "lane_note_placed"
                end
                label "lane_note_none_free"
                if lanes.shaped?
                  mov :a, imm(0xFE)
                  mov :y, imm(0xFF)
                  (places - 1).downto(0) do |place|
                    cmp :a, abs("place_fall_#{place}")
                    bcc "lane_note_not_quieter_#{place}"
                    mov :a, abs("place_fall_#{place}")
                    mov :y, imm(place)
                    label "lane_note_not_quieter_#{place}"
                  end
                  cmp :y, imm(0xFF)
                  bne "lane_note_fallen"
                  places.times do |place|
                    mov :y, imm(place)
                    mov :a, abs("place_phase_#{place}")
                    cmp :a, imm(SHAPE_FALLING)
                    bcs "lane_note_fallen"
                  end
                  bra "lane_note_none_falling"
                  label "lane_note_fallen"
                  jmp "lane_note_placed"
                  label "lane_note_none_falling"
                end
                if lanes.contended
                  mov :y, imm(0xFF)
                  mov :a, direct(RANK)
                  beq "lane_note_none_below" # nothing ranks below nought
                  dec :a
                  (places - 1).downto(0) do |place|
                    cmp :a, abs("place_ranks_#{place}")
                    bcc "lane_note_not_below_#{place}"
                    mov :a, abs("place_ranks_#{place}")
                    mov :y, imm(place)
                    label "lane_note_not_below_#{place}"
                  end
                  label "lane_note_none_below"
                  cmp :y, imm(0xFF)
                  bne "lane_note_placed"
                  inc abs(NOTES_DROPPED)
                  bne "lane_note_dropped"
                  inc abs(NOTES_DROPPED + 1)
                  label "lane_note_dropped"
                end
                jmp "lane_unheard" # none: never, where the lanes are no more than the places
              end
            end

            # finish_lanes (#emit_lanes): each lane listed, its log entry kept for the walk (lane_log_what,
            # its row and its level, by the lane), and for a note its place's recording, frames and
            # envelope, its loudness and the level its shape starts at. The place is the lane's still: the
            # lanes play by rank, highest first, and a note takes only a place free, falling away or
            # ranked below its own, so none takes one a lane took before it in the same frame.
            def emit_lanes_finished(spc, lanes)
              spc.instance_eval do
                label "finish_lanes"
                mov :a, direct(LANES_LISTED)
                bne "finish_lane"
                ret
                label "finish_lane"
                dec direct(LANES_LISTED)
                mov :y, direct(LANES_LISTED)
                mov :a, abs_y("lanes_listed")
                mov :x, :a
                mov :a, abs_x("lane_due")
                mov direct(SOUNDS), :a
                mov :a, imm(0)
                mov abs_x("lane_due"), :a
                if lanes.levels? # a song's lane: the loudness its part holds now, nought for a rest
                  if lanes.effects?
                    cmp :x, imm(lanes.most)
                    bcs "finish_lane_held"
                  end
                  mov :a, direct(SOUNDS)
                  cmp :a, imm(LANE_PLAYS_REST)
                  beq "finish_lane_unheld"
                  if lanes.silent
                    cmp :a, imm(CompactSongs::SILENT)
                    beq "finish_lane_unheld"
                  end
                  mov :a, abs_x("lane_loud")
                  bra "finish_lane_loudness"
                  label "finish_lane_unheld"
                  mov :a, imm(0)
                  label "finish_lane_loudness"
                  mov abs_x("lane_heard"), :a
                  label "finish_lane_held"
                end
                mov :a, direct(SOUNDS)
                cmp :a, imm(LANE_PLAYS_REST)
                bne "finish_lane_note"
                mov :a, imm(0)
                mov abs_x("lane_log_row"), :a
                mov :a, abs_x("lane_level")
                mov abs_x("lane_log_level"), :a
                mov :a, imm(LANE_LOGGED | RESTED)
                bra "finish_lane_logged"
                label "finish_lane_note"
                cmp :a, imm(LANE_PLAYS_NOTE)
                mov :a, abs_x("lane_level")
                beq "finish_lane_level"
                mov :a, imm(0) # a glide's is logged with no level
                label "finish_lane_level"
                mov abs_x("lane_log_level"), :a
                mov :a, abs_x("lane_row_low")
                mov direct(ROW), :a
                mov abs_x("lane_log_row"), :a
                mov :a, abs_x("lane_row_high")
                mov direct(ROW + 1), :a
                beq "finish_lane_low"
                mov :a, imm(NOTE_HIGH_ROW)
                label "finish_lane_low"
                or_ :a, imm(LANE_LOGGED)
                label "finish_lane_logged"
                mov direct(BITS), :a # and its number, or for an effect's nought
                mov :a, :x
                if lanes.effects?
                  cmp :x, imm(lanes.most)
                  bcc "finish_lane_numbered"
                  mov :a, imm(0)
                  label "finish_lane_numbered"
                end
                or_ :a, direct(BITS)
                mov abs_x("lane_log_what"), :a
                mov :a, direct(SOUNDS)
                cmp :a, imm(LANE_PLAYS_REST)
                if lanes.silent # a note heard as a rest is logged as a note and has no place
                  beq "finish_lane_rested"
                  cmp :a, imm(CompactSongs::SILENT)
                end
                bne "finish_lane_place"
                label "finish_lane_rested"
                jmp "finish_lanes"
                label "finish_lane_place"
                mov :a, abs_x("lane_level")
                mov direct(BITS), :a # its loudness
                mov :a, abs_x("lane_place")
                if lanes.places_pan? # and where it sits, for its shape or a new music volume
                  mov :y, :a
                  mov :a, abs_x("lane_pan")
                  mov abs_y("place_pan"), :a
                  mov :a, :y
                end
                mov :x, :a
                mov :y, direct(ROW) if lanes.split_rows?
                SoundProgram.emit_recorded_row_found(self, lanes) unless lanes.split_rows?
                if lanes.glides
                  mov :a, direct(SOUNDS)
                  cmp :a, imm(LANE_PLAYS_NOTE)
                  bne "finish_lane_glide"
                end
                if lanes.split_rows? # the row's number is a byte: each field is read by it
                  mov :a, abs_y("row_frames_low")
                  mov abs_x("place_frames_low"), :a
                  mov :a, abs_y("row_frames_high")
                  mov abs_x("place_frames_high"), :a
                  mov :a, abs_y("row_recording")
                  mov abs_x(PLACES_HELD), :a
                  if lanes.enveloped?
                    mov :a, abs_y("row_envelope")
                    mov abs_x("place_envelope"), :a
                    mov :y, :a
                  end
                else
                  mov :y, imm(0)
                  mov :a, direct_ind_y(READ_AT)
                  mov abs_x("place_frames_low"), :a
                  inc :y
                  mov :a, direct_ind_y(READ_AT)
                  mov abs_x("place_frames_high"), :a
                  inc :y
                  mov :a, direct_ind_y(READ_AT)
                  mov abs_x(PLACES_HELD), :a
                  if lanes.enveloped?
                    inc :y
                    mov :a, direct_ind_y(READ_AT)
                    mov abs_x("place_envelope"), :a
                    mov :y, :a
                  end
                end
                if lanes.walks?
                  lanes.walked_bytes.times do |byte|
                    mov :a, abs_y("envelope_length_#{byte}")
                    mov abs_x("place_left_#{byte}"), :a
                  end
                  ADVANCE_BYTES.times do |byte|
                    mov :a, abs_y("envelope_advance_#{byte}")
                    mov abs_x("place_advance_#{byte}"), :a
                  end
                end
                if lanes.shaped?
                  mov :a, direct(BITS)
                  mov abs_x("place_loudness"), :a
                  mov :a, abs_y("envelope_flat") # at nothing, or full
                  mov abs_x("place_level"), :a
                end
                jmp "finish_lanes"
                next unless lanes.glides

                label "finish_lane_glide" # how far it reads a frame from here
                if lanes.walks?
                  if lanes.split_rows?
                    mov :a, abs_y("row_envelope")
                  else
                    mov :y, imm(3)
                    mov :a, direct_ind_y(READ_AT)
                  end
                  mov :y, :a
                  ADVANCE_BYTES.times do |byte|
                    mov :a, abs_y("envelope_advance_#{byte}")
                    mov abs_x("place_advance_#{byte}"), :a
                  end
                end
                jmp "finish_lanes"
              end
            end

            # READ_AT set to the row ROW's place in the recorded table, three bytes a row or four where
            # notes have envelopes, in the SPC700 assembler +spc+. A and Y are lost.
            def self.emit_recorded_row_found(spc, lanes)
              spc.instance_eval do
                movw :ya, direct(ROW)
                addw :ya, direct(ROW)
                addw :ya, direct(ROW)
                addw :ya, direct(ROW) if lanes.enveloped?
                mov direct(READ_AT), imm(lanes.recorded_at & 0xFF)
                mov direct(READ_AT + 1), imm(lanes.recorded_at >> 8)
                addw :ya, direct(READ_AT)
                movw direct(READ_AT), :ya
              end
            end

            # prepare_note, X a lane whose note's row is ROW and whose level lane_level holds: what its
            # voice will be told, kept by the lane, its volume (on the first frame of its shape), its
            # pitch, its source and its envelope bytes, so lane_note only writes them. WORK, READ_AT and BITS
            # are lost.
            def emit_note_prepared(spc, rows_at, lanes)
              spc.instance_eval do
                label "prepare_note"
                mov :a, direct(ROW)
                mov abs_x("lane_row_low"), :a
                mov :a, direct(ROW + 1)
                mov abs_x("lane_row_high"), :a
                if lanes.split_rows? # a row's number is a byte: each field is read by it
                  mov :y, direct(ROW)
                  %w[pitch_low pitch_high source].each do |field|
                    mov :a, abs_y("row_#{field}")
                    mov abs_x("lane_#{field}"), :a
                  end
                  if lanes.shaped? || lanes.chip?
                    mov :a, abs_y("row_envelope")
                    mov :y, :a
                  end
                else
                  movw :ya, direct(ROW)
                  addw :ya, direct(ROW)
                  addw :ya, direct(ROW)
                  mov direct(WORK), imm(rows_at & 0xFF)
                  mov direct(WORK + 1), imm(rows_at >> 8)
                  addw :ya, direct(WORK)
                  movw direct(WORK), :ya
                  mov :y, imm(0)
                  %w[pitch_low pitch_high source].each_with_index do |field, at|
                    inc :y if at.positive?
                    mov :a, direct_ind_y(WORK)
                    mov abs_x("lane_#{field}"), :a
                  end
                  if lanes.shaped? || lanes.chip?
                    SoundProgram.emit_recorded_row_found(self, lanes)
                    mov :y, imm(3)
                    mov :a, direct_ind_y(READ_AT)
                    mov :y, :a
                  end
                end
                if lanes.chip?
                  %w[adsr1 adsr2 gain].each do |field|
                    mov :a, abs_y("envelope_#{field}")
                    mov abs_x("lane_#{field}"), :a
                  end
                end
                if lanes.shaped?
                  mov :a, abs_y("envelope_shaped")
                  mov abs_x("lane_phase"), :a
                  mov :a, abs_y("envelope_first") # its first frame's level, or full for a note its voice shapes
                  mov abs_x("lane_first"), :a if lanes.levels?
                end
                SoundProgram.emit_lane_volume(self, lanes, "prepare_note")
                next unless lanes.levels?

                # prepare_volume, X a song's lane: its volume worked out again from lane_level, as prepare_note
                # works it out, at a level the music volume has moved to since (relevel_lanes).
                label "prepare_volume"
                mov :a, abs_x("lane_first") if lanes.shaped?
                SoundProgram.emit_lane_volume(self, lanes, "prepare_volume")
              end
            end

            # In the SPC700 assembler +spc+, X a lane and, where a recorded note has a shape, A its first
            # frame's level: what its voice is told of its volume, kept by the lane, its loudness
            # (lane_level) at that level and, where notes pan, each side's apart; then a return. Its labels
            # start +prefix+.
            def self.emit_lane_volume(spc, lanes, prefix)
              spc.instance_eval do
                if lanes.shaped?
                  cmp :a, imm(0xFF) # full, for a note its voice shapes
                  beq "#{prefix}_full"
                  mov :y, :a
                  mov :a, abs_x("lane_level")
                  mul :ya
                  mov :a, :y
                  bra "#{prefix}_volume"
                  label "#{prefix}_full"
                end
                mov :a, abs_x("lane_level")
                label "#{prefix}_volume"
                mov abs_x("lane_volume"), :a
                if lanes.pans # its left side's, and its right's
                  mov direct(BITS), :a
                  mov :a, abs_x("lane_pan")
                  beq "#{prefix}_middle"
                  SoundProgram.emit_far_scale(self)
                  bcs "#{prefix}_left"
                  SoundProgram.emit_far_side(self, BITS)
                  mov abs_x("lane_volume_right"), :a
                  ret
                  label "#{prefix}_left"
                  SoundProgram.emit_far_side(self, BITS)
                  mov abs_x("lane_volume"), :a
                  label "#{prefix}_middle"
                  mov :a, direct(BITS)
                  mov abs_x("lane_volume_right"), :a
                end
                ret
              end
            end

            # In the SPC700 assembler +spc+, A a pan that is not the middle's (CompactSongs.lane_pan): in Y what the
            # far side's loudness is scaled by, four times its share of SHARE_FULL so out of 256, and the carry set
            # where that side is the left.
            def self.emit_far_scale(spc)
              spc.instance_eval do
                asl :a
                and_ :a, imm(0xFC)
                mov :y, :a
              end
            end

            # ...and then in A the loudness in the direct page at +loudness+ as the far side hears it, to the
            # nearest step (Audio::Pan); Y and the carry are lost.
            def self.emit_far_side(spc, loudness)
              spc.instance_eval do
                mov :a, direct(loudness)
                mul :ya
                asl :a # the half that rounds up
                mov :a, :y
                adc :a, imm(0)
              end
            end

            # In the SPC700 assembler +spc+, with DSP_ADDRESS at a voice's left volume and A its note's pan, not the
            # middle's: both volumes written, of the loudness in the direct page at +loudness+. Y is kept.
            # +left+ is a label of its own.
            def self.emit_panned_sides(spc, loudness, left)
              spc.instance_eval do
                push :y
                SoundProgram.emit_far_scale(self)
                bcs left
                SoundProgram.emit_far_side(self, loudness)
                pop :y
                mov direct(Sound::DSP_DATA), direct(loudness)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                bra "#{left}_told"
                label left
                SoundProgram.emit_far_side(self, loudness)
                pop :y
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), direct(loudness)
                label "#{left}_told"
              end
            end

            # keep_place_recordings (#emit_lanes), +lanes+ a LanesAt or a PlaysAt.
            def self.emit_places_kept(spc, lanes)
              places = lanes.voices.size
              spc.instance_eval do
                label "keep_place_recordings"
                mov :a, direct(WAKES)
                and_ :a, imm(PLACES_KEPT - 1)
                (MOST_PLACES.bit_length - 1).times { asl :a }
                mov :x, :a
                places.times do |place|
                  mov :a, abs(PLACES_HELD + place)
                  mov abs_x(PLACES_KEPT_AT + place), :a
                  mov :a, abs(PLACES_OWNER + place)
                  mov abs(OWNERS_KEPT + place), :a
                  next unless lanes.shaped?

                  mov :y, imm(place)
                  mov :a, abs_y("place_level")
                  mov abs_x(LEVELS_KEPT_AT + place), :a
                end
                ret
              end
            end

            # count_places_off (#emit_lanes), which also works out which places are free (places_free, a bit
            # each) and what each holds that falls away (place_fall), for the next wake's notes.
            def emit_places_counted(spc, lanes)
              spc.instance_eval do
                label "count_places_off"
                mov direct(BITS), imm(0)
                mov :x, imm(0)
                label "count_places_off_place"
                mov :a, abs_x(PLACES_HELD)
                bne "count_places_off_one"
                jmp "count_places_off_free"
                label "count_places_off_one"
                if lanes.walks?
                  mov :a, abs_x("place_frames_high")
                  cmp :a, imm(CompactSongs::WALKED >> 8)
                  bne "count_places_off_counted"
                  mov :a, abs_x("place_frames_low")
                  cmp :a, imm(CompactSongs::WALKED & 0xFF)
                  bne "count_places_off_held" # one that holds
                  setc # walked: the samples left less those it reads a frame
                  lanes.walked_bytes.times do |byte|
                    mov :a, abs_x("place_left_#{byte}")
                    sbc :a, (byte < ADVANCE_BYTES ? abs_x("place_advance_#{byte}") : imm(0))
                    mov abs_x("place_left_#{byte}"), :a
                  end
                  bcc "count_places_off_freed"
                  lanes.walked_bytes.times { |byte| byte.zero? ? mov(:a, abs_x("place_left_0")) : or_(:a, abs_x("place_left_#{byte}")) }
                  bne "count_places_off_held"
                  bra "count_places_off_freed"
                  label "count_places_off_counted"
                end
                mov :a, abs_x("place_frames_low")
                and_ :a, abs_x("place_frames_high")
                cmp :a, imm(0xFF) # a recording that holds never runs out (Runtime::Recordings::NEVER_ENDS)
                beq "count_places_off_held"
                mov :a, abs_x("place_frames_low")
                setc
                sbc :a, imm(1)
                mov abs_x("place_frames_low"), :a
                mov :a, abs_x("place_frames_high")
                sbc :a, imm(0)
                mov abs_x("place_frames_high"), :a
                or_ :a, abs_x("place_frames_low")
                bne "count_places_off_held"
                label "count_places_off_freed" # run out
                mov :a, imm(0)
                mov abs_x(PLACES_HELD), :a
                mov abs_x(PLACES_OWNER), :a
                label "count_places_off_free"
                mov :a, abs_x("place_bits")
                or_ :a, direct(BITS)
                mov direct(BITS), :a
                if lanes.shaped?
                  bra "count_places_off_still"
                  label "count_places_off_held"
                  mov :a, abs_x("place_phase")
                  cmp :a, imm(SHAPE_FALLING)
                  mov :a, abs_x("place_level")
                  bcs "count_places_off_next"
                  label "count_places_off_still"
                  mov :a, imm(0xFF)
                  label "count_places_off_next"
                  mov abs_x("place_fall"), :a
                else
                  label "count_places_off_held"
                end
                inc :x
                cmp :x, imm(lanes.voices.size)
                beq "count_places_off_done"
                jmp "count_places_off_place"
                label "count_places_off_done"
                mov :a, direct(BITS)
                mov abs("places_free"), :a
                ret
              end
            end

            # blank_mixed, on a timer: what the interpreter's blank does to the places after its wakes
            # (Reference#advance_frame: the mix, which counts each recording a frame and frees one that ran out, then
            # the shapes stepped). The timer's wakes come between blanks and do neither, so a recording ends and a shape
            # moves on the blank's beat, not the wake's. The ring row of the last wake is written again, since the
            # interpreter's moment is read after the blank's mix.
            def emit_blank_mixed(spc, lanes)
              spc.instance_eval do
                label "blank_mixed_owed" # where a wake starts or the program waits: the work of each blank owed
                mov :a, direct(BLANK_OWED)
                bne "blank_mixed_owed_one"
                ret
                label "blank_mixed_owed_one"
                SoundProgram.emit_phase_mark(self, :blank_mixing)
                call "blank_mixed"
                dec direct(BLANK_OWED)
                SoundProgram.emit_phase_mark(self, :blank_mixed)
                bra "blank_mixed_owed"
                label "blank_mixed"
                call "count_places_off"
                call "step_places" if lanes.shaped?
                call "keep_place_recordings"
                ret
              end
            end

            # lane_glide, X a lane, its note gliding (Reference::Mixer#glide_music_note): the place sounding
            # the lane's note reads on at the note's pitch, and where its lane_due is GLIDE_LOUD at its
            # loudness (lane_level) from its side (lane_pan); where the lane has no note sounding, nothing is heard or logged.
            def emit_lane_glide(spc, lanes)
              spc.instance_eval do
                label "lane_glide"
                SoundProgram.emit_own_place(self, lanes, "lane_glide_unheard")
                mov :a, abs_x("lane_due")
                cmp :a, imm(CompactSongs::GLIDE_LOUD)
                bne "lane_glide_pitch"
                if lanes.songs? && lanes.levels?
                  mov :a, imm(0)
                  mov abs_y("place_relevel_loudness"), :a # given its own loudness here
                end
                mov :a, abs_x("lane_level")
                if lanes.shaped? # at its shape's level, but where the chip shapes it
                  mov abs_y("place_loudness"), :a
                  if lanes.chip?
                    mov direct(LANE_NOW), :x
                    mov :a, abs_y("place_envelope")
                    mov :x, :a
                    mov :a, abs_x("envelope_chip")
                    mov :x, direct(LANE_NOW)
                    cmp :a, imm(0)
                    beq "lane_glide_scaled"
                    mov :a, imm(0xFF)
                    bra "lane_glide_volume"
                    label "lane_glide_scaled"
                  end
                  mov :a, abs_y("place_level")
                  label "lane_glide_volume"
                  call "place_volume_at"
                end
                mov direct(BITS), :a
                mov :a, abs_y("place_voice_registers")
                bmi "lane_glide_heard" # a place with no voice
                mov direct(Sound::DSP_ADDRESS), :a
                if lanes.pans
                  mov :a, abs_x("lane_pan")
                  bne "lane_glide_panned"
                end
                mov direct(Sound::DSP_DATA), direct(BITS)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), direct(BITS)
                label "lane_glide_pitch"
                mov :a, abs_y("place_voice_registers")
                bmi "lane_glide_heard"
                or_ :a, imm(DSPWrites::PITCH_LOW)
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, abs_x("lane_pitch_low")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov :a, abs_x("lane_pitch_high")
                mov direct(Sound::DSP_DATA), :a
                label "lane_glide_heard"
                jmp "lane_listed"
                label "lane_glide_unheard"
                jmp "lane_unheard"
                next unless lanes.pans

                label "lane_glide_panned"
                SoundProgram.emit_panned_sides(self, BITS, "lane_glide_left")
                jmp "lane_glide_pitch"
              end
            end

            # The song's lanes at the music volume (### Recorded parts), +lanes+ a LanesAt whose loudnesses
            # are given:
            #
            # - lane_loudness_at: A a loudness's number (CompactSongs#lane_loudnesses): Y its place in the
            #   loudness tables at the level this wake plays at (ASKED_LEVEL), and A the volume register's
            #   level there;
            # - relevel_lanes, at the song's lanes' turn in play_lanes: where the level has moved, each lane's
            #   note still sounding told it (Reference::Mixer#rescale_music) and its loudness's number noted for
            #   the walk to log (lane_releveled); and where it has moved or the song was switched to, each
            #   lane's note due this wake made ready at it, as prepare_lanes made it ready at the level before;
            # - place_rescaled: Y a place and A its note's loudness: its voice told it, at its shape's level;
            # - lane_logged_loudness: X a song's lane and A a loudness's number: that loudness at the level logged
            #   (Reference::Player#log_loudness), RELEVELED and its lane, the loudness's low byte its row and
            #   its high byte its level;
            # - lanes_unheld: at a switch, no lane holding a note, listed or relevelled
            #   (Reference::Player#silence_song).
            #
            # The interpreter moves the level as the song's frame begins, before any of its notes, and a sound
            # effect that outranks the tune plays before that (Reference::Player#blank_wake). The song's lanes'
            # turn comes in that place among the effects', so the notes a new level reaches there are the
            # interpreter's. The log is the walk's: the walk lists each lane in the held order the first time
            # it logs one of its entries, as the interpreter's player first keeps its volume, and logs each
            # relevelled lane's loudness in that order with the voices' (#emit_song_frame).
            def emit_lane_levels(spc, lanes)
              full = IR::Tunes::FULL_LEVEL
              spc.instance_eval do
                label "lane_loudness_at"
                mov :y, imm(full + 1)
                mul :ya # a row of the tables a loudness, a byte a level
                clrc
                adc :a, direct(ASKED_LEVEL)
                mov :y, :a
                mov :a, abs_y("lane_volumes")
                ret

                label "relevel_lanes"
                mov :a, direct(ASKED_LEVEL)
                eor :a, imm(full)
                cmp :a, direct(LEVEL_NOW)
                beq "relevel_lanes_kept"
                mov :a, imm(1)
                bra "relevel_lanes_begun"
                label "relevel_lanes_kept"
                mov :a, abs("lanes_opened")
                cmp :a, imm(NONE_OPENED)
                bne "relevel_lanes_opened"
                ret
                label "relevel_lanes_opened" # switched to: only the notes due, at the level
                mov :a, imm(0)
                label "relevel_lanes_begun"
                mov abs("lanes_level_moved"), :a
                mov :x, imm(0)
                label "relevel_lane"
                mov :a, abs("lanes_level_moved")
                beq "relevel_lane_due"
                mov :a, abs_x("lane_heard")
                beq "relevel_lane_due"
                SoundProgram.emit_own_place(self, lanes, "relevel_lane_due")
                mov :a, abs_x("lane_heard") # the loudness it is relevelled at, which its next event can change
                mov abs_x("lane_releveled"), :a
                mov abs_y("place_relevel_loudness"), :a # told its voice after the notes are keyed (relevel_places)
                label "relevel_lane_due"
                mov :a, abs_x("lane_due")
                cmp :a, imm(LANE_PLAYS_NOTE)
                beq "relevel_lane_note"
                if lanes.glides
                  cmp :a, imm(CompactSongs::GLIDE_LOUD)
                  bne "relevel_lane_next"
                  mov :a, abs_x("lane_loud")
                  call "lane_loudness_at"
                  mov abs_x("lane_level"), :a
                end
                bra "relevel_lane_next"
                label "relevel_lane_note"
                mov :a, abs_x("lane_loud")
                call "lane_loudness_at"
                mov abs_x("lane_level"), :a
                call "prepare_volume"
                label "relevel_lane_next"
                inc :x
                cmp :x, imm(lanes.most)
                beq "relevel_lanes_done"
                jmp "relevel_lane"
                label "relevel_lanes_done"
                ret

                # relevel_places, after the lanes are keyed: each place that was told its note's new level in
                # relevel_lanes and kept its note since. A place a note took, or a glide gave a loudness, was
                # cleared as it was, so it is never told the level of a note it no longer holds.
                label "relevel_places"
                lanes.voices.size.times do |place|
                  mov :a, abs("place_relevel_loudness_#{place}")
                  beq "relevel_places_#{place}"
                  mov :y, imm(0)
                  mov abs("place_relevel_loudness_#{place}"), :y
                  call "lane_loudness_at"
                  mov :y, imm(place)
                  call "place_rescaled"
                  label "relevel_places_#{place}"
                end
                ret

                label "place_rescaled"
                if lanes.shaped?
                  mov abs_y("place_loudness"), :a
                  if lanes.chip? # full out where the chip shapes it
                    push :x
                    mov :a, abs_y("place_envelope")
                    mov :x, :a
                    mov :a, abs_x("envelope_chip")
                    pop :x
                    cmp :a, imm(0)
                    beq "place_rescaled_scaled"
                    mov :a, imm(0xFF)
                    bra "place_rescaled_level"
                    label "place_rescaled_scaled"
                  end
                  mov :a, abs_y("place_level")
                  label "place_rescaled_level"
                  call "place_volume_at"
                end
                mov direct(BITS), :a
                mov :a, abs_y("place_voice_registers")
                bmi "place_rescaled_told" if lanes.voiceless?
                mov direct(Sound::DSP_ADDRESS), :a
                if lanes.pans
                  mov :a, abs_y("place_pan")
                  bne "place_rescaled_panned"
                end
                mov direct(Sound::DSP_DATA), direct(BITS)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), direct(BITS)
                label "place_rescaled_told"
                ret
                if lanes.pans
                  label "place_rescaled_panned"
                  SoundProgram.emit_panned_sides(self, BITS, "place_rescaled_left")
                  ret
                end

                label "lane_logged_loudness"
                call "lane_loudness_at"
                mov :a, abs_y("lane_loudness_high")
                mov direct(LOG_LEVEL), :a
                mov :a, abs_y("lane_loudness_low")
                mov :y, :a
                mov :a, :x
                or_ :a, imm(RELEVELED | LANE_LOGGED)
                jmp "player_log" # it returns from there

                label "lanes_unheld"
                mov :a, imm(0)
                mov :x, imm(lanes.most)
                label "lanes_unheld_one"
                dec :x
                mov abs_x("lane_heard"), :a
                mov abs_x("lane_in_held_order"), :a
                mov abs_x("lane_releveled"), :a
                bne "lanes_unheld_one"
                ret

                # The held order with room for every voice and lane. Must stay one table with the byte before it:
                # a claim reads held_order_before at X as held_order at X less one (#emit_claims).
                label "held_order_before"
                data_bytes([0])
                label "held_order"
                data_bytes([0] * (DSPWrites::CHANNEL_VOICES.size + lanes.most))
              end
            end

            # #emit_lane_tables's of the song's lanes at the music volume (#emit_lane_levels): what each lane's
            # notes are written at, holds and has done, a byte a lane; and the loudness tables, a row a loudness,
            # each a byte a level from nought to full: the volume register's level (as Music#recording_volume
            # works it out) and the loudness at that level, low byte and high (IR::Tunes.scaled_volume).
            def lane_level_tables(lanes)
              levels = 0..IR::Tunes::FULL_LEVEL
              scaled = lanes.loudnesses.map { |loudness| levels.map { |level| IR::Tunes.scaled_volume(loudness, level) } }
              lane_bytes = [0] * lanes.most
              columns = %w[lane_loud lane_heard lane_in_held_order lane_releveled].to_h { |table| [table, lane_bytes.dup] }
              columns["lane_first"] = [0] * lanes.count if lanes.shaped?
              columns.merge("lanes_level_moved" => [0],
                            "lane_volumes" => scaled.flatten.map { |value| (value * DSPWrites::VOICE_VOLUME_LOUDEST / IR::Tunes::MIX_FULL.to_f).round },
                            "lane_loudness_low" => scaled.flatten.map { |value| value & 0xFF }, "lane_loudness_high" => scaled.flatten.map { |value| value >> 8 })
            end

            ADVANCE_BYTES = 4 # How far a walked note reads a frame (CompactSongs::RecordedEnvelope), in 65536ths of a sample

            # A shaped note's phase (Reference::Mixer::Voice, Audio::Envelope), nought for a note with none,
            # which a place holds at full.
            SHAPE_CLIMBING = 1
            SHAPE_HOLDING = 2
            SHAPE_FALLING = 3
            SHAPE_DONE = 4

            # The routines of recorded notes with a shape (CompactSongs::RecordedEnvelope), +lanes+ a LanesAt:
            #
            # - place_released, Y a place: told its note has ended (Reference::Mixer#start_release!), the
            #   carry set where it has a shape to fall away by, clear where it simply stops;
            # - place_volume_at, A a level and Y a place: the place's loudness at that level, in A, whole at
            #   full; Y is kept, and BITS lost;
            # - step_places, at the end of every wake: each place's note moved on a frame of its shape
            #   (Reference::Mixer#step_envelopes), its voice told its volume, and one fallen to nothing
            #   the frame before given back. A note the chip shapes keeps its volume whole, and at its end
            #   is keyed off, or told the GAIN it fades by and then ADSR1 nought (Runtime::Recordings,
            #   "Fading out").
            def emit_place_shapes(spc, lanes)
              places = lanes.voices.size
              dsp = DSPWrites
              spc.instance_eval do
                label "place_released"
                mov :a, abs_y("place_phase")
                beq "place_released_flat"
                mov :a, imm(SHAPE_FALLING)
                mov abs_y("place_phase"), :a
                mov :a, abs_y("place_level")
                mov abs_y("place_fall"), :a
                setc
                ret
                label "place_released_flat"
                clrc
                ret

                label "place_volume_at"
                cmp :a, imm(0xFF)
                bne "place_volume_scaled"
                mov :a, abs_y("place_loudness")
                ret
                label "place_volume_scaled"
                mov direct(BITS), :a
                mov :a, abs_y("place_loudness")
                push :y
                mov :y, direct(BITS)
                mul :ya
                mov :a, :y
                pop :y
                ret

                label "step_places"
                mov :y, imm(0)
                label "step_place"
                mov :a, abs_y(PLACES_HELD)
                beq "step_place_next"
                mov :a, abs_y("place_phase")
                beq "step_place_next" # no shape
                cmp :a, imm(SHAPE_DONE)
                bne "step_place_on"
                mov :a, imm(0) # fallen to nothing the frame before: free
                mov abs_y(PLACES_HELD), :a
                mov abs_y(PLACES_OWNER), :a
                mov abs_y("place_phase"), :a
                call "step_place_key_off"
                label "step_place_next"
                inc :y
                cmp :y, imm(places)
                bne "step_place"
                ret
                label "step_place_on"
                push :a
                mov :a, abs_y("place_envelope")
                mov :x, :a
                pop :a
                cmp :a, imm(SHAPE_HOLDING)
                beq "step_place_holding"
                bcs "step_place_falling"
                mov :a, abs_y("place_level") # climbing, by its attack, to full
                clrc
                adc :a, abs_x("envelope_attack")
                bcs "step_place_full"
                cmp :a, imm(0xFF)
                bne "step_place_level"
                label "step_place_full"
                mov :a, imm(SHAPE_HOLDING)
                mov abs_y("place_phase"), :a
                mov :a, imm(0xFF)
                bra "step_place_level"
                label "step_place_holding" # falling by its decay to its sustain
                mov :a, abs_y("place_level")
                cmp :a, abs_x("envelope_sustain")
                beq "step_place_next"
                bcc "step_place_next"
                mov :a, abs_x("envelope_decay")
                call "step_place_times"
                cmp :a, abs_x("envelope_sustain")
                bcs "step_place_level"
                mov :a, abs_x("envelope_sustain")
                label "step_place_level"
                mov abs_y("place_level"), :a
                bra "step_place_heard"
                label "step_place_falling" # by its release, and done at nothing
                mov :a, abs_x("envelope_release")
                call "step_place_times"
                mov abs_y("place_level"), :a
                cmp :a, imm(0)
                bne "step_place_heard"
                mov :a, imm(SHAPE_DONE)
                mov abs_y("place_phase"), :a
                label "step_place_heard" # its voice told
                if lanes.chip?
                  mov :a, abs_x("envelope_chip")
                  beq "step_place_scaled"
                  mov :a, abs_y("place_phase")
                  cmp :a, imm(SHAPE_FALLING)
                  bcc "step_place_next"
                  mov :a, abs_x("envelope_fade")
                  beq "step_place_chip_off"
                  mov :a, abs_y("place_voice_registers")
                  if lanes.voiceless?
                    bmi "step_place_next"
                  end
                  or_ :a, imm(dsp::GAIN)
                  mov direct(Sound::DSP_ADDRESS), :a
                  mov :a, abs_x("envelope_fade")
                  mov direct(Sound::DSP_DATA), :a
                  dec direct(Sound::DSP_ADDRESS)
                  dec direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), imm(0)
                  bra "step_place_stepped"
                  label "step_place_chip_off"
                  call "step_place_key_off"
                  label "step_place_stepped"
                  jmp "step_place_next"
                  label "step_place_scaled"
                end
                mov :a, abs_y("place_level")
                call "place_volume_at"
                mov direct(WORK), :a
                mov :a, abs_y("place_voice_registers")
                if lanes.voiceless?
                  bmi "step_place_told"
                end
                mov direct(Sound::DSP_ADDRESS), :a
                if lanes.pans
                  mov :a, abs_y("place_pan")
                  bne "step_place_panned"
                end
                mov direct(Sound::DSP_DATA), direct(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), direct(WORK)
                label "step_place_told"
                jmp "step_place_next"
                if lanes.pans
                  label "step_place_panned"
                  SoundProgram.emit_panned_sides(self, WORK, "step_place_left")
                  jmp "step_place_next"
                end

                label "step_place_key_off" # Y a place: its voice keyed off
                mov :a, abs_y("place_voice_bits")
                mov direct(BITS), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                ret
                label "step_place_times" # A times the level of the place Y, over 256; X and Y kept
                mov direct(BITS), :a
                mov :a, abs_y("place_level")
                push :y
                mov :y, direct(BITS)
                mul :ya
                mov :a, :y
                pop :y
                ret
              end
            end

            # The songs' lanes' routines (#emit_lanes): release_places, open_lanes, open_lanes_rest,
            # song_lanes, prepare_lanes and read_lane.
            def emit_song_lanes(spc, lanes, timer: nil)
              compact = CompactSongs
              dsp = DSPWrites
              key = opening_key_fields(lanes)
              rest = opening_rest_fields(lanes)
              spc.instance_eval do
                label "release_places"
                mov direct(BITS), imm(0) # the voices to key off
                mov direct(WORK), imm(0) # the places freed
                lanes.voices.each_with_index do |voice, place|
                  mov :a, abs(PLACES_OWNER + place)
                  beq "release_places_#{place}"
                  if lanes.effects? # a sound effect's places are the effect's
                    cmp :a, imm(lanes.most + 1)
                    bcs "release_places_#{place}"
                  end
                  if lanes.shaped? # a note with a shape falls away on its place, and one falling goes on
                    mov :a, abs("place_phase_#{place}")
                    beq "release_places_flat_#{place}"
                    cmp :a, imm(SHAPE_FALLING)
                    bcs "release_places_#{place}"
                    mov :a, imm(SHAPE_FALLING)
                    mov abs("place_phase_#{place}"), :a
                    mov :a, abs("place_level_#{place}")
                    mov abs("place_fall_#{place}"), :a
                    bra "release_places_#{place}"
                    label "release_places_flat_#{place}"
                  end
                  mov :a, imm(0)
                  mov abs(PLACES_HELD + place), :a
                  mov abs(PLACES_OWNER + place), :a
                  or_ direct(BITS), imm(voice ? 1 << voice : 0)
                  or_ direct(WORK), imm(1 << place)
                  label "release_places_#{place}"
                end
                mov :a, direct(WORK)
                tset1 abs("places_free")
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                ret

                label "open_lanes"
                mov abs("lanes_opened"), :y # for open_lanes_rest
                mov :a, abs_y("player_walk_starts")
                mov abs("walk_from"), :a
                lanes.most.times do |lane|
                  mov :x, imm(lane)
                  key.each do |field|
                    mov :a, abs_y("lane_opening_#{field}_#{lane}")
                    mov abs_x("lane_#{field}"), :a
                  end
                end
                ret

                label "open_lanes_rest"
                mov :y, abs("lanes_opened")
                cmp :y, imm(NONE_OPENED)
                bne "open_lanes_rest_one"
                ret
                label "open_lanes_rest_one"
                lanes.most.times do |lane|
                  mov :x, imm(lane)
                  rest.each do |field|
                    mov :a, abs_y("lane_opening_#{field}_#{lane}")
                    mov abs_x("lane_#{field}"), :a
                  end
                end
                mov :y, imm(NONE_OPENED)
                mov abs("lanes_opened"), :y
                ret

                # Where the song plays and is not held, each lane's frame in lane order, the order the
                # walk takes them in, as only the lanes take the places: what it has ready played, or
                # a frame of its wait counted off.
                #
                # On a timer a song walks only on the wake its own count comes round (song_tick,
                # Reference::Player#timer_wake), the lanes too: a wake with no tick plays and counts nothing,
                # though the level still reaches the notes held (relevel_lanes, above the test).
                label "song_lanes"
                call "relevel_lanes" if lanes.levels?
                if timer&.song_steps
                  mov :a, abs("song_tick")
                  beq "song_lanes_done"
                end
                mov :a, direct(PLAYING)
                beq "song_lanes_done"
                mov :a, direct(HELD)
                bne "song_lanes_done"
                mov direct(RANK), direct(TUNE_PLACE) if lanes.contended
                mov :x, imm(0)
                label "song_lanes_one"
                SoundProgram.emit_phase_mark(self, :lane_walking)
                mov :a, abs_x("lane_due")
                beq "song_lanes_waits"
                call "lane_play"
                label "song_lanes_next"
                inc :x
                cmp :x, imm(lanes.most)
                bne "song_lanes_one"
                label "song_lanes_done"
                ret
                label "song_lanes_waits" # a stopped lane's wait is read by nobody
                mov :a, abs_x("lane_left_low")
                bne "song_lanes_waits_low"
                mov :a, abs_x("lane_left_high")
                dec :a
                mov abs_x("lane_left_high"), :a
                mov :a, imm(0)
                label "song_lanes_waits_low"
                dec :a
                mov abs_x("lane_left_low"), :a
                bra "song_lanes_next"

                # At the end of a wake: each lane due at the next, its wait run out, read ahead and made ready,
                # so its note waits on none of its reading, as the voice parts are (voices_songs). One
                # ready already, as a held song's stays, is left.
                label "prepare_lanes"
                mov :a, direct(PLAYING)
                beq "prepare_lanes_done"
                mov :x, imm(0)
                label "prepare_lanes_one"
                mov :a, abs_x("lane_stopped")
                or_ :a, abs_x("lane_due")
                or_ :a, abs_x("lane_left_low")
                or_ :a, abs_x("lane_left_high")
                bne "prepare_lanes_next"
                call "read_lane"
                label "prepare_lanes_next"
                inc :x
                cmp :x, imm(lanes.most)
                bne "prepare_lanes_one"
                label "prepare_lanes_done"
                ret

                # read_lane, X a lane: its event read, with the commands before it and the wait after it (less
                # the event's own frame), its stream moved on past them, and the event ready to play
                # (lane_due). Y counts along the stream, and is started again at a way back.
                label "read_lane"
                mov :a, abs_x("lane_stream_low")
                mov direct(READ_AT), :a
                mov :a, abs_x("lane_stream_high")
                mov direct(READ_AT + 1), :a
                mov direct(SOUNDS), imm(LANE_PLAYS_NOTE)
                mov :y, imm(0)
                label "read_lane_one"
                mov :a, direct_ind_y(READ_AT)
                inc :y
                cmp :a, imm(compact::ROW_LIMIT)
                bcs "read_lane_not_row"
                mov direct(ROW), :a
                mov direct(ROW + 1), imm(0)
                jmp "read_lane_wait"
                label "read_lane_not_row"
                cmp :a, imm(compact::VOLUME)
                bne "read_lane_not_volume"
                mov :a, direct_ind_y(READ_AT)
                inc :y
                mov abs_x(lanes.levels? ? "lane_loud" : "lane_level"), :a # at the music volume, its loudness's number
                bra "read_lane_one"
                label "read_lane_not_volume"
                if lanes.pans
                  cmp :a, imm(compact::LANE_PAN)
                  bne "read_lane_not_pan"
                  mov :a, direct_ind_y(READ_AT)
                  inc :y
                  mov abs_x("lane_pan"), :a
                  bra "read_lane_one"
                  label "read_lane_not_pan"
                end
                cmp :a, imm(compact::LOOP)
                bne "read_lane_not_loop"
                mov :a, direct_ind_y(READ_AT)
                push :a
                inc :y
                mov :a, direct_ind_y(READ_AT)
                mov direct(READ_AT + 1), :a
                pop :a
                mov direct(READ_AT), :a
                mov :y, imm(0)
                bra "read_lane_one"
                label "read_lane_not_loop"
                prefixes = (lanes.glides ? [compact::GLIDE, compact::GLIDE_LOUD] : []) + (lanes.silent ? [compact::SILENT] : [])
                unless prefixes.empty?
                  prefixes[0...-1].each do |prefix|
                    cmp :a, imm(prefix)
                    beq "read_lane_prefix"
                  end
                  cmp :a, imm(prefixes.last)
                  bne "read_lane_not_prefix"
                  label "read_lane_prefix" # the note's row follows, played as this says
                  mov direct(SOUNDS), :a
                  bra "read_lane_one"
                  label "read_lane_not_prefix"
                end
                cmp :a, imm(compact::STOP)
                bne "read_lane_not_stop"
                mov :a, imm(1)
                mov abs_x("lane_stopped"), :a
                ret
                label "read_lane_not_stop"
                cmp :a, imm(compact::REST)
                bne "read_lane_long_row"
                mov direct(SOUNDS), imm(LANE_PLAYS_REST)
                bra "read_lane_wait"
                label "read_lane_long_row"
                mov :a, direct_ind_y(READ_AT)
                inc :y
                clrc
                adc :a, imm(compact::ROW_LIMIT)
                mov direct(ROW), :a
                mov :a, imm(0)
                adc :a, imm(0)
                mov direct(ROW + 1), :a
                label "read_lane_wait"
                mov :a, direct_ind_y(READ_AT)
                inc :y
                cmp :a, imm(compact::LONG_WAIT)
                beq "read_lane_long_wait"
                dec :a
                mov abs_x("lane_left_low"), :a
                mov :a, imm(0)
                bra "read_lane_waited"
                label "read_lane_long_wait" # the compare, equal, left the carry set
                mov :a, direct_ind_y(READ_AT)
                inc :y
                sbc :a, imm(1)
                mov abs_x("lane_left_low"), :a
                mov :a, direct_ind_y(READ_AT)
                inc :y
                sbc :a, imm(0)
                label "read_lane_waited"
                mov abs_x("lane_left_high"), :a
                # A lane whose next byte is its stop has nothing more to play (player_part's wait).
                mov :a, direct_ind_y(READ_AT)
                cmp :a, imm(compact::STOP)
                bne "read_lane_on"
                mov :a, imm(1)
                mov abs_x("lane_stopped"), :a
                label "read_lane_on"
                mov :a, :y
                clrc
                adc :a, direct(READ_AT)
                mov abs_x("lane_stream_low"), :a
                mov :a, imm(0)
                adc :a, direct(READ_AT + 1)
                mov abs_x("lane_stream_high"), :a
                mov :a, direct(SOUNDS)
                mov abs_x("lane_due"), :a
                cmp :a, imm(LANE_PLAYS_REST)
                beq "read_lane_ready"
                if lanes.levels? # its loudness at the level this wake played at
                  mov :a, abs_x("lane_loud")
                  call "lane_loudness_at"
                  mov abs_x("lane_level"), :a
                end
                jmp "prepare_note" # it returns from there
                label "read_lane_ready"
                ret
              end
            end

            # The fields of a lane a switch copies before its notes are keyed (open_lanes): what it plays on
            # the song's first frame and, for a note, what its voice is told (#emit_note_prepared). At the
            # music volume, what its volume is worked out from as well, its loudness's number, its shape's first
            # level and its side, as the level is known only then (relevel_lanes).
            def opening_key_fields(lanes)
              fields = %w[due pitch_low pitch_high source] + (lanes.shaped? ? %w[phase] : []) + (lanes.chip? ? %w[adsr1 adsr2 gain] : [])
              return fields + %w[volume] + (lanes.pans ? %w[volume_right] : []) unless lanes.levels?

              # The volumes are worked out again at the level, so they are never copied.
              fields + %w[loud] + (lanes.shaped? ? %w[first] : []) + (lanes.pans ? %w[pan] : [])
            end

            # ...and those copied after (open_lanes_rest).
            def opening_rest_fields(lanes)
              return %w[stream_low stream_high left_low left_high stopped row_low row_high] if lanes.levels?

              %w[stream_low stream_high left_low left_high level stopped row_low row_high] + (lanes.pans ? %w[pan] : [])
            end

            NONE_OPENED = 0xFF # lanes_opened, where the wake switched to no song

            # The sound effects' recorded parts (### Recorded parts), +lanes+ a LanesAt:
            #
            # - play_effect_lanes: each effect with a recorded part taken in rank order, and the song's
            #   lanes (song_lanes) before the first that does not outrank the tune;
            # - play_one_effect_lanes: Y and EFFECT an effect, what it does on the places this wake, as
            #   the walk will do it (effect_frame): cut off or at its end, its places given back
            #   (release_effect_lanes); asked, its script's first step's recorded events; its next step
            #   due, that step's. The walk is told to play such a step (effect_keyed), which logs each
            #   event's entry kept here;
            # - release_effect_lanes: EFFECT's places keyed off and free, each lane that held one noted
            #   for the walk to log (lane_released, effect_finish; Reference::Player#finish_effect).
            def emit_effect_lanes(spc, lanes, ticks_gated: false)
              places = lanes.voices.size
              compact = CompactSongs
              recorded = lanes.effects.each_index.select { |number| lanes.effects[number].last.positive? }
              spc.instance_eval do
                label "play_effect_lanes"
                mov direct(SONG_DONE), imm(0)
                mov :a, imm(0)
                mov abs("lane_effect_at"), :a
                label "play_effect_lanes_one"
                SoundProgram.emit_phase_mark(self, :lane_effect)
                mov :y, abs("lane_effect_at")
                mov :a, abs_y("lane_effects")
                mov direct(EFFECT), :a
                mov :y, :a
                if lanes.songs?
                  mov :a, direct(SONG_DONE)
                  bne "play_effect_lanes_song_taken"
                  mov :a, abs_y("player_effect_places")
                  cmp :a, direct(TUNE_PLACE)
                  beq "play_effect_lanes_song"
                  bcs "play_effect_lanes_song_taken"
                  label "play_effect_lanes_song"
                  mov direct(SONG_DONE), imm(1)
                  call "song_lanes"
                  SoundProgram.emit_phase_mark(self, :lane_effect)
                  mov :y, direct(EFFECT)
                  label "play_effect_lanes_song_taken"
                end
                call "play_one_effect_lanes"
                inc abs("lane_effect_at")
                mov :a, abs("lane_effect_at")
                cmp :a, imm(recorded.size)
                bne "play_effect_lanes_one"
                SoundProgram.emit_phase_mark(self, :lane_effects_done)
                if lanes.songs?
                  mov :a, direct(SONG_DONE)
                  bne "play_effect_lanes_done"
                  call "song_lanes"
                  label "play_effect_lanes_done"
                end
                ret

                label "play_one_effect_lanes"
                mov :a, abs_y("player_effect_words") # asked of no group: its bit in asks_free
                mov :x, :a
                mov :a, abs_y("player_effect_bits")
                and_ :a, abs_x("asks_free")
                bne "effect_lanes_asked"
                mov :a, abs_y("effect_states")
                bne "effect_lanes_marked"
                ret
                label "effect_lanes_marked"
                and_ :a, imm(STATE_STOPPING)
                beq "effect_lanes_not_cut"
                call "release_effect_lanes" # cut off: nothing more unless asked again
                mov :y, direct(EFFECT)
                mov :a, abs_y("effect_states")
                and_ :a, imm(STATE_ASKED)
                bne "effect_lanes_asked"
                ret
                label "effect_lanes_not_cut"
                mov :a, abs_y("effect_states")
                and_ :a, imm(STATE_ASKED)
                bne "effect_lanes_asked"
                if ticks_gated # a sounding effect moves on only with the effects' tick (Reference::Player#walk_effects_on_wake)
                  mov :a, abs("effects_tick")
                  bne "effect_lanes_ticks"
                  ret
                  label "effect_lanes_ticks"
                end
                mov :a, abs_y("effect_left_low") # sounding: its next step due
                or_ :a, abs_y("effect_left_high")
                beq "effect_lanes_due"
                ret
                label "effect_lanes_due"
                mov :a, abs_y("effect_next_low")
                mov direct(SCRIPT_AT), :a
                mov :a, abs_y("effect_next_high")
                mov direct(SCRIPT_AT + 1), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(SCRIPT_AT)
                cmp :a, imm(SCRIPT_END)
                bne "effect_lanes_step"
                jmp "release_effect_lanes" # its end: it returns from there
                label "effect_lanes_asked"
                mov :a, abs_y("player_effect_scripts_low")
                mov direct(SCRIPT_AT), :a
                mov :a, abs_y("player_effect_scripts_high")
                mov direct(SCRIPT_AT + 1), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(SCRIPT_AT)
                bne "effect_lanes_step"
                ret # a first step with no events
                label "effect_lanes_step" # A its count of events
                mov direct(EVENTS_LEFT), :a
                mov direct(SCRIPT_READ), imm(2) # past the count and the voices
                label "effect_lanes_event"
                mov :y, direct(SCRIPT_READ)
                inc :y
                mov :a, direct_ind_y(SCRIPT_AT)
                bmi "effect_lanes_recorded"
                jmp "effect_lanes_next" # a voice's event
                label "effect_lanes_recorded"
                and_ :a, imm(CompactSongs::EVENT_LANE ^ 0xFF)
                mov :x, :a
                mov :y, direct(SCRIPT_READ) # whether it sounds
                mov :a, direct_ind_y(SCRIPT_AT)
                lsr :a
                bcc "effect_lanes_rest"
                inc :y
                inc :y
                mov :a, direct_ind_y(SCRIPT_AT)
                mov direct(ROW), :a
                inc :y
                mov :a, direct_ind_y(SCRIPT_AT)
                if lanes.pans && (lanes.glides || lanes.silent) # its glide above its row, or SCRIPT_SILENT
                  cmp :a, imm(compact::SCRIPT_GLIDES)
                  bcs "effect_lanes_prefix"
                end
                mov direct(ROW + 1), :a
                inc :y
                mov :a, direct_ind_y(SCRIPT_AT)
                mov abs_x("lane_level"), :a
                if lanes.pans # where it sits, in its event's last byte
                  inc :y
                  mov :a, direct_ind_y(SCRIPT_AT)
                  mov abs_x("lane_pan"), :a
                elsif lanes.glides || lanes.silent # the glide its event's last byte names, or SILENT
                  inc :y
                  mov :a, direct_ind_y(SCRIPT_AT)
                  bne "effect_lanes_sounds"
                end
                mov :a, imm(LANE_PLAYS_NOTE)
                label "effect_lanes_sounds"
                mov abs_x("lane_due"), :a
                call "prepare_note"
                mov :a, abs_x("lane_due")
                bra "effect_lanes_play"
                label "effect_lanes_rest"
                4.times { inc :y }
                mov :a, direct_ind_y(SCRIPT_AT)
                mov abs_x("lane_level"), :a
                mov :a, imm(LANE_PLAYS_REST)
                mov abs_x("lane_due"), :a
                label "effect_lanes_play"
                mov :y, direct(EFFECT)
                mov :a, abs_y("player_effect_places")
                mov direct(RANK), :a
                mov :a, imm(1)
                mov abs_y("effect_keyed"), :a
                mov :a, abs_x("lane_due")
                call "lane_play"
                label "effect_lanes_next"
                mov :a, direct(SCRIPT_READ)
                clrc
                adc :a, imm(EVENT_BYTES)
                mov direct(SCRIPT_READ), :a
                dec direct(EVENTS_LEFT)
                beq "effect_lanes_played"
                jmp "effect_lanes_event"
                label "effect_lanes_played"
                ret
                if lanes.pans && (lanes.glides || lanes.silent) # a glide: its level and its side where it names them, else the lane's still
                  label "effect_lanes_prefix"
                  mov direct(SOUNDS), :a
                  and_ :a, imm(1)
                  mov direct(ROW + 1), :a
                  if lanes.silent # a note heard as a rest: neither
                    bbc direct_bit(SOUNDS, compact::SCRIPT_SILENT.bit_length - 1), "effect_lanes_not_silent"
                    mov :a, imm(compact::SILENT)
                    jmp "effect_lanes_sounds"
                    label "effect_lanes_not_silent"
                  end
                  inc :y
                  bbc direct_bit(SOUNDS, compact::SCRIPT_GLIDE_LEVEL.bit_length - 1), "effect_lanes_level_kept"
                  mov :a, direct_ind_y(SCRIPT_AT)
                  mov abs_x("lane_level"), :a
                  label "effect_lanes_level_kept"
                  inc :y
                  bbc direct_bit(SOUNDS, compact::SCRIPT_GLIDE_PAN.bit_length - 1), "effect_lanes_pan_kept"
                  mov :a, direct_ind_y(SCRIPT_AT)
                  mov abs_x("lane_pan"), :a
                  label "effect_lanes_pan_kept"
                  mov :a, direct(SOUNDS)
                  cmp :a, imm(compact::SCRIPT_GLIDE_LEVEL) # the carry set where it names either
                  mov :a, imm(compact::GLIDE)
                  adc :a, imm(0) # GLIDE_LOUD is the next number
                  jmp "effect_lanes_sounds"
                end

                label "release_effect_lanes"
                mov :y, direct(EFFECT)
                mov :a, abs_y("effect_lane_first")
                mov direct(WORK), :a
                mov :a, abs_y("effect_lane_count")
                mov direct(WORK + 1), :a
                mov :x, imm(0)
                label "release_effect_lanes_place"
                mov :a, abs_x(PLACES_OWNER)
                beq "release_effect_lanes_next" # free
                setc
                sbc :a, imm(1)
                setc
                sbc :a, direct(WORK)
                cmp :a, direct(WORK + 1)
                bcs "release_effect_lanes_next" # another's, as the carry says of one below the first too
                if lanes.shaped? # not one falling away already
                  mov :y, :a
                  mov :a, abs_x("place_phase")
                  cmp :a, imm(SHAPE_FALLING)
                  bcs "release_effect_lanes_next"
                  mov :a, :y
                end
                clrc
                adc :a, direct(WORK)
                mov :y, :a
                mov :a, imm(1)
                mov abs_y("lane_released"), :a
                if lanes.shaped? # a note with a shape falls away on its place
                  mov :a, abs_x("place_phase")
                  beq "release_effect_lanes_flat"
                  mov :a, imm(SHAPE_FALLING)
                  mov abs_x("place_phase"), :a
                  mov :a, abs_x("place_level")
                  mov abs_x("place_fall"), :a
                  bra "release_effect_lanes_next"
                  label "release_effect_lanes_flat"
                end
                mov :a, abs_x("place_bits")
                tset1 abs(LANES_FREE)
                mov :a, abs_x("place_voice_bits")
                tset1 abs(LANES_OFF)
                mov :a, imm(0)
                mov abs_x(PLACES_HELD), :a
                mov abs_x(PLACES_OWNER), :a
                label "release_effect_lanes_next"
                inc :x
                cmp :x, imm(places)
                bne "release_effect_lanes_place"
                ret
              end
              { "lane_effects" => recorded, "effect_lane_first" => lanes.effects.map(&:first), "effect_lane_count" => lanes.effects.map(&:last),
                "lane_released" => [0] * lanes.count, "lane_effect_at" => [0] }.each do |label, bytes|
                spc.label(label)
                spc.data_bytes(bytes)
              end
            end

            # #emit_lane_tables's of the songs' lanes: each lane's state, a byte a lane; each lane's
            # opening, a byte a song; each song's walk order, one after another, and where each starts.
            def song_lane_tables(lanes)
              fields = opening_key_fields(lanes) + opening_rest_fields(lanes)
              columns = { "lanes_opened" => [NONE_OPENED] }
              %w[stream_low stream_high left_low left_high].each { |field| columns["lane_#{field}"] = Array.new(lanes.most, 0) }
              columns["lane_stopped"] = [1] * lanes.most
              lanes.most.times do |lane|
                openings = lanes.openings.map { |opened| opening_fields(lanes, opened[lane]) }
                fields.each { |field| columns["lane_opening_#{field}_#{lane}"] = openings.map { |opening| opening[field] } }
              end
              starts = lanes.orders.each_with_object([0]) { |order, at| at << (at.last + order.size) }
              # The walk reads its orders by a byte's index, so they must fit one page. A game of more
              # songs than that is built again on the console's own player (SNES#settings_after).
              if starts.last > 0x100
                raise Sound::TooBig, "This game's songs do not fit in the Super Nintendo's sound program. " \
                                     "The program has room for 256 bytes of part lists. Each part of a song uses one byte, and " \
                                     "each song uses one byte more. These songs use #{starts.last} bytes. " \
                                     "To fix this, use fewer songs or fewer parts."
              end

              columns["player_walk_orders"] = lanes.orders.flatten
              columns["player_walk_starts"] = starts.first(lanes.orders.size)
              columns
            end

            # What a switch copies of a lane whose +opening+ is a CompactSongs::LaneOpening, or nil for one its
            # song does not have, by field (#opening_rest_fields, #opening_key_fields): its note made
            # ready as prepare_note makes one (#emit_note_prepared).
            def opening_fields(lanes, opening)
              return Hash.new(0).merge("stopped" => 1) unless opening

              fields = { "due" => opening.due, "level" => opening.level, "stopped" => opening.stopped ? 1 : 0 }
              { "stream" => opening.stream, "left" => opening.left, "row" => opening.row || 0 }.each do |field, word|
                fields.merge!("#{field}_low" => word & 0xFF, "#{field}_high" => word >> 8)
              end
              row = opening.row ? lanes.rows.fetch(opening.row) : [0, 0]
              envelope = lanes.envelopes.index(CompactSongs.row_field(row, :envelope_kept)) || 0
              pitch, source = row
              fields.merge!("pitch_low" => pitch & 0xFF, "pitch_high" => pitch >> 8, "source" => source)
              tables = envelope_tables(lanes)
              first = tables.fetch("envelope_first", Hash.new(VBlank::Audio::Envelope::FULL))[envelope]
              volume = first == VBlank::Audio::Envelope::FULL ? opening.level : (opening.level * first) >> 8
              fields["volume"], fields["volume_right"] = CompactSongs.lane_sides(volume, opening.pan)
              fields["pan"] = opening.pan
              fields["phase"] = tables["envelope_shaped"][envelope] if lanes.shaped?
              fields["loud"] = opening.level if lanes.levels?
              fields["first"] = first if lanes.levels? && lanes.shaped?
              %w[adsr1 adsr2 gain].each { |field| fields[field] = tables["envelope_#{field}"][envelope] } if lanes.chip?
              fields
            end

            # #emit_lane_tables's of the recorded notes' envelopes, a byte an envelope: whether it has a
            # shape (SHAPE_CLIMBING, the phase one starts in), the level one starts at (noughts, or full
            # for one with none) and its first frame's level; its shape's four numbers; and the bytes
            # its voice is told, with whether the chip shapes it and the GAIN it fades by.
            def envelope_tables(lanes)
              shapes = lanes.envelopes.map { |envelope| envelope&.shape }
              chips = lanes.envelopes.map { |envelope| envelope&.chip }
              plain = Recordings::NO_CHIP_ENVELOPE
              full = VBlank::Audio::Envelope::FULL
              tables = {}
              if lanes.shaped?
                tables["envelope_shaped"] = shapes.map { |shape| shape ? SHAPE_CLIMBING : 0 }
                tables["envelope_flat"] = shapes.map { |shape| shape ? 0 : full }
                tables["envelope_first"] = shapes.zip(chips).map { |shape, chip| shape && chip.nil? ? shape.step(0, VBlank::Audio::Envelope::CLIMBING).first : full }
                %i[attack decay sustain release].each { |field| tables["envelope_#{field}"] = shapes.map { |shape| shape ? shape.to_h.fetch(field) : 0 } }
              end
              if lanes.chip?
                tables["envelope_adsr1"] = chips.map { |chip| chip ? chip.adsr1 : plain[0] }
                tables["envelope_adsr2"] = chips.map { |chip| chip ? chip.adsr2 : plain[1] }
                tables["envelope_gain"] = chips.map { |chip| chip ? chip.gain : plain[2] }
                tables["envelope_chip"] = chips.map { |chip| chip ? 1 : 0 }
                tables["envelope_fade"] = lanes.envelopes.map { |envelope| envelope&.fade || 0 }
              end
              if lanes.walks?
                lanes.walked_bytes.times do |byte|
                  tables["envelope_length_#{byte}"] = lanes.envelopes.map { |envelope| (((envelope&.walk&.first || 0) << 16) >> (8 * byte)) & 0xFF }
                end
                ADVANCE_BYTES.times do |byte|
                  tables["envelope_advance_#{byte}"] = lanes.envelopes.map { |envelope| ((envelope&.walk&.last || 0) >> (8 * byte)) & 0xFF }
                end
              end
              tables
            end

            # The recorded parts' tables (#emit_lanes; #emit_effect_lanes's follow its routines): the
            # songs' lanes' (#song_lane_tables); what each lane plays next and its log entry, a byte a
            # lane; each place's frames, its voice's first register and its bits; and the bytes the
            # routines work in.
            def emit_lane_tables(spc, lanes)
              places = lanes.voices.size
              columns = {}
              columns.merge!(song_lane_tables(lanes)) if lanes.songs?
              %w[lane_log_what lane_log_row lane_log_level lane_due lane_row_low lane_row_high lane_level lane_volume lane_pitch_low
                 lane_pitch_high lane_source lane_place lanes_listed].each { |table| columns[table] = Array.new(lanes.count, 0) }
              columns["lane_phase"] = [0] * lanes.count if lanes.shaped?
              %w[lane_volume_right lane_pan].each { |table| columns[table] = Array.new(lanes.count, 0) } if lanes.pans
              columns["place_pan"] = [0] * places if lanes.places_pan?
              columns.merge!(lane_level_tables(lanes)) if lanes.levels?
              %w[lane_adsr1 lane_adsr2 lane_gain].each { |table| columns[table] = Array.new(lanes.count, 0) } if lanes.chip?
              columns["place_frames_low"] = [0] * places
              columns["place_frames_high"] = [0] * places
              columns["place_voice_registers"] = lanes.voices.map { |voice| voice ? voice << 4 : 0xFF }
              columns["place_voice_bits"] = lanes.voices.map { |voice| voice ? 1 << voice : 0 }
              columns["place_bits"] = Array.new(places) { |place| 1 << place }
              emit_place_bytes(spc, "place_relevel_loudness", [0] * places) if lanes.songs? && lanes.levels?
              columns["places_free"] = [(1 << places) - 1]
              emit_place_bytes(spc, "place_ranks", [0] * places) if lanes.contended
              columns["place_envelope"] = [0] * places if lanes.enveloped?
              columns["place_loudness"] = [0] * places if lanes.shaped?
              { "place_phase" => 0, "place_level" => 0, "place_fall" => 0xFF }.each { |table, start| emit_place_bytes(spc, table, [start] * places) } if lanes.shaped?
              lanes.walked_bytes.times { |byte| columns["place_left_#{byte}"] = [0] * places }
              ADVANCE_BYTES.times { |byte| columns["place_advance_#{byte}"] = [0] * places } if lanes.walks?
              columns.merge!(envelope_tables(lanes)) if lanes.enveloped?
              columns.merge!(row_columns(lanes)) if lanes.split_rows?
              %w[walk_from walk_at].each { |table| columns[table] = Array.new(1, 0) } if lanes.songs?
              columns.each do |label, bytes|
                spc.label(label)
                spc.data_bytes(bytes)
              end
            end

            # The pitch table's fields and the recorded table's, a table to each field and a byte a
            # row, read by a row's number with the Y register (#emit_note_prepared,
            # #emit_lanes_finished). They hold the bytes the two tables hold in rows of three or
            # four, so a note's fields are found with no sum.
            def row_columns(lanes)
              columns = { "row_pitch_low" => lanes.rows.map { |pitch, _| pitch & 0xFF },
                          "row_pitch_high" => lanes.rows.map { |pitch, _| pitch >> 8 },
                          "row_source" => lanes.rows.map { |_, source| source },
                          "row_frames_low" => lanes.recorded_rows.map(&:first),
                          "row_frames_high" => lanes.recorded_rows.map { |row| row[1] },
                          "row_recording" => lanes.recorded_rows.map { |row| row[2] } }
              columns["row_envelope"] = lanes.recorded_rows.map { |row| row[3] } if lanes.enveloped?
              columns
            end

            # The table +label+ of +bytes+, a byte a place, each byte named by its place besides, so code that
            # takes the places one by one reads it with no index.
            def emit_place_bytes(spc, label, bytes)
              spc.label(label)
              bytes.each_with_index do |byte, place|
                spc.label("#{label}_#{place}")
                spc.data_bytes([byte])
              end
            end

            def emit_part_walk(spc, rows_at, levels, plan:, steps:, fades:, drum_swells: false, lanes: nil, ends: false, sides_at: nil, timer: nil,
                               unsounding_notes: false, kept_voices: false, note_volumes: false)
              emit_ranked_walk(spc, plan, steps, lanes: lanes, timer: timer)
              spc.label("song_frame")
              level_routine = timer&.song_steps && levels
              if timer&.song_steps # a song walks on the wake its own count comes round (Reference::Player#timer_wake)
                spc.mov :a, spc.abs("song_tick")
                spc.beq(level_routine ? "song_frame_level" : "song_frame_end")
              end
              emit_song_frame(spc, levels, "song_frame_end", lanes: lanes&.songs?, walked: ("song_frame_counted" if ends), lane_levels: lanes&.levels?,
                                                             level_routine: level_routine)
              SoundProgram.emit_song_frame_counted(spc) if ends
              spc.label("song_frame_end")
              spc.ret
              if level_routine # a wake with no tick still gives the notes held the new level, and the frame's tick the same way
                spc.label("song_frame_level")
                spc.call "song_level_applied"
                spc.ret
                spc.label("song_level_applied")
                SoundProgram.emit_level_reaches_held_notes(spc, lanes&.levels?)
                spc.ret
              end
              SoundProgram.emit_song_count_stepped(spc, timer) if timer&.song_steps
              SoundProgram.emit_effects_marked_late(spc, plan.effects.size) if timer&.song_start_can_add_tick?
              emit_part(spc, rows_at, levels, steps: steps, fades: fades, drum_swells: drum_swells, sides_at: sides_at, unsounding_notes: unsounding_notes,
                              note_volumes: note_volumes)
              emit_noise_note(spc, levels, drum_swells: drum_swells, sides: !sides_at.nil?)
              emit_reads(spc)
              emit_swell_rises(spc) if fades || drum_swells
            end

            # song_count_stepped, once a wake after the song it plays is settled: the song count adds the step of the song
            # playing, nothing while none plays, and the carry is whether the song ticks this wake, left in "song_tick"
            # (Reference::Player::TempoCount#stepped).
            def self.emit_song_count_stepped(spc, timer)
              return emit_song_count_stepped_with_effects(spc, timer) if timer.on_song_tempo

              spc.instance_eval do
                label "song_count_stepped"
                SoundProgram.emit_silent_count_stands_still(self, "song_count_silent", tick: "song_tick") if timer.silent_stops
                mov :a, direct(PLAYING)
                and_ :a, imm(SONG_ENDING - 1)
                mov :y, :a
                clrc
                mov :a, abs_y("song_steps_low")
                adc :a, abs("song_count_low")
                mov abs("song_count_low"), :a
                mov :a, abs_y("song_steps_high")
                adc :a, abs("song_count_high")
                mov abs("song_count_high"), :a
                mov :a, imm(0)
                adc :a, imm(0)
                mov abs("song_tick"), :a
                label "song_count_silent" if timer.silent_stops
                ret
              end
            end

# ...in a driver whose effects tick on the song's count (`effects_tempo: :song`; Reference::Player#step_tempo_counts):
# the count adds the share a song's start set (emit_song_count_started) while it is not nought, the playing song's step
# after, and the tick is the effects' too, with whether the wake after this one ticks (effects_next_tick: the same
# song's step, as the effects' own count does).
            def self.emit_song_count_stepped_with_effects(spc, timer)
              share = timer.count_at_song_start
              added = lambda do |name|
                spc.instance_eval do
                  if share
                    mov :a, abs("effects_share_low")
                    mov abs("effects_added_low"), :a
                    mov :a, abs("effects_share_high")
                    mov abs("effects_added_high"), :a
                    or_ :a, abs("effects_added_low")
                    bne "song_added_#{name}"
                  end
                  mov :a, abs_y("song_steps_low")
                  mov abs("effects_added_low"), :a
                  mov :a, abs_y("song_steps_high")
                  mov abs("effects_added_high"), :a
                  label "song_added_#{name}" if share
                end
              end
              # Before any song the count adds the effects' own step (the table's first). One of a
              # whole count is past what the table holds, and ticks on every such wake: A, the
              # wake's carry, made 1.
              before_any_song = lambda do |name|
                next if timer.effect_step < IR::Tunes::CLOCK_MODULUS

                spc.instance_eval do
                  cmp :y, imm(0)
                  bne "song_played_#{name}"
                  mov :a, imm(1)
                  label "song_played_#{name}"
                  cmp :a, imm(0) # the flags the carry left, back again
                end
              end
              spc.instance_eval do
                label "song_count_stepped"
                # The song playing once this wake's switch is made: the song asked for where the
                # wake switches, else the one playing.
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                cmp :a, direct(STOPS_SEEN)
                bne "song_count_switching"
                mov :a, direct(ASKED_SONG)
                cmp :a, direct(PLAYING)
                bne "song_count_switching"
                mov :a, direct(PLAYING)
                bra "song_count_playing"
                label "song_count_switching"
                mov :a, direct(ASKED_SONG)
                label "song_count_playing"
                and_ :a, imm(SONG_ENDING - 1)
                mov :y, :a
                if timer.silent_stops # a silent wake ticks neither count (Reference::Player#step_tempo_counts)
                  mov :a, direct(ASKED_LEVEL)
                  bne "song_count_runs"
                  mov abs("song_tick"), :a
                  mov abs("effects_tick"), :a
                  jmp "song_count_silent"
                  label "song_count_runs"
                end
                # While none plays, the count goes on at the step of the song last played.
                cmp :y, imm(0)
                beq "song_count_none_playing"
                mov abs("song_kept"), :y
                bra "song_count_step_named"
                label "song_count_none_playing"
                mov :y, abs("song_kept")
                label "song_count_step_named"
              end
              added.call("now")
              spc.instance_eval do
                clrc
                mov :a, abs("effects_added_low")
                adc :a, abs("song_count_low")
                mov abs("song_count_low"), :a
                mov :a, abs("effects_added_high")
                adc :a, abs("song_count_high")
                mov abs("song_count_high"), :a
                mov :a, imm(0)
                adc :a, imm(0)
              end
              before_any_song.call("now")
              spc.instance_eval do
                mov abs("song_tick"), :a
                mov abs("effects_tick"), :a
                if share
                  beq "song_share_kept"
                  mov :a, imm(0)
                  mov abs("effects_share_low"), :a
                  mov abs("effects_share_high"), :a
                  label "song_share_kept"
                end
                label "song_count_silent" if timer.silent_stops
              end
              added.call("next")
              spc.instance_eval do
                mov :a, abs("song_count_low")
                clrc
                adc :a, abs("effects_added_low")
                mov :a, abs("song_count_high")
                adc :a, abs("effects_added_high")
                mov :a, imm(0)
                adc :a, imm(0)
              end
              before_any_song.call("next")
              spc.instance_eval do
                mov abs("effects_next_tick"), :a
                ret
              end
            end

            # The wake's walk in a game with sound effects (Reference::Player#blank_wake): every effect,
            # highest rank first, and the song's frame before the first that does not outrank the tune,
            # or after them all.
            def emit_ranked_walk(spc, plan, steps, lanes: nil, timer: nil)
              count = plan.effects.size
              spc.instance_eval do
                label "frame_walk_switched" # a wake that switched songs: logged once the voices are written
                call "song_count_stepped" if timer&.song_steps && !timer.on_song_tempo
                SoundProgram.emit_phase_mark(self, :voices_planning)
                call "voice_writes_planned"
                call "play_lanes" if lanes
                call "frame_switch_logged"
                SoundProgram.emit_phase_mark(self, :switch_logged)
                bra "frame_walk_written"
                label "frame_walk"
                call "song_count_stepped" if timer&.song_steps && !timer.on_song_tempo
                if timer && timer.counts_effects? && !lanes
                  # A wake with no tick of the effects and nothing asked moves no effect, so there is no voice to plan
                  # for, and the voices the effects marked due stay marked for the wake whose tick moves them.
                  mov :a, abs("effects_tick")
                  bne "frame_walk_plan"
                  if timer.song_steps
                    mov :a, abs("song_tick")
                    bne "frame_walk_plan"
                  end
                  mov :a, direct(VOICES_OPEN)
                  beq "frame_walk_written"
                  label "frame_walk_plan"
                end
                SoundProgram.emit_phase_mark(self, :voices_planning)
                call "voice_writes_planned"
                call "play_lanes" if lanes
                label "frame_walk_written"
                if count.zero? # a game with no effects: the song's frame alone
                  call "song_frame"
                  SoundProgram.emit_phase_mark(self, :walked)
                  call "player_voice_steps" if steps
                  SoundProgram.emit_phase_mark(self, :reading_ahead)
                  call "voices_songs"
                  SoundProgram.emit_lanes_wake_end(self, lanes, timer: timer) if lanes
                  SoundProgram.emit_wake_end(self, timer: timer)
                  next
                end
                mov direct(SONG_DONE), imm(0)
                mov direct(EFFECT), imm(0)
                mov direct(FREE_WORD), imm(0)
                mov :y, imm(0)
                label "frame_effect_one" # Y the effect
                SoundProgram.emit_phase_mark(self, :effect_walking)
                mov :a, direct(FREE_ASKS) # an ask of no group taken in at the mark: asked from here
                beq "frame_effect_state"
                mov :a, :y
                and_ :a, imm(7)
                bne "frame_effect_free_bit"
                mov :x, direct(FREE_WORD) # a word's first effect: its asks taken, and forgotten
                mov :a, abs_x("asks_free")
                mov direct(FREE_NOW), :a
                mov :a, imm(0)
                mov abs_x("asks_free"), :a
                inc direct(FREE_WORD)
                label "frame_effect_free_bit"
                lsr direct(FREE_NOW)
                bcc "frame_effect_state"
                mov :a, imm(0) # asked: its marks read as below
                mov abs_y("effect_open_voices"), :a
                # Of no group, it is never cut off, so it starts (effect_start, which sets its state)
                # with nothing more looked at, after the song's frame where it does not outrank the
                # tune.
                SoundProgram.emit_song_frame_first(self, "frame_free_song")
                call "effect_start"
                bra "frame_effect_idle"
                label "frame_effect_state" # an effect not asked for, sounding or cut off has nothing to do
                mov :a, abs_y("effect_states")
                beq "frame_effect_idle"
                mov :x, :a # its state, kept a moment
                if timer && timer.counts_effects?
                  # An effect sounding moves on only with the effects' tick (Reference::Player#walk_effects_on_wake), and
                  # keeps the voices its last step marked for the tick that moves it.
                  mov :a, abs("effects_tick")
                  bne "frame_effect_ticking"
                  mov :a, :x
                  and_ :a, imm(STATE_ASKED | STATE_STOPPING)
                  beq "frame_effect_idle"
                  label "frame_effect_ticking"
                end
                mov :a, imm(0) # its marks read by voice_writes_planned: marked again from here
                mov abs_y("effect_open_voices"), :a
                mov :a, :x
                # One sounding, and neither asked nor cut off, with no step due this frame, counts the
                # frame off in effect_left and is not walked.
                and_ :a, imm(STATE_ASKED | STATE_STOPPING)
                bne "frame_effect_walked"
                mov :a, abs_y("effect_left_low")
                bne "frame_effect_waited"
                mov :a, abs_y("effect_left_high")
                beq "frame_effect_due_now"
                dec :a
                mov abs_y("effect_left_high"), :a
                mov :a, imm(0)
                label "frame_effect_waited"
                dec :a
                mov abs_y("effect_left_low"), :a
                bne "frame_effect_idle"
                mov :a, abs_y("effect_left_high")
                bne "frame_effect_idle"
                mov :a, :y
                call "effect_due"
                bra "frame_effect_idle"
                # Sounding, its next step or its end due now: its state is known, so effect_frame's
                # tests of it are passed over (effect_frame_due).
                label "frame_effect_due_now"
                SoundProgram.emit_song_frame_first(self, "frame_due_song")
                call "effect_frame_due"
                bra "frame_effect_idle"
                label "frame_effect_walked"
                SoundProgram.emit_song_frame_first(self, "frame_asked_song")
                call "effect_frame"
                label "frame_effect_idle"
                inc direct(EFFECT)
                mov :y, direct(EFFECT)
                cmp :y, imm(count)
                beq "frame_effects_done"
                jmp "frame_effect_one"
                label "frame_effects_done"
                SoundProgram.emit_phase_mark(self, :effects_walked)
                mov direct(FREE_ASKS), imm(0) # every one reached
                mov :a, direct(SONG_DONE)
                bne "frame_done"
                call "song_frame"
                label "frame_done"
                SoundProgram.emit_effects_marked_before_tick(self, count) if timer && timer.counts_effects?
                SoundProgram.emit_phase_mark(self, :walked)
                call "player_voice_steps" if steps
                SoundProgram.emit_phase_mark(self, :reading_ahead)
                call "voices_songs" # read ahead for the next wake's voices
                SoundProgram.emit_lanes_wake_end(self, lanes, timer: timer) if lanes
                SoundProgram.emit_wake_end(self, timer: timer)
              end
            end

            # The recorded parts' work at a wake's end, in the SPC700 assembler +spc+, +lanes+ a LanesAt: the
            # places' shapes stepped, the places kept for a reader, then their frames counted off and
            # the lanes due made ready, both for the next wake.
            def self.emit_lanes_wake_end(spc, lanes, timer: nil)
              spc.instance_eval do
                if lanes.shaped? && !timer
                  SoundProgram.emit_phase_mark(self, :places_stepping)
                  call "step_places"
                end
                SoundProgram.emit_phase_mark(self, :lanes_keeping)
                call "keep_place_recordings"
                SoundProgram.emit_phase_mark(self, :lanes_counting)
                call "count_places_off" unless timer
                SoundProgram.emit_phase_mark(self, :lanes_preparing)
                call "prepare_lanes" if lanes.songs?
              end
            end

            # The song's frame played in the walk, in the SPC700 assembler +spc+, before the effect in
            # Y where that effect does not outrank the tune and the song has not had its frame yet;
            # Y is the effect after. Its labels start +prefix+.
            def self.emit_song_frame_first(spc, prefix)
              spc.instance_eval do
                mov :a, direct(SONG_DONE)
                bne "#{prefix}_now"
                mov :a, abs_y("player_effect_places")
                cmp :a, direct(TUNE_PLACE)
                beq "#{prefix}_song"
                bcs "#{prefix}_now" # it outranks the tune
                label "#{prefix}_song"
                call "song_frame"
                mov direct(SONG_DONE), imm(1)
                mov :y, direct(EFFECT)
                label "#{prefix}_now"
              end
            end

            # The word of effect Y's bit set in effect_marked_words, for voice_writes_planned to look
            # through, in the SPC700 assembler +spc+, in a game of +words+ words of effects. A and X
            # are lost.
            def self.emit_effect_word_marked(spc, words)
              spc.instance_eval do
                if words > 8 # a byte of effect_marked_words holds eight words' bits
                  mov :a, abs_y("player_effect_marked_bytes")
                  mov :x, :a
                  mov :a, abs_y("player_effect_marked_bits")
                  or_ :a, abs_x("effect_marked_words")
                  mov abs_x("effect_marked_words"), :a
                else
                  mov :a, abs_y("player_effect_marked_bits")
                  or_ :a, abs("effect_marked_words")
                  mov abs("effect_marked_words"), :a
                end
              end
            end

            # ### Phase marks, for measuring
            #
            # Built inside ::marking_phases, the program writes a number to a DSP register the chip
            # does not use ($0E, fullsnes "SNES APU DSP Registers") as the wake reaches each of its
            # phases (PHASES, numbered in the order a wake reaches them), so a test reading the
            # DSP's writes in bsnes times each phase against its figure in EffectWakeCost. A mark is
            # two instructions, ten cycles, which a phase measured with them counts too. Built
            # anywhere else the program has none.
            PHASE_MARK = 0x0E
            PHASES = {
              deciding: 1,          # The mark answered, the asks not yet decided
              word_deciding: 2,     # ...a word of them begun (effects_decide_word)
              group_deciding: 3,    # ...an ask of a group begun (effect_asked_one)
              decided: 4,           # ...and every one decided
              switching: 5,         # A switch begun
              voices_planning: 6,   # The voices' work called
              voices_begun: 7,      # ...its start done, the song's parts held or not
              weighing: 8,          # ...an effect's voices weighed (voices_effect)
              weighed: 9,           # ...and it passed over, not looked at
              looking: 10,          # ...or looked at (voices_look)
              releasing: 11,        # ...the voices it holds let go of (voices_release)
              released: 12,         # ...and let go
              looked: 13,           # ...its step looked at, or nothing to do
              song_claiming: 14,    # ...the song's parts claiming their voices (voices_song)
              song_claimed: 15,     # ...and claimed
              looks_done: 16,       # ...every effect looked at, the voices' writes begun
              voices_written: 17,   # ...every voice written
              switch_logged: 18,    # The switch's entries logged
              effect_walking: 19,   # An effect walked by (frame_effect_one)
              effects_walked: 20,   # ...and the last, the song's frame not yet played where every effect outranks it
              walked: 21,           # The walk done: every effect and the song's frame
              reading_ahead: 22,    # The voices stepped, the read-ahead begun
              wake_ended: 23,       # The wake's work done
              # In a game whose songs have recorded parts (### Recorded parts), numbered after the rest:
              lanes_counting: 24,   # The places' frames being counted off, at the wake's end
              lanes_preparing: 25,  # ...and the lanes due at the next wake made ready
              lane_walking: 26,     # A lane's turn in the lanes' frame begun (song_lanes)
              lane_walked: 27,      # ...and every lane's done, the effects' too
              lanes_keeping: 28,    # The places' recordings being kept for a reader, before the wake's end
              lanes_releasing: 29,  # A switch letting the places go (release_places)
              lanes_released: 30,   # ...and let go
              lanes_opening: 31,    # A switch copying the song's lanes in (open_lanes)
              lanes_opened: 32,     # ...and copied
              walk_entry: 33,       # The song's walk order read for its next part
              lane_effect: 34,      # In a game whose effects have recorded parts: one's turn in the lanes' frame
              lane_effects_done: 35, # ...and the last's done
              places_stepping: 36,  # In a game whose recorded notes have a shape: the places' shapes stepped
              lanes_keyed: 37,      # The lanes' notes keyed on
              lanes_finished: 38,   # ...and their log entries and places set
              # In a game whose songs' recorded parts play at the music volume:
              song_relevelling: 39, # The song's frame begun, the notes held given a new level
              song_relevelled: 40,  # ...and given it, or the level as it was
              places_relevelling: 41, # The notes held told the new level, after the lanes are keyed (relevel_places)
              places_relevelled: 42,  # ...and told
              # In a game with recorded parts on a timer, outside any wake ("blank_mixed", "blanks_counted_since"):
              blank_counting: 43,     # A blank's counting begun (blanks_counted_since)
              blank_counted: 44,      # ...and done, the work it owes not
              blank_mixing: 45,       # One blank's owed work on the places begun (blank_mixed)
              blank_mixed: 46,        # ...and done
              blank_owing: 47,        # The check for work owed, called where a wake starts or the program waits (blank_mixed_owed)
              blank_owed: 48,         # ...and returned from, whatever it owed done
              held_mixing: 49,        # A tick held as a word's blank work starts, so its wake is due from here
              # In a game that plays its own sounds, at a blank ("### The game's own sounds"):
              own_sound_begun: 50,    # One's turn begun
              own_sound_made: 51,     # ...and its sound made, the turn about to be answered
              # In a game that plays its own recordings ("### The game's own recordings"):
              recording_turn_begun: 52, # A play's or a stop's turn begun
              recording_turn_held: 53, # ...and held for the next wake, about to be answered
              recordings_hearing: 54, # The wake's plays and stops begun
              recording_hearing: 55,  # ...one of them begun
              recordings_heard: 56,   # ...and all done
              recordings_kept: 57     # ...and the places kept for a reader
            }.freeze
            # Fiber-local (Thread.current[]), as tests run side by side: a build in a fiber of its own
            # makes no marks, and the tests that read them then fail
            PHASES_MARKED = :vblank_snes_sound_phases_marked

            # Builds made inside the block put phase marks in the program. For a test alone.
            def self.marking_phases
              before = Thread.current[PHASES_MARKED]
              Thread.current[PHASES_MARKED] = true
              yield
            ensure
              Thread.current[PHASES_MARKED] = before
            end

            # +phase+'s mark (PHASES), in a build made inside ::marking_phases.
            def self.emit_phase_mark(spc, phase)
              return unless Thread.current[PHASES_MARKED] == true

              spc.mov(spc.direct(Sound::DSP_ADDRESS), spc.imm(PHASE_MARK))
              spc.mov(spc.direct(Sound::DSP_DATA), spc.imm(PHASES.fetch(phase)))
            end

            # In a driver whose tick stops while the music is silent (Audio::SoundDriver's +silent_music_stops_ticks+),
            # at the start of a count's step: where the music volume the wake plays at (ASKED_LEVEL) is nought, no
            # tick comes and the count stays as it is, the code going on at +label+ (Reference::Player#timer_wake).
            # The count's own tick is cleared in "effects_tick" or "song_tick" as +tick+ names.
            def self.emit_silent_count_stands_still(spc, label, tick: "effects_tick")
              spc.instance_eval do
                mov :a, direct(ASKED_LEVEL)
                bne "#{label}_runs"
                mov abs(tick), :a
                jmp label
                label "#{label}_runs"
              end
            end

            # The effects' tempo count stepped on a wake of the timer (Reference::Player#step_tempo_counts,
            # TempoCount#stepped): it adds +timer+'s step, and where it comes round (the carry out of its 16
            # bits) the effects have a tick, left in "effects_tick" for the walk. A driver that names no
            # tempo for the effects ticks them on every wake, and keeps no count.
            def self.emit_effects_count_stepped(spc, timer, ends: false)
              return unless timer.counts_effects?
              if timer.on_song_tempo # the song's count steps here, after the song's start sets it, so the effects' tick is known to the asks
                emit_next_tick_kept(spc)
                emit_song_count_started(spc, timer, ends: ends)
                spc.call("song_count_stepped")
                spc.call("effects_marked_late")
                return
              end
              if timer.count_at_song_start
                emit_next_tick_kept(spc)
                emit_effects_count_stepped_with_share(spc, timer, ends: ends)
                spc.call("effects_marked_late")
                return
              end

              step = timer.effect_step
              spc.instance_eval do
                SoundProgram.emit_silent_count_stands_still(self, "effects_count_silent") if timer.silent_stops
                mov :a, abs("effects_count_low")
                clrc
                adc :a, imm(step & 0xFF)
                mov abs("effects_count_low"), :a
                mov :a, abs("effects_count_high")
                adc :a, imm(step >> 8)
                mov abs("effects_count_high"), :a
                mov :a, imm(0)
                adc :a, imm(0)
                mov abs("effects_tick"), :a
                label "effects_count_silent" if timer.silent_stops
                mov :a, abs("effects_count_low") # and whether the wake after this one will tick
                clrc
                adc :a, imm(step & 0xFF)
                mov :a, abs("effects_count_high")
                adc :a, imm(step >> 8)
                mov :a, imm(0)
                adc :a, imm(0)
                mov abs("effects_next_tick"), :a
              end
            end

            # In a driver whose effects tick on the song's count (`effects_tempo: :song`), the wake's start: a switch to a
            # song, seen before the wake's count steps (song_count_stepped, after the switch), sets the song's count and its
            # share to the driver's figure, where the driver names one (Reference::Player#step_tempo_counts).
            def self.emit_song_count_started(spc, timer, ends:)
              start = timer.count_at_song_start or return
              emit_song_start_test(spc, "song_start", ends: ends)
              spc.instance_eval do
                mov :a, imm(start & 0xFF)
                mov abs("song_count_low"), :a
                mov abs("effects_share_low"), :a
                mov :a, imm(start >> 8)
                mov abs("song_count_high"), :a
                mov abs("effects_share_high"), :a
                label "song_start_unset"
              end
            end

            # Goes on where a song starts on this wake, and to +label+_unset where none does:
            # the switch the wake is about to make (frame_switch), seen before the count steps. A
            # song that played once and is still named, with no stop, starts nothing, as it ends
            # (SONG_ENDING in PLAYING) and after (SONG_ENDED, kept where +ends+, a game with one).
            def self.emit_song_start_test(spc, label, ends:)
              spc.instance_eval do
                mov :a, direct(ASKED_SONG)
                beq "#{label}_unset"
                mov :a, direct(ASKED_STOPS)
                and_ :a, imm(STOPS_FIELD >> 8)
                cmp :a, direct(STOPS_SEEN)
                bne "#{label}_set"
                mov :a, direct(PLAYING)
                and_ :a, imm(SONG_ENDING - 1)
                cmp :a, direct(ASKED_SONG)
                beq "#{label}_unset"
                if ends
                  mov :a, direct(PLAYING)
                  bne "#{label}_set"
                  mov :a, direct(SONG_ENDED)
                  cmp :a, direct(ASKED_SONG)
                  beq "#{label}_unset"
                end
                label "#{label}_set"
              end
            end

            # ### A tick the wake before did not see coming
            #
            # A wake marks the effects whose next step is due only where it works out that the next
            # wake ticks them (effects_next_tick). A song's start on that next wake can change the
            # answer: it can set the count, or bring a faster tempo to a count the effects share. So
            # the wake keeps what the last one worked out, and marks the effects itself where a tick
            # came unforeseen.
            def self.emit_next_tick_kept(spc)
              spc.instance_eval do
                mov :a, abs("effects_next_tick")
                mov abs("effects_tick_foreseen"), :a
              end
            end

            # effects_marked_late, after the count has stepped: see emit_next_tick_kept. A is lost,
            # and Y.
            def self.emit_effects_marked_late(spc, count)
              spc.label("effects_marked_late")
              if count.positive?
                spc.instance_eval do
                  mov :a, abs("effects_tick")
                  beq "late_marks_done"
                  mov :a, abs("effects_tick_foreseen")
                  bne "late_marks_done"
                  mov :a, abs("effects_next_tick")
                  mov abs("effects_tick_foreseen"), :a
                  mov :a, imm(1) # effect_due marks only for a tick to come
                  mov abs("effects_next_tick"), :a
                end
                emit_effects_marked_before_tick(spc, count, at: "late")
                spc.instance_eval do
                  mov :a, abs("effects_tick_foreseen")
                  mov abs("effects_next_tick"), :a
                  label "late_marks_done"
                end
              end
              spc.ret
            end

            # The effects' count where a song's start sets it (Reference::Player#step_tempo_counts, in the SPC700
            # assembler +spc+): a switch to a song, seen before the wake's count steps, sets the count and its
            # share to the driver's figure. The count adds its share while that is not nought, and its step
            # after; a tick clears the share (Reference::Player::TempoCount#stepped).
            def self.emit_effects_count_stepped_with_share(spc, timer, ends:)
              step = timer.effect_step
              start = timer.count_at_song_start
              loaded = lambda do |name|
                spc.instance_eval do
                  mov :a, abs("effects_share_low")
                  mov abs("effects_added_low"), :a
                  mov :a, abs("effects_share_high")
                  mov abs("effects_added_high"), :a
                  or_ :a, abs("effects_added_low")
                  bne "effects_added_#{name}"
                  mov :a, imm(step & 0xFF)
                  mov abs("effects_added_low"), :a
                  mov :a, imm(step >> 8)
                  mov abs("effects_added_high"), :a
                  label "effects_added_#{name}"
                end
              end
              emit_song_start_test(spc, "effects_start", ends: ends)
              spc.instance_eval do
                mov :a, imm(start & 0xFF)
                mov abs("effects_count_low"), :a
                mov abs("effects_share_low"), :a
                mov :a, imm(start >> 8)
                mov abs("effects_count_high"), :a
                mov abs("effects_share_high"), :a
                label "effects_start_unset"
                SoundProgram.emit_silent_count_stands_still(self, "effects_count_silent") if timer.silent_stops
              end
              loaded.call("now")
              spc.instance_eval do
                mov :a, abs("effects_count_low")
                clrc
                adc :a, abs("effects_added_low")
                mov abs("effects_count_low"), :a
                mov :a, abs("effects_count_high")
                adc :a, abs("effects_added_high")
                mov abs("effects_count_high"), :a
                mov :a, imm(0)
                adc :a, imm(0)
                mov abs("effects_tick"), :a
                beq "effects_share_kept"
                mov :a, imm(0)
                mov abs("effects_share_low"), :a
                mov abs("effects_share_high"), :a
                label "effects_share_kept"
                label "effects_count_silent" if timer.silent_stops
              end
              loaded.call("next") # and whether the wake after this one will tick
              spc.instance_eval do
                mov :a, abs("effects_count_low")
                clrc
                adc :a, abs("effects_added_low")
                mov :a, abs("effects_count_high")
                adc :a, abs("effects_added_high")
                mov :a, imm(0)
                adc :a, imm(0)
                mov abs("effects_next_tick"), :a
              end
            end

            # The end of a wake, where the next wake ticks the effects: each effect sounding whose next step is due then
            # is marked (effect_due), so voice_writes_planned looks at its voices then and no sooner.
            def self.emit_effects_marked_before_tick(spc, count, at: "frame")
              spc.instance_eval do
                mov :a, abs("effects_next_tick")
                beq "#{at}_marked_before_tick"
                mov direct(EFFECT), imm(0)
                label "#{at}_mark_one"
                mov :y, direct(EFFECT)
                mov :a, abs_y("effect_states")
                cmp :a, imm(STATE_RUNNING)
                bne "#{at}_mark_next"
                mov :a, abs_y("effect_left_low")
                or_ :a, abs_y("effect_left_high")
                bne "#{at}_mark_next"
                mov :a, :y
                call "effect_due"
                label "#{at}_mark_next"
                inc direct(EFFECT)
                mov :a, direct(EFFECT)
                cmp :a, imm(count)
                bne "#{at}_mark_one"
                label "#{at}_marked_before_tick"
              end
            end

            # In the SPC700 assembler +spc+, A lost: the timer's counter read, which finds a tick as
            # it falls and clears it, and added to TICK_HELD.
            def self.emit_tick_held(spc)
              spc.instance_eval do
                mov :a, direct(Strikes::TIMER_0_COUNTER)
                clrc
                adc :a, direct(TICK_HELD)
                mov direct(TICK_HELD), :a
              end
            end

            # turn_taken, in the SPC700 assembler +spc+: where a turn of the ring is done with. The
            # console sets out the next turn of a blank as soon as this one is answered, so the
            # program watches mailbox 0 alone until the turn's number moves, TURN_LOOKS times at
            # most, and reads that turn before it wakes ("### The blank counter"). A blank stored
            # alone meanwhile moves the counter and not the number, so it is left for the wait to
            # see. The timer is read at each look, so a tick is found when it falls, and its wake
            # held in TICK_HELD until the turns are in (turn_done). Y is lost.
            def self.emit_turn_taken(spc)
              spc.instance_eval do
                label "turn_taken"
                mov :y, imm(TURN_LOOKS)
                label "turn_look"
                SoundProgram.emit_tick_held(self)
                mov :a, direct(Sound::PORTS[0])
                eor :a, direct(Sound::LAST_ANSWERED)
                and_ :a, imm(0x0F)
                bne "turn_next_there"
                mov :a, direct(TURN_MORE_HELD)
                bne "turn_look" # the blank's further turns are on their way
                dec :y
                bne "turn_look"
                label "turn_done"
                mov :a, direct(TICK_HELD)
                bne "turn_wake"
                jmp "wait"
                # A tick's wake: mailbox 0 is looked at once first, and what is there is taken in
                # before the wake, a turn with its blank or a blank alone, which comes back here
                # through turn_done. The look is made after the tick, on the sound unit's own order,
                # so a wake misses only what was not there then.
                label "turn_wake"
                mov :a, direct(Sound::PORTS[0])
                cmp :a, direct(Sound::LAST_ANSWERED)
                bne "turn_next_there"
                mov direct(TICK_HELD), imm(0)
                jmp "timer_wake"
                label "turn_next_there"
                jmp "wait_mailbox_read"
              end
            end

            # In the SPC700 assembler +spc+, from "wait_port_changed" with A the byte just read from mailbox 0: a
            # blank alone (the turn's number as it was) is told to "blanks_counted_since" until the timer has
            # started, and then answered by nothing, back to "wait"; a turn goes on at "wait_turn_taken" with A the
            # byte ("### The blank counter"). It is short on purpose: a tick that falls while it runs is found after it.
            def self.emit_blank_told(spc, mixes: false)
              spc.instance_eval do
                mov :x, :a
                SoundProgram.emit_tick_held(self) # a tick that fell as the word came is read before the blank is counted
                mov :a, :x
                eor :a, direct(Sound::LAST_ANSWERED)
                and_ :a, imm(0x0F)
                bne "wait_turn_there"
                mov :a, abs("timer_started") # a blank alone: once the timer has started, nothing is counted
                bne "wait_blank_alone_done" unless mixes # ...but the places' blank work, where recorded parts sound
                SoundProgram.emit_phase_mark(self, :blank_counting)
                call "blanks_counted_since"
                SoundProgram.emit_phase_mark(self, :blank_counted)
                label "wait_blank_alone_done"
                mov direct(Sound::LAST_ANSWERED), :x # nothing to answer, since only a turn's number is waited for
                jmp "turn_done" # a tick held comes to its wake
                label "wait_turn_there"
                mov :a, abs("timer_started")
                bne "wait_turn_counted" unless mixes
                SoundProgram.emit_phase_mark(self, :blank_counting)
                call "blanks_counted_since"
                SoundProgram.emit_phase_mark(self, :blank_counted)
                label "wait_turn_counted"
                if mixes # the blank's work on the places, before its turn is taken (see above)
                  mov :a, :x
                  push :a
                  SoundProgram.emit_tick_held(self) # counting is done: a tick that fell in it is read before the work
                  if Thread.current[PHASES_MARKED] # a measured build marks a wake that is due as this work starts
                    beq "wait_turn_no_tick"
                    SoundProgram.emit_phase_mark(self, :held_mixing)
                    label "wait_turn_no_tick"
                  end
                  call "blank_mixed_owed"
                  pop :a
                  mov :x, :a
                end
                SoundProgram.emit_tick_held(self) # counting the blank and taking its turn is long: the timer is read between
                mov :a, :x
                label "wait_turn_taken"
              end
            end

            # The blank counted, as a routine (call "blank_counted"): the timer starts at the blank that is the
            # driver's first one, +first+'s mark where it names one. Where the timer has started it returns at once.
            def self.emit_blank_counted(spc, target, first = nil, mixes: false)
              spc.instance_eval do
                label "blanks_counted_since"
                # X the byte read from mailbox 0, kept; A lost. The blanks it counts from the last it saw, which went
                # back when a turn stored the counter's old value late (#emit_blank_stored) are none.
                mov :a, :x
                and_ :a, imm(0xF0)
                cmp :a, direct(BLANK_LAST)
                beq "blanks_counted_none"
                setc
                sbc :a, direct(BLANK_LAST)
                bmi "blanks_counted_none"
                lsr :a
                lsr :a
                lsr :a
                lsr :a
                label "blanks_counted_each"
                push :a
                call "blank_counted"
                pop :a
                dec :a
                bne "blanks_counted_each"
                mov :a, :x
                and_ :a, imm(0xF0)
                mov direct(BLANK_LAST), :a
                label "blanks_counted_none"
                ret
                label "blank_counted"
                mov :a, abs("timer_started")
                beq "timer_start_marks"
                # The timer is running: the blank's own work on the places ("blank_mixed", the mix of Reference's blank)
                # is owed. It is done where the program next waits or a wake starts, so the words this blank brought
                # are read first: a tick that falls while the work runs is then found after them, as the interpreter
                # hears a request at the first wake after its blank.
                inc direct(BLANK_OWED) if mixes
                ret
                label "timer_start_marks"
                if first # the timer starts at the mark that is the driver's, and counts to its first wake
                  mov :a, abs("timer_marks")
                  inc :a
                  mov abs("timer_marks"), :a
                  cmp :a, imm(first.mark)
                  beq "timer_start"
                  ret
                end
                label "timer_start"
                mov direct(Strikes::TIMER_0_TARGET), imm((first ? first.counts : target) & 0xFF)
                if first
                  mov :a, imm(1)
                  mov abs("timer_first_pending"), :a
                end
                mov direct(Strikes::TIMER_CONTROL), imm(Strikes::TIMER_0_ON)
                mov :a, direct(Strikes::TIMER_0_COUNTER)
                mov :a, imm(1)
                mov abs("timer_started"), :a
                ret
              end
            end

            # The wake's end, in the SPC700 assembler +spc+: counted done, and counted late where the
            # console has already written mailbox 0 again. Every word the console sends at a blank
            # starts with a new number there (emit_mark_sent), and between blanks it sends a game on
            # the program nothing, so a number the program has not answered means the next blank's
            # words have begun while this wake went on: it ended past its frame (WAKES_LATE). A checked
            # run fails on any (CheckedRun#late_moments_difference), however small the overrun.
            def self.emit_wake_end(spc, timer: nil)
              emit_phase_mark(spc, :wake_ended)
              spc.instance_eval do
                incw direct(WAKES_DONE)
                if timer # a mark may come while a wake on the timer runs, and that is no overrun
                  jmp "wait"
                else
                  mov :a, direct(Sound::PORTS[0])
                  cmp :a, direct(Sound::LAST_ANSWERED)
                  beq "wake_ended_in_time"
                  incw direct(WAKES_LATE)
                  label "wake_ended_in_time"
                  jmp "wait"
                end
              end
            end

            # A new level reaching the notes held, a held song's too, in the order they were first held
            # (Reference::Player#apply_music_volume): in the song's frame, or, where the song's frame waits for its
            # tick, in "song_level_applied", which a wake with no tick calls alone (Reference::Player#timer_wake).
            # X and Y are lost.
            def self.emit_level_reaches_held_notes(spc, lane_levels)
              full = IR::Tunes::FULL_LEVEL
              spc.instance_eval do
                SoundProgram.emit_phase_mark(self, :song_relevelling) if lane_levels
                mov :a, direct(ASKED_LEVEL)
                eor :a, imm(full)
                cmp :a, direct(LEVEL_NOW)
                beq "frame_level_kept"
                mov direct(LEVEL_NOW), :a
                mov direct(ORDER_AT), imm(0)
                label "frame_relevel_part"
                mov :a, direct(ORDER_AT)
                cmp :a, direct(HELD_COUNT)
                beq "frame_level_kept"
                mov :y, :a
                mov :a, abs_y(lane_levels ? "held_order" : HELD_ORDER)
                bmi "frame_relevel_lane" if lane_levels
                mov :y, :a
                mov :a, abs_y(PART_OF_VOICE)
                mov direct(PART), :a
                mov :y, :a
                mov :a, abs_y("player_part_places")
                mov :x, :a
                call "player_relevel"
                label "frame_relevel_next" if lane_levels
                inc direct(ORDER_AT)
                bra "frame_relevel_part"
                if lane_levels # a lane: logged where its note took the level (relevel_lanes)
                  label "frame_relevel_lane"
                  and_ :a, imm(HELD_LANE ^ 0xFF)
                  mov :x, :a
                  mov :a, abs_x("lane_releveled")
                  beq "frame_relevel_next"
                  push :a
                  mov :a, imm(0)
                  mov abs_x("lane_releveled"), :a
                  pop :a
                  call "lane_logged_loudness"
                  bra "frame_relevel_next"
                end
                label "frame_level_kept"
                SoundProgram.emit_phase_mark(self, :song_relevelled) if lane_levels
              end
            end

            # The song's frame (Reference::Player#play_song_frame): a new level reaching the notes held,
            # then, unless the song is held, each part's event. +done+ is the label after it. With +plan+
            # the notes held are given the level in the order they were first held since the song last
            # changed hands (HELD_ORDER), as Reference::Player#apply_music_volume walks them, and the
            # parts play at the song's rank.
            #
            # With +lanes+, the parts are walked in the song's own walk order (CompactSongs#walk_orders),
            # each lane among the voice parts where the song wrote it, as
            # Reference::Player#play_song_frame walks them. A lane's entry there only logs what its
            # frame kept: that frame was played with the voices' work (play_lanes), which counts the
            # places free too.
            #
            # With +lane_levels+, the held order names the song's lanes too (HELD_LANE), each logged where a new
            # level reached its note (relevel_lanes). With +level_routine+ the new level is given in the routine
            # "song_level_applied", called here.
            def emit_song_frame(spc, levels, done, lanes: false, walked: nil, lane_levels: false, level_routine: false)
              walked ||= done
              spc.instance_eval do
                if levels # a new level reaches the notes held, a held song's too (Reference::Player#apply_music_volume)
                  SoundProgram.emit_level_reaches_held_notes(self, lane_levels) unless level_routine
                  call "song_level_applied" if level_routine
                end
                mov :a, direct(HELD) # a held song's frame stands still, and none of its notes start
                bne done
                mov direct(RANK), direct(TUNE_PLACE)
                mov direct(EFFECT_WALK), imm(0)
                if lanes
                  mov :a, direct(PLAYING)
                  beq done
                  mov :a, abs("walk_from")
                  mov abs("walk_at"), :a
                  label "frame_walk_entry"
                  SoundProgram.emit_phase_mark(self, :walk_entry)
                  mov :y, abs("walk_at")
                  mov :a, abs_y("player_walk_orders")
                  cmp :a, imm(CompactSongs::WALK_END)
                  beq walked
                  inc abs("walk_at")
                  cmp :a, imm(CompactSongs::WALK_LANE)
                  bcs "frame_walk_lane"
                  mov direct(PART), :a # a voice part, by its place
                  mov :y, :a
                  mov :a, abs_y("player_part_places")
                  mov :x, :a
                  call "player_part"
                  bra "frame_walk_entry"
                  label "frame_walk_lane"
                  and_ :a, imm(CompactSongs::WALK_LANE - 1)
                  call "write_lane_log" # its frame was played with the voices' work (play_lanes)
                  bra "frame_walk_entry"
                  next
                end
                mov :x, imm(PARTS)
                mov direct(PART), imm(0)
                label "frame_walk_part"
                mov :a, direct(PART)
                cmp :a, direct(PART_COUNT)
                beq walked
                call "player_part"
                mov :a, :x
                clrc
                adc :a, imm(PART_BYTES)
                mov :x, :a
                inc direct(PART)
                bra "frame_walk_part"
              end
            end

            # One part's frame, X its place: its event played where its wait has run out, and the frame
            # counted off.
            #
            # With +plan+ the event takes its voice first (player_claim), and plays nothing where it may
            # not; and an effect's note is played at its own volume, never the music's.
            def emit_part(spc, rows_at, levels, steps:, fades:, drum_swells: false, sides_at: nil, unsounding_notes: false,
                          note_volumes: false)
              compact = CompactSongs
              spc.instance_eval do
                label "player_part"
                mov :a, direct_x(STOPPED_PART)
                beq "player_part_on"
                ret
                label "player_part_on"
                mov :a, direct_x(LEFT)
                or_ :a, direct_x(LEFT + 1)
                beq "player_event"
                jmp "player_count"
                label "player_event"
                call "player_read"
                cmp :a, imm(compact::VOLUME)
                bne "player_not_volume"
                call "player_read"
                mov direct_x(LEVEL), :a
                bra "player_event"
                label "player_not_volume"
                cmp :a, imm(compact::ENVELOPE)
                bne "player_not_envelope"
                call "player_read"
                mov direct_x(ENVELOPE_SET), :a
                bra "player_event"
                label "player_not_envelope"
                cmp :a, imm(compact::PAN)
                bne "player_not_pan"
                call "player_read"
                call "player_read"
                bra "player_event"
                label "player_not_pan"
                cmp :a, imm(compact::LOOP)
                bne "player_not_loop"
                call "player_read"
                push :a
                call "player_read"
                mov direct_x(STREAM + 1), :a
                pop :a
                mov direct_x(STREAM), :a
                bra "player_event"
                label "player_not_loop"
                cmp :a, imm(compact::STOP)
                bne "player_not_stop"
                mov :a, imm(1)
                mov direct_x(STOPPED_PART), :a
                ret
                label "player_not_stop"
                cmp :a, imm(compact::REST)
                bne "player_note"
                call "player_rest_sounded"
                jmp "player_wait"
                label "player_note"
                if note_volumes
                  cmp :a, imm(compact::NOTE_VOLUME)
                  bne "player_note_at_volume"
                  call "player_read"
                  mov direct_x(OWN_VOLUME), :a
                  jmp "player_event"
                  label "player_note_at_volume"
                end
                if unsounding_notes
                  cmp :a, imm(compact::SILENT)
                  bne "player_note_sounds"
                  call "player_read"
                  SoundProgram.emit_note_row(self, "player_row_unsounding")
                  call "player_note_unsounding"
                  jmp "player_wait"
                  label "player_note_sounds"
                end
                SoundProgram.emit_note_row(self, "player_row")
                call "player_note_sounded"
                jmp "player_wait"

                # player_rest_sounded and player_note_sounded, X a part's place (and for a note, ROW its
                # row): the event heard, its voice taken first where there are effects, and logged. An
                # effect's start (effect_start) calls them for its first frame's events. X is kept.
                label "player_rest_sounded"
                mov direct(SOUNDS), imm(0)
                call "player_claim"
                bcc "player_rest_heard"
                ret
                label "player_rest_heard"
                if steps # and holds it still
                  mov :y, direct_x(VOICE)
                  call "player_voice_stop"
                end
                # A rest lets the voice go, written by voice_writes_planned.
                if levels # logged at its written volume, and heard at nought; an effect's at its own
                  mov :a, direct(EFFECT_WALK)
                  beq "player_rest_song"
                  mov :a, direct_x(LEVEL)
                  mov direct(LOG_LEVEL), :a
                  bra "player_rest_logged"
                  label "player_rest_song"
                  call "player_written"
                  xcn :a
                  mov direct(LOG_LEVEL), :a
                  mov :a, imm(0)
                  mov direct_x(WRITTEN), :a
                  label "player_rest_logged"
                else
                  mov :a, direct_x(LEVEL)
                  mov direct(LOG_LEVEL), :a
                end
                mov :a, direct(PART)
                or_ :a, imm(RESTED)
                mov :y, imm(0)
                jmp "player_log" # it returns from there

                if unsounding_notes
                  label "player_note_unsounding"
                  mov direct(SOUNDS), imm(0)
                  bra "player_note_claimed"
                end
                label "player_note_sounded"
                mov direct(SOUNDS), imm(1)
                label "player_note_claimed" if unsounding_notes
                call "player_claim"
                bcc "player_note_heard"
                ret
                label "player_note_heard"
                SoundProgram.emit_note_loudness(self, rows_at, levels, kept: false) # voice_writes_planned writes the chip (player_note_dsp)
                unless levels # player_note_loudness set it
                  mov :a, direct_x(LEVEL)
                  mov direct(LOG_LEVEL), :a
                end
                mov :a, direct(ROW + 1)
                beq "player_note_logged_low"
                mov :a, imm(NOTE_HIGH_ROW)
                label "player_note_logged_low"
                or_ :a, direct(PART)
                mov :y, direct(ROW)
                if fades || drum_swells
                  call "player_log"
                  call "player_swell_rises"
                  steps ? jmp("player_voice_start") : ret
                elsif steps
                  call "player_log"
                  jmp "player_voice_start" # it returns from there
                else
                  jmp "player_log"
                end
                label "player_note_dsp" # for voice_writes_planned: the note's writes to the chip, X and ROW as above
                SoundProgram.emit_note_loudness(self, rows_at, levels, kept: true)
                SoundProgram.emit_note_writes(self, levels, fades, sides_at: sides_at)
                ret
                if sides_at && levels # by voice, the side of the note it was last given (#emit_side_kept)
                  label "voice_sides"
                  data_bytes([VBlank::Audio::Pan::LEFT_BITS | VBlank::Audio::Pan::RIGHT_BITS] * DSPWrites::CHANNEL_VOICES.size)
                end
                label "player_wait"
                call "player_read_wait"
                # A part whose next byte is its stop has nothing more to play, and its stop is heard
                # by nothing: it is stopped here, so no frame of its own is walked, or looked at
                # first (voice_writes_planned), to read the stop. READ_AT is where the wait's last byte was
                # read.
                mov :y, imm(1)
                mov :a, direct_ind_y(READ_AT)
                cmp :a, imm(compact::STOP)
                bne "player_count"
                mov :a, imm(1)
                mov direct_x(STOPPED_PART), :a
                ret
                label "player_count"
                mov :a, direct_x(LEFT)
                setc
                sbc :a, imm(1)
                mov direct_x(LEFT), :a
                mov :a, direct_x(LEFT + 1)
                sbc :a, imm(0)
                mov direct_x(LEFT + 1), :a
                ret
              end
            end

            # ROW set from a note's first stream byte in A, a LONG_ROW's second read with
            # player_read. +done+ is the label after, one of its own for each place this is written.
            def emit_note_row(spc, done)
              compact = CompactSongs
              spc.instance_eval do
                mov direct(ROW), :a
                mov direct(ROW + 1), imm(0)
                cmp :a, imm(compact::LONG_ROW)
                bne done
                call "player_read"
                clrc
                adc :a, imm(compact::ROW_LIMIT)
                mov direct(ROW), :a
                mov :a, imm(0)
                adc :a, imm(0)
                mov direct(ROW + 1), :a
                label done
              end
            end

            # A note's row and loudness, X a part's place and ROW its row: WORK the row's place in the
            # pitch table, and in a game that sets the music volume what the note writes (VOLUME_NOW,
            # SOURCE_NOW) and logs (LOG_LEVEL), an effect's at its own volume and a song's at the
            # music's. Where +kept+, a song part's written volume is left as it is
            # (player_note_loudness_kept), for voice_writes_planned, which writes the note before the wake
            # walks it.
            def emit_note_loudness(spc, rows_at, levels, kept:)
              spc.instance_eval do
                movw :ya, direct(ROW) # the row's place: three bytes a row
                addw :ya, direct(ROW)
                addw :ya, direct(ROW)
                mov direct(WORK), imm(rows_at & 0xFF)
                mov direct(WORK + 1), imm(rows_at >> 8)
                addw :ya, direct(WORK)
                movw direct(WORK), :ya
                loudness = kept ? "player_note_loudness_kept" : "player_note_loudness"
                if levels # an effect's note at its own volume, a song's at the music's
                  mov :a, direct(EFFECT_WALK)
                  beq "#{loudness}_of_song"
                  mov :a, direct_x(LEVEL)
                  mov direct(VOLUME_NOW), :a
                  mov direct(LOG_LEVEL), :a
                  mov :y, imm(2)
                  mov :a, direct_ind_y(WORK)
                  mov direct(SOURCE_NOW), :a
                  bra "#{loudness}_loud"
                  label "#{loudness}_of_song"
                  call loudness
                  label "#{loudness}_loud"
                end
              end
            end

            # A note's writes to the chip, X a part's place and WORK its row's place (#emit_note_loudness):
            # the voice's registers, as DSPWrites.song_note, .wave and .noise write them, and its key-on.
            # With +fades+, a square note's envelope is its part's (CompactSongs, "Fades"). With +sides_at+, where
            # the side table is, the note's side is read by its row first, and each of its volume registers
            # written from it (#emit_sided_volumes).
            def emit_note_writes(spc, levels, fades, sides_at: nil)
              dsp = DSPWrites
              side = SoundProgram.side_now(levels)
              spc.instance_eval do
                if sides_at
                  SoundProgram.emit_side_read(self, sides_at, into: side)
                  SoundProgram.emit_side_kept(self, side) if levels
                end
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::NOISE_VOICE)
                bne "player_tone"
                call "player_noise"
                bra "player_key_on"
                label "player_tone"
                mov :a, direct_x(VOICE)
                xcn :a
                mov direct(Sound::DSP_ADDRESS), :a
                if sides_at
                  SoundProgram.emit_sided_volumes(self, "player_tone_sides", side: side) { mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL)) }
                else
                  mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL))
                  mov direct(Sound::DSP_DATA), :a
                  inc direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), :a
                end
                mov :y, imm(0)
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, (levels ? direct(SOURCE_NOW) : direct_ind_y(WORK))
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                if fades # a note with an envelope of its own (CompactSongs, "Fades")
                  mov :a, direct_x(ENVELOPE_SET)
                  bmi "player_tone_fades" # bit 7 clear: a note that holds (CompactSongs::CHANGES_ALONE)
                end
                mov direct(Sound::DSP_DATA), imm(dsp::ADSR_OFF)
                inc direct(Sound::DSP_ADDRESS)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), imm(dsp::FIXED_TOP)
                if fades
                  bra "player_key_on"
                  label "player_tone_fades"
                  mov direct(BITS), :a
                  and_ :a, imm(CompactSongs::ENVELOPE_FADES)
                  beq "player_tone_swells"
                  mov direct(Sound::DSP_DATA), imm(dsp::ATTACK) # fading out: the sustain's fade, and no gain
                  inc direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), direct(BITS)
                  bra "player_key_on"
                  # Swelling in: the gain fixed at the note's loudness, and the volume at the top. The
                  # walk sets the gain rising once the key-on has taken (player_swell_rises).
                  label "player_tone_swells"
                  mov direct(Sound::DSP_DATA), imm(dsp::ADSR_OFF)
                  inc direct(Sound::DSP_ADDRESS)
                  inc direct(Sound::DSP_ADDRESS)
                  mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL))
                  (dsp::VOLUME_STEP.bit_length - 1).times { lsr :a } # the note's loudness, 0 to 15
                  mov :y, :a
                  mov :a, abs_y("swell_gains")
                  mov direct(Sound::DSP_DATA), :a
                  mov :a, direct_x(VOICE)
                  xcn :a
                  mov direct(Sound::DSP_ADDRESS), :a
                  if sides_at
                    SoundProgram.emit_sided_volumes(self, "player_tone_swell_sides", side: side) { mov :a, imm(dsp.swell_top(0)) }
                  else
                    mov direct(Sound::DSP_DATA), imm(dsp.swell_top(0))
                    inc direct(Sound::DSP_ADDRESS)
                    mov direct(Sound::DSP_DATA), imm(dsp.swell_top(0))
                  end
                end
                label "player_key_on"
                mov :y, direct_x(VOICE) # key-off's bit cleared, then key-on (DSPWrites.key_on)
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                eor :a, imm(0xFF)
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_OFF)
                and_ :a, direct(Sound::DSP_DATA)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::KEY_ON)
                mov direct(Sound::DSP_DATA), direct(BITS)
              end
            end

            # player_noise: a noise part's hit, X its place and WORK its row, as DSPWrites.noise writes it
            # but for the key-on: the volume registers, then the generator at the row's clock (a row of
            # CompactSongs::GENERATOR_ROW) or the metallic recording at the row's pitch, and the fade.
            # FLG's low five bits are the generator's clock and the rest are left as they are, and NON
            # switches the noise voice to the generator or back to its recording (fullsnes, "SNES APU
            # DSP Noise").
            #
            # With +drum_swells+, a hit whose envelope byte swells (CompactSongs::ENVELOPE_FADES clear)
            # climbs as DSPWrites.hit_envelope writes it: the rising gain, and the volume at the top.
            #
            # With +sides+, each pair of its volume registers is written from the side read for the hit (#emit_sided_volumes).
            def emit_noise_note(spc, levels, drum_swells: false, sides: false)
              dsp = DSPWrites
              base = dsp::NOISE_VOICE << 4
              side = SoundProgram.side_now(levels)
              spc.instance_eval do
                label "player_noise"
                mov direct(Sound::DSP_ADDRESS), imm(base + dsp::VOLUME_LEFT)
                if sides
                  SoundProgram.emit_sided_volumes(self, "player_noise_sides", side: side) { mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL)) }
                else
                  mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL))
                  mov direct(Sound::DSP_DATA), :a
                  inc direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), :a
                end
                mov :y, imm(1)
                mov :a, direct_ind_y(WORK)
                bmi "player_noise_generator"
                dec :y # a rattle: the row's pitch and recording, and the voice off the generator
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::NOISE_ON)
                mov direct(Sound::DSP_DATA), imm(0)
                bra "player_noise_envelope"
                label "player_noise_generator"
                inc direct(Sound::DSP_ADDRESS) # the looping recording beside the generator, at $1000
                mov direct(Sound::DSP_DATA), imm(0)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), imm(dsp::PITCH_ONE >> 8)
                inc :y
                mov :a, direct_ind_y(WORK)
                inc direct(Sound::DSP_ADDRESS)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::FLAGS)
                mov :a, direct(Sound::DSP_DATA)
                and_ :a, imm(dsp::SWITCHES)
                mov direct(BITS), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(WORK)
                and_ :a, imm(dsp::NOISE_CLOCK)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                mov direct(Sound::DSP_ADDRESS), imm(dsp::NOISE_ON)
                mov direct(Sound::DSP_DATA), imm(1 << dsp::NOISE_VOICE)
                label "player_noise_envelope"
                if drum_swells
                  mov :a, direct_x(ENVELOPE_SET)
                  and_ :a, imm(CompactSongs::ENVELOPE_FADES)
                  bne "player_noise_fades"
                  mov direct(Sound::DSP_ADDRESS), imm(base + dsp::ADSR1)
                  mov direct(Sound::DSP_DATA), imm(dsp::ADSR_OFF)
                  # The gain fixed at the hit's loudness, its volume register's level against the top
                  # it swells at (a rattle's level is not scaled for the generator's swing); the walk
                  # sets it rising once the key-on has taken (player_swell_rises).
                  push :x
                  mov :a, (levels ? direct(VOLUME_NOW) : direct_x(LEVEL))
                  push :a
                  mov :x, imm(dsp.swell_top(dsp::NOISE_VOICE))
                  mov :y, imm(2)
                  mov :a, direct_ind_y(WORK)
                  cmp :a, imm(Samples::METALLIC)
                  bne "player_noise_hiss_top"
                  mov :x, imm(dsp.swell_top(0))
                  label "player_noise_hiss_top"
                  pop :a
                  mov :y, imm(dsp::FIXED_TOP)
                  mul :ya
                  div :ya, :x
                  pop :x
                  mov direct(Sound::DSP_ADDRESS), imm(base + dsp::GAIN)
                  mov direct(Sound::DSP_DATA), :a
                  mov direct(Sound::DSP_ADDRESS), imm(base + dsp::VOLUME_LEFT)
                  if sides
                    SoundProgram.emit_sided_volumes(self, "player_noise_swell_sides", side: side) { mov :a, imm(dsp.swell_top(dsp::NOISE_VOICE)) }
                  else
                    mov direct(Sound::DSP_DATA), imm(dsp.swell_top(dsp::NOISE_VOICE))
                    inc direct(Sound::DSP_ADDRESS)
                    mov direct(Sound::DSP_DATA), imm(dsp.swell_top(dsp::NOISE_VOICE))
                  end
                  ret
                  label "player_noise_fades"
                end
                mov direct(Sound::DSP_ADDRESS), imm(base + dsp::ADSR1)
                mov direct(Sound::DSP_DATA), imm(dsp::ATTACK)
                inc direct(Sound::DSP_ADDRESS)
                mov :a, direct_x(ENVELOPE_SET)
                mov direct(Sound::DSP_DATA), :a
                ret
              end
            end

            # The side of the note whose row is ROW read from the side table at +sides_at+
            # (CompactSongs, "Sides and volumes of the console's voices") into the byte at +into+
            # (#side_now). A row past 255 is in the table's second page, so the row's low byte
            # indexes one page or the other. Y is lost.
            def self.emit_side_read(spc, sides_at, into:)
              spc.instance_eval do
                mov :y, direct(ROW)
                mov :a, direct(ROW + 1)
                bne "player_side_high"
                mov :a, abs_y(sides_at)
                bra "player_side_read"
                label "player_side_high"
                mov :a, abs_y(sides_at + 0x100)
                label "player_side_read"
                mov direct(into), :a
              end
            end

            # The side just read, at +side+, kept by the voice of the part whose place X is, for
            # what writes that voice's volumes again in a game that sets the music volume: a new
            # music volume on the held note, and a swelling one held under it (#emit_level_routines,
            # #emit_swells). Y is lost.
            def self.emit_side_kept(spc, side)
              spc.instance_eval do
                mov :y, direct_x(VOICE)
                mov :a, direct(side)
                mov abs_y("voice_sides"), :a
              end
            end

            # A voice's two volume registers written for the side in the byte at +side+ (#side_now),
            # the DSP's address at the left's: the value the block puts in A, and nought on the side
            # the note is not heard from, as DSPWrites.heard_from_one_side writes it. +name+ starts
            # the labels.
            def self.emit_sided_volumes(spc, name, side:, &value)
              left_bit = VBlank::Audio::Pan::LEFT_BITS.bit_length - 1
              right_bit = VBlank::Audio::Pan::RIGHT_BITS.bit_length - 1
              spc.instance_eval do
                instance_eval(&value)
                bbc direct_bit(side, right_bit), "#{name}_left" # from the right alone: the left at nought
                mov :a, imm(0)
                label "#{name}_left"
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                instance_eval(&value)
                bbc direct_bit(side, left_bit), "#{name}_right" # from the left alone: the right at nought
                mov :a, imm(0)
                label "#{name}_right"
                mov direct(Sound::DSP_DATA), :a
              end
            end

            # player_swell_rises, X a part's place, in the walk after its note is heard: where the
            # note swells (its envelope byte the rising gain, DSPWrites::GAIN_RISES), its voice's gain
            # set rising. Its writes fixed the gain at the note's loudness before the key-on, and a
            # key-on starts the envelope from nought and holds the voice still for its first five
            # samples (fullsnes, "KON"), so a gain fixed through them puts the envelope there, and the
            # note climbs from its loudness as the Advance's voice climbs from its volume. The walk
            # comes after every voice is written. Y is kept. With it the table of a fixed gain for
            # each loudness (DSPWrites.swell_strike), swell_gains.
            def emit_swell_rises(spc)
              dsp = DSPWrites
              spc.instance_eval do
                label "player_swell_rises"
                mov :a, direct_x(ENVELOPE_SET)
                and_ :a, imm(0xE0)
                cmp :a, imm(dsp::GAIN_RISES)
                bne "player_swell_rises_done"
                mov :a, direct_x(VOICE)
                xcn :a
                or_ :a, imm(dsp::GAIN)
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, direct_x(ENVELOPE_SET)
                mov direct(Sound::DSP_DATA), :a
                label "player_swell_rises_done"
                ret
                label "swell_gains"
                data_bytes((0..IR::Tunes::LOUDEST).map { |volume| volume * dsp::FIXED_TOP / IR::Tunes::LOUDEST })
              end
            end

            # player_read: the next byte of the stream of the part whose place X is, in A, the stream
            # moved on; Y is lost. player_read_wait: a wait read into the part's LEFT.
            def emit_reads(spc)
              long = CompactSongs::LONG_WAIT
              spc.instance_eval do
                label "player_read"
                mov :a, direct_x(STREAM)
                mov direct(READ_AT), :a
                mov :a, direct_x(STREAM + 1)
                mov direct(READ_AT + 1), :a
                mov :y, imm(0)
                mov :a, direct_ind_y(READ_AT)
                inc direct_x(STREAM)
                bne "player_read_done"
                inc direct_x(STREAM + 1)
                label "player_read_done"
                ret
                label "player_read_wait"
                call "player_read"
                cmp :a, imm(long)
                beq "player_read_long_wait"
                mov direct_x(LEFT), :a
                mov :a, imm(0)
                mov direct_x(LEFT + 1), :a
                ret
                label "player_read_long_wait"
                call "player_read"
                mov direct_x(LEFT), :a
                call "player_read"
                mov direct_x(LEFT + 1), :a
                ret
              end
            end

            # The music volume's routines, X a part's place ("The music volume", above):
            #
            # - player_written: A the written volume of the part's event, 0 to 15 (its volume register's
            #   level over DSPWrites::VOLUME_STEP on a square voice, the part's own on the wave or noise
            #   voice);
            # - player_scaled: A that volume at the level now (IR::Tunes.scaled_volume: multiplied, and
            #   four shifts down, since FULL_LEVEL is sixteen);
            # - player_table_value: A what the part's loudness table holds for the volume in A;
            # - player_loudness_write: that written to the voice, its volume registers or, on the wave
            #   voice, its source (DSPWrites.loudness_at);
            # - player_relevel: a held note given the level now, logged as RELEVELED (a rest, none, and
            #   a drum hit, which rings out by itself, are left alone: Reference::Player#apply_music_volume);
            # - player_note_loudness: the note about to be played at the level now, its written and its
            #   heard volume logged, and what it writes to its volume registers and its source.
            #
            # Y is lost by each; X is kept.
            def emit_level_routines(spc, sided: false)
              dsp = DSPWrites
              full = IR::Tunes::FULL_LEVEL
              side = SoundProgram::SIDE_NOW_AT_LEVELS
              spc.instance_eval do
                label "player_written"
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::NOISE_VOICE)
                beq "player_written_own"
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_written_own"
                mov :a, direct_x(LEVEL)
                (dsp::VOLUME_STEP.bit_length - 1).times { lsr :a } # VOLUME_STEP steps of the register a volume
                ret
                label "player_written_own"
                mov :a, direct_x(OWN_VOLUME)
                ret

                label "player_scaled"
                mov :a, direct(LEVEL_NOW)
                eor :a, imm(full)
                mov :y, :a
                mov :a, direct_x(WRITTEN)
                mul :ya # at most 15 x 16, so all in A
                IR::Tunes::LEVEL_SHIFT.times { lsr :a }
                ret

                label "player_table_value"
                mov :y, :a
                mov :a, direct_x(LOUDNESS_TABLE)
                mov direct(LOUDNESS_AT), :a
                mov :a, direct_x(LOUDNESS_TABLE + 1)
                mov direct(LOUDNESS_AT + 1), :a
                mov :a, direct_ind_y(LOUDNESS_AT)
                ret

                label "player_loudness_write"
                push :a
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_loudness_source"
                if sided # the far speaker of a note that pans stays at nought
                  mov :y, :a
                  mov :a, abs_y("voice_sides")
                  mov direct(side), :a
                  mov :a, :y
                  xcn :a
                  mov direct(Sound::DSP_ADDRESS), :a
                  pop :a
                  mov :y, :a
                  SoundProgram.emit_sided_volumes(self, "player_loudness_sides", side: side) { mov :a, :y }
                else
                  xcn :a
                  mov direct(Sound::DSP_ADDRESS), :a
                  pop :a
                  mov direct(Sound::DSP_DATA), :a
                  inc direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), :a
                end
                ret
                label "player_loudness_source"
                xcn :a
                or_ :a, imm(dsp::SOURCE)
                mov direct(Sound::DSP_ADDRESS), :a
                pop :a
                mov direct(Sound::DSP_DATA), :a
                ret

                label "player_relevel"
                mov :a, direct_x(WRITTEN)
                bne "player_relevel_held"
                ret
                label "player_relevel_held"
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::NOISE_VOICE)
                bne "player_relevel_on"
                ret
                label "player_relevel_on"
                call "player_scaled"
                mov direct(LOG_LEVEL), :a
                mov :y, direct_x(VOICE) # a voice voice_writes_planned wrote this wake keeps what it wrote
                mov :a, abs_y(VOICE_DOES)
                bne "player_relevel_written"
                mov :a, direct(LOG_LEVEL)
                call "player_table_value"
                call "player_loudness_write"
                label "player_relevel_written"
                mov :a, direct(PART)
                or_ :a, imm(RELEVELED)
                mov :y, imm(0)
                call "player_log"
                ret

                # player_note_loudness_kept, for voice_writes_planned: what the note writes to its
                # volume registers and its source at the level the wake plays at, the part's
                # written volume left as it was and nothing logged. The volume at the level is
                # read from the level table (player_levels, a row a level from 1 to FULL_LEVEL, a
                # byte a written volume), so a voice is written without multiplying, as N-SPC looks
                # a note's volume up in a table of its own rather than working it out. It is
                # player_written and player_table_value written out in place, as every song voice a
                # wake keys waits on it.
                label "player_note_loudness_kept"
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::NOISE_VOICE)
                beq "player_note_level_own"
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_note_level_own"
                mov :a, direct_x(LEVEL)
                (dsp::VOLUME_STEP.bit_length - 1).times { lsr :a } # as player_written
                bra "player_note_level_written"
                label "player_note_level_own"
                mov :a, direct_x(OWN_VOLUME)
                label "player_note_level_written"
                mov :y, direct(ASKED_LEVEL)
                bne "player_note_level_heard"
                mov :a, imm(0) # at nought, nothing is heard
                bra "player_note_level_read"
                label "player_note_level_heard"
                or_ :a, direct(LEVEL_ROW)
                mov :y, :a
                mov :a, abs_y("player_levels")
                label "player_note_level_read"
                mov :y, :a # as player_table_value
                mov :a, direct_x(LOUDNESS_TABLE)
                mov direct(LOUDNESS_AT), :a
                mov :a, direct_x(LOUDNESS_TABLE + 1)
                mov direct(LOUDNESS_AT + 1), :a
                mov :a, direct_ind_y(LOUDNESS_AT)
                mov :y, :a
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_note_level_wave"
                mov direct(VOLUME_NOW), :y
                mov :y, imm(2)
                mov :a, direct_ind_y(WORK)
                mov direct(SOURCE_NOW), :a
                ret
                label "player_note_level_wave"
                mov direct(SOURCE_NOW), :y
                mov :a, direct_x(LEVEL)
                mov direct(VOLUME_NOW), :a
                ret
                label "player_levels" # IR::Tunes.scaled_volume of each written volume, a row a level
                (1..full).each { |level| data_bytes((0...CompactSongs::LOUDNESS_STEPS).map { |volume| IR::Tunes.scaled_volume(volume, level) }) }
                label "player_note_loudness"
                call "player_written"
                mov direct_x(WRITTEN), :a
                xcn :a
                mov direct(LOG_LEVEL), :a
                call "player_scaled"
                or_ :a, direct(LOG_LEVEL)
                mov direct(LOG_LEVEL), :a
                and_ :a, imm(0x0F)
                call "player_table_value"
                push :a
                mov :a, direct_x(LEVEL)
                mov direct(VOLUME_NOW), :a
                mov :y, imm(2)
                mov :a, direct_ind_y(WORK)
                mov direct(SOURCE_NOW), :a
                mov :a, direct_x(VOICE)
                cmp :a, imm(dsp::WAVE_VOICE)
                beq "player_note_loudness_wave"
                pop :a
                mov direct(VOLUME_NOW), :a
                ret
                label "player_note_loudness_wave"
                pop :a
                mov direct(SOURCE_NOW), :a
                ret
              end
            end

            # By word of +plan+'s effects (an EffectPlan) in rank order, the voices the first steps of
            # its effects of no group play on (+first_voices+, a bit each, by effect), where every one
            # of them plays on the same voices; FREE_VOICES_MIXED where they differ, which
            # effects_decide then finds a voice at a time (nought for a word with none).
            def free_voices_by_word(plan, first_voices)
              plan.effects.each_index.group_by { |number| number / 8 }.sort.map do |_, numbers|
                voices = numbers.reject { |number| plan.effects[number].group.positive? }.map { |number| first_voices.fetch(number) }.uniq
                voices.size > 1 ? FREE_VOICES_MIXED : voices.first.to_i
              end
            end

            # Whether every effect of a group of +plan+'s plays its first step on all the voices it
            # plays on (+first_voices+, by effect), and on the same ones as every other effect of a
            # group in its word of eight: then the voices whichever of a word's were asked or cut off
            # can change are known when the game is built (player_word_grouped_voices).
            def grouped_voices_alike?(plan, first_voices)
              plan.effects.each_with_index.select { |effect, _| effect.group.positive? }.group_by { |_, number| number / 8 }.values.all? do |members|
                own = members.map { |effect, number| [first_voices.fetch(number), effect.channels.compact.uniq.sum { |channel| 1 << (channel - 1) }] }
                own.all? { |first, voices| first == voices } && own.map(&:first).uniq.one?
              end
            end

            # Whether the program made with +player+ (a Sound::SongsAt) takes effect asks: a game with
            # sound effects.
            def takes_effect_bits?(player) = !(player.nil? || player.effects.nil? || player.effects.effects.empty?)

            # effect_bits, reached from the program's wait (Sound#driver) on a command with bit
            # EFFECT_BITS_BIT set: two words of eight of the pass's asks taken in, and answered at
            # once, so the console never waits on the deciding. Each word's byte that asks anything is
            # merged into what this blank has taken in (asks_in_asked), and its place listed the first
            # time (asks_in_places), so a word sent again after a late mark is decided once. The
            # console's side of the turn is #emit_asks_sent's.
            #
            # effects_decide, at the mark (#emit_wake, before anything else of the wake): every word
            # taken in decided by its asked byte (#emit_effect_bits_decided), and forgotten. The
            # console has already weighed each ask of a group against the one before it in the pass,
            # so a group's asks reach the program as one, the end of its chain, and the work is a few
            # instructions a group asked, never a word of chains walked a bit at a time.
            def emit_effect_bits_taken(spc, ports, plan, first_voices, keeps_last: false, waits: false, weighs_at_wake: false, at_once: nil,
                                       timer: false, closes_groups: false)
              taken = timer ? "turn_taken" : "wait"
              at_once = nil if at_once && at_once >= plan.effects.count { |effect| effect.group.zero? } # a cap the effects cannot reach is not made
              words = effect_words(plan.effects.size)
              weighs_on_arrival = weighs_at_wake && !waits
              mixed_free = SoundProgram.free_voices_by_word(plan, first_voices).include?(FREE_VOICES_MIXED)
              spc.instance_eval do
                label "effect_bits"
                if closes_groups # a send at a call came before this turn: its groups are decided first
                  mov :a, abs("groups_due")
                  beq "effect_bits_none_due"
                  call "groups_closed"
                  label "effect_bits_none_due"
                end
                mov :x, direct(ports[1])
                mov direct(ASK_GROUP), direct(ports[2]) # the two words' asks, kept a moment
                mov direct(ASK_PRIORITY), direct(ports[3])
                mov :a, direct(Sound::LAST_ANSWERED) # answered: the console sets out its next
                mov direct(ports[0]), :a
                if waits # the pass's last ask is staged, replacing one not yet closed by a wake (asks_closed lists it)
                  mov abs("asks_staged_place"), :x
                  mov :a, direct(ASK_GROUP)
                  mov abs("asks_staged_group"), :a
                  mov :a, direct(ASK_PRIORITY)
                  mov abs("asks_staged_priority"), :a
                  mov :a, imm(1)
                  mov abs("asks_staged"), :a
                  jmp taken
                  label "asks_closed"
                  mov :a, abs("asks_staged")
                  bne "asks_closed_some"
                  ret
                  label "asks_closed_some"
                  call "ask_weighed" if weighs_at_wake # a group's ask is weighed at the wake that hears it, and listed to start on the tick
                  mov :a, imm(0)
                  mov abs("asks_staged"), :a
                  mov :x, abs("asks_staged_place")
                  mov :a, abs("asks_staged_group")
                  mov direct(ASK_GROUP), :a
                  mov :a, abs("asks_staged_priority")
                  mov direct(ASK_PRIORITY), :a
                  label "asks_listed"
                elsif weighs_on_arrival # a driver that hears every ask: each is weighed as it arrives, which is at the wake that hears it
                  mov abs("asks_staged_place"), :x
                  mov :a, direct(ASK_GROUP)
                  mov abs("asks_staged_group"), :a
                  mov :a, direct(ASK_PRIORITY)
                  mov abs("asks_staged_priority"), :a
                  call "ask_weighed"
                  mov :x, abs("asks_staged_place")
                  mov :a, abs("asks_staged_group")
                  mov direct(ASK_GROUP), :a
                  mov :a, abs("asks_staged_priority")
                  mov direct(ASK_PRIORITY), :a
                elsif keeps_last # the ask that is not decided yet is not the last: this one replaces it
                  mov :a, abs("asks_in_count")
                  beq "effect_bits_replaced"
                  mov :a, imm(0)
                  mov :y, :a
                  mov :a, abs_y("asks_in_places")
                  mov :y, :a
                  mov :a, imm(0)
                  mov abs_y("asks_in_asked"), :a
                  mov abs("asks_in_count"), :a
                  label "effect_bits_replaced"
                end
                mov :a, :x # the first word's place: two words a turn
                and_ :a, imm(EFFECT_BITS_PLACE)
                asl :a
                mov :x, :a
                [ASK_GROUP, ASK_PRIORITY].each_with_index do |asked, second|
                  inc :x if second == 1
                  mov :a, direct(asked)
                  beq "effect_bits_none_#{second}" # nothing asked in it
                  mov :a, abs_x("asks_in_asked")
                  bne "effect_bits_listed_#{second}"
                  mov :y, abs("asks_in_count")
                  mov :a, :x
                  mov abs_y("asks_in_places"), :a
                  inc abs("asks_in_count")
                  mov :a, imm(0)
                  label "effect_bits_listed_#{second}"
                  or_ :a, direct(asked)
                  mov abs_x("asks_in_asked"), :a
                  label "effect_bits_none_#{second}"
                end
                if waits # listed by a wake (asks_closed), which called it
                  ret
                else
                  jmp taken
                end

                label "effects_decide"
                if closes_groups # the wake decides everything held, a call's sends among it
                  mov :a, imm(0)
                  mov abs("groups_due"), :a
                end
                call "asks_held_merged" if at_once
                mov :a, abs("asks_in_count")
                bne "effects_decide_some"
                ret
                label "effects_decide_some"
                call "effects_room_counted" if at_once
                mov :a, imm(0)
                mov abs("asks_deciding"), :a
                label "effects_decide_word"
                SoundProgram.emit_phase_mark(self, :word_deciding)
                mov :y, abs("asks_deciding")
                mov :a, abs_y("asks_in_places")
                mov :x, :a
                mov direct(ASK_WORD), :x
                SoundProgram.emit_word_marked(self, words)
                mov :a, abs_x("asks_in_asked")
                mov direct(ASK_PRIORITY), :a # the bits left to take
                mov :a, imm(0) # forgotten
                mov abs_x("asks_in_asked"), :a
                call "effects_capped" if at_once # the effects of no group past the room left wait, in asks_held
                mov :a, direct(ASK_PRIORITY) # those of no group kept as they are, for the walk
                and_ :a, abs_x("effect_free_bits")
                beq "effects_decide_free_done"
                or_ :a, abs_x("asks_free")
                mov abs_x("asks_free"), :a
                mov direct(FREE_ASKS), imm(1)
                # The voices they can change, opened with the word's. In a word whose effects of no
                # group all play their first steps on the same voices, as most words' do, those are
                # the voices whichever were asked (player_word_free_voices), one table read; in any
                # other (FREE_VOICES_MIXED there), each voice where an effect asked plays its first step
                # (effect_free_on_0 and on), a test a voice.
                mov :a, abs_x("player_word_free_voices")
                if mixed_free
                  bpl "effects_decide_free_alike"
                  mov direct(BITS), imm(0)
                  DSPWrites::CHANNEL_VOICES.size.times do |voice|
                    mov :a, abs_x("asks_free")
                    and_ :a, abs_x("effect_free_on_#{voice}")
                    beq "effects_decide_free_off_#{voice}"
                    set1 direct_bit(BITS, voice)
                    label "effects_decide_free_off_#{voice}"
                  end
                  mov :a, direct(BITS)
                  label "effects_decide_free_alike"
                end
                mov direct(BITS), :a
                or_ :a, abs_x("effect_open_words")
                mov abs_x("effect_open_words"), :a
                or_ direct(VOICES_OPEN), direct(BITS)
                label "effects_decide_free_done"
                if weighs_at_wake # the groups' part is one routine, which a wake's closing of an ask weighs it with too
                  call "effects_decide_grouped"
                else
                  SoundProgram.emit_effect_groups_decided(self, plan, first_voices)
                  label "effects_decide_none_asked"
                end
                inc abs("asks_deciding")
                mov :a, abs("asks_deciding")
                cmp :a, abs("asks_in_count")
                beq "effects_decided"
                jmp "effects_decide_word"
                label "effects_decided"
                mov :a, imm(0)
                mov abs("asks_in_count"), :a
                ret

                if weighs_at_wake
                  label "effects_decide_grouped"
                  SoundProgram.emit_effect_groups_decided(self, plan, first_voices, "effects_decide_grouped_done")
                  label "effects_decide_grouped_done"
                  ret

                  # ask_weighed, from asks_closed: the group asks of the staged ask weighed against each group's pending one, as
                  # Reference::Player#request_effect does where the wake hears it, though it starts on a later tick: one
                  # that is refused is taken out of the staged byte, and one that is not stays in it, to be listed and to start
                  # when the tick comes (effect_asked_one, which then only checks it is still its group's pending one). A pending
                  # one it cuts off is cut where it sounds, at this wake.
                  label "ask_weighed"
                  2.times do |second|
                    staged = second.zero? ? "asks_staged_group" : "asks_staged_priority"
                    mov :a, abs("asks_staged_place")
                    and_ :a, imm(EFFECT_BITS_PLACE)
                    asl :a
                    mov :x, :a
                    inc :x if second == 1
                    mov :a, abs(staged)
                    and_ :a, abs_x("effect_grouped_bits")
                    beq "ask_weighed_none_#{second}"
                    mov direct(ASK_PRIORITY), :a
                    mov direct(ASK_WORD), :x
                    if words > 8 # its word's bit set in effect_marked_words, as effects_decide_word does
                      mov :a, abs_x("player_word_bytes")
                      mov :y, :a
                      mov :a, abs_x("player_word_bits")
                      or_ :a, abs_y("effect_marked_words")
                      mov abs_y("effect_marked_words"), :a
                    else
                      mov :a, abs_x("player_word_bits")
                      or_ :a, abs("effect_marked_words")
                      mov abs("effect_marked_words"), :a
                    end
                    mov :a, imm(1)
                    mov abs("asks_weighing"), :a
                    mov :a, imm(0)
                    mov abs("asks_weighed_won"), :a
                    call "effects_decide_grouped"
                    mov :a, imm(0)
                    mov abs("asks_weighing"), :a
                    mov :a, abs("asks_weighed_won")
                    bne "ask_weighed_none_#{second}"
                    mov :x, direct(ASK_WORD) # refused: its bits taken out of the staged byte
                    mov :a, abs_x("effect_grouped_bits")
                    eor :a, imm(0xFF)
                    and_ :a, abs(staged)
                    mov abs(staged), :a
                    label "ask_weighed_none_#{second}"
                  end
                  ret
                  label "asks_weighing"
                  data_bytes(0)
                  label "asks_weighed_won"
                  data_bytes(0)
                end

                if at_once
                  SoundProgram.emit_effects_capped(self, plan, words, at_once)
                end

                label "asks_in_asked"
                data_bytes([0] * (words + 1)) # a byte past the last word, which a turn's second byte names
                label "asks_in_places"
                data_bytes([0] * words)
                label "asks_free"
                data_bytes([0] * words)
                label "asks_in_count"
                data_bytes(0)
                label "asks_deciding"
                data_bytes(0)
                if waits || weighs_on_arrival
                  %w[asks_staged asks_staged_place asks_staged_group asks_staged_priority].each do |staged|
                    label staged
                    data_bytes(0)
                  end
                end
              end
            end

            # The routines of a driver that caps the effects of no group running at once (`effects_at_once:`, +at_once+), written
            # into +spc+, the sound unit's code, for +plan+'s effects in +words+ words of eight.
            #
            # An ask of an effect of no group is decided at the wake's mark (effects_decide), and one that finds the cap reached
            # does not start: it waits in asks_held, and is decided again at the next wake with the asks that came since, highest
            # rank first, as Reference::Player#within_effects_at_once does. Rank is the effect's number, so the words are decided
            # in word order and each word's effects from its lowest bit up. An effect asked while it sounds starts over, and takes
            # no room. The running effects are counted once a decide (effects_room_counted) from their states, as an effect that
            # ends in this wake's walk is still running at its mark, and the room is used up as each word is decided.
            def self.emit_effects_capped(spc, plan, words, at_once)
              free = plan.effects.map { |effect| effect.group.zero? ? 1 : 0 }
              grouped = free.include?(0)
              spc.instance_eval do
                # The asked words listed in word order, held asks asked again with them (A, X and Y are not kept).
                label "asks_held_merged"
                mov :a, abs("asks_in_count")
                or_ :a, abs("asks_held_any")
                bne "asks_held_listing"
                ret
                label "asks_held_listing"
                mov :x, imm(0)
                mov :y, imm(0)
                label "asks_held_word"
                mov :a, abs_x("asks_held")
                beq "asks_held_none"
                or_ :a, abs_x("asks_in_asked")
                mov abs_x("asks_in_asked"), :a
                mov :a, imm(0)
                mov abs_x("asks_held"), :a
                label "asks_held_none"
                mov :a, abs_x("asks_in_asked")
                beq "asks_held_next"
                mov :a, :x
                mov abs_y("asks_in_places"), :a
                inc :y
                label "asks_held_next"
                inc :x
                cmp :x, imm(words)
                bne "asks_held_word"
                mov :a, :y
                mov abs("asks_in_count"), :a
                mov :a, imm(0)
                mov abs("asks_held_any"), :a
                ret

                # The room the cap leaves: its number less the effects of no group sounding or asked.
                label "effects_room_counted"
                mov :a, imm(at_once)
                mov abs("cap_room"), :a
                mov :y, imm(plan.effects.size)
                label "cap_count_one"
                dec :y
                mov :a, abs_y("effect_states")
                beq "cap_count_next"
                if grouped
                  mov :a, abs_y("effect_free_flags")
                  beq "cap_count_next"
                end
                dec abs("cap_room")
                label "cap_count_next"
                mov :a, :y
                bne "cap_count_one"
                ret

                # The asks of effects of no group in the word being decided (X, ASK_WORD, and ASK_PRIORITY its asks) that find
                # no room are taken out of ASK_PRIORITY and kept in asks_held. X is the word again on return.
                label "effects_capped"
                mov :a, direct(ASK_PRIORITY)
                and_ :a, abs_x("effect_free_bits")
                beq "effects_capped_done"
                mov abs("cap_free"), :a
                mov :a, :x
                asl :a
                asl :a
                asl :a
                mov :x, :a # the effect, from the word's first
                mov :y, imm(0)
                mov :a, imm(0)
                mov abs("cap_held"), :a
                label "effects_capped_bit"
                mov :a, abs_y("player_voice_bits")
                and_ :a, abs("cap_free")
                beq "effects_capped_next"
                mov :a, abs_x("effect_states")
                bne "effects_capped_next" # sounding: starts over, and takes no room
                mov :a, abs("cap_room")
                beq "effects_capped_held"
                dec abs("cap_room")
                bra "effects_capped_next"
                label "effects_capped_held"
                mov :a, abs_y("player_voice_bits")
                or_ :a, abs("cap_held")
                mov abs("cap_held"), :a
                label "effects_capped_next"
                inc :x
                inc :y
                cmp :y, imm(8)
                bne "effects_capped_bit"
                mov :x, direct(ASK_WORD)
                mov :a, abs("cap_held")
                beq "effects_capped_done"
                or_ :a, abs_x("asks_held")
                mov abs_x("asks_held"), :a
                mov :a, abs("cap_held")
                eor :a, imm(0xFF)
                and_ :a, direct(ASK_PRIORITY)
                mov direct(ASK_PRIORITY), :a
                mov :a, imm(1)
                mov abs("asks_held_any"), :a
                label "effects_capped_done"
                mov :x, direct(ASK_WORD)
                ret

                label "asks_held"
                data_bytes([0] * words)
                %w[asks_held_any cap_room cap_free cap_held].each do |kept|
                  label kept
                  data_bytes(0)
                end
                if grouped
                  label "effect_free_flags"
                  data_bytes(free)
                end
              end
            end

            # The part of deciding a word's asks that is of its effects in a group (effects_decide, #emit_effect_bits_taken),
            # +spc+ the sound unit's code: X the word, ASK_WORD it too and ASK_PRIORITY the word's asks. Each ask of a
            # group is weighed against the group's pending one, or started if it is already weighed (see
            # #emit_effect_bits_decided), and the effects asked, or cut off, are marked and their voices opened.
            # Ends at +done_label+, where an ask of none in a group goes.
            def self.emit_effect_groups_decided(spc, plan, first_voices, done_label = "effects_decide_none_asked")
              spc.instance_eval do
                mov :a, direct(ASK_PRIORITY) # and those of a group one by one
                and_ :a, abs_x("effect_grouped_bits")
                beq done_label
                mov direct(ASK_PRIORITY), :a
                mov direct(ASKED_NOW), :a # each asked unless refused (effect_asked_refused)
                mov :a, :x
                asl :a
                asl :a
                asl :a
                mov direct(ASK_GROUP), :a # the first effect told of
                mov direct(ASKED_VOICES), imm(0) unless SoundProgram.grouped_voices_alike?(plan, first_voices)
                call "effect_asked_next"
                mov :a, direct(ASKED_NOW) # those asked marked, and the voices their first steps play on opened
                beq done_label
                mov :x, direct(ASK_WORD)
                or_ :a, abs_x("effect_marked_bits")
                mov abs_x("effect_marked_bits"), :a
                # The voices any of them can change, opened with the word's. In a game whose every
                # effect of a group plays its first step on all the voices it plays on, and on the
                # same ones as every other effect of a group in its word (::grouped_voices_alike?),
                # those voices are the ones whichever were asked or cut off (player_word_grouped_voices,
                # one table read); in any other, those gathered as each was decided (ASKED_VOICES).
                if SoundProgram.grouped_voices_alike?(plan, first_voices)
                  mov :a, abs_x("player_word_grouped_voices")
                  mov direct(BITS), :a
                else
                  mov direct(BITS), direct(ASKED_VOICES)
                  mov :a, direct(BITS)
                end
                or_ :a, abs_x("effect_open_words")
                mov abs_x("effect_open_words"), :a
                or_ direct(VOICES_OPEN), direct(BITS)
              end
            end

            # The word at X's bit set in effect_marked_words, for the walk to look at it. A and Y
            # are lost.
            def self.emit_word_marked(spc, words)
              spc.instance_eval do
                if words > 8 # a byte of effect_marked_words holds eight words' bits
                  mov :a, abs_x("player_word_bytes")
                  mov :y, :a
                  mov :a, abs_x("player_word_bits")
                  or_ :a, abs_y("effect_marked_words")
                  mov abs_y("effect_marked_words"), :a
                else
                  mov :a, abs_x("player_word_bits")
                  or_ :a, abs("effect_marked_words")
                  mov abs("effect_marked_words"), :a
                end
              end
            end

            # groups_closed: after a send at a call ("A request at its call"), the grouped effects
            # of every word taken in decided now, against the state the last wake left, so a later
            # send of the pass is weighed against them and not merged with them. Called only when
            # such a send comes before a wake (groups_due). The effects of no group are left for the
            # wake, whose cap counts them.
            def emit_groups_closed(spc, plan, first_voices)
              words = effect_words(plan.effects.size)
              spc.instance_eval do
                label "groups_closed"
                mov :a, imm(0)
                mov abs("groups_due"), :a
                mov :a, abs("asks_in_count")
                bne "groups_closed_some"
                ret
                label "groups_closed_some"
                mov :a, imm(0)
                mov abs("asks_deciding"), :a
                label "groups_closed_word"
                mov :y, abs("asks_deciding")
                mov :a, abs_y("asks_in_places")
                mov :x, :a
                mov direct(ASK_WORD), :x
                mov :a, abs_x("asks_in_asked")
                and_ :a, abs_x("effect_grouped_bits")
                beq "groups_closed_next"
                mov direct(ASK_PRIORITY), :a
                mov :a, abs_x("asks_in_asked")
                and_ :a, abs_x("effect_free_bits")
                mov abs_x("asks_in_asked"), :a
                SoundProgram.emit_word_marked(self, words)
                mov :x, direct(ASK_WORD)
                call "effects_decide_grouped"
                label "groups_closed_next"
                inc abs("asks_deciding")
                mov :a, abs("asks_deciding")
                cmp :a, abs("asks_in_count")
                bne "groups_closed_word"
                ret

                label "effects_decide_grouped"
                SoundProgram.emit_effect_groups_decided(self, plan, first_voices, "effects_decide_grouped_done")
                label "effects_decide_grouped_done"
                ret
                label "groups_due"
                data_bytes(0)
              end
            end

            # effect_asked_next, called by effects_decide (#emit_effect_bits_taken) for each word taken
            # in, ASK_GROUP the first effect it tells of (in rank order) and ASK_PRIORITY the asked bits
            # of its effects of a group: those effects decided against the state the last wake left
            # (Reference::Player#request_effect).
            #
            # A group's pending one is the one it asked for last and not refused (GROUP_LAST), from
            # its ask until it ends, and its priority one up is kept beside it (group_priorities,
            # nought for none). The console sends one ask a group, the end of the pass's chain
            # (rt_spc_effect): each ask of the chain at least as high as the one before, so the end is
            # the highest. The interpreter weighed the chain against the pending one ask by ask; the
            # first at least as high was asked and cut the pending one off, and each after it cut off
            # the one before. So where the end is at least as high as the pending one, it is asked and
            # the pending one cut off (those between never sounded, so cutting them off would do
            # nothing); otherwise every ask of the chain was refused. A group ask is then a load, a
            # compare and two stores, and a cut where one was pending.
            #
            # An ask weighed against a pending one asked at this same mark (two passes' asks sent
            # together, after a mark the sound unit was late for) takes its place, or is refused, as
            # against a sounding one: a group never starts two.
            def emit_effect_bits_decided(spc, plan, first_voices, timer: nil, weighs_at_wake: false)
              alike = SoundProgram.grouped_voices_alike?(plan, first_voices)
              voices = DSPWrites::CHANNEL_VOICES.size
              words = effect_words(plan.effects.size)
              spc.instance_eval do
                # effect_asked_refused, Y an effect refused: its bit taken out of ASKED_NOW. Then on.
                label "effect_asked_refused"
                mov :a, abs_y("player_effect_bits")
                eor :a, imm(0xFF)
                and_ :a, direct(ASKED_NOW)
                mov direct(ASKED_NOW), :a
                label "effect_asked_next"
                mov :a, direct(ASK_PRIORITY)
                bne "effect_asked_one"
                ret
                label "effect_asked_one" # the lowest bit left: its effect, and the bit taken
                SoundProgram.emit_phase_mark(self, :group_deciding)
                mov :y, :a
                dec :a
                and_ :a, direct(ASK_PRIORITY)
                mov direct(ASK_PRIORITY), :a
                mov :a, abs_y("player_low_bits")
                or_ :a, direct(ASK_GROUP)
                mov direct(ASK_EFFECT), :a
                mov :y, :a
                mov :a, abs_y("player_effect_groups")
                mov :x, :a
                if weighs_at_wake # an ask already weighed (ask_weighed) starts if it is still its group's pending one
                  mov :a, abs("asks_weighing")
                  bne "effect_asked_weighs"
                  mov :a, abs_y("effect_states")
                  and_ :a, imm(STATE_WAITING)
                  beq "effect_asked_stale"
                  mov :a, abs_y("effect_states")
                  and_ :a, imm(0xFF ^ STATE_WAITING)
                  mov abs_y("effect_states"), :a
                  jmp "effect_asked_free"
                  label "effect_asked_stale"
                  jmp "effect_asked_refused"
                  label "effect_asked_weighs"
                end
                mov :a, abs_y("player_effect_priorities")
                cmp :a, abs_x("group_priorities")
                bcc "effect_asked_refused" # below the pending one's priority
                mov abs_x("group_priorities"), :a
                mov :a, direct(ASK_EFFECT) # the pending one, and this one pending in its place
                inc :a
                mov :y, direct_x(GROUP_LAST - 1)
                mov direct_x(GROUP_LAST - 1), :a
                bne "effect_asked_pending"
                jmp "effect_asked_free" # none pending
                label "effect_asked_pending"
                dec :y
                # The pending one no longer asked, and where it sounds, cut off at the next wake
                # (effect_marked_bits). Only the voices it holds can change, so those are opened (found
                # on HOLDERS, as the last wake left them), and nothing else of its marks. One that
                # sounds but holds no voice, as one higher took it, lets go of nothing: it opens
                # none and is not marked, so the voices' work never looks at it, and the walk alone
                # ends it. Looked at, it would be weighed and looked at for nothing, and keep its
                # voice unsettled for the next, once for each group cut off. One asked at this mark
                # and refused in favour of another holds none, and opens none.
                mov :a, abs_y("effect_states")
                and_ :a, imm(0xFF ^ (STATE_ASKED | STATE_WAITING))
                mov abs_y("effect_states"), :a
                and_ :a, imm(STATE_RUNNING)
                beq "effect_cut_opened"
                or_ :a, imm(STATE_STOPPING) # A holds STATE_RUNNING, and the state's other bits are clear
                mov abs_y("effect_states"), :a
                # An effect that plays on one voice (player_effect_lone_voices) has that one to look
                # at; one of more parts looks at every voice.
                mov :a, abs_y("player_effect_lone_voices")
                bmi "effect_cut_parts"
                mov :x, :a
                mov :a, abs_y("player_effect_places")
                cmp :a, direct_x(HOLDERS)
                beq "effect_cut_lone_held"
                mov :a, imm(0)
                bra "effect_cut_opened"
                label "effect_cut_lone_held"
                mov :a, abs_x("player_voice_bits")
                mov direct(BITS), :a
                bra "effect_cut_held"
                label "effect_cut_parts"
                mov direct(BITS), imm(0)
                mov :a, abs_y("player_effect_places")
                voices.times do |voice|
                  cmp :a, direct(HOLDERS + voice)
                  bne "effect_cut_held_#{voice}"
                  set1 direct_bit(BITS, voice)
                  label "effect_cut_held_#{voice}"
                end
                mov :a, direct(BITS)
                beq "effect_cut_opened"
                label "effect_cut_held"
                # In the word being decided (a group whose effects are all in one word, as most are),
                # it is gathered with the word's asks, whose word is marked and whose voices are
                # opened as the word ends: voice_writes_planned looks at an effect asked or cut off
                # alike, as its state says which.
                mov :a, abs_y("player_effect_words")
                cmp :a, direct(ASK_WORD)
                bne "effect_cut_elsewhere"
                mov :a, abs_y("player_effect_bits")
                or_ :a, direct(ASKED_NOW)
                mov direct(ASKED_NOW), :a
                mov :a, direct(BITS)
                unless alike
                  or_ :a, direct(ASKED_VOICES)
                  mov direct(ASKED_VOICES), :a
                  mov :a, direct(BITS)
                end
                label "effect_cut_opened" # A the voices opened
                mov abs_y("effect_open_voices"), :a
                label "effect_asked_free"
                mov :y, direct(ASK_EFFECT)
                if weighs_at_wake # weighed, not started: it waits for the tick, so it is not marked
                  mov :a, abs("asks_weighing")
                  beq "effect_asked_starts"
                  mov :a, imm(1)
                  mov abs("asks_weighed_won"), :a
                  mov :a, abs_y("effect_states") # one that cut itself off sounding stays marked, so the walk ends it at this wake
                  or_ :a, imm(STATE_WAITING)
                  mov abs_y("effect_states"), :a
                  and_ :a, imm(STATE_STOPPING)
                  beq "effect_asked_not_self"
                  jmp "effect_asked_next"
                  label "effect_asked_not_self"
                  jmp "effect_asked_refused"
                  label "effect_asked_starts"
                end
                mov :a, abs_y("effect_states")
                or_ :a, imm(STATE_ASKED)
                mov abs_y("effect_states"), :a
                # The voices its first step plays on opened; the word's are opened once its asks are
                # decided (effects_decide), as its bit in ASKED_NOW is gathered for effect_marked_bits.
                unless alike
                  mov :a, abs_y("player_effect_first_voices")
                  or_ :a, direct(ASKED_VOICES)
                  mov direct(ASKED_VOICES), :a
                end
                mov :a, abs_y("player_effect_first_voices")
                or_ :a, abs_y("effect_open_voices")
                mov abs_y("effect_open_voices"), :a
                jmp "effect_asked_next"

                # effect_cut_elsewhere, from effect_asked_one: Y a pending one cut off in another word
                # than the one being decided, and BITS the voices it holds. Its word is marked, and its
                # voices opened, there.
                label "effect_cut_elsewhere"
                SoundProgram.emit_effect_word_marked(self, words)
                mov :a, abs_y("player_effect_words")
                mov :x, :a
                mov :a, abs_y("player_effect_bits")
                or_ :a, abs_x("effect_marked_bits")
                mov abs_x("effect_marked_bits"), :a
                mov :a, direct(BITS)
                or_ :a, abs_x("effect_open_words")
                mov abs_x("effect_open_words"), :a
                or_ direct(VOICES_OPEN), direct(BITS)
                mov :a, direct(BITS)
                jmp "effect_cut_opened"

                # effect_held, Y an effect: the voices it holds, a bit each, in A and BITS. Y is kept.
                label "effect_held"
                mov direct(BITS), imm(0)
                mov :a, abs_y("player_effect_places")
                voices.times do |voice|
                  cmp :a, direct(HOLDERS + voice)
                  bne "effect_held_#{voice}"
                  set1 direct_bit(BITS, voice)
                  label "effect_held_#{voice}"
                end
                mov :a, direct(BITS)
                ret

                # effect_due, A an effect: its next step, or its end, due at the next wake. Its bit is
                # set in effect_marked_bits, and the voices that can change are opened for the next wake
                # (VOICES_DUE): the step's (its voices byte, CompactSongs "Scripts"), or at its end
                # those it holds. Holding none at its end, it is not marked, and the walk alone ends
                # it. X and Y are lost.
                label "effect_due"
                if timer && timer.counts_effects?
                  # Marked only where the next wake ticks the effects: a wake that does not moves no effect, so the
                  # marks wait for the wake before one that does (emit_effects_marked_before_tick).
                  mov :y, :a
                  mov :a, abs("effects_next_tick")
                  bne "effect_due_ticks_next"
                  ret
                  label "effect_due_ticks_next"
                  mov :a, :y
                end
                mov :y, :a
                mov :a, abs_y("effect_next_low")
                mov direct(WORK), :a
                mov :a, abs_y("effect_next_high")
                mov direct(WORK + 1), :a
                mov :x, imm(0) # read through X, as Y holds the effect
                mov :a, direct_x_ind(WORK)
                cmp :a, imm(SCRIPT_END)
                beq "effect_due_end"
                incw direct(WORK)
                mov :a, direct_x_ind(WORK)
                bra "effect_due_marked"
                label "effect_due_end"
                call "effect_held"
                bne "effect_due_marked"
                ret
                label "effect_due_marked"
                mov abs_y("effect_open_voices"), :a
                mov direct(BITS), :a
                SoundProgram.emit_effect_word_marked(self, words)
                mov :a, abs_y("player_effect_words")
                mov :x, :a
                mov :a, abs_y("player_effect_bits")
                or_ :a, abs_x("effect_marked_bits")
                mov abs_x("effect_marked_bits"), :a
                mov :a, direct(BITS)
                or_ :a, abs_x("effect_open_words")
                mov abs_x("effect_open_words"), :a
                or_ direct(VOICES_DUE), direct(BITS)
                ret
              end
            end

            # effect_frame, Y and EFFECT an effect's number in rank order (Reference::Player#play_effect_frame):
            # one effect's frame. Cut off, it lets go first; asked for, it starts, its start logged and its
            # script's first step played; at its end it lets go of the voices it still holds; and
            # sounding, the step due is played (effect_step), at the effect's rank.
            def emit_effect_frame(spc, steps, effect_lanes: false, flagged: false)
              spc.instance_eval do
                label "effect_frame"
                mov :a, abs_y("player_effect_places")
                mov direct(RANK), :a
                mov :a, abs_y("effect_states")
                and_ :a, imm(STATE_STOPPING)
                beq "effect_frame_not_cut"
                call "effect_finish"
                mov :y, direct(EFFECT)
                label "effect_frame_not_cut"
                mov :a, abs_y("effect_states")
                and_ :a, imm(STATE_ASKED)
                bne "effect_start"
                mov :a, abs_y("effect_states")
                and_ :a, imm(STATE_RUNNING)
                bne "effect_frame_running"
                ret
                # effect_frame_due, Y and EFFECT an effect sounding, neither asked for nor cut off, its
                # next step or its end due now (from the walk, which has tested its state).
                label "effect_frame_due"
                mov :a, abs_y("player_effect_places")
                mov direct(RANK), :a
                label "effect_frame_running"
                mov :a, abs_y("effect_next_low")
                mov direct(SCRIPT_AT), :a
                mov :a, abs_y("effect_next_high")
                mov direct(SCRIPT_AT + 1), :a
                mov :a, abs_y("effect_keyed") # a step voice_writes_planned looked at: its events played
                bne "effect_frame_keyed"
                mov :y, imm(0)
                mov :a, direct_ind_y(SCRIPT_AT)
                cmp :a, imm(SCRIPT_END)
                beq "effect_frame_ended"
                # A step voice_writes_planned did not look at loses every event's voice, as effect_step
                # finds, and does nothing else: it is read past whole, to its frames after its events.
                mov :y, imm(EVENT_BYTES)
                mul :ya
                clrc
                adc :a, imm(2) # past the count and the voices
                mov :y, :a
                bra "effect_step_tail"
                label "effect_frame_ended"
                jmp "effect_finish" # its end: it returns from there
                label "effect_frame_keyed"
                call "effect_step"
                mov :y, direct(SCRIPT_READ)
                # effect_step_tail, Y the place in SCRIPT_AT of a step's frames after its events: those
                # frames, before the next step, kept in effect_left, and that step in effect_next.
                # With nothing to count off, the next step is marked due for the next wake.
                label "effect_step_tail"
                mov :x, direct(EFFECT)
                mov :a, :y # the next step's place, two bytes on
                setc
                adc :a, imm(1)
                adc :a, direct(SCRIPT_AT) # the carry is clear, as a step is under a page long
                mov abs_x("effect_next_low"), :a
                mov :a, imm(0)
                adc :a, direct(SCRIPT_AT + 1)
                mov abs_x("effect_next_high"), :a
                mov :a, direct_ind_y(SCRIPT_AT)
                mov abs_x("effect_left_low"), :a
                inc :y
                mov :a, direct_ind_y(SCRIPT_AT)
                mov abs_x("effect_left_high"), :a
                or_ :a, abs_x("effect_left_low")
                bne "effect_step_counted"
                mov :a, direct(EFFECT)
                jmp "effect_due"
                label "effect_step_counted"
                ret

                # effect_start: sounding from its script's first step, the start logged first. Every
                # effect asked at one mark starts in the same wake, so this is the walk's dearest
                # path: the entry is written and counted here rather than through player_log, and a
                # first step voice_writes_planned did not look at (effect_keyed) is not read at all,
                # as every event of it loses its voice and the step after it is the build's
                # (player_effect_started_next). The entry names its effect itself, so LOG_WHO is
                # not set: it stays nought, the song's, as every wake leaves it, and effect_step
                # sets it before the start's first step logs anything.
                label "effect_start"
                mov :a, imm(STATE_RUNNING)
                mov abs_y("effect_states"), :a
                mov :y, imm(0) # the start logged, as player_log writes an entry
                mov :a, direct(WAKES)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(WAKES + 1)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, imm(EFFECT_STARTED)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, imm(0)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(EFFECT)
                inc :a
                mov direct_ind_y(LOG_PLACE), :a
                SoundProgram.emit_log_moved(self, "effect_start")
                mov :y, direct(EFFECT)
                mov :a, abs_y("effect_keyed")
                beq "effect_start_passed"
                mov :a, abs_y("player_effect_places")
                mov direct(RANK), :a
                mov :a, abs_y("player_effect_scripts_low")
                mov direct(SCRIPT_AT), :a
                mov :a, abs_y("player_effect_scripts_high")
                mov direct(SCRIPT_AT + 1), :a
                call "effect_step"
                mov :y, direct(EFFECT)
                label "effect_start_passed"
                # The frames after its first step before the next, and that step, as the build worked
                # them out.
                mov :a, abs_y("player_effect_started_next_low")
                mov abs_y("effect_next_low"), :a
                mov :a, abs_y("player_effect_started_next_high")
                mov abs_y("effect_next_high"), :a
                mov :a, abs_y("player_effect_started_left_high")
                mov abs_y("effect_left_high"), :a
                mov :a, abs_y("player_effect_started_left_low")
                mov abs_y("effect_left_low"), :a
                or_ :a, abs_y("effect_left_high") # nothing to count off: due at the next wake
                bne "effect_start_counted"
                mov :a, :y
                jmp "effect_due"
                label "effect_start_counted"
                ret

                # effect_step, SCRIPT_AT a step of the effect in EFFECT (CompactSongs, "Scripts") that
                # voice_writes_planned looked at (effect_keyed, cleared here): each event takes its
                # voice first (player_claim) and is heard (player_note_heard, player_rest_heard) where
                # it may, played as the part EFFECT_WORK. A step it did not look at loses every
                # event's voice, and its callers read past it whole.
                label "effect_step"
                mov :y, direct(EFFECT)
                mov :a, imm(0)
                mov abs_y("effect_keyed"), :a
                mov :a, direct(EFFECT)
                inc :a
                mov direct(LOG_WHO), :a
                mov direct(EFFECT_WALK), imm(1)
                mov :x, imm(EFFECT_WORK)
                mov :y, imm(0)
                mov :a, direct_ind_y(SCRIPT_AT)
                mov direct(SCRIPT_READ), imm(2) # past the count and the voices
                mov direct(EVENTS_LEFT), :a
                beq "effect_step_heard"
                label "effect_step_event"
                mov :y, direct(SCRIPT_READ)
                mov :a, direct_ind_y(SCRIPT_AT)
                and_ :a, imm((EVENT_UNSOUNDING | EVENT_KEPT) ^ 0xFF) if flagged
                lsr :a # its part's number, and whether it sounds in the carry
                mov direct(PART), :a
                mov :a, imm(0)
                rol :a
                mov direct(SOUNDS), :a
                if flagged # a voice kept through quiet is held as a sounding note's is
                  mov :a, direct_ind_y(SCRIPT_AT)
                  and_ :a, imm(EVENT_KEPT)
                  beq "effect_step_not_kept"
                  mov direct(SOUNDS), imm(1)
                  label "effect_step_not_kept"
                end
                inc :y
                mov :a, direct_ind_y(SCRIPT_AT)
                if effect_lanes # a recorded part's: its frame kept its entry (play_effect_lanes)
                  bpl "effect_step_voice"
                  and_ :a, imm(CompactSongs::EVENT_LANE ^ 0xFF)
                  call "write_lane_log"
                  bra "effect_step_next"
                  label "effect_step_voice"
                end
                mov direct_x(VOICE), :a
                mov :y, :a # a holder above keeps the voice: lost, as player_claim would find it
                mov :a, abs_y(HOLDERS)
                cmp :a, direct(RANK)
                beq "effect_step_claim"
                bcs "effect_step_next"
                label "effect_step_claim"
                call "player_claim"
                bcs "effect_step_next"
                mov :y, direct(SCRIPT_READ)
                inc :y
                [ROW, ROW + 1].each do |field|
                  inc :y
                  mov :a, direct_ind_y(SCRIPT_AT)
                  mov direct(field), :a
                end
                [LEVEL, ENVELOPE_SET].each do |field|
                  inc :y
                  mov :a, direct_ind_y(SCRIPT_AT)
                  mov direct_x(field), :a
                end
                if flagged # a note or a rest, which its claim does not tell
                  mov :y, direct(SCRIPT_READ)
                  mov :a, direct_ind_y(SCRIPT_AT)
                  and_ :a, imm(EVENT_SOUNDS | EVENT_UNSOUNDING)
                else
                  mov :a, direct(SOUNDS)
                end
                beq "effect_step_rest"
                call "player_note_heard"
                bra "effect_step_next"
                label "effect_step_rest"
                call "player_rest_heard"
                label "effect_step_next"
                mov :a, direct(SCRIPT_READ)
                clrc
                adc :a, imm(EVENT_BYTES)
                mov direct(SCRIPT_READ), :a
                dec direct(EVENTS_LEFT)
                bne "effect_step_event"
                label "effect_step_heard"
                mov direct(EFFECT_WALK), imm(0)
                mov direct(LOG_WHO), imm(0)
                ret
                # effect_finish: RANK the effect's rank place (Reference::Player#finish_effect). It stops,
                # and every voice it still holds is let go and free, in the order they were first taken,
                # each logged with the voice as its row.
                label "effect_finish"
                mov :y, direct(EFFECT)
                mov :a, abs_y("effect_states")
                and_ :a, imm(0xFF ^ (STATE_RUNNING | STATE_STOPPING))
                mov abs_y("effect_states"), :a
                and_ :a, imm(STATE_ASKED | STATE_WAITING) # asked again, it is still its group's pending one
                bne "effect_finish_pending"
                mov :a, abs_y("player_effect_groups")
                beq "effect_finish_pending"
                mov :x, :a
                mov :a, direct(EFFECT)
                inc :a
                cbne direct_x(GROUP_LAST - 1), "effect_finish_pending"
                mov :a, imm(0) # its group's pending one: the group has none now
                mov direct_x(GROUP_LAST - 1), :a
                mov abs_x("group_priorities"), :a
                label "effect_finish_pending"
                # Holding no voice, as most effects ending do (one ranked above has taken it), it has
                # nothing to let go of, and the voices it has taken are not walked.
                mov :a, direct(RANK)
                DSPWrites::CHANNEL_VOICES.size.times do |voice|
                  cmp :a, direct(HOLDERS + voice)
                  beq "effect_finish_holds"
                end
                effect_lanes ? jmp("effect_finish_lanes") : ret
                label "effect_finish_holds"
                mov :a, direct(EFFECT)
                inc :a
                mov direct(LOG_WHO), :a
                mov direct(ORDER_AT), imm(0)
                label "effect_finish_voice"
                mov :a, direct(ORDER_AT)
                cmp :a, direct(CLAIM_COUNT)
                beq "effect_finish_done"
                mov :y, :a
                mov :a, abs_y(CLAIM_ORDER)
                mov direct(CLAIM_VOICE), :a
                mov :y, :a
                mov :a, abs_y(HOLDERS)
                cmp :a, direct(RANK)
                bne "effect_finish_next"
                mov :a, imm(0)
                mov abs_y(HOLDERS), :a
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                eor :a, imm(0xFF)
                and_ :a, direct(EFFECT_VOICES)
                mov direct(EFFECT_VOICES), :a # its key-off written by voice_writes_planned
                if steps
                  mov :y, direct(CLAIM_VOICE)
                  call "player_voice_stop"
                end
                mov direct(LOG_LEVEL), imm(0)
                mov :y, direct(CLAIM_VOICE)
                mov :a, imm(EFFECT_RELEASED)
                call "player_log"
                label "effect_finish_next"
                inc direct(ORDER_AT)
                bra "effect_finish_voice"
                label "effect_finish_done"
                if effect_lanes # then each lane whose place was given back (release_effect_lanes), logged by its number
                  label "effect_finish_lanes"
                  mov :y, direct(EFFECT)
                  mov :a, :y
                  inc :a
                  mov direct(LOG_WHO), :a
                  mov direct(LOG_LEVEL), imm(0)
                  mov :a, abs_y("effect_lane_count")
                  beq "effect_finish_lanes_done"
                  mov direct(ORDER_AT), :a
                  mov :a, abs_y("effect_lane_first")
                  mov :x, :a
                  label "effect_finish_lane"
                  mov :a, abs_x("lane_released")
                  beq "effect_finish_lane_next"
                  mov :a, imm(0)
                  mov abs_x("lane_released"), :a
                  mov :y, imm(CompactSongs::EVENT_LANE)
                  mov :a, imm(EFFECT_RELEASED)
                  call "player_log"
                  label "effect_finish_lane_next"
                  inc :x
                  dbnz direct(ORDER_AT), "effect_finish_lane"
                  label "effect_finish_lanes_done"
                end
                mov direct(LOG_WHO), imm(0)
                ret
              end
            end

            # voice_writes_planned, at the start of the walk ("Voices first", above): what each voice does
            # this wake worked out and written to the chip, before anything else of the wake.
            #
            # It looks only at the effects with something to do: those asked (asks_free, and those a
            # decision asked or cut off, effect_marked_bits) and those whose next
            # step or end is due (effect_marked_bits too, marked by the wake before). Each is taken as the
            # walk will take it, highest rank first with the song's parts in their place: cut off,
            # it lets go of the voices it holds; asked, its script's first step; otherwise its next
            # step, or its end. Each event takes its voice where the walk's player_claim would
            # (voices_step and voices_song_part, on a copy of the holders). Once every voice
            # something can change this wake (VOICES_OPEN) is held above the rank reached, nothing
            # after can take one, and the looking stops. What the walk will hear last on each voice
            # is then known, and written: a note's registers and key-on (player_note_dsp), or a
            # key-off. The walk keeps the state and the log, and writes none of it again. So how
            # long a key-on waits is the voices' work and the effects ranked above their holders,
            # never how many effects the game has.
            #
            # A song part due has had the commands before its event read at the end of the wake before
            # (voices_songs: its level, its noise fade, its pan, its way back), which the walk would
            # read first anyway, and its event looked at and left for the walk; a switch copies the
            # same in for its song's first frame ("A song switched to"). So the voices' work reads no
            # song stream, as a driver's tick reads each track's next event and writes the voices
            # after (the SNESdev wiki, "Audio drivers").
            def emit_voice_writes_planned(spc, plan, levels, effect_lanes: false, timer_songs: false, effects_tick_gated: false,
                                          unsounding_notes: false, kept_voices: false, note_volumes: false)
              flagged = unsounding_notes || kept_voices
              word_bytes = (effect_words(plan.effects.size) + 7) / 8
              voices = DSPWrites::CHANNEL_VOICES.size
              compact = CompactSongs
              full = IR::Tunes::FULL_LEVEL
              # Where an effect's rest can let a voice go after a song's rest at nought, in the same wake.
              rested = levels && !plan.effects.empty?
              spc.instance_eval do
                label "voice_writes_planned"
                voices.times do |voice|
                  mov direct(VOICE_HOLDERS + voice), direct(HOLDERS + voice)
                  mov direct(VOICE_DOES + voice), imm(0)
                end
                if levels # a new level is heard on the notes keyed now; the walk sets it as it relevels
                  mov direct(LEVEL_AT_WAKE), direct(LEVEL_NOW)
                  mov :a, direct(ASKED_LEVEL)
                  eor :a, imm(full)
                  mov direct(LEVEL_NOW), :a
                  mov :a, direct(ASKED_LEVEL) # its row of the level table: a row a level past nought
                  beq "voices_level_row"
                  dec :a
                  xcn :a
                  label "voices_level_row"
                  mov direct(LEVEL_ROW), :a
                end
                mov direct(LAST_KEYED), imm(0xFF)
                SoundProgram.emit_phase_mark(self, :voices_begun)
                # The song's parts due were read ahead at the end of the wake before (voices_songs),
                # or copied in by a switch; a held song plays none of them.
                mov :a, direct(HELD)
                beq "voices_songs_heard"
                DSPWrites::CHANNEL_VOICES.size.times { |voice| mov direct(SONG_DUE + voice), imm(0) }
                label "voices_songs_heard"
                if timer_songs # a song that does not tick this wake walks none of its parts: what is due waits for the tick
                  mov :a, abs("song_tick")
                  bne "voices_song_ticks"
                  DSPWrites::CHANNEL_VOICES.size.times { |voice| mov direct(SONG_DUE + voice), imm(0) }
                  label "voices_song_ticks"
                end
                mov :a, direct(VOICES_OPEN) # the voices the effects due can change, and those asked
                or_ :a, direct(VOICES_DUE)
                mov direct(VOICES_OPEN), :a
                mov direct(VOICES_DUE), imm(0)
                mov direct(SONG_DONE), imm(0)
                mov direct(VOICES_UNSETTLED), direct(VOICES_OPEN)
                if word_bytes.zero? # a game with no effects: the song's parts alone, then written
                  mov direct(RANK), direct(TUNE_PLACE)
                  call "voices_song"
                else
                  # Only the words a mark or an ask touched are looked through (effect_marked_words, a
                  # bit a word), lowest first, so the work does not grow with the effects a game
                  # declares.
                  # A game of eight words or fewer keeps their bits in one byte.
                  mov direct(WORD_BYTE), imm(0) if word_bytes > 1
                  label "voices_word_byte"
                  mov :x, direct(WORD_BYTE) if word_bytes > 1
                  mov :a, (word_bytes > 1 ? abs_x("effect_marked_words") : abs("effect_marked_words"))
                  beq "voices_word_byte_done"
                  mov direct(WORD_MARKS), :a
                  mov :a, imm(0)
                  mov((word_bytes > 1 ? abs_x("effect_marked_words") : abs("effect_marked_words")), :a)
                  label "voices_word_next"
                  mov :a, direct(WORD_MARKS)
                  beq "voices_word_byte_done"
                  mov :y, :a
                  dec :a
                  and_ :a, direct(WORD_MARKS)
                  mov direct(WORD_MARKS), :a
                  if word_bytes > 1
                    mov :a, direct(WORD_BYTE)
                    asl :a
                    asl :a
                    asl :a
                    or_ :a, abs_y("player_low_bits")
                  else
                    mov :a, abs_y("player_low_bits")
                  end
                  mov :x, :a
                  jmp "voices_word"
                  label "voices_word_byte_done"
                  if word_bytes > 1
                    inc direct(WORD_BYTE)
                    mov :a, direct(WORD_BYTE)
                    cmp :a, imm(word_bytes)
                    bne "voices_word_byte"
                  end
                  mov :a, direct(SONG_DONE)
                  bne "voices_song_taken"
                  mov :a, direct(VOICES_UNSETTLED) # every voice held above the song: it takes none
                  beq "voices_song_taken"
                  mov direct(RANK), direct(TUNE_PLACE)
                  call "voices_song"
                  label "voices_song_taken"
                  jmp "voices_written"

                  # voices_word, X a word of effects: its marks read and cleared for the walk to mark
                  # again, and its effects looked at; then on to the next word marked. It is the
                  # loop's body, written out of line to keep the loop's branches short.
                  label "voices_word"
                  mov direct(WORD_AT), :x
                  mov :a, abs_x("asks_free")
                  or_ :a, abs_x("effect_marked_bits")
                  mov direct(WORD_BITS), :a
                  # A word none of whose effects can change a voice not yet held above them is passed
                  # over whole: the voices its marks and its asks of no group opened.
                  mov :a, abs_x("effect_open_words")
                  and_ :a, direct(VOICES_UNSETTLED)
                  mov direct(EFFECT_OPEN), :a
                  mov :a, imm(0) # read, and cleared for the walk to mark again
                  mov abs_x("effect_marked_bits"), :a
                  mov abs_x("effect_open_words"), :a
                  mov :a, direct(EFFECT_OPEN)
                  beq "voices_word_done"
                  mov :a, :x
                  asl :a
                  asl :a
                  asl :a
                  mov direct(WORD_FIRST), :a
                  mov :a, abs_x("asks_free")
                  mov direct(WORD_FREE), :a
                  bne "voices_free_bit"
                  # Each effect of the word marked, highest rank first, the voices it can change
                  # (EFFECT_OPEN) weighed against VOICES_UNSETTLED as last worked out: those its marks
                  # opened (effect_open_voices), or, where it was asked of no group (asks_free), its
                  # first step's. VOICES_UNSETTLED only ever holds more than the voices still open (a
                  # voice held above one rank is held above every lower one), so an effect passed over
                  # here is passed over in a few instructions.
                  label "voices_bit"
                  mov :a, direct(WORD_BITS)
                  beq "voices_word_done"
                  mov :y, :a
                  dec :a
                  and_ :a, direct(WORD_BITS)
                  mov direct(WORD_BITS), :a
                  mov :a, abs_y("player_low_bits")
                  or_ :a, direct(WORD_FIRST)
                  mov :y, :a
                  mov :a, abs_y("effect_open_voices")
                  and_ :a, direct(VOICES_UNSETTLED)
                  beq "voices_bit"
                  call "voices_effect"
                  mov :a, direct(VOICES_UNSETTLED)
                  bne "voices_bit"
                  bra "voices_word_done"
                  label "voices_free_bit" # the same, in a word with asks of no group
                  mov :a, direct(WORD_BITS)
                  beq "voices_word_done"
                  mov :y, :a
                  dec :a
                  and_ :a, direct(WORD_BITS)
                  mov direct(WORD_BITS), :a
                  mov :a, abs_y("player_low_bits")
                  or_ :a, direct(WORD_FIRST)
                  mov :y, :a
                  mov :a, abs_y("player_effect_bits")
                  and_ :a, direct(WORD_FREE)
                  beq "voices_free_marked"
                  mov :a, abs_y("player_effect_first_voices")
                  bra "voices_free_opens"
                  label "voices_free_marked"
                  mov :a, abs_y("effect_open_voices")
                  label "voices_free_opens"
                  and_ :a, direct(VOICES_UNSETTLED)
                  beq "voices_free_bit"
                  call "voices_effect"
                  mov :a, direct(VOICES_UNSETTLED)
                  bne "voices_free_bit"
                  label "voices_word_done"
                  jmp "voices_word_next"
                end

                label "voices_written"
                SoundProgram.emit_phase_mark(self, :looks_done)
                mov direct(VOICES_OPEN), imm(0)
                # Each voice written, the one whose note the walk hears last written last: the key-on
                # register keeps the last voice keyed, as it does after the walk's own writes.
                voices.times do |voice|
                  mov :a, imm(voice)
                  cmp :a, direct(LAST_KEYED)
                  beq "voices_written_#{voice}"
                  mov :x, imm(voice)
                  call "voices_write"
                  label "voices_written_#{voice}"
                end
                mov :a, direct(LAST_KEYED)
                bmi "voices_all_written"
                mov :x, :a
                call "voices_write"
                label "voices_all_written"
                SoundProgram.emit_phase_mark(self, :voices_written)
                mov direct(EFFECT_WALK), imm(0)
                mov direct(LEVEL_NOW), direct(LEVEL_AT_WAKE) if levels
                ret

                # voices_write, X a voice: what it does written to the chip, a note's registers and its
                # key-on (player_note_dsp), or its key-off.
                label "voices_write"
                mov :a, direct_x(VOICE_DOES)
                bne "voices_write_some"
                ret
                label "voices_write_some"
                if unsounding_notes
                  mov :a, abs_x("under_pending")
                  beq "voices_write_over"
                  call "voices_write_under"
                  label "voices_write_over"
                  mov :a, direct_x(VOICE_DOES)
                  cmp :a, imm(VOICE_UNHELD)
                  beq "voices_write_note"
                end
                cmp :a, imm(VOICE_NOTE)
                beq "voices_write_note"
                mov :a, abs_x("player_voice_bits") # let go
                mov direct(BITS), :a
                mov direct(Sound::DSP_ADDRESS), imm(DSPWrites::KEY_OFF)
                mov :a, direct(Sound::DSP_DATA)
                or_ :a, direct(BITS)
                mov direct(Sound::DSP_DATA), :a
                if levels # a song's rest heard at nought, whatever rest of an effect's let it go after
                  mov :a, rested ? abs_x("voice_rested_part") : direct_x(VOICE_FROM)
                  beq "voices_write_done"
                  if rested # and forgotten
                    push :a
                    mov :a, imm(0)
                    mov abs_x("voice_rested_part"), :a
                    pop :a
                  end
                  mov :x, :a
                  mov :a, imm(0)
                  call "player_table_value"
                  jmp "player_loudness_write"
                end
                label "voices_write_done"
                ret
                if rested
                  # By voice, the song part whose rest the wake heard there at nought, forgotten as it is written
                  # or a note is: a part kept past a switch would name another song's part by its place.
                  label "voice_rested_part"
                  data_bytes([0] * voices)
                end
                label "voices_write_note"
                if rested # no song's rest heard on it now
                  mov :a, imm(0)
                  mov abs_x("voice_rested_part"), :a
                end
                mov :a, direct_x(VOICE_LOW)
                mov direct(ROW), :a
                mov direct(SCRIPT_AT), :a
                mov :a, direct_x(VOICE_HIGH)
                mov direct(ROW + 1), :a
                mov direct(SCRIPT_AT + 1), :a
                mov :a, direct_x(VOICE_FROM)
                beq "voices_write_effect"
                mov :x, :a # a song part's note
                mov direct(EFFECT_WALK), imm(0)
                jmp "player_note_dsp"
                label "voices_write_effect" # an effect's, its event's bytes from its voice on, played as EFFECT_WORK
                mov :x, imm(EFFECT_WORK)
                mov :y, imm(0)
                mov :a, direct_ind_y(SCRIPT_AT)
                mov direct_x(VOICE), :a
                [ROW, ROW + 1].each do |field|
                  inc :y
                  mov :a, direct_ind_y(SCRIPT_AT)
                  mov direct(field), :a
                end
                [LEVEL, ENVELOPE_SET].each do |field|
                  inc :y
                  mov :a, direct_ind_y(SCRIPT_AT)
                  mov direct_x(field), :a
                end
                mov direct(EFFECT_WALK), imm(1)
                jmp "player_note_dsp"

                if unsounding_notes
                  # voices_claimed_over, X a voice and A what it is now claimed to do: kept in
                  # VOICE_DOES, after the note at nought the voice was to be written, if any, is put
                  # aside to be written first. A and Y are lost.
                  label "voices_claimed_over"
                  push :a
                  mov :a, direct_x(VOICE_DOES)
                  cmp :a, imm(VOICE_UNHELD)
                  bne "voices_claim_kept"
                  mov :a, direct_x(VOICE_LOW)
                  mov abs_x("under_low"), :a
                  mov :a, direct_x(VOICE_HIGH)
                  mov abs_x("under_high"), :a
                  mov :a, direct_x(VOICE_FROM)
                  mov abs_x("under_from"), :a
                  mov :a, imm(1)
                  mov abs_x("under_pending"), :a
                  label "voices_claim_kept"
                  pop :a
                  mov direct_x(VOICE_DOES), :a
                  ret

                  # voices_write_under, X a voice with a note put aside: that note written, and the
                  # voice's own left as it was. X is kept.
                  label "voices_write_under"
                  mov :a, imm(0)
                  mov abs_x("under_pending"), :a
                  [VOICE_LOW, VOICE_HIGH, VOICE_FROM].each do |field|
                    mov :a, direct_x(field)
                    push :a
                  end
                  push :x
                  mov :a, abs_x("under_low")
                  mov direct_x(VOICE_LOW), :a
                  mov :a, abs_x("under_high")
                  mov direct_x(VOICE_HIGH), :a
                  mov :a, abs_x("under_from")
                  mov direct_x(VOICE_FROM), :a
                  call "voices_write_note"
                  pop :x
                  [VOICE_FROM, VOICE_HIGH, VOICE_LOW].each do |field|
                    pop :a
                    mov direct_x(field), :a
                  end
                  ret
                  %w[under_pending under_low under_high under_from].each do |table|
                    label table
                    data_bytes([0] * voices)
                  end
                end

                unless word_bytes.zero? # what only a game with effects looks at
                  # voices_effect, Y an effect and A the voices it can change still in VOICES_UNSETTLED,
                  # one or more: what it does to the voices, as effect_frame does it. The song's parts
                  # are taken first where it does not outrank them. Then each of those voices is
                  # weighed against its holder, and one held above it leaves VOICES_UNSETTLED; only
                  # where one of them is left is it looked at.
                  #
                  # A voice leaves VOICES_UNSETTLED only once it is held above the rank reached, and
                  # stays held above every effect after, as each is ranked below the one before and no
                  # two effects share a rank (IR::Tunes.effect_rank): so the bits left over always hold
                  # every voice still open, and an effect passed over for them changes nothing. A voice
                  # an effect's note takes leaves as the note takes it (voices_step), so the voices are
                  # not weighed again after a look, and only the effect's own are weighed before one.
                  label "voices_effect"
                  SoundProgram.emit_phase_mark(self, :weighing)
                  mov direct(EFFECT_OPEN), :a
                  mov direct(EFFECT), :y
                  mov :a, abs_y("player_effect_places")
                  mov direct(RANK), :a
                  mov :a, direct(SONG_DONE) # the song's parts before the first effect not above it
                  bne "voices_effect_settled"
                  mov :a, direct(RANK)
                  cmp :a, direct(TUNE_PLACE)
                  beq "voices_song_first"
                  bcs "voices_effect_settled"
                  label "voices_song_first"
                  push :a
                  mov direct(RANK), direct(TUNE_PLACE)
                  call "voices_song"
                  pop :a
                  mov direct(RANK), :a
                  mov direct(SONG_DONE), imm(1)
                  label "voices_effect_settled"
                  mov :a, direct(RANK)
                  voices.times do |voice| # each of its voices still unsettled, weighed at its rank
                    bbc direct_bit(EFFECT_OPEN, voice), "voices_unsettled_#{voice}"
                    cmp :a, direct(VOICE_HOLDERS + voice)
                    bcs "voices_unsettled_#{voice}"
                    clr1 direct_bit(EFFECT_OPEN, voice) # held above it
                    clr1 direct_bit(VOICES_UNSETTLED, voice)
                    label "voices_unsettled_#{voice}"
                  end
                  mov :a, direct(EFFECT_OPEN)
                  bne "voices_look"
                  SoundProgram.emit_phase_mark(self, :weighed)
                  ret
                  # voices_look, EFFECT an effect and RANK its rank place: its cut, its step or its end
                  # taken on the voices.
                  label "voices_look"
                  SoundProgram.emit_phase_mark(self, :looking)
                  mov :y, direct(EFFECT)
                  mov :a, abs_y("effect_states")
                  and_ :a, imm(STATE_STOPPING)
                  beq "voices_effect_kept"
                  call "voices_release" # cut off: nothing more unless asked again
                  mov :y, direct(EFFECT)
                  mov :a, abs_y("effect_states")
                  and_ :a, imm(STATE_ASKED)
                  bne "voices_effect_asked"
                  ret
                  label "voices_effect_kept"
                  mov :a, abs_y("effect_states")
                  and_ :a, imm(STATE_ASKED)
                  bne "voices_effect_asked"
                  mov :x, direct(WORD_AT) # asked of no group: its bit in asks_free
                  mov :a, abs_y("player_effect_bits")
                  and_ :a, abs_x("asks_free")
                  bne "voices_effect_asked"
                  mov :a, abs_y("effect_states")
                  and_ :a, imm(STATE_RUNNING)
                  if effects_tick_gated # marked for a tick the wake has since taken away: no step is played, so none is written
                    beq "voices_effect_idle"
                    mov :a, abs("effects_tick")
                    bne "voices_effect_ticks"
                    label "voices_effect_idle"
                    jmp "voices_effect_done"
                    label "voices_effect_ticks"
                  else
                    beq "voices_effect_done"
                  end
                  mov :a, abs_y("effect_left_low") # its next step due
                  or_ :a, abs_y("effect_left_high")
                  bne "voices_effect_done"
                  mov :a, abs_y("effect_next_low")
                  mov direct(SCRIPT_AT), :a
                  mov :a, abs_y("effect_next_high")
                  mov direct(SCRIPT_AT + 1), :a
                  mov :y, imm(0)
                  mov :a, direct_ind_y(SCRIPT_AT)
                  cmp :a, imm(SCRIPT_END)
                  bne "voices_step_due"
                  jmp "voices_release" # its end
                  label "voices_step_due"
                  mov :y, direct(EFFECT)
                  bra "voices_step"
                  label "voices_effect_asked"
                  mov :a, abs_y("player_effect_scripts_low")
                  mov direct(SCRIPT_AT), :a
                  mov :a, abs_y("player_effect_scripts_high")
                  mov direct(SCRIPT_AT + 1), :a
                  # voices_step, Y the effect and SCRIPT_AT a step: each event taking its voice as the
                  # walk's player_claim will. The walk is told to play the step's events
                  # (effect_keyed), as one of them may take its voice; a note that takes one holds it
                  # above every effect after, so it leaves VOICES_UNSETTLED.
                  label "voices_step"
                  mov :x, imm(0) # the count, read through X as Y holds the effect
                  mov :a, direct_x_ind(SCRIPT_AT)
                  beq "voices_effect_done" # a step with no events: the walk has nothing to play
                  mov direct(EVENTS_LEFT), :a
                  mov :a, imm(1)
                  mov abs_y("effect_keyed"), :a
                  mov :y, imm(2) # past the count and the voices
                  label "voices_step_event"
                  mov :a, direct_ind_y(SCRIPT_AT)
                  and_ :a, imm(EVENT_SOUNDS)
                  mov direct(SOUNDS), :a
                  inc :y # its voice
                  mov :a, direct_ind_y(SCRIPT_AT)
                  bmi "voices_step_next" if effect_lanes # a recorded part's (play_effect_lanes)
                  mov :x, :a
                  mov :a, direct(RANK)
                  cmp :a, direct_x(VOICE_HOLDERS)
                  bcc "voices_step_next" # a holder above keeps it
                  if flagged # what its kind says (voices_step_kind), out of line: the loop's branches are short
                    jmp "voices_step_kind"
                    label "voices_step_note"
                  else
                    mov :a, direct(SOUNDS)
                    beq "voices_step_rest"
                  end
                  mov :a, direct(RANK)
                  mov direct_x(VOICE_HOLDERS), :a
                  mov direct(LAST_KEYED), :x
                  mov :a, abs_x("player_voice_bits")
                  # TCLR1 clears, in memory, the bits set in A. It takes a whole address, which is
                  # VOICES_UNSETTLED's here only as the direct page is page 0 (the program never
                  # sets it elsewhere).
                  tclr1 abs(VOICES_UNSETTLED)
                  mov :a, imm(VOICE_NOTE)
                  bra "voices_step_does"
                  label "voices_step_rest"
                  mov direct_x(VOICE_HOLDERS), :a
                  mov :a, imm(VOICE_OFF)
                  label "voices_step_does"
                  if unsounding_notes
                    push :y
                    call "voices_claimed_over"
                    pop :y
                  else
                    mov direct_x(VOICE_DOES), :a
                  end
                  mov :a, imm(0)
                  mov direct_x(VOICE_FROM), :a
                  mov :a, :y # the event's voice byte, where voices_write_effect reads it
                  clrc
                  adc :a, direct(SCRIPT_AT)
                  mov direct_x(VOICE_LOW), :a
                  mov :a, imm(0)
                  adc :a, direct(SCRIPT_AT + 1)
                  mov direct_x(VOICE_HIGH), :a
                  label "voices_step_next"
                  mov :a, :y
                  clrc
                  adc :a, imm(EVENT_BYTES - 1)
                  mov :y, :a
                  dbnz direct(EVENTS_LEFT), "voices_step_event"
                  label "voices_effect_done"
                  SoundProgram.emit_phase_mark(self, :looked)
                  ret
                  if flagged
                    # voices_step_kind, X the event's voice and Y the place of its voice byte, its
                    # voice not held above the effect. A sounding note and a rest go back to the
                    # loop's own ends. For one that sounds nothing, the voice is held where the
                    # effect keeps its voices, and a note at nought is written to the wave or noise
                    # voice (DSPWrites.for_entry).
                    label "voices_step_kind"
                    dec :y
                    mov :a, direct_ind_y(SCRIPT_AT)
                    inc :y
                    and_ :a, imm(EVENT_SOUNDS | EVENT_UNSOUNDING | EVENT_KEPT)
                    bne "voices_step_heard"
                    jmp "voices_step_rest" # with A nought, the holder a rest leaves
                    label "voices_step_heard"
                    cmp :a, imm(EVENT_SOUNDS)
                    bne "voices_step_quiet"
                    jmp "voices_step_note"
                    label "voices_step_quiet"
                    mov direct(SOUNDS), :a
                    and_ :a, imm(EVENT_KEPT)
                    beq "voices_step_unheld"
                    mov :a, abs_x("player_voice_bits")
                    tclr1 abs(VOICES_UNSETTLED)
                    mov :a, direct(RANK)
                    label "voices_step_unheld"
                    mov direct_x(VOICE_HOLDERS), :a
                    mov :a, direct(SOUNDS)
                    bpl "voices_step_off" # EVENT_UNSOUNDING is the top bit
                    cmp :x, imm(DSPWrites::WAVE_VOICE)
                    bcc "voices_step_off"
                    mov direct(LAST_KEYED), :x
                    mov :a, direct(SOUNDS)
                    and_ :a, imm(EVENT_KEPT) # held where the effect keeps its voices, and else by nothing
                    beq "voices_step_written_unheld"
                    mov :a, imm(VOICE_NOTE)
                    jmp "voices_step_does"
                    label "voices_step_written_unheld"
                    mov :a, imm(VOICE_UNHELD)
                    jmp "voices_step_does"
                    label "voices_step_off"
                    mov :a, imm(VOICE_OFF)
                    jmp "voices_step_does"
                  end
                end

                # voices_song, RANK the song's rank place: each song part due (voices_songs) taking its
                # voice, in the parts' order as the walk takes them, so the voice keyed last
                # (LAST_KEYED) is the walk's last. In a game with effects, a part whose voice has left
                # VOICES_UNSETTLED is passed over: an effect ranked above the song holds it, and the
                # part would lose it.
                label "voices_song"
                SoundProgram.emit_phase_mark(self, :song_claiming)
                SONG_PARTS.times do |part|
                  mov :a, imm(part)
                  cmp :a, direct(PART_COUNT)
                  bcs "voices_song_done"
                  mov :x, direct(PARTS + (part * PART_BYTES) + VOICE)
                  unless word_bytes.zero?
                    mov :a, abs_x("player_voice_bits")
                    and_ :a, direct(VOICES_UNSETTLED)
                    beq "voices_song_none_#{part}"
                  end
                  mov :a, direct_x(SONG_DUE)
                  beq "voices_song_none_#{part}"
                  call "voices_song_part"
                  label "voices_song_none_#{part}"
                end
                label "voices_song_done"
                SoundProgram.emit_phase_mark(self, :song_claimed)
                ret
                # voices_song_part, A a part's SONG_DUE and X its voice: the voice taken as player_claim
                # takes it, on VOICE_HOLDERS, unless a holder of higher rank keeps it.
                label "voices_song_part"
                mov :y, :a
                mov :a, direct(RANK)
                cmp :a, direct_x(VOICE_HOLDERS)
                bcc "voices_song_lost"
                mov :a, :y
                and_ :a, imm(SONG_SOUNDS)
                beq "voices_song_rest"
                mov :a, direct(RANK)
                mov direct_x(VOICE_HOLDERS), :a
                mov direct(LAST_KEYED), :x
                mov :a, imm(VOICE_NOTE)
                bra "voices_song_does"
                label "voices_song_rest"
                mov direct_x(VOICE_HOLDERS), :a
                if unsounding_notes # a note at nought on the wave or noise voice: written, and held by nothing
                  mov :a, direct_x(SONG_ROW_HIGH)
                  bpl "voices_song_off"
                  mov direct(LAST_KEYED), :x
                  mov :a, imm(VOICE_UNHELD)
                  bra "voices_song_does"
                  label "voices_song_off"
                end
                if rested # heard at nought: kept apart from VOICE_FROM, which a rest of an effect's after it clears
                  mov :a, :y
                  and_ :a, imm(SONG_SOUNDS ^ 0xFF)
                  mov abs_x("voice_rested_part"), :a
                end
                mov :a, imm(VOICE_OFF)
                label "voices_song_does"
                if unsounding_notes
                  push :y
                  call "voices_claimed_over"
                  pop :y
                else
                  mov direct_x(VOICE_DOES), :a
                end
                mov :a, :y
                and_ :a, imm(SONG_SOUNDS ^ 0xFF)
                mov direct_x(VOICE_FROM), :a
                mov :a, direct_x(SONG_ROW_LOW)
                mov direct_x(VOICE_LOW), :a
                mov :a, direct_x(SONG_ROW_HIGH)
                and_ :a, imm(ROW_UNSOUNDING ^ 0xFF) if unsounding_notes
                mov direct_x(VOICE_HIGH), :a
                label "voices_song_lost"
                ret

                unless word_bytes.zero? # what only a game with effects looks at
                  # voices_release, RANK an effect's rank place: every voice it holds let go.
                  label "voices_release"
                  SoundProgram.emit_phase_mark(self, :releasing)
                  voices.times do |voice|
                    mov :a, direct(VOICE_HOLDERS + voice)
                    cmp :a, direct(RANK)
                    bne "voices_release_#{voice}"
                    mov direct(VOICE_HOLDERS + voice), imm(0)
                    mov direct(VOICE_DOES + voice), imm(VOICE_OFF)
                    mov direct(VOICE_FROM + voice), imm(0)
                    label "voices_release_#{voice}"
                  end
                  SoundProgram.emit_phase_mark(self, :released)
                  ret
                end

                # voices_songs, at the end of a wake: each song part due at the next looked at
                # (voices_part), its voice's SONG_DUE set. A part is due at the next wake where its
                # wait has run out at the end of this one, and nothing between the two wakes moves a
                # part but a switch, which copies its own in. A held song's parts are read too: its
                # walk reads past nothing they read, so reading them again changes nothing, and
                # voice_writes_planned hears none of them while it is held.
                label "voices_songs"
                DSPWrites::CHANNEL_VOICES.size.times { |voice| mov direct(SONG_DUE + voice), imm(0) }
                mov :x, imm(PARTS)
                mov direct(PART), imm(0)
                label "voices_songs_part"
                mov :a, direct(PART)
                cmp :a, direct(PART_COUNT)
                bne "voices_songs_one"
                ret
                label "voices_songs_one"
                call "voices_part"
                mov :a, :x
                clrc
                adc :a, imm(PART_BYTES)
                mov :x, :a
                inc direct(PART)
                bra "voices_songs_part"

                # voices_part, X a song part's place: its event, if one is due, taking its voice. The
                # commands before it are read (as player_event reads them), and the event is left.
                # They are read in place, Y counting along the stream, and the part's stream moved on
                # once, past them all.
                label "voices_part"
                mov :a, direct_x(STOPPED_PART)
                bne "voices_part_quiet"
                mov :a, direct_x(LEFT)
                or_ :a, direct_x(LEFT + 1)
                beq "voices_part_read"
                label "voices_part_quiet"
                ret
                label "voices_part_read"
                mov :a, direct_x(STREAM)
                mov direct(READ_AT), :a
                mov :a, direct_x(STREAM + 1)
                mov direct(READ_AT + 1), :a
                mov :y, imm(0)
                label "voices_part_command"
                mov :a, direct_ind_y(READ_AT)
                cmp :a, imm(compact::VOLUME)
                bne "voices_part_not_volume"
                inc :y
                mov :a, direct_ind_y(READ_AT)
                mov direct_x(LEVEL), :a
                inc :y
                bra "voices_part_command"
                label "voices_part_not_volume"
                cmp :a, imm(compact::ENVELOPE)
                bne "voices_part_not_envelope"
                inc :y
                mov :a, direct_ind_y(READ_AT)
                mov direct_x(ENVELOPE_SET), :a
                inc :y
                bra "voices_part_command"
                label "voices_part_not_envelope"
                cmp :a, imm(compact::PAN)
                bne "voices_part_not_pan"
                3.times { inc :y }
                bra "voices_part_command"
                label "voices_part_not_pan"
                cmp :a, imm(compact::LOOP)
                bne "voices_part_not_loop"
                inc :y
                mov :a, direct_ind_y(READ_AT)
                push :a
                inc :y
                mov :a, direct_ind_y(READ_AT)
                mov direct(READ_AT + 1), :a
                pop :a
                mov direct(READ_AT), :a
                mov :y, imm(0)
                bra "voices_part_command"
                label "voices_part_not_loop"
                if note_volumes
                  cmp :a, imm(compact::NOTE_VOLUME)
                  bne "voices_part_not_note_volume"
                  inc :y
                  mov :a, direct_ind_y(READ_AT)
                  mov direct_x(OWN_VOLUME), :a
                  inc :y
                  bra "voices_part_command"
                  label "voices_part_not_note_volume"
                end
                push :a # the stream moved on past the commands read
                mov :a, :y
                clrc
                adc :a, direct(READ_AT)
                mov direct_x(STREAM), :a
                mov :a, imm(0)
                adc :a, direct(READ_AT + 1)
                mov direct_x(STREAM + 1), :a
                pop :a
                cmp :a, imm(compact::STOP)
                bne "voices_part_event"
                ret
                label "voices_part_event"
                mov direct(SOUNDS), imm(0)
                if unsounding_notes
                  mov direct(ROW + 1), imm(0) # a rest's row is not read, and its high byte must hold no mark
                  cmp :a, imm(compact::SILENT)
                  bne "voices_part_sounds"
                  inc :y
                  mov :a, direct_ind_y(READ_AT)
                  mov direct(ROW), :a
                  cmp :a, imm(compact::LONG_ROW)
                  bne "voices_part_unsounding"
                  inc :y
                  mov :a, direct_ind_y(READ_AT)
                  clrc
                  adc :a, imm(compact::ROW_LIMIT)
                  mov direct(ROW), :a
                  mov :a, imm(0)
                  adc :a, imm(0)
                  mov direct(ROW + 1), :a
                  label "voices_part_unsounding"
                  # The wave and noise voices are written such a note, and a square voice a rest
                  # (DSPWrites.for_entry), so its row is marked where the voice is one of the first
                  # two.
                  mov :a, direct_x(VOICE)
                  cmp :a, imm(DSPWrites::WAVE_VOICE)
                  bcc "voices_part_claim"
                  or_ direct(ROW + 1), imm(ROW_UNSOUNDING)
                  bra "voices_part_claim"
                  label "voices_part_sounds"
                end
                cmp :a, imm(compact::REST)
                beq "voices_part_claim"
                inc direct(SOUNDS)
                mov direct(ROW), :a
                mov direct(ROW + 1), imm(0)
                cmp :a, imm(compact::LONG_ROW)
                bne "voices_part_claim"
                inc :y
                mov :a, direct_ind_y(READ_AT)
                clrc
                adc :a, imm(compact::ROW_LIMIT)
                mov direct(ROW), :a
                mov :a, imm(0)
                adc :a, imm(0)
                mov direct(ROW + 1), :a
                label "voices_part_claim"
                mov :a, :x
                mov :y, :a
                mov :a, direct_x(VOICE)
                mov :x, :a
                mov :a, direct(ROW)
                mov direct_x(SONG_ROW_LOW), :a
                mov :a, direct(ROW + 1)
                mov direct_x(SONG_ROW_HIGH), :a
                mov :a, direct(SOUNDS)
                beq "voices_part_rest"
                mov :a, imm(SONG_SOUNDS)
                label "voices_part_rest"
                mov direct(BITS), :a
                mov :a, :y
                or_ :a, direct(BITS)
                mov direct_x(SONG_DUE), :a
                mov :a, abs_x("player_voice_bits") # a voice the song can change
                or_ :a, direct(VOICES_OPEN)
                mov direct(VOICES_OPEN), :a
                mov :a, :y
                mov :x, :a
                ret
              end
            end

            # player_claim, X a part's place, SOUNDS whether its event sounds, RANK the rank place it
            # plays at and EFFECT_WALK whether it is an effect's (Reference::Player#claim_channel): the
            # carry set where a holder of higher rank keeps the voice; otherwise clear, and the voice
            # held while the event sounds, a rest giving it back. In a game that sets the music volume,
            # an effect taking a voice takes the song's note there out of those a new level reaches,
            # and a song's event on a square or the wave voice puts it back in, last. X is kept.
            #
            # With +lane_levels+ the held order is a table of its own ("held_order"), with room for the song's lanes
            # too (relevel_lanes), which no claim takes out, and held_order_before is the byte before it, as
            # emit_lane_levels lays them out.
            def emit_claims(spc, levels, alone: false, lane_levels: false)
              held = ->(before = false) { lane_levels ? spc.abs_x(before ? "held_order_before" : "held_order") : spc.direct_x(before ? HELD_ORDER - 1 : HELD_ORDER) }
              spc.instance_eval do
                label "player_claim"
                mov :a, direct_x(VOICE)
                mov direct(CLAIM_VOICE), :a
                mov :y, :a
                mov :a, abs_y(HOLDERS)
                cmp :a, direct(RANK)
                beq "player_claim_taken"
                bcc "player_claim_taken"
                ret # the carry is set
                label "player_claim_taken"
                push :x
                mov :x, imm(0) # the voice among those first taken, or put there
                label "player_claim_seen"
                cmp :x, direct(CLAIM_COUNT)
                beq "player_claim_first"
                mov :a, direct_x(CLAIM_ORDER)
                cmp :a, direct(CLAIM_VOICE)
                beq "player_claim_known"
                inc :x
                bra "player_claim_seen"
                label "player_claim_first"
                mov :a, direct(CLAIM_VOICE)
                mov direct_x(CLAIM_ORDER), :a
                inc direct(CLAIM_COUNT)
                label "player_claim_known"
                pop :x
                mov :a, direct(SOUNDS)
                beq "player_claim_holder"
                mov :a, direct(RANK)
                label "player_claim_holder"
                mov :y, direct(CLAIM_VOICE)
                mov abs_y(HOLDERS), :a
                mov :a, abs_y("player_voice_bits")
                mov direct(BITS), :a
                mov :a, direct(EFFECT_WALK)
                and_ :a, direct(SOUNDS)
                beq "player_claim_not_effect"
                mov :a, direct(EFFECT_VOICES)
                or_ :a, direct(BITS)
                bra "player_claim_bits"
                label "player_claim_not_effect"
                mov :a, direct(BITS)
                eor :a, imm(0xFF)
                and_ :a, direct(EFFECT_VOICES)
                label "player_claim_bits"
                mov direct(EFFECT_VOICES), :a
                if levels
                  # Held at the music volume: a song's note that holds. One that changes by itself
                  # (its envelope byte not nought, CompactSongs "Fades") is left alone as an
                  # effect's is (Reference::Player#play_song_frame deletes it from @sounding).
                  unheld = alone ? direct(BITS) : direct(EFFECT_WALK)
                  if alone
                    mov :a, direct_x(ENVELOPE_SET)
                    or_ :a, direct(EFFECT_WALK)
                    mov direct(BITS), :a
                  end
                  push :x
                  mov :x, imm(0) # the voice's place among those held, if it has one
                  label "player_claim_held"
                  cmp :x, direct(HELD_COUNT)
                  beq "player_claim_not_held"
                  mov :a, held.call
                  cmp :a, direct(CLAIM_VOICE)
                  beq "player_claim_is_held"
                  inc :x
                  bra "player_claim_held"
                  label "player_claim_is_held"
                  mov :a, unheld
                  beq "player_claim_held_done" # a song's note that holds stays where it is
                  label "player_claim_unhold" # any other takes it out, the rest moved up
                  inc :x
                  cmp :x, direct(HELD_COUNT)
                  beq "player_claim_unheld"
                  mov :a, held.call
                  mov held.call(true), :a
                  bra "player_claim_unhold"
                  label "player_claim_unheld"
                  dec direct(HELD_COUNT)
                  bra "player_claim_held_done"
                  label "player_claim_not_held"
                  mov :a, unheld
                  bne "player_claim_held_done"
                  mov :a, direct(CLAIM_VOICE)
                  cmp :a, imm(DSPWrites::NOISE_VOICE) # a drum hit rings out by itself
                  beq "player_claim_held_done"
                  mov held.call, :a
                  inc direct(HELD_COUNT)
                  label "player_claim_held_done"
                  pop :x
                end
                clrc
                ret
              end
            end

            # The effects' tables, by their number in rank order (EffectPlan): its rank place, its song,
            # its group, its priority's place one up (so nought is below them all) and its part count,
            # where its script is (low and high bytes, from +scripts+, CompactSongs#scripts_at, and the
            # voices its first step plays on, +first_voices+, CompactSongs#first_voices, and after its
            # first step the frames before the next and that step's place, +started+,
            # CompactSongs#started_at); each effect's number in rank order by its number in the order
            # declared; each song's rank place; the song parts' places, for the walk of the held notes;
            # and what each effect is doing. By group, from 1: the priority of its pending one, one up,
            # nought for none (#emit_effect_bits_decided).
            def emit_effect_tables(spc, plan, scripts, first_voices, started)
              effects = plan.effects
              words = effect_words(effects.size)
              free = (0...words).map { |word| (0...8).sum { |bit| effects[(word * 8) + bit]&.group&.zero? ? 1 << bit : 0 } }
              columns = {
                "player_effect_places" => effects.map(&:place), "player_effect_songs" => effects.map(&:song_number),
                "player_effect_groups" => effects.map(&:group), "player_effect_priorities" => effects.map { |effect| effect.priority + 1 },
                "player_effect_part_counts" => effects.map { |effect| effect.channels.size },
                "player_effect_ranks" => effects.sort_by(&:declared).map { |effect| effects.index(effect) },
                "player_effect_scripts_low" => scripts.map { |at| at & 0xFF }, "player_effect_scripts_high" => scripts.map { |at| at >> 8 },
                "player_effect_started_next_low" => started.map { |_, at| at & 0xFF },
                "player_effect_started_next_high" => started.map { |_, at| at >> 8 },
                "player_effect_started_left_low" => started.map { |left, _| left & 0xFF },
                "player_effect_started_left_high" => started.map { |left, _| left >> 8 },
                "effect_free_bits" => free, "effect_grouped_bits" => free.map { |bits| bits ^ 0xFF },
                "effect_states" => [0] * effects.size, "effect_left_low" => [0] * effects.size, "effect_left_high" => [0] * effects.size,
                "effect_next_low" => [0] * effects.size, "effect_next_high" => [0] * effects.size
              }
              # The voices each effect's first step plays on, a bit each; by word, the voices the first
              # steps of its effects of no group play on, every one of them; by word, the effects marked
              # due (effect_due); and the voices each effect's marks (effect_asked_next, effect_due)
              # let it change at the next wake, by effect and by word.
              columns["player_effect_first_voices"] = first_voices
              columns["player_word_free_voices"] = SoundProgram.free_voices_by_word(plan, first_voices)
              if columns["player_word_free_voices"].include?(FREE_VOICES_MIXED)
                DSPWrites::CHANNEL_VOICES.size.times do |voice|
                  columns["effect_free_on_#{voice}"] = (0...words).map do |word|
                    (0...8).sum do |bit|
                      number = (word * 8) + bit
                      effects[number]&.group&.zero? && first_voices.fetch(number)[voice] == 1 ? 1 << bit : 0
                    end
                  end
                end
              end
              columns["effect_marked_bits"] = [0] * words # the effects asked of a group, cut off or due, by word
              columns["effect_open_voices"] = [0] * effects.size
              columns["effect_keyed"] = [0] * effects.size # 1 where voice_writes_planned looked at its step
              columns["effect_open_words"] = [0] * words
              columns["effect_marked_words"] = [0] * ((words + 7) / 8) # the words voice_writes_planned looks through, a bit each
              columns["player_word_bytes"] = (0...words).map { |word| word / 8 }
              columns["player_word_bits"] = (0...words).map { |word| 1 << (word % 8) }
              columns["group_priorities"] = [0] * (plan.effects.map(&:group).max + 1)
              columns["player_effect_words"] = (0...effects.size).map { |number| number / 8 }
              # ...and by effect, its word's byte and bit in effect_marked_words
              columns["player_effect_marked_bytes"] = (0...effects.size).map { |number| number / 64 }
              columns["player_effect_marked_bits"] = (0...effects.size).map { |number| 1 << ((number / 8) % 8) }
              # ...and by word, the voices its effects of a group play on, their first steps' and their own
              if SoundProgram.grouped_voices_alike?(plan, first_voices)
                columns["player_word_grouped_voices"] = (0...words).map do |word|
                  (0...8).map { |bit| (word * 8) + bit }.select { |number| effects[number]&.group&.positive? }.map { |number| first_voices.fetch(number) }.first || 0
                end
              end
              # ...and the one voice of an effect that plays on one, by number ($FF for any other)
              columns["player_effect_lone_voices"] = effects.map { |effect| (own = effect.channels.compact.uniq).one? ? own.first - 1 : 0xFF }
              columns["player_effect_bits"] = (0...effects.size).map { |number| 1 << (number % 8) }
              columns["player_low_bits"] = (0..0xFF).map { |byte| byte.zero? ? 0 : (byte & -byte).bit_length - 1 }
              columns.each do |label, bytes|
                spc.label(label)
                spc.data_bytes(bytes)
              end
            end

            # The tables the song's walk reads, in a game with effects or without: each song's rank
            # place (EffectPlan#song_places), and the song parts' places, for the walk of the held notes.
            def emit_song_tables(spc, plan, ends = nil)
              spc.label("player_song_places")
              spc.data_bytes(plan.song_places)
              if ends
                spc.label("player_song_ends_low")
                spc.data_bytes(ends.map { |frames| frames & 0xFF })
                spc.label("player_song_ends_high")
                spc.data_bytes(ends.map { |frames| frames >> 8 })
                %w[song_left_low song_left_high].each do |kept|
                  spc.label(kept)
                  spc.data_bytes([0])
                end
              end
              spc.label("player_part_places")
              spc.data_bytes((0...SONG_PARTS).map { |part| PARTS + (part * PART_BYTES) })
            end

            # The wobbles' state, a byte for each voice in each (WOBBLE_FIELDS).
            WOBBLE_FIELDS = %w[on swung wait left rising steps speed above below raised_low raised_high lowered_low lowered_high].freeze

            # A note's wobble, in a game whose notes wobble (CompactSongs, "Wobbles"), as
            # Reference::Player#set_voice, #stop_wobble and #step_wobbles keep it, a voice at a time:
            #
            # - player_wobble_start, X a voice and ROW its note's row's place in the wobble table: the
            #   voice wobbling from its first frame where the row's vibrato moves, and still where it
            #   does not. A vibrato that carries takes up the swing the voice's last wobble left, where
            #   it had one (wobble_swung), and starts only its wait over. A voice stopped
            #   (player_voice_stop) keeps its swing for a vibrato that carries.
            # - player_wobbles, at the end of every wake, the voices in order: each wobbling voice not
            #   held still (Reference::Player#held_still?: the tune held, and the voice not an effect's)
            #   stepped a frame (IR::Tunes::Wobble#stepped), its pitch registers written and the steps
            #   logged (WOBBLED) where they change.
            #
            # The state is kept in the program, beside its code (WOBBLE_FIELDS), past the direct page.
            def emit_wobbles(spc, wobbles_at)
              compact = CompactSongs
              spc.instance_eval do
                label "player_wobble_start"
                mov direct(READ_AT), imm(wobbles_at & 0xFF)
                mov direct(READ_AT + 1), imm(wobbles_at >> 8)
                movw :ya, direct(ROW)
                addw :ya, direct(READ_AT)
                movw direct(READ_AT), :ya
                mov :y, imm(compact::WOBBLE_BYTES - 1)
                mov :a, direct_ind_y(READ_AT)
                bmi "player_wobble_moves"
                mov :a, imm(0)
                mov abs_x("wobble_on"), :a
                ret
                label "player_wobble_moves"
                mov direct(BITS), :a
                and_ :a, imm(compact::WOBBLE_CARRIES)
                beq "player_wobble_fresh"
                mov :a, abs_x("wobble_swung")
                bne "player_wobble_kept"
                label "player_wobble_fresh"
                mov :a, imm(0)
                mov abs_x("wobble_left"), :a
                mov abs_x("wobble_rising"), :a
                label "player_wobble_kept"
                mov :a, direct(BITS) # the steps below, taken as the steps the voice moves to
                and_ :a, imm(0xFF ^ (compact::WOBBLE_MOVES | compact::WOBBLE_CARRIES))
                eor :a, imm(0xFF)
                inc :a
                mov abs_x("wobble_below"), :a
                mov :a, imm(1)
                mov abs_x("wobble_on"), :a
                mov abs_x("wobble_swung"), :a
                mov :a, imm(0)
                mov abs_x("wobble_steps"), :a
                %w[raised_low raised_high lowered_low lowered_high wait speed above].each_with_index do |field, at|
                  mov :y, imm(at)
                  mov :a, direct_ind_y(READ_AT)
                  mov abs_x("wobble_#{field}"), :a
                end
                ret

                label "player_wobbles"
                mov :x, imm(0)
                label "player_wobbles_voice"
                mov :a, abs_x("wobble_on")
                beq "player_wobbles_next"
                mov :a, direct(HELD)
                beq "player_wobbles_moves"
                # An effect's voice moves under a held tune.
                mov :a, abs_x("player_voice_bits")
                and_ :a, direct(EFFECT_VOICES)
                bne "player_wobbles_moves"
                bra "player_wobbles_next"
                label "player_wobbles_moves"
                mov :a, abs_x("wobble_wait")
                beq "player_wobbles_swings"
                dec :a
                mov abs_x("wobble_wait"), :a
                bra "player_wobbles_next"
                label "player_wobbles_swings"
                mov :a, abs_x("wobble_left")
                bne "player_wobbles_held"
                mov :a, abs_x("wobble_rising") # the swing over: to the other side, above first
                beq "player_wobbles_above"
                mov :a, imm(0)
                mov abs_x("wobble_rising"), :a
                mov :a, abs_x("wobble_below")
                bra "player_wobbles_turned"
                label "player_wobbles_above"
                mov :a, imm(1)
                mov abs_x("wobble_rising"), :a
                mov :a, abs_x("wobble_above")
                label "player_wobbles_turned"
                cmp :a, abs_x("wobble_steps")
                beq "player_wobbles_counted"
                mov abs_x("wobble_steps"), :a
                mov direct(LOG_LEVEL), :a
                call "player_wobble_pitch"
                mov :a, :x
                mov :y, :a
                mov :a, imm(WOBBLED)
                call "player_log"
                label "player_wobbles_counted"
                mov :a, abs_x("wobble_speed")
                mov abs_x("wobble_left"), :a
                label "player_wobbles_held"
                mov :a, abs_x("wobble_left")
                dec :a
                mov abs_x("wobble_left"), :a
                label "player_wobbles_next"
                inc :x
                cmp :x, imm(DSPWrites::CHANNEL_VOICES.size)
                bne "player_wobbles_voice"
                ret

                # player_wobble_pitch: voice X's pitch registers at the side its wobble is on.
                label "player_wobble_pitch"
                mov :a, :x
                xcn :a
                or_ :a, imm(DSPWrites::PITCH_LOW)
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, abs_x("wobble_rising")
                beq "player_wobble_pitch_lowered"
                mov :a, abs_x("wobble_raised_low")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov :a, abs_x("wobble_raised_high")
                mov direct(Sound::DSP_DATA), :a
                ret
                label "player_wobble_pitch_lowered"
                mov :a, abs_x("wobble_lowered_low")
                mov direct(Sound::DSP_DATA), :a
                inc direct(Sound::DSP_ADDRESS)
                mov :a, abs_x("wobble_lowered_high")
                mov direct(Sound::DSP_DATA), :a
                ret

                noughts = [0] * DSPWrites::CHANNEL_VOICES.size
                WOBBLE_FIELDS.each do |field|
                  label "wobble_#{field}"
                  data_bytes(noughts)
                end
              end
            end

            # "own_sound", mailbox 2 the sound's number: the sound's routine run, its S-DSP writes
            # and then, on a voice a song's note can be moved on, that note moved no more (+steps+,
            # player_voice_stop); "own_sound_made" keys the voices on where no turn follows, and
            # answers the turn. It ends at "turn_taken", as a turn does ("### The game's own
            # sounds").
            def emit_own_sounds(spc, ports, own_sounds, steps:)
              names = own_sounds.each_index.map { |number| "own_sound_#{number}" }
              spc.instance_eval do
                label "own_sound"
                SoundProgram.emit_phase_mark(self, :own_sound_begun)
                mov :a, direct(ports[2])
                asl :a
                mov :x, :a
                jmp abs_x_ind("own_sound_table")
                label "own_sound_table"
                data_addresses(names)
              end
              own_sounds.zip(names).each do |sound, name|
                spc.label(name)
                writes = sound.writes.reject { |write| write.first == DSPWrites::KEY_ON }
                writes.each_slice(OWN_SOUND_WRITES_A_TIMER_READ) do |some|
                  SoundProgram.emit_tick_held(spc)
                  some.each { |write| emit_own_sound_write(spc, write) }
                end
                SoundProgram.emit_tick_held(spc)
                emit_own_sound_keys_kept(spc, sound)
                spc.instance_eval do
                  if steps && sound.stopped_voice
                    mov :y, imm(sound.stopped_voice)
                    call "player_voice_stop"
                  end
                  jmp "own_sound_made"
                end
              end
              spc.instance_eval do
                label "own_sound_made"
                mov :a, direct(TURN_MORE_HELD)
                bne "own_sound_answered"
                call "own_sound_keys"
                label "own_sound_answered"
                SoundProgram.emit_phase_mark(self, :own_sound_made)
                mov :a, direct(Sound::LAST_ANSWERED)
                mov direct(ports[0]), :a
                jmp "turn_taken"
                label "own_sound_keys" # the voices kept, keyed on; A and Y lost
                SoundProgram.emit_tick_held(self) # or the way here and the wait below outlast a tick's four samples
                mov :a, abs("own_keys")
                beq "own_sound_keys_done"
                mov direct(Sound::DSP_ADDRESS), imm(DSPWrites::KEY_ON)
                mov direct(Sound::DSP_DATA), :a
                mov :a, imm(0)
                mov abs("own_keys"), :a
                mov :y, imm(KEY_ON_WAIT_TURNS)
                label "own_sound_key_waiting"
                dbnz :y, "own_sound_key_waiting"
                SoundProgram.emit_tick_held(self)
                label "own_sound_keys_done"
                ret
              end
              spc.label("own_keys") # the voices the game's own sounds have yet to key on, a bit each
              spc.data_bytes([0])
            end

            # The voices +sound+ keys on kept for own_sound_keys, and those it lets go taken out of
            # them.
            def emit_own_sound_keys_kept(spc, sound)
              keyed, let_go = DSPWrites.keyed_and_let_go(sound.writes)
              return if keyed.zero? && let_go.zero?

              spc.instance_eval do
                mov :a, abs("own_keys")
                and_ :a, imm(0xFF ^ let_go) unless let_go.zero?
                or_ :a, imm(keyed) unless keyed.zero?
                mov abs("own_keys"), :a
              end
            end

            # One write of DSPWrites: a register's value, or bits of it (DSPWrites::SET_BITS) with
            # the rest kept.
            def emit_own_sound_write(spc, write)
              register, *values = write
              if register == DSPWrites::SET_BITS
                target, mask, bits = values
                spc.instance_eval do
                  mov direct(Sound::DSP_ADDRESS), imm(target)
                  mov :a, direct(Sound::DSP_DATA)
                  and_ :a, imm(0xFF ^ mask) unless mask == bits
                  or_ :a, imm(bits & mask) unless (bits & mask).zero?
                  mov direct(Sound::DSP_DATA), :a
                end
              else
                value = values.first
                spc.instance_eval do
                  mov direct(Sound::DSP_ADDRESS), imm(register)
                  mov direct(Sound::DSP_DATA), imm(value)
                end
              end
            end

            # In the wake's silencing of a song, every voice an effect does not hold stepping no more
            # (Reference::Player#silence_song). Y is lost.
            def emit_voices_stopped(spc)
              spc.instance_eval do
                (0...DSPWrites::CHANNEL_VOICES.size).each do |voice|
                  bbs direct_bit(EFFECT_VOICES, voice), "frame_voice_kept_#{voice}"
                  mov :y, imm(voice)
                  call "player_voice_stop"
                  label "frame_voice_kept_#{voice}"
                end
              end
            end

            # What a note starts and every wake steps on its voice (Reference::Player#set_voice,
            # #finish_frame), in a game whose notes wobble (+wobbles_at+), step their shapes
            # (+shapes_at+) or slide (+slides_at+):
            #
            # - player_voice_start, X a part's place and ROW its note's row (lost): the note's slide,
            #   wobble and shape taken up on its voice (player_slide_start, X the voice and ROW the
            #   row; player_wobble_start and player_shape_start, ROW its row's place in the tables,
            #   which are a byte apart a row). X is kept.
            # - player_voice_stop, Y a voice: none of them moves it any more. X is kept.
            # - player_voice_steps, at the end of every wake: every voice's swell held under the music
            #   volume, the slide, then every voice's wobble, then every voice's shape, in the voices'
            #   order (Reference::Player#finish_frame; a slide logs nothing). On a timer that does not
            #   wake once a frame, all of them once for each frame due (#emit_voice_frames_due).
            #
            # With +swells_at+, where the swell table is (CompactSongs, "Fades"), a song's note held
            # swelling under the music volume is counted too (#emit_swells).
            def emit_voice_steps(spc, wobbles_at:, shapes_at:, slides_at:, swells_at: nil, shape_step: nil, sided: false)
              raise ArgumentError, "the wobble and shape tables are not a byte apart a row alike" unless
                CompactSongs::WOBBLE_BYTES == CompactSongs::SHAPE_BYTES

              spc.instance_eval do
                label "player_voice_start"
                push :x
                if swells_at # the part's envelope byte, for the swell's rate
                  mov :a, direct_x(ENVELOPE_SET)
                  push :a
                end
                mov :a, direct_x(VOICE)
                mov :x, :a
                if swells_at
                  pop :a
                  call "player_swell_start"
                end
                call "player_slide_start" if slides_at
                (CompactSongs::WOBBLE_BYTES.bit_length - 1).times do
                  asl direct(ROW)
                  rol direct(ROW + 1)
                end
                call "player_wobble_start" if wobbles_at
                call "player_shape_start" if shapes_at
                pop :x
                ret

                label "player_voice_stop"
                mov :a, imm(0)
                if slides_at
                  cmp :y, imm(SLIDE_VOICE)
                  bne "player_voice_stop_slide"
                  mov abs("slide_high"), :a
                  label "player_voice_stop_slide"
                end
                mov abs_y("wobble_on"), :a if wobbles_at
                mov abs_y("shape_on"), :a if shapes_at
                mov abs_y("swell_step"), :a if swells_at
                ret

                label "player_voice_steps"
              end
              frames = [("player_swells" if swells_at), ("player_slides" if slides_at),
                        ("player_wobbles" if wobbles_at), ("player_shapes" if shapes_at)].compact
              if shape_step && !frames.empty?
                emit_voice_frames_due(spc, frames, shape_step)
              else
                spc.instance_eval do
                  frames.each { |routine| call routine }
                  ret
                end
              end
              emit_swells(spc, swells_at, sided: sided) if swells_at
              emit_slides(spc, slides_at) if slides_at
              emit_wobbles(spc, wobbles_at) if wobbles_at
              emit_shapes(spc, shapes_at) if shapes_at
            end

            # player_voice_steps in a game whose timer does not wake once a frame: +frames+, the
            # routines of the swells, slides, wobbles and shapes, once for each frame of them due on
            # this wake, none or several (Reference::Player#advance_shape_count). The count is kept
            # in shape_count, in 65536ths of a frame, and the frames still to step in shape_frames.
            def emit_voice_frames_due(spc, frames, shape_step)
              whole, fraction = shape_step.divmod(VBlank::Audio::ShapeClock::FRAME)
              spc.instance_eval do
                mov :a, abs("shape_count_low")
                clrc
                adc :a, imm(fraction & 0xFF)
                mov abs("shape_count_low"), :a
                mov :a, abs("shape_count_high")
                adc :a, imm(fraction >> 8)
                mov abs("shape_count_high"), :a
                mov :a, imm(whole) # a load leaves the carry
                adc :a, imm(0)
                label "player_voice_frames"
                mov abs("shape_frames"), :a
                mov :a, abs("shape_frames")
                beq "player_voice_frames_done"
                frames.each { |routine| call routine }
                mov :a, abs("shape_frames")
                dec :a
                bra "player_voice_frames"
                label "player_voice_frames_done"
                ret
              end
            end

            SWELL_FIELDS = %w[step volume counted_low counted_high swelling rate].freeze # Each voice's swell state, a byte a voice (#emit_swells)

            # A song's note held swelling under the music volume, in a game that sets it and has such
            # a note (CompactSongs, "Fades"), as Reference::Player#hold_swell_under_level and
            # #step_swells keep it, a voice at a time (IR::Tunes::Swell). The sound chip climbs a
            # swelling note's envelope by itself and knows nothing of the music volume, so the
            # program counts the climb along with it, and strikes the note where the music volume
            # stops it.
            #
            # - player_swell_start, X a voice, A the part's envelope byte, ROW the note's row and
            #   LOG_LEVEL's low four bits its loudness at the music volume: a song's note whose row
            #   swells (the swell table's step, nought for none) counted from that loudness, and the
            #   chip's envelope put there as a climbing strike puts it (player_swell_struck), since
            #   the note's writes start the gain rising from the bottom; an effect's note, or any
            #   other, swells under nothing. X is kept, Y is lost.
            # - player_swells, at the end of every wake before the slide, the voices in order, held
            #   song or not: each swelling voice held under the music volume's ceiling
            #   (IR::Tunes::Swell#held_under), struck there and logged (SWELLED), and counted a frame
            #   (#stepped). The count is in 256ths of a 64th of a second, so it has climbed a step
            #   when its high byte reaches the swell's step.
            #
            # The state is kept in the program beside its code (SWELL_FIELDS), by the voice: the step
            # (nought for none), the loudness now, the count, whether the chip still climbs it, and the
            # rising gain's byte.
            def emit_swells(spc, swells_at, sided: false)
              side = SoundProgram::SIDE_NOW_AT_LEVELS
              dsp = DSPWrites
              voices = dsp::CHANNEL_VOICES.size
              top = IR::Tunes::LOUDEST
              counted = IR::Tunes::COUNTED_A_FRAME
              spc.instance_eval do
                label "player_swell_start"
                mov abs_x("swell_rate"), :a
                mov :a, direct(EFFECT_WALK)
                bne "player_swell_none"
                mov direct(READ_AT), imm(swells_at & 0xFF)
                mov direct(READ_AT + 1), imm(swells_at >> 8)
                movw :ya, direct(ROW) # a byte a row
                addw :ya, direct(READ_AT)
                movw direct(READ_AT), :ya
                mov :y, imm(0)
                mov :a, direct_ind_y(READ_AT)
                mov abs_x("swell_step"), :a
                beq "player_swell_started"
                mov :a, direct(LOG_LEVEL)
                and_ :a, imm(0x0F)
                mov abs_x("swell_volume"), :a
                mov :a, imm(1)
                mov abs_x("swell_swelling"), :a
                mov :a, imm(0)
                mov abs_x("swell_counted_low"), :a
                mov abs_x("swell_counted_high"), :a
                jmp "player_swell_struck" # the chip's envelope put where the count starts; it returns from there
                label "player_swell_started"
                ret
                label "player_swell_none"
                mov :a, imm(0)
                mov abs_x("swell_step"), :a
                ret

                label "player_swells"
                mov :a, direct(LEVEL_NOW) # the ceiling: IR::Tunes.ceiling, the loudest at the level now
                eor :a, imm(IR::Tunes::FULL_LEVEL)
                mov :y, :a
                mov :a, imm(top)
                mul :ya # at most 15 x 16, so all in A
                IR::Tunes::LEVEL_SHIFT.times { lsr :a }
                mov abs("swell_ceiling"), :a
                mov :x, imm(0)
                label "player_swells_voice"
                mov :a, abs_x("swell_step")
                beq "player_swells_next"
                mov :a, abs_x("swell_swelling")
                beq "player_swells_still"
                mov :a, abs("swell_ceiling") # climbing: held where it reaches a ceiling below the top
                cmp :a, imm(top)
                bcs "player_swells_count"
                mov :a, abs_x("swell_volume")
                cmp :a, abs("swell_ceiling")
                bcc "player_swells_count"
                mov :a, imm(0)
                mov abs_x("swell_swelling"), :a
                label "player_swells_hold"
                mov :a, abs("swell_ceiling")
                mov abs_x("swell_volume"), :a
                call "player_swell_hold"
                bra "player_swells_next"
                label "player_swells_still" # held: lower where the ceiling is lower, climbing on where it is higher
                mov :a, abs_x("swell_volume")
                cmp :a, abs("swell_ceiling")
                beq "player_swells_next"
                bcs "player_swells_hold"
                mov :a, imm(1)
                mov abs_x("swell_swelling"), :a
                mov :a, imm(0)
                mov abs_x("swell_counted_low"), :a
                mov abs_x("swell_counted_high"), :a
                call "player_swell_climb"
                label "player_swells_count" # a frame counted, a step a time its count passes
                mov :a, abs_x("swell_volume")
                cmp :a, imm(top)
                bcs "player_swells_next"
                mov :a, abs_x("swell_counted_low")
                clrc
                adc :a, imm(counted & 0xFF)
                mov abs_x("swell_counted_low"), :a
                mov :a, abs_x("swell_counted_high")
                adc :a, imm(counted >> 8)
                label "player_swells_climbs"
                cmp :a, abs_x("swell_step")
                bcc "player_swells_counted"
                setc
                sbc :a, abs_x("swell_step")
                push :a
                mov :a, abs_x("swell_volume")
                inc :a
                mov abs_x("swell_volume"), :a
                cmp :a, imm(top)
                pop :a # leaves the flags as they are
                bcc "player_swells_climbs"
                label "player_swells_counted"
                mov abs_x("swell_counted_high"), :a
                label "player_swells_next"
                inc :x
                cmp :x, imm(voices)
                bne "player_swells_voice"
                ret

                # player_swell_hold, X a voice: the note struck at its loudness, holding
                # (DSPWrites.swell_strike): its volume registers from its part's loudness table, then
                # the envelope fixed at the top. X is kept.
                label "player_swell_hold"
                push :x
                mov :a, direct_x(PART_OF_VOICE)
                mov :y, :a
                mov :a, abs_y("player_part_places")
                mov :x, :a
                pop :a
                push :a
                mov :y, :a
                mov :a, abs_y("swell_volume")
                call "player_table_value"
                call "player_loudness_write"
                pop :x
                mov :a, :x
                xcn :a
                or_ :a, imm(dsp::GAIN)
                mov direct(Sound::DSP_ADDRESS), :a
                mov direct(Sound::DSP_DATA), imm(dsp::FIXED_TOP)
                mov :a, abs_x("swell_volume")
                bra "player_swell_logged"

                # player_swell_climb, X a voice: the note struck where it is, climbing on, and logged.
                # player_swell_struck writes it: the envelope put at its loudness, the volume registers
                # at the top, then the gain rising again. X is kept.
                label "player_swell_climb"
                call "player_swell_struck"
                mov :a, abs_x("swell_step") # logged with the swell's step above its loudness
                xcn :a
                or_ :a, abs_x("swell_volume")
                bra "player_swell_logged"
                label "player_swell_struck"
                mov :a, :x
                xcn :a
                or_ :a, imm(dsp::GAIN)
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, abs_x("swell_volume")
                mov :y, :a
                mov :a, abs_y("swell_gains")
                mov direct(Sound::DSP_DATA), :a
                mov :a, :x
                xcn :a
                mov direct(Sound::DSP_ADDRESS), :a # VOLUME_LEFT, then VOLUME_RIGHT
                if sided # the far speaker of a note that pans stays at nought
                  mov :a, abs_x("voice_sides")
                  mov direct(side), :a
                  mov :a, abs_x("swell_tops")
                  mov :y, :a
                  SoundProgram.emit_sided_volumes(self, "player_swell_struck_sides", side: side) { mov :a, :y }
                else
                  mov :a, abs_x("swell_tops")
                  mov direct(Sound::DSP_DATA), :a
                  inc direct(Sound::DSP_ADDRESS)
                  mov direct(Sound::DSP_DATA), :a
                end
                mov :a, :x
                xcn :a
                or_ :a, imm(dsp::GAIN)
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, abs_x("swell_rate")
                mov direct(Sound::DSP_DATA), :a
                ret
                label "player_swell_logged"
                mov direct(LOG_LEVEL), :a
                mov :a, :x
                mov :y, :a
                mov :a, imm(SWELLED)
                jmp "player_log" # it returns from there

                label "swell_tops" # each voice's volume while it swells (DSPWrites.swell_top)
                data_bytes((0...voices).map { |voice| dsp.swell_top(voice) })
                label "swell_ceiling"
                data_bytes(0)
                noughts = [0] * voices
                SWELL_FIELDS.each do |field|
                  label "swell_#{field}"
                  data_bytes(noughts)
                end
              end
            end

            # The one voice that slides: the first square's (CompactSongs, "Slides").
            SLIDE_VOICE = DSPWrites::CHANNEL_VOICES.fetch(1)

            # A note's slide, in a game whose notes slide (CompactSongs, "Slides"), its steps played a
            # frame at a time as the Advance's first square voice moves its pitch by itself:
            #
            # - player_slide_start, X a voice and ROW its note's row: on SLIDE_VOICE, the row's steps
            #   taken up from the slide table, or none where the row does not slide.
            # - player_slides, at the end of every wake, before the wobbles, or once for each frame due
            #   on it (#emit_voice_frames_due): the step the note is at written (its pitch registers,
            #   and its source where the slide changes its wave length; the voice's envelope silenced
            #   where it switches itself off), and the steps moved on. Nothing is logged: the
            #   interpreter logs nothing as a slide moves.
            #
            # Where the steps are is kept beside the code, its high byte nought for none.
            def emit_slides(spc, slides_at)
              compact = CompactSongs
              base = SLIDE_VOICE << 4
              spc.instance_eval do
                label "player_slide_start"
                cmp :x, imm(SLIDE_VOICE)
                bne "player_slide_start_done"
                mov direct(READ_AT), imm(slides_at & 0xFF)
                mov direct(READ_AT + 1), imm(slides_at >> 8)
                movw :ya, direct(ROW) # SLIDE_BYTES a row
                addw :ya, direct(ROW)
                addw :ya, direct(READ_AT)
                movw direct(READ_AT), :ya
                mov :y, imm(0)
                mov :a, direct_ind_y(READ_AT)
                mov abs("slide_low"), :a
                inc :y
                mov :a, direct_ind_y(READ_AT)
                mov abs("slide_high"), :a
                label "player_slide_start_done"
                ret

                label "player_slides"
                mov :a, abs("slide_high")
                beq "player_slides_done"
                mov direct(READ_AT + 1), :a
                mov :a, abs("slide_low")
                mov direct(READ_AT), :a
                mov :y, imm(1)
                mov :a, direct_ind_y(READ_AT)
                bmi "player_slides_marked"
                mov direct(BITS), :a
                and_ :a, imm(compact::SLIDE_SOURCE - 1)
                mov direct(Sound::DSP_ADDRESS), imm(base + DSPWrites::PITCH_HIGH)
                mov direct(Sound::DSP_DATA), :a
                dec :y
                mov :a, direct_ind_y(READ_AT)
                mov direct(Sound::DSP_ADDRESS), imm(base + DSPWrites::PITCH_LOW)
                mov direct(Sound::DSP_DATA), :a
                mov :a, direct(BITS)
                and_ :a, imm(compact::SLIDE_SOURCE)
                beq "player_slides_on"
                mov :y, imm(2)
                mov :a, direct_ind_y(READ_AT)
                mov direct(Sound::DSP_ADDRESS), imm(base + DSPWrites::SOURCE)
                mov direct(Sound::DSP_DATA), :a
                bra "player_slides_on"
                label "player_slides_marked"
                cmp :a, imm(compact::SLIDE_STILL)
                beq "player_slides_on"
                cmp :a, imm(compact::SLIDE_OFF)
                bne "player_slides_ended"
                mov direct(Sound::DSP_ADDRESS), imm(base + DSPWrites::ADSR1) # DSPWrites.slide_stop
                mov direct(Sound::DSP_DATA), imm(DSPWrites::ADSR_OFF)
                mov direct(Sound::DSP_ADDRESS), imm(base + DSPWrites::GAIN)
                mov direct(Sound::DSP_DATA), imm(0)
                label "player_slides_ended"
                mov :a, imm(0)
                mov abs("slide_high"), :a
                ret
                label "player_slides_on"
                mov :a, abs("slide_low")
                clrc
                adc :a, imm(compact::SLIDE_STEP_BYTES)
                mov abs("slide_low"), :a
                mov :a, abs("slide_high")
                adc :a, imm(0)
                mov abs("slide_high"), :a
                label "player_slides_done"
                ret

                label "slide_low"
                data_bytes(0)
                label "slide_high"
                data_bytes(0)
              end
            end

            # A square note's shapes, in a game whose notes step them (CompactSongs, "Wobbles"), as
            # Reference::Player#set_voice and #step_shapes keep them, a voice at a time:
            #
            # - player_shape_start, X a voice and ROW its note's row's place in the shape table: the
            #   voice stepping from the note's first frame where the row's shape steps, and still
            #   where it does not.
            # - player_shapes, at the end of every wake after the wobbles, the voices in order: each
            #   stepping voice not held still (as player_wobbles) counted a frame, and from its second
            #   frame on, where the frame's shape differs from the frame's before, its source written
            #   (DSPWrites.shape) and the shape logged (SHAPED).
            #
            # The state is kept in the program beside its code: whether each voice steps, whether its
            # note is past its first frame, its frame of four, and the source and shape's number of each
            # of the four frames, by the frame and then the voice.
            def emit_shapes(spc, shapes_at)
              voices = DSPWrites::CHANNEL_VOICES.size
              frames = VBlank::Audio::Duty::FRAMES
              spc.instance_eval do
                label "player_shape_start"
                mov direct(READ_AT), imm(shapes_at & 0xFF)
                mov direct(READ_AT + 1), imm(shapes_at >> 8)
                movw :ya, direct(ROW)
                addw :ya, direct(READ_AT)
                movw direct(READ_AT), :ya
                mov :y, imm(frames)
                mov :a, direct_ind_y(READ_AT)
                bmi "player_shape_steps"
                mov :a, imm(0)
                mov abs_x("shape_on"), :a
                ret
                label "player_shape_steps"
                mov :a, imm(1)
                mov abs_x("shape_on"), :a
                mov :a, imm(0)
                mov abs_x("shape_started"), :a
                mov abs_x("shape_frame"), :a
                mov direct(BITS), :x # the voice, and its place among each frame's
                frames.times do |frame|
                  { "shape_sources" => frame, "shape_numbers" => frames + frame }.each do |field, at|
                    mov :y, imm(at)
                    mov :a, direct_ind_y(READ_AT)
                    and_ :a, imm(0xFF ^ CompactSongs::SHAPE_STEPS) if field == "shape_numbers"
                    push :a
                    mov :a, direct(BITS)
                    clrc
                    adc :a, imm(frame * voices)
                    mov :y, :a
                    pop :a
                    mov abs_y(field), :a
                  end
                end
                ret

                label "player_shapes"
                mov :x, imm(0)
                label "player_shapes_voice"
                mov :a, abs_x("shape_on")
                beq "player_shapes_next"
                mov :a, direct(HELD)
                beq "player_shapes_moves"
                # An effect's voice moves under a held tune.
                mov :a, abs_x("player_voice_bits")
                and_ :a, direct(EFFECT_VOICES)
                bne "player_shapes_moves"
                bra "player_shapes_next"
                label "player_shapes_moves"
                mov :a, abs_x("shape_frame") # Y this frame's place, BITS the frame before's
                asl :a
                asl :a
                mov direct(BITS), :a
                mov :a, :x
                or_ :a, direct(BITS)
                mov :y, :a
                mov :a, direct(BITS)
                clrc
                adc :a, imm((frames - 1) * voices) # the frame before, round the four
                and_ :a, imm((frames * voices) - 1)
                mov direct(BITS), :a
                mov :a, :x
                or_ :a, direct(BITS)
                mov direct(BITS), :a
                mov :a, abs_x("shape_started")
                beq "player_shapes_counted"
                mov :a, abs_y("shape_numbers")
                push :y
                mov :y, direct(BITS)
                cmp :a, abs_y("shape_numbers")
                pop :y
                beq "player_shapes_counted"
                mov direct(LOG_LEVEL), :a
                mov :a, :x # its source
                xcn :a
                or_ :a, imm(DSPWrites::SOURCE)
                mov direct(Sound::DSP_ADDRESS), :a
                mov :a, abs_y("shape_sources")
                mov direct(Sound::DSP_DATA), :a
                mov :a, :x
                mov :y, :a
                mov :a, imm(SHAPED)
                call "player_log"
                label "player_shapes_counted"
                mov :a, imm(1)
                mov abs_x("shape_started"), :a
                mov :a, abs_x("shape_frame")
                inc :a
                and_ :a, imm(frames - 1)
                mov abs_x("shape_frame"), :a
                label "player_shapes_next"
                inc :x
                cmp :x, imm(voices)
                bne "player_shapes_voice"
                ret

                noughts = [0] * voices
                %w[on started frame].each do |field|
                  label "shape_#{field}"
                  data_bytes(noughts)
                end
                %w[sources numbers].each do |field|
                  label "shape_#{field}"
                  data_bytes(noughts * frames)
                end
              end
            end

            # Where the log's first entry goes, as the program starts (player_log), and no wake late yet
            # (WAKES_LATE); with +ends+, no song ended (SONG_ENDED).
            def emit_log_start(spc, ends: false)
              spc.mov(spc.direct(LOG_PLACE), spc.imm(LOG_AT & 0xFF))
              spc.mov(spc.direct(LOG_PLACE + 1), spc.imm(LOG_AT >> 8))
              spc.mov(spc.direct(WAKES_LATE), spc.imm(0))
              spc.mov(spc.direct(WAKES_LATE + 1), spc.imm(0))
              spc.mov(spc.direct(SONG_ENDED), spc.imm(0)) if ends
            end

            # player_log: an entry into the ring, A what and Y its row, LOG_LEVEL its level. X is kept.
            # LOG_PLACE is where the next entry goes (emit_log_start), moved on an entry at a time.
            # The ring's bytes are a whole number of pages, so its end and its start share a low byte,
            # and that low byte comes round only there: an entry's place is LOG_AT and six times a
            # count, and six times a count is a whole number of pages only every LOG_ENTRIES entries.
            def emit_log_routine(spc)
              raise ArgumentError, "the log's ring is not whole pages" unless ((LOG_ENTRIES * ENTRY_BYTES) % 0x100).zero?

              spc.instance_eval do
                label "player_log"
                mov direct(LOG_ROW), :y
                mov :y, imm(2)
                mov direct_ind_y(LOG_PLACE), :a # what, where the entry keeps it: A is not set aside and read back
                inc :y
                mov :a, direct(LOG_ROW)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(LOG_LEVEL)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(LOG_WHO)
                mov direct_ind_y(LOG_PLACE), :a
                mov :y, imm(0)
                mov :a, direct(WAKES)
                mov direct_ind_y(LOG_PLACE), :a
                inc :y
                mov :a, direct(WAKES + 1)
                mov direct_ind_y(LOG_PLACE), :a
                SoundProgram.emit_log_moved(self, "player_log")
                ret
              end
            end

            # The entry just written at LOG_PLACE counted, and the next one's place, in the SPC700
            # assembler +spc+, its labels named from +named+. A is lost.
            def emit_log_moved(spc, named)
              spc.instance_eval do
                mov :a, direct(LOG_PLACE)
                clrc
                adc :a, imm(ENTRY_BYTES)
                mov direct(LOG_PLACE), :a
                bcc "#{named}_paged"
                inc direct(LOG_PLACE + 1)
                label "#{named}_paged"
                cmp :a, imm(LOG_AT & 0xFF)
                bne "#{named}_placed"
                mov direct(LOG_PLACE + 1), imm(LOG_AT >> 8)
                label "#{named}_placed"
                incw direct(LOGGED)
              end
            end
          end
        end
      end
    end
  end
end
