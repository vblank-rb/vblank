# frozen_string_literal: true

module VBlank
  module IR
    module Backends
      class GBC
        module Runtime
          # The frame: waiting for the screen, the buttons, stopping, and going wrong.
          #
          # The console draws the screen a line at a time, 144 of them, and then rests for ten more
          # lines' worth of time — the vertical blank — before it starts again. Only in that rest can
          # the picture be changed without the change showing half way down the screen, so a pass of
          # the game loop ends by waiting for it (rt_wait_vblank): the processor sleeps (HALT) until
          # the blank's interrupt wakes it. Then what the pass changed in the picture is copied to
          # the console (Runtime::Picture#upload, the sprite table above all), and the buttons are
          # read for the next pass.
          #
          # A pass that takes longer than a frame finds the blank already gone by the time it waits,
          # and waits for the next one: the game slows down rather than tearing.
          #
          # What the run is doing is kept where a reader of the running cartridge can find it
          # (GBC::HeadlessRun): how many passes have ended, which pass the screen is showing, whether
          # the game is waiting at a frame boundary, and whether it has stopped or gone wrong and why.
          module Frame
            # How the game stands, in State's first byte.
            RUNNING = 0
            HALTED = 1
            WENT_WRONG = 2

            # What went wrong, in Fault's first byte: the number every cartridge console's runtime
            # keeps for it (Backends::CartridgeFaults, Frame::LIST_FULL and the rest).
            include CartridgeFaults

            # Where the reader finds each of them: the place in work memory each was given.
            STATE = "rt state" # RUNNING, HALTED or WENT_WRONG
            WAITING = "rt waiting" # 1 while the game waits for its next frame's buttons
            PASSES = "rt passes" # Passes of the game loop ended, 32 bits
            SHOWN = "rt shown" # The pass whose picture the console shows, 32 bits
            HELD = "rt held"
            SEEN = "rt seen"
            PRESSED = "rt pressed"
            FAULT = "rt fault" # What went wrong, then the list, then two numbers that give how
            # Set by whoever reads the run (GBC::HeadlessRun) when it has the pass it wanted last:
            # the game then shows that pass and goes no further, so nothing it would do next —
            # writing its save memory above all — happens after the moment the run ended on.
            HOLD = "rt hold"
            # Set by the same reader when it has taken the last of the passes it compares one by
            # one: the boundary after it is where the interpreter stops a run, before it moves
            # anything on, so the game's timers do not move on there either.
            LAST_PASS_TAKEN = "rt last pass taken"
            # The number of the last pass that reader compares, in a game whose tick handler waits
            # (LoweringPlan#keeps_last_pass_number?), nought until it is written: a boundary ending a later pass
            # moves nothing on. Such a game can end two passes in one frame, the reader seeing neither.
            LAST_PASS = "rt last pass"
            # How many frames a pass took (IR::Frames). The screen's interrupt counts every frame it
            # draws (FRAMES, 32 bits, which a reader of the run reads too), whatever the game is
            # doing; where a pass's wait ends, the frames since the last wait ended are what that
            # pass answers for (STEP_TAKEN), held between one and IR::Frames::MOST.
            FRAMES = "rt frames"
            FRAMES_MARK = "rt frames mark"
            STEP_TAKEN = "rt step"
            FRAMES_TAKEN = "rt frames taken" # The same, not held at the cap: what IR::Frames::COUNT moves on by
            # ...and the real number for each of the last STEPS_KEPT passes, by the pass's number
            # (PASSES) less its multiples of STEPS_KEPT, for a reader of the run: the music and the
            # buttons take every frame, past the cap.
            STEPS = "rt steps"
            STEPS_KEPT = 16
            # The buttons as the interrupt reads them, on every frame: held at the last, and every
            # one that went down on any of them since the last wait ended.
            PAD_HELD = "rt pad held"
            PAD_PRESSED = "rt pad pressed"
            # The frames of music owed: drawn while the game was in the middle of a pass, and played
            # where the pass ends (see rt_vblank_interrupt).
            MUSIC_OWED = "rt music owed"
            # 1 once a sprite placed in this pass was found showing a picture not up (rt_picture_not_up).
            PICTURE_NOT_UP_NOTED = "rt picture not up"
            # rt_groups_together's own: where the record's slots start, how many slots, how many of its
            # lists of groups are left to try (two bytes), the list being tried (where its groups
            # start, how many) and where the next list starts.
            TOGETHER = "rt groups together"
            TOGETHER_SLOTS = 0
            TOGETHER_COUNT = 2
            TOGETHER_LISTS_LEFT = 3
            TOGETHER_LIST = 5
            TOGETHER_LENGTH = 7
            TOGETHER_NEXT = 8
            TOGETHER_BYTES = 10

            # The frames the screen was off for, from power-on to the game's first frame, in a game that
            # reads `frames_since_power_on` (#emit_dark_start). The screen's interrupt counts every
            # frame it draws, and a screen that is off draws none; the timer counts on regardless.
            # Its counts come TIMER_COUNTS_A_FRAME to a frame — a frame is a whole number of them —
            # and it interrupts every DARK_COUNTS, which divides that, so DARK_TICKS_A_FRAME of its
            # interrupts are exactly a frame.
            DARK_FRAMES = "rt frames dark" # 16 bits, which a reader of the run reads too
            DARK_TICKS = "rt dark ticks" # The timer's interrupts since the last whole frame
            DARK_IN_MEMORY = "rt dark in memory" # 1 once the count is kept in memory (#emit_dark_to_memory)
            # ...and DARK_OVER there once the screen is on, from when a game that plays a recording has
            # the timer for its samples (#emit_dark_end, #emit_timer_tick).
            DARK_OVER = 2
            TIMER_COUNTS_A_FRAME = Console.described(:gbc).then { |gbc| gbc.cycles_a_frame / gbc.sample_timer_step }
            DARK_COUNTS = (1..256).select { |counts| (TIMER_COUNTS_A_FRAME % counts).zero? }.max
            DARK_TICKS_A_FRAME = TIMER_COUNTS_A_FRAME / DARK_COUNTS
            # Timer counts by which the dark count's frames end before an emulator's
            # (#emit_dark_start): the five from the screen going off to the timer starting, and
            # sixteen more.
            DARK_LEAD_COUNTS = 21

            module_function

            # Does the game count the frames its screen was off for (#emit_dark_start)?
            def dark?(memory) = memory.reserved?(DARK_FRAMES)

            # +dark+ means the game counts the frames its screen was off for.
            def reserve(memory, together: false, dark: false)
              if dark
                memory.reserve(DARK_FRAMES, 2)
                memory.reserve(DARK_TICKS, 1)
                memory.reserve_quick(DARK_IN_MEMORY, 1)
              end
              memory.reserve(TOGETHER, TOGETHER_BYTES) if together
              memory.reserve(STATE, 1)
              memory.reserve(WAITING, 1)
              memory.reserve(PASSES, 4)
              memory.reserve(SHOWN, 4)
              memory.reserve(HELD, 1)
              memory.reserve(SEEN, 1)
              memory.reserve(PRESSED, 1)
              memory.reserve(FAULT, 11)
              memory.reserve(HOLD, 4)
              memory.reserve(LAST_PASS_TAKEN, 4) # the reader writes four bytes at a time
              memory.reserve(FRAMES, 4)
              memory.reserve(FRAMES_MARK, 1)
              memory.reserve(STEP_TAKEN, 1)
              memory.reserve(FRAMES_TAKEN, 1)
              memory.reserve(STEPS, STEPS_KEPT)
              memory.reserve(PAD_HELD, 1)
              memory.reserve(PAD_PRESSED, 1)
              memory.reserve(MUSIC_OWED, 1)
              memory.reserve(PICTURE_NOT_UP_NOTED, 1)
            end

            # LAST_PASS, in a game whose tick handler waits (LoweringPlan#keeps_last_pass_number?).
            def reserve_last_pass(memory) = memory.reserve(LAST_PASS, 4)

            # Returns from rt_frame_begins_unless_last when LAST_PASS is written and the pass that just ended
            # (PASSES) comes after it: LAST_PASS less PASSES, a byte at a time from the lowest, borrows out of
            # the top byte. Neither count is ever negative, so the borrow is the answer.
            def emit_return_past_last_pass(asm, memory)
              asm.load(:hl, memory[LAST_PASS])
              asm.load(:a, [:hli])
              3.times do |i|
                asm.or_a([:hl])
                asm.inc(:hl) unless i == 2
              end
              asm.jump(:z, "rt_frame_begins")
              asm.load(:hl, memory[PASSES])
              asm.load(:de, memory[LAST_PASS])
              4.times do |i|
                asm.load(:a, [:de])
                i.zero? ? asm.sub_a([:hl]) : asm.sbc_a([:hl])
                next if i == 3

                asm.inc(:hl)
                asm.inc(:de)
              end
              asm.ret(:c)
            end

            # +together+ means the game has picture groups with more than one slot, which
            # rt_groups_together asks of. +count_at+ is where the game keeps IR::Frames::COUNT, in a
            # game that counts the frames its screen was off for.
            # +songs+ means the game plays music (GBC::Music#any?): a frame of it the game waits for
            # is then played after the blank's copies (#emit_wait_with_songs), with the display's
            # interrupt let in where +rows_bent+ means it bends a background's rows.
            # +plays_on+ means its songs and sound effects play on once it is over (#emit_playing_on).
            def emit(asm, memory, together: false, count_at: nil, songs: false, rows_bent: false, plays_on: false, sounds: false)
              raise ArgumentError, "a game that counts its dark frames needs count_at:" if dark?(memory) && count_at.nil?

              clips = Clips.any?(memory)
              rumble = Rumble.any?(memory)
              blank = DriverTimer.blank?(memory)
              h = Console::GBCHardware
              vblank = memory.quick(1)

              # The interrupt that signals a frame has been drawn. The frame is counted, and the buttons
              # read, so a pass that spans several frames answers for each of them, as the
              # interpreter's does (Reference#advance_frame, #read_buttons).
              #
              # The music plays a frame for every frame drawn (Runtime::Music), but where the pass
              # that spans it ends. The interpreter plays a pass's frames of music after everything
              # the pass did, so a tune named, stopped or turned down half way through a pass that
              # spans three frames is named before all three; played here as they come, the frames
              # before the word would be played without it. So a frame drawn while the game is in
              # the middle of a pass is owed (MUSIC_OWED), and the owed frames are played as the pass
              # ends (rt_wait_vblank) — a game that keeps up is always waiting by then, and owes
              # nothing.
              #
              # A recording playing (Runtime::Clips) wants a sample every few hundred cycles,
              # and the processor takes no interrupt while it is in one, so the music and the buttons
              # would hold a clip's samples back until they were done, every frame: a buzz at the
              # frame's own rate. So in a game that plays one, the timer's interrupt alone is let in
              # while this one runs, and the switches are put back as it ends.
              memory.in_sound_view do # it can come with the sound bank in view
                asm.label("rt_vblank_interrupt")
                %i[af bc de hl].each { |pair| asm.push(pair) }
                asm.call("rt_bar_sprites_back") if memory.reserved?(Picture::BAR_COVERS)
                if clips # the timer's samples go on
                  asm.load_high(:a, h::IE)
                  asm.push(:af)
                  asm.and_a(h::INT_STAT) # a bent screen's lines go on being drawn
                  asm.or_a(h::INT_TIMER)
                  asm.load_high(h::IE, :a)
                  LineWakes.emit_hold_off(asm, memory) # no wake starts until this frame is counted
                  asm.ei
                end
                # A blank that comes while owed music plays waits for the music to end, so this
                # interrupt can run on lines being drawn, and a bent row must not wait for it.
                line_let_in = songs && Music.line_interrupt_let_in?(memory, rows_bent)
                if line_let_in # a bent screen's lines go on being drawn
                  asm.load_high(:a, h::IE)
                  asm.push(:af)
                  asm.and_a(h::INT_STAT)
                  asm.load_high(h::IE, :a)
                  asm.ei
                end
                if songs && blank
                  # The blank's wake plays where the blank comes while the game is mid-pass, hearing
                  # the requests the passes before it published (Runtime::DriverTimer). Once a pass
                  # is over and this is the blank that ends it, the game owes the frame instead: the
                  # wait plays it after the blank's copies, which the game makes and an interrupt
                  # cannot, so a song's first frame does not tear the picture
                  # (#emit_wait_with_songs).
                  asm.load(:hl, memory[FRAMES])
                  asm.call("rt_increment32")
                  asm.load(:a, [memory[DriverTimer::END_DECIDED]])
                  asm.and_a(:a)
                  asm.jump_relative(:nz, "rt_vblank_music_owe")
                  asm.load(:a, 1)
                  asm.call("rt_blank_wake")
                  asm.jump_relative("rt_vblank_music_done")
                  asm.label("rt_vblank_music_owe")
                  asm.load(:hl, memory[MUSIC_OWED])
                  asm.inc([:hl])
                  asm.label("rt_vblank_music_done")
                elsif songs
                  # Every frame's music is owed, the game waiting or not: a waiting game plays it as
                  # it wakes, after the blank's copies (#emit_wait_with_songs). A recording's frame
                  # is owed to the wakes (Runtime::LineWakes).
                  asm.load(:hl, memory[MUSIC_OWED])
                  asm.inc([:hl])
                  emit_clip_frame_owed(asm, memory)
                else
                  # A recording's frame is counted at its own blank, the game mid-pass or waiting:
                  # it moves no picture, so it need not wait for the blank's copies, and a pass of
                  # several frames brings a loop round at the blank it comes round in.
                  unless clips
                    asm.load(:a, [memory[WAITING]])
                    asm.and_a(:a)
                    asm.jump_relative(:nz, "rt_vblank_music")
                    asm.load(:hl, memory[MUSIC_OWED])
                    asm.inc([:hl])
                    asm.jump_relative("rt_vblank_music_done")
                  end
                  asm.label("rt_vblank_music")
                  emit_clip_frame(asm, memory) # the mix's frame before the tune's
                  emit_clip_frame_owed(asm, memory)
                  asm.call("rt_music_tick")
                  asm.call("rt_rumble_tick") if rumble # the motor moves on with the music (Runtime::Rumble)
                  asm.label("rt_vblank_music_done")
                end
                asm.call("rt_pad_read")
                unless songs && blank # counted before the wake it plays
                  asm.load(:hl, memory[FRAMES])
                  asm.call("rt_increment32")
                end
                asm.call("rt_timer_start_unless_on") if DriverTimer.any?(memory) && !LineWakes.any?(memory)
                asm.load(:a, 1)
                asm.load_high(vblank, :a)
                if line_let_in
                  asm.di
                  asm.pop(:af)
                  asm.load_high(h::IE, :a)
                end
                if clips # the timer's samples go on
                  asm.di
                  LineWakes.emit_let_on(asm, memory)
                  asm.pop(:af)
                  asm.load_high(h::IE, :a)
                end
                if LineWakes.any?(memory) # after the switches are put back: it switches its own on
                  asm.call("rt_timer_start_unless_on")
                  asm.call("rt_wake_check")
                end
                %i[hl de bc af].each { |pair| asm.pop(pair) }
                asm.reti
              end

              # The end of a pass: count it, move on what keeps time by the frame, mark the game as
              # waiting, and wait for the screen.
              #
              # What keeps time by the frame (the game's timers, rt_frame_begins) moves on here, in
              # the wait and before the game is marked as waiting, because that is where the
              # interpreter moves it on: at the frame boundary, before anything is read of the frame
              # (Reference#advance_frame). So whoever reads the game while it waits reads it with
              # this boundary's ticks counted.
              #
              # Before the scan that finds what to send, since a tick's handler can draw. A painted
              # screen on a Color is one page, tear-free or not (Console::Description's
              # painted_pages), so what a handler paints at the boundary is in the picture that
              # frame shows, as it is to the interpreter.
              asm.label("rt_wait_vblank")
              asm.load(:hl, memory[PASSES])
              asm.call("rt_increment32")
              asm.xor_a(:a)
              asm.load_high(vblank, :a)
              asm.call("rt_frame_begins_unless_last")
              asm.label("rt_wait_vblank_after_end") if plays_on # where a game that is over comes in (#emit_playing_on)
              asm.call("rt_tint_owed") # the colours the pass changed, walked once (Picture#emit_tint)
              asm.call("rt_paint_scan")
              pass_sleep = DriverTimer.requests?(memory) ? "rt_sleep_until_pass_blank" : "rt_sleep_until_vblank"
              if songs
                emit_wait_with_songs(asm, memory, count_at, pass_sleep)
              else
                # Waiting from here, and the music owed by the frames the pass spanned played first,
                # with the interrupt held off so a frame drawn now is played after them. In a game that
                # plays a recording, only the screen's is held off: a frame behind can owe several, and
                # the timer's samples go on between them, as they do in the screen's interrupt.
                if clips # the timer's samples go on
                  asm.load_high(:a, h::IE)
                  asm.push(:af)
                  asm.and_a(h::INT_STAT) # a bent screen's lines go on being drawn
                  asm.or_a(h::INT_TIMER)
                  asm.load_high(h::IE, :a)
                  LineWakes.emit_hold_off(asm, memory) # no wake before the frames owed are played
                else
                  asm.di
                end
                asm.load(:a, 1)
                asm.load([memory[WAITING]], :a)
                asm.label("rt_wait_vblank_owed")
                asm.load(:a, [memory[MUSIC_OWED]])
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_wait_vblank_paid")
                asm.dec(:a)
                asm.load([memory[MUSIC_OWED]], :a)
                emit_clip_frame(asm, memory)
                asm.call("rt_music_tick")
                asm.call("rt_rumble_tick") if rumble
                asm.jump_relative("rt_wait_vblank_owed")
                asm.label("rt_wait_vblank_paid")
                asm.call("rt_clip_frames_owed") if LineWakes.any?(memory)
                if clips # the timer's samples go on
                  emit_owed_over(asm, memory)
                else
                  asm.ei
                end
                asm.load_high(:a, h::LCDC)
                asm.bit(7, :a)
                asm.jump_relative(:nz, "rt_wait_vblank_sleep")
                # The screen is still off: this is the first frame. Everything set up so far is
                # copied while nothing is being drawn, and the screen comes on showing it.
                asm.call("rt_upload_whole")
                emit_display_on_first(asm, memory)
                asm.call(pass_sleep)
                emit_add_dark_frames(asm, memory, count_at) if dark?(memory)
                # A wake on the frame's pace at the first blank belongs to the pass that blank ends,
                # which has no copies of its own to wait for.
                asm.call("rt_timer_run_held_for_blank") if DriverTimer.changes_clock?(memory)
                asm.di
                asm.jump_relative("rt_wait_vblank_buttons")
                asm.label("rt_wait_vblank_sleep")
                Picture.emit_upload_share_begin_call(asm) if Picture.upload_shares?(memory)
                asm.call(pass_sleep)
                asm.call("rt_upload_whole")
                asm.call("rt_shown_is_passes")
              end
              # The reader of a running cartridge takes each pass's sounds where the game reaches
              # this label (GBC::SoundLog), so it is reached with interrupts held off: one taken just
              # as the processor reaches it comes back to it, and the pass would be counted twice.
              asm.call("rt_timer_run_held_for_blank") if DriverTimer.any?(memory)
              if blank && songs
                emit_wait_settled(asm, memory)
              else
                asm.di
              end
              asm.label("rt_wait_vblank_buttons")
              if blank && songs # no longer waiting before a blank can be taken, so it plays its own wake
                asm.xor_a(:a)
                asm.load([memory[WAITING]], :a)
              end
              if DriverTimer.requests?(memory) # the next pass's end is not decided yet
                asm.xor_a(:a)
                asm.load([memory[DriverTimer::END_DECIDED]], :a)
              end
              # Beside a sound timer the frame count is taken with them held off, in E, for
              # rt_read_buttons: a blank taken first would be one more than the wakes were sorted
              # by.
              if DriverTimer.any?(memory)
                asm.load(:a, [memory[FRAMES]])
                asm.load(:e, :a)
              end
              asm.load(:a, [memory[HOLD]])
              asm.ei
              asm.and_a(:a)
              asm.jump(:nz, "rt_stopped")
              asm.call("rt_read_buttons")
              unless blank && songs # cleared with the interrupt held off, above
                asm.xor_a(:a)
                asm.load([memory[WAITING]], :a)
              end
              asm.call("rt_timer_restamp") if DriverTimer.any?(memory) && !blank
              asm.jump("rt_timer_run_waiting") if DriverTimer.any?(memory)
              asm.ret

              # Sleeping until the blank. The processor sleeps until any interrupt, so it sleeps again
              # until the screen's has signalled a blank began. A pass that ends late can find one begun
              # already, and that one is passed over for the next. Slept through, the next interrupt
              # to wake the game would be — in a game that bends rows — the display's own, as the
              # first line of the frame ends: the blank's copies would run while the screen is drawn,
              # the first rows bent wrong, and an interrupt taken during the sprite table's copy
              # would start the console again (rt_oam_dma_held). Used at once, the game would never be
              # waiting as a frame begins, where the reader of a running cartridge looks for it
              # (GBC::HeadlessRun). Interrupts are held off while the blank is forgotten, so the
              # screen's cannot signal one began between that and the sleep; they come back on after
              # the instruction that follows, the sleep itself.
              asm.label("rt_sleep_until_vblank")
              asm.di
              asm.xor_a(:a)
              asm.load_high(vblank, :a)
              if DriverTimer.requests?(memory)
                emit_sleep_beside_timer(asm, vblank)
              else
                asm.ei
                asm.label("rt_sleep_until_vblank_halt")
                asm.halt
                asm.load_high(:a, vblank)
                asm.and_a(:a)
                asm.jump_relative(:z, "rt_sleep_until_vblank_halt")
              end
              asm.xor_a(:a)
              asm.load_high(vblank, :a)
              asm.ret

              emit_sleep_until_pass_blank(asm, vblank, DriverTimer.blank?(memory)) if DriverTimer.requests?(memory)

              # What keeps time by the frame, moved on — unless the reader has taken the last pass it
              # compares, after which the interpreter moves nothing on (LAST_PASS_TAKEN).
              asm.label("rt_frame_begins_unless_last")
              asm.load(:a, [memory[LAST_PASS_TAKEN]])
              asm.and_a(:a)
              asm.ret(:nz)
              emit_return_past_last_pass(asm, memory) if memory.reserved?(LAST_PASS)
              asm.jump("rt_frame_begins")

              asm.label("rt_shown_is_passes")
              asm.load(:hl, memory[PASSES])
              asm.load(:de, memory[SHOWN])
              4.times do
                asm.load(:a, [:hli])
                asm.load([:de], :a)
                asm.inc(:de)
              end
              asm.ret

              # The screen on, with the switches the picture wants.
              asm.label("rt_display_on")
              asm.load(:a, [memory[Picture::LCDC_WANTED]])
              asm.or_a(h::LCDC_ON)
              asm.load_high(h::LCDC, :a)
              asm.ret

              emit_dark_tick(asm, memory) if dark?(memory)
              emit_timer_tick(asm, memory) if dark?(memory) && timer_after_dark(memory)
              emit_increment(asm)
              emit_buttons(asm, memory)
              emit_stopping(asm, memory, plays_on, sounds: sounds)
              emit_groups_together(asm, memory) if together
              emit_music_owed(asm, memory, rows_bent) if songs
            end

            # The end of a wait in a game on the blank clock with music: interrupts held off, and
            # the frames owed played until none is left with them off. rt_music_owed lets
            # interrupts back in as it returns, so a blank taken between that and the DI here was
            # owed while the game was still marked as waiting, and nothing played it until the next
            # pass's wait, a pass late. Looking again under DI, and clearing the mark before the EI
            # that follows (rt_wait_vblank_buttons), leaves a blank no gap to be owed in: one that
            # comes after the mark is cleared plays its wake from the interrupt.
            def emit_wait_settled(asm, memory)
              asm.label("rt_wait_vblank_settle")
              asm.di
              asm.load(:a, [memory[MUSIC_OWED]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_wait_vblank_buttons")
              asm.ei # as every other call of it: it holds off what it must, and a recording's samples go on
              asm.call("rt_music_owed")
              asm.jump_relative("rt_wait_vblank_settle")
            end

            # rt_sleep_until_pass_blank: the sleep that ends a pass in a game whose sounds go on a
            # request list. rt_timer_publish stamps them and forgets the blank in one step, so the
            # sleep is entered past the forgetting and ends on the blank they name. Where that blank
            # has begun already by now, the pass's copies are too late for it: the requests are
            # stamped again with the blank after it (rt_timer_publish_again), and the sleep ends on
            # that one. Once only, so a pass end that always takes longer than a frame goes on. On
            # the blank's clock (+blank+) no wake runs there, so the named blank stands.
            # rt_blank_forget is the publish's half of rt_sleep_until_vblank.
            def emit_sleep_until_pass_blank(asm, vblank, blank)
              asm.label("rt_sleep_until_pass_blank")
              asm.call("rt_timer_publish")
              unless blank
                asm.load_high(:a, vblank)
                asm.and_a(:a)
                asm.jump(:z, "rt_sleep_until_vblank_look")
                asm.call("rt_timer_publish_again")
              end
              asm.jump("rt_sleep_until_vblank_look")
              asm.label("rt_blank_forget")
              asm.xor_a(:a)
              asm.load_high(vblank, :a)
              asm.ret
            end

            # The sleep in a game whose sounds go on a request list, entered with interrupts off.
            # There the timer interrupts too, and a wake of it can end with the blank's interrupt
            # pending: taken between the look at the flag and the HALT, it would set the flag and
            # the HALT would sleep on to the next wake, many lines into the frame, with the blank's
            # copies still to make. So the look and the HALT are made with interrupts off. A HALT
            # then still ends when an interrupt is asked for (Pan Docs, "halt"), and the interrupt
            # is taken after it. The NOP after the HALT is the byte the processor reads twice where
            # one was asked for already, and the NOP after EI is where the interrupt is taken.
            #
            # Must keep rt_sleep_until_vblank_halt on the HALT itself: an emulator charges the sleep
            # to that address, and the profiler knows the sleep by the label (GBCProfiler::SLEEPS).
            def emit_sleep_beside_timer(asm, vblank)
              asm.label("rt_sleep_until_vblank_look")
              asm.di
              asm.load_high(:a, vblank)
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_sleep_until_vblank_done")
              asm.label("rt_sleep_until_vblank_halt")
              asm.halt
              asm.nop
              asm.ei
              asm.nop
              asm.jump_relative("rt_sleep_until_vblank_look")
              asm.label("rt_sleep_until_vblank_done")
              asm.ei
            end

            # The wait in a game with music, whose frames of it are all owed (rt_vblank_interrupt): those
            # the pass spanned are played before the game sleeps, and the one it wakes for after the
            # blank's copies. A song's first frame reads every part's first note and writes the wave
            # voice's waveform, which takes longer than the blank leaves, and played first it pushed
            # the colours and the sprites the pass changed past the blank, part way down the frame:
            # the frame a song starts on showed torn, or without the change at all.
            def emit_wait_with_songs(asm, memory, count_at, pass_sleep)
              asm.load(:a, 1)
              asm.load([memory[WAITING]], :a)
              asm.call("rt_music_owed")
              asm.load_high(:a, Console::GBCHardware::LCDC)
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_wait_vblank_sleep")
              # The screen is still off: this is the first frame. Everything set up so far is
              # copied while nothing is being drawn, and the screen comes on showing it.
              asm.call("rt_upload_whole")
              emit_display_on_first(asm, memory)
              asm.call(pass_sleep)
              emit_add_dark_frames(asm, memory, count_at) if dark?(memory)
              asm.call("rt_music_owed")
              if DriverTimer.blank?(memory)
                asm.jump_relative("rt_wait_vblank_settle")
              else
                # A wake on the frame's pace at the first blank belongs to the pass that blank ends,
                # which has no copies of its own to wait for.
                asm.call("rt_timer_run_held_for_blank") if DriverTimer.changes_clock?(memory)
                asm.di
                asm.jump_relative("rt_wait_vblank_buttons")
              end
              asm.label("rt_wait_vblank_sleep")
              Picture.emit_upload_share_begin_call(asm) if Picture.upload_shares?(memory)
              asm.call(pass_sleep)
              asm.call("rt_upload_whole")
              asm.call("rt_shown_is_passes")
              if LineWakes.any?(memory)
                # A wake in the frame's last line is found as the blank begins, a line late: it is
                # held for the copies, and it plays before the recording moves on to the new frame.
                asm.call("rt_timer_run_held_for_blank")
                asm.ei
              end
              asm.call("rt_music_owed")
            end

            # rt_music_owed: every frame of music owed, played in order, with the screen's interrupt
            # held off so a frame drawn meanwhile is owed after them. In a game that plays a
            # recording only the screen's is held off: the timer's samples go on between them.
            # In one that bends rows, the display's goes on (Music#emit_line_interrupt_let_in).
            def emit_music_owed(asm, memory, rows_bent)
              h = Console::GBCHardware
              clips = Clips.any?(memory)
              asm.label("rt_music_owed")
              if Music.line_interrupt_let_in?(memory, rows_bent)
                asm.di
                Music.emit_line_interrupt_let_in(asm, memory, rows_bent) { emit_owed_frames(asm, memory) }
                asm.ei
                return asm.ret
              end
              if clips # the timer's samples go on
                asm.load_high(:a, h::IE)
                asm.push(:af)
                asm.and_a(h::INT_STAT) # a bent screen's lines go on being drawn
                asm.or_a(h::INT_TIMER)
                asm.load_high(h::IE, :a)
                LineWakes.emit_hold_off(asm, memory) # no wake before the frames owed are played
              else
                asm.di
              end
              emit_owed_frames(asm, memory)
              if clips # the timer's samples go on
                emit_owed_over(asm, memory)
              else
                asm.ei
              end
              asm.ret
            end

            def emit_owed_frames(asm, memory)
              asm.label("rt_music_owed_next")
              asm.load(:a, [memory[MUSIC_OWED]])
              asm.and_a(:a)
              asm.jump_relative(:z, "rt_music_owed_paid")
              if DriverTimer.blank?(memory) # a wake that hears its requests (rt_blank_wake)
                asm.load(:c, :a)
                asm.dec(:a)
                asm.load([memory[MUSIC_OWED]], :a)
                asm.load(:a, :c)
                asm.call("rt_blank_wake")
              else
                asm.dec(:a)
                asm.load([memory[MUSIC_OWED]], :a)
                emit_clip_frame(asm, memory)
                asm.call("rt_music_tick")
                asm.call("rt_rumble_tick") if Rumble.any?(memory)
              end
              asm.jump_relative("rt_music_owed_next")
              asm.label("rt_music_owed_paid")
              asm.call("rt_clip_frames_owed") if LineWakes.any?(memory)
            end

            # A frame of the recording counted beside a frame of music. Where the wakes move it on
            # (Runtime::LineWakes) it is only counted as owed, at its blank.
            def emit_clip_frame(asm, memory)
              asm.call("rt_clip_frame") if Clips.any?(memory) && !LineWakes.any?(memory)
            end

            def emit_clip_frame_owed(asm, memory)
              return unless LineWakes.any?(memory)

              asm.load(:hl, memory[LineWakes::CLIP_OWED])
              asm.inc([:hl])
            end

            # The end of the frames owed in a game that plays a recording: the interrupts put back,
            # and the wakes that came due meanwhile played, where they come from the display.
            def emit_owed_over(asm, memory)
              LineWakes.emit_let_on(asm, memory)
              asm.pop(:af)
              asm.load_high(Console::GBCHardware::IE, :a)
              return unless LineWakes.any?(memory)

              asm.di
              asm.call("rt_wake_check")
              asm.ei
            end

            # Counting the frames the screen is off for starts as the boot does (Runtime::Boot#emit),
            # before it clears work memory and quick memory, which take frames of their own and would
            # clear a count kept there. So until they are cleared the count is kept in DE, which
            # nothing the boot runs touches: E the timer's interrupts since the last whole frame, D
            # the frames. The timer is told to interrupt every DARK_COUNTS of its counts, and its
            # interrupt alone is let in.
            #
            # It starts as the screen goes off, which is where a screen that is off starts counting
            # frames' time, in an emulator as on the console. Its first interrupt comes DARK_LEAD_COUNTS
            # early, so each of its frames ends a little before an emulator's: the instructions from
            # the screen going off to the timer starting, and some way more, which #emit_dark_end
            # relies on.
            def emit_dark_start(asm, memory)
              h = Console::GBCHardware
              asm.xor_a(:a)
              asm.load([memory[DARK_IN_MEMORY]], :a)
              asm.load(:de, 0)
              asm.load(:a, 256 - DARK_COUNTS)
              asm.load_high(h::TMA, :a)
              asm.load(:a, 256 - DARK_COUNTS + DARK_LEAD_COUNTS)
              asm.load_high(h::TIMA, :a)
              asm.load(:a, Clips::TIMER_ON)
              asm.load_high(h::TAC, :a)
              asm.xor_a(:a)
              asm.load_high(h::IF, :a)
              asm.load(:a, h::INT_TIMER)
              asm.load_high(h::IE, :a)
              asm.ei
            end

            # ...and once memory is cleared, the count goes into it (DARK_FRAMES, DARK_TICKS) and is
            # kept there from then on. Interrupts are held off while it moves; the boot lets them in
            # again as it sets them up for the game.
            def emit_dark_to_memory(asm, memory)
              asm.di
              asm.load(:a, :e)
              asm.load([memory[DARK_TICKS]], :a)
              asm.load(:a, :d)
              asm.load([memory[DARK_FRAMES]], :a)
              asm.xor_a(:a)
              asm.load([memory[DARK_FRAMES] + 1], :a)
              asm.inc(:a)
              asm.load([memory[DARK_IN_MEMORY]], :a)
            end

            # The timer's interrupt while the screen is off: one more tick, and one more frame every
            # DARK_TICKS_A_FRAME of them, in DE or in memory (#emit_dark_start).
            def emit_dark_tick(asm, memory)
              asm.label("rt_dark_tick")
              asm.push(:af)
              asm.load(:a, [memory[DARK_IN_MEMORY]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_dark_tick_kept")
              asm.inc(:e)
              asm.load(:a, :e)
              asm.cp_a(DARK_TICKS_A_FRAME)
              asm.jump_relative(:nz, "rt_dark_tick_done")
              asm.load(:e, 0)
              asm.inc(:d)
              asm.jump_relative("rt_dark_tick_done")
              asm.label("rt_dark_tick_kept")
              asm.push(:hl)
              asm.load(:hl, memory[DARK_TICKS])
              asm.inc([:hl])
              asm.load(:a, [:hl])
              asm.cp_a(DARK_TICKS_A_FRAME)
              asm.jump_relative(:nz, "rt_dark_tick_kept_done")
              asm.xor_a(:a)
              asm.load([:hl], :a)
              asm.load(:hl, memory[DARK_FRAMES])
              asm.inc([:hl])
              asm.jump_relative(:nz, "rt_dark_tick_kept_done")
              asm.inc(:hl)
              asm.inc([:hl])
              asm.label("rt_dark_tick_kept_done")
              asm.pop(:hl)
              asm.label("rt_dark_tick_done")
              asm.pop(:af)
              asm.reti
            end

            # The screen on for the first frame, after the first frame's copy of everything set up
            # (rt_upload_whole): that copy runs with the screen off, and a frame that ends while it
            # runs is one of the frames spent setting up. PASSES is shown as the screen comes on; a
            # reader reads it with the count of frames set up, at a frame's end, and none comes
            # between the two.
            def emit_display_on_first(asm, memory)
              return emit_dark_end(asm, memory) if dark?(memory)

              asm.call("rt_shown_is_passes")
              asm.call("rt_display_on")
            end

            # ...and in a game that counts the frames its screen was off for, the timer stopped as the
            # screen comes on, so the frame that follows is the screen's interrupt's to count. In a game
            # that plays a recording the timer is the recording's from here, its interrupt left on, and
            # a clip the game played while it set up starts now (Runtime::Clips, rt_clip_start), as the
            # interpreter's mix starts it.
            #
            # Never in the first tick of the count's frame. A screen that is off draws no frames, so the
            # count is the timer's, started as the screen went off (#emit_dark_start), and a frame
            # from power-on is then a frame's time. Where the timer's frames end and where an
            # emulator's do lie a little apart. The timer's end a few of its counts sooner, by design;
            # and an emulator that ends a frame where it next looks ends it later when it looks late,
            # behind a copy that holds the processor (rt_boot_clear_video_*), by up to that copy's
            # length, a little over half a tick. Each frame after carries the move. A screen switched
            # on between the two comes on in a frame they count differently, and the first pass reads
            # one more or one less than the frames gone. Both ends fall in the first tick (about a
            # fortieth of a frame) of the count's frame, so the screen does not come on in it: setting
            # up that ends there waits for the next tick. And it comes on at once after the timer
            # stops, with interrupts held off from the look to the switch, so no tick comes between;
            # a tick due in that time is never taken, and the few instructions it covers end before
            # an emulator's frame does.
            def emit_dark_end(asm, memory)
              h = Console::GBCHardware
              clips = Clips.any?(memory)
              asm.label("rt_dark_end_wait")
              asm.di
              asm.load(:a, [memory[DARK_TICKS]])
              asm.and_a(:a)
              asm.jump_relative(:nz, "rt_dark_end_clear")
              asm.ei
              asm.halt
              asm.jump_relative("rt_dark_end_wait")
              asm.label("rt_dark_end_clear")
              asm.xor_a(:a)
              asm.load_high(h::TAC, :a)
              asm.call("rt_display_on")
              asm.call("rt_shown_is_passes")
              asm.load(:a, clips ? h::INT_VBLANK | h::INT_TIMER : h::INT_VBLANK)
              asm.load_high(h::IE, :a)
              asm.load_high(:a, h::IF)
              asm.and_a(~h::INT_TIMER & 0xFF)
              asm.load_high(h::IF, :a)
              if timer_after_dark(memory)
                asm.load(:a, DARK_OVER)
                asm.load([memory[DARK_IN_MEMORY]], :a)
              end
              if clips
                asm.load_high(:a, memory[Clips::PLAYING])
                asm.and_a(:a)
                asm.call(:nz, "rt_clip_start")
              end
              asm.ei
            end

            # Who has the timer's interrupt once the screen is on, or nil for nobody: a recording
            # its samples, a sound driver's timer its wakes.
            def timer_after_dark(memory)
              return "rt_clip_tick" if Clips.any?(memory)

              "rt_timer_alarm" if DriverTimer.any?(memory)
            end

            # The timer's interrupt in a game that counts the frames its screen is off for and has
            # another use for the timer (#timer_after_dark): a tick of the count until the first
            # frame, that use's after it. Before work memory is cleared the place it asks holds the
            # nought the count started with (#emit_dark_start), and clearing it writes nought again.
            def emit_timer_tick(asm, memory)
              asm.label("rt_timer_tick")
              asm.push(:af)
              asm.load(:a, [memory[DARK_IN_MEMORY]])
              asm.cp_a(DARK_OVER)
              asm.jump_relative(:z, "rt_timer_tick_sample")
              asm.pop(:af)
              asm.jump("rt_dark_tick")
              asm.label("rt_timer_tick_sample")
              asm.pop(:af)
              asm.jump(timer_after_dark(memory))
            end

            # ...and once the first frame boundary has come, the frames it was off for added to the
            # game's count (+count_at+), as setting up that took that long. After the boundary,
            # where the interpreter adds them (Reference#frames_setting_up), so a reader of the run
            # at the boundary finds the count as the interpreter has it there.
            def emit_add_dark_frames(asm, memory, count_at)
              asm.load(:hl, memory[DARK_FRAMES])
              asm.load(:a, [:hli])
              asm.load(:c, :a)
              asm.load(:b, [:hl])
              asm.load(:hl, count_at)
              asm.load(:a, [:hl])
              asm.add_a(:c)
              asm.load([:hli], :a)
              asm.load(:a, [:hl])
              asm.adc_a(:b)
              asm.load([:hli], :a)
              asm.load(:a, [:hl])
              asm.adc_a(0)
              asm.load([:hli], :a)
              asm.load(:a, [:hl])
              asm.adc_a(0)
              asm.load([:hl], :a)
            end

            # The 32-bit number at HL, one more: each byte goes round to nought only when the one
            # below it has.
            def emit_increment(asm)
              asm.label("rt_increment32")
              3.times do
                asm.inc([:hl])
                asm.ret(:nz)
                asm.inc(:hl)
              end
              asm.inc([:hl])
              asm.ret
            end

            # BUTTONS. The console's button register reads four at a time: the directions, or A, B,
            # Select and Start, whichever half is asked for, a bit each and 0 for held. They are
            # read into one byte, a bit each in IR::Buttons's order (A, B, Select, Start, then
            # right, left, up, down), and a press is a button held now and not at the frame before.
            def emit_buttons(asm, memory)
              h = Console::GBCHardware
              asm.label("rt_buttons_now") # A = the buttons held now
              asm.load(:a, 0x20) # the directions
              asm.load_high(h::P1, :a)
              2.times { asm.load_high(:a, h::P1) }
              asm.cpl
              asm.and_a(0x0F)
              asm.swap(:a)
              asm.load(:b, :a)
              asm.load(:a, 0x10) # A, B, Select, Start
              asm.load_high(h::P1, :a)
              6.times { asm.load_high(:a, h::P1) } # the buttons' lines take a moment to settle
              asm.cpl
              asm.and_a(0x0F)
              asm.or_a(:b)
              asm.load(:b, :a)
              asm.load(:a, 0x30)
              asm.load_high(h::P1, :a)
              asm.load(:a, :b)
              asm.ret

              # In the screen's interrupt, every frame: the buttons held now, and every one that went
              # down since the frame before added to those pressed during the pass.
              asm.label("rt_pad_read")
              asm.call("rt_buttons_now")
              asm.load(:b, :a)
              asm.load(:a, [memory[SEEN]])
              asm.cpl
              asm.and_a(:b)
              asm.load(:c, :a)
              asm.load(:a, [memory[PAD_PRESSED]])
              asm.or_a(:c)
              asm.load([memory[PAD_PRESSED]], :a)
              asm.load(:a, :b)
              asm.load([memory[PAD_HELD]], :a)
              asm.load([memory[SEEN]], :a)
              asm.ret

              # Where a pass's wait ends: the buttons for the pass about to start, from every frame the
              # last one took, and how many frames that was. The interrupt is held off while they are
              # taken, so a press it reads cannot fall between the two.
              asm.label("rt_read_buttons")
              asm.di
              asm.load(:a, [memory[PAD_PRESSED]])
              asm.load([memory[PRESSED]], :a)
              asm.xor_a(:a)
              asm.load([memory[PAD_PRESSED]], :a)
              asm.load(:a, [memory[PAD_HELD]])
              asm.load([memory[HELD]], :a)
              if DriverTimer.any?(memory)
                asm.load(:a, :e) # counted where the wait ended
              else
                asm.load(:a, [memory[FRAMES]])
              end
              asm.ei
              asm.load(:b, :a)
              asm.load(:hl, memory[FRAMES_MARK])
              asm.sub_a([:hl])
              asm.load([:hl], :b)
              asm.jump_relative(:nz, "rt_read_buttons_some")
              asm.inc(:a) # a pass is worth at least the frame it ran in
              asm.label("rt_read_buttons_some")
              asm.load([memory[FRAMES_TAKEN]], :a)
              asm.load(:b, :a)
              asm.load(:a, [memory[PASSES]])
              asm.and_a(STEPS_KEPT - 1)
              asm.add_a(memory[STEPS] & 0xFF)
              asm.load(:l, :a)
              asm.load(:a, memory[STEPS] >> 8)
              asm.adc_a(0)
              asm.load(:h, :a)
              asm.load([:hl], :b)
              asm.load(:a, :b)
              asm.cp_a(IR::Frames::MOST + 1)
              asm.jump_relative(:c, "rt_read_buttons_step")
              asm.load(:a, IR::Frames::MOST)
              asm.label("rt_read_buttons_step")
              asm.load([memory[STEP_TAKEN]], :a)
              asm.ret

              # Held from power-on: down before the first frame boundary, and not yet seen there, so
              # the first boundary still finds them going down — the interpreter's `hold`.
              asm.label("rt_buttons_from_power_on")
              asm.call("rt_buttons_now")
              asm.load([memory[HELD]], :a)
              asm.ret
              # The game tests a bit of HELD or PRESSED where it asks (Lowering#emit_button_bits).
            end

            # What SHOWN holds once a stopped game's last picture is on the screen.
            END_SHOWN = 0xFFFF_FFFF

            # STOPPING. rt_halt stops the game where it is: what it drew since its last frame is
            # copied to the console in the next blank (or straight away, with the screen switched on,
            # for a game that never got as far as a frame), SHOWN marks that the end is on the screen, and
            # the processor sleeps from then on. Going wrong is the same, with what went wrong written
            # down first.
            #
            # With +plays_on+ a game that is over goes on to #emit_playing_on instead.
            def emit_stopping(asm, memory, plays_on, sounds:)
              h = Console::GBCHardware
              asm.label("rt_halt")
              asm.load(:a, HALTED)
              asm.label("rt_stop_with_state")
              asm.load([memory[STATE]], :a)
              asm.call("rt_rumble_stop") if Rumble.any?(memory) # a game that has stopped shakes nothing
              if plays_on
                asm.load(:a, [memory[STATE]])
                asm.cp_a(HALTED)
                asm.jump_relative(:z, "rt_playing_on")
              end
              asm.call("rt_tint_owed")
              asm.call("rt_paint_scan")
              asm.load_high(:a, h::LCDC)
              asm.bit(7, :a)
              asm.jump_relative(:nz, "rt_stop_on_screen")
              asm.call("rt_upload_whole")
              asm.call("rt_display_on")
              asm.jump_relative("rt_stop_shown")
              asm.label("rt_stop_on_screen")
              asm.call("rt_sleep_until_vblank")
              asm.call("rt_upload_whole")
              asm.label("rt_stop_shown")
              emit_mark_end_shown(asm, memory)
              asm.label("rt_stopped")
              asm.halt
              asm.jump_relative("rt_stopped")
              emit_playing_on(asm, memory) if plays_on

              # rt_fault: A = what went wrong, and the list and the two numbers already in FAULT.
              asm.label("rt_fault")
              asm.load([memory[FAULT]], :a)
              # A game that went wrong is silent: the sound hardware is switched off, or its notes
              # would ring and its song would play on.
              if sounds
                asm.load(:a, 0)
                asm.load_high(h::NR52, :a)
              end
              asm.load(:a, WENT_WRONG)
              asm.jump("rt_stop_with_state")

              # rt_picture_not_up(check, pose): which of the build's checks found a sprite showing a
              # picture whose group is not up (Lowering::Picture#emit_refuse_pictures_not_up), and
              # the pose it shows, noted for the end of the sprites (rt_picture_not_up_stop). The
              # reader of the run finds the sprite, the picture and the groups up by them.
              #
              # Noted, not stopped here, because the interpreter names the hindmost of the sprites
              # that show a picture not up, and the sprites are placed front-most first: the last
              # noted is the one it names.
              asm.label("rt_picture_not_up")
              asm.load_hl_sp(2)
              asm.load(:b, 8)
              asm.call("rt_take_args")
              asm.load(:hl, memory[FAULT] + 3)
              8.times do |i|
                asm.load_high(:a, Calls.arg(memory, i / 4, 2) + (i % 4))
                asm.load([:hli], :a)
              end
              asm.load(:a, 1)
              asm.load([memory[PICTURE_NOT_UP_NOTED]], :a)
              asm.ret

              # rt_picture_not_up_stop, as a pass's sprites are all placed: the game stops if one
              # of them was noted (rt_picture_not_up).
              asm.label("rt_picture_not_up_stop")
              asm.load(:a, [memory[PICTURE_NOT_UP_NOTED]])
              asm.and_a(:a)
              asm.ret(:z)
              asm.load(:a, PICTURE_NOT_UP)
              asm.jump("rt_fault")
            end

            def emit_mark_end_shown(asm, memory)
              asm.load(:hl, memory[SHOWN])
              asm.load(:a, 0xFF)
              4.times { asm.load([:hli], :a) }
            end

            # The end of a program with songs or sound effects that can be over: one with no game
            # loop, or one that says `halt` (IR::Tunes.plays_past_end?). The screen's interrupt only
            # counts the frames of music owed. They are played, and what the game asked for is
            # handed to the player, by the wait that ends a pass. So a program that is over makes
            # that wait for ever: the first shows its last picture and starts what it asked for, on
            # the frame a game loop's first wait would, and the rest play it on.
            #
            # It comes in past the count of passes and the game's timers. No pass ends here, and the
            # program's own code has stopped.
            def emit_playing_on(asm, memory)
              asm.label("rt_playing_on")
              asm.call("rt_wait_vblank_after_end")
              emit_mark_end_shown(asm, memory)
              asm.jump_relative("rt_playing_on")
            end

            # Two picture groups up together that up_together does not allow stop the game, as
            # the interpreter stops it (Reference#refuse_groups_not_together!): the console may have
            # put their pictures in the same place in sprite memory (IR::PictureGroupPlaces), so one
            # copied in writes over the other's.
            #
            # rt_groups_together(record, check): the record (Lowering::Picture#emit_refuse_groups_not_together)
            # is the set's slots, the place of each one's group as the sprites want it (a byte,
            # Runtime::PictureGroups::NONE for none), then every list of groups that can be up
            # together, as the lowering lists them. The groups up are fine when one list holds every
            # one of them; when none does, the game stops, with +check+, which of the build's sets
            # it was (GBC::Places#together_checks).
            #
            # The record: how many slots, each slot's place (two bytes), how many lists (two bytes),
            # and each list as how many groups and then the groups.
            def emit_groups_together(asm, memory)
              at = ->(offset) { memory[TOGETHER] + offset }
              asm.label("rt_groups_together")
              asm.load_hl_sp(2)
              asm.load(:b, 8)
              asm.call("rt_take_args")
              asm.load_high(:a, Calls.arg(memory, 0, 2))
              asm.load(:l, :a)
              asm.load_high(:a, Calls.arg(memory, 0, 2) + 1)
              asm.load(:h, :a)
              asm.load(:a, [:hli]) # how many slots
              asm.load([at.call(TOGETHER_COUNT)], :a)
              asm.load(:a, :l)
              asm.load([at.call(TOGETHER_SLOTS)], :a)
              asm.load(:a, :h)
              asm.load([at.call(TOGETHER_SLOTS + 1)], :a)
              asm.load(:a, [at.call(TOGETHER_COUNT)]) # past the slots' places, two bytes each
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.add_hl(:de)
              asm.add_hl(:de)
              2.times do |i| # how many lists
                asm.load(:a, [:hli])
                asm.load([at.call(TOGETHER_LISTS_LEFT + i)], :a)
              end

              # The next list, at HL: where its groups start and how many, and where the one after it
              # starts.
              asm.label("rt_groups_together_list")
              asm.load(:a, [at.call(TOGETHER_LISTS_LEFT)])
              asm.load(:e, :a)
              asm.load(:a, [at.call(TOGETHER_LISTS_LEFT + 1)])
              asm.load(:d, :a)
              asm.or_a(:e)
              asm.jump(:z, "rt_groups_together_not")
              asm.dec(:de)
              asm.load(:a, :e)
              asm.load([at.call(TOGETHER_LISTS_LEFT)], :a)
              asm.load(:a, :d)
              asm.load([at.call(TOGETHER_LISTS_LEFT + 1)], :a)
              asm.load(:a, [:hli])
              asm.load([at.call(TOGETHER_LENGTH)], :a)
              asm.load(:a, :l)
              asm.load([at.call(TOGETHER_LIST)], :a)
              asm.load(:a, :h)
              asm.load([at.call(TOGETHER_LIST + 1)], :a)
              asm.load(:a, [at.call(TOGETHER_LENGTH)])
              asm.load(:e, :a)
              asm.load(:d, 0)
              asm.add_hl(:de)
              asm.load(:a, :l)
              asm.load([at.call(TOGETHER_NEXT)], :a)
              asm.load(:a, :h)
              asm.load([at.call(TOGETHER_NEXT + 1)], :a)

              # Every slot's group in the list, or wanting none: then the groups up are fine.
              asm.load(:a, [at.call(TOGETHER_SLOTS)])
              asm.load(:l, :a)
              asm.load(:a, [at.call(TOGETHER_SLOTS + 1)])
              asm.load(:h, :a)
              asm.load(:a, [at.call(TOGETHER_COUNT)])
              asm.load(:c, :a)
              asm.label("rt_groups_together_slot")
              asm.load(:a, :c)
              asm.and_a(:a)
              asm.ret(:z)
              asm.dec(:c)
              asm.load(:a, [:hli])
              asm.load(:e, :a)
              asm.load(:a, [:hli])
              asm.load(:d, :a)
              asm.load(:a, [:de]) # the group the slot wants: the low byte of its number
              asm.cp_a(PictureGroups::NONE)
              asm.jump(:z, "rt_groups_together_slot")
              asm.push(:hl)
              asm.push(:bc)
              asm.load(:b, :a)
              asm.load(:a, [at.call(TOGETHER_LIST)])
              asm.load(:l, :a)
              asm.load(:a, [at.call(TOGETHER_LIST + 1)])
              asm.load(:h, :a)
              asm.load(:a, [at.call(TOGETHER_LENGTH)])
              asm.load(:c, :a)
              asm.label("rt_groups_together_member")
              asm.load(:a, :c)
              asm.and_a(:a)
              asm.jump(:z, "rt_groups_together_missing")
              asm.dec(:c)
              asm.load(:a, [:hli])
              asm.cp_a(:b)
              asm.jump(:nz, "rt_groups_together_member")
              asm.pop(:bc)
              asm.pop(:hl)
              asm.jump("rt_groups_together_slot")
              asm.label("rt_groups_together_missing") # not in this list: the next one
              asm.pop(:bc)
              asm.pop(:hl)
              asm.load(:a, [at.call(TOGETHER_NEXT)])
              asm.load(:l, :a)
              asm.load(:a, [at.call(TOGETHER_NEXT + 1)])
              asm.load(:h, :a)
              asm.jump("rt_groups_together_list")

              # No list holds them all.
              asm.label("rt_groups_together_not")
              asm.load(:hl, memory[FAULT] + 3)
              4.times do |i|
                asm.load_high(:a, Calls.arg(memory, 1, 2) + i)
                asm.load([:hli], :a)
              end
              asm.load(:a, GROUPS_NOT_TOGETHER)
              asm.jump("rt_fault")
            end
          end
        end
      end
    end
  end
end
