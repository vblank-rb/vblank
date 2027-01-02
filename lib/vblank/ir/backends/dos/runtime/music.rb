# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class DOS
        module Runtime
          # The songs, played on the AdLib a frame at a time from the table the build wrote (DOS::Music, a
          # SongTable). The player does no sums about a note: the table holds, for each note, the groups
          # of commands to run when its frame comes (a write to a register of the chip, or an entry for the
          # program's sound log), and the player walks each part's notes and runs those. So a note is played
          # exactly as the build plays a beep, and the log and the card agree with the interpreter's.
          #
          # The table is in the art segment, which ES points at for the length of a frame. A place in it is
          # counted from the table's start, so the player adds where the table is (+table_at+) to every one.
          #
          # ### What the player keeps
          #
          # Each is a word of the data segment. WANTED is the song the game last named (nought for none),
          # and PLAYING the one the player is on. STOPS counts every stop the game asked for and STOPS_SEEN
          # those the player has taken up, so a stop and a play in one frame still start the song over.
          # ENDED is the song that played to its end, which stays quiet for as long as it is still named.
          # SONG is where the playing song's record is, FRAME how far into it the player is, and AGAIN is 1
          # once it has come round, when each part reads its notes for the passes after the first. CURSORS is
          # where each part is in its notes. HELD is 1 while the game holds the song where it is: its frame
          # does not move and no note of it starts (Reference::Player#hold).
          module Music
            WORDS = ["rt music wanted", "rt music playing", "rt music stops", "rt music stops seen", "rt music ended",
                     "rt music song", "rt music frame", "rt music again", "rt music part", "rt music note", "rt music held"].freeze
            WANTED, PLAYING, STOPS, STOPS_SEEN, ENDED, SONG, FRAME, AGAIN, PART, NOTE, HELD = WORDS
            CURSORS = "rt music cursors"
            PARTS = DOS::Music::PARTS

            # What a game that sets its music volume keeps more (IR::Tunes::LEVEL is the game's own variable, 0 to
            # FULL_LEVEL). LEVEL_SEEN is the level the notes sounding were last set at, kept as the level with
            # FULL_LEVEL's bits flipped so that nought, how memory starts, is the full level a game starts at.
            # SOUNDING_END is how many voices hold a note for a new level to reach, SOUNDING_ORDER those voices
            # (by channel) in the order they first took one, as the interpreter's Hash keeps them
            # (Reference::Player#record_note_volume), SOUNDING_VOLUMES each channel's written volume plus one
            # (nought for no note held) and SOUNDING_ENTRIES the part that plays it.
            LEVEL_SEEN = "rt music level seen"
            SOUNDING_END = "rt music sounding end"
            SOUNDING_WALK = "rt music sounding walk"
            SOUNDING_VOLUMES = "rt music sounding volumes"
            SOUNDING_ENTRIES = "rt music sounding entries"
            SOUNDING_ORDER = "rt music sounding order"
            LEVEL_WORDS = [LEVEL_SEEN, SOUNDING_END, SOUNDING_WALK].freeze
            SOUNDING_CHANNELS = 5

            # What a note can do while it holds, which the player moves on a frame at a time, kept for each channel
            # a word apiece (CHANNEL_SLOTS channels from nought). A wobble (vibrato) is its record's place in the art
            # segment (nought for a voice holding still), the frames it still waits, the frames its swing has
            # left and whether the swing is the one above the note's pitch: where a swing was is left behind
            # when the voice stops, for a vibrato that carries on (IR::Tunes::Wobble.starting).
            WOBBLE_RECORD = "rt music wobble record"
            WOBBLE_WAIT = "rt music wobble wait"
            WOBBLE_LEFT = "rt music wobble left"
            WOBBLE_RISING = "rt music wobble rising"
            WOBBLE_WORDS = [WOBBLE_RECORD, WOBBLE_WAIT, WOBBLE_LEFT, WOBBLE_RISING].freeze
            CHANGES_WALK = "rt music changes walk" # The channel being moved on
            # What a game's songs do to a note as it holds (Runtime::Music::Changes).
            #
            # A slide is the cursor into its record, the groups of writes for each frame of the note, an art segment place
            # (nought for no note sliding): only the first square voice slides, a note at a time.
            SLIDE_CURSOR = "rt music slide cursor"
            #
            # A note that steps its shapes keeps, for its voice, the record of its four frames' groups and the frame it
            # is on, counted 0 to 7 and then 4 to 7 again, so that nought is the note's first frame alone, whose shape is
            # the note's own. A shape writes nothing on an FM voice, which has no width of pulse, but the log says it.
            SHAPE_RECORD = "rt music shape record"
            SHAPE_FRAME = "rt music shape frame"
            SHAPE_FRAMES_MASK = VBlank::Audio::Duty::FRAMES - 1
            #
            # A swell is counted here a frame at a time as IR::Tunes::Swell does, for each voice: the record of the note
            # (its step and the writes of each loudness it climbs to), its loudness, how much is counted toward the next
            # step, whether it is still climbing, and whether it is free of the music volume (an effect's note, or a game
            # that follows none), which holds a climbing song note at the loudest the volume lets a note be.
            SWELL_RECORD = "rt music swell record"
            SWELL_VOLUME = "rt music swell volume"
            SWELL_COUNTED = "rt music swell counted"
            SWELL_RISING = "rt music swell rising"
            SWELL_FREE = "rt music swell free"
            SWELL_WORDS = [SWELL_RECORD, SWELL_VOLUME, SWELL_COUNTED, SWELL_RISING, SWELL_FREE].freeze
            SWELL_CEILING = "rt music swell ceiling" # The loudest the music volume lets a note be, this frame
            SWELL_SONG = "rt music swell song" # 1 while a song's note is taken up, 0 for an effect's
            SWELL_WAS = "rt music swell was" # The loudness a voice had before it climbed
            Changes = Data.define(:wobbles, :slides, :shapes, :swells) do
              def any? = wobbles || slides || shapes || swells
            end
            NO_CHANGES = Changes.new(wobbles: false, slides: false, shapes: false, swells: false)

            # ### The sound driver's timer
            #
            # A game whose driver names a timer (`sound_driver interrupts_per_second:`) has its
            # songs and effects wake on it, each wake at its own moment (IR::SoundTimeline), not
            # once a frame. The player counts that clock in whole units (Timer): +wake_units+ apart,
            # the next one NEXT_WAKE units past the frame being played (it starts at +first_units+,
            # and a frame is +frame_units+ long). Each wake is played from the timer's interrupt at
            # its moment (rt_music_timer_wake), as PC games played their music from IRQ 0, and each
            # is one run of rt_music_frame: the song's count and the effects' each add a step
            # (65536ths of a tick, +song_steps+ by song number from 1 and
            # +effect_step+), and one that comes round is a tick (Reference::Player#timer_wake).
            #
            # What the game asks for (a song, a stop, a sound effect) is picked up by the first wake
            # after the pass that asked ends, as the interpreter has it (Reference::SoundProgram),
            # so a request is kept in a queue as it is asked, and played into the player where the
            # pass's wait ends (rt_music_pass_close), after the wakes of its last frame. QUEUE holds
            # QUEUE_MOST of them, a kind and the two registers each; one more in a pass stops the
            # game, saying so (CartridgeFaults::SOUND_QUEUE_FULL).
            #
            # A song asked `now: true` plays where it is asked, and first hears everything the pass
            # asked before it (rt_sound_deliver), as Reference::SoundProgram#play_here has it.
            #
            # The music volume the pass leaves is heard from the first wake after the pass, as the interpreter
            # stamps it with the pass's end: LEVEL_HEARD is copied from the game's level as the queue is played.
            # A song that changes its tempo steps by the stretch its WALKED frame is in.
            Timer = Data.define(:wake_units, :frame_units, :first_units, :effect_step, :song_steps,
                                :effects_at_once, :own_sounds) do
              # Can a wake make more than one tick due? Only a tempo faster than the wakes can, and
              # a game with none keeps the one walk a wake and pays nothing for a loop over the
              # ticks.
              def multiple_ticks_per_wake?
                effect_step > IR::Tunes::CLOCK_MODULUS ||
                  song_steps.any? { |stretches| stretches.any? { |_, step| step > IR::Tunes::CLOCK_MODULUS } }
              end
            end
            SONG_COUNT = "rt music song count"
            SONG_TICK = "rt music song tick"
            NEXT_WAKE = "rt music next wake"
            WAKES_COUNTED = "rt music wakes counted"
            QUEUE_COUNT = "rt music queue count"
            QUEUE_AT = "rt music queue at"
            QUEUE = "rt music queue"
            WALKED = "rt music walked" # The frame of the song the last wake walked (Reference::Player#song_step)
            LEVEL_HEARD = "rt music level heard" # The music volume the wakes hear, as LEVEL_SEEN keeps it
            TICK_POS = "rt music tick position" # Units past the frame's start the timer interrupts have reached
            MARK_COUNT = "rt music mark count" # The timer's counter where the retrace was last seen, as COUNTER_NOW gives it
            WAKES_LIVE = "rt music wakes live" # 1 while the timer's interrupt plays wakes: armed, not held, not off, game running
            TICK_COUNT = "rt music tick count" # The timer interrupts of this frame so far, 0 to 8
            FRAMES_DONE = "rt music frames done" # Frames the interrupts have played whole since a pass last ended
            WAKES_HELD = "rt music wakes held" # Nonzero while the wakes wait, for a reader to take a pass
            RETRACE_PHASE = "rt music retrace phase" # Counts the timer chip had counted since its last interrupt as the pass's wait ended
            WAKES_OFF = "rt music wakes off" # Nonzero once no later pass plays a wake (the last pass compared)
            LOGGED_CLOSED = "rt music logged closed" # How many sounds the log held as the last pass ended
            SLOTS = "rt music pass slots" # For each of the last passes: its number, the log's length and the song, as it ended
            SLOT_BYTES = 12
            SLOT_LOGGED = 4
            SLOT_PLAYING = 8
            TIMER_WORDS = [SONG_COUNT, SONG_TICK, NEXT_WAKE, WAKES_COUNTED, QUEUE_COUNT, QUEUE_AT, WALKED, LEVEL_HEARD,
                           TICK_POS, WAKES_LIVE, MARK_COUNT, TICK_COUNT, FRAMES_DONE, WAKES_HELD, WAKES_OFF, LOGGED_CLOSED, RETRACE_PHASE].freeze
            # The words of a timer's player a reader of a running program asks for (Runtime.places).
            TIMER_PLACES = [SLOTS, LOGGED_CLOSED, WAKES_LIVE, WAKES_HELD, FRAMES_DONE, QUEUE_COUNT, QUEUE].freeze
            QUEUE_MOST = 32
            QUEUE_ENTRY_BYTES = 16
            QUEUE_PLAY = 1
            QUEUE_STOP = 2
            QUEUE_HOLD = 3
            QUEUE_RELEASE = 4
            QUEUE_PLAY_FROM_LIST = 5
            QUEUE_PLAY_EFFECT = 6
            QUEUE_OWN_SOUND = 7

            def self.reserve(memory, effects: 0, level: false, changes: NO_CHANGES, timer: nil)
              if timer
                TIMER_WORDS.each { |name| memory.reserve(name, 4) }
                memory.reserve(QUEUE, QUEUE_MOST * QUEUE_ENTRY_BYTES)
                memory.reserve(SLOTS, Frame::STEPS_KEPT * SLOT_BYTES)
              end
              if changes.any?
                memory.reserve(CHANGES_WALK, 4)
                WOBBLE_WORDS.each { |name| memory.reserve(name, SOUNDING_CHANNELS * 4) } if changes.wobbles
                memory.reserve(SLIDE_CURSOR, 4) if changes.slides
                [SHAPE_RECORD, SHAPE_FRAME].each { |name| memory.reserve(name, SOUNDING_CHANNELS * 4) } if changes.shapes
                if changes.swells
                  SWELL_WORDS.each { |name| memory.reserve(name, SOUNDING_CHANNELS * 4) }
                  [SWELL_CEILING, SWELL_SONG, SWELL_WAS].each { |name| memory.reserve(name, 4) }
                end
              end
              WORDS.each { |name| memory.reserve(name, 4) }
              memory.reserve(CURSORS, PARTS * 4)
              if level
                LEVEL_WORDS.each { |name| memory.reserve(name, 4) }
                [SOUNDING_VOLUMES, SOUNDING_ENTRIES, SOUNDING_ORDER].each { |name| memory.reserve(name, SOUNDING_CHANNELS * 4) }
              end
              Effects.reserve(memory, effects, capped: !timer&.effects_at_once.nil?) if effects.positive?
            end

            # Where the table's own words are, read from the table at +table_at+ in the art segment.
            def self.emit(asm, memory, table_at:, apart_notes: nil, effects: false, timer: nil, level: false, changes: NO_CHANGES)
              at = ->(name, disp = 0) { X86.mem(nil, memory[name] + disp, size: 32) }
              word = ->(name) { X86.mem(nil, memory[name], size: 16) }
              table = ->(base, disp) { X86.mem(base, disp, seg: :es, size: 16) }
              Effects.emit(asm, memory, table_at: table_at, timer: timer, level: level) if effects
              emit_requests(asm, at, timer)
              emit_list_request(asm, at, table_at, timer)
              emit_queue(asm, memory, at, level, effects, timer.own_sounds) if timer
              timer ? emit_timer_wake_and_close(asm, memory, at, timer) : emit_pass_end(asm, at)
              emit_frame(asm, at, effects, timer, changes, level)
              emit_song_step(asm, at, timer) if timer
              emit_switch(asm, at, table, table_at, timer)
              emit_quiet(asm, memory, at, word, table, table_at, effects)
              emit_song_frame(asm, memory, at, word: word, table: table, table_at: table_at, effects: effects, timer: timer, apart_notes: apart_notes)
              emit_group(asm, table, memory.reserved?(Samples::VOICE_TABLE))
              emit_level(asm, memory, at, table, table_at, timer) if level
              emit_changes(asm, memory, at, table, table_at, effects, changes, level) if changes.any?
            end

            # rt_music_play: EAX = the song's number from 1, named. rt_music_stop: no song named, and a stop
            # counted. rt_music_play_now: the same as rt_music_play, and the song's first frame played here
            # (`now: true`), the way the interpreter takes it up (Reference::Player#start_song_here).
            # Both routines keep every register.
            def self.emit_requests(asm, at, timer = nil)
              emit_request_entry(asm, "rt_music_play", QUEUE_PLAY, timer)
              asm.mov(at.call(WANTED), :eax)
              asm.ret
              emit_request_entry(asm, "rt_music_stop", QUEUE_STOP, timer)
              asm.mov(at.call(WANTED), 0)
              asm.inc(at.call(STOPS))
              asm.ret
              emit_request_entry(asm, "rt_music_hold", QUEUE_HOLD, timer)
              asm.mov(at.call(HELD), 1)
              asm.ret
              emit_request_entry(asm, "rt_music_release", QUEUE_RELEASE, timer)
              asm.mov(at.call(HELD), 0)
              asm.ret
              emit_entry_with_interrupts_off(asm, "rt_music_play_now", timer)
              asm.call("rt_sound_deliver") if timer
              asm.mov(at.call(WANTED), :eax)
              asm.label("rt_music_start_here")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.push(:esi)
              asm.push(:edi)
              asm.push(:es)
              asm.mov_segment(:ax, :art)
              asm.mov(:es, :ax)
              asm.call("rt_music_switch")
              asm.test(:eax, :eax)
              asm.je("rt_music_play_now_done")
              asm.cmp(at.call(PLAYING), 0)
              asm.je("rt_music_play_now_done")
              asm.call("rt_music_song_frame")
              asm.label("rt_music_play_now_done")
              asm.pop(:es)
              asm.pop(:edi)
              asm.pop(:esi)
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.ret
            end

            # The routine a game calls for a request: on a driver's timer it keeps the request in the queue
            # (rt_sound_enqueue) and the routine that plays it into the player is the same name and _apply; without
            # one, the routine is that one.
            def self.emit_request_entry(asm, name, kind, timer)
              return asm.label(name) unless timer

              asm.label(name)
              asm.push(:edx)
              asm.mov(:edx, kind)
              asm.jmp("rt_sound_enqueue")
              asm.label("#{name}_apply")
            end

            # rt_music_play_from_list: EAX = the place in song list ECX, named from the next frame; a place outside
            # the list leaves the music as it is. rt_music_play_from_list_now: the same, and here. A place below
            # nought is past the end of any list, so one test guards both ends.
            def self.emit_list_request(asm, at, table_at, timer = nil)
              emit_request_entry(asm, "rt_music_play_from_list", QUEUE_PLAY_FROM_LIST, timer)
              asm.call("rt_music_name_from_list")
              asm.ret
              emit_entry_with_interrupts_off(asm, "rt_music_play_from_list_now", timer)
              asm.call("rt_sound_deliver") if timer
              asm.call("rt_music_name_from_list")
              asm.test(:eax, :eax)
              asm.jne("rt_music_start_here")
              asm.ret
              asm.label("rt_music_name_from_list")
              asm.push(:ebx)
              asm.push(:edx)
              asm.push(:esi)
              asm.push(:edi)
              asm.push(:es)
              asm.mov_segment(:bx, :art)
              asm.mov(:es, :bx)
              asm.mov(:si, X86.mem(nil, table_at + SongTable::LISTS_AT, seg: :es, size: 16))
              asm.add(:si, table_at)
              asm.add(:cx, :cx)
              asm.add(:si, :cx)
              asm.mov(:si, X86.mem(:si, 0, seg: :es, size: 16))
              asm.add(:si, table_at)
              asm.movzx(:edx, X86.mem(:si, 0, seg: :es, size: 16))
              asm.cmp(:eax, :edx)
              asm.jae("rt_music_name_from_list_outside")
              asm.add(:ax, :ax)
              asm.mov(:bx, :ax)
              asm.movzx(:eax, X86.mem(:bx, 2, index: :si, seg: :es, size: 16))
              asm.mov(at.call(WANTED), :eax)
              asm.mov(:eax, 1)
              asm.jmp("rt_music_name_from_list_done")
              asm.label("rt_music_name_from_list_outside")
              asm.xor(:eax, :eax)
              asm.label("rt_music_name_from_list_done")
              asm.pop(:es)
              asm.pop(:edi)
              asm.pop(:esi)
              asm.pop(:edx)
              asm.pop(:ebx)
              asm.ret
            end

            # rt_music_pass_end: the songs take a step for each frame the pass that is ending takes: the frames
            # gone by since the last wait ended, and the one the wait is for. A reader of the running program is
            # told the pass has ended while the wait goes on, so the steps are made before it, where the
            # interpreter makes them (Reference#advance_frame, as the pass ends). Changes nothing.
            #
            # A game on a driver's timer has no pass end of this kind: its wakes come from the
            # timer's interrupt (emit_timer_wake_and_close).
            def self.emit_pass_end(asm, at)
              asm.label("rt_music_pass_end")
              asm.push(:ecx)
              asm.mov(:ecx, at.call(Frame::FRAMES_TAKEN))
              asm.label("rt_music_pass_end_frame")
              asm.call("rt_music_frame")
              asm.dec(:ecx)
              asm.jne("rt_music_pass_end_frame")
              asm.pop(:ecx)
              asm.ret
            end

            # A routine a game calls to start a song here (rt_music_play_now,
            # rt_music_play_from_list_now): on a driver's timer it runs with the timer's interrupt
            # held off, since it changes what a wake reads. The routine's own code follows the label
            # +name+ plus _inside, which the entry calls.
            def self.emit_entry_with_interrupts_off(asm, name, timer)
              return asm.label(name) unless timer

              asm.label(name)
              asm.pushf
              asm.cli
              asm.call("#{name}_inside")
              asm.popf
              asm.ret
              asm.label("#{name}_inside")
            end

            # ### Wakes from the timer's interrupt
            #
            # The PC's timer chip (the 8253/8254, counter 0, IRQ 0: OSDev "Programmable Interval
            # Timer") already interrupts TICKS_A_FRAME times a frame for the runtime's frame count
            # (Runtime#emit_timer). A game on a driver's timer plays its wakes from that interrupt,
            # so a wake falls within a tick of its moment and a pass that takes many frames still
            # plays the song on.
            #
            # rt_music_timer_wake, called by the interrupt with DS the data segment and interrupts
            # off, moves the clock one tick on (TICK_POS, in units, with the part of a unit an
            # eighth of the frame leaves over) and plays each wake whose moment is
            # before it. The frame's eighth tick ends the frame: the clock goes back to its start
            # and NEXT_WAKE is counted from there. It plays nothing before the first pass has ended
            # (WAKES_COUNTED), while a reader holds a pass (WAKES_HELD), once the last pass compared
            # has ended (WAKES_OFF) or after the game has stopped.
            #
            # rt_music_pass_close runs where a pass's wait ends, at the retrace. The retrace, not
            # the timer, says how many frames the pass took (Frame::FRAMES_TAKEN), so the wakes of
            # any frame the interrupts did not play (the first frame; a frame whose ticks were lost
            # with interrupts off) are played here, late, and the clock starts the new frame from
            # the retrace. Then what the pass asked for is played into the player
            # (rt_sound_deliver), and the count of sounds logged and the song playing are kept for
            # the pass (SLOTS), which is what a reader sees of it: wakes go on from the interrupt
            # while it reads.
            def self.emit_timer_wake_and_close(asm, memory, at, timer)
              emit_retrace_mark(asm, memory, at)
              emit_timer_wake(asm, at, timer)
              emit_pass_close(asm, memory, at, timer)
            end

            # The interrupt's own work is kept short, since it comes eight times a frame whether a
            # wake is due or not: one flag (WAKES_LIVE) says whether to play at all, and a tick with
            # no wake due moves the clock and returns. A tick is a whole number of units (a frame's
            # eighth, less the part of a unit left over), which the frame's last tick makes up by
            # setting the clock to the frame's own length.
            def self.emit_timer_wake(asm, at, timer)
              tick = timer.frame_units / TICKS_A_FRAME
              asm.label("rt_music_timer_wake")
              asm.cmp(at.call(WAKES_LIVE), 0)
              asm.jne("rt_music_timer_wake_live")
              asm.cmp(at.call(WAKES_HELD), 0)
              asm.je("rt_music_timer_wake_none")
              emit_held_tick(asm, at, timer)
              asm.label("rt_music_timer_wake_live")
              asm.push(:eax)
              asm.push(:edx)
              asm.mov(:edx, at.call(TICK_COUNT))
              asm.inc(:edx)
              asm.mov(at.call(TICK_COUNT), :edx)
              asm.mov(:eax, at.call(TICK_POS))
              asm.add(:eax, tick)
              asm.mov(at.call(TICK_POS), :eax)
              asm.cmp(at.call(NEXT_WAKE), :eax)
              asm.jl("rt_music_timer_wake_plays")
              asm.cmp(:edx, TICKS_A_FRAME)
              asm.jne("rt_music_timer_wake_quiet")
              asm.label("rt_music_timer_wake_plays")
              asm.push(:ecx)
              asm.cld
              asm.label("rt_music_timer_wake_next")
              asm.mov(:ecx, at.call(NEXT_WAKE))
              asm.cmp(:ecx, :eax)
              asm.jge("rt_music_timer_wake_played")
              asm.add(:ecx, timer.wake_units)
              asm.mov(at.call(NEXT_WAKE), :ecx)
              asm.label("rt_music_timer_wake_frame") # a wake of the interrupt's begins (DOS::SoundClock)
              asm.call("rt_music_frame")
              asm.label("rt_music_timer_wake_framed") # ...and has played
              asm.jmp("rt_music_timer_wake_next")
              asm.label("rt_music_timer_wake_played")
              asm.cmp(at.call(TICK_COUNT), TICKS_A_FRAME)
              asm.jne("rt_music_timer_wake_popped")
              asm.sub(:ecx, timer.frame_units)
              asm.mov(at.call(NEXT_WAKE), :ecx)
              asm.sub(at.call(TICK_POS), timer.frame_units)
              asm.mov(at.call(TICK_COUNT), 0)
              asm.inc(at.call(FRAMES_DONE))
              asm.label("rt_music_timer_wake_popped")
              asm.pop(:ecx)
              asm.label("rt_music_timer_wake_quiet")
              asm.pop(:edx)
              asm.pop(:eax)
              asm.label("rt_music_timer_wake_none")
              asm.ret
            end

            # A tick that finds the wakes held for a reader plays none, and still counts: the clock
            # moves a tick on and a frame's eighth tick rolls it to the next frame, as a tick that
            # plays does. The wakes it owes (NEXT_WAKE behind TICK_POS) are played by the first tick
            # after the hold, on the clock's own count, so a hold puts no later wake behind. Returns
            # from the interrupt's routine, and changes no register.
            def self.emit_held_tick(asm, at, timer)
              asm.push(:eax)
              asm.push(:edx)
              asm.mov(:edx, at.call(TICK_COUNT))
              asm.inc(:edx)
              asm.mov(at.call(TICK_COUNT), :edx)
              asm.mov(:eax, at.call(TICK_POS))
              asm.add(:eax, timer.frame_units / TICKS_A_FRAME)
              asm.mov(at.call(TICK_POS), :eax)
              asm.cmp(:edx, TICKS_A_FRAME)
              asm.jne("rt_music_timer_wake_held_counted")
              asm.sub(at.call(TICK_POS), timer.frame_units)
              asm.sub(at.call(NEXT_WAKE), timer.frame_units)
              asm.mov(at.call(TICK_COUNT), 0)
              asm.inc(at.call(FRAMES_DONE))
              asm.label("rt_music_timer_wake_held_counted")
              asm.pop(:edx)
              asm.pop(:eax)
              asm.ret
            end

            # The timer interrupts are not locked to the retrace: the next one comes some part of a
            # period after it. The clock is set to where the retrace falls among them, so that an
            # interrupt reads the time it really is, and a wake is never played before its moment.
            # The counter, which counts down once a period (Runtime#emit_timer_start), says how long
            # ago the last interrupt came; one raised and not yet served, with interrupts off here,
            # comes at the retrace itself. The clock is that part of a tick before the first
            # interrupt's, so it is negative.
            #
            # ### Interrupts served between the read and the close
            #
            # Interrupts are let in between the read and the close, so ticks can be served there:
            # one raised and waiting at the read, or one raised just after it. TICK_POS is the
            # clock as the last tick served left it, so the clock is set from the last one served
            # by now: the last one counted at the read (RETRACE_PHASE before it), and a period on
            # for each served since (TIMER_TICKS less TICKS_MARK). Those that came after the read
            # are this frame's first ticks (TICK_COUNT), and one raised before it, waiting, was
            # the frame before's.
            def self.emit_clock_set_to_retrace(asm, at, memory, timer)
              period = Runtime.timer_count(memory.screen)
              asm.label("rt_music_clock_set") # the clock is set from the counter read at the retrace (DOS::SoundClock)
              asm.push(:edx)
              asm.mov(:ecx, at.call(Frame::TIMER_TICKS))
              asm.sub(:ecx, at.call(Frame::TICKS_MARK))
              asm.mov(:eax, :ecx)
              asm.mov(:edx, period)
              asm.imul(:eax, :edx)
              asm.mov(:edx, at.call(RETRACE_PHASE))
              asm.cmp(:edx, period)
              asm.jl("rt_music_clock_set_counted")
              asm.dec(:ecx) # the first served since was raised before the read
              asm.label("rt_music_clock_set_counted")
              asm.mov(at.call(TICK_COUNT), :ecx)
              asm.sub(:edx, :eax)
              asm.mov(:eax, :edx)
              asm.mov(:edx, timer.frame_units / TICKS_A_FRAME)
              asm.imul_wide(:edx)
              asm.mov(:ecx, period)
              asm.idiv(:ecx)
              asm.neg(:eax)
              asm.mov(at.call(TICK_POS), :eax)
              asm.pop(:edx)
            end

            # EAX = the timer's counter now, counted from the number it counts down from
            # (Runtime#emit_timer_start), less a whole period when an interrupt has been raised and
            # not served, so that the interrupts counted so far and this say the time. Interrupts
            # must be off, and ECX is changed. The counter is latched, read as two bytes, and the
            # interrupt controller asked what it holds raised (OCW3, the port's next read).
            #
            # ### Which count a raised interrupt belongs to
            #
            # As a rate generator the chip counts down to 1, drops its output for that last count,
            # and then loads the period again (the OSDev wiki's "Programmable Interval Timer"
            # page, mode 2; the Intel 8254 datasheet). So the interrupt and the reload are close
            # together but not at one moment, and DOSBox shows IRQ 0 raised a few counts before the
            # counter reloads. The raised flag alone cannot say whether the count read is from
            # before that reload or after it; the count can. A count in the lower half of the
            # period is the end of the period the raised interrupt closes: the interrupt is still
            # to come and nothing is taken off. A count in the upper half has reloaded since the
            # interrupt that is raised, and that interrupt is not counted yet, so a period is
            # taken off.
            def self.emit_counter_now(asm, period, latched: nil)
              h = Console::DOSHardware
              asm.mov(:al, 0)
              asm.label(latched) if latched
              asm.out_byte(h::PIT_COMMAND)
              asm.in_byte(h::PIT_COUNTER_0)
              asm.mov(:cl, :al)
              asm.in_byte(h::PIT_COUNTER_0)
              asm.mov(:ah, :al)
              asm.mov(:al, :cl)
              asm.movzx(:eax, :ax)
              asm.push(:eax)
              asm.mov(:al, h::PIC_READ_RAISED)
              asm.out_byte(h::INTERRUPT_CONTROLLER)
              asm.in_byte(h::INTERRUPT_CONTROLLER)
              asm.test(:al, 1)
              asm.pop(:eax)
              served = "rt_music_counter_served_#{asm.here}"
              asm.je(served)
              asm.cmp(:eax, period / 2)
              asm.jbe(served) # the raised interrupt closes this period, and is still to come
              asm.sub(:eax, period)
              asm.label(served)
            end

            # rt_music_mark_retrace: where a retrace has been seen, for the frames the pass after it
            # takes. The interrupts are not locked to the retrace, so the whole interrupts counted
            # since (Frame::TICKS_MARK) are not the frames gone by: the eighth comes a part of a
            # tick before the next retrace, and a pass that reached its wait after it would count
            # two frames for one. So the counter is kept as well (MARK_COUNT), and the frames are
            # the clocks gone by since.
            def self.emit_retrace_mark(asm, memory, at)
              asm.label("rt_music_mark_retrace") # the read path begins (DOS::SoundClock)
              asm.pushf
              asm.cli
              asm.push(:eax)
              asm.push(:ecx)
              period = Runtime.timer_count(memory.screen)
              # The moment the counter is read is a label of its own (DOS::SoundClock).
              emit_counter_now(asm, period, latched: "rt_music_retrace_latched")
              emit_frames_from_retraces(asm, at, period)
              asm.mov(at.call(MARK_COUNT), :eax)
              # How long before the read the last interrupt counted so far came, in counts: a period
              # or more where one raised since is not yet served (the count at or below nought).
              # The pass's close sets the clock from it and from the interrupts served after the
              # read (#emit_clock_set_to_retrace).
              asm.mov(:ecx, period)
              asm.sub(:ecx, :eax)
              asm.mov(at.call(RETRACE_PHASE), :ecx)
              asm.mov(:eax, at.call(Frame::TIMER_TICKS))
              asm.mov(at.call(Frame::TICKS_MARK), :eax)
              asm.pop(:ecx)
              asm.pop(:eax)
              asm.popf
              asm.ret
            end

            # The frames a pass took are counted as its wait begins (Runtime.emit_pass_frame_count),
            # and the wait then runs on to the next retrace. A retrace the wait never saw (the
            # processor away for a stretch that held it, as DOSBox is for about a millisecond now
            # and then) makes the pass a frame longer than counted, so the wakes of that frame would
            # be played a pass late. Here the retrace is seen and the counter is read (EAX), so the
            # clocks gone by since the last mark are the frames the pass took, rounded to the
            # nearest whole frame; where that is more than was counted, it is kept in
            # Frame::FRAMES_TAKEN, which the pass's close and the reader's record of the pass both
            # take. Not for the first pass, which is one frame however long setting up took, nor
            # before it. EAX is the counter, a period less where a reload's interrupt is held back
            # (below); keeps EDX, and changes ECX, which the caller keeps.
            def self.emit_frames_from_retraces(asm, at, period)
              frame_counts = period * TICKS_A_FRAME
              asm.cmp(at.call(Frame::PASSES), 1)
              asm.jbe("rt_music_retraces_counted")
              asm.push(:edx)
              asm.push(:eax)
              asm.push(:eax)
              asm.mov(:eax, at.call(Frame::TIMER_TICKS))
              asm.sub(:eax, at.call(Frame::TICKS_MARK))
              asm.mov(:ecx, period)
              asm.mul(:ecx)
              asm.pop(:edx)
              asm.add(:eax, at.call(MARK_COUNT))
              asm.sub(:eax, :edx)
              asm.add(:eax, frame_counts / 2)
              asm.xor(:edx, :edx)
              asm.mov(:ecx, frame_counts)
              asm.div(:ecx)
              asm.cmp(:eax, 255)
              asm.jbe("rt_music_retraces_fit_byte")
              asm.mov(:eax, 255)
              asm.label("rt_music_retraces_fit_byte")
              asm.cmp(at.call(Frame::FRAMES_TAKEN), :eax)
              asm.jae("rt_music_retraces_kept")
              asm.mov(at.call(Frame::FRAMES_TAKEN), :eax)
              asm.label("rt_music_retraces_kept")
              # EDX is what the division left: the clocks since the mark less whole frames, with
              # half a frame added. At a retrace that is half a frame, to within the counts the
              # period's rounding leaves. A tick short of it is a reload whose interrupt the
              # interrupt controller has neither shown nor delivered yet: DOSBox can hold a raised
              # IRQ 0 back past the retrace for thousands of cycles, with interrupts on (measured).
              # That reload is counted as one raised and not served (#emit_counter_now), and the
              # close counts the tick when it is taken (#emit_clock_set_to_retrace). On a PC the
              # processor takes the interrupt within an instruction while interrupts are on, so a
              # tick raised before the retrace is served before it is read, the remainder is half a
              # frame, and this takes nothing off. It stays for the players who run the game in
              # DOSBox, which times that delivery by the host.
              #
              # The remainder also moves by how late each read came after its retrace, this one's
              # less the last one's. A tick's handler can hold the program past the retrace's
              # beginning, but the program sees the retrace only while it lasts, so a read is at
              # most a retrace late: two lines of the frame's 449 in mode 13h (the CRTC's Vertical
              # Retrace Start and End registers, 10h and 11h; FreeVGA's CRTC page), against half a
              # period, a sixteenth of a frame. That rules a false take-off out. A handler that
              # outlasts the retrace makes the wait miss it altogether, and that frame is counted
              # above.
              asm.pop(:ecx)
              asm.cmp(:edx, (frame_counts / 2) - (period / 2))
              asm.jae("rt_music_retraces_none_held")
              asm.sub(:ecx, period)
              asm.label("rt_music_retraces_none_held")
              asm.mov(:eax, :ecx)
              asm.pop(:edx)
              asm.label("rt_music_retraces_counted")
            end

            def self.emit_pass_close(asm, memory, at, timer)
              asm.label("rt_music_pass_close")
              asm.pushf
              asm.cli
              asm.label("rt_music_pass_close_shut") # interrupts are off from here to the close's end (DOS::SoundClock)
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.cmp(at.call(WAKES_OFF), 0)
              asm.jne("rt_music_pass_close_done")
              limited = memory.reserved?(Frame::LAST_PASS)
              if limited
                asm.mov(:eax, at.call(Frame::LAST_PASS))
                asm.test(:eax, :eax)
                asm.je("rt_music_pass_close_unlimited")
                asm.cmp(:eax, at.call(Frame::PASSES))
                asm.jb("rt_music_pass_close_off")
                asm.label("rt_music_pass_close_unlimited")
              end
              asm.mov(:ecx, at.call(Frame::FRAMES_TAKEN))
              asm.cmp(at.call(WAKES_COUNTED), 0)
              asm.jne("rt_music_pass_close_frame")
              asm.label("rt_music_clock_starts") # the first pass's end: the wake clock starts at this retrace (DOS::SoundClock)
              asm.mov(at.call(WAKES_COUNTED), 1)
              asm.mov(at.call(WAKES_LIVE), 1)
              asm.mov(at.call(NEXT_WAKE), timer.first_units)
              # The frames the interrupts did not play are played here, from the wake the clock is
              # at.
              asm.label("rt_music_pass_close_frame")
              asm.cmp(at.call(FRAMES_DONE), :ecx)
              asm.jae("rt_music_pass_close_played")
              asm.label("rt_music_pass_close_wake")
              asm.mov(:eax, at.call(NEXT_WAKE))
              asm.cmp(:eax, timer.frame_units)
              asm.jge("rt_music_pass_close_frame_over")
              asm.add(:eax, timer.wake_units)
              asm.mov(at.call(NEXT_WAKE), :eax)
              asm.label("rt_music_pass_close_wake_frame") # a wake of a frame the interrupts did not play begins (DOS::SoundClock)
              asm.call("rt_music_frame")
              asm.label("rt_music_pass_close_wake_framed")
              asm.jmp("rt_music_pass_close_wake")
              asm.label("rt_music_pass_close_frame_over")
              asm.sub(:eax, timer.frame_units)
              asm.mov(at.call(NEXT_WAKE), :eax)
              asm.inc(at.call(FRAMES_DONE))
              asm.mov(at.call(TICK_COUNT), 0)
              asm.jmp("rt_music_pass_close_frame")
              asm.label("rt_music_pass_close_played")
              # Frames the interrupts played beyond this pass's stay counted for the next. With
              # none, the clock is put back to the retrace, which only makes a wake not yet played a
              # little later.
              asm.mov(:eax, at.call(FRAMES_DONE))
              asm.sub(:eax, :ecx)
              asm.mov(at.call(FRAMES_DONE), :eax)
              asm.jne("rt_music_pass_close_phase_kept")
              # The interrupts end a frame at the eighth tick, a part of a tick before the retrace,
              # and the wakes that fall between are then before the clock's start: they belong to
              # this pass.
              asm.label("rt_music_pass_close_late")
              asm.mov(:eax, at.call(NEXT_WAKE))
              asm.test(:eax, :eax)
              asm.jns("rt_music_pass_close_clock")
              asm.add(:eax, timer.wake_units)
              asm.mov(at.call(NEXT_WAKE), :eax)
              asm.label("rt_music_pass_close_late_frame") # a wake between the eighth tick and the retrace begins (DOS::SoundClock)
              asm.call("rt_music_frame")
              asm.label("rt_music_pass_close_late_framed")
              asm.jmp("rt_music_pass_close_late")
              asm.label("rt_music_pass_close_clock")
              emit_clock_set_to_retrace(asm, at, memory, timer)
              asm.label("rt_music_pass_close_phase_kept")
              asm.label("rt_music_deliver_begins") # what the pass asked for is played (DOS::SoundClock)
              asm.call("rt_sound_deliver")
              if memory.reserved?(Sound::FADE_STEP)
                # The game's own sound is played here, so its fade steps on here too, by the frames
                # the pass took: a beep's key is let go where the pass's end plays its sound.
                asm.mov(:ecx, at.call(Frame::FRAMES_TAKEN))
                asm.call("rt_sound_frames")
              end
              asm.label("rt_music_deliver_ends")
              emit_wake_on_blank(asm, at, timer)
              asm.mov(:ebx, at.call(Frame::PASSES))
              asm.and(:ebx, Frame::STEPS_KEPT - 1)
              asm.mov(:eax, :ebx)
              asm.shl(:eax, 3)
              asm.shl(:ebx, 2)
              asm.add(:ebx, :eax)
              asm.mov(:eax, at.call(Frame::PASSES))
              asm.mov(X86.mem(:bx, memory[SLOTS], size: 32), :eax)
              asm.mov(:eax, at.call(Sound::LOGGED))
              asm.mov(X86.mem(:bx, memory[SLOTS] + SLOT_LOGGED, size: 32), :eax)
              asm.mov(at.call(LOGGED_CLOSED), :eax)
              asm.mov(:eax, at.call(PLAYING))
              asm.mov(X86.mem(:bx, memory[SLOTS] + SLOT_PLAYING, size: 32), :eax)
              # The last pass the reader compares is the last that plays a wake.
              asm.cmp(at.call(Frame::LAST_PASS_TAKEN), 0)
              asm.jne("rt_music_pass_close_off")
              if limited
                asm.mov(:eax, at.call(Frame::LAST_PASS))
                asm.test(:eax, :eax)
                asm.je("rt_music_pass_close_done")
                asm.cmp(:eax, at.call(Frame::PASSES))
                asm.ja("rt_music_pass_close_done")
              else
                asm.jmp("rt_music_pass_close_done")
              end
              asm.label("rt_music_pass_close_off")
              asm.mov(at.call(WAKES_OFF), 1)
              asm.mov(at.call(WAKES_LIVE), 0)
              asm.label("rt_music_pass_close_done")
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.popf
              asm.ret
            end

            # The wake due exactly on the retrace that ended the pass, played once what the pass
            # asked for is in the player, so it hears it, as a driver in the retrace's interrupt
            # does (IR::SoundTimeline#wakes_through). A close that kept the clock, with frames of
            # the next pass already played, has no such wake.
            def self.emit_wake_on_blank(asm, at, timer)
              asm.cmp(at.call(FRAMES_DONE), 0)
              asm.jne("rt_music_pass_close_blank_done")
              asm.cmp(at.call(NEXT_WAKE), 0)
              asm.jne("rt_music_pass_close_blank_done")
              asm.mov(at.call(NEXT_WAKE), timer.wake_units)
              asm.label("rt_music_pass_close_blank_frame") # the wake on the pass's retrace begins (DOS::SoundClock)
              asm.call("rt_music_frame")
              asm.label("rt_music_pass_close_blank_framed")
              asm.label("rt_music_pass_close_blank_done")
            end

            # rt_sound_enqueue: the request a routine kept, its kind in EDX (on the stack, as the routine
            # pushed it, over the caller's) with EAX and ECX as the game left them. Keeps every register.
            # rt_sound_deliver: each request kept, plays into the player in the order they were asked, by calling
            # the routine of the same name and _apply with the registers it was asked with. Keeps every register.
            def self.emit_queue(asm, memory, at, level, effects, own_sounds = false)
              if own_sounds
                # rt_own_sound_request: EAX = the number of the game's own sound to play where the
                # pass ends (Lowering::Sound#emit_own_sound).
                asm.label("rt_own_sound_request")
                asm.push(:edx)
                asm.mov(:edx, QUEUE_OWN_SOUND)
                asm.jmp("rt_sound_enqueue")
              end
              asm.label("rt_sound_enqueue")
              asm.push(:ebx)
              asm.mov(:ebx, at.call(QUEUE_COUNT))
              asm.cmp(:ebx, QUEUE_MOST)
              asm.jae("rt_sound_enqueue_full")
              asm.inc(at.call(QUEUE_COUNT))
              asm.shl(:ebx, 4)
              asm.mov(X86.mem(:bx, memory[QUEUE], size: 32), :edx)
              asm.mov(X86.mem(:bx, memory[QUEUE] + 4, size: 32), :eax)
              asm.mov(X86.mem(:bx, memory[QUEUE] + 8, size: 32), :ecx)
              asm.jmp("rt_sound_enqueue_kept")
              # A full queue stops the game and says so (CartridgeFaults::SOUND_QUEUE_FULL): a request
              # dropped without a word would be a sound that never plays, with nothing to show why.
              asm.label("rt_sound_enqueue_full")
              fault = memory[Frame::FAULT]
              asm.mov(X86.mem(nil, fault, size: 32), CartridgeFaults::SOUND_QUEUE_FULL)
              asm.mov(X86.mem(nil, fault + Frame::FAULT_LIST, size: 32), 0)
              asm.mov(X86.mem(nil, fault + Frame::FAULT_FIRST, size: 32), QUEUE_MOST)
              asm.mov(X86.mem(nil, fault + Frame::FAULT_SECOND, size: 32), 0)
              asm.jmp("rt_fault")
              asm.label("rt_sound_enqueue_kept")
              asm.pop(:ebx)
              asm.pop(:edx)
              asm.ret

              asm.label("rt_sound_deliver")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.mov(at.call(QUEUE_AT), 0)
              asm.label("rt_sound_deliver_next")
              asm.mov(:ebx, at.call(QUEUE_AT))
              asm.cmp(:ebx, at.call(QUEUE_COUNT))
              asm.jae("rt_sound_deliver_done")
              asm.inc(at.call(QUEUE_AT))
              asm.shl(:ebx, 4)
              asm.mov(:edx, X86.mem(:bx, memory[QUEUE], size: 32))
              asm.mov(:eax, X86.mem(:bx, memory[QUEUE] + 4, size: 32))
              asm.mov(:ecx, X86.mem(:bx, memory[QUEUE] + 8, size: 32))
              kinds = [[QUEUE_PLAY, "rt_music_play"], [QUEUE_STOP, "rt_music_stop"], [QUEUE_HOLD, "rt_music_hold"],
                       [QUEUE_RELEASE, "rt_music_release"], [QUEUE_PLAY_FROM_LIST, "rt_music_play_from_list"]]
              kinds << [QUEUE_PLAY_EFFECT, "rt_sfx_play"] if effects
              kinds << [QUEUE_OWN_SOUND, "rt_own_sound"] if own_sounds
              kinds.each do |kind, name|
                asm.cmp(:edx, kind)
                asm.jne("#{name}_not_next")
                asm.call("#{name}_apply")
                asm.jmp("rt_sound_deliver_next")
                asm.label("#{name}_not_next")
              end
              asm.jmp("rt_sound_deliver_next")
              asm.label("rt_sound_deliver_done")
              asm.mov(at.call(QUEUE_COUNT), 0)
              if level
                asm.mov(:eax, at.call(IR::Tunes::LEVEL))
                asm.xor(:eax, IR::Tunes::FULL_LEVEL)
                asm.mov(at.call(LEVEL_HEARD), :eax)
              end
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.ret
            end

            # rt_music_song_step: EAX = the number of the song playing from 1, and then what its count adds a
            # wake, in 65536ths of a tick (Timer's +song_steps+).
            def self.emit_song_step(asm, at, timer)
              asm.label("rt_music_song_step")
              timer.song_steps.each_with_index do |stretches, index|
                asm.cmp(:eax, index + 1)
                asm.jne("rt_music_song_step_#{index}")
                # The last stretch begun by the frame walked last (Reference::Player#song_step).
                stretches.drop(1).reverse_each.with_index do |(from, step), later|
                  asm.cmp(at.call(WALKED), from)
                  asm.jl("rt_music_song_step_#{index}_#{later}")
                  asm.mov(:eax, step)
                  asm.ret
                  asm.label("rt_music_song_step_#{index}_#{later}")
                end
                asm.mov(:eax, stretches.first.last)
                asm.ret
                asm.label("rt_music_song_step_#{index}")
              end
              asm.xor(:eax, :eax)
              asm.ret
            end

            # rt_music_frame: one frame of the player, changing no register the caller keeps
            # (Reference::Player#advance, without sound effects): the song the game named is taken up, then
            # each part's note whose frame has come is played, and the frame moves on.
            def self.emit_frame(asm, at, effects, timer, changes = NO_CHANGES, level = false)
              asm.label("rt_music_frame")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.push(:esi)
              asm.push(:edi)
              asm.push(:es)
              asm.mov_segment(:ax, :art)
              asm.mov(:es, :ax)
              asm.call("rt_music_switch")
              if timer
                # The song's count adds its step while a song plays, and a count that comes round is a tick
                # (Reference::Player#step_tempo_counts).
                asm.mov(at.call(SONG_TICK), 0)
                asm.cmp(at.call(PLAYING), 0)
                asm.je("rt_music_frame_counted")
                asm.mov(:eax, at.call(PLAYING))
                asm.call("rt_music_song_step")
                asm.add(:eax, at.call(SONG_COUNT))
                # The ticks that came round are the count's whole ticks, the count keeps the rest.
                asm.mov(:ecx, :eax)
                asm.shr(:ecx, 16)
                asm.mov(at.call(SONG_TICK), :ecx)
                asm.and(:eax, 0xFFFF)
                asm.mov(at.call(SONG_COUNT), :eax)
                asm.label("rt_music_frame_counted")
                asm.call("rt_sfx_clock") if effects
              end
              if effects
                asm.call("rt_sfx_admit") if timer&.effects_at_once
              end
              # Each tick that is due is walked in turn (Reference::Player#timer_wake).
              asm.label("rt_music_frame_tick")
              if effects
                asm.mov(:eax, at.call(Effects::ACTIVE))
                asm.mov(at.call(Effects::WALKING), :eax)
                asm.test(:eax, :eax)
                asm.je("rt_music_frame_no_effects")
                asm.call("rt_sfx_above")
                asm.label("rt_music_frame_no_effects")
              end
              asm.cmp(at.call(PLAYING), 0)
              asm.je("rt_music_frame_not_walked")
              if timer
                asm.cmp(at.call(SONG_TICK), 0)
                asm.je("rt_music_frame_not_walked")
              end
              asm.call("rt_music_song_frame")
              asm.jmp("rt_music_frame_played")
              # A wake that does not walk the song still takes a new music volume to the notes sounding
              # (Reference::Player#timer_wake).
              asm.label("rt_music_frame_not_walked")
              asm.call("rt_music_relevel") if timer && level
              asm.label("rt_music_frame_played")
              if effects
                asm.cmp(at.call(Effects::WALKING), 0)
                asm.je("rt_music_frame_done")
                asm.call("rt_sfx_below")
                asm.label("rt_music_frame_done")
              end
              if timer&.multiple_ticks_per_wake?
                # One tick off the song's count and the effects', and walk again while some is left.
                asm.cmp(at.call(SONG_TICK), 0)
                asm.je("rt_music_frame_ticked_song")
                asm.dec(at.call(SONG_TICK))
                asm.label("rt_music_frame_ticked_song")
                if effects
                  asm.cmp(at.call(Effects::TICKS), 0)
                  asm.je("rt_music_frame_ticked_effects")
                  asm.dec(at.call(Effects::TICKS))
                  asm.label("rt_music_frame_ticked_effects")
                end
                asm.mov(:eax, at.call(SONG_TICK))
                asm.or(:eax, at.call(Effects::TICKS)) if effects
                asm.jne("rt_music_frame_tick")
              end
              # Every frame ends with the notes that wobble moved on (Reference::Player#finish_frame).
              asm.call("rt_music_changes") if changes.any?
              asm.pop(:es)
              asm.pop(:edi)
              asm.pop(:esi)
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.ret
            end

            # rt_music_switch: take up the song the game named (Reference::Player#switch_to_wanted_song).
            # Leaves EAX 1 where a song has just started, and 0 where nothing changed or it is quiet.
            def self.emit_switch(asm, at, table, table_at, timer)
              asm.label("rt_music_switch")
              asm.mov(:eax, at.call(ENDED))
              asm.test(:eax, :eax)
              asm.je("rt_music_switch_live")
              asm.cmp(:eax, at.call(WANTED))
              asm.jne("rt_music_switch_forget")
              asm.mov(:ecx, at.call(STOPS))
              asm.cmp(:ecx, at.call(STOPS_SEEN))
              asm.jne("rt_music_switch_forget")
              # Still named, and no stop since: the song that ended stays quiet.
              asm.cmp(at.call(PLAYING), 0)
              asm.je("rt_music_switch_ended")
              asm.call("rt_music_quiet")
              asm.label("rt_music_switch_ended")
              asm.mov(at.call(PLAYING), 0)
              asm.xor(:eax, :eax)
              asm.ret
              asm.label("rt_music_switch_forget")
              asm.mov(at.call(ENDED), 0)
              asm.label("rt_music_switch_live")
              asm.mov(:eax, at.call(WANTED))
              asm.cmp(:eax, at.call(PLAYING))
              asm.jne("rt_music_switch_change")
              asm.mov(:ecx, at.call(STOPS))
              asm.cmp(:ecx, at.call(STOPS_SEEN))
              asm.jne("rt_music_switch_change")
              asm.xor(:eax, :eax)
              asm.ret
              asm.label("rt_music_switch_change")
              asm.mov(:ecx, at.call(STOPS))
              asm.mov(at.call(STOPS_SEEN), :ecx)
              asm.mov(at.call(HELD), 0) # whatever changes the song lets it go
              asm.cmp(at.call(PLAYING), 0)
              asm.je("rt_music_switch_named")
              asm.call("rt_music_quiet")
              asm.label("rt_music_switch_named")
              asm.mov(:eax, at.call(WANTED))
              asm.mov(at.call(PLAYING), :eax)
              asm.test(:eax, :eax)
              asm.jne("rt_music_switch_start")
              asm.mov(:eax, 0)
              asm.ret
              asm.label("rt_music_switch_start")
              # The song's record: its place is the word at SONGS_AT's list, one word for each song.
              asm.dec(:eax)
              asm.add(:ax, :ax)
              asm.add(:ax, table.call(nil, table_at + SongTable::SONGS_AT))
              asm.mov(:si, :ax)
              asm.add(:si, table_at)
              asm.mov(:ax, table.call(:si, 0))
              asm.add(:ax, table_at)
              asm.movzx(:eax, :ax)
              asm.mov(at.call(SONG), :eax)
              asm.mov(at.call(FRAME), 0)
              asm.mov(at.call(WALKED), 0) if timer
              asm.mov(at.call(AGAIN), 0)
              PARTS.times { |part| asm.mov(at.call(CURSORS, part * 4), 0) }
              asm.mov(:eax, 1)
              asm.ret
            end

            # rt_music_quiet: the playing song stops (Reference::Player#silence_song): every voice its parts
            # play on has its key let go, lowest first, and the song's own stop is logged.
            def self.emit_quiet(asm, memory, at, word, table, table_at, effects)
              asm.label("rt_music_quiet")
              asm.call("rt_music_stop_tune_changes") if memory.reserved?(CHANGES_WALK)
              asm.call("rt_music_untrack_all") if memory.reserved?(SOUNDING_VOLUMES)
              asm.mov(:si, word.call(SONG))
              asm.mov(:dx, table.call(:si, SongTable::VOICES))
              asm.xor(:cx, :cx)
              asm.label("rt_music_quiet_voice")
              asm.test(:dx, 1)
              asm.je("rt_music_quiet_next")
              if effects
                # A voice a sound effect holds is the effect's, and stays; any other holder lets go
                # (Reference::Player#silence_song).
                asm.call("rt_sfx_effect_holds")
                asm.test(:eax, :eax)
                asm.jne("rt_music_quiet_next")
                asm.movzx(:ebx, :cx)
                asm.shl(:ebx, 2)
                asm.mov(X86.mem(:bx, memory[Effects::HOLDERS], size: 32), 0)
              end
              asm.mov(:al, :cl)
              asm.add(:al, ChipWrites::KEY_REGISTER)
              asm.mov(:bl, 0)
              asm.call("rt_opl_write")
              if memory.reserved?(Samples::VOICE_TABLE)
                asm.cmp(:cl, ChipWrites::NOISE_CHANNEL)
                asm.jne("rt_music_quiet_next")
                asm.call("rt_noise_stop")
              end
              asm.label("rt_music_quiet_next")
              asm.shr(:dx, 1)
              asm.inc(:cx)
              asm.cmp(:cx, ChipWrites::VOICES)
              asm.jb("rt_music_quiet_voice")
              asm.mov(:si, word.call(SONG))
              asm.mov(:ax, table.call(:si, SongTable::STOP_LOG))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.ret
            end

            # rt_music_song_frame: each part's next note, if its frame is this one, and then the frame on
            # (Reference::Player#play_song_frame and #advance_song_frame).
            def self.emit_song_frame(asm, memory, at, word:, table:, table_at:, effects:, timer:, apart_notes:)
              m = SongTable
              asm.label("rt_music_song_frame")
              # A new music volume reaches the notes sounding before anything else this frame, held or not.
              asm.call("rt_music_relevel") if memory.reserved?(SOUNDING_VOLUMES)
              asm.cmp(at.call(HELD), 0)
              asm.jne("rt_music_song_done") # held: no frame moves, and no note starts
              if timer
                asm.mov(:eax, at.call(FRAME))
                asm.mov(at.call(WALKED), :eax)
              end
              asm.mov(at.call(PART), 0)
              asm.label("rt_music_part")
              asm.mov(:eax, at.call(PART))
              asm.mov(:si, word.call(SONG))
              asm.cmp(:ax, table.call(:si, m::PART_COUNT))
              asm.jae("rt_music_parts_done")
              # The part's entry, after the song's record.
              asm.shl(:ax, 4)
              asm.add(:si, :ax)
              asm.add(:si, m::RECORD_BYTES)
              asm.mov(:di, :si)
              # The notes of this time round, or of every time after the first.
              asm.xor(:bx, :bx)
              asm.cmp(at.call(AGAIN), 0)
              asm.je("rt_music_part_list")
              asm.mov(:bx, m::AGAIN)
              asm.label("rt_music_part_list")
              asm.mov(:cx, X86.mem(:bx, m::NOTE_COUNT, index: :di, seg: :es, size: 16))
              asm.mov(:dx, X86.mem(:bx, m::NOTES_AT, index: :di, seg: :es, size: 16))
              asm.mov(:eax, at.call(PART))
              asm.shl(:eax, 2)
              asm.mov(:si, :ax)
              asm.mov(:eax, X86.mem(:si, memory[CURSORS], size: 32))
              asm.cmp(:ax, :cx)
              asm.jae("rt_music_part_next")
              if apart_notes
                emit_copy_apart_note(asm, apart_notes)
              else
                asm.shl(:ax, 4)
                asm.add(:dx, :ax)
                asm.add(:dx, table_at)
              end
              asm.mov(:si, :dx)
              asm.mov(:ax, table.call(:si, m::NOTE_FRAME))
              asm.cmp(:ax, word.call(FRAME))
              asm.jne("rt_music_part_next")
              # The note's two groups: what it writes and logs, then what follows it.
              asm.movzx(:edx, :si)
              asm.mov(at.call(NOTE), :edx)
              if effects
                # A voice a sound effect holds with a higher rank: the part carries on in time, silent here
                # (Reference::Player#play_song_frame).
                asm.movzx(:eax, table.call(:di, m::CHANNEL))
                asm.mov(at.call(Effects::CLAIM_CHANNEL), :eax)
                asm.mov(:bx, word.call(SONG))
                asm.movzx(:eax, table.call(:bx, m::RANK))
                asm.mov(at.call(Effects::CLAIM_RANK), :eax)
                asm.mov(:bx, word.call(NOTE))
                asm.movzx(:eax, table.call(:bx, m::NOTE_SOUNDS))
                asm.mov(at.call(Effects::CLAIM_SOUNDS), :eax)
                asm.call("rt_sfx_claim")
                asm.test(:eax, :eax)
                asm.je("rt_music_part_passed")
              end
              asm.mov(:ax, table.call(:si, m::NOTE_HEAD))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.call("rt_music_note_loudness") if memory.reserved?(SOUNDING_VOLUMES)
              asm.mov(:si, word.call(NOTE))
              asm.mov(:ax, table.call(:si, m::NOTE_TAIL))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              if memory.reserved?(CHANGES_WALK)
                asm.mov(at.call(SWELL_SONG), 1) if memory.reserved?(SWELL_SONG)
                asm.mov(:bx, word.call(NOTE))
                asm.call("rt_music_note_changes")
              end
              asm.label("rt_music_part_passed")
              asm.mov(:eax, at.call(PART))
              asm.shl(:eax, 2)
              asm.mov(:si, :ax)
              asm.inc(X86.mem(:si, memory[CURSORS], size: 32))
              asm.label("rt_music_part_next")
              asm.inc(at.call(PART))
              asm.jmp("rt_music_part")
              asm.label("rt_music_parts_done")
              asm.inc(at.call(FRAME))
              asm.mov(:si, word.call(SONG))
              asm.mov(:ax, word.call(FRAME))
              asm.cmp(:ax, table.call(:si, m::LENGTH))
              asm.jb("rt_music_song_done")
              asm.cmp(table.call(:si, m::PLAYS_ONCE), 0)
              asm.je("rt_music_round")
              asm.mov(:eax, at.call(PLAYING))
              asm.mov(at.call(ENDED), :eax)
              asm.ret
              asm.label("rt_music_round")
              asm.movzx(:eax, table.call(:si, m::LOOP_FRAME))
              asm.mov(at.call(FRAME), :eax)
              asm.mov(at.call(AGAIN), 1)
              PARTS.times { |part| asm.mov(at.call(CURSORS, part * 4), 0) }
              asm.label("rt_music_song_done")
              asm.ret
            end

            # DX = the number of a part's first note and EAX = its cursor: the note that is due,
            # kept apart (+apart_notes+), copied near through 32 bits. DX = the copy's place, and
            # EAX and the rest of EDX nought.
            def self.emit_copy_apart_note(asm, apart_notes)
              asm.movzx(:edx, :dx)
              asm.add(:edx, :eax)
              asm.shl(:edx, 4)
              asm.add(:edx, apart_notes.at)
              (0...SongTable::NOTE_BYTES).step(4) do |byte|
                asm.mov(:eax, X86.mem(:edx, byte, seg: :es, size: 32))
                asm.mov(X86.mem(nil, apart_notes.copy_at + byte, seg: :es, size: 32), :eax)
              end
              asm.mov(:edx, apart_notes.copy_at)
              asm.xor(:eax, :eax)
            end

            # rt_music_group: SI = the place of a group of commands in the art segment. Each is three
            # words: the command, then its two numbers. 1 writes the chip's register named by the first the
            # value of the second; 4 logs the sound-log entry the first names (SongTable::GROUP_LOG); 0 ends
            # the group. Changes EAX, EBX and ESI.
            def self.emit_group(asm, table, noise)
              asm.label("rt_music_group")
              asm.mov(:ax, table.call(:si, 0))
              asm.test(:ax, :ax)
              asm.je("rt_music_group_done")
              asm.cmp(:ax, DOS::Music::COMMAND_OPL_WRITE)
              asm.jne(noise ? "rt_music_group_noise" : "rt_music_group_log")
              asm.mov(:bx, table.call(:si, SongTable::COMMAND_SECOND))
              asm.mov(:ax, table.call(:si, SongTable::COMMAND_FIRST))
              asm.call("rt_opl_write")
              asm.jmp("rt_music_group_next")
              emit_noise_commands(asm, table) if noise
              asm.label("rt_music_group_log")
              asm.mov(:ax, table.call(:si, SongTable::COMMAND_FIRST))
              asm.call("rt_sound_log")
              asm.label("rt_music_group_next")
              asm.add(:si, SongTable::COMMAND_BYTES)
              asm.jmp("rt_music_group")
              asm.label("rt_music_group_done")
              asm.ret
            end
            # The commands of a song's noise part, which are the Sound Blaster's hiss's to do and not the AdLib's
            # (ChipWrites::NoiseCommand): the second and the third word of the command are the routine's AX and BX.
            def self.emit_noise_commands(asm, table)
              asm.label("rt_music_group_noise")
              asm.cmp(:ax, DOS::Music::COMMAND_NOISE_STRIKE)
              asm.jne("rt_music_group_noise_level")
              asm.mov(:bx, table.call(:si, SongTable::COMMAND_SECOND))
              asm.mov(:ax, table.call(:si, SongTable::COMMAND_FIRST))
              asm.call("rt_noise_strike")
              asm.jmp("rt_music_group_next")
              asm.label("rt_music_group_noise_level")
              asm.cmp(:ax, DOS::Music::COMMAND_NOISE_LEVEL)
              asm.jne("rt_music_group_noise_stop")
              asm.mov(:bx, table.call(:si, SongTable::COMMAND_SECOND))
              asm.mov(:ax, table.call(:si, SongTable::COMMAND_FIRST))
              asm.call("rt_noise_level")
              asm.jmp("rt_music_group_next")
              asm.label("rt_music_group_noise_stop")
              asm.cmp(:ax, DOS::Music::COMMAND_NOISE_STOP)
              asm.jne("rt_music_group_noise_note")
              asm.call("rt_noise_stop")
              asm.jmp("rt_music_group_next")
              asm.label("rt_music_group_noise_note")
              asm.cmp(:ax, DOS::Music::COMMAND_NOISE_NOTE)
              asm.jne("rt_music_group_log")
              asm.mov(:bx, table.call(:si, SongTable::COMMAND_SECOND))
              asm.mov(:ax, table.call(:si, SongTable::COMMAND_FIRST))
              asm.call("rt_noise_note")
              asm.jmp("rt_music_group_next")
            end

            # The routines of what a note does while it holds. ES is the art segment, as everywhere in the player.
            #
            # rt_music_note_changes: DI = the part's entry, BX = the note just played: the voice of the part wobbling
            # as the note sets, or holding still (Reference::Player#set_voice). A note that slides does not wobble.
            # rt_music_stop_changes: EAX = a voice that wobbles no more, as a sound effect's end lets it go.
            # rt_music_stop_tune_changes: the voices the song holds wobble no more, but those a sound effect holds
            # go on (Reference::Player#silence_song).
            # rt_music_changes: every voice that wobbles moved on a frame, the voices in order, once everything due
            # on the frame has played (Reference::Player#step_wobbles, IR::Tunes::Wobble#stepped). A held tune's
            # voices hold still, and a sound effect's move on (Reference::Player#held_still?).
            def self.emit_changes(asm, memory, at, table, table_at, effects, changes, level)
              emit_note_changes(asm, memory, table, table_at, changes, level)
              emit_stop_changes(asm, memory, effects, changes)
              emit_slides(asm, memory, table, table_at) if changes.slides
              emit_swells(asm, memory, at, table, table_at, level) if changes.swells
              emit_wobbles(asm, memory, at, table, table_at, effects) if changes.wobbles
              emit_shapes(asm, memory, at, table, table_at, effects) if changes.shapes
              asm.label("rt_music_changes")
              asm.call("rt_music_slides") if changes.slides
              asm.call("rt_music_swells") if changes.swells
              asm.call("rt_music_wobbles") if changes.wobbles
              asm.call("rt_music_shapes") if changes.shapes
              asm.ret
            end

            # rt_music_note_changes: the wobble and slide a note sets.
            def self.emit_note_changes(asm, memory, table, table_at, changes, level)
              m = SongTable
              asm.label("rt_music_note_changes")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.push(:esi)
              asm.movzx(:esi, table.call(:di, m::CHANNEL))
              asm.shl(:esi, 2)
              asm.mov(:dx, table.call(:bx, m::NOTE_VOLUME))
              if changes.slides
                # The first square voice's note slides, from the record its wobble word holds, or no longer slides.
                cursor = X86.mem(nil, memory[SLIDE_CURSOR], size: 32)
                asm.cmp(:si, ChipWrites::SLIDING_CHANNEL * 4)
                asm.jne("rt_music_note_changes_wobble")
                asm.mov(cursor, 0)
                asm.test(:dx, m::SLIDES)
                asm.je("rt_music_note_changes_wobble")
                asm.movzx(:eax, table.call(:bx, m::NOTE_WOBBLE))
                asm.add(:eax, table_at)
                asm.mov(cursor, :eax)
                asm.label("rt_music_note_changes_wobble")
              end
              emit_note_shapes(asm, memory, table, table_at) if changes.shapes
              emit_note_swell(asm, memory, table, table_at, level) if changes.swells
              if changes.wobbles
                asm.xor(:eax, :eax)
                # A note that slides does not wobble: its wobble word is its slide's record.
                asm.test(:dx, m::SLIDES)
                asm.jne("rt_music_note_changes_store")
                asm.mov(:ax, table.call(:bx, m::NOTE_WOBBLE))
                asm.test(:ax, :ax)
                asm.je("rt_music_note_changes_store")
                asm.add(:ax, table_at)
                asm.label("rt_music_note_changes_store")
                asm.mov(X86.mem(:si, memory[WOBBLE_RECORD], size: 32), :eax)
                asm.test(:eax, :eax)
                asm.je("rt_music_note_changes_done")
                asm.mov(:bx, :ax)
                asm.movzx(:edx, table.call(:bx, m::WOBBLE_WAITS))
                asm.mov(X86.mem(:si, memory[WOBBLE_WAIT], size: 32), :edx)
                # A vibrato that carries takes the swing up where the voice's last wobble left it, however long ago.
                asm.cmp(table.call(:bx, m::WOBBLE_CARRIES), 0)
                asm.jne("rt_music_note_changes_done")
                asm.mov(X86.mem(:si, memory[WOBBLE_LEFT], size: 32), 0)
                asm.mov(X86.mem(:si, memory[WOBBLE_RISING], size: 32), 0)
              end
              asm.label("rt_music_note_changes_done")
              asm.pop(:esi)
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.ret
            end

            # rt_music_stop_changes: EAX = a voice that wobbles or slides no more. rt_music_stop_tune_changes: the voices
            # the song holds do neither, but those a sound effect holds go on (Reference::Player#silence_song).
            def self.emit_stop_changes(asm, memory, effects, changes)
              slot = ->(name) { X86.mem(:bx, memory[name], size: 32) }
              cursor = changes.slides ? X86.mem(nil, memory[SLIDE_CURSOR], size: 32) : nil
              asm.label("rt_music_stop_changes")
              asm.push(:ebx)
              asm.mov(:ebx, :eax)
              asm.shl(:ebx, 2)
              asm.mov(slot.call(WOBBLE_RECORD), 0) if changes.wobbles
              asm.mov(slot.call(SHAPE_RECORD), 0) if changes.shapes
              asm.mov(slot.call(SWELL_RECORD), 0) if changes.swells
              if changes.slides
                asm.cmp(:eax, ChipWrites::SLIDING_CHANNEL)
                asm.jne("rt_music_stop_changes_done")
                asm.mov(cursor, 0)
                asm.label("rt_music_stop_changes_done")
              end
              asm.pop(:ebx)
              asm.ret

              asm.label("rt_music_stop_tune_changes")
              asm.push(:eax)
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:esi)
              asm.xor(:ecx, :ecx)
              asm.label("rt_music_stop_tune_next")
              if effects
                asm.call("rt_sfx_effect_holds")
                asm.test(:eax, :eax)
                asm.jne("rt_music_stop_tune_kept")
              end
              asm.mov(:ebx, :ecx)
              asm.shl(:ebx, 2)
              asm.mov(slot.call(WOBBLE_RECORD), 0) if changes.wobbles
              asm.mov(slot.call(SHAPE_RECORD), 0) if changes.shapes
              asm.mov(slot.call(SWELL_RECORD), 0) if changes.swells
              if changes.slides
                asm.cmp(:ecx, ChipWrites::SLIDING_CHANNEL)
                asm.jne("rt_music_stop_tune_kept")
                asm.mov(cursor, 0)
              end
              asm.label("rt_music_stop_tune_kept")
              asm.inc(:ecx)
              asm.cmp(:ecx, SOUNDING_CHANNELS)
              asm.jb("rt_music_stop_tune_next")
              asm.pop(:esi)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.pop(:eax)
              asm.ret
            end

            # rt_music_slides: the sliding note's next frame, every frame the player runs: on the Advance the voice moves
            # by itself, even under `hold_music`. A word of nought is a frame that moves nothing, and SLIDE_END ends the
            # record.
            def self.emit_slides(asm, memory, table, table_at)
              cursor = X86.mem(nil, memory[SLIDE_CURSOR], size: 32)
              asm.label("rt_music_slides")
              asm.mov(:esi, cursor)
              asm.test(:esi, :esi)
              asm.je("rt_music_slides_done")
              asm.movzx(:eax, table.call(:si, 0))
              asm.add(:esi, 2)
              asm.mov(cursor, :esi)
              asm.cmp(:ax, SongTable::SLIDE_END)
              asm.je("rt_music_slides_over")
              asm.test(:ax, :ax)
              asm.je("rt_music_slides_done")
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.ret
              asm.label("rt_music_slides_over")
              asm.mov(cursor, 0)
              asm.label("rt_music_slides_done")
              asm.ret
            end

            # rt_music_changes' walk over the voices that wobble: every one moved on a frame, the voices in order, once
            # everything due on the frame has played (Reference::Player#step_wobbles, IR::Tunes::Wobble#stepped). A held
            # tune's voices hold still, and a sound effect's move on (Reference::Player#held_still?).
            def self.emit_wobbles(asm, memory, at, table, table_at, effects)
              m = SongTable
              slot = ->(name) { X86.mem(:bx, memory[name], size: 32) }
              asm.label("rt_music_wobbles")
              # With no sound effects a held tune holds every voice still.
              unless effects
                asm.cmp(at.call(HELD), 0)
                asm.je("rt_music_changes_go")
                asm.ret
                asm.label("rt_music_changes_go")
              end
              asm.mov(at.call(CHANGES_WALK), 0)
              asm.label("rt_music_changes_voice")
              asm.mov(:ecx, at.call(CHANGES_WALK))
              asm.mov(:ebx, :ecx)
              asm.shl(:ebx, 2)
              asm.cmp(slot.call(WOBBLE_RECORD), 0)
              asm.je("rt_music_changes_next")
              if effects
                asm.cmp(at.call(HELD), 0)
                asm.je("rt_music_changes_moves")
                asm.call("rt_sfx_effect_holds")
                asm.test(:eax, :eax)
                asm.je("rt_music_changes_next")
                asm.label("rt_music_changes_moves")
                asm.mov(:ecx, at.call(CHANGES_WALK))
                asm.mov(:ebx, :ecx)
                asm.shl(:ebx, 2)
              end
              asm.cmp(slot.call(WOBBLE_WAIT), 0)
              asm.je("rt_music_changes_going")
              asm.dec(slot.call(WOBBLE_WAIT))
              asm.jmp("rt_music_changes_next")
              asm.label("rt_music_changes_going")
              asm.cmp(slot.call(WOBBLE_LEFT), 0)
              asm.jne("rt_music_changes_swing")
              asm.xor(slot.call(WOBBLE_RISING), 1)
              asm.mov(:esi, slot.call(WOBBLE_RECORD))
              asm.movzx(:edx, table.call(:si, m::WOBBLE_SPEED))
              asm.mov(slot.call(WOBBLE_LEFT), :edx)
              asm.mov(:ax, table.call(:si, m::WOBBLE_DOWN))
              asm.cmp(slot.call(WOBBLE_RISING), 0)
              asm.je("rt_music_changes_turn")
              asm.mov(:ax, table.call(:si, m::WOBBLE_UP))
              asm.label("rt_music_changes_turn")
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.mov(:ecx, at.call(CHANGES_WALK))
              asm.mov(:ebx, :ecx)
              asm.shl(:ebx, 2)
              asm.label("rt_music_changes_swing")
              asm.dec(slot.call(WOBBLE_LEFT))
              asm.label("rt_music_changes_next")
              asm.inc(at.call(CHANGES_WALK))
              asm.cmp(at.call(CHANGES_WALK), SOUNDING_CHANNELS)
              asm.jb("rt_music_changes_voice")
              asm.ret
            end

            # The voice of the part at DI counting the swell of the note at BX sets, or counting none
            # (Reference::Player#hold_swell_under_level). SI = the voice's place in each word array, DX = the note's volume
            # word. A song's note counts from its loudness at the music volume, and is held at the loudest the volume lets
            # a note be; an effect's note, or a sliding note, which striking again would start over, climbs free of it.
            def self.emit_note_swell(asm, memory, table, table_at, level)
              m = SongTable
              mem = ->(name) { X86.mem(:si, memory[name], size: 32) }
              asm.mov(mem.call(SWELL_RECORD), 0)
              asm.xor(:eax, :eax)
              asm.mov(:ax, table.call(:bx, m::NOTE_SWELL))
              asm.test(:ax, :ax)
              asm.je("rt_music_note_swell_done")
              asm.add(:ax, table_at)
              asm.mov(mem.call(SWELL_RECORD), :eax)
              asm.mov(mem.call(SWELL_FREE), 1)
              asm.movzx(:eax, :dx)
              asm.and(:eax, m::PLAIN_VOLUME)
              if level
                # A song's note is struck at its loudness under the music volume, whether or not it can be held there.
                asm.cmp(X86.mem(nil, memory[SWELL_SONG], size: 32), 0)
                asm.je("rt_music_note_swell_counts")
                asm.mov(:ecx, X86.mem(nil, memory[LEVEL_SEEN], size: 32))
                asm.xor(:ecx, IR::Tunes::FULL_LEVEL)
                asm.imul(:eax, :ecx)
                asm.shr(:eax, IR::Tunes::LEVEL_SHIFT)
                # ...but a sliding note is left to climb to full: striking it again would start its slide over.
                asm.test(:dx, m::SLIDES)
                asm.jne("rt_music_note_swell_counts")
                asm.mov(mem.call(SWELL_FREE), 0)
              end
              asm.label("rt_music_note_swell_counts")
              asm.mov(mem.call(SWELL_VOLUME), :eax)
              asm.mov(mem.call(SWELL_COUNTED), 0)
              asm.mov(mem.call(SWELL_RISING), 1)
              asm.label("rt_music_note_swell_done")
            end

            # rt_music_swells: every swelling note, the voices in order, before the wobbles (Reference::Player#step_swells):
            # a song's note struck where IR::Tunes::Swell#held_under says (held at the loudest the music volume lets a note
            # be, struck again where it is when that rises), then counted on a frame as Swell#stepped does, writing the
            # carrier's level at each loudness it climbs to. A held tune's swells go on, as the voice's own count does.
            def self.emit_swells(asm, memory, at, table, table_at, level)
              m = SongTable
              loudest = IR::Tunes::LOUDEST
              slot = ->(name) { X86.mem(:bx, memory[name], size: 32) }
              place = lambda do |offset_reg|
                # Plays the group whose place word is at the record + EDX (a list's offset) in the art segment.
                asm.mov(:esi, slot.call(SWELL_RECORD))
                asm.add(:esi, offset_reg)
                asm.movzx(:eax, table.call(:si, 0))
                asm.add(:ax, table_at)
                asm.mov(:si, :ax)
                asm.call("rt_music_group")
                asm.mov(:ecx, at.call(CHANGES_WALK))
                asm.mov(:ebx, :ecx)
                asm.shl(:ebx, 2)
              end
              asm.label("rt_music_swells")
              if level
                asm.mov(:eax, at.call(LEVEL_SEEN))
                asm.xor(:eax, IR::Tunes::FULL_LEVEL)
                asm.mov(:ecx, loudest)
                asm.imul(:eax, :ecx)
                asm.shr(:eax, IR::Tunes::LEVEL_SHIFT)
                asm.mov(at.call(SWELL_CEILING), :eax)
              else
                asm.mov(at.call(SWELL_CEILING), loudest)
              end
              asm.mov(at.call(CHANGES_WALK), 0)
              asm.label("rt_music_swell_voice")
              asm.mov(:ecx, at.call(CHANGES_WALK))
              asm.mov(:ebx, :ecx)
              asm.shl(:ebx, 2)
              asm.cmp(slot.call(SWELL_RECORD), 0)
              asm.je("rt_music_swell_next")
              asm.mov(:eax, loudest)
              asm.cmp(slot.call(SWELL_FREE), 0)
              asm.jne("rt_music_swell_ceiling")
              asm.mov(:eax, at.call(SWELL_CEILING))
              asm.label("rt_music_swell_ceiling")
              asm.cmp(slot.call(SWELL_RISING), 0)
              asm.je("rt_music_swell_held")
              # Climbing: held once it reaches the ceiling, unless that is full, where the climb stops by itself.
              asm.cmp(:eax, loudest)
              asm.jae("rt_music_swell_count")
              asm.mov(:edx, slot.call(SWELL_VOLUME))
              asm.cmp(:edx, :eax)
              asm.jb("rt_music_swell_count")
              asm.jmp("rt_music_swell_hold")
              # Held: struck lower if the ceiling came down, and let climb if it went up.
              asm.label("rt_music_swell_held")
              asm.mov(:edx, slot.call(SWELL_VOLUME))
              asm.cmp(:edx, :eax)
              asm.je("rt_music_swell_next")
              asm.jae("rt_music_swell_hold")
              asm.mov(slot.call(SWELL_COUNTED), 0)
              asm.mov(slot.call(SWELL_RISING), 1)
              asm.mov(:edx, m::SWELL_ONWARDS)
              asm.jmp("rt_music_swell_strike")
              asm.label("rt_music_swell_hold")
              asm.mov(slot.call(SWELL_VOLUME), :eax)
              asm.mov(slot.call(SWELL_COUNTED), 0)
              asm.mov(slot.call(SWELL_RISING), 0)
              asm.mov(:edx, m::SWELL_HOLDS)
              asm.label("rt_music_swell_strike")
              asm.mov(:eax, slot.call(SWELL_VOLUME))
              asm.add(:edx, :eax)
              asm.add(:edx, :eax)
              place.call(:edx)
              asm.label("rt_music_swell_count")
              asm.cmp(slot.call(SWELL_RISING), 0)
              asm.je("rt_music_swell_next")
              asm.mov(:eax, slot.call(SWELL_VOLUME))
              asm.cmp(:eax, loudest)
              asm.jae("rt_music_swell_next")
              asm.mov(at.call(SWELL_WAS), :eax)
              asm.mov(:esi, slot.call(SWELL_RECORD))
              asm.movzx(:edx, table.call(:si, m::SWELL_STEP))
              asm.mov(:esi, slot.call(SWELL_COUNTED))
              asm.add(:esi, IR::Tunes::COUNTED_A_FRAME)
              asm.label("rt_music_swell_climb")
              asm.cmp(:esi, :edx)
              asm.jb("rt_music_swell_climbed")
              asm.sub(:esi, :edx)
              asm.inc(:eax)
              asm.cmp(:eax, loudest)
              asm.jb("rt_music_swell_climb")
              asm.label("rt_music_swell_climbed")
              asm.mov(slot.call(SWELL_COUNTED), :esi)
              asm.mov(slot.call(SWELL_VOLUME), :eax)
              asm.cmp(:eax, at.call(SWELL_WAS))
              asm.je("rt_music_swell_next")
              # A song's note the volume holds is struck at the ceiling by the next frame's hold, not by this climb.
              asm.cmp(slot.call(SWELL_FREE), 0)
              asm.jne("rt_music_swell_write")
              asm.mov(:edx, at.call(SWELL_CEILING))
              asm.cmp(:edx, loudest)
              asm.jae("rt_music_swell_write")
              asm.cmp(:eax, :edx)
              asm.jae("rt_music_swell_next")
              asm.label("rt_music_swell_write")
              asm.add(:eax, :eax)
              asm.add(:eax, m::SWELL_CLIMBS)
              asm.mov(:edx, :eax)
              place.call(:edx)
              asm.label("rt_music_swell_next")
              asm.inc(at.call(CHANGES_WALK))
              asm.cmp(at.call(CHANGES_WALK), SOUNDING_CHANNELS)
              asm.jb("rt_music_swell_voice")
              asm.ret
            end

            # The voice of the part at DI stepping its shapes as the note at BX sets, or holding its shape
            # (Reference::Player#set_voice). SI = the voice's place in each word array.
            def self.emit_note_shapes(asm, memory, table, table_at)
              asm.xor(:eax, :eax)
              asm.mov(:ax, table.call(:bx, SongTable::NOTE_SHAPES))
              asm.test(:ax, :ax)
              asm.je("rt_music_note_shapes_store")
              asm.add(:ax, table_at)
              asm.label("rt_music_note_shapes_store")
              asm.mov(X86.mem(:si, memory[SHAPE_RECORD], size: 32), :eax)
              asm.mov(X86.mem(:si, memory[SHAPE_FRAME], size: 32), 0)
            end

            # rt_music_shapes: every square note that steps its shapes, given the shape of the frame it is on, the voices
            # in order, after the wobbles (Reference::Player#step_shapes). The record holds a group for each of a note's
            # four frames, nought where the shape stays. A held tune's voices hold still, and a sound effect's move on.
            def self.emit_shapes(asm, memory, at, table, table_at, effects)
              slot = ->(name) { X86.mem(:bx, memory[name], size: 32) }
              asm.label("rt_music_shapes")
              unless effects
                asm.cmp(at.call(HELD), 0)
                asm.je("rt_music_shapes_go")
                asm.ret
                asm.label("rt_music_shapes_go")
              end
              asm.mov(at.call(CHANGES_WALK), 0)
              asm.label("rt_music_shapes_voice")
              asm.mov(:ecx, at.call(CHANGES_WALK))
              asm.mov(:ebx, :ecx)
              asm.shl(:ebx, 2)
              asm.cmp(slot.call(SHAPE_RECORD), 0)
              asm.je("rt_music_shapes_next")
              if effects
                asm.cmp(at.call(HELD), 0)
                asm.je("rt_music_shapes_moves")
                asm.call("rt_sfx_effect_holds")
                asm.test(:eax, :eax)
                asm.je("rt_music_shapes_next")
                asm.label("rt_music_shapes_moves")
                asm.mov(:ecx, at.call(CHANGES_WALK))
                asm.mov(:ebx, :ecx)
                asm.shl(:ebx, 2)
              end
              # A note's first frame is its head's: nothing to step.
              asm.mov(:edx, slot.call(SHAPE_FRAME))
              asm.test(:edx, :edx)
              asm.je("rt_music_shapes_on")
              asm.and(:edx, SHAPE_FRAMES_MASK)
              asm.add(:edx, :edx)
              asm.mov(:esi, slot.call(SHAPE_RECORD))
              asm.add(:esi, :edx)
              asm.movzx(:eax, table.call(:si, 0))
              asm.test(:eax, :eax)
              asm.je("rt_music_shapes_on")
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.mov(:ecx, at.call(CHANGES_WALK))
              asm.mov(:ebx, :ecx)
              asm.shl(:ebx, 2)
              asm.label("rt_music_shapes_on")
              asm.mov(:eax, slot.call(SHAPE_FRAME))
              asm.inc(:eax)
              asm.cmp(:eax, 8)
              asm.jb("rt_music_shapes_kept")
              asm.mov(:eax, 4)
              asm.label("rt_music_shapes_kept")
              asm.mov(slot.call(SHAPE_FRAME), :eax)
              asm.label("rt_music_shapes_next")
              asm.inc(at.call(CHANGES_WALK))
              asm.cmp(at.call(CHANGES_WALK), SOUNDING_CHANNELS)
              asm.jb("rt_music_shapes_voice")
              asm.ret
            end

            # The routines of the music volume. ES is the art segment, as everywhere in the player.
            #
            # rt_music_relevel: the music volume has moved (Reference::Player#apply_music_volume): every voice
            # holding a note takes the new level, in the order the voices first took one, each through its part's
            # loudness group. A note of no volume is held but gives nothing to write. Changes EAX, EBX, ECX, EDX
            # and ESI.
            #
            # rt_music_note_loudness: DI = the part's entry, the note being played (NOTE): its volume as written is
            # held for a new level to reach, unless it fades by itself, which a new level only reaches at the next
            # note (IR::Tunes.changes_by_itself?), and its loudness at the level is written and logged.
            #
            # rt_music_loudness: DX = the part's entry, ECX = a volume as written: the part's loudness group for
            # that volume at the level. Changes EAX, EBX and ESI.
            #
            # rt_music_track: DI = the part's entry, ECX = the volume as written, now held on the part's channel.
            # rt_music_untrack: EAX = a channel whose note is held no longer, as a sound effect takes its voice.
            # rt_music_untrack_all: no voice holds a note, as a song is silenced (Reference::Player#silence_song).
            def self.emit_level(asm, memory, at, table, table_at, timer)
              m = SongTable
              full = IR::Tunes::FULL_LEVEL
              level = at.call(timer ? LEVEL_HEARD : IR::Tunes::LEVEL)
              heard = !timer.nil?
              seen = at.call(LEVEL_SEEN)
              indexed = ->(name, extra = 0) { X86.mem(:bx, memory[name] + extra, size: 32) }
              asm.label("rt_music_relevel")
              asm.mov(:eax, level)
              asm.xor(:eax, full) unless heard
              asm.cmp(:eax, seen)
              asm.jne("rt_music_relevel_moved")
              asm.ret
              asm.label("rt_music_relevel_moved")
              asm.mov(seen, :eax)
              asm.mov(at.call(SOUNDING_WALK), 0)
              asm.label("rt_music_relevel_next")
              asm.mov(:eax, at.call(SOUNDING_WALK))
              asm.cmp(:eax, at.call(SOUNDING_END))
              asm.jae("rt_music_relevel_done")
              asm.inc(at.call(SOUNDING_WALK))
              asm.shl(:eax, 2)
              asm.mov(:bx, :ax)
              asm.mov(:eax, indexed.call(SOUNDING_ORDER))
              asm.shl(:eax, 2)
              asm.mov(:bx, :ax)
              asm.mov(:ecx, indexed.call(SOUNDING_VOLUMES))
              asm.dec(:ecx)
              asm.je("rt_music_relevel_next") # a note of no volume
              asm.mov(:edx, indexed.call(SOUNDING_ENTRIES))
              asm.call("rt_music_loudness")
              asm.jmp("rt_music_relevel_next")
              asm.label("rt_music_relevel_done")
              asm.ret

              asm.label("rt_music_loudness")
              asm.mov(:eax, seen)
              asm.xor(:eax, full)
              asm.imul(:eax, :ecx)
              asm.shr(:eax, IR::Tunes::LEVEL_SHIFT)
              asm.add(:ax, :ax)
              asm.mov(:si, :dx)
              asm.mov(:bx, table.call(:si, m::LOUDNESS_GROUPS))
              asm.add(:bx, table_at)
              asm.add(:bx, :ax)
              asm.mov(:ax, table.call(:bx, 0))
              asm.add(:ax, table_at)
              asm.mov(:si, :ax)
              asm.call("rt_music_group")
              asm.ret

              asm.label("rt_music_note_loudness")
              asm.mov(:bx, X86.mem(nil, memory[NOTE], size: 16))
              asm.movzx(:ecx, table.call(:bx, m::NOTE_VOLUME))
              asm.movzx(:edx, :di)
              asm.test(:ecx, m::RINGS_ALONE)
              asm.jne("rt_music_note_rings")
              asm.and(:ecx, m::PLAIN_VOLUME)
              asm.call("rt_music_track")
              asm.jmp("rt_music_note_loud")
              asm.label("rt_music_note_rings")
              asm.and(:ecx, m::PLAIN_VOLUME)
              asm.movzx(:eax, table.call(:di, m::CHANNEL))
              asm.call("rt_music_untrack")
              asm.label("rt_music_note_loud")
              asm.call("rt_music_loudness")
              asm.ret

              asm.label("rt_music_track")
              asm.movzx(:esi, table.call(:di, m::CHANNEL))
              asm.mov(:ebx, :esi)
              asm.shl(:ebx, 2)
              asm.cmp(indexed.call(SOUNDING_VOLUMES), 0)
              asm.jne("rt_music_track_known")
              asm.mov(:eax, at.call(SOUNDING_END))
              asm.shl(:eax, 2)
              asm.push(:ebx)
              asm.mov(:bx, :ax)
              asm.mov(indexed.call(SOUNDING_ORDER), :esi)
              asm.pop(:ebx)
              asm.inc(at.call(SOUNDING_END))
              asm.label("rt_music_track_known")
              asm.mov(:eax, :ecx)
              asm.inc(:eax)
              asm.mov(indexed.call(SOUNDING_VOLUMES), :eax)
              asm.mov(indexed.call(SOUNDING_ENTRIES), :edx)
              asm.ret

              asm.label("rt_music_untrack")
              asm.push(:ebx)
              asm.push(:ecx)
              asm.push(:edx)
              asm.push(:esi)
              asm.mov(:ebx, :eax)
              asm.shl(:ebx, 2)
              asm.cmp(indexed.call(SOUNDING_VOLUMES), 0)
              asm.je("rt_music_untrack_done")
              asm.mov(indexed.call(SOUNDING_VOLUMES), 0)
              asm.xor(:ecx, :ecx)
              asm.label("rt_music_untrack_find")
              asm.mov(:esi, :ecx)
              asm.shl(:esi, 2)
              asm.cmp(X86.mem(:si, memory[SOUNDING_ORDER], size: 32), :eax)
              asm.je("rt_music_untrack_shift")
              asm.inc(:ecx)
              asm.jmp("rt_music_untrack_find")
              asm.label("rt_music_untrack_shift")
              asm.inc(:ecx)
              asm.cmp(:ecx, at.call(SOUNDING_END))
              asm.jae("rt_music_untrack_shifted")
              asm.mov(:esi, :ecx)
              asm.shl(:esi, 2)
              asm.mov(:edx, X86.mem(:si, memory[SOUNDING_ORDER], size: 32))
              asm.mov(X86.mem(:si, memory[SOUNDING_ORDER] - 4, size: 32), :edx)
              asm.jmp("rt_music_untrack_shift")
              asm.label("rt_music_untrack_shifted")
              asm.dec(at.call(SOUNDING_END))
              asm.label("rt_music_untrack_done")
              asm.pop(:esi)
              asm.pop(:edx)
              asm.pop(:ecx)
              asm.pop(:ebx)
              asm.ret

              asm.label("rt_music_untrack_all")
              SOUNDING_CHANNELS.times { |channel| asm.mov(at.call(SOUNDING_VOLUMES, channel * 4), 0) }
              asm.mov(at.call(SOUNDING_END), 0)
              asm.ret
            end
          end
        end
      end
    end
  end
end
